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

class MSIDCertAuthManagerMock: MSIDCertAuthManager
{
    var startWithUrlInvokedCount = 0
    var startWithUrlCallbackURLToReturn: URL?
    var startWithUrlErrorToReturn: Error?
    var startURLProvidedParam: URL?
    override func start(with startURL: URL,
                        parentController parentViewController: UIViewController,
                        context: any MSIDRequestContext,
                        ephemeralWebBrowserSession: Bool,
                        completionBlock: @escaping MSIDWebUICompletionHandler)
    {
        startWithUrlInvokedCount += 1
        startURLProvidedParam = startURL
        completionBlock(startWithUrlCallbackURLToReturn, startWithUrlErrorToReturn)
    }
    
    override func complete(withCallbackURL url: URL) -> Bool
    {
        return true
    }
    
    override func setRedirectUriPrefix(_ prefix: String, forScheme scheme: String) 
    {
    }
    
    var resetStateInvokedCount = 0
    override func resetState()
    {
        resetStateInvokedCount += 1
    }
}

class MSIDAuthorizeWebRequestConfigurationMock : MSIDAuthorizeWebRequestConfiguration
{
    var responseWithResultURLInvokedCount = 0
    var responseWithResultURLErrorToReturn: Error?
    var responseWithResultURLResponseToReturn = MSIDWebviewResponse()
    override func response(withResultURL url: URL, factory: MSIDWebviewFactory, context: (any MSIDRequestContext)?) throws -> MSIDWebviewResponse
    {
        responseWithResultURLInvokedCount += 1
        if let error = responseWithResultURLErrorToReturn
        {
            throw error
        }
        
        return self.responseWithResultURLResponseToReturn
    }
}

final class MSIDSwitchBrowserOperationTest: XCTestCase 
{
    lazy var validSwitchBrowserResponse: MSIDSwitchBrowserResponse? = {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=some_uri&code=some_code&state=c3RhdGU")!
        return try? MSIDSwitchBrowserResponse(url: url, redirectUri: "msauth.com.microsoft.msaltestapp://auth", requestState: "state", context: nil)
    }()
    
    override func setUpWithError() throws
    {
        // Put setup code here. This method is called before the invocation of each test method in the class.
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
        XCTAssertNotNil(self.validSwitchBrowserResponse)
        guard let response = self.validSwitchBrowserResponse else { return }
        
        let operation = try MSIDSwitchBrowserOperation(response: response)
        
        XCTAssertNotNil(operation)
    }
    
    func testInit_withInValidResponse_shouldReturnNil() throws
    {
        let response = MSIDWebviewResponse()
        XCTAssertNotNil(response)
        
        XCTAssertThrowsError(try MSIDSwitchBrowserOperation(response: response)) { error in
            XCTAssertEqual((error as NSError).code, MSIDErrorCode.internal.rawValue)
            XCTAssertEqual((error as NSError).domain, MSIDErrorDomain)
            XCTAssertEqual((error as NSError).userInfo["MSIDErrorDescriptionKey"] as? String, "MSIDSwitchBrowserResponse is required for creating MSIDSwitchBrowserOperation")
        }
    }
    
    func testInvoke_whenCertAuthManagerReturnError_shouldReturnError() async throws
    {
        XCTAssertNotNil(self.validSwitchBrowserResponse)
        guard let response = self.validSwitchBrowserResponse else { return }
        
        let switchBrowserOperation = try MSIDSwitchBrowserOperation(response: response)
        let certAuthManagerMock = MSIDCertAuthManagerMock()
        let startWithUrlErrorToReturn = NSError(domain: "test", code: -1, userInfo: nil)
        certAuthManagerMock.startWithUrlErrorToReturn = startWithUrlErrorToReturn
        switchBrowserOperation.certAuthManager = certAuthManagerMock

        let interactiveParameters = MSIDInteractiveTokenRequestParameters()
        let webRequestConfiguration = MSIDAuthorizeWebRequestConfiguration()
        let oauth2Factory = MSIDOauth2Factory()
        
        let switchBrowserOperationInvokeExpectation = expectation(description: "switchBrowserOperationInvokeExpectation")
        
        switchBrowserOperation.invoke(with: interactiveParameters,
                                      webRequestConfiguration:webRequestConfiguration,
                                      oauthFactory: oauth2Factory,
                                      decidePolicyForBrowserActionBlock: nil)
        { response, error in
            let error = error! as NSError
            XCTAssertEqual(error, startWithUrlErrorToReturn)
            XCTAssertNil(response)
            switchBrowserOperationInvokeExpectation.fulfill()
        } authorizationCodeCompletionBlock: { result, error, wpjResponse in
            XCTFail() // this block shouldn't be called.
        }
        
        await fulfillment(of: [switchBrowserOperationInvokeExpectation], timeout: 1)
        
        XCTAssertEqual(1, certAuthManagerMock.startWithUrlInvokedCount)
        XCTAssertEqual(1, certAuthManagerMock.resetStateInvokedCount)
        XCTAssertEqual(URL(string: "some_uri?state=c3RhdGU&code=some_code"), certAuthManagerMock.startURLProvidedParam)
    }
    
    func testInvoke_whenWebRequestConfigurationReturnError_shouldReturnError() async throws
    {
        XCTAssertNotNil(self.validSwitchBrowserResponse)
        guard let response = self.validSwitchBrowserResponse else { return }
        
        let switchBrowserOperation = try MSIDSwitchBrowserOperation(response: response)
        let certAuthManagerMock = MSIDCertAuthManagerMock()
        certAuthManagerMock.startWithUrlCallbackURLToReturn = URL(string: "app_redirect_uri?code=some_code&action=some_action")
        switchBrowserOperation.certAuthManager = certAuthManagerMock

        let interactiveParameters = MSIDInteractiveTokenRequestParameters()
        let webRequestConfigurationMock = MSIDAuthorizeWebRequestConfigurationMock()
        let responseWithResultURLErrorToReturn = NSError(domain: "test", code: -2, userInfo: nil)
        webRequestConfigurationMock.responseWithResultURLErrorToReturn = responseWithResultURLErrorToReturn
        let oauth2Factory = MSIDOauth2Factory()
        
        let switchBrowserOperationInvokeExpectation = expectation(description: "switchBrowserOperationInvokeExpectation")
        
        switchBrowserOperation.invoke(with: interactiveParameters,
                                      webRequestConfiguration:webRequestConfigurationMock,
                                      oauthFactory: oauth2Factory,
                                      decidePolicyForBrowserActionBlock: nil)
        { response, error in
            let error = error! as NSError
            XCTAssertEqual(error, responseWithResultURLErrorToReturn)
            XCTAssertNil(response)
            switchBrowserOperationInvokeExpectation.fulfill()
        } authorizationCodeCompletionBlock: { result, error, wpjResponse in
            XCTFail() // this block shouldn't be called.
        }
        
        await fulfillment(of: [switchBrowserOperationInvokeExpectation], timeout: 1)
        
        XCTAssertEqual(1, certAuthManagerMock.startWithUrlInvokedCount)
        XCTAssertEqual(1, certAuthManagerMock.resetStateInvokedCount)
        XCTAssertEqual(URL(string: "some_uri?state=c3RhdGU&code=some_code"), certAuthManagerMock.startURLProvidedParam)
        XCTAssertEqual(1, webRequestConfigurationMock.responseWithResultURLInvokedCount)
    }
    
    func testInvoke_whenWebResponseCreaated_shouldReturnResponse() async throws
    {
        XCTAssertNotNil(self.validSwitchBrowserResponse)
        guard let response = self.validSwitchBrowserResponse else { return }
        
        let switchBrowserOperation = try MSIDSwitchBrowserOperation(response: response)
        let certAuthManagerMock = MSIDCertAuthManagerMock()
        certAuthManagerMock.startWithUrlCallbackURLToReturn = URL(string: "app_redirect_uri?code=some_code&action=some_action")
        switchBrowserOperation.certAuthManager = certAuthManagerMock

        let interactiveParameters = MSIDInteractiveTokenRequestParameters()
        let webRequestConfigurationMock = MSIDAuthorizeWebRequestConfigurationMock()
        let oauth2Factory = MSIDOauth2Factory()
        
        let switchBrowserOperationInvokeExpectation = expectation(description: "switchBrowserOperationInvokeExpectation")
        
        switchBrowserOperation.invoke(with: interactiveParameters,
                                      webRequestConfiguration:webRequestConfigurationMock,
                                      oauthFactory: oauth2Factory,
                                      decidePolicyForBrowserActionBlock: nil)
        { response, error in
            XCTAssertEqual(response, webRequestConfigurationMock.responseWithResultURLResponseToReturn)
            XCTAssertNil(error)
            switchBrowserOperationInvokeExpectation.fulfill()
        } authorizationCodeCompletionBlock: { result, error, wpjResponse in
            XCTFail() // this block shouldn't be called.
        }
        
        await fulfillment(of: [switchBrowserOperationInvokeExpectation], timeout: 1)
        
        XCTAssertEqual(1, certAuthManagerMock.startWithUrlInvokedCount)
        XCTAssertEqual(1, certAuthManagerMock.resetStateInvokedCount)
        XCTAssertEqual(URL(string: "some_uri?state=c3RhdGU&code=some_code"), certAuthManagerMock.startURLProvidedParam)
        XCTAssertEqual(1, webRequestConfigurationMock.responseWithResultURLInvokedCount)
    }

    // MARK: - Nested Intune DUNA Operation (Broker & Non-Broker)

    func testInvoke_whenNestedIntuneSwitchBrowserForBrokerAndNonBroker_shouldTrackNestedStatePreserveActionUriQueryAndClearOnNonResume() async throws
    {
        let flightsOff = MSIDFlightManagerMockProvider()
        flightsOff.boolForKeyContainer = [
            MSID_FLIGHT_SUPPORT_DUNA_CBA: false,
            MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: false
        ]
        MSIDFlightManager.sharedInstance().flightProvider = flightsOff

        let redirectUris = [
            ("msauth://broker_bundle_id", "msauth://broker_bundle_id//switch_browser", "msauth://broker_bundle_id//switch_browser_resume"),
            ("msauth.com.microsoft.msaltestapp://auth", "msauth.com.microsoft.msaltestapp://auth/switch_browser", "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume")
        ]

        for (redirectUri, switchPrefix, resumePrefix) in redirectUris
        {
            let params = MSIDInteractiveTokenRequestParameters()
            params.redirectUri = redirectUri
            let onboardingState = params.ensureMobileOnboardingState()
            XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
            XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())

            let switchURL = URL(string: "\(switchPrefix)?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Ffederation%2Foauth2%3Fexisting%3D1&code=duna_code&state=intune-nested-state")!
            let switchResponse = try MSIDSwitchBrowserResponse(url: switchURL,
                                                               redirectUri: redirectUri,
                                                               requestState: "outer-state",
                                                               context: params)
            let operation = try MSIDSwitchBrowserOperation(response: switchResponse)

            // 1. Resume response returned from Safari -> activeNestedSwitchBrowserState stays set for ResumeOperation.
            let certAuthMock = MSIDCertAuthManagerMock()
            let resumeCallbackURL = URL(string: "\(resumePrefix)?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=intune-nested-state")!
            certAuthMock.startWithUrlCallbackURLToReturn = resumeCallbackURL
            operation.certAuthManager = certAuthMock

            let config = MSIDAuthorizeWebRequestConfiguration(start: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
                                                              endRedirectUri: redirectUri,
                                                              pkce: nil,
                                                              state: "outer-state",
                                                              ignoreInvalidState: false,
                                                              ssoContext: nil)!
            let oauthFactory = MSIDAADOauth2Factory()

            let resumeExp = expectation(description: "nested switch_browser -> resume")
            operation.invoke(with: params,
                             webRequestConfiguration: config,
                             oauthFactory: oauthFactory,
                             decidePolicyForBrowserActionBlock: nil)
            { response, error in
                XCTAssertNil(error)
                let resumeResponse = response as? MSIDSwitchBrowserResumeResponse
                XCTAssertNotNil(resumeResponse)
                XCTAssertTrue(resumeResponse?.isNestedIntuneSwitchBrowser ?? false)
                XCTAssertTrue(resumeResponse?.parent === switchResponse)
                resumeExp.fulfill()
            } authorizationCodeCompletionBlock: { _, _, _ in
                XCTFail("authorizationCodeCompletionBlock should not be called")
            }

            await fulfillment(of: [resumeExp], timeout: 1)

            let startQuery = (certAuthMock.startURLProvidedParam as NSURL?)?.msidQueryParameters() as? [String: String]
            XCTAssertEqual(startQuery?["existing"], "1")
            XCTAssertEqual(startQuery?["code"], "duna_code")
            XCTAssertEqual(startQuery?["redirect_uri"], redirectUri)
            XCTAssertEqual(startQuery?["state"], "intune-nested-state")
            XCTAssertEqual(onboardingState.activeNestedSwitchBrowserState, "intune-nested-state")

            // 2. Non-resume response returned from Safari -> activeNestedSwitchBrowserState is cleared immediately.
            onboardingState.clearActiveNestedSwitchBrowserState()
            let terminalConfigMock = MSIDAuthorizeWebRequestConfigurationMock()
            let terminalExp = expectation(description: "nested switch_browser -> non-resume clears state")
            operation.invoke(with: params,
                             webRequestConfiguration: terminalConfigMock,
                             oauthFactory: oauthFactory,
                             decidePolicyForBrowserActionBlock: nil)
            { response, error in
                XCTAssertNil(error)
                XCTAssertNotNil(response)
                terminalExp.fulfill()
            } authorizationCodeCompletionBlock: { _, _, _ in
                XCTFail("authorizationCodeCompletionBlock should not be called")
            }

            await fulfillment(of: [terminalExp], timeout: 1)
            XCTAssertNil(onboardingState.activeNestedSwitchBrowserState)
        }
    }

    func testInvoke_whenNestedSwitchBrowserDisarmedBeforeInvoke_shouldFailWithoutStartingSystemBrowser() async throws
    {
        let params = MSIDInteractiveTokenRequestParameters()
        let onboardingState = params.ensureMobileOnboardingState()
        XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
        XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())

        let switchURL = URL(string: "msauth://broker_bundle_id//switch_browser?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2&code=duna_code&state=intune-nested-state")!
        let switchResponse = try MSIDSwitchBrowserResponse(url: switchURL,
                                                           redirectUri: "msauth://broker_bundle_id",
                                                           requestState: "outer-state",
                                                           context: params)
        let operation = try MSIDSwitchBrowserOperation(response: switchResponse)
        let certAuthMock = MSIDCertAuthManagerMock()
        operation.certAuthManager = certAuthMock

        // Disarm before invoke -> beginNestedSwitchBrowserWithState must fail closed without launching Safari.
        onboardingState.clearNestedIntuneDuna()
        let failExp = expectation(description: "disarmed nested invoke fails")
        operation.invoke(with: params,
                         webRequestConfiguration: MSIDAuthorizeWebRequestConfiguration(),
                         oauthFactory: MSIDAADOauth2Factory(),
                         decidePolicyForBrowserActionBlock: nil)
        { response, error in
            XCTAssertNil(response)
            let nsError = error as NSError?
            XCTAssertEqual(nsError?.code, MSIDErrorCode.serverInvalidState.rawValue)
            XCTAssertEqual(nsError?.userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISSING)
            failExp.fulfill()
        } authorizationCodeCompletionBlock: { _, _, _ in
            XCTFail("authorizationCodeCompletionBlock should not be called")
        }

        await fulfillment(of: [failExp], timeout: 1)
        XCTAssertEqual(certAuthMock.startWithUrlInvokedCount, 0)
    }
}
