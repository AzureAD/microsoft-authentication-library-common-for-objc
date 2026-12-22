// Copyright (c) Microsoft Corporation.
// All rights reserved.
//
// This code is licensed under the MIT License.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files(the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and / or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions :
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

public class KeyvaultAuthentication : NSObject {

    private var certificateContents : String
    private var certificateData : Data
    private var certificatePassword : String
    private static let clientId = "f62c5ae3-bf3a-4af5-afa8-a68b800396e9"

    @objc public init?(certContents: String, certPassword: String) {

        self.certificateContents = certContents
        // LabAuth certs from Key Vault may have no password (empty string is valid)
        self.certificatePassword = certPassword

        guard let certData = Data(base64Encoded: certContents) else {
            print("Couldn't fetch certificate data, make sure certificate path is correct")
            return nil
        }

        self.certificateData = certData

        super.init()
        self.setupKeyvaultCallback()
    }

    private func setupKeyvaultCallback() {

        Authentication.authCallback = { (authority, resource, callback) in

            MSIDClientCredentialHelper.getAccessToken(forAuthority: authority, resource: resource, clientId: KeyvaultAuthentication.clientId, certificate: self.certificateData, certificatePassword: self.certificatePassword, completionHandler: { (optionalAccessToken, error) in

                guard let accessToken = optionalAccessToken else {
                    print("Key Vault token acquisition failed")
                    callback(.Failure(error ?? NSError(domain: "MSIDKeyVaultAuthentication", code: -1,
                                                       userInfo: [NSLocalizedDescriptionKey: "Key Vault token acquisition failed"])))
                    return
                }

                print("Successfully received an access token, returning the keyvault callback")

                DispatchQueue.global().async {
                    callback(.Success(accessToken))
                }
            })

        }
    }

#if os(macOS)
    @objc(permitsCatalogURL:)
    public static func permitsCatalogURL(_ value: String) -> Bool {
        return MSIDAutomationCatalogDiscovery(value) != nil
    }

    @objc(discoverCloudMemberAt:encodedCertificate:completion:)
    public static func discoverCloudMember(at catalog: String, encodedCertificate: String,
                                          completion: @escaping (NSNumber?, NSError?) -> Void) {
        func deliver(_ marker: Bool?, _ stage: MSIDAutomationCatalogDiscoveryErrorCode?) {
            let error = stage.map { NSError(domain: MSIDAutomationCatalogDiscoveryErrorDomain, code: $0.rawValue, userInfo: nil) }
            DispatchQueue.main.async { completion(marker.map { NSNumber(value: $0) }, error) }
        }
        guard #available(macOS 15.0, *), let discovery = MSIDAutomationCatalogDiscovery(catalog),
              let certificate = Data(base64Encoded: encodedCertificate), !certificate.isEmpty else {
            deliver(nil, .input)
            return
        }
        let session: URLSession = MSIDClientCredentialHelper.discoverySession(configuration: MSIDClientCredentialHelper.discoveryConfiguration())
        discovery.probe(session: session, makeTokenRequest: { endpoint, resource in
            MSIDClientCredentialHelper.discoveryTokenRequest(endpoint: endpoint, resource: resource, clientId: clientId,
                                                            certificate: certificate, password: "")
        }, parseBearer: { MSIDClientCredentialHelper.discoveryBearer(from: $0) }, completion: deliver)
    }
#endif
}
