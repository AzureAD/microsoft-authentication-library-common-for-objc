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

#import <XCTest/XCTest.h>
#import "MSIDRequestParameters.h"
#import "MSIDTokenResult.h"
#import "MSIDTestURLResponse+Util.h"
#import "MSIDAADV2Oauth2Factory.h"
#import "MSIDTokenResponse.h"
#import "MSIDAccessToken.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDTelemetryTestDispatcher.h"
#import "MSIDTelemetry.h"
#import "MSIDApplicationTestUtil.h"
#import "MSIDWebWPJResponse.h"
#import "MSIDBrokerInteractiveController.h"
#import "MSIDTestBrokerResponseHandler.h"
#import "MSIDTestTokenRequestProvider.h"
#import "MSIDRefreshToken.h"
#import "MSIDTestURLSession.h"
#import "MSIDAADNetworkConfiguration.h"
#import "MSIDAadAuthorityCache.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDTestLocalInteractiveController.h"
#import "MSIDTestIdentifiers.h"
#import "MSIDTestParametersProvider.h"
#import "MSIDDefaultBrokerResponseHandler.h"
#import "MSIDDefaultTokenResponseValidator.h"
#import "MSIDTestIdTokenUtil.h"
#import "NSDictionary+MSIDTestUtil.h"
#import "MSIDTestBrokerResponseHelper.h"
#import "NSData+MSIDExtensions.h"
#import "MSIDTestBrokerKeyProviderHelper.h"
#import "MSIDTestSwizzle.h"
#import "MSIDAppExtensionUtil.h"
#import "MSIDThrottlingService.h"
#import "MSIDThrottlingRefreshing.h"
#import "MSIDDIContainer.h"
#import "MSIDDefaultTokenRequestProvider.h"
#import "MSIDAccountMetadataCacheAccessor.h"
#import "MSIDDefaultTokenCacheAccessor.h"
#import "MSIDOnboardingStatus.h"
#import "MSIDOnboardingStatusCache.h"
#import "MSIDTestCacheDataSource.h"
#import "MSIDCacheItemJsonSerializer.h"
#import "MSIDCredentialCacheItem.h"
#import "MSIDBrokerInvocationOptions.h"
#import "MSIDBrokerConstants.h"
#import "NSURL+MSIDExtensions.h"
#import "MSIDAADAuthority.h"
#import "MSIDBrokerKeyProvider.h"
#import "MSIDBrokerTokenRequest.h"
#import "MSIDBrokerResponseHandler+Internal.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDDefaultCredentialCacheQuery.h"
#import "MSIDSilentController.h"
#import "MSIDCache.h"
#import "MSIDIntuneInMemoryCacheDataSource.h"
#import "MSIDIntuneEnrollmentIdsCache.h"
#import "MSIDIntuneMAMResourcesCache.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDConfiguration.h"

@interface MSIDBrokerInteractiveController ()
+ (void)setCurrentBrokerController:(MSIDBrokerInteractiveController *)currentBrokerController;
+ (MSIDBrokerInteractiveController *)currentBrokerController;
+ (void)setCurrentBrokerRequest:(MSIDBrokerTokenRequest *)currentBrokerRequest;
+ (MSIDBrokerTokenRequest *)currentBrokerRequest;
+ (void)stopTrackingAppState;
- (BOOL)hasCompletionBlock;
@property (nonatomic, readwrite) BOOL isReplayRequest;
@property (nonatomic, readonly) id brokerKeyProvider;
@end

@interface MSIDOnboardingStatusCache ()
@property (nonatomic) id<MSIDExtendedTokenCacheDataSource> dataSource;
@end

#if !AD_BROKER

@interface MSIDReplayTestPlatform : NSObject
@property (nonatomic) BOOL brokerInstalled;
@property (nonatomic) BOOL openSucceeds;
@property (nonatomic) UIApplicationState applicationState;
@property (nonatomic) NSMutableArray<NSURL *> *openedURLs;
@property (nonatomic) NSMutableArray<NSURL *> *writtenURLs;
@property (nonatomic, copy) void (^onOpenURL)(void);
@end

@implementation MSIDReplayTestPlatform

+ (UIApplication *)sharedApplication
{
    return [MSIDDIContainer.sharedInstance resolveClass:MSIDReplayTestPlatform.class];
}

+ (void)sharedApplicationOpenURL:(NSURL *)url
                         options:(NSDictionary *)options
               completionHandler:(void (^)(BOOL))completionHandler
{
    [[self sharedApplication] openURL:url options:options completionHandler:completionHandler];
}

+ (UIPasteboard *)pasteboardWithName:(__unused NSString *)name create:(__unused BOOL)create
{
    return [MSIDDIContainer.sharedInstance resolveClass:MSIDReplayTestPlatform.class];
}

- (void)openURL:(NSURL *)url options:(__unused NSDictionary *)options completionHandler:(void (^)(BOOL))completionHandler
{
    [self.openedURLs addObject:url];
    completionHandler(self.openSucceeds);
    if (self.onOpenURL)
    {
        self.onOpenURL();
    }
}

- (void)setURL:(NSURL *)url
{
    [self.writtenURLs addObject:url];
}

@end

@interface MSIDReplayTestKeyProvider : NSObject
@property (nonatomic) NSUInteger keyReadCount;
@property (nonatomic) NSUInteger applicationTokenReadCount;
@property (nonatomic, copy) NSString *base64Key;
- (instancetype)initWithGroup:(NSString *)group;
@end

@implementation MSIDReplayTestKeyProvider

- (instancetype)initWithGroup:(__unused NSString *)group
{
    return [super init];
}

- (NSString *)base64BrokerKeyWithContext:(__unused id<MSIDRequestContext>)context
                                  error:(__unused NSError *__autoreleasing *)error
{
    self.keyReadCount++;
    return self.base64Key ?: @"test-broker-key";
}

- (NSString *)getApplicationToken:(__unused NSString *)clientId error:(__unused NSError *__autoreleasing *)error
{
    self.applicationTokenReadCount++;
    return @"test-application-token";
}

@end

@interface MSIDReplayTestOnboardingCache : NSObject
@property (nonatomic) MSIDOnboardingStatus *status;
- (BOOL)setWithStatus:(MSIDOnboardingStatus *)status;
- (MSIDOnboardingStatus *)getOnboardingStatus;
- (BOOL)clear:(NSString *)bundleId;
@end

@implementation MSIDReplayTestOnboardingCache

- (BOOL)setWithStatus:(MSIDOnboardingStatus *)status
{
    self.status = status;
    return YES;
}

- (MSIDOnboardingStatus *)getOnboardingStatus
{
    return self.status ?: [MSIDOnboardingStatus new];
}

- (BOOL)clear:(__unused NSString *)bundleId
{
    self.status = nil;
    return YES;
}

@end

@interface MSIDReplayTestBrokerOptions : MSIDBrokerInvocationOptions
@property (nonatomic) MSIDReplayTestPlatform *platform;
@end

@implementation MSIDReplayTestBrokerOptions

- (BOOL)isRequiredBrokerPresent
{
    return self.platform.brokerInstalled;
}

@end

@interface MSIDReplayTestAuthority : MSIDAADAuthority
@end

@implementation MSIDReplayTestAuthority

- (void)resolveAndValidate:(__unused BOOL)validate
         userPrincipalName:(__unused NSString *)upn
                   context:(__unused id<MSIDRequestContext>)context
           completionBlock:(MSIDAuthorityInfoBlock)completionBlock
{
    completionBlock(self.url, YES, nil);
}

@end

// Separate from the legacy integration fixture so setup and cleanup never access the Keychain.
@interface MSIDBrokerReplayTests : XCTestCase
@property (nonatomic) MSIDReplayTestPlatform *platform;
@property (nonatomic) MSIDReplayTestKeyProvider *keyProvider;
@property (nonatomic) MSIDReplayTestOnboardingCache *onboardingCache;
@property (nonatomic) MSIDBrokerInteractiveController *controller;
@property (nonatomic) NSURL *installURL;
@property (nonatomic) NSURL *brokerURL;
@property (nonatomic) NSDictionary *savedResumeState;
@property (nonatomic) MSIDTokenResult *result;
@property (nonatomic) NSError *error;
@property (nonatomic) NSUInteger completionCount;
@end

@implementation MSIDBrokerReplayTests

- (void)setUp
{
    [super setUp];
    self.platform = [MSIDReplayTestPlatform new];
    self.platform.openSucceeds = YES;
    self.platform.applicationState = UIApplicationStateActive;
    self.platform.openedURLs = [NSMutableArray new];
    self.platform.writtenURLs = [NSMutableArray new];
    self.onboardingCache = [MSIDReplayTestOnboardingCache new];
    MSIDDIContainer *container = MSIDDIContainer.sharedInstance;
    [container reset];
    MSIDReplayTestPlatform *platform = self.platform;
    MSIDReplayTestOnboardingCache *cache = self.onboardingCache;
    [container registerClass:MSIDReplayTestPlatform.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return platform; }];
    [container registerClass:MSIDAppExtensionUtil.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return MSIDReplayTestPlatform.class; }];
    [container registerClass:UIPasteboard.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return MSIDReplayTestPlatform.class; }];
    [container registerClass:MSIDBrokerKeyProvider.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return MSIDReplayTestKeyProvider.class; }];
    [container registerClass:MSIDOnboardingStatusCache.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return cache; }];
    self.installURL = [NSURL URLWithString:@"itms-apps://itunes.apple.com/app/test-broker"];
    self.brokerURL = [NSURL URLWithString:[NSString stringWithFormat:@"msauthv2://broker?client_id=%@", DEFAULT_TEST_CLIENT_ID]];
    self.savedResumeState = [NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
}

- (void)tearDown
{
    [MSIDBrokerInteractiveController stopTrackingAppState];
    [MSIDBrokerInteractiveController setCurrentBrokerController:nil];
    [MSIDBrokerInteractiveController setCurrentBrokerRequest:nil];
    [MSIDDIContainer.sharedInstance reset];
    if (self.savedResumeState)
    {
        [NSUserDefaults.standardUserDefaults setObject:self.savedResumeState forKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    }
    else
    {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    }
    [super tearDown];
}

- (void)startInstallRequest
{
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDTestParametersProvider testInteractiveParameters];
    parameters.authority = [[MSIDReplayTestAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common"]
                                                           rawTenant:nil context:nil error:nil];
    MSIDReplayTestBrokerOptions *options = [[MSIDReplayTestBrokerOptions alloc] initWithRequiredBrokerType:MSIDRequiredBrokerTypeDefault
                                                                                           protocolType:MSIDBrokerProtocolTypeCustomScheme
                                                                                      aadRequestVersion:MSIDBrokerAADRequestVersionV2];
    options.platform = self.platform;
    parameters.brokerInvocationOptions = options;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil
                                                                                 testWebMSAuthResponse:nil
                                                                                      brokerRequestURL:self.brokerURL
                                                                                      resumeDictionary:@{}];
    NSError *error = nil;
    self.controller = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                               tokenRequestProvider:provider
                                                                                  brokerInstallLink:self.installURL
                                                                                              error:&error];
    XCTAssertNotNil(self.controller);
    XCTAssertNil(error);
    self.keyProvider = self.controller.brokerKeyProvider;
    XCTestExpectation *opened = [self expectationWithDescription:@"Initial installation launch"];
    self.platform.onOpenURL = ^{ [opened fulfill]; };
    __weak typeof(self) weakSelf = self;
    [self.controller acquireToken:^(MSIDTokenResult *result, NSError *acquireTokenError)
    {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.completionCount++;
        strongSelf.result = result;
        strongSelf.error = acquireTokenError;
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
    self.platform.onOpenURL = nil;
    XCTAssertEqualObjects(self.platform.openedURLs, (@[self.installURL]));
    XCTAssertEqual(self.platform.writtenURLs.count, 1u);
    XCTAssertEqualObjects(self.platform.writtenURLs.firstObject.scheme, self.brokerURL.scheme);
    XCTAssertEqualObjects([self.platform.writtenURLs.firstObject msidQueryParameters][@"sourceApplication"], NSBundle.mainBundle.bundleIdentifier);
    XCTAssertNil([self.platform.writtenURLs.firstObject msidQueryParameters][MSID_IGNORE_BROKER_REQUEST]);
    XCTAssertEqual(self.keyProvider.keyReadCount, 1u);
    XCTAssertEqual(self.keyProvider.applicationTokenReadCount, 1u);
    XCTAssertEqual(self.completionCount, 0u);
    XCTAssertEqual([self.onboardingCache getOnboardingStatus].phase, MSIDOnboardingPhaseBrokerInteractiveInProgress);
}

- (void)returnToClient
{
    XCTestExpectation *foreground = [self expectationWithDescription:@"Foreground notifications handled"];
    dispatch_async(dispatch_get_main_queue(), ^
    {
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        [foreground fulfill];
    });
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
}

- (void)assertReplayFinished
{
    [self returnToClient];
    XCTAssertEqual(self.platform.openedURLs.count, 2u);
    XCTAssertEqual(self.platform.writtenURLs.count, 1u);
    XCTAssertEqual(self.completionCount, 1u);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
    XCTAssertEqual([self.onboardingCache getOnboardingStatus].phase, MSIDOnboardingPhaseNone);
}

- (void)testAcquireToken_whenBrokerInstalledAfterInstallPrompt_shouldReplayToBroker
{
    [self startInstallRequest];
    self.platform.brokerInstalled = YES;
    [self returnToClient];
    NSURL *replayURL = [self.brokerURL msidURLWithQueryParameters:@{MSID_IGNORE_BROKER_REQUEST: @"1"}];
    XCTAssertEqualObjects(self.platform.openedURLs, (@[self.installURL, replayURL]));
    XCTAssertTrue(self.controller.isReplayRequest);
    XCTAssertEqual(self.platform.writtenURLs.count, 1u);
    XCTAssertEqual(self.completionCount, 0u);

    MSIDTokenResult *result = [MSIDTokenResult new];
    MSIDTestBrokerResponseHandler *handler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:result testError:nil];
    XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                                     sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                 brokerResponseHandler:handler]);
    XCTAssertEqualObjects(self.result, result);
    XCTAssertNil(self.error);
    [self assertReplayFinished];
}

- (void)testAcquireToken_whenBrokerLaunchFailsAfterInstallPrompt_shouldReturnError
{
    [self startInstallRequest];
    self.platform.brokerInstalled = YES;
    self.platform.openSucceeds = NO;
    [self returnToClient];
    NSURL *replayURL = [self.brokerURL msidURLWithQueryParameters:@{MSID_IGNORE_BROKER_REQUEST: @"1"}];
    XCTAssertEqualObjects(self.platform.openedURLs, (@[self.installURL, replayURL]));
    XCTAssertNil(self.result);
    XCTAssertNotNil(self.error);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorInternal);
    [self assertReplayFinished];
}

- (void)testAcquireToken_whenBrokerStillAbsentAfterInstallPrompt_shouldReturnMissingResponse
{
    [self startInstallRequest];
    [self returnToClient];
    XCTAssertEqualObjects(self.platform.openedURLs, (@[self.installURL]));
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorBrokerResponseNotReceived);
    XCTAssertEqual([self.onboardingCache getOnboardingStatus].phase, MSIDOnboardingPhaseFailed);
    [self returnToClient];
    XCTAssertEqual(self.platform.openedURLs.count, 1u);
    XCTAssertEqual(self.platform.writtenURLs.count, 1u);
    XCTAssertEqual(self.completionCount, 1u);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
}

@end

#if TARGET_OS_IOS

// Only the storage boundaries are injected. URL decoding, response decryption,
// resume-state verification and token validation use the production handlers.
@interface MSIDDPoPURLTestBrokerResponseHandler : MSIDDefaultBrokerResponseHandler
@property (nonatomic) NSData *testBrokerKey;
@property (nonatomic) MSIDDefaultTokenCacheAccessor *testTokenCache;
@property (nonatomic) MSIDAccountMetadataCacheAccessor *testAccountMetadataCache;
@property (nonatomic) NSUInteger brokerKeyReadCount;
@property (nonatomic) NSUInteger tokenCacheReadCount;
@end

@implementation MSIDDPoPURLTestBrokerResponseHandler

- (NSData *)brokerKeyWithKeychainGroup:(__unused NSString *)keychainGroup
                                 error:(__unused NSError *__autoreleasing *)error
{
    self.brokerKeyReadCount++;
    return self.testBrokerKey;
}

- (id<MSIDCacheAccessor>)cacheAccessorWithKeychainGroup:(__unused NSString *)keychainGroup
                                                  error:(__unused NSError *__autoreleasing *)error
{
    self.tokenCacheReadCount++;
    return self.testTokenCache;
}

- (MSIDAccountMetadataCacheAccessor *)accountMetadataCacheWithKeychainGroup:(__unused NSString *)keychainGroup
                                                                      error:(__unused NSError *__autoreleasing *)error
{
    return self.testAccountMetadataCache;
}

@end

static NSString * const MSIDDPoPURLTestCallerKeyID = @"Key-X &/?=+|%";
static NSString * const MSIDDPoPURLTestBrokerKey = @"BU-bLN3zTfHmyhJ325A8dJJ1tzrnKMHEfsTlStdMo0U";

// In-process URL transport integration, NOT an OS app-switch or live issuer test.
// Reuse the existing platform/key/cache fixtures without touching the Keychain.
@interface MSIDBrokerDPoPURLTests : XCTestCase
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlightProvider;
@property (nonatomic) MSIDFlightManagerMockProvider *flightProvider;
@property (nonatomic) MSIDReplayTestPlatform *platform;
@property (nonatomic) MSIDReplayTestOnboardingCache *onboardingCache;
@property (nonatomic) MSIDTestCacheDataSource *dataSource;
@property (nonatomic) MSIDDefaultTokenCacheAccessor *tokenCache;
@property (nonatomic) MSIDAccountMetadataCacheAccessor *accountMetadataCache;
@property (nonatomic) MSIDDefaultTokenRequestProvider *provider;
@property (nonatomic) MSIDInteractiveTokenRequestParameters *parameters;
@property (nonatomic) MSIDBrokerInteractiveController *controller;
@property (nonatomic) MSIDTokenResult *result;
@property (nonatomic) NSError *error;
@property (nonatomic) NSUInteger completionCount;
@property (nonatomic) NSDictionary *savedResumeState;
@property (nonatomic) MSIDIntuneEnrollmentIdsCache *savedEnrollmentCache;
@property (nonatomic) MSIDIntuneMAMResourcesCache *savedMAMCache;
@end

@implementation MSIDBrokerDPoPURLTests

- (void)setUp
{
    [super setUp];
    self.previousFlightProvider = MSIDFlightManager.sharedInstance.flightProvider;
    self.flightProvider = [MSIDFlightManagerMockProvider new];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = self.flightProvider;
    self.savedResumeState = [NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    self.savedEnrollmentCache = MSIDIntuneEnrollmentIdsCache.sharedCache;
    self.savedMAMCache = MSIDIntuneMAMResourcesCache.sharedCache;
    [MSIDIntuneEnrollmentIdsCache setSharedCache:[[MSIDIntuneEnrollmentIdsCache alloc] initWithDataSource:
        [[MSIDIntuneInMemoryCacheDataSource alloc] initWithCache:[MSIDCache new]]]];
    [MSIDIntuneMAMResourcesCache setSharedCache:[[MSIDIntuneMAMResourcesCache alloc] initWithDataSource:
        [[MSIDIntuneInMemoryCacheDataSource alloc] initWithCache:[MSIDCache new]]]];

    self.platform = [MSIDReplayTestPlatform new];
    self.platform.brokerInstalled = YES;
    self.platform.openSucceeds = YES;
    self.platform.applicationState = UIApplicationStateActive;
    self.platform.openedURLs = [NSMutableArray new];
    self.platform.writtenURLs = [NSMutableArray new];
    self.onboardingCache = [MSIDReplayTestOnboardingCache new];
    MSIDDIContainer *container = MSIDDIContainer.sharedInstance;
    [container reset];
    MSIDReplayTestPlatform *platform = self.platform;
    MSIDReplayTestOnboardingCache *onboardingCache = self.onboardingCache;
    [container registerClass:MSIDReplayTestPlatform.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return platform; }];
    [container registerClass:MSIDAppExtensionUtil.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return MSIDReplayTestPlatform.class; }];
    [container registerClass:MSIDBrokerKeyProvider.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return MSIDReplayTestKeyProvider.class; }];
    [container registerClass:MSIDOnboardingStatusCache.class lifetime:MSIDDIContainerLifetimeSingleton
                     factory:^id { return onboardingCache; }];

    self.dataSource = [MSIDTestCacheDataSource new];
    self.tokenCache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:self.dataSource otherCacheAccessors:nil];
    self.accountMetadataCache = [[MSIDAccountMetadataCacheAccessor alloc] initWithDataSource:self.dataSource];
    self.provider = [[MSIDDefaultTokenRequestProvider alloc] initWithOauthFactory:[MSIDAADV2Oauth2Factory new]
                                                                defaultAccessor:self.tokenCache
                                                        accountMetadataAccessor:self.accountMetadataCache
                                                         tokenResponseValidator:[MSIDDefaultTokenResponseValidator new]];
    self.parameters = [MSIDTestParametersProvider testInteractiveParameters];
    self.parameters.authority = [[MSIDReplayTestAuthority alloc] initWithURL:[NSURL URLWithString:DEFAULT_TEST_AUTHORITY]
                                                                 rawTenant:nil context:nil error:nil];
    self.parameters.keychainAccessGroup = @"com.microsoft.url-transport-tests";
    self.parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"url-test@example.invalid"
                                                                             homeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID];
    MSIDReplayTestBrokerOptions *options = [[MSIDReplayTestBrokerOptions alloc] initWithRequiredBrokerType:MSIDRequiredBrokerTypeDefault
                                                                                           protocolType:MSIDBrokerProtocolTypeCustomScheme
                                                                                      aadRequestVersion:MSIDBrokerAADRequestVersionV2];
    options.platform = self.platform;
    self.parameters.brokerInvocationOptions = options;
    self.parameters.authScheme = [self schemeWithKey:MSIDDPoPURLTestCallerKeyID];
    XCTAssertNotNil(self.parameters.authScheme);
}

- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = self.previousFlightProvider;
    self.platform.onOpenURL = nil;
    [MSIDBrokerInteractiveController stopTrackingAppState];
    [MSIDBrokerInteractiveController setCurrentBrokerController:nil];
    [MSIDBrokerInteractiveController setCurrentBrokerRequest:nil];
    [MSIDDIContainer.sharedInstance reset];
    [MSIDIntuneEnrollmentIdsCache setSharedCache:self.savedEnrollmentCache];
    [MSIDIntuneMAMResourcesCache setSharedCache:self.savedMAMCache];
    if (self.savedResumeState)
    {
        [NSUserDefaults.standardUserDefaults setObject:self.savedResumeState forKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    }
    else
    {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    }
    [super tearDown];
}

- (MSIDAuthenticationSchemeDPoP *)schemeWithKey:(NSString *)key
{
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"kid": key, @"xms_ksl": @"sw"} options:0 error:nil];
    return [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: @"DPoP",
        MSID_OAUTH2_REQUEST_CONFIRMATION: [NSString msidBase64UrlEncodedStringFromData:json]
    }];
}

- (void)startURLRequest
{
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    NSError *error = nil;
    self.controller = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:self.parameters
                                                                               tokenRequestProvider:self.provider
                                                                                 fallbackController:nil
                                                                                              error:&error];
    XCTAssertNotNil(self.controller);
    XCTAssertNil(error);
    MSIDReplayTestKeyProvider *keyProvider = self.controller.brokerKeyProvider;
    keyProvider.base64Key = MSIDDPoPURLTestBrokerKey;
    NSUInteger previousOpenCount = self.platform.openedURLs.count;
    XCTestExpectation *opened = [self expectationWithDescription:@"URL dispatched through the injected platform"];
    self.platform.onOpenURL = ^{ [opened fulfill]; };
    __weak typeof(self) weakSelf = self;
    [self.controller acquireToken:^(MSIDTokenResult *result, NSError *acquireError)
    {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.completionCount++;
        strongSelf.result = result;
        strongSelf.error = acquireError;
    }];
    [self waitForExpectations:@[opened] timeout:5.0];
    self.platform.onOpenURL = nil;
    XCTAssertEqual(self.platform.openedURLs.count, previousOpenCount + 1);
    XCTAssertEqual(self.platform.writtenURLs.count, 0u);
    XCTAssertEqual(keyProvider.keyReadCount, 1u);
    XCTAssertEqual(keyProvider.applicationTokenReadCount, 1u);
}

- (MSIDDPoPURLTestBrokerResponseHandler *)responseHandler
{
    MSIDDPoPURLTestBrokerResponseHandler *handler = [[MSIDDPoPURLTestBrokerResponseHandler alloc]
        initWithOauthFactory:[MSIDAADV2Oauth2Factory new] tokenResponseValidator:[MSIDDefaultTokenResponseValidator new]];
    handler.testBrokerKey = [NSData msidDataFromBase64UrlEncodedString:MSIDDPoPURLTestBrokerKey];
    handler.testTokenCache = self.tokenCache;
    handler.testAccountMetadataCache = self.accountMetadataCache;
    return handler;
}

- (NSDictionary *)responseDictionaryWithOverrides:(NSDictionary *)overrides
{
    NSDictionary *resumeState = [NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    NSString *nonce = resumeState[@"broker_nonce"];
    XCTAssertNotNil(nonce);
    if (!nonce)
    {
        return nil;
    }
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:@"url-test@example.invalid"
                                                                 subject:DEFAULT_TEST_UID
                                                               givenName:@"URL"
                                                              familyName:@"Test"
                                                                    name:@"URL Test"
                                                                 version:@"2.0"
                                                                     tid:DEFAULT_TEST_UTID];
    NSMutableDictionary *response = [@{
        @"authority": DEFAULT_TEST_AUTHORITY,
        @"scope": self.parameters.target,
        @"client_id": self.parameters.clientId,
        @"id_token": idToken,
        @"client_info": [@{@"uid": DEFAULT_TEST_UID, @"utid": DEFAULT_TEST_UTID} msidBase64UrlJson],
        @"home_account_id": DEFAULT_TEST_HOME_ACCOUNT_ID,
        @"access_token": @"opaque-synthetic-url-access-token",
        @"token_type": @"DPoP",
        @"req_cnf": MSIDDPoPURLTestCallerKeyID,
        @"expires_on": [NSString stringWithFormat:@"%.0f", NSDate.date.timeIntervalSince1970 + 3600],
        @"correlation_id": self.parameters.correlationId.UUIDString,
        @"broker_nonce": nonce,
        @"x-broker-app-ver": @"test",
        @"success": @YES
    } mutableCopy];
    [response addEntriesFromDictionary:overrides];
    if (overrides[@"broker_nonce"] == NSNull.null)
    {
        [response removeObjectForKey:@"broker_nonce"];
    }
    return response;
}

- (NSURL *)responseWithOverrides:(NSDictionary *)overrides
{
    NSDictionary *response = [self responseDictionaryWithOverrides:overrides];
    if (!response)
    {
        return nil;
    }
    return [MSIDTestBrokerResponseHelper createDefaultBrokerResponse:response
                                                         redirectUri:self.parameters.redirectUri
                                                       encryptionKey:[NSData msidDataFromBase64UrlEncodedString:MSIDDPoPURLTestBrokerKey]];
}

- (void)assertRequestFinishedWithCompletionCount:(NSUInteger)count
{
    XCTAssertEqual(self.completionCount, count);
    XCTAssertFalse([self.controller hasCompletionBlock]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
    XCTAssertNil([NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY]);
    XCTAssertEqual(self.onboardingCache.getOnboardingStatus.phase, self.error ? MSIDOnboardingPhaseFailed : MSIDOnboardingPhaseNone);
    NSUInteger openCount = self.platform.openedURLs.count;
    XCTestExpectation *foreground = [self expectationWithDescription:@"Foreground notifications drained"];
    dispatch_async(dispatch_get_main_queue(), ^
    {
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        [foreground fulfill];
    });
    [self waitForExpectations:@[foreground] timeout:5.0];
    XCTAssertEqual(self.completionCount, count);
    XCTAssertEqual(self.platform.openedURLs.count, openCount);
}

- (void)assertTokenCacheEmpty
{
    NSError *error = nil;
    NSArray *tokens = [self.tokenCache allTokensWithContext:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(tokens);
    XCTAssertEqual(tokens.count, 0u);
    XCTAssertEqual(self.dataSource.allAccounts.count, 0u);
}

- (void)testAcquireToken_whenDPoPUsesURLTransport_shouldDispatchCallerConfirmation
{
    NSString *confirmation = self.parameters.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION];

    [self startURLRequest];

    NSURL *url = self.platform.openedURLs.lastObject;
    NSDictionary *query = [url msidQueryParameters];
    NSDictionary *resumeState = [NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    XCTAssertEqualObjects(url.scheme, @"msauthv2");
    XCTAssertEqualObjects(url.host, @"broker");
    XCTAssertEqualObjects(query[MSID_OAUTH2_TOKEN_TYPE], @"DPoP");
    XCTAssertEqualObjects(query[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertEqualObjects(query[@"broker_key"], MSIDDPoPURLTestBrokerKey);
    XCTAssertEqualObjects(query[@"scope"], self.parameters.target);
    XCTAssertEqualObjects(query[@"redirect_uri"], self.parameters.redirectUri);
    XCTAssertEqualObjects(query[@"broker_nonce"], resumeState[@"broker_nonce"]);
    XCTAssertEqualObjects(resumeState[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertNil(query[MSID_OAUTH2_EXTERNAL_KEY_POP]);
    XCTAssertEqualObjects(resumeState, [MSIDBrokerInteractiveController currentBrokerRequest].resumeDictionary);
    XCTAssertEqual(self.completionCount, 0u);
    XCTAssertEqual(self.onboardingCache.getOnboardingStatus.phase, MSIDOnboardingPhaseBrokerInteractiveInProgress);
}

- (void)testCompleteAcquireToken_whenDPoPResponseIsValid_shouldCacheBoundTokenAndCompleteOnce
{
    [self startURLRequest];
    NSURL *response = [self responseWithOverrides:@{}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                    brokerResponseHandler:[self responseHandler]];
    BOOL duplicateAccepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                                 sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                             brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertFalse(duplicateAccepted);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.accessToken, @"opaque-synthetic-url-access-token");
    XCTAssertEqualObjects(self.result.accessToken.tokenType, @"DPoP");
    XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);
    XCTAssertNil(self.result.refreshToken);
    // The /common request resolves to the ID token's tenant before cache lookup.
    // The cache correctly stores the AT under that tenant, not the literal "common".
    XCTAssertEqualObjects(self.result.authority.realm, DEFAULT_TEST_UTID);
    MSIDConfiguration *cacheConfiguration = [self.parameters.msidConfiguration copy];
    cacheConfiguration.authority = self.result.authority;
    NSError *cacheError = nil;
    MSIDAccessToken *cachedToken = [self.tokenCache getAccessTokenForAccount:self.parameters.accountIdentifier
                                                              configuration:cacheConfiguration context:nil error:&cacheError];
    XCTAssertNotNil(cachedToken);
    XCTAssertNil(cacheError);
    XCTAssertEqualObjects(cachedToken.accessToken, self.result.accessToken.accessToken);
    XCTAssertEqualObjects(cachedToken.tokenType, @"DPoP");
    XCTAssertEqualObjects(cachedToken.realm, DEFAULT_TEST_UTID);
    XCTAssertEqualObjects(cachedToken.kid, MSIDDPoPURLTestCallerKeyID);
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)assertURLAuxiliaryPolicyForCases:(NSArray<NSDictionary *> *)cases
{
    for (NSDictionary *testCase in cases)
    {
        NSString *primaryType = testCase[@"primary"];
        NSString *auxiliaryType = testCase[@"auxiliary"];
        BOOL isDPoP = [primaryType isEqualToString:@"DPoP"];
        BOOL cacheAuxiliary = [testCase[@"cacheAuxiliary"] boolValue];
        XCTAssertTrue([self.tokenCache clearWithContext:nil error:nil]);
        NSMutableDictionary *schemeParameters = [[self schemeWithKey:MSIDDPoPURLTestCallerKeyID].schemeParameters mutableCopy];
        schemeParameters[MSID_OAUTH2_TOKEN_TYPE] = primaryType;
        self.parameters.authScheme = isDPoP
            ? [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:schemeParameters]
            : [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:schemeParameters];
        XCTAssertNotNil(self.parameters.authScheme);
        [self startURLRequest];

        NSMutableDictionary *auxiliary = [[self responseDictionaryWithOverrides:@{
            @"scope": @"scope.additional",
            @"access_token": @"opaque-synthetic-url-auxiliary-token",
            @"token_type": auxiliaryType,
            @"req_cnf": testCase[@"key"]
        }] mutableCopy];
        if ([auxiliaryType isEqualToString:@"Bearer"])
        {
            [auxiliary removeObjectForKey:MSID_OAUTH2_REQUEST_CONFIRMATION];
        }
        NSString *additionalTokens = [auxiliary msidJSONSerializeWithContext:nil];
        XCTAssertNotNil(additionalTokens);
        NSURL *response = [self responseWithOverrides:@{
            @"token_type": primaryType,
            MSID_BROKER_ADDITIONAL_TOKENS_KEY: additionalTokens
        }];
        NSUInteger expectedCompletions = self.completionCount + 1;
        XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:response
                                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                        brokerResponseHandler:[self responseHandler]]);
        XCTAssertFalse([MSIDBrokerInteractiveController completeAcquireToken:response
                                                             sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                         brokerResponseHandler:[self responseHandler]]);
        XCTAssertNil(self.error, @"%@", testCase);
        XCTAssertEqualObjects(self.result.accessToken.accessToken, @"opaque-synthetic-url-access-token");
        XCTAssertEqualObjects(self.result.accessToken.tokenType, primaryType);
        XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);

        MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
        query.matchAnyCredentialType = YES;
        NSError *cacheError = nil;
        NSArray<MSIDCredentialCacheItem *> *credentials =
        [self.tokenCache.accountCredentialCache getCredentialsWithQuery:query context:nil error:&cacheError];
        XCTAssertNotNil(credentials);
        XCTAssertNil(cacheError);
        NSUInteger primaryCount = 0;
        NSUInteger auxiliaryCount = 0;
        for (MSIDCredentialCacheItem *item in credentials)
        {
            BOOL isAccessToken = item.credentialType == MSIDAccessTokenType ||
                item.credentialType == MSIDAccessTokenWithAuthSchemeType ||
                item.credentialType == MSIDAccessTokenDPoPType;
            if (!isAccessToken)
            {
                continue;
            }
            if ([item.secret isEqualToString:@"opaque-synthetic-url-access-token"])
            {
                primaryCount++;
                XCTAssertEqual(item.credentialType, isDPoP ? MSIDAccessTokenDPoPType : MSIDAccessTokenWithAuthSchemeType);
                XCTAssertEqualObjects(item.kid, MSIDDPoPURLTestCallerKeyID);
            }
            else
            {
                auxiliaryCount++;
                XCTAssertTrue(cacheAuxiliary, @"A mismatching optional credential must not hide in another cache category: %@", testCase);
                XCTAssertEqualObjects(item.secret, @"opaque-synthetic-url-auxiliary-token");
                if ([auxiliaryType isEqualToString:@"DPoP"])
                {
                    XCTAssertEqual(item.credentialType, MSIDAccessTokenDPoPType);
                    XCTAssertEqualObjects(item.kid, MSIDDPoPURLTestCallerKeyID);
                }
                else
                {
                    XCTAssertEqual(item.credentialType, MSIDAccessTokenType);
                    XCTAssertNil(item.kid);
                }
            }
        }
        XCTAssertEqual(primaryCount, 1U);
        XCTAssertEqual(auxiliaryCount, cacheAuxiliary ? 1U : 0U, @"%@", testCase);
        [self assertRequestFinishedWithCompletionCount:expectedCompletions];
    }
}

- (void)testCompleteAcquireToken_whenDPoPHasBearerURLAuxiliary_shouldContinuePrimaryWithoutCachingAuxiliary
{
    [self assertURLAuxiliaryPolicyForCases:@[
        @{@"primary": @"DPoP", @"auxiliary": @"Bearer", @"key": MSIDDPoPURLTestCallerKeyID, @"cacheAuxiliary": @NO}
    ]];
}

- (void)testCompleteAcquireToken_whenDPoPURLAuxiliaryUsesSameKey_shouldCacheBothBoundTokens
{
    [self assertURLAuxiliaryPolicyForCases:@[
        @{@"primary": @"DPoP", @"auxiliary": @"DPoP", @"key": MSIDDPoPURLTestCallerKeyID, @"cacheAuxiliary": @YES}
    ]];
}

- (void)testCompleteAcquireToken_whenPoPHasBearerURLAuxiliary_shouldPreserveLegacyOptionalPolicy
{
    [self assertURLAuxiliaryPolicyForCases:@[
        @{@"primary": @"Pop", @"auxiliary": @"Bearer", @"key": MSIDDPoPURLTestCallerKeyID, @"cacheAuxiliary": @YES}
    ]];
}

- (void)testCompleteAcquireToken_whenDPoPURLAuxiliaryKeyDiffers_shouldContinuePrimaryWithoutCachingAuxiliary
{
    [self assertURLAuxiliaryPolicyForCases:@[
        @{@"primary": @"DPoP", @"auxiliary": @"DPoP", @"key": MSIDDPoPURLTestCallerKeyID.lowercaseString, @"cacheAuxiliary": @NO}
    ]];
}

- (void)testCompleteAcquireToken_whenFlightTurnsOffAfterDispatch_shouldFinishAdmittedResponseAndCleanUpExactlyOnce
{
    [self startURLRequest];
    NSDictionary *additional = [self responseDictionaryWithOverrides:@{
        @"access_token": @"opaque-synthetic-auxiliary-token", @"scope": @"scope.auxiliary"
    }];
    NSURL *response = [self responseWithOverrides:@{
        MSID_BROKER_ADDITIONAL_TOKENS_KEY: [additional msidJSONSerializeWithContext:nil]
    }];
    MSIDDPoPURLTestBrokerResponseHandler *handler = [self responseHandler];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};

    XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:response
                                                     sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                 brokerResponseHandler:handler]);
    XCTAssertFalse([MSIDBrokerInteractiveController completeAcquireToken:response
                                                      sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                  brokerResponseHandler:[self responseHandler]]);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.accessToken, @"opaque-synthetic-url-access-token");
    XCTAssertEqual(handler.brokerKeyReadCount, 1U);
    XCTAssertEqual(handler.tokenCacheReadCount, 1U);
    NSArray *tokens = [self.dataSource allTokensWithType:MSIDAccessTokenDPoPType serializer:[MSIDCacheItemJsonSerializer new]];
    XCTAssertEqual(tokens.count, 2U);
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenFlightTurnsOffAndBindingIsInvalid_shouldStillRejectWithoutSavingTokens
{
    [self startURLRequest];
    NSURL *response = [self responseWithOverrides:@{MSID_OAUTH2_REQUEST_CONFIRMATION: @"different-key"}];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};

    XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:response
                                                     sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                 brokerResponseHandler:[self responseHandler]]);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorServerInvalidResponse);
    [self assertTokenCacheEmpty];
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenDPoPAuxiliaryResponseIsValid_shouldCacheBothOpaqueTokens
{
    [self startURLRequest];
    NSDictionary *additional = [self responseDictionaryWithOverrides:@{
        @"access_token": @"opaque-synthetic-auxiliary-token", @"scope": @"scope.auxiliary"
    }];
    NSURL *response = [self responseWithOverrides:@{
        MSID_BROKER_ADDITIONAL_TOKENS_KEY: [additional msidJSONSerializeWithContext:nil]
    }];
    MSIDDPoPURLTestBrokerResponseHandler *handler = [self responseHandler];

    XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:response
                                                     sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                 brokerResponseHandler:handler]);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.accessToken, @"opaque-synthetic-url-access-token");
    XCTAssertEqual(handler.brokerKeyReadCount, 1U);
    XCTAssertEqual(handler.tokenCacheReadCount, 1U);
    NSArray<MSIDBaseToken *> *tokens = [self.dataSource allTokensWithType:MSIDAccessTokenDPoPType
                                                             serializer:[MSIDCacheItemJsonSerializer new]];
    NSMutableSet<NSString *> *secrets = [NSMutableSet new];
    for (MSIDBaseToken *token in tokens)
    {
        MSIDCredentialCacheItem *item = token.tokenCacheItem;
        [secrets addObject:item.secret];
        XCTAssertEqualObjects(item.kid, MSIDDPoPURLTestCallerKeyID);
    }
    NSSet *expectedSecrets = [NSSet setWithObjects:@"opaque-synthetic-url-access-token", @"opaque-synthetic-auxiliary-token", nil];
    XCTAssertEqualObjects(secrets, expectedSecrets);
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenDPoPResponseTypeMismatches_shouldRejectWithoutSavingTokens
{
    [self startURLRequest];
    NSURL *response = [self responseWithOverrides:@{@"token_type": @"Bearer"}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorServerInvalidResponse);
    [self assertTokenCacheEmpty];
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenDPoPResponseKeyDiffersOnlyInCase_shouldRejectWithoutSavingTokens
{
    [self startURLRequest];
    NSURL *response = [self responseWithOverrides:@{@"req_cnf": MSIDDPoPURLTestCallerKeyID.lowercaseString}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorServerInvalidResponse);
    [self assertTokenCacheEmpty];
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenCallerStateChangesAfterDispatch_shouldValidatePersistedDPoPBinding
{
    [self startURLRequest];
    NSString *confirmation = self.parameters.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION];
    self.parameters.authScheme = [self schemeWithKey:@"another-caller-key"];
    [MSIDBrokerInteractiveController setCurrentBrokerRequest:nil];
    NSDictionary *resumeState = [NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    NSURL *response = [self responseWithOverrides:@{}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:nil
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertEqualObjects(resumeState[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertTrue(accepted);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenSavedDPoPStateIsMalformed_shouldRejectAndCompleteEachRequestOnce
{
    for (NSDictionary *overrides in @[@{MSID_OAUTH2_TOKEN_TYPE: @1},
                                      @{MSID_OAUTH2_REQUEST_CONFIRMATION: @"W10"}])
    {
        [self startURLRequest];
        NSURL *response = [self responseWithOverrides:@{}];
        NSMutableDictionary *resumeState = [[NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY] mutableCopy];
        [resumeState addEntriesFromDictionary:overrides];
        [NSUserDefaults.standardUserDefaults setObject:resumeState forKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        [MSIDBrokerInteractiveController setCurrentBrokerRequest:nil];
        NSUInteger expectedCompletions = self.completionCount + 1;

        BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                        brokerResponseHandler:[self responseHandler]];
        BOOL duplicateAccepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                                     sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                                 brokerResponseHandler:[self responseHandler]];

        XCTAssertTrue(accepted);
        XCTAssertFalse(duplicateAccepted);
        XCTAssertNil(self.result);
        XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
        XCTAssertEqual(self.error.code, MSIDErrorInvalidInternalParameter);
        [self assertTokenCacheEmpty];
        [self assertRequestFinishedWithCompletionCount:expectedCompletions];
    }
}

- (void)testCompleteAcquireToken_whenDPoPNonceMismatchesAndSourceIsUnavailable_shouldRejectResumeState
{
    [self startURLRequest];
    NSURL *response = [self responseWithOverrides:@{@"broker_nonce": @"other-request-nonce"}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:nil
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorBrokerMismatchedResumeState);
    [self assertTokenCacheEmpty];
    [self assertRequestFinishedWithCompletionCount:1];
}

- (void)testCompleteAcquireToken_whenDPoPNonceIsWrongOrMissing_shouldPreserveSourcePresentNonceFlightPolicy
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    for (NSNumber *enforce in @[@NO, @YES])
    {
        flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                       MSID_FLIGHT_ENFORCE_BROKER_NONCE: enforce};
        for (NSNumber *hasSource in @[@NO, @YES])
        {
            for (id nonce in @[@"wrong-request-nonce", NSNull.null])
            {
                XCTAssertTrue([self.tokenCache clearWithContext:nil error:nil]);
                [self startURLRequest];
                NSURL *response = [self responseWithOverrides:@{@"broker_nonce": nonce}];
                NSUInteger expectedCompletions = self.completionCount + 1;
                NSString *source = hasSource.boolValue ? MSID_BROKER_APP_BUNDLE_ID : nil;
                XCTAssertTrue([MSIDBrokerInteractiveController completeAcquireToken:response sourceApplication:source
                                                               brokerResponseHandler:[self responseHandler]]);
                XCTAssertFalse([MSIDBrokerInteractiveController completeAcquireToken:response sourceApplication:source
                                                                brokerResponseHandler:[self responseHandler]]);
                if (enforce.boolValue || !hasSource.boolValue)
                {
                    XCTAssertNil(self.result);
                    XCTAssertEqual(self.error.code, MSIDErrorBrokerMismatchedResumeState);
                    [self assertTokenCacheEmpty];
                }
                else
                {
                    XCTAssertNotNil(self.result);
                    XCTAssertNil(self.error);
                    XCTAssertEqualObjects(self.result.accessToken.accessToken, @"opaque-synthetic-url-access-token");
                    XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);
                }
                [self assertRequestFinishedWithCompletionCount:expectedCompletions];
            }
        }
    }
}

- (void)testCompleteAcquireToken_whenBrokerCancelsDPoPThenCallerRetries_shouldCompleteEachRequestExactlyOnce
{
    [self startURLRequest];
    NSDictionary *firstQuery = [self.platform.openedURLs.lastObject msidQueryParameters];
    NSURL *cancelResponse = [self responseWithOverrides:@{
        @"success": @NO, @"broker_error_domain": MSIDErrorDomain,
        @"broker_error_code": @(MSIDErrorUserCancel), @"error_description": @"Synthetic broker cancellation"
    }];

    BOOL cancellationAccepted = [MSIDBrokerInteractiveController completeAcquireToken:cancelResponse
                                                                    sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                                brokerResponseHandler:[self responseHandler]];
    BOOL duplicateCancellationAccepted = [MSIDBrokerInteractiveController completeAcquireToken:cancelResponse
                                                                             sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                                         brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(cancellationAccepted);
    XCTAssertFalse(duplicateCancellationAccepted);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorUserCancel);
    [self assertTokenCacheEmpty];
    [self assertRequestFinishedWithCompletionCount:1];

    self.parameters.correlationId = [NSUUID new];
    [self startURLRequest];
    NSDictionary *retryQuery = [self.platform.openedURLs.lastObject msidQueryParameters];
    NSURL *retryResponse = [self responseWithOverrides:@{}];
    NSUInteger completionsBeforeRetryResponse = self.completionCount;

    BOOL retryAccepted = [MSIDBrokerInteractiveController completeAcquireToken:retryResponse
                                                             sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                         brokerResponseHandler:[self responseHandler]];
    BOOL duplicateRetryAccepted = [MSIDBrokerInteractiveController completeAcquireToken:retryResponse
                                                                      sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                                  brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(retryAccepted);
    XCTAssertFalse(duplicateRetryAccepted);
    XCTAssertNotEqualObjects(retryQuery[@"broker_nonce"], firstQuery[@"broker_nonce"]);
    XCTAssertEqualObjects(retryQuery[MSID_OAUTH2_REQUEST_CONFIRMATION], firstQuery[MSID_OAUTH2_REQUEST_CONFIRMATION]);
    XCTAssertEqual(completionsBeforeRetryResponse, 1u);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);
    [self assertRequestFinishedWithCompletionCount:2];
}

- (void)testAcquireToken_whenDPoPURLDispatchFails_thenCallerRetries_shouldReleaseTheInteractiveSlot
{
    self.platform.openSucceeds = NO;
    [self startURLRequest];
    XCTAssertEqual(self.completionCount, 1u);
    XCTAssertNil(self.result);
    XCTAssertEqualObjects(self.error.domain, MSIDErrorDomain);
    XCTAssertEqual(self.error.code, MSIDErrorInternal);
    XCTAssertFalse([self.controller hasCompletionBlock]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
    XCTAssertEqual(self.onboardingCache.getOnboardingStatus.phase, MSIDOnboardingPhaseNone);
    [self assertTokenCacheEmpty];
    NSDictionary *failedQuery = [self.platform.openedURLs.lastObject msidQueryParameters];

    self.platform.openSucceeds = YES;
    self.parameters.correlationId = [NSUUID new];
    [self startURLRequest];
    NSDictionary *retryQuery = [self.platform.openedURLs.lastObject msidQueryParameters];
    NSURL *response = [self responseWithOverrides:@{}];
    NSUInteger completionsBeforeRetryResponse = self.completionCount;

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertNotEqualObjects(retryQuery[@"broker_nonce"], failedQuery[@"broker_nonce"]);
    XCTAssertEqualObjects(retryQuery[MSID_OAUTH2_REQUEST_CONFIRMATION], failedQuery[MSID_OAUTH2_REQUEST_CONFIRMATION]);
    XCTAssertEqual(completionsBeforeRetryResponse, 1u);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    [self assertRequestFinishedWithCompletionCount:2];
}

- (void)testAcquireTokenSilent_whenDPoPHasNoSSOFallback_shouldRequireExplicitInteractiveURLRecovery
{
    MSIDSilentController *silentController = [[MSIDSilentController alloc] initWithRequestParameters:self.parameters
                                                                                       forceRefresh:NO
                                                                               tokenRequestProvider:self.provider
                                                                                              error:nil];
    XCTAssertNotNil(silentController);
    silentController.skipLocalRt = YES;
    __block NSUInteger silentCompletionCount = 0;
    __block MSIDTokenResult *silentResult = nil;
    __block NSError *silentError = nil;

    [silentController acquireToken:^(MSIDTokenResult *result, NSError *error)
    {
        silentCompletionCount++;
        silentResult = result;
        silentError = error;
    }];

    XCTAssertNil(silentResult);
    XCTAssertEqualObjects(silentError.domain, MSIDErrorDomain);
    XCTAssertEqual(silentError.code, MSIDErrorInteractionRequired);
    XCTAssertEqual(self.platform.openedURLs.count, 0u);
    XCTAssertEqual(silentCompletionCount, 1u);
    [self assertTokenCacheEmpty];
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
    XCTAssertNil([NSUserDefaults.standardUserDefaults objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY]);

    // The caller explicitly starts interactive recovery; the silent controller
    // must not app-flip or redeem a local refresh token on its own.
    [self startURLRequest];
    NSUInteger completionsBeforeInteractiveResponse = self.completionCount;
    NSURL *response = [self responseWithOverrides:@{}];

    BOOL accepted = [MSIDBrokerInteractiveController completeAcquireToken:response
                                                        sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                                    brokerResponseHandler:[self responseHandler]];

    XCTAssertTrue(accepted);
    XCTAssertEqual(completionsBeforeInteractiveResponse, 0u);
    XCTAssertNotNil(self.result);
    XCTAssertNil(self.error);
    XCTAssertEqualObjects(self.result.accessToken.kid, MSIDDPoPURLTestCallerKeyID);
    XCTAssertEqual(silentCompletionCount, 1u);
    [self assertRequestFinishedWithCompletionCount:1];
}

@end

#endif

#endif

#pragma mark - Throttling-refresh fake

@interface MSIDFakeThrottlingRefresher : NSObject <MSIDThrottlingRefreshing>
@property (class, nonatomic, assign) NSInteger callCount;
@end

@implementation MSIDFakeThrottlingRefresher

static NSInteger gFakeThrottlingCallCount = 0;

+ (NSInteger)callCount { return gFakeThrottlingCallCount; }
+ (void)setCallCount:(NSInteger)value { gFakeThrottlingCallCount = value; }

+ (BOOL)updateLastRefreshTimeDatasource:(__unused id<MSIDExtendedTokenCacheDataSource>)datasource
                                context:(__unused id<MSIDRequestContext>)context
                                  error:(__unused NSError *__autoreleasing *)error
{
    gFakeThrottlingCallCount++;
    return YES;
}

@end

@interface MSIDBrokerInteractiveControllerIntegrationTests : XCTestCase

@property (nonatomic) MSIDTestCacheDataSource *testCacheDataSource;
@property (nonatomic) id<MSIDExtendedTokenCacheDataSource> originalOnboardingDataSource;

@end

@implementation MSIDBrokerInteractiveControllerIntegrationTests

- (void)setUp
{
    [super setUp];
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:@"v2.0" forKey:@"aadApiVersion"];

    [MSIDTestBrokerKeyProviderHelper addKey:[NSData msidDataFromBase64UrlEncodedString:@"BU-bLN3zTfHmyhJ325A8dJJ1tzrnKMHEfsTlStdMo0U"] accessGroup:@"com.microsoft.adalcache" applicationTag:MSID_BROKER_SYMMETRIC_KEY_TAG];
    
    self.testCacheDataSource = [MSIDTestCacheDataSource new];
    self.originalOnboardingDataSource = MSIDOnboardingStatusCache.sharedInstance.dataSource;
    MSIDOnboardingStatusCache.sharedInstance.dataSource = self.testCacheDataSource;
}

- (void)tearDown
{
    [MSIDTestSwizzle reset];
    [[MSIDDIContainer sharedInstance] reset];
    // Clear keychain
    NSDictionary *query = @{(id)kSecClass : (id)kSecClassKey,
                            (id)kSecAttrKeyClass : (id)kSecAttrKeyClassSymmetric};

    SecItemDelete((CFDictionaryRef)query);

    [[MSIDAuthority openIdConfigurationCache] removeAllObjects];
    [[MSIDAadAuthorityCache sharedInstance] removeAllObjects];
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:nil forKey:@"aadApiVersion"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    [MSIDApplicationTestUtil reset];
    [self.testCacheDataSource reset];
    MSIDOnboardingStatusCache.sharedInstance.dataSource = self.originalOnboardingDataSource;
    [MSIDBrokerInteractiveController setCurrentBrokerController:nil];
    [MSIDBrokerInteractiveController setCurrentBrokerRequest:nil];
    [super tearDown];
}

#pragma mark - Helpers

- (MSIDInteractiveTokenRequestParameters *)requestParameters
{
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDInteractiveTokenRequestParameters new];
    parameters.authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    parameters.clientId = @"my_client_id";
    parameters.target = @"user.read tasks.read";
    parameters.oidcScope = @"openid profile offline_access";
    parameters.redirectUri = @"my_redirect_uri";
    parameters.correlationId = [NSUUID new];
    parameters.extendedLifetimeEnabled = YES;
    parameters.telemetryRequestId = [[NSUUID new] UUIDString];
    parameters.loginHint = @"user@contoso.com";
    return parameters;

}

- (MSIDTokenResult *)resultWithParameters:(MSIDRequestParameters *)parameters
{
    NSDictionary *testResponse = [MSIDTestURLResponse tokenResponseWithAT:@"access-token"
                                                               responseRT:@"refresh-token"
                                                               responseID:nil
                                                            responseScope:nil
                                                       responseClientInfo:nil
                                                                expiresIn:nil
                                                                     foci:nil
                                                             extExpiresIn:nil];

    MSIDAADV2Oauth2Factory *factory = [MSIDAADV2Oauth2Factory new];
    MSIDTokenResponse *response = [factory tokenResponseFromJSON:testResponse context:nil error:nil];
    MSIDAccessToken *accessToken = [factory accessTokenFromResponse:response configuration:parameters.msidConfiguration];
    MSIDRefreshToken *refreshToken = [factory refreshTokenFromResponse:response configuration:parameters.msidConfiguration];
    MSIDAccount *account = [factory accountFromResponse:response configuration:parameters.msidConfiguration];

    MSIDTokenResult *result = [[MSIDTokenResult alloc] initWithAccessToken:accessToken
                                                              refreshToken:refreshToken
                                                                   idToken:response.idToken
                                                                   account:account
                                                                 authority:parameters.authority
                                                             correlationId:parameters.correlationId
                                                             tokenResponse:response];

    return result;
}

#pragma mark - Tests

- (void)testAcquireToken_whenSuccessfulBrokerResponse_shouldReturnSuccess
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_success";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];

        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:@"com.microsoft.azureauthenticator"
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertNotNil(result);
        // Check result
        XCTAssertEqualObjects(result.accessToken, testResult.accessToken);
        XCTAssertEqualObjects(result.rawIdToken, testResult.rawIdToken);
        XCTAssertEqualObjects(result.account, testResult.account);
        XCTAssertEqualObjects(result.authority, testResult.authority);
        XCTAssertNil(acquireTokenError);

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 4);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_success");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"succeeded");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"user_id"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"tenant_id"], DEFAULT_TEST_UTID);
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[3] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"succeeded");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenSuccessfulBrokerResponse_shouldUpdateThrottleLastRefresh
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];
    
    NSMutableArray *receivedEvents = [NSMutableArray array];
    
    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
        [receivedEvents addObject:event];
    }];
    
    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;
    
    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_success";
       
    MSIDDefaultTokenRequestProvider *provider = [[MSIDDefaultTokenRequestProvider alloc] initWithOauthFactory:[MSIDAADV2Oauth2Factory new]
                                                                                              defaultAccessor:[MSIDDefaultTokenCacheAccessor new]
                                                                                      accountMetadataAccessor:[MSIDAccountMetadataCacheAccessor new]
                                                                                       tokenResponseValidator:[MSIDDefaultTokenResponseValidator new]];
    
    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];
    
    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);
    
    MSIDTokenResult *testResult = [self resultWithParameters:parameters];
    
    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:@"com.microsoft.azureauthenticator"
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];
    
    
    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    MSIDFakeThrottlingRefresher.callCount = 0;
    [[MSIDDIContainer sharedInstance]
        registerProtocol:@protocol(MSIDThrottlingRefreshing)
                lifetime:MSIDDIContainerLifetimeSingleton
                 factory:^id { return (id)[MSIDFakeThrottlingRefresher class]; }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    [brokerController acquireToken:^(__unused MSIDTokenResult * _Nullable result, __unused NSError * _Nullable acquireTokenError) {

        XCTAssertEqual(MSIDFakeThrottlingRefresher.callCount, 1);
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenInsufficientScopesReturned_shouldReturnNilResultAndError
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.oidcScope = @"openid profile offline_access not_granted_scope";
    parameters.telemetryApiId = @"api_broker_success";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value1",
                                           @"test-resume-key2": @"test-resume-value2",
                                           MSID_SDK_NAME_KEY: MSID_MSAL_SDK_NAME,
                                           @"keychain_group" : @"com.microsoft.adalcache",
                                           @"redirect_uri" : @"x-msauth-test://com.microsoft.testapp",
                                           @"broker_nonce" : @"nonce"
    };

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    NSString *scopes = @"myscope1 myscope2";
    NSString *idTokenString = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:@"user@contoso.com"
                                                                        subject:@"mysubject"
                                                                      givenName:@"myGivenName"
                                                                     familyName:@"myFamilyName"
                                                                           name:@"Contoso"
                                                                        version:@"2.0"
                                                                            tid:@"contoso.com-guid"];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        NSDictionary *clientInfo = @{ @"uid" : @"1", @"utid" : @"1234-5678-90abcdefg"};
        NSString *rawClientInfo = [clientInfo msidBase64UrlJson];

        NSDate *expiresOn = [NSDate dateWithTimeIntervalSinceNow:3600];
        NSString *expiresOnString = [NSString stringWithFormat:@"%ld", (long)[expiresOn timeIntervalSince1970]];

        NSString *correlationId = [[NSUUID UUID] UUIDString];

        NSDictionary *brokerResponseParams =
        @{
          @"correlation_id" : correlationId,
          @"x-broker-app-ver" : @"1.0.0",
          @"success": @NO,
          @"broker_nonce" : @"nonce",
          @"MSIDDeclinedScopesKey" : @"not_granted_scope",
          @"MSIDGrantedScopesKey" : scopes,
          @"additional_tokens" : [NSString stringWithFormat:@"{\"client_info\":\"\%@\",\"authority\":\"https://login.microsoftonline.com/common\",\"token_type\":\"Bearer\",\"x-broker-app-ver\":\"1.0\",\"refresh_token\":\"i-am-a-refresh-token\",\"scope\":\"%@ openid profile\",\"broker_version\":\"3.1.37\",\"application_token\":\"app-token\",\"success\":true,\"expires_on\":\"%@\",\"device_mode\":\"personal\",\"wpj_status\":\"notJoined\",\"correlation_id\":\"%@\",\"vt\":\"YES\",\"client_id\":\"my_client_id\",\"id_token\":\"%@\",\"access_token\":\"i-am-an-access-token\",\"sso_extension_mode\":\"full\"}", rawClientInfo, scopes, expiresOnString, correlationId, idTokenString],
          @"broker_error_code" : @(-50003), // MSALErrorServerDeclinedScopes
          @"broker_error_domain" : @"MSALErrorDomain",
          @"error_description" : @"Server returned less scopes than requested",
          @"error_metadata" : @"{}"
          };

        NSURL *brokerResponseURL = [MSIDTestBrokerResponseHelper createDefaultBrokerResponse:brokerResponseParams
                                                                                 redirectUri:@"x-msauth-test://com.microsoft.testapp"
                                                                               encryptionKey:[NSData msidDataFromBase64UrlEncodedString:@"BU-bLN3zTfHmyhJ325A8dJJ1tzrnKMHEfsTlStdMo0U"]];

        MSIDDefaultBrokerResponseHandler *brokerResponseHandler = [[MSIDDefaultBrokerResponseHandler alloc] initWithOauthFactory:[MSIDAADV2Oauth2Factory new] tokenResponseValidator:[MSIDDefaultTokenResponseValidator new]];

        [MSIDBrokerInteractiveController completeAcquireToken:brokerResponseURL
                                            sourceApplication:@"com.microsoft.azureauthenticator"
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireError) {

        XCTAssertNil(result);
        // Check result
        XCTAssertNil(result.accessToken);
        XCTAssertNil(result.rawIdToken);
        XCTAssertNil(result.account);
        XCTAssertNil(result.authority);
        XCTAssertNotNil(acquireError);

        // Check userInfo
        XCTAssertNotNil(acquireError.userInfo[MSIDDeclinedScopesKey]);
        XCTAssertEqualObjects([[NSArray arrayWithArray:acquireError.userInfo[MSIDDeclinedScopesKey]] componentsJoinedByString:@" "], @"not_granted_scope");
        XCTAssertNotNil(acquireError.userInfo[MSIDGrantedScopesKey]);
        XCTAssertEqualObjects([[NSArray arrayWithArray:acquireError.userInfo[MSIDGrantedScopesKey]] componentsJoinedByString:@" "], scopes);

        MSIDTokenResult *tokenResult = acquireError.userInfo[MSIDInvalidTokenResultKey];
        XCTAssertNotNil(tokenResult);
        XCTAssertEqualObjects(tokenResult.accessToken.accessToken, @"i-am-an-access-token");
        XCTAssertEqualObjects(tokenResult.refreshToken.refreshToken, @"i-am-a-refresh-token");
        XCTAssertEqualObjects(tokenResult.rawIdToken, idTokenString);

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 4);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_success");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"no");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"failed");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[3] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"failed");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenFailedToLaunchBrokerThroughUniversalLink_andNoFallbackController_shouldReturnError
{
    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:nil];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:[self requestParameters]
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);
        return NO;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        // Check error
        XCTAssertEqualObjects(acquireTokenError.domain, MSIDErrorDomain);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorInternal);
        XCTAssertEqualObjects(acquireTokenError.userInfo[MSIDErrorDescriptionKey], @"Failed to open broker URL. Application is active");
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];

}

- (void)testAcquireToken_whenFailedToLaunchBrokerThroughUniversalLink_andFallbackController_shouldFallback
{
    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:nil];

    NSError *error = nil;
    MSIDTestLocalInteractiveController *fallbackController = [[MSIDTestLocalInteractiveController alloc] initWithRequestParameters:[MSIDTestParametersProvider testInteractiveParameters]
                                                                                                              tokenRequestProvider:provider
                                                                                                                fallbackController:nil
                                                                                                                             error:nil];
    fallbackController.acquireTokenResult = [self resultWithParameters:[self requestParameters]];
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:[self requestParameters]
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:fallbackController
                                                                                                                                error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);
        return NO;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertEqual(fallbackController.acquireTokenCalledCount, 1);
        XCTAssertNotNil(result);
        XCTAssertNil(acquireTokenError);
        // Check error
        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenErrorBrokerResponse_shouldReturnError
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_failure";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey2"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    NSError *testError = MSIDCreateError(MSIDErrorDomain, 123456789, @"Test broker error", @"broker_error", @"broker_sub_error", nil, parameters.correlationId, nil, YES);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:nil testError:testError];

        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:@"com.microsoft.azureauthenticator"
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, 123456789);
        XCTAssertEqualObjects(acquireTokenError.domain, MSIDErrorDomain);
        XCTAssertEqualObjects(acquireTokenError.userInfo[MSIDErrorDescriptionKey], @"Test broker error");
        XCTAssertEqualObjects(acquireTokenError.userInfo[MSIDOAuthErrorKey], @"broker_error");
        XCTAssertEqualObjects(acquireTokenError.userInfo[MSIDOAuthSubErrorKey], @"broker_sub_error");

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 4);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_failure");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"no");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"failed");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(telemetryEvent[@"api_error_code"], @"123456789");
        XCTAssertEqualObjects(telemetryEvent[@"error_domain"], MSIDErrorDomain);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[3] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"failed");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerRequestAlreadyInProgress_shouldReturnErrorForSecondRequest
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_success";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey3"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    XCTestExpectation *firstRequestExpectation = [self expectationWithDescription:@"First request"];
    XCTestExpectation *secondRequestExpectation = [self expectationWithDescription:@"Second request"];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        MSIDBrokerInteractiveController *secondBrokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:nil];

        [secondBrokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
            XCTAssertNotNil(acquireTokenError);
            XCTAssertEqual(acquireTokenError.code, MSIDErrorInteractiveSessionAlreadyRunning);
            XCTAssertNil(result);

            [secondRequestExpectation fulfill];

            // Call acquire token completion after we get this error
            MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];

            [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                                sourceApplication:@"com.microsoft.azureauthenticator"
                                            brokerResponseHandler:brokerResponseHandler];
        }];

        return YES;
    }];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertNotNil(result);
        // Check result
        XCTAssertEqualObjects(result.accessToken, testResult.accessToken);
        XCTAssertEqualObjects(result.rawIdToken, testResult.rawIdToken);
        XCTAssertEqualObjects(result.account, testResult.account);
        XCTAssertEqualObjects(result.authority, testResult.authority);
        XCTAssertNil(acquireTokenError);

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 5);
        NSDictionary *telemetryEvent = [receivedEvents[3] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_success");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"succeeded");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"user_id"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"tenant_id"], DEFAULT_TEST_UTID);
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[4] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"succeeded");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [firstRequestExpectation fulfill];
    }];

    [self waitForExpectations:@[secondRequestExpectation, firstRequestExpectation] timeout:1.0 enforceOrder:YES];
}

- (void)testAcquireToken_whenFailedToCreateBrokerRequest_shouldReturnError
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_failure";

    NSError *testError = MSIDCreateError(MSIDErrorDomain, 1234567, @"Failed to create broker request", nil, nil, nil, nil, nil, YES);

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:testError testWebMSAuthResponse:nil brokerRequestURL:nil resumeDictionary:nil];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, 1234567);
        XCTAssertEqualObjects(acquireTokenError.domain, MSIDErrorDomain);
        XCTAssertEqualObjects(acquireTokenError.userInfo[MSIDErrorDescriptionKey], @"Failed to create broker request");

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 3);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_failure");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"no");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"failed");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(telemetryEvent[@"api_error_code"], @"1234567");
        XCTAssertEqualObjects(telemetryEvent[@"error_domain"], MSIDErrorDomain);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

#if !AD_BROKER
- (void)testAcquireToken_whenBrokerResponseNotReceived_shouldReturnError
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_response_not_received";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey4"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        // Post UIApplication lifecycle notifications to simulate user coming back to the app
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    __block BOOL calledCompletion = NO;

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        // Make sure completion is not called multiple times
        XCTAssertFalse(calledCompletion);
        calledCompletion = YES;

        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);
        XCTAssertEqualObjects(acquireTokenError.domain, MSIDErrorDomain);

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 4);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_response_not_received");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"no");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"failed");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(telemetryEvent[@"api_error_code"], @"-51800");
        XCTAssertEqualObjects(telemetryEvent[@"error_domain"], MSIDErrorDomain);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[3] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"failed");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}
#endif

#if !AD_BROKER
- (void)testAcquireToken_whenBrokerResponseReceivedAfterReturningToApp_shouldReturnErrorAndCallCompletionBlockOnce
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_response_not_received";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey5"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        // Post UIApplication lifecycle notifications to simulate user coming back to the app
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        // Now call acquire token completion, to simulate response arriving after user coming back to the app
        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:@"com.microsoft.azureauthenticator"
                                        brokerResponseHandler:brokerResponseHandler];

        return YES;
    }];

    __block BOOL calledCompletion = NO;

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {

        // Make sure completion is not called multiple times
        XCTAssertFalse(calledCompletion);
        calledCompletion = YES;

        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);
        XCTAssertEqualObjects(acquireTokenError.domain, MSIDErrorDomain);

        // Check Telemetry event
        XCTAssertEqual([receivedEvents count], 4);
        NSDictionary *telemetryEvent = [receivedEvents[2] propertyMap];
        XCTAssertNotNil(telemetryEvent[@"start_time"]);
        XCTAssertNotNil(telemetryEvent[@"stop_time"]);
        XCTAssertEqualObjects(telemetryEvent[@"api_id"], @"api_broker_response_not_received");
        XCTAssertEqualObjects(telemetryEvent[@"event_name"], @"api_event");
        XCTAssertEqualObjects(telemetryEvent[@"extended_expires_on_setting"], @"yes");
        XCTAssertEqualObjects(telemetryEvent[@"is_successfull"], @"no");
        XCTAssertEqualObjects(telemetryEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(telemetryEvent[@"status"], @"failed");
        XCTAssertEqualObjects(telemetryEvent[@"login_hint"], @"d24dfead25359b0c562c8a02a6a0e6db8de4a8b235d56e122a75a8e1f2e473ee");
        XCTAssertEqualObjects(telemetryEvent[@"client_id"], @"my_client_id");
        XCTAssertEqualObjects(telemetryEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(telemetryEvent[@"api_error_code"], @"-51800");
        XCTAssertEqualObjects(telemetryEvent[@"error_domain"], MSIDErrorDomain);
        XCTAssertNotNil(telemetryEvent[@"response_time"]);

        NSDictionary *brokerEvent = [receivedEvents[3] propertyMap];
        XCTAssertEqualObjects(brokerEvent[@"broker_app"], @"Microsoft Authenticator");
        XCTAssertEqualObjects(brokerEvent[@"correlation_id"], parameters.correlationId.UUIDString);
        XCTAssertEqualObjects(brokerEvent[@"event_name"], @"broker_event");
        XCTAssertEqualObjects(brokerEvent[@"request_id"], parameters.telemetryRequestId);
        XCTAssertEqualObjects(brokerEvent[@"status"], @"failed");
        XCTAssertNotNil(brokerEvent[@"start_time"]);
        XCTAssertNotNil(brokerEvent[@"stop_time"]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}
#endif

#if !AD_BROKER
- (void)testCompleteAcquireToken_whenNonBrokerResponse_shouldReturnNOAndNotHandleRequest
{
    MSIDTokenResult *testResult = [self resultWithParameters:[self requestParameters]];

    MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
    BOOL result = [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                                      sourceApplication:@"com.microsoft.otherapp"
                                                  brokerResponseHandler:brokerResponseHandler];

    XCTAssertFalse(result);
}

- (void)testAcquireToken_whenSuccessfulBrokerResponse_andNilSourceApplication_shouldStillReturnSuccess
{
    // setup telemetry callback
    MSIDTelemetryTestDispatcher *dispatcher = [MSIDTelemetryTestDispatcher new];

    NSMutableArray *receivedEvents = [NSMutableArray array];

    // the dispatcher will store the telemetry events it receives
    [dispatcher setTestCallback:^(id<MSIDTelemetryEventInterface> event)
     {
         [receivedEvents addObject:event];
     }];

    // register the dispatcher
    [[MSIDTelemetry sharedInstance] addDispatcher:dispatcher];
    [MSIDTelemetry sharedInstance].piiEnabled = YES;

    // Setup test request providers
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    parameters.telemetryApiId = @"api_broker_success";

    NSDictionary *testResumeDictionary = @{@"test-resume-key1": @"test-resume-value2",
                                           @"test-resume-key2": @"test-resume-value2"};

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:testResumeDictionary];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);
    XCTAssertNil(error);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        XCTAssertEqualObjects(url, brokerRequestURL);

        NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
        XCTAssertEqualObjects(resumeDictionary, testResumeDictionary);

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];

        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:nil
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, __unused NSError * _Nullable acquireTokenError) {

        XCTAssertNotNil(result);
        XCTAssertEqualObjects(result.accessToken, testResult.accessToken);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}
#endif

#if !AD_BROKER
- (void)testAcquireToken_whenFailedToLaunchBrokerWhileAppIsInactive_andNoFallbackController_shouldErrorOutWithCorrectCode
{
    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:nil];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:[self requestParameters]
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];
    
    [MSIDTestSwizzle instanceMethod:@selector(applicationState)
                              class:[UIApplication class]
                              block:(id)^(void)
    {
        return UIApplicationStateInactive;
    }];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options)
    {

        XCTAssertEqualObjects(url, brokerRequestURL);
        return NO;
    }];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Failed with inactive error code"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable __unused result, NSError * _Nullable acquireTokenError) {

        if (acquireTokenError.code == MSIDErrorBrokerAppIsInactive)
        {
            [expectation fulfill];
        }
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenFailedToLaunchBrokerWhileAppIsInBackground_andNoFallbackController_shouldErrorOutWithCorrectCode
{
    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=mykey1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:nil];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:[self requestParameters]
                                                                                                                 tokenRequestProvider:provider
                                                                                                                   fallbackController:nil
                                                                                                                                error:&error];
    
    [MSIDTestSwizzle instanceMethod:@selector(applicationState)
                              class:[UIApplication class]
                              block:(id)^(void)
    {
        return UIApplicationStateBackground;
    }];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options)
    {

        XCTAssertEqualObjects(url, brokerRequestURL);
        return NO;
    }];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Failed with background error code"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable __unused result, NSError * _Nullable acquireTokenError) {

        if (acquireTokenError.code == MSIDErrorBrokerAppIsInBackground)
        {
            [expectation fulfill];
        }
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}
#endif

#pragma mark - Onboarding Status Tests

- (void)testAcquireToken_whenBrokerRequestSent_shouldSetOnboardingStatusInCache
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=onboarding1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        MSIDOnboardingStatus *inFlightStatus = [[MSIDOnboardingStatusCache sharedInstance] getOnboardingStatus];
        XCTAssertNotNil(inFlightStatus);
        XCTAssertEqual(inFlightStatus.phase, MSIDOnboardingPhaseBrokerInteractiveInProgress);
        XCTAssertNotNil(inFlightStatus.correlationId);

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNotNil(result);
        XCTAssertNil(acquireTokenError);

        MSIDOnboardingStatus *cachedStatus = [[MSIDOnboardingStatusCache sharedInstance] getOnboardingStatus];
        XCTAssertNotNil(cachedStatus);
        XCTAssertEqual(cachedStatus.phase, MSIDOnboardingPhaseNone);
        XCTAssertNil(cachedStatus.correlationId);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenOpenURLFails_clearsOnboardingStatusFromCache
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=onboarding2"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        return NO;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token open URL failure"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);

        MSIDOnboardingStatus *cachedStatus = [[MSIDOnboardingStatusCache sharedInstance] getOnboardingStatus];
        XCTAssertEqual(cachedStatus.phase, MSIDOnboardingPhaseNone);
        XCTAssertNil(cachedStatus.correlationId);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenCompletedSuccessfully_shouldClearCurrentBrokerRequest
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=clearreq1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    __block BOOL brokerRequestWasSetBeforeCompletion = NO;

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        // Before completion, currentBrokerRequest should be set
        brokerRequestWasSetBeforeCompletion = ([MSIDBrokerInteractiveController currentBrokerRequest] != nil);

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNotNil(result);
        XCTAssertNil(acquireTokenError);
        XCTAssertTrue(brokerRequestWasSetBeforeCompletion);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];

    // After completion unwinds, currentBrokerRequest and controller should be cleared
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
    XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);
}

- (void)testAcquireToken_whenFailedToLaunchBroker_shouldClearCurrentBrokerRequest
{
    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=clearreq2"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:nil];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:[self requestParameters]
                                                                                                                  tokenRequestProvider:provider
                                                                                                                    fallbackController:nil
                                                                                                                                 error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        return NO;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);

        // currentBrokerRequest should be cleared on failure
        XCTAssertNil([MSIDBrokerInteractiveController currentBrokerRequest]);
        XCTAssertNil([MSIDBrokerInteractiveController currentBrokerController]);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

#if !AD_BROKER
- (void)testAcquireToken_whenBrokerResponseNotReceived_andOnboardingStatusMatches_shouldReplayRequest
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    // Enable broker invocation so canPerformRequest: returns YES
    [MSIDApplicationTestUtil setCanOpenURLSchemes:@[@"msauthv2", @"msauthv3"]];
    parameters.brokerInvocationOptions = [[MSIDBrokerInvocationOptions alloc] initWithRequiredBrokerType:MSIDRequiredBrokerTypeDefault
                                                                                           protocolType:MSIDBrokerProtocolTypeUniversalLink
                                                                                      aadRequestVersion:MSIDBrokerAADRequestVersionV2];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=replay1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    __block int openURLCallCount = 0;

    [MSIDApplicationTestUtil onOpenURL:^BOOL(NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        openURLCallCount++;

        if (openURLCallCount == 1)
        {
            // First call: original request to broker; verify no ignore_broker_request param
            XCTAssertNil([url msidQueryParameters][MSID_IGNORE_BROKER_REQUEST]);

            // Simulate broker not responding - app returns to foreground
            [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
            [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        }
        else if (openURLCallCount == 2)
        {
            // Second call: replayed request should contain ignore_broker_request=1
            XCTAssertEqualObjects([url msidQueryParameters][MSID_IGNORE_BROKER_REQUEST], @"1");

            // Now simulate broker responding successfully
            MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
            [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                                sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                            brokerResponseHandler:brokerResponseHandler];
        }

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNotNil(result);
        XCTAssertNil(acquireTokenError);
        XCTAssertEqual(openURLCallCount, 2);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:2.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseNotReceived_andOnboardingPhaseDoesNotMatch_shouldReturnError
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=noreplay1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        // Manually overwrite onboarding status to a non-matching phase before simulating return
        MSIDOnboardingStatus *nonMatchingStatus = [MSIDOnboardingStatus new];
        nonMatchingStatus.phase = MSIDOnboardingPhaseNone;
        [[MSIDOnboardingStatusCache sharedInstance] setWithStatus:nonMatchingStatus];

        // Simulate broker not responding
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseNotReceived_andOriginatingBundleIdDoesNotMatch_shouldReturnError
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=noreplay2"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        // Overwrite onboarding status with a different originatingBundleId to simulate
        // a status saved by another application. Use JSON initializer since originatingBundleId is readonly.
        NSDictionary *mismatchedStatusJson = @{
            @"phase": [MSIDOnboardingStatus stringFromPhase:MSIDOnboardingPhaseBrokerInteractiveInProgress],
            @"context": [MSIDOnboardingStatus stringFromContext:MSIDOnboardingContextBroker],
            @"ownerBundleId": @"com.microsoft.azureauthenticator",
            @"originatingBundleId": @"com.microsoft.otherapp",
            @"correlationId": @"00000000-1234-abcd-0000-000000000000"
        };
        MSIDOnboardingStatus *mismatchedStatus = [[MSIDOnboardingStatus alloc] initWithJSONDictionary:mismatchedStatusJson error:nil];
        [[MSIDOnboardingStatusCache sharedInstance] setWithStatus:mismatchedStatus];

        // Simulate broker not responding - app returns to foreground
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseError_shouldSetOnboardingPhaseToFailed
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=onboardingerror1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    NSError *testError = MSIDCreateError(MSIDErrorDomain, 123456789, @"Test broker error", nil, nil, nil, parameters.correlationId, nil, YES);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:nil testError:testError];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);

        // Verify onboarding status phase is set to Failed on error
        MSIDOnboardingStatus *cachedStatus = [[MSIDOnboardingStatusCache sharedInstance] getOnboardingStatus];
        XCTAssertNotNil(cachedStatus);
        XCTAssertEqual(cachedStatus.phase, MSIDOnboardingPhaseFailed);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseSuccess_shouldClearOnboardingStatus
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=onboardingsuccess1"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    MSIDTokenResult *testResult = [self resultWithParameters:parameters];

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {
        MSIDTestBrokerResponseHandler *brokerResponseHandler = [[MSIDTestBrokerResponseHandler alloc] initWithTestResponse:testResult testError:nil];
        [MSIDBrokerInteractiveController completeAcquireToken:[NSURL URLWithString:@"https://contoso.com"]
                                            sourceApplication:MSID_BROKER_APP_BUNDLE_ID
                                        brokerResponseHandler:brokerResponseHandler];
        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNotNil(result);
        XCTAssertNil(acquireTokenError);

        // Verify onboarding status was cleared on success
        MSIDOnboardingStatus *cachedStatus = [[MSIDOnboardingStatusCache sharedInstance] getOnboardingStatus];
        XCTAssertNotNil(cachedStatus);
        XCTAssertEqual(cachedStatus.phase, MSIDOnboardingPhaseNone);
        XCTAssertNil(cachedStatus.correlationId);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseNotReceived_andOnboardingContextNotBroker_shouldReturnError
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=noreplay3"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        // Overwrite onboarding status with a different context (not broker) to prevent replay
        NSDictionary *mismatchedContextJson = @{
            @"phase": [MSIDOnboardingStatus stringFromPhase:MSIDOnboardingPhaseBrokerInteractiveInProgress],
            @"context": [MSIDOnboardingStatus stringFromContext:MSIDOnboardingContextInAppWebview],
            @"ownerBundleId": @"com.microsoft.azureauthenticator",
            @"originatingBundleId": [[NSBundle mainBundle] bundleIdentifier] ?: @"xctest",
            @"correlationId": @"00000000-1234-abcd-0000-000000000000"
        };
        MSIDOnboardingStatus *mismatchedContextStatus = [[MSIDOnboardingStatus alloc] initWithJSONDictionary:mismatchedContextJson error:nil];
        [[MSIDOnboardingStatusCache sharedInstance] setWithStatus:mismatchedContextStatus];

        // Simulate broker not responding - app returns to foreground
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}

- (void)testAcquireToken_whenBrokerResponseNotReceived_andCanPerformRequestReturnsFalse_shouldReturnError
{
    MSIDInteractiveTokenRequestParameters *parameters = [self requestParameters];
    // brokerInvocationOptions is not set, so canPerformRequest: will return NO

    NSURL *brokerRequestURL = [NSURL URLWithString:@"https://contoso.com?broker=request_url&broker_key=noreplay4"];

    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil testError:nil testWebMSAuthResponse:nil brokerRequestURL:brokerRequestURL resumeDictionary:@{}];

    NSError *error = nil;
    MSIDBrokerInteractiveController *brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters tokenRequestProvider:provider fallbackController:nil error:&error];

    XCTAssertNotNil(brokerController);

    [MSIDApplicationTestUtil onOpenURL:^BOOL(__unused NSURL *url, __unused NSDictionary<NSString *,id> *options) {

        // Simulate broker not responding - app returns to foreground
        // Onboarding status will match, but canPerformRequest should return NO
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];

        return YES;
    }];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Acquire token"];

    MSIDTestURLResponse *discoveryResponse = [MSIDTestURLResponse discoveryResponseForAuthority:@"https://login.microsoftonline.com/common"];
    [MSIDTestURLSession addResponse:discoveryResponse];

    [brokerController acquireToken:^(MSIDTokenResult * _Nullable result, NSError * _Nullable acquireTokenError) {
        XCTAssertNil(result);
        XCTAssertNotNil(acquireTokenError);
        XCTAssertEqual(acquireTokenError.code, MSIDErrorBrokerResponseNotReceived);

        [expectation fulfill];
    }];

    [self waitForExpectationsWithTimeout:1.0 handler:nil];
}
#endif

@end
