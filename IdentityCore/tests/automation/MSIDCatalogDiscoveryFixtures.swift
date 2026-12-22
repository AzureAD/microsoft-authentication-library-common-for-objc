// Copyright (c) Microsoft Corporation.
// All rights reserved.
//
// This code is licensed under the MIT License.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.

import Foundation

private let catalogID = "https://fixture-vault.vault.azure.net/secrets/Fixture-catalog"
private let catalog = URL(string: "\(catalogID)?api-version=2016-10-01")!
private let tenant = "00000000-0000-4000-8000-000000000001"
private let authority = "https://login.windows.net/\(tenant)"
private let endpoint = URL(string: authority + "/oauth2/token")!
private let resource = "https://vault.azure.net"
private let member = ["upn": "fixture@example.invalid", "userType": "cloud", "homeTenantID": tenant,
                      "tenantId": tenant, "objectId": "00000000-0000-4000-8000-000000000002",
                      "password": "<fixture-inline-canary>"]

private struct Reply {
    let url: URL
    let status: Int
    var headers: [String: String] = [:]
    var data = Data()
}

private final class FixtureProtocol: URLProtocol {
    static var replies: [Reply] = []
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        precondition(!Self.replies.isEmpty, "unexpected request")
        let reply = Self.replies.removeFirst()
        let response = HTTPURLResponse(url: reply.url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: reply.data)
        client!.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func challenge(_ issuer: String = authority, audience: String = resource, at url: URL = catalog) -> Reply {
    Reply(url: url, status: 401, headers: ["WWW-Authenticate": "Bearer authorization=\"\(issuer)\", resource=\"\(audience)\""])
}

private func catalogReply(_ object: [String: Any], at url: URL = catalog) -> Reply {
    let value = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    let envelope: [String: Any] = ["value": value, "attributes": ["created": 1, "updated": 1]]
    return Reply(url: url, status: 200, data: try! JSONSerialization.data(withJSONObject: envelope))
}

private let token = Reply(url: endpoint, status: 200, data: Data("fixture-response".utf8))
private let bearer = "fixture-bearer-canary"
private var scenarios = 0

private func check(_ replies: [Reply], marker: Bool? = nil, error: MSIDAutomationCatalogDiscoveryErrorCode? = nil,
                   wrongTokenTarget: Bool = false, input: String = catalogID, expectedURL: URL = catalog) {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FixtureProtocol.self]
    let session = URLSession(configuration: config)
    FixtureProtocol.replies = replies
    FixtureProtocol.requests = []
    let done = DispatchSemaphore(value: 0)
    MSIDAutomationCatalogDiscovery(input)!.probe(session: session, makeTokenRequest: { url, audience in
        precondition(url == endpoint && audience == resource, "unexpected signing destination")
        var request = URLRequest(url: wrongTokenTarget ? catalog : url)
        request.httpMethod = "POST"
        request.httpBody = Data("fixture-assertion-canary".utf8)
        return request
    }, parseBearer: { $0 == token.data ? bearer : nil }) { result, stage in
        precondition(result == marker && stage == error, "incorrect marker or failure stage")
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 5) == .success && FixtureProtocol.replies.isEmpty, "incomplete probe")
    let requests = FixtureProtocol.requests
    precondition(requests.map { $0.url?.absoluteString } ==
                 [expectedURL, endpoint, expectedURL].prefix(replies.count).map(\.absoluteString))
    precondition(requests.map(\.httpMethod) == Array(["GET", "POST", "GET"].prefix(replies.count)))
    for (index, request) in requests.enumerated() {
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        precondition(authorization == (index == 2 ? "Bearer " + bearer : nil))
        if index != 1 {
            precondition(request.httpBody == nil && request.httpBodyStream == nil)
        }
    }
    scenarios += 1
}

for bad in ["", "relative/path", "https:///secrets/fixture", "https://[",
            "https://vault.azure.net/secrets/fixture", "https://notvault.azure.net/secrets/fixture",
            catalogID + "#fragment", catalogID.replacingOccurrences(of: ".net/", with: ".net.invalid/"),
            catalogID.replacingOccurrences(of: "fixture-vault.", with: "user:pass@fixture-vault."),
            catalogID.replacingOccurrences(of: ".net/", with: ".net:8443/"),
            catalogID.replacingOccurrences(of: "https:", with: "http:")] {
    precondition(MSIDAutomationCatalogDiscovery(bad) == nil)
}
precondition(MSIDAutomationCatalogDiscovery(catalogID + "/" + String(repeating: "A", count: 32)) != nil)
Authentication.authCallback = { _, _, _ in preconditionFailure("legacy auth callback invoked") }
for value in ["HTTPS://Fixture-Vault.VAULT.azure.NET:443/secrets/Fixture-catalog", catalogID + "/",
              catalogID + "/version-label", catalogID + "?existing=fixture",
              catalogID + "%2Dencoded", catalogID + " test-\u{00E9}",
              "https://fixture--vault.vault.azure.net./alternate/catalog"] {
    // The oracle is the existing iOS provider -> Secret.get -> Network.secretURL path.
    let parsed = NSURL(string: value)! as URL
    let expected = Network.secretURL(parsed.absoluteString)!
    check([challenge(at: expected), token, catalogReply(["cloud": []], at: expected)],
          marker: false, input: value, expectedURL: expected)
}
check([challenge(at: endpoint)], error: .challenge)
check([challenge("https://example.invalid/\(tenant)")], error: .challenge)
check([challenge(audience: "https://example.invalid")], error: .challenge)
check([Reply(url: catalog, status: 302)], error: .challenge)
check([challenge()], error: .authorityToken, wrongTokenTarget: true)
check([challenge(), Reply(url: endpoint, status: 403)], error: .authorityToken)
check([challenge(), Reply(url: catalog, status: 200, data: token.data)], error: .authorityToken)
check([challenge(), Reply(url: endpoint, status: 200)], error: .authorityToken)
check([challenge(), token, Reply(url: catalog, status: 302)], error: .fetch)
check([challenge(), token, Reply(url: endpoint, status: 200)], error: .fetch)
check([challenge(), token, Reply(url: catalog, status: 200)], error: .shape)
for malformed: [String: Any] in [[:], ["cloud": NSNull()], ["cloud": [member, ["upn": "bad"]]],
                                 ["cloud": member.merging(["tenantID": member["objectId"]!]) { _, new in new }]] {
    check([challenge(), token, catalogReply(malformed)], error: .shape)
}
check([challenge(), token, catalogReply(["cloud": []])], marker: false)
for change in [["userType": "Guest"], ["upn": "guest#EXT#@example.invalid"], ["homeTenantID": member["objectId"]!]] {
    check([challenge(), token, catalogReply(["cloud": member.merging(change) { _, new in new }])], marker: false)
}
check([challenge(), token, catalogReply(["cloud": member])], marker: true)
check([challenge(), token, catalogReply(["cloud": [member]])], marker: true)
private var omittedHome = member
omittedHome["homeTenantID"] = nil
private let blankHome = member.merging(["homeTenantID": " \n\t"]) { _, new in new }
for legacy in [omittedHome, blankHome, member.merging(["homeTenantID": ""]) { _, new in new }] {
    check([challenge(), token, catalogReply(["cloud": legacy])], marker: true)
}
check([challenge(), token, catalogReply(["cloud": [member, omittedHome, blankHome]])], marker: true)
for invalid: Any in [NSNull(), 7, "not-a-uuid", "00000000-0000-0000-0000-000000000000"] {
    var row: [String: Any] = member
    row["homeTenantID"] = invalid
    check([challenge(), token, catalogReply(["cloud": [member, row]])], error: .shape)
}
private let privateSecret = Secret(URL(string: "https://private-host.invalid/private-name")!, "private-value", 0, 0)
precondition(!String(describing: privateSecret).contains("private-"))
precondition(!String(reflecting: privateSecret).contains("private-"))
private let privateError = NSError(domain: "private-domain", code: 123,
                                   userInfo: [NSLocalizedDescriptionKey: "private-detail", NSURLErrorKey: privateSecret.url])
private let diagnostic = Secret.requestError(privateError)
precondition(!diagnostic.description.contains("private-") && diagnostic.userInfo[NSUnderlyingErrorKey] == nil)

// Exercise the two logging branches used outside isolated discovery with in-process replies.
precondition(URLProtocol.registerClass(FixtureProtocol.self))
FixtureProtocol.replies = [Reply(url: privateSecret.url, status: 401), Reply(url: privateSecret.url, status: 200)]
private let complete = DispatchSemaphore(value: 0)
Authentication.getAuthParams(privateSecret.url) { result in
    guard case .Failure = result else { preconditionFailure("expected missing challenge") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success)
Network.getSecret(privateSecret.url, "fixture-bearer") { result in
    guard case .Failure = result else { preconditionFailure("expected invalid response") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success && FixtureProtocol.replies.isEmpty)
URLProtocol.unregisterClass(FixtureProtocol.self)
print("catalog_fixture_scenarios=\(scenarios)")
