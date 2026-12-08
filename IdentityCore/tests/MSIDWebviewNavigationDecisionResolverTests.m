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

#if !MSID_EXCLUDE_WEBKIT

#import <XCTest/XCTest.h>
#import "MSIDWebviewNavigationDecisionResolver.h"
#import "MSIDWebviewNavigationDecision.h"
#import "MSIDWebviewConstants.h"
#import "MSIDOAuth2EmbeddedWebviewController.h"
#import "MSIDIntuneDeviceIdCache.h"
#import "MSIDTestCacheDataSource.h"
#import "MSIDVersion.h"
#import "MSIDUXCallbackProvider.h"
#import "MSIDUXCallbackProtocol.h"
#import "MSIDConstants.h"
#import "MSIDMockUXCallbackProvider.h"
#import "MSIDOnboardingBlobBuilder.h"
#import "MSIDOnboardingBlobBuilder+MSIDTestUtil.h"
#import "MSIDOnboardingBlobFieldKeys.h"
#import "MSIDBrokerConstants.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDInteractiveRequestParameters.h"
#import "MSIDSSOExtensionInteractiveTokenRequestController.h"
#import "MSIDTestSwizzle.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDMobileOnboardingState.h"

@interface MSIDWebviewNavigationDecisionResolverTests : XCTestCase

@property (nonatomic) MSIDWebviewNavigationDecisionResolver *resolver;
@property (nonatomic) MSIDTestCacheDataSource *dataSource;
@property (nonatomic) MSIDIntuneDeviceIdCache *deviceIdCache;
@property (nonatomic) BOOL ssoExtensionAvailable;
@property (nonatomic) MSIDFlightManagerMockProvider *flightProvider;

@end

@implementation MSIDWebviewNavigationDecisionResolverTests

- (void)setUp
{
    [super setUp];
    self.resolver = [MSIDWebviewNavigationDecisionResolver new];
    self.ssoExtensionAvailable = NO;
    self.flightProvider = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = self.flightProvider;
    __weak typeof(self) weakSelf = self;
    [MSIDTestSwizzle classMethod:@selector(canPerformRequest)
                          class:MSIDSSOExtensionInteractiveTokenRequestController.class
                          block:^BOOL(__unused id controller)
    {
        return weakSelf.ssoExtensionAvailable;
    }];

    // Inject a fresh in-memory device-id cache (backed by a mock data source) for each test.
    // Mirrors the approach used in MSIDIntuneDeviceIdCacheTests so the keychain is never touched.
    self.dataSource = [MSIDTestCacheDataSource new];
    self.deviceIdCache = [[MSIDIntuneDeviceIdCache alloc] initWithDataSource:self.dataSource];
    [MSIDIntuneDeviceIdCache setSharedCache:self.deviceIdCache];

}

- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = nil;
    self.flightProvider = nil;
    [MSIDTestSwizzle reset];
    [self.dataSource reset];
    MSIDUXCallbackProvider.uxCallbackProvider = nil;
    [super tearDown];
}

#pragma mark - Helpers

// Builds a controller wired with the supplied external browser-action block.
- (MSIDOAuth2EmbeddedWebviewController *)createWebviewControllerWithExternalBlock:(MSIDExternalDecidePolicyForBrowserActionBlock)block
{
    MSIDOAuth2EmbeddedWebviewController *controller =
        [[MSIDOAuth2EmbeddedWebviewController alloc] initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                                                               endURL:[NSURL URLWithString:@"endurl://host"]
                                                              webview:nil
                                                        customHeaders:nil
                                                       platfromParams:nil
                                                              context:nil];
    controller.externalDecidePolicyForBrowserAction = block;
    return controller;
}

- (MSIDOAuth2EmbeddedWebviewController *)createWebviewControllerForNewMobileOnboarding:(BOOL)isNewMobileOnboardingFlow
{
    MSIDInteractiveRequestParameters *context = [MSIDInteractiveRequestParameters new];
    context.isNewMobileOnboardingFlow = isNewMobileOnboardingFlow;
    return [[MSIDOAuth2EmbeddedWebviewController alloc] initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                                                                  endURL:[NSURL URLWithString:@"endurl://host"]
                                                                 webview:nil
                                                           customHeaders:nil
                                                          platfromParams:nil
                                                                 context:context];
}

- (MSIDOAuth2EmbeddedWebviewController *)createWebviewControllerWithCorrelationId:(NSString *)correlationId
{
    MSIDInteractiveRequestParameters *context = [MSIDInteractiveRequestParameters new];
    context.isNewMobileOnboardingFlow = YES;
    context.correlationId = [[NSUUID alloc] initWithUUIDString:correlationId];
    return [[MSIDOAuth2EmbeddedWebviewController alloc] initWithStartURL:[NSURL URLWithString:@"https://contoso.com/oauth/authorize"]
                                                                  endURL:[NSURL URLWithString:@"endurl://host"]
                                                                 webview:nil
                                                           customHeaders:nil
                                                          platfromParams:nil
                                                                 context:context];
}

- (NSArray<NSURLQueryItem *> *)queryItemsNamed:(NSString *)name inURL:(NSURL *)URL
{
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSURLQueryItem *queryItem, NSDictionary * __unused bindings)
    {
        return [queryItem.name caseInsensitiveCompare:name] == NSOrderedSame;
    }];
    return [[NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO].queryItems filteredArrayUsingPredicate:predicate];
}

#pragma mark - Nil / empty URL

- (void)testResolveDecision_nilURL_returnsFailWithError
{
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:nil
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testResolveDecision_URLMissingScheme_returnsFailWithError
{
    // A URL without a scheme (e.g. "//host/path") must surface a failWithError decision
    // rather than nil so the caller always receives an actionable navigation outcome.
    NSURL *url = [NSURL URLWithString:@"//host/path"];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

#pragma mark - Scheme routing

- (void)testResolveDecision_browserScheme_returnsContinueDefault
{
    NSURL *url = [NSURL URLWithString:@"browser://some.host/path"];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionContinueDefault);
}

- (void)testResolveDecision_unknownScheme_returnsContinueDefault
{
    NSURL *url = [NSURL URLWithString:@"foobar://some.host"];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionContinueDefault);
}

#pragma mark - msauth:// host routing

- (void)testResolveDecision_msauthEmptyHost_returnsFailWithError
{
    // msauth:/// has no host
    NSURL *url = [NSURL URLWithString:@"msauth:///path"];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testResolveDecision_msauthUnknownHost_returnsContinueDefault
{
    NSURL *url = [NSURL URLWithString:@"msauth://unknownhost"];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionContinueDefault);
}

#pragma mark - Enroll host

- (void)testEnrollURL_missingIntuneURL_returnsFailWithError
{
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLL_HOST]];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testEnrollURL_validIntuneURL_returnsLoadRequest
{
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertNotNil(decision.request);
    XCTAssertTrue([decision.request.URL.host isEqualToString:@"manage.microsoft.com"]);
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testEnrollURL_whenNewMobileOnboarding_preservesEnrollmentDefault
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    __block NSURL *receivedURL = nil;
    MSIDOAuth2EmbeddedWebviewController *webviewController = [self createWebviewControllerForNewMobileOnboarding:YES];
    webviewController.externalDecidePolicyForBrowserAction =
        ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused controller, NSURL *URL)
    {
        receivedURL = URL;
        return nil;
    };

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:webviewController
                                   additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertNotNil(receivedURL);
    XCTAssertEqualObjects([self queryItemsNamed:MSID_IN_APP_KEY inURL:receivedURL], inAppItems);
}

- (void)testEnrollURL_whenNewMobileOnboarding_overridesExplicitOuterInAppValue
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"false"]
    ];

    __block NSURL *receivedURL = nil;
    MSIDOAuth2EmbeddedWebviewController *webviewController = [self createWebviewControllerForNewMobileOnboarding:YES];
    webviewController.externalDecidePolicyForBrowserAction =
        ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused controller, NSURL *URL)
    {
        receivedURL = URL;
        return nil;
    };

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:webviewController
                                   additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertNotNil(receivedURL);
    XCTAssertEqualObjects([self queryItemsNamed:MSID_IN_APP_KEY inURL:receivedURL], inAppItems);
}

- (void)testEnrollURL_whenNewMobileOnboarding_replacesExistingInAppWithSingleTrue
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll?in-app=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testEnrollURL_whenNewMobileOnboarding_replacesMixedCaseInAppWithSingleCanonicalTrue
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll?IN-APP=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:@"In-App" value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.name, MSID_IN_APP_KEY);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testEnrollURL_whenContextIsNil_normalizesConflictingInnerAndOuterInAppValues
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll?in-app=true";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:nil
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testEnrollURL_whenNewMobileOnboardingAndDestinationUsesHTTP_normalizesInApp
{
    NSString *targetURL = @"http://portal.manage.microsoft.com/enroll?existing=value&in-app=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertEqualObjects([self queryItemsNamed:@"existing" inURL:decision.request.URL].firstObject.value, @"value");
}

- (void)testEnrollURL_whenExternalBlockReturnsNil_shouldLoadEnrollmentRequest
{
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
    ];

    __block NSURL *receivedURL = nil;
    MSIDExternalDecidePolicyForBrowserActionBlock block =
        ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused webviewController, NSURL *URL)
    {
        receivedURL = URL;
        return nil;
    };

    MSIDOAuth2EmbeddedWebviewController *webviewController =
        [self createWebviewControllerWithExternalBlock:block];
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    webviewController.onboardingBlobBuilder = onboardingBlobBuilder;
    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                  embeddedWebviewController:webviewController
                                  additionalHeaders:nil];

    XCTAssertNotNil(receivedURL);
    XCTAssertEqualObjects(receivedURL.scheme, MSID_SCHEME_BROWSER);
    XCTAssertEqualObjects(receivedURL.host, @"manage.microsoft.com");
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects(decision.request.URL.scheme, @"https");
    XCTAssertEqualObjects(decision.request.URL.host, @"manage.microsoft.com");
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertEqualObjects([self queryItemsNamed:MSID_IN_APP_KEY inURL:receivedURL], inAppItems);
    NSArray<NSString *> *steps = onboardingBlobBuilder.msidStampedStepIds;
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepJITTroubleshootingFlowStarted]);
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentStarted]);
}

- (void)testEnrollURL_whenExternalBlockReturnsRequest_shouldUseUpdatedRequest
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_MDM_ENROLL_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
    ];

    NSURL *overrideURL =
        [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_JIT_TROUBLESHOOTING_HOST]];
    NSURLRequest *overrideRequest = [NSURLRequest requestWithURL:overrideURL];

    __block NSURL *receivedURL = nil;
    MSIDExternalDecidePolicyForBrowserActionBlock block =
        ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused webviewController, NSURL *URL)
    {
        receivedURL = URL;
        return overrideRequest;
    };

    MSIDOAuth2EmbeddedWebviewController *webviewController =
        [self createWebviewControllerWithExternalBlock:block];
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    webviewController.onboardingBlobBuilder = onboardingBlobBuilder;
    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                  embeddedWebviewController:webviewController
                                  additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000006"}];

    XCTAssertNotNil(receivedURL);
    XCTAssertEqualObjects(receivedURL.scheme, MSID_SCHEME_BROWSER);
    XCTAssertEqualObjects(receivedURL.host, @"portal.manage.microsoft.com");
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:receivedURL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects(decision.request.URL, overrideURL);
    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);
    NSArray<NSString *> *steps = onboardingBlobBuilder.msidStampedStepIds;
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepJITTroubleshootingFlowStarted]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentStarted]);
}

- (void)testEnrollURL_attachesCachedDeviceId_whenPresent
{
    NSError *cacheError = nil;
    XCTAssertTrue([self.deviceIdCache setIntuneDeviceId:@"device-abc" context:nil error:&cacheError]);
    XCTAssertNil(cacheError);

    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);

    NSURLComponents *components = [NSURLComponents componentsWithURL:decision.request.URL resolvingAgainstBaseURL:NO];
    NSString *deviceId = nil;
    for (NSURLQueryItem *item in components.queryItems)
    {
        if ([item.name isEqualToString:MSID_INTUNE_DEVICE_ID_KEY])
        {
            deviceId = item.value;
            break;
        }
    }
    XCTAssertEqualObjects(deviceId, @"device-abc");
}

- (void)testEnrollURL_attachesPlatformAndVersionHeadersFromMSIDVersion
{
    // This test asserts the SDK-controlled x-client-SKU / x-client-Ver headers, which the
    // resolver always derives from MSIDVersion (independent of any caller-supplied headers).
    // The test target's MSIDVersion returns "TEST.iOS" / "1.0.0" (see tests/MSIDVersion.m).
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_PLATFORM_KEY], [MSIDVersion platformName]);
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_VERSION_KEY], [MSIDVersion sdkVersion]);
}

- (void)testEnrollURL_whenAdditionalHeadersProvided_attachesBrokerVersionHeader
{
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:@{MSID_BROKER_VER_KEY: @"6.1.2"}];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_BROKER_VER_KEY], @"6.1.2");
}

- (void)testEnrollURL_whenAdditionalHeadersNil_doesNotAttachBrokerVersionHeader
{
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    // Passing nil additional headers omits the broker version header.
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_BROKER_VER_KEY]);
}

- (void)testEnrollURL_whenAdditionalHeadersContainAppHeaders_attachesThemVerbatim
{
    // The resolver is a dumb merger: it stamps whatever the caller supplies without
    // doing any of its own gating.
    NSString *targetURL = @"https://manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSDictionary *headers = @{MSID_BROKER_VER_KEY: @"6.1.2",
                              MSID_APP_NAME_KEY: @"Contoso",
                              MSID_APP_VER_KEY: @"1.2.3"};
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:headers];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_BROKER_VER_KEY], @"6.1.2");
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_APP_NAME_KEY], @"Contoso");
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_APP_VER_KEY], @"1.2.3");
}

- (void)testEnrollURL_whenApprovedIntuneHost_attachesContextCorrelationIdWithoutCallerHeader
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000001"]
                                                                         additionalHeaders:nil];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000001");
}

- (void)testEnrollURL_whenCallerCorrelationHeadersConflict_prefersContextCorrelationId
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSDictionary *headers = @{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000098",
                              @"Client-Request-Id": @"00000000-0000-0000-0000-000000000099"};
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000001"]
                                                                         additionalHeaders:headers];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000001");
}

- (void)testEnrollURL_whenContextIsNil_doesNotForwardCallerCorrelationHeader
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:nil
                                                                         additionalHeaders:@{@"Client-Request-Id": @"00000000-0000-0000-0000-000000000098"}];

    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);
}

- (void)testEnrollURL_whenContextCorrelationIdIsNil_doesNotForwardCallerCorrelationHeaders
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSDictionary *headers = @{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"",
                              @"Client-Request-Id": @"00000000-0000-0000-0000-000000000097"};
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                                                         additionalHeaders:headers];

    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);
}

- (void)testEnrollURL_whenDestinationIsOutsideASWebAuthAllowlist_attachesContextCorrelationHeaderAndPreservesOtherHeaders
{
    NSString *targetURL = @"https://example.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSDictionary *headers = @{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000001",
                              @"Client-Request-Id": @"00000000-0000-0000-0000-000000000099",
                              MSID_BROKER_VER_KEY: @"6.1.2"};
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000001"]
                                                                         additionalHeaders:headers];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000001");
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_BROKER_VER_KEY], @"6.1.2");
}

- (void)testEnrollURL_whenApprovedIntuneHostUsesHTTP_attachesContextCorrelationHeader
{
    NSString *targetURL = @"http://portal.manage.microsoft.com/enroll";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000001"]
                                                                         additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000099"}];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000001");
}

#pragma mark - Profile download complete host

- (void)testProfileDownloadComplete_missingDeviceId_returnsLoadRequest
{
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=https%%3A%%2F%%2Fmanage.microsoft.com%%2Fprofile",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST, MSID_INTUNE_PROFILE_INSTALL_URL_KEY];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertNotNil(decision.request);
}

- (void)testProfileDownloadComplete_missingProfileInstallURL_returnsFailWithError
{
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=device123",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST, MSID_INTUNE_DEVICE_ID_KEY];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testProfileDownloadComplete_validParams_returnsLoadRequest
{
    NSString *profileURL = @"https://manage.microsoft.com/profile.mobileconfig";
    NSString *encodedURL = [profileURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=device123&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY,
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY,
                           encodedURL];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertNotNil(decision.request);
    XCTAssertEqualObjects(decision.request.URL.absoluteString, profileURL);
}

- (void)testProfileDownloadComplete_whenCorrelationHeaderProvided_doesNotAttachIt
{
    NSString *profileURL = @"https://portal.manage.microsoft.com/profile.mobileconfig";
    NSString *encodedURL = [profileURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=device123&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY,
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY,
                           encodedURL];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:nil
                                                                         additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000003"}];

    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);
}

- (void)testProfileDownloadComplete_cachesDeviceId
{
    NSString *profileURL = @"https://manage.microsoft.com/profile.mobileconfig";
    NSString *encodedURL = [profileURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=myDeviceXYZ&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY,
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY,
                           encodedURL];
    NSURL *url = [NSURL URLWithString:urlString];

    [self.resolver resolveDecisionForURL:url
                       embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    NSError *readError = nil;
    NSString *cached = [self.deviceIdCache intuneDeviceIdWithContext:nil error:&readError];
    XCTAssertNil(readError);
    XCTAssertEqualObjects(cached, @"myDeviceXYZ");
}

- (void)testProfileDownloadComplete_malformedProfileURL_returnsFailWithError
{
    // A value with no scheme/host. NSURL may parse it as a relative URL on newer SDKs,
    // but the resolver explicitly rejects URLs missing a scheme or host.
    NSString *badURL = @"not a url at all";
    NSURLComponents *comps = [NSURLComponents new];
    comps.scheme = @"msauth";
    comps.host = MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST;
    NSURLQueryItem *di = [NSURLQueryItem queryItemWithName:MSID_INTUNE_DEVICE_ID_KEY value:@"device123"];
    NSURLQueryItem *pu = [NSURLQueryItem queryItemWithName:MSID_INTUNE_PROFILE_INSTALL_URL_KEY value:badURL];
    comps.queryItems = @[di, pu];
    NSURL *url = comps.URL;
    XCTAssertNotNil(url, @"Test input msauth URL should itself be valid");

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

#pragma mark - Compliance host

- (void)testComplianceURL_missingIntuneURL_returnsFailWithError
{
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_COMPLIANCE_HOST]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testComplianceURL_validParams_noExternalBlock_returnsLoadRequest
{
    NSString *targetURL = @"https://compliance.microsoft.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertNotNil(decision.request);
    XCTAssertEqualObjects(decision.request.URL.host, @"compliance.microsoft.com");
}

- (void)testComplianceURL_whenContextIsNil_doesNotAddInApp
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:nil
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 0);
}

- (void)testComplianceURL_whenStandaloneCompliance_doesNotAddInApp
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:NO]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 0);
}

- (void)testComplianceURL_whenEnrollOnlyOnboardingKillSwitchEnabled_addsInAppEvenWithoutOnboardingFlow
{
    self.flightProvider.boolForKeyContainer = @{
        MSID_FLIGHT_DISABLE_ENROLL_ONLY_MOBILE_ONBOARDING: @YES
    };

    NSString *targetURL = @"https://portal.manage.microsoft.com/check";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:NO]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testComplianceURL_whenNewMobileOnboarding_replacesExistingInAppWithSingleTrue
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check?in-app=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testComplianceURL_whenNewMobileOnboarding_replacesMixedCaseInAppWithSingleCanonicalTrue
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check?IN-APP=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:@"In-App" value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.name, MSID_IN_APP_KEY);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testComplianceURL_whenNewMobileOnboarding_normalizesConflictingInnerAndOuterInAppValues
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check?in-app=true";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL],
        [NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"false"]
    ];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testComplianceURL_whenNewMobileOnboardingAndDestinationUsesHTTP_normalizesInApp
{
    NSString *targetURL = @"http://portal.manage.microsoft.com/check?existing=value&in-app=false";
    NSURLComponents *outerComponents = [NSURLComponents new];
    outerComponents.scheme = MSID_SCHEME_MSAUTH;
    outerComponents.host = MSID_COMPLIANCE_HOST;
    outerComponents.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outerComponents.URL
                   embeddedWebviewController:[self createWebviewControllerForNewMobileOnboarding:YES]
                                   additionalHeaders:nil];

    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
    XCTAssertEqualObjects([self queryItemsNamed:@"existing" inURL:decision.request.URL].firstObject.value, @"value");
}

- (void)testComplianceURL_whenApprovedIntuneHost_attachesOnlyContextCorrelationHeader
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSDictionary *headers = @{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000099",
                              MSID_BROKER_VER_KEY: @"6.1.2"};
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000002"]
                                                                         additionalHeaders:headers];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000002");
    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_BROKER_VER_KEY]);
}

- (void)testComplianceURL_whenDestinationIsOutsideASWebAuthAllowlist_attachesContextCorrelationHeader
{
    NSString *targetURL = @"https://example.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000002"]
                                                                         additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000002"}];

    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000002");
}

- (void)testComplianceURL_whenApprovedIntuneHostUsesHTTP_attachesContextCorrelationHeader
{
    NSURLComponents *outer = [NSURLComponents new];
    outer.scheme = @"msauth";
    outer.host = MSID_COMPLIANCE_HOST;
    outer.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:@"http://portal.manage.microsoft.com/check"]];

    MSIDWebviewNavigationDecision *decision =
        [self.resolver resolveDecisionForURL:outer.URL
                   embeddedWebviewController:[self createWebviewControllerWithCorrelationId:@"00000000-0000-0000-0000-000000000002"]
                                   additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000099"}];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE],
                          @"00000000-0000-0000-0000-000000000002");
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 1);
    XCTAssertEqualObjects(inAppItems.firstObject.value, @"true");
}

- (void)testComplianceURL_withExternalBlock_blockReturnsNil_returnsLoadRequest
{
    NSString *targetURL = @"https://compliance.microsoft.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    // Block that returns nil simulates "no override". The resolver invokes the block
    // only when the controller exposes a non-nil externalDecidePolicyForBrowserAction.
    __block BOOL invoked = NO;
    MSIDExternalDecidePolicyForBrowserActionBlock block = ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused wv, NSURL * __unused u)
    {
        invoked = YES;
        return nil;
    };

    MSIDOAuth2EmbeddedWebviewController *webviewController = [self createWebviewControllerWithExternalBlock:block];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:webviewController
                                                                         additionalHeaders:nil];
    XCTAssertTrue(invoked, @"External block must be invoked when a webview controller is provided.");
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects(decision.request.URL.host, @"compliance.microsoft.com");
    XCTAssertEqualObjects(decision.request.URL.path, @"/check");
    NSArray<NSURLQueryItem *> *inAppItems = [self queryItemsNamed:MSID_IN_APP_KEY inURL:decision.request.URL];
    XCTAssertEqual(inAppItems.count, 0);
}

- (void)testComplianceURL_withExternalBlock_blockReturnsRequest_usesUpdatedRequest
{
    NSString *targetURL = @"https://portal.manage.microsoft.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    NSURL *overrideURL = [NSURL URLWithString:@"https://override.example.com/path"];
    NSURLRequest *overrideRequest = [NSURLRequest requestWithURL:overrideURL];

    __block NSURL *receivedURL = nil;
    MSIDExternalDecidePolicyForBrowserActionBlock block = ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused wv, NSURL *u)
    {
        receivedURL = u;
        return overrideRequest;
    };

    // The compliance external block is only invoked when the controller's
    // externalDecidePolicyForBrowserAction is non-nil.
    MSIDOAuth2EmbeddedWebviewController *webviewController = [self createWebviewControllerWithExternalBlock:block];
    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:webviewController
                                                                         additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000007"}];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects(decision.request.URL.absoluteString, @"https://override.example.com/path");
    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);

    // The URL passed to the block should use the browser:// scheme
    XCTAssertEqualObjects(receivedURL.scheme, @"browser");
}

#pragma mark - Enrollment completion host

- (void)testEnrollmentCompletion_ssoExtensionAvailable_returnsCompleteWithURL
{
    self.ssoExtensionAvailable = YES;

    NSString *urlString = [NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLLMENT_COMPLETION_HOST];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionCompleteWithURL);
    XCTAssertEqualObjects(decision.URL, url);
}

- (void)testEnrollmentCompletion_ssoExtensionUnavailable_noErrorURL_returnsFailWithError
{
    self.ssoExtensionAvailable = NO;

    NSString *urlString = [NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLLMENT_COMPLETION_HOST];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testEnrollmentCompletion_ssoExtensionUnavailable_withErrorURL_returnsLoadRequest
{
    self.ssoExtensionAvailable = NO;

    NSString *errorURL = @"https://enroll.microsoft.com/error";
    NSString *encoded = [errorURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLLMENT_COMPLETION_HOST,
                           MSID_MDM_ENROLLMENT_COMPLETION_ERROR_URL_KEY,
                           encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects(decision.request.URL.absoluteString, errorURL);
}

- (void)testEnrollmentCompletionFallback_whenCorrelationHeaderProvided_doesNotAttachIt
{
    self.ssoExtensionAvailable = NO;

    NSString *errorURL = @"https://portal.manage.microsoft.com/error";
    NSString *encoded = [errorURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLLMENT_COMPLETION_HOST,
                           MSID_MDM_ENROLLMENT_COMPLETION_ERROR_URL_KEY,
                           encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:nil
                                                                         additionalHeaders:@{MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE: @"00000000-0000-0000-0000-000000000004"}];

    XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE]);
}

#pragma mark - Whitespace-only parameter values

- (void)testEnrollURL_whitespaceOnlyIntuneURL_returnsFailWithError
{
    // A trimmed whitespace value must be treated as missing.
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLL_HOST, MSID_INTUNE_URL_KEY, @"%20%20%20"];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testComplianceURL_whitespaceOnlyIntuneURL_returnsFailWithError
{
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, @"%20%20"];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testProfileDownloadComplete_whitespaceOnlyDeviceId_doesNotCache
{
    NSString *profileURL = @"https://manage.microsoft.com/profile.mobileconfig";
    NSString *encodedURL = [profileURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY, @"%20%20",
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY, encodedURL];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);

    NSError *readError = nil;
    NSString *cached = [self.deviceIdCache intuneDeviceIdWithContext:nil error:&readError];
    XCTAssertNil(cached, @"Whitespace-only device id must not be persisted.");
}

- (void)testProfileDownloadComplete_whitespaceOnlyProfileInstallURL_returnsFailWithError
{
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=device123&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY,
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY, @"%20%20"];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

- (void)testEnrollmentCompletion_ssoExtensionUnavailable_whitespaceErrorURL_returnsFailWithError
{
    self.ssoExtensionAvailable = NO;

    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_MDM_ENROLLMENT_COMPLETION_HOST,
                           MSID_MDM_ENROLLMENT_COMPLETION_ERROR_URL_KEY, @"%20%20"];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                                 embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertNotNil(decision.error);
}

#pragma mark - Compliance legacy 'browser' scheme rewrite

- (void)testComplianceURL_legacySchemeRewrite_preservesHostPathAndQuery
{
    NSString *targetURL = @"https://compliance.microsoft.com/check?foo=bar";

    // Use NSURLComponents so '?' and '=' in the inner URL are percent-encoded.
    NSURLComponents *outer = [NSURLComponents new];
    outer.scheme = @"msauth";
    outer.host = MSID_COMPLIANCE_HOST;
    outer.queryItems = @[[NSURLQueryItem queryItemWithName:MSID_INTUNE_URL_KEY value:targetURL]];
    NSURL *url = outer.URL;
    XCTAssertNotNil(url);

    __block NSURL *receivedURL = nil;
    MSIDExternalDecidePolicyForBrowserActionBlock block = ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused wv, NSURL *u)
    {
        receivedURL = u;
        return nil;
    };

    MSIDOAuth2EmbeddedWebviewController *webviewController = [self createWebviewControllerWithExternalBlock:block];
    [self.resolver resolveDecisionForURL:url
               embeddedWebviewController:webviewController
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(receivedURL);
    XCTAssertEqualObjects(receivedURL.scheme, @"browser");
    XCTAssertEqualObjects(receivedURL.host, @"compliance.microsoft.com");
    XCTAssertEqualObjects(receivedURL.path, @"/check");
    XCTAssertTrue([receivedURL.query containsString:@"foo=bar"],
                  @"Query string should survive the scheme rewrite. Got: %@", receivedURL.query);
}

- (void)testComplianceURL_externalBlockNotInvoked_whenWebviewControllerIsNil
{
    NSString *targetURL = @"https://compliance.microsoft.com/check";
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=%@",
                           MSID_COMPLIANCE_HOST, MSID_INTUNE_URL_KEY, encoded];
    NSURL *url = [NSURL URLWithString:urlString];

    // Even with the block defined locally, passing a nil controller means the resolver
    // has no externalDecidePolicyForBrowserAction to invoke.
    __block BOOL invoked = NO;
    MSIDExternalDecidePolicyForBrowserActionBlock block __unused = ^NSURLRequest * _Nullable(MSIDOAuth2EmbeddedWebviewController * __unused wv, NSURL * __unused u)
    {
        invoked = YES;
        return nil;
    };

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url
                                                         embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertFalse(invoked, @"External block must not be invoked when no webview controller is provided.");
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
}

- (void)testProfileDownloadComplete_whenProviderIsNil_shouldNotCrash
{
    MSIDUXCallbackProvider.uxCallbackProvider = nil;

    NSString *profileURL = @"https://manage.microsoft.com/profile.mobileconfig";
    NSString *encodedURL = [profileURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"msauth://%@?%@=device123&%@=%@",
                           MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST,
                           MSID_INTUNE_DEVICE_ID_KEY,
                           MSID_INTUNE_PROFILE_INSTALL_URL_KEY,
                           encodedURL];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
}

#pragma mark - Cancel Notification on Enrollment Completion

- (void)testEnrollmentCompletion_whenProviderSet_shouldCancelNotification
{
    MSIDMockUXCallbackProvider *mockProvider = [MSIDMockUXCallbackProvider new];
    MSIDUXCallbackProvider.uxCallbackProvider = mockProvider;
    self.ssoExtensionAvailable = YES;

    NSString *urlString = [NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLLMENT_COMPLETION_HOST];
    NSURL *url = [NSURL URLWithString:urlString];

    [self.resolver resolveDecisionForURL:url embeddedWebviewController:nil
                                                                         additionalHeaders:nil];

    XCTAssertTrue(mockProvider.cancelCalled, @"Cancel should be invoked on enrollment completion.");
}

- (void)testEnrollmentCompletion_whenProviderIsNil_shouldNotCrash
{
    MSIDUXCallbackProvider.uxCallbackProvider = nil;
    self.ssoExtensionAvailable = YES;

    NSString *urlString = [NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLLMENT_COMPLETION_HOST];
    NSURL *url = [NSURL URLWithString:urlString];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:nil
                                                                         additionalHeaders:nil];
    XCTAssertNotNil(decision);
    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionCompleteWithURL);
}

#pragma mark - Onboarding telemetry step stamping

- (MSIDOAuth2EmbeddedWebviewController *)controllerWithOnboardingBuilder:(MSIDOnboardingBlobBuilder *)builder
{
    MSIDOAuth2EmbeddedWebviewController *controller = [self createWebviewControllerWithExternalBlock:nil];
    controller.onboardingBlobBuilder = builder;
    return controller;
}

- (NSString *)enrollishURLForHost:(NSString *)host targetURL:(NSString *)targetURL
{
    NSString *encoded = [targetURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    return [NSString stringWithFormat:@"msauth://%@?%@=%@", host, MSID_INTUNE_URL_KEY, encoded];
}

- (void)testResolveEnroll_whenIntuneUrlMissing_shouldStampMdmEnrollmentUrlMissing
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLL_HOST]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertTrue([[builder msidStampedStepIds] containsObject:MSIDOnboardingBlobStepMdmEnrollmentUrlMissing]);
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqualObjects(blob[MSIDOnboardingBlobFieldBlockingErrors], @[@"530003"]);
}

- (void)testResolveEnroll_whenValidIntuneUrl_shouldStampMdmEnrollmentStarted
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[self enrollishURLForHost:MSID_MDM_ENROLL_HOST targetURL:@"https://manage.microsoft.com/enroll"]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSString *> *steps = [builder msidStampedStepIds];
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentStarted]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentRequestMalformed]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentRequired]);
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqualObjects(blob[MSIDOnboardingBlobFieldBlockingErrors], @[@"530003"]);
    XCTAssertEqualObjects(blob[MSIDOnboardingBlobFieldLastBlockingError], @"530003");
}

- (void)testResolveEnroll_whenHeadersAlsoContainMdmRequired_shouldRecordBlockingErrorOnce
{
    for (NSNumber *headersFirst in @[@YES, @NO])
    {
        MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
        [builder addBlockingError:@"65001"];
        MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
        NSURL *url = [NSURL URLWithString:[self enrollishURLForHost:MSID_MDM_ENROLL_HOST targetURL:@"https://manage.microsoft.com/enroll"]];
        NSDictionary *headers = @{MSID_OAUTH2_CLIENT_TELEMETRY : @"2,530003,0,,"};
        NSURL *responseURL = [NSURL URLWithString:@"https://login.microsoftonline.com"];

        if (headersFirst.boolValue)
        {
            [builder processResponseHeaders:headers responseURL:responseURL];
        }

        MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                             additionalHeaders:nil];

        if (!headersFirst.boolValue)
        {
            [builder processResponseHeaders:headers responseURL:responseURL];
        }

        NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
        XCTAssertEqualObjects(blob[MSIDOnboardingBlobFieldBlockingErrors], (@[@"65001", @"530003"]));
        XCTAssertEqualObjects(blob[MSIDOnboardingBlobFieldLastBlockingError], @"530003");
        XCTAssertTrue([[builder msidStampedStepIds] containsObject:MSIDOnboardingBlobStepMdmEnrollmentRequired]);
    }
}

- (void)testResolveProfileDownload_whenContinueUrlMissing_shouldStampProfileInstallUrlMissing
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@?%@=device123",
                                       MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST, MSID_INTUNE_DEVICE_ID_KEY]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertTrue([[builder msidStampedStepIds] containsObject:MSIDOnboardingBlobStepProfileInstallUrlMissing]);
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqual([blob[MSIDOnboardingBlobFieldBlockingErrors] count], 0);
}

- (void)testResolveProfileDownload_whenContinueUrlMalformed_shouldStampProfileInstallUrlMalformed
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@?%@=notaurl",
                                       MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST, MSID_INTUNE_PROFILE_INSTALL_URL_KEY]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertTrue([[builder msidStampedStepIds] containsObject:MSIDOnboardingBlobStepProfileInstallUrlMalformed]);
}

- (void)testResolveProfileDownload_whenValidUrlAndProviderNil_shouldStampCompletedOnly
{
    MSIDUXCallbackProvider.uxCallbackProvider = nil;

    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSString *encoded = [@"https://manage.microsoft.com/profile.mobileconfig" stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@?%@=%@",
                                       MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST, MSID_INTUNE_PROFILE_INSTALL_URL_KEY, encoded]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSString *> *steps = [builder msidStampedStepIds];
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepProfileDownloadCompleted]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepProfileInstallNotificationScheduled]);
}

- (void)testResolveCompliance_whenValidIntuneUrl_shouldStampComplianceRemediationMSAuthRedirect
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[self enrollishURLForHost:MSID_COMPLIANCE_HOST targetURL:@"https://manage.microsoft.com/compliance"]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSString *> *steps = [builder msidStampedStepIds];
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepComplianceRemediationMSAuthRedirect]);
    XCTAssertFalse([steps containsObject:MSIDOnboardingBlobStepComplianceRemediationRequestMalformed]);
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqual([blob[MSIDOnboardingBlobFieldBlockingErrors] count], 0);
}

- (void)testResolveCompliance_whenIntuneUrlMissing_shouldStampComplianceRemediationUrlMissing
{
    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_COMPLIANCE_HOST]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    NSArray<NSString *> *steps = [builder msidStampedStepIds];
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepComplianceRemediationMSAuthRedirect]);
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepComplianceRemediationUrlMissing]);
}

- (void)testResolveEnrollmentCompletion_whenSSOUnavailableNoErrorURL_shouldStampSSOExtensionUnavailable
{
    self.ssoExtensionAvailable = NO;

    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@", MSID_MDM_ENROLLMENT_COMPLETION_HOST]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionFailWithError);
    XCTAssertTrue([[builder msidStampedStepIds] containsObject:MSIDOnboardingBlobStepSSOExtensionUnavailable]);
    NSData *data = [[builder finalizeBlob] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *blob = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqual([blob[MSIDOnboardingBlobFieldBlockingErrors] count], 0);
}

- (void)testResolveEnrollmentCompletion_whenSSOUnavailableWithErrorURL_shouldStampMdmEnrollmentCompletionRetryStarted
{
    self.ssoExtensionAvailable = NO;

    MSIDOnboardingBlobBuilder *builder = [MSIDOnboardingBlobBuilder msidTestBuilder];
    MSIDOAuth2EmbeddedWebviewController *controller = [self controllerWithOnboardingBuilder:builder];
    NSString *encoded = [@"https://enroll.microsoft.com/error" stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"msauth://%@?%@=%@",
                                       MSID_MDM_ENROLLMENT_COMPLETION_HOST, MSID_MDM_ENROLLMENT_COMPLETION_ERROR_URL_KEY, encoded]];

    MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:url embeddedWebviewController:controller
                                                                         additionalHeaders:nil];

    XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
    NSArray<NSString *> *steps = [builder msidStampedStepIds];
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepSSOExtensionUnavailable]);
    XCTAssertTrue([steps containsObject:MSIDOnboardingBlobStepMdmEnrollmentCompletionRetryStarted]);
}

#pragma mark - Nested Intune DUNA Forwarding, Stripping & Arming (Broker & Non-Broker)

- (MSIDOAuth2EmbeddedWebviewController *)createOnboardingDunaControllerWithStartURLString:(NSString *)startURLString
                                                               isNewMobileOnboardingFlow:(BOOL)isNewMobileOnboardingFlow
                                                                     ewvOwnerEnabledSlot:(BOOL)ewvOwnerEnabledSlot
{
    MSIDInteractiveRequestParameters *context = [MSIDInteractiveRequestParameters new];
    context.isNewMobileOnboardingFlow = isNewMobileOnboardingFlow;
    [[context ensureMobileOnboardingState] tryConsumeInitialAuthorizeOwnerHeaderSlotWithDecision:ewvOwnerEnabledSlot];

    NSURL *startURL = [NSURL URLWithString:startURLString];
    MSIDOAuth2EmbeddedWebviewController *controller = [[MSIDOAuth2EmbeddedWebviewController alloc]
                                                       initWithStartURL:startURL
                                                                 endURL:[NSURL URLWithString:@"msauth://com.microsoft.azureauthenticator"]
                                                                webview:nil
                                                          customHeaders:nil
                                                         platfromParams:nil
                                                                context:context];
    controller.initialAuthorizeURL = startURL;
    return controller;
}

- (void)testResolveEnrollAndCompliance_whenBrokerMobileOnboardingEligible_shouldForwardWebAuthnAndSwitchBrowserStripOwnerHeaderAndArmDuna
{
    NSString *initialURL = @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=app1&webauthn=1&switch_browser=1";
    NSArray<NSString *> *redirects = @[
        @"msauth://enroll?intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fenrollment%3Ffoo%3Dbar",
        @"msauth://compliance?intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fcompliance%3Ffoo%3Dbar"
    ];

    for (NSString *redirectString in redirects)
    {
        MSIDOAuth2EmbeddedWebviewController *controller = [self createOnboardingDunaControllerWithStartURLString:initialURL
                                                                                      isNewMobileOnboardingFlow:YES
                                                                                            ewvOwnerEnabledSlot:YES];
        MSIDInteractiveRequestParameters *params = (MSIDInteractiveRequestParameters *)controller.context;
        XCTAssertFalse(params.mobileOnboardingState.isNestedIntuneDunaArmed);

        NSDictionary<NSString *, NSString *> *headers = @{
            MSID_REFRESH_TOKEN_CREDENTIAL: @"prt-cred",
            @"Sec-MS-AppId": @"smuggled-owner-id"
        };
        MSIDWebviewNavigationDecision *decision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:redirectString]
                                                             embeddedWebviewController:controller
                                                                     additionalHeaders:headers];

        XCTAssertEqual(decision.type, MSIDWebviewNavigationDecisionLoadRequest);
        XCTAssertTrue(params.mobileOnboardingState.isNestedIntuneDunaArmed);
        if ([redirectString hasPrefix:@"msauth://enroll"])
        {
            XCTAssertEqualObjects([decision.request valueForHTTPHeaderField:MSID_REFRESH_TOKEN_CREDENTIAL], @"prt-cred");
        }
        else
        {
            XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_REFRESH_TOKEN_CREDENTIAL]);
        }
        XCTAssertNil([decision.request valueForHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME]);

        NSDictionary *query = [decision.request.URL msidQueryParameters];
        XCTAssertEqualObjects(query[@"foo"], @"bar");
        XCTAssertEqualObjects(query[MSID_IN_APP_KEY], @"true");
        XCTAssertEqualObjects(query[MSID_WEBAUTHN_QUERY_PARAM_KEY], @"1");
        XCTAssertEqualObjects(query[MSID_BROWSER_RESPONSE_SWITCH_BROWSER], @"1");
        XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:decision.request.URL].count, 1U);
        XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:decision.request.URL].count, 1U);
    }
}

- (void)testResolveEnrollAndCompliance_whenSwitchBrowserPresentWithoutWebAuthn_shouldForwardSwitchBrowserIndependentlyAndArmDuna
{
    NSString *initialURL = @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=app1&switch_browser=1";

    // 1. Enroll adds webauthn=1 (isEnrollFlow) AND forwards switch_browser=1 independently.
    MSIDOAuth2EmbeddedWebviewController *enrollController = [self createOnboardingDunaControllerWithStartURLString:initialURL
                                                                                         isNewMobileOnboardingFlow:YES
                                                                                               ewvOwnerEnabledSlot:YES];
    MSIDWebviewNavigationDecision *enrollDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:@"msauth://enroll?intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fenrollment"]
                                                               embeddedWebviewController:enrollController
                                                                       additionalHeaders:nil];
    XCTAssertEqual(enrollDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertTrue(((MSIDInteractiveRequestParameters *)enrollController.context).mobileOnboardingState.isNestedIntuneDunaArmed);
    XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:enrollDecision.request.URL].count, 1U);
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:enrollDecision.request.URL].count, 1U);

    // 2. Non-Broker / CBA-only compliance forwards switch_browser=1 WITHOUT requiring or adding webauthn=1.
    MSIDOAuth2EmbeddedWebviewController *complianceController = [self createOnboardingDunaControllerWithStartURLString:initialURL
                                                                                             isNewMobileOnboardingFlow:YES
                                                                                                   ewvOwnerEnabledSlot:YES];
    MSIDWebviewNavigationDecision *complianceDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:@"msauth://compliance?intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fcompliance"]
                                                                   embeddedWebviewController:complianceController
                                                                           additionalHeaders:nil];
    XCTAssertEqual(complianceDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertTrue(((MSIDInteractiveRequestParameters *)complianceController.context).mobileOnboardingState.isNestedIntuneDunaArmed);
    XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:complianceDecision.request.URL].count, 0U);
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:complianceDecision.request.URL].count, 1U);
}

- (void)testResolveEnrollAndCompliance_whenSmuggledParamsAndIneligibleSessionOrUntrustedHost_shouldStripParamsAndDisarmDuna
{
    NSString *smuggledEnroll = @"msauth://enroll?webauthn=1&SWITCH_BROWSER=1&intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fenrollment%3FWebAuthn%3D1%26switch_browser%3D1%26keep%3Dyes";

    // 1. Initial /authorize lacked switch_browser=1 -> strip smuggled switch_browser and keep disarmed.
    MSIDOAuth2EmbeddedWebviewController *noSwitchController = [self createOnboardingDunaControllerWithStartURLString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?webauthn=1"
                                                                                          isNewMobileOnboardingFlow:YES
                                                                                                ewvOwnerEnabledSlot:YES];
    MSIDWebviewNavigationDecision *noSwitchDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:smuggledEnroll]
                                                                 embeddedWebviewController:noSwitchController
                                                                         additionalHeaders:nil];
    XCTAssertEqual(noSwitchDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqualObjects([noSwitchDecision.request.URL msidQueryParameters][@"keep"], @"yes");
    XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:noSwitchDecision.request.URL].count, 1U);
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:noSwitchDecision.request.URL].count, 0U);
    XCTAssertFalse(((MSIDInteractiveRequestParameters *)noSwitchController.context).mobileOnboardingState.isNestedIntuneDunaArmed);

    // 2. EwvOwner disabled on initial /authorize -> strip smuggled switch_browser and keep disarmed.
    MSIDOAuth2EmbeddedWebviewController *ownerOffController = [self createOnboardingDunaControllerWithStartURLString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?webauthn=1&switch_browser=1"
                                                                                          isNewMobileOnboardingFlow:YES
                                                                                                ewvOwnerEnabledSlot:NO];
    MSIDWebviewNavigationDecision *ownerOffDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:smuggledEnroll]
                                                                 embeddedWebviewController:ownerOffController
                                                                         additionalHeaders:nil];
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:ownerOffDecision.request.URL].count, 0U);
    XCTAssertFalse(((MSIDInteractiveRequestParameters *)ownerOffController.context).mobileOnboardingState.isNestedIntuneDunaArmed);

    // 3. Non-Broker standalone compliance (isNewMobileOnboardingFlow = NO) -> strips both webauthn & switch_browser and disarms.
    MSIDOAuth2EmbeddedWebviewController *nonBrokerController = [self createOnboardingDunaControllerWithStartURLString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?webauthn=1&switch_browser=1"
                                                                                           isNewMobileOnboardingFlow:NO
                                                                                                 ewvOwnerEnabledSlot:YES];
    MSIDInteractiveRequestParameters *nonBrokerParams = (MSIDInteractiveRequestParameters *)nonBrokerController.context;
    XCTAssertTrue([nonBrokerParams.mobileOnboardingState armNestedIntuneDunaIfEligible]);

    NSString *smuggledCompliance = @"msauth://compliance?webauthn=1&switch_browser=1&intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fcompliance%3Fwebauthn%3D1%26switch_browser%3D1";
    MSIDWebviewNavigationDecision *nonBrokerDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:smuggledCompliance]
                                                                  embeddedWebviewController:nonBrokerController
                                                                          additionalHeaders:nil];
    XCTAssertEqual(nonBrokerDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:nonBrokerDecision.request.URL].count, 0U);
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:nonBrokerDecision.request.URL].count, 0U);
    XCTAssertFalse(nonBrokerParams.mobileOnboardingState.isNestedIntuneDunaArmed);

    // 4. Untrusted Intune host -> strips DUNA params and disarms previously armed state.
    MSIDOAuth2EmbeddedWebviewController *untrustedController = [self createOnboardingDunaControllerWithStartURLString:@"https://login.microsoftonline.com/common/oauth2/v2.0/authorize?webauthn=1&switch_browser=1"
                                                                                           isNewMobileOnboardingFlow:YES
                                                                                                 ewvOwnerEnabledSlot:YES];
    MSIDInteractiveRequestParameters *untrustedParams = (MSIDInteractiveRequestParameters *)untrustedController.context;
    XCTAssertTrue([untrustedParams.mobileOnboardingState armNestedIntuneDunaIfEligible]);

    NSString *evilEnroll = @"msauth://enroll?intuneRedirectUrl=https%3A%2F%2Fevil.contoso.com%2Fenrollment%3Fwebauthn%3D1%26switch_browser%3D1";
    MSIDWebviewNavigationDecision *evilDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:evilEnroll]
                                                             embeddedWebviewController:untrustedController
                                                                     additionalHeaders:nil];
    XCTAssertEqual(evilDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertEqual([self queryItemsNamed:MSID_WEBAUTHN_QUERY_PARAM_KEY inURL:evilDecision.request.URL].count, 0U);
    XCTAssertEqual([self queryItemsNamed:MSID_BROWSER_RESPONSE_SWITCH_BROWSER inURL:evilDecision.request.URL].count, 0U);
    XCTAssertFalse(untrustedParams.mobileOnboardingState.isNestedIntuneDunaArmed);

    // 5. External browser action override -> disarms nested DUNA even when Intune host is trusted.
    XCTAssertTrue([untrustedParams.mobileOnboardingState armNestedIntuneDunaIfEligible]);
    untrustedController.externalDecidePolicyForBrowserAction = ^NSURLRequest *(__unused MSIDOAuth2EmbeddedWebviewController *wv, __unused NSURL *url)
    {
        return [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://portal.manage.microsoft.com/custom"]];
    };
    MSIDWebviewNavigationDecision *overrideDecision = [self.resolver resolveDecisionForURL:[NSURL URLWithString:@"msauth://enroll?intuneRedirectUrl=https%3A%2F%2Fportal.manage.microsoft.com%2Fenrollment"]
                                                                 embeddedWebviewController:untrustedController
                                                                         additionalHeaders:nil];
    XCTAssertEqual(overrideDecision.type, MSIDWebviewNavigationDecisionLoadRequest);
    XCTAssertFalse(untrustedParams.mobileOnboardingState.isNestedIntuneDunaArmed);
    XCTAssertEqualObjects(overrideDecision.request.URL.absoluteString, @"https://portal.manage.microsoft.com/custom");
}

@end

#endif // !MSID_EXCLUDE_WEBKIT
