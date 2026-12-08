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
#import "MSIDOAuth2EmbeddedWebviewController.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDConstants.h"
#import "MSIDOnboardingBlobFieldKeys.h"
#if !MSID_EXCLUDE_WEBKIT
#import "MSIDWKNavigationActionMock.h"
#endif
#import "MSIDCustomHeaderProviding.h"
#import "MSIDExecutionFlowLogger.h"
#import "MSIDExecutionFlowConstants.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDAadAuthorityCache.h"
#import "MSIDOnboardingBlobBuilder.h"
#import "MSIDWebviewConstants.h"
#import "MSIDMobileOnboardingState.h"
#import "MSIDError.h"
#import "MSIDInteractiveAuthorizationCodeRequest.h"
#import "MSIDWebviewAuthorization.h"
#import "MSIDAADOauth2Factory.h"
#import "MSIDWebviewFactory.h"
#import "MSIDAuthorizeWebRequestConfiguration.h"
#import "MSIDOpenIdProviderMetadata.h"
#import "MSIDAuthority+Internal.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDBrokerConstants.h"

#if !MSID_EXCLUDE_WEBKIT

// Expose private methods for testing
@interface MSIDOAuth2EmbeddedWebviewController (Testing)
- (BOOL)shouldOpenURLInSystemBrowser:(NSURL *)url targetFrame:(WKFrameInfo *)targetFrame;
@end

// Test double that records how it was consulted and returns configurable headers.
@interface MSIDTestCustomHeaderProvider : NSObject <MSIDCustomHeaderProviding>

@property (nonatomic) NSDictionary<NSString *, NSString *> *headersToReturn;
@property (nonatomic) NSError *errorToReturn;
@property (nonatomic) BOOL wasCalled;
@property (nonatomic) NSString *capturedHost;

@end

@implementation MSIDTestCustomHeaderProvider

- (void)getCustomHeaders:(__unused NSURLRequest *)request
                 forHost:(NSString *)host
         completionBlock:(MSIDCustomHeaderBlock)completionBlock
{
    self.wasCalled = YES;
    self.capturedHost = host;

    if (completionBlock)
    {
        completionBlock(self.headersToReturn, self.errorToReturn);
    }
}

@end

// Controller subclass that captures the reloaded request instead of driving a real web view.
@interface MSIDCustomHeaderCapturingWebviewController : MSIDOAuth2EmbeddedWebviewController

@property (nonatomic) NSURLRequest *capturedLoadRequest;
@property (nonatomic) NSMutableArray<NSURLRequest *> *capturedRequests;

@end

@implementation MSIDCustomHeaderCapturingWebviewController

- (BOOL)loadView:(__unused NSError * __autoreleasing *)error
{
    return YES;
}

- (void)presentView
{
}

- (void)dismissWebview:(void (^)(void))completion
{
    if (completion)
    {
        completion();
    }
}

- (void)loadRequest:(NSURLRequest *)request
{
    self.capturedLoadRequest = request;
    if (!self.capturedRequests)
    {
        self.capturedRequests = [NSMutableArray new];
    }
    if (request)
    {
        [self.capturedRequests addObject:request];
    }
}

@end

@interface MSIDInteractiveAuthorizationCodeRequest (Testing)
- (void)getAuthCodeWithCompletionImpl:(MSIDInteractiveAuthorizationCodeCompletionBlock)completionBlock;
- (void)showWebComponentWithCompletion:(MSIDWebviewAuthCompletionHandler)completionHandler;
@end

@interface MSIDTestInteractiveAuthorizationCodeRequest : MSIDInteractiveAuthorizationCodeRequest
@property (nonatomic) MSIDWebviewResponse *stubbedResponse;
@property (nonatomic) NSError *stubbedError;
@end

@implementation MSIDTestInteractiveAuthorizationCodeRequest

- (void)showWebComponentWithCompletion:(MSIDWebviewAuthCompletionHandler)completionHandler
{
    if (completionHandler)
    {
        completionHandler(self.stubbedResponse, self.stubbedError);
    }
}

@end

@interface MSIDOAuth2EmbeddedWebviewControllerTests : XCTestCase

@end

@implementation MSIDOAuth2EmbeddedWebviewControllerTests

- (void)setUp {
    [super setUp];

    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_OPEN_NEW_WINDOW_IN_BROWSER: @NO};
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;
}

- (void)tearDown {
    MSIDFlightManager.sharedInstance.flightProvider = nil;
    [super tearDown];
}

- (MSIDOAuth2EmbeddedWebviewController *)createTestWebviewController
{
    return [[MSIDOAuth2EmbeddedWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:nil];
}


- (void)testInitWithStartURL_whenURLisNil_shouldFail
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [[MSIDOAuth2EmbeddedWebviewController alloc] initWithStartURL:nil
                                                                                                        endURL:[NSURL URLWithString:@"endurl://host"]
                                                                                                       webview:nil
                                                                                                 customHeaders:nil
                                                                                                platfromParams:nil
                                                                                                       context:nil];
    
    XCTAssertNil(webVC);
    
}


- (void)testInitWithStartURL_whenEndURLisNil_shouldFail
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [[MSIDOAuth2EmbeddedWebviewController alloc]
                                                  initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                                                            endURL:nil
                                                           webview:nil
                                                     customHeaders:nil
                                                    platfromParams:nil
                                                           context:nil];
    XCTAssertNil(webVC);
    
}


- (void)testInitWithStartURL_whenStartURLandEndURLValid_shouldSucceed
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [[MSIDOAuth2EmbeddedWebviewController alloc]
                                                  initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                                                            endURL:[NSURL URLWithString:@"endurl://host"]
                                                           webview:nil
                                                     customHeaders:nil
                                                    platfromParams:nil
                                                           context:nil];
    XCTAssertNotNil(webVC);
    
}

#pragma mark - shouldOpenURLInSystemBrowser tests

- (void)testShouldOpenURL_whenHttpsURLWithNilTargetFrame_shouldReturnYes
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    XCTAssertNotNil(webVC);

    NSURL *url = [NSURL URLWithString:@"https://support.microsoft.com/help"];
    XCTAssertTrue([webVC shouldOpenURLInSystemBrowser:url targetFrame:nil]);
}

- (void)testShouldOpenURL_whenHttpURL_shouldReturnNo
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    XCTAssertNotNil(webVC);

    NSURL *url = [NSURL URLWithString:@"http://insecure.example.com"];
    XCTAssertFalse([webVC shouldOpenURLInSystemBrowser:url targetFrame:nil]);
}

- (void)testShouldOpenURL_whenCustomScheme_shouldReturnYes
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    XCTAssertNotNil(webVC);

    NSURL *url = [NSURL URLWithString:@"msauth://com.contoso.app/callback"];
    XCTAssertTrue([webVC shouldOpenURLInSystemBrowser:url targetFrame:nil]);
}

- (void)testShouldOpenURL_whenSchemelessURL_shouldReturnNo
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    XCTAssertNotNil(webVC);

    NSURL *url = [NSURL URLWithString:@"/relative/path"];
    XCTAssertFalse([webVC shouldOpenURLInSystemBrowser:url targetFrame:nil]);
}

- (void)testShouldOpenURL_whenNilURL_shouldReturnNo
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    XCTAssertNotNil(webVC);

    XCTAssertFalse([webVC shouldOpenURLInSystemBrowser:nil targetFrame:nil]);
}

#pragma mark - onboardingStepForFwlinkEndURL tests

- (void)testOnboardingStepForFwlinkEndURL_whenLinkId396941_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?LinkId=396941"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkId2132314Lowercase_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?linkid=2132314"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkId2114747Lowercase_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?linkid=2114747"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkId399153_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?LinkId=399153"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenNoTrailingSlash_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink?LinkId=396941"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkIdKeyUpperCase_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?LINKID=396941"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenExtraQueryParamsAndReorder_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?clcid=0x409&LinkId=396941&foo=bar"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenSchemeAndHostMixedCase_shouldReturnMdmEnrollmentStarted
{
    NSURL *url = [NSURL URLWithString:@"BROWSER://Go.Microsoft.com/FwLink/?LinkId=396941"];
    XCTAssertEqualObjects([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url], MSIDOnboardingBlobStepMdmEnrollmentStarted);
}

- (void)testOnboardingStepForFwlinkEndURL_whenNilURL_shouldReturnNil
{
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:nil]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenHttpsScheme_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"https://go.microsoft.com/fwlink/?LinkId=396941"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenWrongHost_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.example.com/fwlink/?LinkId=396941"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenPathHasSuffix_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink2/?LinkId=396941"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenPathHasPrefix_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/foo/fwlink?LinkId=396941"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenUnknownLinkIdValue_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?LinkId=12345"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkIdMissing_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?foo=bar"];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

- (void)testOnboardingStepForFwlinkEndURL_whenLinkIdValueEmpty_shouldReturnNil
{
    NSURL *url = [NSURL URLWithString:@"browser://go.microsoft.com/fwlink/?LinkId="];
    XCTAssertNil([MSIDOnboardingBlobBuilder onboardingStepForEndURL:url]);
}

#pragma mark - finalizeOnboardingTelemetry:error:

- (MSIDOnboardingBlobBuilder *)builderForFinalizeTest
{
    NSDictionary *seed = @{@"schema_version": @"1.0.0", @"session_correlation_id": @"abc-123", @"onboarding_mode": @"non-brokered"};
    NSString *seedJson = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:seed options:0 error:nil]
                                               encoding:NSUTF8StringEncoding];
    return [[MSIDOnboardingBlobBuilder alloc] initWithSeedJson:seedJson clientId:@"clientA" target:@"resource1"];
}

- (NSArray<NSString *> *)stampedStepIdsFromBuilder:(MSIDOnboardingBlobBuilder *)builder
{
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSMutableArray<NSString *> *stepIds = [NSMutableArray new];
    for (NSDictionary *step in parsed[@"steps_list"])
    {
        [stepIds addObject:step[@"step_id"]];
    }
    return stepIds;
}

- (void)testFinalizeOnboardingTelemetry_whenBuilderStrongAuthFlagSetAndSuccess_shouldStampStrongAuthSetupCompleted
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    MSIDOnboardingBlobBuilder *builder = [self builderForFinalizeTest];
    webVC.onboardingBlobBuilder = builder;

    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com"]
                                                             statusCode:200
                                                            HTTPVersion:@"HTTP/1.1"
                                                           headerFields:@{@"x-ms-clitelem": @"2,50079,0,,"}];
    [webVC.onboardingBlobBuilder processResponseHeaders:response.allHeaderFields responseURL:response.URL];
    XCTAssertTrue(builder.strongAuthSetupStarted);

    [webVC.onboardingBlobBuilder finalizeForEndURL:[NSURL URLWithString:@"https://contoso.com/done"] error:nil];

    XCTAssertTrue([[self stampedStepIdsFromBuilder:builder] containsObject:MSIDOnboardingBlobStepStrongAuthSetupCompleted]);
}

- (void)testFinalizeOnboardingTelemetry_whenFlagSetButError_shouldNotStampCompleted
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    MSIDOnboardingBlobBuilder *builder = [self builderForFinalizeTest];
    [builder processResponseHeaders:@{@"x-ms-clitelem": @"2,50079,0,,"} responseURL:[NSURL URLWithString:@"https://login.microsoftonline.com"]];
    webVC.onboardingBlobBuilder = builder;

    NSError *error = [NSError errorWithDomain:@"TestDomain" code:-1 userInfo:nil];
    [webVC.onboardingBlobBuilder finalizeForEndURL:[NSURL URLWithString:@"https://contoso.com/done"] error:error];

    XCTAssertFalse([[self stampedStepIdsFromBuilder:builder] containsObject:MSIDOnboardingBlobStepStrongAuthSetupCompleted]);
}

- (void)testFinalizeOnboardingTelemetry_whenNoStartedFlagAndSuccess_shouldNotStampCompleted
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    MSIDOnboardingBlobBuilder *builder = [self builderForFinalizeTest];
    XCTAssertFalse(builder.strongAuthSetupStarted);
    webVC.onboardingBlobBuilder = builder;

    [webVC.onboardingBlobBuilder finalizeForEndURL:[NSURL URLWithString:@"https://contoso.com/done"] error:nil];

    NSArray<NSString *> *steps = [self stampedStepIdsFromBuilder:builder];
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepStrongAuthSetupCompleted]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentFinished]);
}

- (void)testEndWebAuth_whenCPStoreHandoffCompletesTwice_shouldRecordCPTerminalStepOnce
{
    MSIDOAuth2EmbeddedWebviewController *webVC = [self createTestWebviewController];
    MSIDOnboardingBlobBuilder *builder = [self builderForFinalizeTest];
    [builder addStep:MSIDOnboardingBlobStepMdmEnrollmentStarted timestamp:[NSDate date]];
    webVC.onboardingBlobBuilder = builder;
    NSURL *url = [NSURL URLWithString:@"browser://itunes.apple.com/us/app/intune-company-portal/id719171358?mt=8"];

    [webVC endWebAuthWithURL:url error:nil];
    [webVC endWebAuthWithURL:url error:nil];

    XCTAssertEqualObjects([self stampedStepIdsFromBuilder:builder], (@[@"MDMEnrollmentStarted", @"CPDownloadTriggered"]));
    XCTAssertNil(webVC.onboardingBlobBuilder);
}

#pragma mark - customHeaderProvider host gating tests

- (void)testDecidePolicyForNavigationAction_whenKnownAADHost_andProviderReturnsHeaders_shouldInjectHeadersAndReload
{
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.appRequestMetadata = nil;
    context.correlationId = [NSUUID UUID];
    MSIDExecutionFlowRegister(context.correlationId);

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
    webVC.customHeaderProvider = provider;

    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]];
    MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

    XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
    __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        capturedDecision = decision;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertTrue(provider.wasCalled);
    XCTAssertEqualObjects(provider.capturedHost, @"login.microsoftonline.com");
    XCTAssertEqual(capturedDecision, WKNavigationActionPolicyCancel);
    XCTAssertNotNil(webVC.capturedLoadRequest);
    XCTAssertEqualObjects([[webVC.capturedLoadRequest allHTTPHeaderFields] objectForKey:MSID_REFRESH_TOKEN_CREDENTIAL], @"FakeHeaderValue");

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should contain the added tag"];
    MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        XCTAssertNotNil(executionFlow);
        // Assert presence only: both tags share the placeholder string until unique codes are assigned.
        XCTAssertTrue([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderAddedTag)]);
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testDecidePolicyForNavigationAction_whenMixedCaseAADHost_andProviderReturnsHeaders_shouldInjectHeadersAndReload
{
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.appRequestMetadata = nil;
    context.correlationId = [NSUUID UUID];
    MSIDExecutionFlowRegister(context.correlationId);

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
    webVC.customHeaderProvider = provider;

    // The trusted-host gate relies on .lowercaseString normalization. A mixed-case host must still be
    // treated as a known AAD host so headers are injected; dropping the normalization would silently skip injection.
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://LOGIN.microsoftonline.com/common/oauth2/authorize"]];
    MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

    XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
    __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        capturedDecision = decision;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertTrue(provider.wasCalled);
    XCTAssertEqual(capturedDecision, WKNavigationActionPolicyCancel);
    XCTAssertNotNil(webVC.capturedLoadRequest);
    XCTAssertEqualObjects([[webVC.capturedLoadRequest allHTTPHeaderFields] objectForKey:MSID_REFRESH_TOKEN_CREDENTIAL], @"FakeHeaderValue");

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should contain the added tag"];
    MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        XCTAssertNotNil(executionFlow);
        // Assert presence only: both tags share the placeholder string until unique codes are assigned.
        XCTAssertTrue([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderAddedTag)]);
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testDecidePolicyForNavigationAction_whenHostDiscoveredViaInstanceMetadata_andProviderReturnsHeaders_shouldInjectHeadersAndReload
{
    // A sovereign/private-cloud host that is not on the static AAD cloud list, but has been
    // discovered via instance metadata, must still be trusted so the provider can attach the PRT.
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache sharedInstance];
    NSSet *savedEnvironments = cache.allCloudNetworkEnvironments;
    cache.allCloudNetworkEnvironments = [NSSet setWithObject:@"login.contoso-sovereign.com"];

    @try
    {
        MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
        context.appRequestMetadata = nil;
        context.correlationId = [NSUUID UUID];
        MSIDExecutionFlowRegister(context.correlationId);

        MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
                initWithStartURL:[NSURL URLWithString:@"https://login.contoso-sovereign.com/common/oauth2/authorize"]
                          endURL:[NSURL URLWithString:@"endurl://host"]
                         webview:nil
                   customHeaders:nil
                  platfromParams:nil
                         context:context];

        MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
        provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
        webVC.customHeaderProvider = provider;

        NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://login.contoso-sovereign.com/common/oauth2/authorize"]];
        MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

        XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
        __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyAllow;
        [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
            capturedDecision = decision;
            [expectation fulfill];
        }];
        [self waitForExpectationsWithTimeout:1.0 handler:nil];

        XCTAssertTrue(provider.wasCalled);
        XCTAssertEqual(capturedDecision, WKNavigationActionPolicyCancel);
        XCTAssertNotNil(webVC.capturedLoadRequest);
        XCTAssertEqualObjects([[webVC.capturedLoadRequest allHTTPHeaderFields] objectForKey:MSID_REFRESH_TOKEN_CREDENTIAL], @"FakeHeaderValue");

        XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should contain the added tag"];
        MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
            XCTAssertNotNil(executionFlow);
            // Assert presence only: both tags share the placeholder string until unique codes are assigned.
            XCTAssertTrue([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderAddedTag)]);
            [flowExpectation fulfill];
        });
        [self waitForExpectationsWithTimeout:1.0 handler:nil];
    }
    @finally
    {
        cache.allCloudNetworkEnvironments = savedEnvironments;
    }
}

- (void)testDecidePolicyForNavigationAction_whenProviderReturnsOnlyBlankHeaderValues_shouldContinueNavigationWithoutReload
{
    // A nonempty dictionary whose values are all blank must not cancel + reload the identical
    // request (which would loop on every navigation) nor record that headers were added.
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.appRequestMetadata = nil;
    context.correlationId = [NSUUID UUID];
    MSIDExecutionFlowRegister(context.correlationId);

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"   " };
    webVC.customHeaderProvider = provider;

    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]];
    MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

    XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
    __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        capturedDecision = decision;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertTrue(provider.wasCalled);
    XCTAssertEqual(capturedDecision, WKNavigationActionPolicyAllow);
    XCTAssertNil(webVC.capturedLoadRequest);

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should not contain the added tag"];
    MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        // No header was attached, so the Added tag must not be recorded.
        XCTAssertFalse([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderAddedTag)]);
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testDecidePolicyForNavigationAction_whenUntrustedHost_shouldSkipProviderAndAllowNavigation
{
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.appRequestMetadata = nil;
    context.correlationId = [NSUUID UUID];
    MSIDExecutionFlowRegister(context.correlationId);

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
    webVC.customHeaderProvider = provider;

    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://contoso.untrusted.com/oauth/authorize"]];
    MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

    XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
    __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        capturedDecision = decision;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertFalse(provider.wasCalled);
    XCTAssertEqual(capturedDecision, WKNavigationActionPolicyAllow);
    XCTAssertNil(webVC.capturedLoadRequest);

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should contain the skipped tag"];
    MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        XCTAssertNotNil(executionFlow);
        // Assert presence only: both tags share the placeholder string until unique codes are assigned.
        XCTAssertTrue([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderSkippedUntrustedHostTag)]);
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testDecidePolicyForNavigationAction_whenHostMissing_shouldSkipProviderAndAllowNavigation
{
    // An https URL can still have a nil host (e.g. "https:///path"). A missing host must be treated
    // as untrusted so no nil host is passed to the trust check or the provider.
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.appRequestMetadata = nil;
    context.correlationId = [NSUUID UUID];
    MSIDExecutionFlowRegister(context.correlationId);

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
    webVC.customHeaderProvider = provider;

    NSURL *hostlessURL = [NSURL URLWithString:@"https:///common/oauth2/authorize"];
    XCTAssertNil(hostlessURL.host);
    NSURLRequest *request = [NSURLRequest requestWithURL:hostlessURL];
    MSIDWKNavigationActionMock *action = [[MSIDWKNavigationActionMock alloc] initWithRequest:request];

    XCTestExpectation *expectation = [self expectationWithDescription:@"decision handler"];
    __block WKNavigationActionPolicy capturedDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:action webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        capturedDecision = decision;
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertFalse(provider.wasCalled);
    XCTAssertEqual(capturedDecision, WKNavigationActionPolicyAllow);
    XCTAssertNil(webVC.capturedLoadRequest);

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should contain the skipped tag"];
    MSIDExecutionFlowRetrieve(context.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        XCTAssertNotNil(executionFlow);
        XCTAssertTrue([executionFlow containsString:MSIDCustomHeaderTagToString(MSIDCustomHeaderSkippedUntrustedHostTag)]);
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testDecidePolicyForNavigationAction_whenRedirectChangesHostToUntrusted_shouldSkipProviderOnUntrustedHost
{
    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]
                      endURL:[NSURL URLWithString:@"endurl://host"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:nil];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{ MSID_REFRESH_TOKEN_CREDENTIAL : @"FakeHeaderValue" };
    webVC.customHeaderProvider = provider;

    // Initial navigation to a known AAD host: the provider is consulted and headers are injected.
    NSURLRequest *trustedRequest = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/authorize"]];
    MSIDWKNavigationActionMock *trustedAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:trustedRequest];

    XCTestExpectation *trustedExpectation = [self expectationWithDescription:@"trusted decision handler"];
    __block WKNavigationActionPolicy trustedDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:trustedAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        trustedDecision = decision;
        [trustedExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertTrue(provider.wasCalled);
    XCTAssertEqual(trustedDecision, WKNavigationActionPolicyCancel);

    // Redirect that changes the host to an untrusted one: the provider must not be consulted.
    provider.wasCalled = NO;
    webVC.capturedLoadRequest = nil;

    NSURLRequest *untrustedRequest = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://contoso.untrusted.com/redirected"]];
    MSIDWKNavigationActionMock *untrustedAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:untrustedRequest];

    XCTestExpectation *untrustedExpectation = [self expectationWithDescription:@"untrusted decision handler"];
    __block WKNavigationActionPolicy untrustedDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:untrustedAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision) {
        untrustedDecision = decision;
        [untrustedExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertFalse(provider.wasCalled);
    XCTAssertEqual(untrustedDecision, WKNavigationActionPolicyAllow);
    XCTAssertNil(webVC.capturedLoadRequest);
}

#pragma mark - Sec-MS-AppId Wire Gate, Cookie Purge & Session Cleanup (Broker & Non-Broker)

- (void)testEwvOwnerWireGate_whenNonBrokerInitialAuthorize_shouldAllowHeaderOnceAndStripOnSubsequentOrMismatchedNavigation
{
    NSURL *startURL = [NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=app1&response_type=code"];
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.requestType = MSIDRequestBrokeredType;

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:startURL
                      endURL:[NSURL URLWithString:@"msauth.com.contoso.app://auth"]
                     webview:nil
               customHeaders:@{@"Sec-MS-AppId": @"forged-app-id", @"X-Caller": @"1"}
              platfromParams:nil
                     context:context];
    [webVC setPendingInitialAuthorizeOwnerAppId:@"legit-app-id"];

    [webVC startWithCompletionHandler:^(__unused NSURL *callbackURL, __unused NSError *error) {}];

    XCTAssertEqual(webVC.capturedRequests.count, 1U);
    NSURLRequest *initialRequest = webVC.capturedLoadRequest;
    XCTAssertEqualObjects([initialRequest valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME], @"legit-app-id");
    XCTAssertEqualObjects([initialRequest valueForHTTPHeaderField:@"X-Caller"], @"1");

    // First main-frame navigation matching startURL is allowed with Sec-MS-AppId.
    MSIDWKNavigationActionMock *firstAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:initialRequest];
    __block WKNavigationActionPolicy firstDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:firstAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        firstDecision = decision;
    }];
    XCTAssertEqual(firstDecision, WKNavigationActionPolicyAllow);
    XCTAssertEqual(webVC.capturedRequests.count, 1U);

    // Any subsequent navigation still carrying Sec-MS-AppId must be cancelled and reloaded without Sec-MS-AppId.
    webVC.capturedLoadRequest = nil;
    NSMutableURLRequest *redirectWithOwnerHeader = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/reprocess?ctx=abc"]];
    [redirectWithOwnerHeader setValue:@"legit-app-id" forHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME];
    [redirectWithOwnerHeader setValue:@"1" forHTTPHeaderField:@"X-Caller"];

    MSIDWKNavigationActionMock *redirectAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:redirectWithOwnerHeader];
    __block WKNavigationActionPolicy redirectDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:redirectAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        redirectDecision = decision;
    }];
    XCTAssertEqual(redirectDecision, WKNavigationActionPolicyCancel);
    XCTAssertNotNil(webVC.capturedLoadRequest);
    XCTAssertNil([webVC.capturedLoadRequest valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME]);
    XCTAssertEqualObjects([webVC.capturedLoadRequest valueForHTTPHeaderField:@"X-Caller"], @"1");
}

- (void)testEwvOwnerWireGate_whenBrokerCustomHeaderProviderAttachesPRTHeader_shouldPreserveOwnerHeaderOnSingleReloadOnly
{
    NSURL *startURL = [NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=app1&response_type=code"];
    MSIDInteractiveTokenRequestParameters *context = [MSIDInteractiveTokenRequestParameters new];
    context.requestType = MSIDRequestLocalType;

    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:startURL
                      endURL:[NSURL URLWithString:@"msauth://com.microsoft.azureauthenticator"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:context];
    [webVC setPendingInitialAuthorizeOwnerAppId:@"brokered-client-app-id"];

    MSIDTestCustomHeaderProvider *provider = [MSIDTestCustomHeaderProvider new];
    provider.headersToReturn = @{
        MSID_REFRESH_TOKEN_CREDENTIAL: @"prt-header-jwt",
        @"sec-ms-appid": @"smuggled-provider-app-id"
    };
    webVC.customHeaderProvider = provider;

    [webVC startWithCompletionHandler:^(__unused NSURL *callbackURL, __unused NSError *error) {}];
    NSURLRequest *initialRequest = webVC.capturedLoadRequest;
    XCTAssertEqualObjects([initialRequest valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME], @"brokered-client-app-id");

    // 1. Initial navigation triggers Broker customHeaderProvider reload: PRT header is added,
    // smuggled provider Sec-MS-AppId is ignored, and original Sec-MS-AppId is preserved once.
    MSIDWKNavigationActionMock *firstAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:initialRequest];
    XCTestExpectation *reloadExp = [self expectationWithDescription:@"broker reload"];
    __block WKNavigationActionPolicy reloadDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:firstAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        reloadDecision = decision;
        [reloadExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertEqual(reloadDecision, WKNavigationActionPolicyCancel);
    NSURLRequest *prtReloadedRequest = webVC.capturedLoadRequest;
    XCTAssertEqualObjects([prtReloadedRequest valueForHTTPHeaderField:MSID_REFRESH_TOKEN_CREDENTIAL], @"prt-header-jwt");
    XCTAssertEqualObjects([prtReloadedRequest valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME], @"brokered-client-app-id");

    // 2. When WKWebView executes that reloaded request (provider returns nil now), wire gate allows it once.
    provider.headersToReturn = nil;
    webVC.capturedLoadRequest = nil;
    MSIDWKNavigationActionMock *reloadedAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:prtReloadedRequest];
    XCTestExpectation *allowExp = [self expectationWithDescription:@"allow reloaded initial authorize"];
    __block WKNavigationActionPolicy allowDecision = WKNavigationActionPolicyCancel;
    [webVC decidePolicyForNavigationAction:reloadedAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        allowDecision = decision;
        [allowExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertEqual(allowDecision, WKNavigationActionPolicyAllow);
    XCTAssertNil(webVC.capturedLoadRequest);

    // 3. Subsequent redirect with provider headers + leaked Sec-MS-AppId must strip Sec-MS-AppId on reload.
    provider.headersToReturn = @{MSID_REFRESH_TOKEN_CREDENTIAL: @"prt-header-jwt-2"};
    NSMutableURLRequest *redirectRequest = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/login"]];
    [redirectRequest setValue:@"brokered-client-app-id" forHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME];
    MSIDWKNavigationActionMock *redirectAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:redirectRequest];

    XCTestExpectation *stripExp = [self expectationWithDescription:@"strip on subsequent reload"];
    __block WKNavigationActionPolicy stripDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:redirectAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        stripDecision = decision;
        [stripExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertEqual(stripDecision, WKNavigationActionPolicyCancel);
    XCTAssertEqualObjects([webVC.capturedLoadRequest valueForHTTPHeaderField:MSID_REFRESH_TOKEN_CREDENTIAL], @"prt-header-jwt-2");
    XCTAssertNil([webVC.capturedLoadRequest valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME]);
}

- (void)testEwvOwnerWireGate_whenStreamedBodyCarriesUnexpectedOwnerHeader_shouldFailWebAuthInsteadOfDroppingBody
{
    NSURL *startURL = [NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    MSIDCustomHeaderCapturingWebviewController *webVC = [[MSIDCustomHeaderCapturingWebviewController alloc]
            initWithStartURL:startURL
                      endURL:[NSURL URLWithString:@"msauth.com.contoso.app://auth"]
                     webview:nil
               customHeaders:nil
              platfromParams:nil
                     context:nil];

    XCTestExpectation *completionExp = [self expectationWithDescription:@"streamed body failure"];
    __block NSError *capturedError = nil;
    [webVC startWithCompletionHandler:^(__unused NSURL *callbackURL, NSError *error)
    {
        capturedError = error;
        [completionExp fulfill];
    }];
    webVC.capturedLoadRequest = nil;

    NSMutableURLRequest *streamedPost = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/login"]];
    streamedPost.HTTPMethod = @"POST";
    streamedPost.HTTPBodyStream = [NSInputStream inputStreamWithData:[@"payload=1" dataUsingEncoding:NSUTF8StringEncoding]];
    [streamedPost setValue:@"leaked-app-id" forHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME];

    MSIDWKNavigationActionMock *postAction = [[MSIDWKNavigationActionMock alloc] initWithRequest:streamedPost];
    __block WKNavigationActionPolicy postDecision = WKNavigationActionPolicyAllow;
    [webVC decidePolicyForNavigationAction:postAction webview:nil decisionHandler:^(WKNavigationActionPolicy decision)
    {
        postDecision = decision;
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    XCTAssertEqual(postDecision, WKNavigationActionPolicyCancel);
    XCTAssertNil(webVC.capturedLoadRequest);
    XCTAssertNotNil(capturedError);
    XCTAssertEqual(capturedError.code, MSIDErrorInternal);
}

- (void)testIsURLEquivalentToInitialAuthorizeURL_andPurgeEwvOwnerCookies_shouldMatchStrictlyAndDeleteOnlyEwvOwnerCookies
{
    NSURL *expected = [NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?a=1&b=2"];
    XCTAssertTrue([MSIDOAuth2EmbeddedWebviewController isURL:[NSURL URLWithString:@"https://LOGIN.microsoftonline.com:443/common/oauth2/v2.0/authorize?a=1&b=2#frag"]
                             equivalentToInitialAuthorizeURL:expected]);
    XCTAssertFalse([MSIDOAuth2EmbeddedWebviewController isURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?b=2&a=1"]
                              equivalentToInitialAuthorizeURL:expected]);
    XCTAssertFalse([MSIDOAuth2EmbeddedWebviewController isURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?a=1"]
                              equivalentToInitialAuthorizeURL:expected]);
    XCTAssertFalse([MSIDOAuth2EmbeddedWebviewController isURL:[NSURL URLWithString:@"http://login.microsoftonline.com/common/oauth2/v2.0/authorize?a=1&b=2"]
                              equivalentToInitialAuthorizeURL:expected]);
    XCTAssertFalse([MSIDOAuth2EmbeddedWebviewController isURL:nil equivalentToInitialAuthorizeURL:expected]);

    XCTestExpectation *nilStoreExp = [self expectationWithDescription:@"nil cookie store"];
    [MSIDOAuth2EmbeddedWebviewController purgeEwvOwnerCookiesFromCookieStore:nil completion:^
    {
        [nilStoreExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    WKHTTPCookieStore *cookieStore = [WKWebsiteDataStore nonPersistentDataStore].httpCookieStore;
    NSHTTPCookie *ewvCookie = [NSHTTPCookie cookieWithProperties:@{
        NSHTTPCookieDomain: @"login.microsoftonline.com",
        NSHTTPCookiePath: @"/",
        NSHTTPCookieName: @"ewvowner",
        NSHTTPCookieValue: @"encrypted-app-id",
        NSHTTPCookieSecure: @"TRUE"
    }];
    NSHTTPCookie *estsCookie = [NSHTTPCookie cookieWithProperties:@{
        NSHTTPCookieDomain: @"login.microsoftonline.com",
        NSHTTPCookiePath: @"/",
        NSHTTPCookieName: @"ESTSAUTHPERSISTENT",
        NSHTTPCookieValue: @"keep-me",
        NSHTTPCookieSecure: @"TRUE"
    }];

    XCTestExpectation *cookiePurgeExp = [self expectationWithDescription:@"purge EwvOwner cookie"];
    __weak WKHTTPCookieStore *weakCookieStore = cookieStore;
    [cookieStore setCookie:ewvCookie completionHandler:^
    {
        [weakCookieStore setCookie:estsCookie completionHandler:^
        {
            [MSIDOAuth2EmbeddedWebviewController purgeEwvOwnerCookiesFromCookieStore:weakCookieStore completion:^
            {
                [weakCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies)
                {
                    NSMutableArray<NSString *> *remainingNames = [NSMutableArray new];
                    for (NSHTTPCookie *cookie in cookies)
                    {
                        [remainingNames addObject:cookie.name];
                    }
                    XCTAssertFalse([remainingNames containsObject:@"ewvowner"]);
                    XCTAssertTrue([remainingNames containsObject:@"ESTSAUTHPERSISTENT"]);
                    [cookiePurgeExp fulfill];
                }];
            }];
        }];
    }];
    [self waitForExpectationsWithTimeout:5.0 handler:nil];
}

- (void)testInteractiveAuthCodeRequestCleanup_whenBrokerSsoNonceErrorVsTerminalError_shouldPreserveOnNonceAndPurgeOnTerminal
{
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDInteractiveTokenRequestParameters new];
    parameters.authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    MSIDOpenIdProviderMetadata *metadata = [MSIDOpenIdProviderMetadata new];
    metadata.authorizationEndpoint = [NSURL URLWithString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize"];
    parameters.authority.metadata = metadata;
    parameters.clientId = @"target-client-id";
    parameters.redirectUri = @"msauth://com.microsoft.azureauthenticator";
    parameters.requestType = MSIDRequestLocalType;

    MSIDMobileOnboardingState *onboardingState = [parameters ensureMobileOnboardingState];
    onboardingState.didSendEwvOwnerHeaderInWebView = YES;

    // 1. Broker sso_nonce error: resets initial-authorize slot for retry leg, keeps EwvOwner cookie tracking intact.
    MSIDTestInteractiveAuthorizationCodeRequest *nonceRequest = [[MSIDTestInteractiveAuthorizationCodeRequest alloc]
                                                                 initWithRequestParameters:parameters
                                                                              oauthFactory:[MSIDAADOauth2Factory new]];
    nonceRequest.stubbedError = MSIDCreateError(MSIDErrorDomain,
                                                MSIDErrorAuthorizationFailed,
                                                @"Expired nonce",
                                                nil,
                                                nil,
                                                nil,
                                                nil,
                                                @{MSID_SSO_NONCE_QUERY_PARAM_KEY: @"fresh-nonce"},
                                                NO);

    XCTestExpectation *nonceExp = [self expectationWithDescription:@"sso_nonce cleanup"];
    [nonceRequest getAuthCodeWithCompletionImpl:^(__unused MSIDAuthorizationCodeResult *result, NSError *error, __unused MSIDWebviewResponse *response)
    {
        XCTAssertNotNil(error);
        [nonceExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertFalse(parameters.mobileOnboardingState.hasRecordedInitialAuthorizeOwnerDecision);
    XCTAssertFalse(parameters.mobileOnboardingState.isEwvOwnerProtocolEnabled);
    XCTAssertNil(parameters.mobileOnboardingState.activeNestedSwitchBrowserState);
    XCTAssertFalse(parameters.mobileOnboardingState.isNestedIntuneDunaArmed);
    XCTAssertTrue(parameters.mobileOnboardingState.didSendEwvOwnerHeaderInWebView);

    // 2. Terminal error (or leg completion): purges EwvOwner cookie AND resets slot so Leg 2 can re-stamp Sec-MS-AppId.
    MSIDTestInteractiveAuthorizationCodeRequest *terminalRequest = [[MSIDTestInteractiveAuthorizationCodeRequest alloc]
                                                                    initWithRequestParameters:parameters
                                                                                 oauthFactory:[MSIDAADOauth2Factory new]];
    terminalRequest.stubbedError = MSIDCreateError(MSIDErrorDomain,
                                                   MSIDErrorUserCancel,
                                                   @"User cancelled",
                                                   nil,
                                                   nil,
                                                   nil,
                                                   nil,
                                                   nil,
                                                   NO);

    XCTestExpectation *terminalExp = [self expectationWithDescription:@"terminal cleanup"];
    [terminalRequest getAuthCodeWithCompletionImpl:^(__unused MSIDAuthorizationCodeResult *result, NSError *error, __unused MSIDWebviewResponse *response)
    {
        XCTAssertNotNil(error);
        [terminalExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:5.0 handler:nil];

    XCTAssertNil(parameters.mobileOnboardingState.activeNestedSwitchBrowserState);
    XCTAssertFalse(parameters.mobileOnboardingState.isNestedIntuneDunaArmed);
    XCTAssertFalse(parameters.mobileOnboardingState.didSendEwvOwnerHeaderInWebView);
    XCTAssertFalse(parameters.mobileOnboardingState.hasRecordedInitialAuthorizeOwnerDecision);

    // 3. Subsequent top-level leg (e.g. Broker discovery -> PRT interrupt with target app clientId) re-stamps Sec-MS-AppId.
    parameters.clientId = @"leg2-target-app-client-id";
    MSIDAuthorizeWebRequestConfiguration *leg2Config = [[MSIDAADOauth2Factory new].webviewFactory authorizeWebRequestConfigurationWithRequestParameters:parameters];
    XCTAssertEqualObjects([leg2Config consumePendingInitialAuthorizeOwnerAppId], @"leg2-target-app-client-id");
}

@end

#endif
