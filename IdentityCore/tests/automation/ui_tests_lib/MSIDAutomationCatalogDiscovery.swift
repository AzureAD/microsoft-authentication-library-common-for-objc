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

internal struct MSIDAutomationCatalogDiscovery {
    private let catalogURL: URL
    private static let zeroID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private static let vaultHost = "vault.azure.net"

    init?(_ value: String) {
        // Match MSIDKeyVaultAccountProvider -> Secret.get; don't rebuild the catalog path or query.
        guard let parsed = NSURL(string: value) as URL?, let url = Network.secretURL(parsed.absoluteString),
              url.scheme?.lowercased() == "https", (url.port ?? 443) == 443,
              url.user == nil, url.password == nil, url.fragment == nil, var host = url.host?.lowercased() else {
            return nil
        }
        // Only a public Vault service origin may receive the Vault bearer. Don't rewrite the request URL.
        if host.hasSuffix(".") {
            host.removeLast()
        }
        let suffix = "." + Self.vaultHost
        let dnsCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard host.count > suffix.count, host.hasSuffix(suffix),
              host.rangeOfCharacter(from: dnsCharacters.inverted) == nil else {
            return nil
        }
        catalogURL = url
    }

    private static func tokenEndpoint(_ params: Authentication.AuthParameters) -> URL? {
        let pattern = #"\Ahttps://(?:login\.windows\.net|login\.microsoftonline\.com)/[0-9a-fA-F-]{36}/?\z"#
        guard params.resource == "https://\(vaultHost)",
              params.authority.range(of: pattern, options: .regularExpression) != nil,
              let url = URL(string: params.authority),
              let tenant = UUID(uuidString: url.lastPathComponent), tenant != zeroID else {
            return nil
        }
        return url.appendingPathComponent("oauth2/token")
    }

    // Unknown keys can contain inline passwords. Only decode the fields needed for the marker.
    private struct Row: Decodable {
        let upn: String
        let userType: String
        let objectId: UUID
        let targetTenantID: UUID
        let homeTenantID: UUID

        private enum CodingKeys: String, CodingKey { case upn, userType, objectId, tenantID, tenantId, homeTenantID }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            upn = try fields.decode(String.self, forKey: .upn)
            userType = try fields.decode(String.self, forKey: .userType)
            objectId = try fields.decode(UUID.self, forKey: .objectId)
            let tenantID = try fields.decodeIfPresent(UUID.self, forKey: .tenantID)
            let tenantId = try fields.decodeIfPresent(UUID.self, forKey: .tenantId)
            guard let target = tenantID ?? tenantId, tenantID == nil || tenantId == nil || tenantID == tenantId else {
                throw Network.InvalidSecretValue()
            }
            targetTenantID = target
            // Legacy catalogs omit or leave the home tenant blank when it is the target tenant.
            let home = fields.contains(.homeTenantID) ? try fields.decode(String.self, forKey: .homeTenantID) : ""
            homeTenantID = home.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? target : try fields.decode(UUID.self, forKey: .homeTenantID)
        }

        func isCandidate() throws -> Bool {
            guard targetTenantID != zeroID, homeTenantID != zeroID, objectId != zeroID,
                  !userType.isEmpty, userType == userType.trimmingCharacters(in: .whitespacesAndNewlines),
                  upn.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                  upn.rangeOfCharacter(from: .controlCharacters) == nil,
                  upn.split(separator: "@", omittingEmptySubsequences: false).count == 2,
                  !upn.hasPrefix("@"), !upn.hasSuffix("@") else {
                throw Network.InvalidSecretValue()
            }
            return ["member", "cloud"].contains(userType.lowercased()) &&
                !upn.uppercased().contains("#EXT#") && targetTenantID == homeTenantID
        }
    }

    private struct Catalog: Decodable {
        let hasCandidate: Bool
        private enum CodingKeys: String, CodingKey { case cloud }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            if var rows = try? values.nestedUnkeyedContainer(forKey: .cloud) {
                var match = false
                while !rows.isAtEnd {
                    // A malformed later row must fail the probe even after an earlier match.
                    let candidate = try rows.decode(Row.self).isCandidate()
                    match = match || candidate
                }
                hasCandidate = match
            } else {
                hasCandidate = try values.decode(Row.self, forKey: .cloud).isCandidate()
            }
        }
    }

    func probe(session: URLSession, makeTokenRequest: @escaping (URL, String) -> URLRequest?,
               parseBearer: @escaping (Data) -> String?,
               completion: @escaping (Bool?, MSIDAutomationCatalogDiscoveryErrorCode?) -> Void) {
        func finish(_ marker: Bool?, _ stage: MSIDAutomationCatalogDiscoveryErrorCode?) {
            session.invalidateAndCancel()
            completion(marker, stage)
        }
        Authentication.getAuthParams(catalogURL, isolatedSession: session) { challenge in
            guard case .Success(let params) = challenge, let endpoint = Self.tokenEndpoint(params) else {
                finish(nil, .challenge)
                return
            }
            guard let request = makeTokenRequest(endpoint, params.resource), request.httpMethod == "POST",
                  request.url?.absoluteString == endpoint.absoluteString else {
                finish(nil, .authorityToken)
                return
            }
            session.dataTask(with: request) { data, response, error in
                guard error == nil, let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.url?.absoluteString == endpoint.absoluteString, let data = data, let token = parseBearer(data) else {
                    finish(nil, .authorityToken)
                    return
                }
                Network.getSecret(catalogURL, token, isolatedSession: session) { result in
                    switch result {
                    case .Failure(is Network.InvalidSecretValue):
                        finish(nil, .shape)
                    case .Failure:
                        finish(nil, .fetch)
                    case .Success(let secret):
                        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: Data(secret.value.utf8)) else {
                            finish(nil, .shape)
                            return
                        }
                        finish(catalog.hasCandidate, nil)
                    }
                }
            }.resume()
        }
    }
}
