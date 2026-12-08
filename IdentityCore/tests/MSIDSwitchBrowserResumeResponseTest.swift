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

final class MSIDSwitchBrowserResumeResponseTest: XCTestCase 
{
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

    func testInit_whenValidMsalUrl_shouldCreateObject() throws
    {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=some_uri&code=some_code")!
        
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "msauth.com.microsoft.msaltestapp://auth", requestState: nil, context: nil)
        
        XCTAssertNotNil(response)
        XCTAssertEqual(response?.actionUri, "some_uri")
        XCTAssertEqual(response?.switchBrowserSessionToken, "some_code")
    }
    
    func testInit_whenValidBrokerUrl_shouldCreateObject() throws
    {
        let url = URL(string: "msauth://broker_bundle_id//switch_browser_resume?action_uri=some_uri&code=some_code")!
        
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "msauth://broker_bundle_id", requestState: nil, context: nil)
        
        XCTAssertNotNil(response)
        XCTAssertEqual(response?.actionUri, "some_uri")
        XCTAssertEqual(response?.switchBrowserSessionToken, "some_code")
    }
    
    func testInit_whenStateIsPresentInUrl_shouldCreateObject() throws
    {
        let url = URL(string: "msauth://broker_bundle_id//switch_browser_resume?action_uri=some_uri&code=some_code&state=c3RhdGU")!
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "msauth://broker_bundle_id", requestState: "state", context: nil)
        
        XCTAssertNotNil(response)
        XCTAssertEqual(response?.state, "c3RhdGU")
    }
    
    func testInit_whenInvalidUrl_shouldReturnNil() throws
    {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/abc?action_uri=some_uri&code=some_code")!
        
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "msauth.com.microsoft.msaltestapp://auth", requestState: nil, context: nil)
        
        XCTAssertNil(response)
    }
    
    func testInit_whenInvalidSchemeInUrl_shouldReturnNil() throws
    {
        let url = URL(string: "abc.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=some_uri&code=some_code")!
        
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "qwe://auth", requestState: nil, context: nil)
        
        XCTAssertNil(response)
    }
    
    func testInit_whenNoActionUri_shouldReturnNil() throws
    {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?code=some_code")!
        
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: url, redirectUri:"msauth.com.microsoft.msaltestapp://auth", requestState: nil, context: nil)) { error in
            XCTAssertEqual((error as NSError).code, MSIDErrorCode.serverInvalidResponse.rawValue)
            XCTAssertEqual((error as NSError).domain, MSIDOAuthErrorDomain)
            XCTAssertEqual((error as NSError).userInfo["MSIDErrorDescriptionKey"] as? String, "action_uri is nil.")
        }
    }
    
    func testInit_whenNoCode_shouldReturnNil() throws
    {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=some_uri")!
        
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: url, redirectUri:"msauth.com.microsoft.msaltestapp://auth", requestState: nil, context: nil)) { error in
            XCTAssertEqual((error as NSError).code, MSIDErrorCode.serverInvalidResponse.rawValue)
            XCTAssertEqual((error as NSError).domain, MSIDOAuthErrorDomain)
            XCTAssertEqual((error as NSError).userInfo["MSIDErrorDescriptionKey"] as? String, "code is nil.")
        }
    }
    
    func testInit_whenStateIsMissingFromUrl_shouldReturnNil() throws
    {
        let url = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=some_uri&code=some_code")!
        let response = try? MSIDSwitchBrowserResumeResponse(url: url, redirectUri: "msauth://broker_bundle_id", requestState: "state", context: nil)
        
        XCTAssertNil(response)
    }

    // MARK: - Nested Intune DUNA Resume Validation (Broker & Non-Broker)

    func testInit_whenNestedActiveStateMatchesForBrokerAndNonBroker_shouldCreateNestedResumeResponse() throws
    {
        let flightsOff = MSIDFlightManagerMockProvider()
        flightsOff.boolForKeyContainer = [
            MSID_FLIGHT_SUPPORT_DUNA_CBA: false,
            MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: false
        ]
        MSIDFlightManager.sharedInstance().flightProvider = flightsOff

        let redirectCases: [(redirectUri: String, urlString: String)] = [
            (
                "msauth://broker_bundle_id",
                "msauth://broker_bundle_id//switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=intune.opaque:state_123"
            ),
            (
                "msauth.com.microsoft.msaltestapp://auth",
                "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=intune.opaque:state_123"
            )
        ]

        for testCase in redirectCases
        {
            let params = MSIDInteractiveTokenRequestParameters()
            let onboardingState = params.ensureMobileOnboardingState()
            XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
            XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())
            XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "intune.opaque:state_123"))

            let response = try MSIDSwitchBrowserResumeResponse(url: URL(string: testCase.urlString)!,
                                                               redirectUri: testCase.redirectUri,
                                                               requestState: "outer-msal-state",
                                                               context: params)
            XCTAssertTrue(response.isNestedIntuneSwitchBrowser)
            XCTAssertTrue(response.useV2WebResponseHandling())
            XCTAssertEqual(response.state, "intune.opaque:state_123")
            XCTAssertEqual(response.switchBrowserSessionToken, "resume_code")
        }
    }

    func testInit_whenNestedStateMissingMismatchedOrUnsolicited_shouldRejectWithExpectedSubError()
    {
        let flightsOff = MSIDFlightManagerMockProvider()
        flightsOff.boolForKeyContainer = [
            MSID_FLIGHT_SUPPORT_DUNA_CBA: false,
            MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: false
        ]
        MSIDFlightManager.sharedInstance().flightProvider = flightsOff

        let params = MSIDInteractiveTokenRequestParameters()
        let onboardingState = params.ensureMobileOnboardingState()
        XCTAssertTrue(onboardingState.tryConsumeInitialAuthorizeOwnerHeaderSlot(withDecision: true))
        XCTAssertTrue(onboardingState.armNestedIntuneDunaIfEligible())
        XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "expected-nested-state"))

        // 1. Missing state on nested resume
        let missingStateURL = URL(string: "msauth://broker_bundle_id//switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code")!
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: missingStateURL,
                                                                 redirectUri: "msauth://broker_bundle_id",
                                                                 requestState: "outer-state",
                                                                 context: params)) { error in
            XCTAssertEqual((error as NSError).userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISSING)
        }

        // 2. Mismatched state on nested resume
        let wrongStateURL = URL(string: "msauth://broker_bundle_id//switch_browser_resume?action_uri=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Freprocess&code=resume_code&state=wrong-nested-state")!
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: wrongStateURL,
                                                                 redirectUri: "msauth://broker_bundle_id",
                                                                 requestState: "outer-state",
                                                                 context: params)) { error in
            XCTAssertEqual((error as NSError).userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH)
        }

        // 3. Unsolicited / replayed resume after activeNestedSwitchBrowserState was cleared must still validate state!
        onboardingState.clearActiveNestedSwitchBrowserState()
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: wrongStateURL,
                                                                 redirectUri: "msauth://broker_bundle_id",
                                                                 requestState: "outer-state",
                                                                 context: params)) { error in
            XCTAssertEqual((error as NSError).userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH)
        }

        // 4. Untrusted action_uri on nested resume
        XCTAssertTrue(onboardingState.beginNestedSwitchBrowser(withState: "expected-nested-state"))
        let badActionURL = URL(string: "msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?action_uri=https%3A%2F%2Fevil.contoso.com%2Freprocess&code=resume_code&state=expected-nested-state")!
        XCTAssertThrowsError(try MSIDSwitchBrowserResumeResponse(url: badActionURL,
                                                                 redirectUri: "msauth.com.microsoft.msaltestapp://auth",
                                                                 requestState: "outer-state",
                                                                 context: params)) { error in
            XCTAssertEqual((error as NSError).userInfo[MSIDOAuthSubErrorKey] as? String, MSID_SWITCH_BROWSER_SUB_ERROR_INVALID_ACTION_URI)
        }
    }
}
