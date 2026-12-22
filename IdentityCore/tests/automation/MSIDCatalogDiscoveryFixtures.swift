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

#if os(macOS)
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

private final class FixtureInvalidation: NSObject, URLSessionDelegate {
    let invalidated = DispatchSemaphore(value: 0)

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        precondition(error == nil)
        invalidated.signal()
    }
}

private final class FixtureNetwork: Network {
    static let observer = FixtureInvalidation()

    override class func makeSession(_ configuration: URLSessionConfiguration) -> URLSession {
        precondition(configuration.urlCache == nil && configuration.urlCredentialStorage == nil &&
                     configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies)
        precondition(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        configuration.protocolClasses = [FixtureProtocol.self]
        return URLSession(configuration: configuration, delegate: observer, delegateQueue: nil)
    }
}

private let complete = DispatchSemaphore(value: 0)
private func checkOwnedRequest(_ reply: Reply, _ run: () -> Void) {
    FixtureProtocol.replies = [reply]
    run()
    precondition(complete.wait(timeout: .now() + 5) == .success && FixtureProtocol.replies.isEmpty)
    precondition(FixtureNetwork.observer.invalidated.wait(timeout: .now() + 5) == .success, "owned session not invalidated")
}

for valid in [false, true] {
    let empty = Reply(url: privateSecret.url, status: 200)
    checkOwnedRequest(valid ? challenge(at: privateSecret.url) : empty) {
        Authentication.getAuthParams(privateSecret.url, network: FixtureNetwork.self) { result in
            if case .Success = result { precondition(valid) } else { precondition(!valid) }
            complete.signal()
        }
    }
    checkOwnedRequest(valid ? catalogReply([:], at: privateSecret.url) : empty) {
        FixtureNetwork.getSecret(privateSecret.url, bearer) { result in
            if case .Success = result { precondition(valid) } else { precondition(!valid) }
            complete.signal()
        }
    }
}

// Reuse the cached challenge, but service both list requests with fixture data.
Authentication.authCallback = { _, _, callback in callback(.Success(bearer)) }
for valid in [true, false] {
    let list = Reply(url: privateSecret.url, status: 200, data: Data((valid ? "{\"value\":[]}" : "{}").utf8))
    checkOwnedRequest(list) {
        FixtureNetwork.getSecretList(privateSecret.url) { result in
            if case .Success(let urls) = result { precondition(valid && urls.isEmpty) } else { precondition(!valid) }
            complete.signal()
        }
    }
}

// Both helpers must leave supplied sessions usable, even after a failed request.
private let borrowedConfig = URLSessionConfiguration.ephemeral
borrowedConfig.protocolClasses = [FixtureProtocol.self]
private let borrowedObserver = FixtureInvalidation()
private let borrowed = URLSession(configuration: borrowedConfig, delegate: borrowedObserver, delegateQueue: nil)
FixtureProtocol.replies = [Reply(url: catalog, status: 401), catalogReply([:], at: catalog), challenge()]
Authentication.getAuthParams(catalog, isolatedSession: borrowed) { result in
    guard case .Failure = result else { preconditionFailure("expected missing challenge") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success)
Network.getSecret(catalog, bearer, isolatedSession: borrowed) { result in
    guard case .Success = result else { preconditionFailure("borrowed session unavailable") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success)
Authentication.getAuthParams(catalog, isolatedSession: borrowed) { result in
    guard case .Success = result else { preconditionFailure("borrowed session unavailable") }
    complete.signal()
}
precondition(complete.wait(timeout: .now() + 5) == .success && FixtureProtocol.replies.isEmpty)
borrowed.finishTasksAndInvalidate()
precondition(borrowedObserver.invalidated.wait(timeout: .now() + 5) == .success)
print("catalog_fixture_scenarios=\(scenarios)")
#elseif os(iOS)
// A globally registered URLProtocol intercepts the shared session, not custom ephemeral sessions.
precondition(URLProtocol.registerClass(FixtureProtocol.self))
private let done = DispatchSemaphore(value: 0)
FixtureProtocol.replies = [challenge(), catalogReply([:]), Reply(url: catalog, status: 200, data: Data("{\"value\":[]}".utf8))]
Authentication.authCallback = { _, _, callback in callback(.Success(bearer)) }
Secret.get(URL(string: catalogID)!) { result in
    guard case .Success = result else { preconditionFailure("expected shared challenge and secret requests") }
    done.signal()
}
precondition(done.wait(timeout: .now() + 5) == .success)
Secret.getList(catalog) { result in
    guard case .Success(let urls) = result, urls.isEmpty else { preconditionFailure("expected shared list request") }
    done.signal()
}
precondition(done.wait(timeout: .now() + 5) == .success && FixtureProtocol.replies.isEmpty)
precondition(FixtureProtocol.requests.count == 3)
URLProtocol.unregisterClass(FixtureProtocol.self)
print("ios_shared_requests=3")
#endif
