//------------------------------------------------------------------------------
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
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.
//
//------------------------------------------------------------------------------

#import <XCTest/XCTest.h>
#import "MSIDAADWebviewFactory.h"
#import "MSIDTestIdentifiers.h"
#import "MSIDDeviceId.h"
#import "NSDictionary+MSIDTestUtil.h"
#import "MSIDWebWPJResponse.h"
#import "MSIDWebUpgradeRegResponse.h"
#import "MSIDWebMDMEnrollmentCompletionResponse.h"
#import "MSIDSignoutWebRequestConfiguration.h"
#import "MSIDWebOpenBrowserResponse.h"
#import "MSIDAadAuthorityCache.h"
#import "MSIDAadAuthorityCacheRecord.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDSwitchBrowserResponse.h"
#import "MSIDSwitchBrowserResumeResponse.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDConstants.h"
#import "MSIDAuthority+Internal.h"
#import "MSIDOpenIdProviderMetadata.h"
#import "MSIDTestParametersProvider.h"
#import "MSIDAuthorizeWebRequestConfiguration.h"
#import "MSIDClaimsRequest.h"
#import "MSIDPkce.h"
#import "MSIDWebAADAuthCodeResponse.h"
#import "MSIDCBAWebAADAuthResponse.h"
#import "MSIDBrokerConstants.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDConstants.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDCertAuthManager.h"
#import "MSIDMobileOnboardingState.h"
#import "MSIDWebviewConstants.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDB2CAuthority.h"
#if !MSID_EXCLUDE_WEBKIT
#import "MSIDAADOAuthEmbeddedWebviewController.h"
#endif

@interface MSIDAADWebviewFactoryTests : XCTestCase

@end

@implementation MSIDAADWebviewFactoryTests

// The DUNA tests below install a flight provider on a shared singleton; restore it so the override
// cannot leak into other tests in this bundle.
- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = nil;
    [super tearDown];
}

- (void)setUp {
    [super setUp];
    // Put setup code here. This method is called before the invocation of each test method in the class.
}

- (void)testAuthorizationParametersFromParameters_withValidParams_shouldContainAADConfiguration
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.promptType = MSIDPromptTypeLogin;
    
    NSDictionary *claimsJsonDictionary = @{@"id_token":@{@"given_name":@{@"essential":@YES}}};
    parameters.claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:nil];
    parameters.extraAuthorizeURLQueryParameters = @{ @"eqp1" : @"val1", @"eqp2" : @"val2" };
    parameters.loginHint = @"fakeuser@contoso.com";
    
    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];
    
    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    NSMutableDictionary *expectedQPs = [NSMutableDictionary dictionaryWithDictionary:
                                        @{
                                          @"client_id" : DEFAULT_TEST_CLIENT_ID,
                                          @"redirect_uri" : DEFAULT_TEST_REDIRECT_URI,
                                          @"response_type" : @"code",
                                          @"eqp1" : @"val1",
                                          @"eqp2" : @"val2",
                                          @"claims" : @"{\"id_token\":{\"given_name\":{\"essential\":true}}}",
                                          @"return-client-request-id" : @"true",
                                          @"client-request-id" : parameters.correlationId.UUIDString,
                                          @"login_hint" : @"fakeuser@contoso.com",
                                          @"state" : requestState.msidBase64UrlEncode,
                                          @"prompt" : @"login",
                                          @"haschrome" : @"1",
                                          @"scope" : @"scope1",
                                          @"x-app-name" : [MSIDTestRequireValueSentinel new],
                                          @"x-app-ver" : [MSIDTestRequireValueSentinel new],
                                          @"x-client-Ver" : [MSIDTestRequireValueSentinel new],
                                          @"code_challenge_method" : @"S256",
                                          @"code_challenge" : pkce.codeChallenge,
                                          @"X-AnchorMailbox" : [MSIDTestRequireValueSentinel new],
                                          }];
    [expectedQPs addEntriesFromDictionary:[MSIDDeviceId deviceId]];
#if TARGET_OS_IPHONE
    if ([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA])
    {
        expectedQPs[@"switch_browser"] = @"1";
    }
#endif
    
    XCTAssertTrue([expectedQPs compareAndPrintDiff:params]);
}

- (void)testAuthorizationParametersFromParameters_whenClidataPassedInExtraQPs_shouldIncludeClidataInParameters
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.promptType = MSIDPromptTypeLogin;
    parameters.extraAuthorizeURLQueryParameters = @{ @"eqp1" : @"val1", @"eqp2" : @"val2", MSID_OAUTH2_CLIENT_DATA_QUERY_PARAM : @"1" };
    parameters.loginHint = @"fakeuser@contoso.com";

    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];

    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    NSMutableDictionary *expectedQPs = [NSMutableDictionary dictionaryWithDictionary:
                                        @{
                                          @"client_id" : DEFAULT_TEST_CLIENT_ID,
                                          @"redirect_uri" : DEFAULT_TEST_REDIRECT_URI,
                                          @"response_type" : @"code",
                                          @"eqp1" : @"val1",
                                          @"eqp2" : @"val2",
                                          @"return-client-request-id" : @"true",
                                          @"client-request-id" : parameters.correlationId.UUIDString,
                                          @"login_hint" : @"fakeuser@contoso.com",
                                          @"state" : requestState.msidBase64UrlEncode,
                                          @"prompt" : @"login",
                                          @"haschrome" : @"1",
                                          @"scope" : @"scope1",
                                          @"x-app-name" : [MSIDTestRequireValueSentinel new],
                                          @"x-app-ver" : [MSIDTestRequireValueSentinel new],
                                          @"x-client-Ver" : [MSIDTestRequireValueSentinel new],
                                          @"code_challenge_method" : @"S256",
                                          @"code_challenge" : pkce.codeChallenge,
                                          @"X-AnchorMailbox" : [MSIDTestRequireValueSentinel new],
                                          MSID_OAUTH2_CLIENT_DATA_QUERY_PARAM : @"1",
                                          }];
    [expectedQPs addEntriesFromDictionary:[MSIDDeviceId deviceId]];
#if TARGET_OS_IPHONE
    if ([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA])
    {
        expectedQPs[@"switch_browser"] = @"1";
    }
#endif

    XCTAssertTrue([expectedQPs compareAndPrintDiff:params]);
}

- (void)testAuthorizationParametersFromParameters_whenClidataNotPassed_shouldNotIncludeClidataInParameters
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.promptType = MSIDPromptTypeLogin;
    parameters.loginHint = @"fakeuser@contoso.com";

    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];

    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    XCTAssertNil(params[MSID_OAUTH2_CLIENT_DATA_QUERY_PARAM]);
}

- (void)testWebViewConfiguration_whenNonPreferredNetworkAuthorityProvided_shouldSetPreferredAuthorityToConfiguration
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache sharedInstance];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"login.microsoftonline.com";
    [cache setObject:record forKey:@"login.windows.net"];

    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDAuthority *authority = [@"https://login.windows.net/common" aadAuthority];
    MSIDOpenIdProviderMetadata *metadata = [MSIDOpenIdProviderMetadata new];
    metadata.authorizationEndpoint = [NSURL URLWithString:@"https://login.windows.net/contoso.com/mypath/oauth/authorize"];
    authority.metadata = metadata;
    
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.authority = authority;

    MSIDAuthorizeWebRequestConfiguration *configuration = [factory authorizeWebRequestConfigurationWithRequestParameters:parameters];
    XCTAssertNotNil(configuration);
    XCTAssertEqualObjects(configuration.endRedirectUrl, parameters.redirectUri);
    
    NSURLComponents *startURLComponents = [NSURLComponents componentsWithURL:configuration.startURL resolvingAgainstBaseURL:NO];
    startURLComponents.query = nil;
    
    NSURL *expectedAuthorizationEndpoint = [NSURL URLWithString:@"https://login.microsoftonline.com/contoso.com/mypath/oauth/authorize"];
    XCTAssertEqualObjects(startURLComponents.URL, expectedAuthorizationEndpoint);
}

- (void)testAuthorizationParametersFromParameters_withInstanceAwareFlagSet_shouldSetInstanceAwareTrue
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.instanceAware = YES;
    
    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];
    
    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    NSMutableDictionary *expectedQPs = [NSMutableDictionary dictionaryWithDictionary:
                                        @{
                                          @"client_id" : DEFAULT_TEST_CLIENT_ID,
                                          @"redirect_uri" : DEFAULT_TEST_REDIRECT_URI,
                                          @"response_type" : @"code",
                                          @"return-client-request-id" : @"true",
                                          @"client-request-id" : parameters.correlationId.UUIDString,
                                          @"instance_aware" : @"true",
                                          @"state" : requestState.msidBase64UrlEncode,
                                          @"haschrome" : @"1",
                                          @"scope" : @"scope1",
                                          @"x-app-name" : [MSIDTestRequireValueSentinel new],
                                          @"x-app-ver" : [MSIDTestRequireValueSentinel new],
                                          @"x-client-Ver" : [MSIDTestRequireValueSentinel new],
                                          @"code_challenge_method" : @"S256",
                                          @"code_challenge" : pkce.codeChallenge,
                                          }];
    [expectedQPs addEntriesFromDictionary:[MSIDDeviceId deviceId]];
#if TARGET_OS_IPHONE
    if ([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA])
    {
        expectedQPs[@"switch_browser"] = @"1";
    }
#endif
    
    XCTAssertTrue([expectedQPs compareAndPrintDiff:params]);
}

- (void)testResponseWithURL_whenURLSchemeMsauthAndHostWPJ_shouldReturnWPJResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://wpj?app_link=link"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
}

#if AD_BROKER
- (void)testResponseWithURL_whenCBAFlightEnabledAndRedirectUriMismatch_shouldReturnNilAndError
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_ENABLE_CBA_OAUTH_RESPONSE_VALIDATION: @YES };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    NSString *requestState = @"expected-state";
    NSString *responseUrl = [NSString stringWithFormat:@"msauth://code/attacker-redirect?code=authcode&state=%@",
                             requestState.msidBase64UrlEncode];
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSError *error = nil;

    MSIDWebviewResponse *response = [factory oAuthResponseWithURL:[NSURL URLWithString:responseUrl]
                                                     requestState:requestState
                                               ignoreInvalidState:NO
                                                   endRedirectUri:@"msauth://code/expected-redirect"
                                                          context:nil
                                                            error:&error];

    XCTAssertNil(response);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.domain, MSIDOAuthErrorDomain);
    XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
}

- (void)testResponseWithURL_whenCBAFlightDisabledAndRedirectUriMismatch_shouldReturnLegacyCBAResponse
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_ENABLE_CBA_OAUTH_RESPONSE_VALIDATION: @NO };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    NSString *requestState = @"expected-state";
    NSString *responseUrl = [NSString stringWithFormat:@"msauth://code/legacy-redirect?code=authcode&state=%@",
                             requestState.msidBase64UrlEncode];
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSError *error = nil;

    MSIDWebviewResponse *response = [factory oAuthResponseWithURL:[NSURL URLWithString:responseUrl]
                                                     requestState:requestState
                                               ignoreInvalidState:NO
                                                   endRedirectUri:@"msauth://code/expected-redirect"
                                                          context:nil
                                                            error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDCBAWebAADAuthResponse.class]);
    XCTAssertNil(error);
}

#if (TARGET_OS_IPHONE || TARGET_OS_OSX) && !MSID_EXCLUDE_SYSTEMWV
- (void)testResponseWithResultURL_whenSafariCBARewritesOriginalRedirect_shouldValidateEffectiveRedirect
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{
        MSID_FLIGHT_ENABLE_CBA_OAUTH_RESPONSE_VALIDATION: @YES
    };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    MSIDCertAuthManager *certAuthManager = MSIDCertAuthManager.sharedInstance;
    BOOL originalUseAuthSession = certAuthManager.useAuthSession;
    NSString *originalRedirectPrefix = certAuthManager.redirectPrefix;
    NSString *originalRedirectScheme = certAuthManager.redirectScheme;

    certAuthManager.useAuthSession = NO;
    [certAuthManager setRedirectUriPrefix:@"msauth://code/" forScheme:@"msauth"];

    NSString *originalRedirectUri = @"msauth.com.microsoft.testapp://auth";
    NSString *effectiveRedirectUri = [certAuthManager effectiveRedirectUriForRedirectUri:originalRedirectUri];
    NSString *requestState = @"expected-state";
    NSString *responseUrl = [NSString stringWithFormat:@"%@?code=authcode&state=%@",
                             effectiveRedirectUri,
                             requestState.msidBase64UrlEncode];
    MSIDAuthorizeWebRequestConfiguration *configuration =
        [[MSIDAuthorizeWebRequestConfiguration alloc] initWithStartURL:[NSURL URLWithString:@"https://login.contoso.com/authorize"]
                                                        endRedirectUri:originalRedirectUri
                                                                  pkce:nil
                                                                 state:requestState
                                                    ignoreInvalidState:NO
                                                            ssoContext:nil];
    NSError *error = nil;

    MSIDWebviewResponse *response = [configuration responseWithResultURL:[NSURL URLWithString:responseUrl]
                                                                 factory:[MSIDAADWebviewFactory new]
                                                                 context:nil
                                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDCBAWebAADAuthResponse.class]);
    XCTAssertEqualObjects(((MSIDCBAWebAADAuthResponse *)response).redirectUri, effectiveRedirectUri);
    XCTAssertNil(error);

    certAuthManager.useAuthSession = originalUseAuthSession;
    [certAuthManager setValue:originalRedirectPrefix forKey:@"redirectPrefix"];
    [certAuthManager setValue:originalRedirectScheme forKey:@"redirectScheme"];
}
#endif
#endif

- (void)testResponseWithURL_whenURLSchemeMsauthAndHostUpgradeReg_shouldReturnUpgradeRegResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    NSString *responseUrl = @"msauth://upgradeReg?username=XXX@upn.com&client_info=eyJ1aWQiOiI5ZjQ4ODBkOC04MGJhLTRjNDAtOTdiYy1mN2EyM2M3MDMwODQiLCJ1dGlkIjoiZjY0NWFkOTItZTM4ZC00ZDFhLWI1MTAtZDFiMDlhNzRhOGNhIn0";
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:responseUrl]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebUpgradeRegResponse.class]);
    MSIDWebUpgradeRegResponse *upgradeResponse = (MSIDWebUpgradeRegResponse *)response;
    XCTAssertEqualObjects(upgradeResponse.upn, @"XXX@upn.com");
    XCTAssertNotNil(upgradeResponse.clientInfo, @"clientInfo should be valid");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.uid, @"9f4880d8-80ba-4c40-97bc-f7a23c703084");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.utid, @"f645ad92-e38d-4d1a-b510-d1b09a74a8ca");
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenURLSchemeMsauthAndHostUpgradeRegWithDifferentCapitalLetters_shouldReturnUpgradeRegResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    NSString *responseUrl = @"msauth://UpGrAdEreg?username=XXX@upn.com&client_info=eyJ1aWQiOiI5ZjQ4ODBkOC04MGJhLTRjNDAtOTdiYy1mN2EyM2M3MDMwODQiLCJ1dGlkIjoiZjY0NWFkOTItZTM4ZC00ZDFhLWI1MTAtZDFiMDlhNzRhOGNhIn0";
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:responseUrl]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebUpgradeRegResponse.class]);
    MSIDWebUpgradeRegResponse *upgradeResponse = (MSIDWebUpgradeRegResponse *)response;
    XCTAssertEqualObjects(upgradeResponse.upn, @"XXX@upn.com");
    XCTAssertNotNil(upgradeResponse.clientInfo, @"clientInfo should be valid");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.uid, @"9f4880d8-80ba-4c40-97bc-f7a23c703084");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.utid, @"f645ad92-e38d-4d1a-b510-d1b09a74a8ca");
    XCTAssertNil(error);
}

#pragma mark - MDM enrollment completion

- (void)testResponseWithURL_whenURLSchemeMsauthAndHostMDMEnrollmentComplete_shouldReturnMDMEnrollmentCompletionResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://in_app_enrollment_complete?status=success"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDWebMDMEnrollmentCompletionResponse.class]);
    MSIDWebMDMEnrollmentCompletionResponse *mdmResponse = (MSIDWebMDMEnrollmentCompletionResponse *)response;
    XCTAssertEqualObjects(mdmResponse.status, @"success");
    XCTAssertTrue(mdmResponse.isSuccess);
    XCTAssertNil(mdmResponse.errorUrl);
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenMDMEnrollmentCompleteStatusIsCheckInTimedOut_shouldReturnMDMResponseWithIsSuccessYES
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://in_app_enrollment_complete?status=check_in_timed_out"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDWebMDMEnrollmentCompletionResponse.class]);
    MSIDWebMDMEnrollmentCompletionResponse *mdmResponse = (MSIDWebMDMEnrollmentCompletionResponse *)response;
    XCTAssertEqualObjects(mdmResponse.status, @"check_in_timed_out");
    XCTAssertTrue(mdmResponse.isSuccess, @"check_in_timed_out is contractually a success status.");
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenMDMEnrollmentCompleteStatusIsFailed_shouldReturnMDMResponseWithIsSuccessNO
{
    // Verifies the factory routes to MDM-completion regardless of the status value;
    // status interpretation (success vs. failure) is the response's responsibility, not the factory's.
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://in_app_enrollment_complete?status=failed"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDWebMDMEnrollmentCompletionResponse.class]);
    MSIDWebMDMEnrollmentCompletionResponse *mdmResponse = (MSIDWebMDMEnrollmentCompletionResponse *)response;
    XCTAssertEqualObjects(mdmResponse.status, @"failed");
    XCTAssertFalse(mdmResponse.isSuccess);
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenMDMEnrollmentCompleteHasErrorUrl_shouldExtractErrorUrl
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    NSError *error = nil;
    NSString *responseUrl = @"msauth://in_app_enrollment_complete?status=failed&errorUrl=https%3A%2F%2Flogin.microsoftonline.com%2Ferror";
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:responseUrl]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDWebMDMEnrollmentCompletionResponse.class]);
    MSIDWebMDMEnrollmentCompletionResponse *mdmResponse = (MSIDWebMDMEnrollmentCompletionResponse *)response;
    XCTAssertEqualObjects(mdmResponse.errorUrl, @"https://login.microsoftonline.com/error");
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenURLSchemeMsauthAndHostMDMEnrollmentCompleteWithDifferentCapitalLetters_shouldReturnMDMResponse
{
    // Mirrors the existing UpgradeReg case-insensitive test; the host check is case-insensitive
    // per MSIDWebMDMEnrollmentCompletionResponse's isEnrollmentCompletionResponse: implementation.
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://In_App_Enrollment_Complete?status=success"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];

    XCTAssertTrue([response isKindOfClass:MSIDWebMDMEnrollmentCompletionResponse.class]);
    MSIDWebMDMEnrollmentCompletionResponse *mdmResponse = (MSIDWebMDMEnrollmentCompletionResponse *)response;
    XCTAssertEqualObjects(mdmResponse.status, @"success");
    XCTAssertTrue(mdmResponse.isSuccess);
    XCTAssertNil(error);
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_shouldReturnWPJResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"msauth.com.microsoft.myapp://auth/msauth/wpj?app_link=app.link&username=XXX@upn.com&token_protection_required=true"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertTrue(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_withStrongerAuthFalse_shouldReturnUseStrongerAuthFalse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"msauth.com.microsoft.myapp://auth/msauth/wpj?app_link=app.link&username=XXX@upn.com&token_protection_required=false"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertFalse(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_withStrongerAuthEqualsTRUE_shouldReturnUseStrongerAuthFalse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"msauth.com.microsoft.myapp://auth/msauth/wpj?app_link=app.link&username=XXX@upn.com&token_protection_required=TRUE"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertFalse(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_withStrongerAuthNotExist_shouldReturnUseStrongerAuthFalse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"msauth.com.microsoft.myapp://auth/msauth/wpj?app_link=app.link&username=XXX@upn.com"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertFalse(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenBrokerUpgradeRegResponseInSystemBrowser_shouldReturnUpgradeRegResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"msauth.com.microsoft.myapp://auth/msauth/upgradeReg?username=XXX@upn.com&client_info=eyJ1aWQiOiI5ZjQ4ODBkOC04MGJhLTRjNDAtOTdiYy1mN2EyM2M3MDMwODQiLCJ1dGlkIjoiZjY0NWFkOTItZTM4ZC00ZDFhLWI1MTAtZDFiMDlhNzRhOGNhIn0"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebUpgradeRegResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebUpgradeRegResponse *upgradeResponse = (MSIDWebUpgradeRegResponse *)response;
    XCTAssertEqualObjects(upgradeResponse.upn, @"XXX@upn.com");
    XCTAssertNotNil(upgradeResponse.clientInfo, @"clientInfo should be valid");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.uid, @"9f4880d8-80ba-4c40-97bc-f7a23c703084");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.utid, @"f645ad92-e38d-4d1a-b510-d1b09a74a8ca");
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_andLocalhostRedirectUri_shouldReturnWPJResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"https://localhost/msauth/wpj?app_link=app.link&username=XXX@upn.com&token_protection_required=true"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertTrue(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenBrokerUpgradeResponseInSystemBrowser_andLocalhostRedirectUri_shouldReturnUpgradeRegResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"https://localhost/msauth/upgradeReg?username=XXX@upn.com&client_info=eyJ1aWQiOiI5ZjQ4ODBkOC04MGJhLTRjNDAtOTdiYy1mN2EyM2M3MDMwODQiLCJ1dGlkIjoiZjY0NWFkOTItZTM4ZC00ZDFhLWI1MTAtZDFiMDlhNzRhOGNhIn0"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebUpgradeRegResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebUpgradeRegResponse *upgradeResponse = (MSIDWebUpgradeRegResponse *)response;
    XCTAssertEqualObjects(upgradeResponse.upn, @"XXX@upn.com");
    XCTAssertNotNil(upgradeResponse.clientInfo, @"clientInfo should be valid");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.uid, @"9f4880d8-80ba-4c40-97bc-f7a23c703084");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.utid, @"f645ad92-e38d-4d1a-b510-d1b09a74a8ca");
}

- (void)testResponseWithURL_whenBrokerUpgradeWithDifferentCasesInSystemBrowser_andLocalhostRedirectUri_shouldReturnUpgradeRegResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"https://localhost/msauth/uPgRaderEg?username=XXX@upn.com&client_info=eyJ1aWQiOiI5ZjQ4ODBkOC04MGJhLTRjNDAtOTdiYy1mN2EyM2M3MDMwODQiLCJ1dGlkIjoiZjY0NWFkOTItZTM4ZC00ZDFhLWI1MTAtZDFiMDlhNzRhOGNhIn0"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebUpgradeRegResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebUpgradeRegResponse *upgradeResponse = (MSIDWebUpgradeRegResponse *)response;
    XCTAssertEqualObjects(upgradeResponse.upn, @"XXX@upn.com");
    XCTAssertNotNil(upgradeResponse.clientInfo, @"clientInfo should be valid");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.uid, @"9f4880d8-80ba-4c40-97bc-f7a23c703084");
    XCTAssertEqualObjects(upgradeResponse.clientInfo.utid, @"f645ad92-e38d-4d1a-b510-d1b09a74a8ca");
}

- (void)testResponseWithURL_whenBrokerInstallResponseInSystemBrowser_andRedirectUriEndingInSlash_shouldReturnWPJResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    
    NSURL *url = [NSURL URLWithString:@"https://localhost//msauth/wpj?app_link=app.link&username=XXX@upn.com&token_protection_required=true"];
    __auto_type response = [factory oAuthResponseWithURL:url requestState:nil ignoreInvalidState:YES endRedirectUri:nil context:nil error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebWPJResponse.class]);
    XCTAssertNil(error);
    
    MSIDWebWPJResponse *wpjResponse = (MSIDWebWPJResponse *)response;
    XCTAssertEqualObjects(wpjResponse.appInstallLink, @"app.link");
    XCTAssertEqualObjects(wpjResponse.upn, @"XXX@upn.com");
    XCTAssertTrue(wpjResponse.tokenProtectionRequired);
}

- (void)testResponseWithURL_whenURLSchemeNotMsauth_shouldReturnAADAuthResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"redirecturi://somepayload?code=authcode&cloud_instance_host_name=somename"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebAADAuthCodeResponse.class]);
    XCTAssertNil(error);
}


- (void)testResponseWithURL_whenURLSchemeBrowser_shouldReturnBrowserResponse
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"browser://somehost"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertTrue([response isKindOfClass:MSIDWebOpenBrowserResponse.class]);
    XCTAssertNil(error);
}

- (void)testAuthorizationParametersFromParameters_whenNestedAuthParametersMissing_shouldNotBeIncluded
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.instanceAware = YES;
    parameters.nestedAuthBrokerClientId = nil;
    parameters.nestedAuthBrokerRedirectUri = nil;

    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];

    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_CLIENT_ID]);
    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_REDIRECT_URI]);
}

- (void)testAuthorizationParametersFromParameters_whenNestedAuthParametersIncomplete1_shouldNotBeIncluded
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.instanceAware = YES;
    parameters.nestedAuthBrokerClientId = @"123-456-7890-123";
    parameters.nestedAuthBrokerRedirectUri = nil;

    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];

    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_CLIENT_ID]);
    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_REDIRECT_URI]);
}

- (void)testAuthorizationParametersFromParameters_whenNestedAuthParametersIncomplete2_shouldNotBeIncluded
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.instanceAware = YES;
    parameters.nestedAuthBrokerClientId = nil;
    parameters.nestedAuthBrokerRedirectUri = @"msauth.com.app.id://auth";

    NSString *requestState = @"state";
    MSIDPkce *pkce = [MSIDPkce new];

    NSDictionary *params = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:requestState];

    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_CLIENT_ID]);
    XCTAssertFalse([[params allKeys] containsObject:MSID_NESTED_AUTH_BROKER_REDIRECT_URI]);
}

- (void)testWebViewConfiguration_whenNestedAuth_shouldSetEndUrlToNestedRedirectUri
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache sharedInstance];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"login.microsoftonline.com";
    [cache setObject:record forKey:@"login.windows.net"];

    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    MSIDAuthority *authority = [@"https://login.windows.net/common" aadAuthority];
    MSIDOpenIdProviderMetadata *metadata = [MSIDOpenIdProviderMetadata new];
    metadata.authorizationEndpoint = [NSURL URLWithString:@"https://login.windows.net/contoso.com/mypath/oauth/authorize"];
    authority.metadata = metadata;

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.authority = authority;
    parameters.nestedAuthBrokerClientId = @"123-456-7890-123";
    parameters.nestedAuthBrokerRedirectUri = @"msauth.com.app.id://auth";

    MSIDAuthorizeWebRequestConfiguration *configuration = [factory authorizeWebRequestConfigurationWithRequestParameters:parameters];
    XCTAssertNotNil(configuration);
    XCTAssertEqualObjects(configuration.endRedirectUrl, parameters.nestedAuthBrokerRedirectUri);
}

#if AD_BROKER
- (void)testResponseWithURL_whenReceivedSSONonceRedirect_shouldReturnError
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?response_type=code&redirect_uri=msauth.com.microsoft.SomeApp%3A%2F%2Fauth&sso_nonce=SERVER_SSO_NONCE"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertNil(response);
    XCTAssertNotNil(error);
    XCTAssertNotNil(error.userInfo);
    XCTAssertNotNil(MSID_SSO_NONCE_QUERY_PARAM_KEY);
    XCTAssertNotNil(error.userInfo[MSID_SSO_NONCE_QUERY_PARAM_KEY]);
    XCTAssertEqualObjects(error.userInfo[MSID_SSO_NONCE_QUERY_PARAM_KEY], @"SERVER_SSO_NONCE");
}

- (void)testResponseWithURL_whenReceivedRetryUrlButInvalidStatus_shouldReturnNilAndErrorJITRetryRequired
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://compliance_status?status=7854"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertNil(response);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorJITUnknownStatusWebCP);
}

- (void)testResponseWithURL_whenReceivedRetryUrl_shouldReturnNilAndErrorJITRetryRequired
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    
    NSError *error = nil;
    __auto_type response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth://compliance_status?status=4"]
                                            requestState:nil
                                      ignoreInvalidState:NO
                                          endRedirectUri:nil
                                                 context:nil
                                                   error:&error];
    
    XCTAssertNil(response);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorJITRetryRequired);
}

#endif
#pragma mark - switch_browser (DUNA) response errors

// The factory previously constructed both switch-browser response types with error:nil, so every
// initializer failure was discarded. Two consequences, both covered below:
//   1. The sub-errors identifying WHY a response was rejected never reached the caller.
//   2. A malformed switch-browser URL could fall through and be accepted as an ordinary auth-code
//      response - a missing action_uri with a present code is the concrete case.

- (MSIDFlightManagerMockProvider *)enableDUNAFlights
{
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    // Both flights, not just MSID_FLIGHT_SUPPORT_DUNA_CBA. State validation inside
    // MSIDSwitchBrowserResponse is gated separately on MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA, and the mock
    // provider returns NO for any key absent from boolForKeyContainer -- so leaving it out silently
    // disabled state validation and made the mismatch test assert nothing.
    provider.boolForKeyContainer = @{
        MSID_FLIGHT_SUPPORT_DUNA_CBA: @YES,
        MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: @YES,
    };
    MSIDFlightManager.sharedInstance.flightProvider = provider;
    return provider;
}

- (NSError *)errorForSwitchBrowserURLString:(NSString *)urlString
                               requestState:(NSString *)requestState
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSError *error = nil;
    MSIDWebviewResponse *response = [factory oAuthResponseWithURL:[NSURL URLWithString:urlString]
                                                     requestState:requestState
                                               ignoreInvalidState:NO
                                                   endRedirectUri:@"msauth.com.microsoft.msaltestapp://auth"
                                                          context:nil
                                                            error:&error];
    XCTAssertNil(response);
    return error;
}

- (void)testOAuthResponseWithURL_whenSwitchBrowserMissingActionUri_shouldReturnSubError_andNotFallThrough
{
    [self enableDUNAFlights];

    // Carries a code but no action_uri. Before the fix this fell through to the generic auth-code
    // response and the malformed switch-browser URL was accepted.
    NSError *error = [self errorForSwitchBrowserURLString:@"msauth.com.microsoft.msaltestapp://auth/switch_browser?code=some_code"
                                            requestState:nil];

    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDOAuthSubErrorKey], MSID_SWITCH_BROWSER_SUB_ERROR_MISSING_ACTION_URI);
}

- (void)testOAuthResponseWithURL_whenSwitchBrowserMissingCode_shouldReturnSubError
{
    [self enableDUNAFlights];

    NSError *error = [self errorForSwitchBrowserURLString:@"msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=some_uri"
                                            requestState:nil];

    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDOAuthSubErrorKey], MSID_SWITCH_BROWSER_SUB_ERROR_MISSING_CODE);
}

- (void)testOAuthResponseWithURL_whenSwitchBrowserResumeMissingActionUri_shouldReturnSubError
{
    [self enableDUNAFlights];

    // The resume operation is a separate response class and was equally affected.
    NSError *error = [self errorForSwitchBrowserURLString:@"msauth.com.microsoft.msaltestapp://auth/switch_browser_resume?code=some_code"
                                            requestState:nil];

    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDOAuthSubErrorKey], MSID_SWITCH_BROWSER_SUB_ERROR_MISSING_ACTION_URI);
}

- (void)testOAuthResponseWithURL_whenSwitchBrowserStateMismatches_shouldReturnMismatchSubError
{
    [self enableDUNAFlights];

    // Asserting the flight is actually on: a skip-if-off guard here would make the whole test a no-op
    // if the helper ever stops enabling it, which is exactly the failure this test previously had.
    XCTAssertTrue([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA],
                  @"State validation must be flighted on, otherwise there is no mismatch to surface.");

    // base64url("some_other_state") does not decode to "state".
    NSError *error = [self errorForSwitchBrowserURLString:@"msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=some_uri&code=some_code&state=c29tZV9vdGhlcl9zdGF0ZQ"
                                            requestState:@"state"];

    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDOAuthSubErrorKey], MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH);
}

- (void)testOAuthResponseWithURL_whenValidSwitchBrowserUrl_shouldStillReturnResponse
{
    [self enableDUNAFlights];

    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSError *error = nil;
    MSIDWebviewResponse *response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth.com.microsoft.msaltestapp://auth/switch_browser?action_uri=some_uri&code=some_code"]
                                                     requestState:nil
                                               ignoreInvalidState:NO
                                                   endRedirectUri:@"msauth.com.microsoft.msaltestapp://auth"
                                                          context:nil
                                                            error:&error];

    XCTAssertNil(error);
    XCTAssertTrue([response isKindOfClass:MSIDSwitchBrowserResponse.class]);
}

- (void)testOAuthResponseWithURL_whenNotASwitchBrowserUrl_shouldFallThroughUnaffected
{
    [self enableDUNAFlights];

    // Guarding on isDUNAActionUrl: keeps ordinary auth-code URLs on their existing path; this is the
    // regression the narrower gate exists to prevent.
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSError *error = nil;
    MSIDWebviewResponse *response = [factory oAuthResponseWithURL:[NSURL URLWithString:@"msauth.com.microsoft.msaltestapp://auth?code=some_code"]
                                                     requestState:nil
                                               ignoreInvalidState:NO
                                                   endRedirectUri:@"msauth.com.microsoft.msaltestapp://auth"
                                                          context:nil
                                                            error:&error];

    XCTAssertNil(error);
    XCTAssertNotNil(response);
    XCTAssertFalse([response isKindOfClass:MSIDSwitchBrowserResponse.class]);
}

#pragma mark - Mobile Onboarding EwvOwner & Nested Intune DUNA (Broker & Non-Broker)

- (MSIDInteractiveTokenRequestParameters *)interactiveParametersForBroker:(BOOL)isBroker
                                                                authority:(MSIDAuthority *)authority
                                                              endpointURL:(NSString *)endpointURL
{
    MSIDOpenIdProviderMetadata *metadata = [MSIDOpenIdProviderMetadata new];
    metadata.authorizationEndpoint = [NSURL URLWithString:endpointURL];
    authority.metadata = metadata;

    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.authority = authority;
    parameters.clientId = @"target-app-client-id";
    parameters.redirectUri = isBroker ? @"msauth://com.microsoft.azureauthenticator" : @"msauth.com.contoso.app://auth";
    parameters.requestType = isBroker ? MSIDRequestLocalType : MSIDRequestBrokeredType;
    parameters.customWebviewHeaders = @{
        MSID_REFRESH_TOKEN_CREDENTIAL: @"prt-cred",
        @"Sec-MS-AppId": @"caller-forged-app-id"
    };
    return parameters;
}

- (void)testAuthorizeWebRequestConfiguration_whenBrokerAndNonBrokerEligible_shouldStampOwnerAppIdOnceAndStripCustomHeader
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    for (NSNumber *brokerFlag in @[@YES, @NO])
    {
        MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
        MSIDInteractiveTokenRequestParameters *parameters = [self interactiveParametersForBroker:brokerFlag.boolValue
                                                                                       authority:authority
                                                                                     endpointURL:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];

        MSIDAuthorizeWebRequestConfiguration *config = [factory authorizeWebRequestConfigurationWithRequestParameters:parameters];
        XCTAssertNotNil(config);
        XCTAssertTrue(parameters.mobileOnboardingState.hasRecordedInitialAuthorizeOwnerDecision);
        XCTAssertTrue(parameters.mobileOnboardingState.isEwvOwnerProtocolEnabled);
        XCTAssertEqualObjects(config.initialAuthorizeURL, config.startURL);
        XCTAssertEqualObjects(config.customHeaders, (@{MSID_REFRESH_TOKEN_CREDENTIAL: @"prt-cred"}));
        XCTAssertEqualObjects([config consumePendingInitialAuthorizeOwnerAppId], @"target-app-client-id");
        XCTAssertNil([config consumePendingInitialAuthorizeOwnerAppId]);

        // A second configuration created on the same onboarding session must not re-stamp Sec-MS-AppId.
        MSIDAuthorizeWebRequestConfiguration *secondConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:parameters];
        XCTAssertNil([secondConfig consumePendingInitialAuthorizeOwnerAppId]);
    }
}

- (void)testAuthorizeWebRequestConfiguration_whenBrokerNestedAuthOrNonAADOrNonHTTPS_shouldDisableEwvOwnerHeader
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    // 1. Broker Nested App Auth (NAA) must not stamp Sec-MS-AppId.
    MSIDInteractiveTokenRequestParameters *naaParams = [self interactiveParametersForBroker:YES
                                                                                  authority:[@"https://login.microsoftonline.com/common" aadAuthority]
                                                                                endpointURL:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    naaParams.nestedAuthBrokerClientId = @"hub-broker-client-id";
    naaParams.nestedAuthBrokerRedirectUri = @"msauth.com.hub.app://auth";

    MSIDAuthorizeWebRequestConfiguration *naaConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:naaParams];
    XCTAssertNil([naaConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertTrue(naaParams.mobileOnboardingState.hasRecordedInitialAuthorizeOwnerDecision);
    XCTAssertFalse(naaParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);

    // 2. Non-HTTPS endpoint must not stamp Sec-MS-AppId.
    MSIDInteractiveTokenRequestParameters *httpParams = [self interactiveParametersForBroker:NO
                                                                                   authority:[@"https://login.microsoftonline.com/common" aadAuthority]
                                                                                 endpointURL:@"http://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    MSIDAuthorizeWebRequestConfiguration *httpConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:httpParams];
    XCTAssertNil([httpConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertFalse(httpParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);

    // 3. Non-AAD (B2C) authority must not stamp Sec-MS-AppId.
    NSURL *b2cURL = [NSURL URLWithString:@"https://login.microsoftonline.com/tfp/contoso.onmicrosoft.com/B2C_1_signupsignin"];
    MSIDB2CAuthority *b2cAuthority = [[MSIDB2CAuthority alloc] initWithURL:b2cURL validateFormat:NO context:nil error:nil];
    MSIDInteractiveTokenRequestParameters *b2cParams = [self interactiveParametersForBroker:NO
                                                                                  authority:b2cAuthority
                                                                                endpointURL:@"https://login.microsoftonline.com/tfp/contoso.onmicrosoft.com/B2C_1_signupsignin/oauth2/v2.0/authorize"];
    MSIDAuthorizeWebRequestConfiguration *b2cConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:b2cParams];
    XCTAssertNil([b2cConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertFalse(b2cParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);
}

- (void)testAuthorizeWebRequestConfiguration_whenKillSwitchFlightEnabledGloballyOrByTenant_shouldDisableEwvOwnerHeader
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];

    // 1. Global kill switch
    MSIDFlightManagerMockProvider *globalKillSwitch = [MSIDFlightManagerMockProvider new];
    globalKillSwitch.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_EWV_OWNER_HEADER: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = globalKillSwitch;

    MSIDInteractiveTokenRequestParameters *globalParams = [self interactiveParametersForBroker:YES
                                                                                     authority:[@"https://login.microsoftonline.com/common" aadAuthority]
                                                                                   endpointURL:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    MSIDAuthorizeWebRequestConfiguration *globalConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:globalParams];
    XCTAssertNil([globalConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertFalse(globalParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);
    MSIDFlightManager.sharedInstance.flightProvider = nil;

    // 2. Tenant kill switch via accountIdentifier.utid (when authority is /common)
    NSString *utidTenant = @"11111111-2222-3333-4444-555555555555";
    MSIDFlightManager *utidFlightManager = [MSIDFlightManager sharedInstanceByQueryKey:utidTenant
                                                                               keyType:MSIDFlightManagerQueryKeyTypeTenantId];
    MSIDFlightManagerMockProvider *tenantKillSwitch = [MSIDFlightManagerMockProvider new];
    tenantKillSwitch.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_EWV_OWNER_HEADER: @YES};
    utidFlightManager.flightProvider = tenantKillSwitch;

    MSIDInteractiveTokenRequestParameters *utidParams = [self interactiveParametersForBroker:YES
                                                                                   authority:[@"https://login.microsoftonline.com/common" aadAuthority]
                                                                                 endpointURL:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    utidParams.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"user@contoso.com"
                                                                          homeAccountId:[NSString stringWithFormat:@"uid.%@", utidTenant]];
    MSIDAuthorizeWebRequestConfiguration *utidConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:utidParams];
    XCTAssertNil([utidConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertFalse(utidParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);
    utidFlightManager.flightProvider = nil;

    // 3. Tenant kill switch via authority.realm
    NSString *realmTenant = @"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
    MSIDFlightManager *realmFlightManager = [MSIDFlightManager sharedInstanceByQueryKey:realmTenant
                                                                                keyType:MSIDFlightManagerQueryKeyTypeTenantId];
    realmFlightManager.flightProvider = tenantKillSwitch;

    NSString *realmAuthorityString = [NSString stringWithFormat:@"https://login.microsoftonline.com/%@", realmTenant];
    MSIDInteractiveTokenRequestParameters *realmParams = [self interactiveParametersForBroker:NO
                                                                                    authority:[realmAuthorityString aadAuthority]
                                                                                  endpointURL:[NSString stringWithFormat:@"%@/oauth2/v2.0/authorize", realmAuthorityString]];
    MSIDAuthorizeWebRequestConfiguration *realmConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:realmParams];
    XCTAssertNil([realmConfig consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertFalse(realmParams.mobileOnboardingState.isEwvOwnerProtocolEnabled);
    realmFlightManager.flightProvider = nil;

    // 4. Per-tenant DUNA flight via authority.realm when accountIdentifier is nil (first-time sign-in)
    MSIDFlightManagerMockProvider *globalDunaOff = [MSIDFlightManagerMockProvider new];
    globalDunaOff.boolForKeyContainer = @{MSID_FLIGHT_SUPPORT_DUNA_CBA: @NO};
    MSIDFlightManager.sharedInstance.flightProvider = globalDunaOff;

    MSIDFlightManagerMockProvider *tenantDunaOn = [MSIDFlightManagerMockProvider new];
    tenantDunaOn.boolForKeyContainer = @{MSID_FLIGHT_SUPPORT_DUNA_CBA: @YES};
    realmFlightManager.flightProvider = tenantDunaOn;

    MSIDInteractiveTokenRequestParameters *firstSignInParams = [self interactiveParametersForBroker:NO
                                                                                          authority:[realmAuthorityString aadAuthority]
                                                                                        endpointURL:[NSString stringWithFormat:@"%@/oauth2/v2.0/authorize", realmAuthorityString]];
    firstSignInParams.accountIdentifier = nil;
    MSIDAuthorizeWebRequestConfiguration *firstSignInConfig = [factory authorizeWebRequestConfigurationWithRequestParameters:firstSignInParams];
    XCTAssertEqualObjects([firstSignInConfig.initialAuthorizeURL msidQueryParameters][MSID_BROWSER_RESPONSE_SWITCH_BROWSER], @"1");

    realmFlightManager.flightProvider = nil;
    MSIDFlightManager.sharedInstance.flightProvider = nil;
}

#if !MSID_EXCLUDE_WEBKIT
- (void)testEmbeddedWebviewFromConfiguration_whenPendingOwnerAppIdPresent_shouldConsumeOnceAndTransferInitialAuthorizeURL
{
    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    MSIDInteractiveTokenRequestParameters *parameters = [self interactiveParametersForBroker:YES
                                                                                   authority:[@"https://login.microsoftonline.com/common" aadAuthority]
                                                                                 endpointURL:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    MSIDAuthorizeWebRequestConfiguration *config = [factory authorizeWebRequestConfigurationWithRequestParameters:parameters];

    NSObject<MSIDWebviewInteracting> *webview = [factory embeddedWebviewFromConfiguration:config
                                                                            customWebview:nil
                                                     externalDecidePolicyForBrowserAction:nil
                                                                                  context:parameters];
    XCTAssertTrue([webview isKindOfClass:MSIDAADOAuthEmbeddedWebviewController.class]);
    MSIDAADOAuthEmbeddedWebviewController *controller = (MSIDAADOAuthEmbeddedWebviewController *)webview;
    XCTAssertEqualObjects(controller.initialAuthorizeURL, config.startURL);
    XCTAssertNil([config consumePendingInitialAuthorizeOwnerAppId]);
    XCTAssertNil(controller.customHeaders[MSID_EWV_OWNER_APP_ID_HEADER_NAME]);
}
#endif

- (void)testOAuthResponseWithURL_whenNestedIntuneDunaArmedWithoutGlobalDUNAFlight_shouldRouteBrokerAndNonBrokerSwitchBrowserAndResume
{
    // Outer /common has NO global or tenant MSID_FLIGHT_SUPPORT_DUNA_CBA enabled.
    MSIDFlightManagerMockProvider *flightsOff = [MSIDFlightManagerMockProvider new];
    flightsOff.boolForKeyContainer = @{
        MSID_FLIGHT_SUPPORT_DUNA_CBA: @NO,
        MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA: @NO
    };
    MSIDFlightManager.sharedInstance.flightProvider = flightsOff;

    MSIDAADWebviewFactory *factory = [MSIDAADWebviewFactory new];
    NSDictionary<NSString *, NSString *> *redirectConfigs = @{
        @"msauth://com.microsoft.azureauthenticator": @"msauth://com.microsoft.azureauthenticator//switch_browser",
        @"msauth.com.microsoft.msaltestapp://auth": @"msauth.com.microsoft.msaltestapp://auth/switch_browser"
    };

    for (NSString *endRedirectUri in redirectConfigs)
    {
        NSString *switchPrefix = redirectConfigs[endRedirectUri];
        NSString *resumePrefix = [switchPrefix stringByAppendingString:@"_resume"];

        MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
        parameters.authority = [@"https://login.microsoftonline.com/common" aadAuthority];
        MSIDMobileOnboardingState *onboardingState = [parameters ensureMobileOnboardingState];
        XCTAssertTrue([onboardingState tryConsumeInitialAuthorizeOwnerHeaderSlotWithDecision:YES]);
        XCTAssertTrue([onboardingState armNestedIntuneDunaIfEligible]);

        // 1. Nested switch_browser with opaque non-base64 Intune state & strict-HTTPS AAD action_uri
        NSString *switchURLString = [NSString stringWithFormat:@"%@?action_uri=https%%3A%%2F%%2Flogin.microsoftonline.com%%2Fcommon%%2Ffederation%%2Foauth2&code=duna_code&state=opaque-intune-state", switchPrefix];
        NSError *switchError = nil;
        MSIDWebviewResponse *switchResponse = [factory oAuthResponseWithURL:[NSURL URLWithString:switchURLString]
                                                               requestState:@"outer-msal-state"
                                                         ignoreInvalidState:NO
                                                             endRedirectUri:endRedirectUri
                                                                    context:parameters
                                                                      error:&switchError];
        XCTAssertNotNil(switchResponse);
        XCTAssertNil(switchError);
        XCTAssertTrue([switchResponse isKindOfClass:MSIDSwitchBrowserResponse.class]);
        MSIDSwitchBrowserResponse *typedSwitch = (MSIDSwitchBrowserResponse *)switchResponse;
        XCTAssertTrue(typedSwitch.isNestedIntuneSwitchBrowser);
        XCTAssertTrue(typedSwitch.useV2WebResponseHandling);

        // 2. Relative action_uri must fail with invalid_action_uri sub-error when context is present
        NSString *badSwitchURLString = [NSString stringWithFormat:@"%@?action_uri=oauth2%%2Fv2.0%%2Fauthorize&code=duna_code&state=opaque-intune-state", switchPrefix];
        NSError *badActionError = nil;
        MSIDWebviewResponse *badResponse = [factory oAuthResponseWithURL:[NSURL URLWithString:badSwitchURLString]
                                                            requestState:@"outer-msal-state"
                                                      ignoreInvalidState:NO
                                                          endRedirectUri:endRedirectUri
                                                                 context:parameters
                                                                   error:&badActionError];
        XCTAssertNil(badResponse);
        XCTAssertNotNil(badActionError);
        XCTAssertEqualObjects(badActionError.userInfo[MSIDOAuthSubErrorKey], MSID_SWITCH_BROWSER_SUB_ERROR_INVALID_ACTION_URI);

        // 3. Nested switch_browser_resume with matching activeNestedSwitchBrowserState
        XCTAssertTrue([parameters.mobileOnboardingState beginNestedSwitchBrowserWithState:@"opaque-intune-state"]);
        NSString *resumeURLString = [NSString stringWithFormat:@"%@?action_uri=https%%3A%%2F%%2Flogin.microsoftonline.com%%2Fcommon%%2Freprocess&code=resume_code&state=opaque-intune-state", resumePrefix];
        NSError *resumeError = nil;
        MSIDWebviewResponse *resumeResponse = [factory oAuthResponseWithURL:[NSURL URLWithString:resumeURLString]
                                                               requestState:@"outer-msal-state"
                                                         ignoreInvalidState:NO
                                                             endRedirectUri:endRedirectUri
                                                                    context:parameters
                                                                      error:&resumeError];
        XCTAssertNotNil(resumeResponse);
        XCTAssertNil(resumeError);
        XCTAssertTrue([resumeResponse isKindOfClass:MSIDSwitchBrowserResumeResponse.class]);
        MSIDSwitchBrowserResumeResponse *typedResume = (MSIDSwitchBrowserResumeResponse *)resumeResponse;
        XCTAssertTrue(typedResume.isNestedIntuneSwitchBrowser);
    }
}

@end
