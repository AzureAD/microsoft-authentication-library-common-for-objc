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

final class MSIDWebviewInteractingSpy: NSObject, MSIDWebviewInteracting
{
    var callbackURLToReturn: URL?
    var errorToReturn: Error?
    var startInvokedCount = 0
    var configuredStartURL: URL?

    func start(completionHandler: MSIDWebUICompletionHandler!)
    {
        startInvokedCount += 1
        completionHandler?(callbackURLToReturn, errorToReturn)
    }

    func cancelProgrammatically()
    {
    }

    func dismiss()
    {
    }

    func userCancel()
    {
    }

    func startURL() -> URL!
    {
        return configuredStartURL
    }
}

final class MSIDResumeTestWebviewFactory: MSIDAADWebviewFactory
{
    let spyWebview = MSIDWebviewInteractingSpy()
    var capturedCustomHeaders: [String: String]?
    var capturedConsumedOwnerAppIdOnCreate: String?

    override func webView(with configuration: MSIDBaseWebRequestConfiguration!,
                          requestParameters: MSIDInteractiveRequestParameters!,
                          externalDecidePolicyForBrowserAction: MSIDExternalDecidePolicyForBrowserActionBlock!,
                          context: (any MSIDRequestContext)!) -> (any NSObjectProtocol & MSIDWebviewInteracting)!
    {
        spyWebview.configuredStartURL = configuration.startURL
        capturedCustomHeaders = configuration.customHeaders
        if let authConfig = configuration as? MSIDAuthorizeWebRequestConfiguration
        {
            capturedConsumedOwnerAppIdOnCreate = authConfig.consumePendingInitialAuthorizeOwnerAppId()
        }
        return spyWebview
    }
}

final class MSIDResumeTestOauth2Factory: MSIDAADOauth2Factory
{
    let resumeWebviewFactory = MSIDResumeTestWebviewFactory()

    override var webviewFactory: MSIDWebviewFactory!
    {
        return resumeWebviewFactory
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
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws 
    {
        MSIDWebviewAuthorization.cancelCurrentSession()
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

    // MARK: - Nested Intune DUNA Resume Execution & Single-Use Guards (Broker & Non-Broker)

    func testInvoke_whenNestedIntuneResumeForBrokerAndNonBroker_shouldConsumeNestedStateStripOwnerHeaderAttachBearerAndInvokeWebviewConfigBlock() async throws
    {
        let flightsOff = MSIDFlightManagerMockProvider()
        flightsOff.boolForKeyContainer = [
            MSID_FLIGHT_SUPPORT_DUNA_CBA: false,
            MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: false,
            MSID_FLIGHT_IGNORE_COOKIES_IN_DUNA_RESUME: false
        ]
        MSIDFlightManager.sharedInstance().flightProvider = flightsOff

        let redirectCases: [(isBroker: Bool, redirectUri: String, switchPrefix: String, resumePrefix: String)] = [
            (true, "msauth://broker_bundle_id", "msauth://broker_bundle_id//switch_browser", "msauth://broker_bundle_id//switch_browser_resume"),
            (false, "msauth.com.microsoft.msaltestapp://auth", "msauth.com.microsoft.msaltestapp://auth/switch_browser", "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume")
        ]

        for testCase in redirectCases
        {
            let params = MSIDInteractiveTokenRequestParameters()
            params.redirectUri = testCase.redirectUri
            params.requestType = testCase.isBroker ? .localType : .brokeredType
            let onboardingState = params.ensureMobileOnboardingState()
            XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
            XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())

            var brokerConfigBlockCalledWithSpy = false
            let oauthFactory = MSIDResumeTestOauth2Factory()
            if testCase.isBroker
            {
                params.webviewConfigurationBlock = { webview in
                    brokerConfigBlockCalledWithSpy = (webview as AnyObject) === oauthFactory.resumeWebviewFactory.spyWebview
                }
            }

            let switchURL = URL(string: "\(testCase.switchPrefix)?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2&code=duna_code&state=intune-opaque-state")!
            let switchResponse = try MSIDSwitchBrowserResponse(url: switchURL,
                                                               redirectUri: testCase.redirectUri,
                                                               requestState: "outer-state",
                                                               context: params)
            XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: switchResponse.state))

            let resumeURL = URL(string: "\(testCase.resumePrefix)?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_session_token&state=intune-opaque-state")!
            let resumeResponse = try MSIDSwitchBrowserResumeResponse(url: resumeURL,
                                                                     redirectUri: testCase.redirectUri,
                                                                     requestState: "outer-state",
                                                                     context: params)
            resumeResponse.parent = switchResponse

            let resumeOp = try MSIDSwitchBrowserResumeOperation(response: resumeResponse)
            let config = MSIDAuthorizeWebRequestConfigurationMock(start: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
                                                                  endRedirectUri: testCase.redirectUri,
                                                                  pkce: nil,
                                                                  state: "outer-state",
                                                                  ignoreInvalidState: false,
                                                                  ssoContext: nil)!
            config.setPendingInitialAuthorizeOwnerAppId("must-not-leak-to-resume")
            config.customHeaders = [
                "Sec-MS-AppId": "forged-owner-id",
                MSID_REFRESH_TOKEN_CREDENTIAL: "prt-cred",
                "Cookie": ""
            ]
            oauthFactory.resumeWebviewFactory.spyWebview.callbackURLToReturn = URL(string: "\(testCase.redirectUri)?code=final_outer_code&state=b3V0ZXItc3RhdGU")

            let invokeExp = expectation(description: "nested resume invoke")
            resumeOp.invoke(with: params,
                            webRequestConfiguration: config,
                            oauthFactory: oauthFactory,
                            decidePolicyForBrowserActionBlock: nil)
            { response, error in
                XCTAssertNil(error)
                XCTAssertEqual(response, config.responseWithResultURLResponseToReturn)
                invokeExp.fulfill()
            } authorizationCodeCompletionBlock: { _, _, _ in
                XCTFail("authorizationCodeCompletionBlock should not be called")
            }

            await fulfillment(of: [invokeExp], timeout: 2)

            XCTAssertNil(onboardingState.activeNestedSwitchBrowserState)
            XCTAssertTrue(onboardingState.isNestedIntuneDunaArmed)
            XCTAssertNil(oauthFactory.resumeWebviewFactory.capturedConsumedOwnerAppIdOnCreate)
            XCTAssertNil(oauthFactory.resumeWebviewFactory.capturedCustomHeaders?[MSID_EWV_OWNER_APP_ID_HEADER_NAME])
            XCTAssertEqual(oauthFactory.resumeWebviewFactory.capturedCustomHeaders?["Authorization"], "Bearer resume_session_token")
            XCTAssertEqual(oauthFactory.resumeWebviewFactory.capturedCustomHeaders?[MSID_REFRESH_TOKEN_CREDENTIAL], "prt-cred")
            XCTAssertNil(oauthFactory.resumeWebviewFactory.capturedCustomHeaders?["Cookie"])
            XCTAssertEqual(config.startURL, URL(string: "https://login.microsoftonline.com/common/reprocess"))
            if testCase.isBroker
            {
                XCTAssertTrue(brokerConfigBlockCalledWithSpy)
            }
        }
    }

    func testInvoke_whenNestedParentOrStateMismatches_shouldFailClosedAndClearActiveNestedState() async throws
    {
        let flightsOn = MSIDFlightManagerMockProvider()
        flightsOn.boolForKeyContainer = [MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: true]
        MSIDFlightManager.sharedInstance().flightProvider = flightsOn

        // Non-nested parent paired with nested resume must fail with state_mismatch and clear active nested state.
        let outerSwitchURL = URL(string: "msauth://broker_bundle_id//switch_browser?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2&code=duna_code&state=c3RhdGU")!
        let outerSwitchResponse = try MSIDSwitchBrowserResponse(url: outerSwitchURL,
                                                                redirectUri: "msauth://broker_bundle_id",
                                                                requestState: "state",
                                                                context: nil)
        XCTAssertFalse(outerSwitchResponse.isNestedIntuneSwitchBrowser)

        let params = MSIDInteractiveTokenRequestParameters()
        let onboardingState = params.ensureMobileOnboardingState()
        XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
        XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())
        XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "intune-opaque-state"))

        let nestedResumeURL = URL(string: "msauth://broker_bundle_id//switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=intune-opaque-state")!
        let nestedResumeResponse = try MSIDSwitchBrowserResumeResponse(url: nestedResumeURL,
                                                                       redirectUri: "msauth://broker_bundle_id",
                                                                       requestState: "state",
                                                                       context: params)
        nestedResumeResponse.parent = outerSwitchResponse

        let resumeOp = try MSIDSwitchBrowserResumeOperation(response: nestedResumeResponse)
        let oauthFactory = MSIDResumeTestOauth2Factory()

        let mismatchExp = expectation(description: "mismatched parent/resume")
        resumeOp.invoke(with: params,
                        webRequestConfiguration: MSIDAuthorizeWebRequestConfiguration(),
                        oauthFactory: oauthFactory,
                        decidePolicyForBrowserActionBlock: nil)
        { response, error in
            XCTAssertNil(response)
            let nsError = error as NSError?
            XCTAssertEqual(nsError?.code, MSIDErrorCode.serverInvalidState.rawValue)
            XCTAssertEqual(nsError?.userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH)
            mismatchExp.fulfill()
        } authorizationCodeCompletionBlock: { _, _, _ in
            XCTFail("authorizationCodeCompletionBlock should not be called")
        }

        await fulfillment(of: [mismatchExp], timeout: 1)
        XCTAssertNil(onboardingState.activeNestedSwitchBrowserState)
        XCTAssertEqual(oauthFactory.resumeWebviewFactory.spyWebview.startInvokedCount, 0)

        // Two nested responses with different nested states paired together must also fail closed with state_mismatch.
        XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "nested-state-A"))
        let nestedSwitchA = try MSIDSwitchBrowserResponse(
            url: URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2&code=duna_code&state=nested-state-A")!,
            redirectUri: "msauth.com.microsoft.msaltestapp://auth",
            requestState: "outer-state",
            context: params
        )
        XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "nested-state-B"))
        let nestedResumeB = try MSIDSwitchBrowserResumeResponse(
            url: URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=nested-state-B")!,
            redirectUri: "msauth.com.microsoft.msaltestapp://auth",
            requestState: "outer-state",
            context: params
        )
        nestedResumeB.parent = nestedSwitchA

        let crossStateOp = try MSIDSwitchBrowserResumeOperation(response: nestedResumeB)
        let crossStateExp = expectation(description: "cross-state nested parent/resume")
        crossStateOp.invoke(with: params,
                            webRequestConfiguration: MSIDAuthorizeWebRequestConfiguration(),
                            oauthFactory: oauthFactory,
                            decidePolicyForBrowserActionBlock: nil)
        { response, error in
            XCTAssertNil(response)
            let nsError = error as NSError?
            XCTAssertEqual(nsError?.code, MSIDErrorCode.serverInvalidState.rawValue)
            XCTAssertEqual(nsError?.userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH)
            crossStateExp.fulfill()
        } authorizationCodeCompletionBlock: { _, _, _ in
            XCTFail("authorizationCodeCompletionBlock should not be called")
        }

        await fulfillment(of: [crossStateExp], timeout: 1)
        XCTAssertNil(onboardingState.activeNestedSwitchBrowserState)
        XCTAssertEqual(oauthFactory.resumeWebviewFactory.spyWebview.startInvokedCount, 0)
    }
}
