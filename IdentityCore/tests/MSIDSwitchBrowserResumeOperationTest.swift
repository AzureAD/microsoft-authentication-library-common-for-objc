//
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


import XCTest

private final class MSIDResumeGuardOauth2Factory: MSIDOauth2Factory
{
    var webviewFactoryAccessCount = 0

    override var webviewFactory: MSIDWebviewFactory!
    {
        webviewFactoryAccessCount += 1
        return nil
    }
}

final class MSIDSwitchBrowserResumeOperationTest: XCTestCase 
{
    lazy var validSwitchBrowserResumeResponse: MSIDSwitchBrowserResumeResponse? = {
        
        let switchUrl = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=some_uri&code=some_code")!
        let switchBrowserResponse = try? MSIDSwitchBrowserResponse(url: switchUrl, redirectUri: "msauth.com.microsoft.msaltestapp://auth", requestState: nil,  context: nil)
        
        let resumeUrl = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=some_uri&code=some_code")!
        let resumeResponse = try? MSIDSwitchBrowserResumeResponse(url: resumeUrl, redirectUri: "msauth.com.microsoft.msaltestapp://auth", requestState: nil, context: nil)
        resumeResponse?.parent = switchBrowserResponse
        
        return resumeResponse
    }()
    
    override func setUpWithError() throws
    {
        let flightProvider = MSIDFlightManagerMockProvider()
        flightProvider.boolForKeyContainer = [MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: true]
        MSIDFlightManager.sharedInstance().flightProvider = flightProvider
    }

    override func tearDownWithError() throws 
    {
        MSIDFlightManager.sharedInstance().flightProvider = nil
    }

    func testInit_withValidResponse_shouldInit() throws
    {
        XCTAssertNotNil(self.validSwitchBrowserResumeResponse)
        guard let response = self.validSwitchBrowserResumeResponse else { return }
        
        let operation = try MSIDSwitchBrowserResumeOperation(response: response)
        
        XCTAssertNotNil(operation)
    }
    
    func testInit_whenNoParentResponse_shouldReturnNil() throws
    {
        XCTAssertNotNil(self.validSwitchBrowserResumeResponse)
        guard let response = self.validSwitchBrowserResumeResponse else { return }
        response.parent = nil
        
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeOperation(response: response)) { error in
            XCTAssertEqual((error as NSError).code, MSIDErrorCode.internal.rawValue)
            XCTAssertEqual((error as NSError).domain, MSIDErrorDomain)
            XCTAssertEqual((error as NSError).userInfo["MSIDErrorDescriptionKey"] as? String, "Parent response of type MSIDSwitchBrowserResponse is required for creating MSIDSwitchBrowserResumeOperation")
        }
    }

    func testInit_withInValidResponse_shouldReturnNil() throws
    {
        let response = MSIDWebviewResponse()
        XCTAssertNotNil(response)
        
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeOperation(response: response)) { error in
            XCTAssertEqual((error as NSError).code, MSIDErrorCode.internal.rawValue)
            XCTAssertEqual((error as NSError).domain, MSIDErrorDomain)
            XCTAssertEqual((error as NSError).userInfo["MSIDErrorDescriptionKey"] as? String, "MSIDSwitchBrowserResumeResponse is required for creating MSIDSwitchBrowserResumeOperation")
        }
    }

    func testInvoke_whenResumeDestinationIsNotAllowed_shouldRejectBeforeChangingConfiguration() throws
    {
        let destinations = [
            "some_uri",
            "https://[",
            "https:///resume",
            "http://login.microsoftonline.com/resume",
            "https://untrusted.example/resume",
            "https://login.microsoftonline.com.untrusted.example/resume",
            "https://login.microsoftonline.com@untrusted.example/resume",
            "https://user@login.microsoftonline.com/resume",
            "https://user:password@login.microsoftonline.com/resume",
            "https://login.microsoftonline.com:444/resume"
        ]

        for destination in destinations
        {
            try verifyResumeDestination(destination, allowed: false)
        }
    }

    func testInvoke_whenResumeDestinationIsRecognizedHttpsHost_shouldContinue() throws
    {
        let destinations = [
            "https://login.microsoftonline.com/resume",
            "HTTPS://LOGIN.MICROSOFTONLINE.COM:443/resume",
            "https://login.microsoftonline.us/resume",
            "https://login.chinacloudapi.cn/resume",
            "https://login.microsoftonline.de/resume"
        ]

        for destination in destinations
        {
            try verifyResumeDestination(destination, allowed: true)
        }
    }

    private func verifyResumeDestination(_ destination: String, allowed: Bool) throws
    {
        var components = URLComponents(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume")!
        components.queryItems = [
            URLQueryItem(name: "action_uri", value: destination),
            URLQueryItem(name: "code", value: "synthetic-session-marker")
        ]
        let response = try MSIDSwitchBrowserResumeResponse(url: XCTUnwrap(components.url),
                                                          redirectUri: "msauth.com.microsoft.msaltestapp://auth",
                                                          requestState: nil,
                                                          context: nil)
        response.parent = try XCTUnwrap(validSwitchBrowserResumeResponse?.parent)
        let operation = try MSIDSwitchBrowserResumeOperation(response: response)
        let configuration = MSIDAuthorizeWebRequestConfiguration()
        let originalURL = URL(string: "https://original.example/authorize")!
        let originalHeaders = ["x-test": "synthetic-custom-marker"]
        configuration.startURL = originalURL
        configuration.customHeaders = originalHeaders
        let factory = MSIDResumeGuardOauth2Factory()
        var completionCount = 0

        operation.invoke(with: MSIDInteractiveTokenRequestParameters(),
                         webRequestConfiguration: configuration,
                         oauthFactory: factory,
                         decidePolicyForBrowserActionBlock: nil)
        { result, error in
            completionCount += 1
            XCTAssertNil(result, destination)
            let error = error as NSError?
            XCTAssertEqual(error?.domain, MSIDErrorDomain, destination)
            if allowed
            {
                // The test factory returns nil to stop before starting a browser session.
                XCTAssertEqual(error?.code, MSIDErrorCode.internal.rawValue, destination)
            }
            else
            {
                XCTAssertEqual(error?.code, MSIDErrorCode.serverInvalidResponse.rawValue, destination)
                XCTAssertEqual(error?.userInfo["MSIDErrorDescriptionKey"] as? String,
                               "Resume destination is not trusted.", destination)
            }
        } authorizationCodeCompletionBlock: { _, _, _ in
            XCTFail("Unexpected authorization-code completion for \(destination)")
        }

        XCTAssertEqual(completionCount, 1, destination)
        XCTAssertEqual(factory.webviewFactoryAccessCount, allowed ? 1 : 0, destination)
        XCTAssertEqual(configuration.startURL, allowed ? URL(string: destination) : originalURL, destination)
        var expectedHeaders = originalHeaders
        if allowed
        {
            expectedHeaders["Authorization"] = "Bearer synthetic-session-marker"
        }
        XCTAssertEqual(configuration.customHeaders, expectedHeaders, destination)
    }
}
