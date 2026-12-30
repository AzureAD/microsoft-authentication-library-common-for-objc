// Copyright (c) Microsoft Corporation.
// All rights reserved.
//
// This code is licensed under the MIT License.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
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
#import "MSIDAuthenticationScheme.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAccessTokenDPoP.h"
#import "MSIDAuthScheme.h"
#import "MSIDAccessToken.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDAADAuthority.h"
#import "MSIDConfiguration.h"
#import "MSIDCredentialCacheItem.h"
#import "MSIDDefaultTokenCacheAccessor.h"
#import "MSIDDefaultCredentialCacheQuery.h"
#import "MSIDJsonSerializableFactory.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDOauth2Factory.h"
#import "MSIDAADV2Oauth2Factory.h"
#import "MSIDAADV2TokenResponse.h"
#import "MSIDTestCacheDataSource.h"
#import "MSIDTokenResponse.h"
#import "MSIDTokenResult.h"
#import "MSIDTokenResponseValidator.h"
#import "MSIDProviderType.h"
#import "MSIDRequestControllerFactory.h"
#import "MSIDRequestControlling.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDDefaultTokenRequestProvider.h"
#import "MSIDBrokerResponseHandler.h"
#import "MSIDBrokerConstants.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"
#import "MSIDFlightManagerMockProvider.h"
#import "NSDictionary+MSIDLogging.h"
#import "NSDictionary+MSIDExtensions.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDSilentController.h"
#import "MSIDDIContainer.h"
#import "MSIDSSOExtensionSilentTokenRequestController.h"
#import "MSIDTestTokenRequestProvider.h"
#import "MSIDTestSilentTokenRequest.h"
#import "MSIDCredentialCacheItem+MSIDBaseToken.h"
#import "MSIDRefreshToken.h"
#import "MSIDWebviewFactory.h"
#import "MSIDPkce.h"
#import "MSIDAuthorizationCodeGrantRequest.h"
#import "MSIDRefreshTokenGrantRequest.h"
#import "MSIDRequestSerialization.h"
#import "MSIDURLSessionManager.h"
#import "MSIDDefaultSilentTokenRequest.h"
#import "MSIDAccountMetadataCacheAccessor.h"
#import "MSIDTestIdTokenUtil.h"
#import "NSDictionary+MSIDTestUtil.h"
#if TARGET_OS_OSX
#import <AuthenticationServices/AuthenticationServices.h>
#import "MSIDMacCredentialStorageItem.h"
#import "MSIDSSOExtensionInteractiveTokenRequestController.h"
#import "MSIDXpcInteractiveTokenRequestController.h"
#import "MSIDXpcSilentTokenRequestController.h"
#endif
#import "MSIDTelemetryAPIEvent.h"
#import "MSIDTelemetryEventStrings.h"
#import "MSIDAccount.h"
#import "MSIDTestIdTokenUtil.h"
#import "NSDictionary+MSIDTestUtil.h"
#import "MSIDBrokerOperationInteractiveTokenRequest.h"
#import "MSIDCacheKey.h"
#import "MSIDCacheItemJsonSerializer.h"
#import "MSIDRequestParameters.h"
#import "NSError+MSIDExtensions.h"

@interface MSIDDPoPTestCacheDataSource : MSIDTestCacheDataSource
@property (nonatomic) NSUInteger saveCount;
@property (nonatomic) NSUInteger removeCount;
@property (nonatomic) MSIDCacheKey *savedKey;
@property (nonatomic) MSIDCacheKey *removedKey;
@property (nonatomic, copy) void (^onRemove)(void);
@end

@implementation MSIDDPoPTestCacheDataSource

- (BOOL)saveToken:(MSIDCredentialCacheItem *)item
              key:(MSIDCacheKey *)key
       serializer:(id<MSIDCacheItemSerializing>)serializer
          context:(id<MSIDRequestContext>)context
            error:(NSError *__autoreleasing *)error
{
    self.saveCount++;
    self.savedKey = key;
    return [super saveToken:item key:key serializer:serializer context:context error:error];
}

- (BOOL)removeTokensWithKey:(MSIDCacheKey *)key
                   context:(id<MSIDRequestContext>)context
                     error:(NSError *__autoreleasing *)error
{
    self.removeCount++;
    self.removedKey = key;
    BOOL result = [super removeTokensWithKey:key context:context error:error];
    if (result && self.onRemove)
    {
        self.onRemove();
    }
    return result;
}

@end

@interface MSIDDPoPTestUnkeyedCredential : MSIDCredentialCacheItem
@end

@implementation MSIDDPoPTestUnkeyedCredential

- (MSIDCacheKey *)generateCacheKey
{
    return nil;
}

@end

@interface MSIDDPoPTestNonBrokerScheme : MSIDAuthenticationSchemeDPoP
@end

@implementation MSIDDPoPTestNonBrokerScheme

- (BOOL)requiresBroker
{
    return NO;
}

@end

#if MSID_ENABLE_SSO_EXTENSION
@interface MSIDDPoPLoggingTestInteractiveRequest : MSIDBrokerOperationInteractiveTokenRequest
@end

@implementation MSIDDPoPLoggingTestInteractiveRequest

+ (BOOL)fillRequest:(MSIDBrokerOperationRequest *)request
 keychainAccessGroup:(__unused NSString *)keychainAccessGroup
     clientMetadata:(__unused NSDictionary *)clientMetadata
clientBrokerKeyCapabilityNotSupported:(__unused BOOL)clientBrokerKeyCapabilityNotSupported
            context:(id<MSIDRequestContext>)context
{
    request.brokerKey = @"existing-in-memory-native-transport-key";
    request.protocolVersion = 4;
    request.correlationId = context.correlationId;
    return YES;
}

@end
#endif

@interface MSIDTokenResponseValidator (DPoPTests)
- (MSIDTokenResult *)createTokenResultFromResponse:(MSIDTokenResponse *)response
                                    oauthFactory:(MSIDOauth2Factory *)factory
                                   configuration:(MSIDConfiguration *)configuration
                                  requestAccount:(MSIDAccountIdentifier *)account
                                   correlationID:(NSUUID *)correlationID
                                           error:(NSError **)error;
@end

@interface MSIDBrokerResponseHandler (DPoPTests)
- (MSIDAuthenticationScheme *)authSchemeFromResumeState:(NSDictionary *)resumeState;
@end

@interface MSIDRequestControllerFactory (DPoPTests)
+ (id<MSIDRequestControlling>)platformInteractiveController:(MSIDInteractiveTokenRequestParameters *)parameters
                                      tokenRequestProvider:(id<MSIDTokenRequestProviding>)provider
                                                     error:(NSError **)error;
@end

@interface MSIDDPoPTestInteractiveParameters : MSIDInteractiveTokenRequestParameters
@property (nonatomic) BOOL brokerDisabled;
@end

@implementation MSIDDPoPTestInteractiveParameters
- (BOOL)shouldUseBroker
{
    return !self.brokerDisabled;
}
@end

@interface MSIDDPoPTestController : NSObject <MSIDRequestControlling>
@property (nonatomic) NSUInteger acquireCount;
@end

@implementation MSIDDPoPTestController
- (void)acquireToken:(MSIDRequestCompletionBlock)completionBlock
{
    self.acquireCount++;
    completionBlock(nil, MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality,
                                          @"Routing fixture does not execute acquisition.",
                                          nil, nil, nil, nil, nil, NO));
}
@end

@interface MSIDDPoPTestControllerFactory : MSIDRequestControllerFactory
@end

@interface MSIDDPoPTestURLSessionManager : MSIDURLSessionManager
@end

@implementation MSIDDPoPTestURLSessionManager
- (NSURLSession *)session
{
    XCTFail(@"Grant serialization must not send a network request.");
    return nil;
}
@end

static BOOL s_dpopSSOControllerRequested;
static BOOL s_dpopBrokerControllerRequested;
static BOOL s_dpopXpcControllerRequested;
static BOOL s_dpopFallbackWasNil;
static BOOL s_dpopControllerAvailable;
static MSIDDPoPTestController *s_dpopLocalController;

@implementation MSIDDPoPTestControllerFactory

+ (id<MSIDRequestControlling>)localInteractiveController:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                                   tokenRequestProvider:(__unused id<MSIDTokenRequestProviding>)provider
                                                  error:(__unused NSError * _Nullable __autoreleasing * _Nullable)error
{
    s_dpopLocalController = [MSIDDPoPTestController new];
    return s_dpopLocalController;
}

+ (id<MSIDRequestControlling>)ssoExtensionInteractiveController:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                                         tokenRequestProvider:(__unused id<MSIDTokenRequestProviding>)provider
                                           fallbackController:(id<MSIDRequestControlling>)fallback
                                                        error:(__unused NSError * __autoreleasing *)error
{
    s_dpopSSOControllerRequested = YES;
    s_dpopFallbackWasNil = fallback == nil;
    return s_dpopControllerAvailable ? [MSIDDPoPTestController new] : nil;
}

#if TARGET_OS_OSX
+ (id<MSIDRequestControlling>)xpcInteractiveController:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                                         tokenRequestProvider:(__unused id<MSIDTokenRequestProviding>)provider
                                           fallbackController:(id<MSIDRequestControlling>)fallback
                                                        error:(__unused NSError * __autoreleasing *)error
{
    s_dpopXpcControllerRequested = YES;
    s_dpopFallbackWasNil = fallback == nil;
    return s_dpopControllerAvailable ? [MSIDDPoPTestController new] : nil;
}
#else
+ (id<MSIDRequestControlling>)brokerController:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                         tokenRequestProvider:(__unused id<MSIDTokenRequestProviding>)provider
                           fallbackController:(id<MSIDRequestControlling>)fallback
                                        error:(__unused NSError * __autoreleasing *)error
{
    s_dpopBrokerControllerRequested = YES;
    s_dpopFallbackWasNil = fallback == nil;
    return s_dpopControllerAvailable ? [MSIDDPoPTestController new] : nil;
}
#endif

@end

#if TARGET_OS_OSX
static BOOL s_dpopXpcControllerAvailable;

@interface MSIDDPoPBrokerRecoveryTestProvider : MSIDTestTokenRequestProvider
@property (nonatomic) NSError *ssoError;
@property (nonatomic) MSIDTokenResult *brokerResult;
@property (nonatomic) MSIDRequestParameters *ssoParameters;
@property (nonatomic) MSIDRequestParameters *xpcParameters;
@end

@implementation MSIDDPoPBrokerRecoveryTestProvider

- (id<MSIDInteractiveRequestControlling>)interactiveSSOExtensionTokenRequestWithParameters:(MSIDInteractiveTokenRequestParameters *)parameters
{
    self.ssoParameters = parameters;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                         testError:self.ssoError
                                                                             testWebMSAuthResponse:nil];
    return [provider interactiveTokenRequestWithParameters:parameters];
}

- (id<MSIDInteractiveRequestControlling>)interactiveXpcTokenRequestWithParameters:(MSIDInteractiveTokenRequestParameters *)parameters
{
    self.xpcParameters = parameters;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:self.brokerResult
                                                                                         testError:nil
                                                                             testWebMSAuthResponse:nil];
    return [provider interactiveTokenRequestWithParameters:parameters];
}

- (MSIDSilentTokenRequest *)silentSSOExtensionTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                                         forceRefresh:(__unused BOOL)forceRefresh
{
    self.ssoParameters = parameters;
    return [[MSIDTestSilentTokenRequest alloc] initWithTestResponse:nil testError:self.ssoError];
}

- (MSIDSilentTokenRequest *)silentXpcTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                               forceRefresh:(__unused BOOL)forceRefresh
{
    self.xpcParameters = parameters;
    return [[MSIDTestSilentTokenRequest alloc] initWithTestResponse:self.brokerResult testError:nil];
}

@end

@interface MSIDDPoPBrokerRecoveryControllerFactory : MSIDDPoPTestControllerFactory
@end

@implementation MSIDDPoPBrokerRecoveryControllerFactory

+ (id<MSIDRequestControlling>)ssoExtensionInteractiveController:(MSIDInteractiveTokenRequestParameters *)parameters
                                         tokenRequestProvider:(id<MSIDTokenRequestProviding>)provider
                                           fallbackController:(id<MSIDRequestControlling>)fallback
                                                        error:(NSError * __autoreleasing *)error
{
    if (!s_dpopControllerAvailable)
    {
        return nil;
    }

    return [[MSIDSSOExtensionInteractiveTokenRequestController alloc] initWithInteractiveRequestParameters:parameters
                                                                                  tokenRequestProvider:provider
                                                                                    fallbackController:fallback
                                                                                                 error:error];
}

+ (id<MSIDRequestControlling>)xpcInteractiveController:(MSIDInteractiveTokenRequestParameters *)parameters
                                tokenRequestProvider:(id<MSIDTokenRequestProviding>)provider
                                  fallbackController:(id<MSIDRequestControlling>)fallback
                                               error:(NSError * __autoreleasing *)error
{
    if (!s_dpopXpcControllerAvailable)
    {
        return nil;
    }

    return [[MSIDXpcInteractiveTokenRequestController alloc] initWithInteractiveRequestParameters:parameters
                                                                           tokenRequestProvider:provider
                                                                             fallbackController:fallback
                                                                                          error:error];
}

@end

@interface MSIDDPoPRecoveryXpcSilentController : MSIDXpcSilentTokenRequestController
@end

@implementation MSIDDPoPRecoveryXpcSilentController
+ (BOOL)canPerformRequest
{
    return s_dpopXpcControllerAvailable;
}
@end
#endif

@interface MSIDDPoPTestSSOSilentController : MSIDSSOExtensionSilentTokenRequestController
@end

@implementation MSIDDPoPTestSSOSilentController
+ (BOOL)canPerformRequest
{
    return s_dpopControllerAvailable;
}
@end

#if TARGET_OS_OSX
@interface MSIDDPoPTestXpcSilentController : MSIDXpcSilentTokenRequestController
@end

@implementation MSIDDPoPTestXpcSilentController
+ (BOOL)canPerformRequest
{
    return s_dpopControllerAvailable;
}
@end
#endif

@interface MSIDDPoPFallbackTestProvider : MSIDTestTokenRequestProvider
@property (nonatomic) NSUInteger localRequestCount;
@property (nonatomic) NSUInteger ssoRequestCount;
@property (nonatomic) NSUInteger xpcRequestCount;
@end

@implementation MSIDDPoPFallbackTestProvider

- (MSIDSilentTokenRequest *)silentTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                               forceRefresh:(BOOL)forceRefresh
{
    self.localRequestCount++;
    return [super silentTokenRequestWithParameters:parameters forceRefresh:forceRefresh];
}

- (MSIDSilentTokenRequest *)silentSSOExtensionTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                                           forceRefresh:(__unused BOOL)forceRefresh
{
    self.ssoRequestCount++;
    NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorSSOExtensionUnexpectedError,
                                    @"Synthetic unavailable SSO transport.", nil, nil, nil, parameters.correlationId, nil, NO);
    return [[MSIDTestSilentTokenRequest alloc] initWithTestResponse:nil testError:error];
}

- (MSIDSilentTokenRequest *)silentXpcTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                                  forceRefresh:(__unused BOOL)forceRefresh
{
    self.xpcRequestCount++;
    NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorBrokerXpcUnexpectedError,
                                    @"Synthetic unavailable XPC transport.", nil, nil, nil, parameters.correlationId, nil, NO);
    return [[MSIDTestSilentTokenRequest alloc] initWithTestResponse:nil testError:error];
}

@end

@interface MSIDDefaultTokenCacheAccessor (DPoPTests)

- (BOOL)saveAccessTokenWithConfiguration:(MSIDConfiguration *)configuration
                                response:(MSIDTokenResponse *)response
                                 factory:(MSIDOauth2Factory *)factory
                                 context:(id<MSIDRequestContext>)context
                                   error:(NSError **)error;

@end

@interface MSIDDefaultSilentTokenRequest (DPoPParityTests)
- (void)executeRequestImpl:(MSIDRequestCompletionBlock)completionBlock;
@end

@interface MSIDDPoPTestOauth2Factory : MSIDOauth2Factory
@property (nonatomic) MSIDAccessToken *tokenToReturn;
@property (nonatomic) NSError *verificationError;
@end

@implementation MSIDDPoPTestOauth2Factory

- (BOOL)verifyResponse:(MSIDTokenResponse *)response
              context:(id<MSIDRequestContext>)context
                error:(NSError *__autoreleasing *)error
{
    if (self.verificationError)
    {
        if (error)
        {
            *error = self.verificationError;
        }
        return NO;
    }
    return [super verifyResponse:response context:context error:error];
}

- (MSIDAccessToken *)accessTokenFromResponse:(__unused MSIDTokenResponse *)response
                              configuration:(__unused MSIDConfiguration *)configuration
{
    return self.tokenToReturn;
}

@end

@interface MSIDAuthenticationSchemeDPoPTests : XCTestCase

@property (nonatomic) MSIDDPoPTestCacheDataSource *dataSource;
@property (nonatomic) MSIDDefaultTokenCacheAccessor *cache;
@property (nonatomic) MSIDConfiguration *configuration;
@property (nonatomic) MSIDAccountIdentifier *account;
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlightProvider;
@property (nonatomic) MSIDFlightManagerMockProvider *flightProvider;

@end

@implementation MSIDAuthenticationSchemeDPoPTests

- (void)setUp
{
    [super setUp];
    s_dpopSSOControllerRequested = NO;
    s_dpopBrokerControllerRequested = NO;
    s_dpopXpcControllerRequested = NO;
    s_dpopFallbackWasNil = NO;
    s_dpopControllerAvailable = NO;
    s_dpopLocalController = nil;
#if TARGET_OS_OSX
    s_dpopXpcControllerAvailable = NO;
#endif
    self.previousFlightProvider = MSIDFlightManager.sharedInstance.flightProvider;
    self.flightProvider = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = self.flightProvider;
    [MSIDDIContainer.sharedInstance registerClass:MSIDURLSessionManager.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^MSIDURLSessionManager *
    {
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.URLCache = nil;
        configuration.HTTPCookieStorage = nil;
        configuration.URLCredentialStorage = nil;
        return [[MSIDDPoPTestURLSessionManager alloc] initWithConfiguration:configuration delegate:nil delegateQueue:nil];
    }];
    [MSIDDIContainer.sharedInstance registerClass:NSURLCache.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^NSURLCache * { return [[NSURLCache alloc] initWithMemoryCapacity:0 diskCapacity:0 diskPath:nil]; }];
    [MSIDDIContainer.sharedInstance registerClass:MSIDSSOExtensionSilentTokenRequestController.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id { return MSIDDPoPTestSSOSilentController.class; }];
#if TARGET_OS_OSX
    [MSIDDIContainer.sharedInstance registerClass:MSIDXpcSilentTokenRequestController.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id { return MSIDDPoPTestXpcSilentController.class; }];
#endif
    self.dataSource = [MSIDDPoPTestCacheDataSource new];
    self.cache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:self.dataSource otherCacheAccessors:nil];
    MSIDAADAuthority *authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/test-tenant"]
                                                           rawTenant:nil
                                                             context:nil
                                                               error:nil];
    self.configuration = [[MSIDConfiguration alloc] initWithAuthority:authority
                                                          redirectUri:@"test-app://auth"
                                                             clientId:@"test-client"
                                                               target:@"scope.one"];
    self.account = [[MSIDAccountIdentifier alloc] initWithDisplayableId:nil homeAccountId:@"test-account.test-tenant"];
}

- (void)tearDown
{
    self.dataSource.onRemove = nil;
    [MSIDDIContainer.sharedInstance reset];
    MSIDFlightManager.sharedInstance.flightProvider = self.previousFlightProvider;
    s_dpopLocalController = nil;
    [super tearDown];
}

- (void)enableDPoP
{
    NSMutableDictionary *flights = [self.flightProvider.boolForKeyContainer mutableCopy] ?: [NSMutableDictionary new];
    flights[MSID_FLIGHT_ENABLE_DPOP] = @YES;
    self.flightProvider.boolForKeyContainer = flights;
}

- (MSIDDPoPTestInteractiveParameters *)routingParameters
{
    MSIDDPoPTestInteractiveParameters *parameters = [MSIDDPoPTestInteractiveParameters new];
    parameters.authority = self.configuration.authority;
    parameters.clientId = self.configuration.clientId;
    parameters.redirectUri = self.configuration.redirectUri;
    parameters.target = self.configuration.target;
    parameters.oidcScope = @"openid profile offline_access";
    parameters.correlationId = [NSUUID UUID];
    parameters.telemetryRequestId = NSUUID.UUID.UUIDString;
    parameters.authScheme = [self schemeForKey:@"Key-X"];
    return parameters;
}

- (NSDictionary *)parametersForKey:(NSString *)key
{
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"kid": key, @"xms_ksl": @"sw"} options:0 error:nil];
    return @{MSID_OAUTH2_TOKEN_TYPE: @"DPoP",
             MSID_OAUTH2_REQUEST_CONFIRMATION: [NSString msidBase64UrlEncodedStringFromData:json]};
}

- (MSIDAuthenticationScheme *)schemeWithParameters:(NSDictionary *)parameters
{
    NSError *error = nil;
    MSIDAuthenticationScheme *scheme = (MSIDAuthenticationScheme *)[MSIDJsonSerializableFactory createFromJSONDictionary:parameters
                                                                                                     classTypeJSONKey:MSID_OAUTH2_TOKEN_TYPE
                                                                                                    assertKindOfClass:MSIDAuthenticationScheme.class
                                                                                                                error:&error];
    XCTAssertNotNil(scheme);
    XCTAssertNil(error);
    return scheme;
}

- (MSIDAuthenticationScheme *)schemeForKey:(NSString *)key
{
    return [self schemeWithParameters:[self parametersForKey:key]];
}

- (MSIDAccessToken *)tokenForScheme:(MSIDAuthenticationScheme *)scheme
{
    MSIDAccessToken *token = scheme.accessToken;
    token.environment = self.configuration.authority.environment;
    token.realm = self.configuration.authority.realm;
    token.clientId = self.configuration.clientId;
    token.accountIdentifier = self.account;
    token.scopes = [NSOrderedSet orderedSetWithObjects:@"scope.one", @"scope.two", nil];
    token.accessToken = @"synthetic-access-token";
    token.expiresOn = [NSDate dateWithTimeIntervalSinceNow:3600];
    return token;
}

- (void)testFactory_whenDPoPRequested_shouldPreserveConfirmationAndCopy
{
    NSDictionary *parameters = [self parametersForKey:@"Key-X"];
    MSIDAuthenticationScheme *scheme = [self schemeWithParameters:parameters];
    XCTAssertEqualObjects(MSIDAuthSchemeParamFromType(scheme.authScheme), @"DPoP");
    XCTAssertEqualObjects(scheme.tokenType, @"DPoP");
    XCTAssertEqual(scheme.class, MSIDAuthenticationSchemeDPoP.class);
    XCTAssertEqual(scheme.accessToken.class, MSIDAccessTokenDPoP.class);
    XCTAssertNotEqual(scheme.credentialType, MSIDAccessTokenWithAuthSchemeType);
    XCTAssertEqualObjects(scheme.accessToken.kid, @"Key-X");
    XCTAssertEqualObjects([scheme jsonDictionary], parameters);
    XCTAssertEqualObjects([[scheme copy] jsonDictionary], [scheme jsonDictionary]);
    XCTAssertEqualObjects(scheme.tokenEndpointParameters, [scheme jsonDictionary]);
}

- (void)testFactory_whenConfirmationUsesNoncanonicalJSON_shouldPreserveOriginalBytes
{
    NSString *json = @"{\n  \"xms_ksl\": \"sw\", \"kid\": \"Key-X\", \"optional\": null\n}";
    NSString *confirmation = [NSString msidBase64UrlEncodedStringFromData:[json dataUsingEncoding:NSUTF8StringEncoding]];
    NSDictionary *parameters = @{MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
                                 MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation};

    MSIDAuthenticationScheme *scheme = [self schemeWithParameters:parameters];

    XCTAssertEqualObjects(scheme.accessToken.kid, @"Key-X");
    XCTAssertEqualObjects(scheme.tokenEndpointParameters[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertEqualObjects([scheme jsonDictionary][MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertEqualObjects([[scheme copy] jsonDictionary][MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
}

- (void)testConstructor_whenTypeIsInvalid_shouldRejectWithoutPromotingToDPoP
{
    NSString *confirmation = [self parametersForKey:@"Key-X"][MSID_OAUTH2_REQUEST_CONFIRMATION];
    for (NSDictionary *typeField in @[@{}, @{MSID_OAUTH2_TOKEN_TYPE: NSNull.null},
                                      @{MSID_OAUTH2_TOKEN_TYPE: @42},
                                      @{MSID_OAUTH2_TOKEN_TYPE: @""},
                                      @{MSID_OAUTH2_TOKEN_TYPE: @"Bearer"},
                                      @{MSID_OAUTH2_TOKEN_TYPE: @"Pop"},
                                      @{MSID_OAUTH2_TOKEN_TYPE: @"unknown"}])
    {
        NSMutableDictionary *parameters = [@{MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation} mutableCopy];
        [parameters addEntriesFromDictionary:typeField];
        XCTAssertNil([[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:parameters]);
    }

    for (NSString *type in @[@"DPoP", @"dpop", @"dPoP"])
    {
        NSMutableString *mutableConfirmation = [confirmation mutableCopy];
        MSIDAuthenticationSchemeDPoP *scheme = [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
            MSID_OAUTH2_TOKEN_TYPE: type, MSID_OAUTH2_REQUEST_CONFIRMATION: mutableConfirmation
        }];
        [mutableConfirmation appendString:@"changed-after-construction"];
        XCTAssertNotNil(scheme);
        XCTAssertEqual(scheme.authScheme, MSIDAuthSchemeDPoP);
        XCTAssertEqualObjects(scheme.schemeParameters[MSID_OAUTH2_TOKEN_TYPE], MSID_OAUTH2_DPOP);
        XCTAssertEqualObjects(scheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
        XCTAssertEqualObjects(scheme.jsonDictionary[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    }
}

- (void)testConfigureTelemetryEvent_whenCallerOwnsDPoPKey_shouldReportExternalWithoutChangingWireParameters
{
    NSDictionary *parameters = [self parametersForKey:@"Key-X"];
    MSIDAuthenticationScheme *scheme = [self schemeWithParameters:parameters];
    MSIDTelemetryAPIEvent *event = [[MSIDTelemetryAPIEvent alloc] initWithName:MSID_TELEMETRY_EVENT_API_EVENT context:nil];

    [scheme configureTelemetryEvent:event];

    XCTAssertEqualObjects([event propertyWithName:MSID_TELEMETRY_KEY_POP_KEY_SOURCE], MSID_TELEMETRY_VALUE_EXTERNAL);
    XCTAssertEqualObjects(scheme.schemeParameters, parameters);
    XCTAssertEqualObjects(scheme.tokenEndpointParameters, parameters);
    XCTAssertEqualObjects(scheme.jsonDictionary, parameters);
    XCTAssertNil(scheme.schemeParameters[MSID_OAUTH2_EXTERNAL_KEY_POP]);
}

- (void)testRequestLogging_whenDPoPRequested_shouldOmitCallerConfirmation
{
    NSMutableDictionary *parameters = [[self parametersForKey:@"Key-X"] mutableCopy];
    NSString *confirmation = parameters[MSID_OAUTH2_REQUEST_CONFIRMATION];
    parameters[MSID_BROKER_EXTRA_QUERY_PARAM_KEY] = [[self parametersForKey:@"Key-X"] msidWWWFormURLEncode];
    for (NSString *type in @[@"DPoP", @"dpop", @"DPOP"])
    {
        parameters[MSID_OAUTH2_TOKEN_TYPE] = type;
        NSDictionary *masked = [parameters msidMaskedRequestDictionary];
        XCTAssertNil(masked[MSID_OAUTH2_REQUEST_CONFIRMATION]);
        XCTAssertFalse([masked.description containsString:confirmation]);
        XCTAssertEqualObjects(masked[MSID_OAUTH2_TOKEN_TYPE], type);
    }
    parameters[MSID_OAUTH2_TOKEN_TYPE] = @"Pop";
    NSDictionary *masked = [parameters msidMaskedRequestDictionary];
    XCTAssertNil(masked[MSID_OAUTH2_REQUEST_CONFIRMATION]);
    XCTAssertNil(masked[MSID_BROKER_EXTRA_QUERY_PARAM_KEY]);
    XCTAssertEqualObjects(parameters[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    XCTAssertNotNil(parameters[MSID_BROKER_EXTRA_QUERY_PARAM_KEY]);

    parameters[MSID_BROKER_EXTRA_QUERY_PARAM_KEY] = [@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation
    } msidWWWFormURLEncode];
    XCTAssertNotNil([parameters msidMaskedRequestDictionary][MSID_OAUTH2_REQUEST_CONFIRMATION]);
    XCTAssertEqualObjects([parameters msidMaskedRequestDictionary][MSID_BROKER_EXTRA_QUERY_PARAM_KEY],
                          parameters[MSID_BROKER_EXTRA_QUERY_PARAM_KEY]);
}

#if MSID_ENABLE_SSO_EXTENSION
- (void)testRequestLogging_whenOnlyEncodedExtrasSelectDPoP_shouldMaskConfirmationWithoutPromotingScheme
{
    NSString *confirmation = [self parametersForKey:@"synthetic-logging-key"][MSID_OAUTH2_REQUEST_CONFIRMATION];
    MSIDAuthenticationSchemePop *popScheme = [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation
    }];
    XCTAssertNotNil(popScheme);
    if (!popScheme)
    {
        return;
    }

    NSArray<NSDictionary *> *cases = @[
        @{@"scheme": [MSIDAuthenticationScheme new], @"extraType": MSID_OAUTH2_DPOP, @"mask": @YES},
        @{@"scheme": popScheme, @"extraType": MSID_OAUTH2_DPOP, @"mask": @YES},
        @{@"scheme": popScheme, @"extraType": MSID_OAUTH2_POP, @"mask": @NO}
    ];
    for (NSDictionary *testCase in cases)
    {
        MSIDAuthenticationScheme *scheme = testCase[@"scheme"];
        NSDictionary *extras = @{MSID_OAUTH2_TOKEN_TYPE: testCase[@"extraType"],
                                 MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation};
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.authScheme = scheme;
        parameters.accountIdentifier = self.account;
        parameters.extraURLQueryParameters = extras;
        NSError *error = nil;
        XCTAssertTrue([parameters validateParametersWithError:&error]);
        XCTAssertNil(error);

        MSIDBrokerOperationInteractiveTokenRequest *request =
            [MSIDDPoPLoggingTestInteractiveRequest tokenRequestWithParameters:parameters
                                                               providerType:MSIDProviderTypeAADV2
                                                              enrollmentIds:nil
                                                               mamResources:nil
                                                            requestSentDate:[NSDate date]];
        NSDictionary *serialized = request.jsonDictionary;
        XCTAssertNotNil(serialized);
        if (!serialized)
        {
            return;
        }
        NSDictionary *serializedExtras = [NSDictionary msidDictionaryFromWWWFormURLEncodedString:serialized[MSID_BROKER_EXTRA_QUERY_PARAM_KEY]];
        XCTAssertEqualObjects(serializedExtras[MSID_OAUTH2_TOKEN_TYPE], extras[MSID_OAUTH2_TOKEN_TYPE]);
        XCTAssertEqualObjects(serializedExtras[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);

        MSIDBrokerOperationInteractiveTokenRequest *restored =
            [[MSIDBrokerOperationInteractiveTokenRequest alloc] initWithJSONDictionary:serialized error:&error];

        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        if (!restored)
        {
            return;
        }
        XCTAssertEqual(restored.configuration.authScheme.authScheme, scheme.authScheme);
        XCTAssertNotEqual(restored.configuration.authScheme.authScheme, MSIDAuthSchemeDPoP);
        XCTAssertFalse(restored.allowAnyExtraURLQueryParameters);
        XCTAssertEqualObjects(restored.extraQueryParameters, request.extraQueryParameters);
        if (scheme.authScheme == MSIDAuthSchemeBearer)
        {
            XCTAssertNil(serialized[MSID_OAUTH2_TOKEN_TYPE]);
        }
        else
        {
            XCTAssertEqualObjects(serialized[MSID_OAUTH2_TOKEN_TYPE], MSID_OAUTH2_POP);
        }

        for (MSIDBrokerOperationInteractiveTokenRequest *candidate in @[request, restored])
        {
            NSString *protectedLog = candidate.logInfo;
            XCTAssertNotNil(protectedLog);
            BOOL retainsConfirmation = [protectedLog containsString:confirmation];
            XCTAssertEqual(retainsConfirmation, ![testCase[@"mask"] boolValue]);
            XCTAssertEqualObjects(candidate.jsonDictionary[MSID_BROKER_EXTRA_QUERY_PARAM_KEY],
                                  serialized[MSID_BROKER_EXTRA_QUERY_PARAM_KEY]);
        }
        XCTAssertEqualObjects(parameters.extraURLQueryParameters, extras);
    }
}
#endif

- (void)testFactory_whenConfirmationMalformed_shouldFailWithError
{
    NSDictionary *blankKeyParameters = [self parametersForKey:@" \t\n"];
    NSArray *invalidConfirmations = @[@"", @"not-json", @1,
                                     @"W10", @"eyJraWQiOltdfQ", @"eyJraWQiOiIifQ",
                                     blankKeyParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]];
    for (id confirmation in invalidConfirmations)
    {
        NSError *error = nil;
        id scheme = [MSIDJsonSerializableFactory createFromJSONDictionary:@{MSID_OAUTH2_TOKEN_TYPE: @"DPoP",
                                                                           MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation}
                                                         classTypeJSONKey:MSID_OAUTH2_TOKEN_TYPE
                                                        assertKindOfClass:MSIDAuthenticationScheme.class
                                                                    error:&error];
        XCTAssertNil(scheme);
        XCTAssertNotNil(error);
    }
}

- (void)testConfiguration_whenDPoPRoundTrips_shouldPreserveSchemeAndRejectInvalidConfirmation
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    NSMutableDictionary *json = [[self.configuration jsonDictionary] mutableCopy];
    json[MSID_PROVIDER_TYPE_JSON_KEY] = MSIDProviderTypeToString(MSIDProviderTypeAADV2);
    NSError *error = nil;
    MSIDConfiguration *restored = nil;
    for (NSString *type in @[@"DPoP", @"dpop", @"DPOP"])
    {
        json[MSID_OAUTH2_TOKEN_TYPE] = type;
        restored = [[MSIDConfiguration alloc] initWithJSONDictionary:json error:&error];
        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        XCTAssertEqualObjects(restored.authScheme.accessToken.kid, @"Key-X");
        XCTAssertEqualObjects(restored.authScheme.tokenType, @"DPoP");
        XCTAssertEqualObjects(restored.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION],
                              self.configuration.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]);
    }

    json[MSID_OAUTH2_REQUEST_CONFIRMATION] = @"W10";
    for (NSString *type in @[@"DPoP", @"dpop", @"DPOP"])
    {
        json[MSID_OAUTH2_TOKEN_TYPE] = type;
        error = nil;
        restored = [[MSIDConfiguration alloc] initWithJSONDictionary:json error:&error];
        XCTAssertNil(restored);
        XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
        XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
    }
}

- (void)testResumeState_whenDPoPRequested_shouldPreserveConfirmationAndRejectMalformedState
{
    MSIDBrokerResponseHandler *handler = [MSIDBrokerResponseHandler new];
    NSDictionary *parameters = [self parametersForKey:@"Key-X"];
    MSIDAuthenticationScheme *scheme = [handler authSchemeFromResumeState:parameters];
    XCTAssertEqual(scheme.authScheme, MSIDAuthSchemeDPoP);
    XCTAssertEqualObjects(scheme.schemeParameters, parameters);
    NSMutableDictionary *invalidState = [parameters mutableCopy];
    invalidState[MSID_OAUTH2_REQUEST_CONFIRMATION] = @"W10";
    XCTAssertNil([handler authSchemeFromResumeState:invalidState]);
    for (id tokenType in @[@1, NSNull.null, @[], @{}])
    {
        invalidState = [parameters mutableCopy];
        invalidState[MSID_OAUTH2_TOKEN_TYPE] = tokenType;
        XCTAssertNil([handler authSchemeFromResumeState:invalidState]);
    }
    XCTAssertEqual([handler authSchemeFromResumeState:@{}].authScheme, MSIDAuthSchemeBearer);
}

- (void)testResponseValidation_whenCallerKeyProofRequired_shouldReturnUnsupportedAndPreserveDiagnostics
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    for (NSString *protocolError in @[@"use_dpop_nonce", @"invalid_dpop_proof"])
    {
        NSError *challenge = [NSError errorWithDomain:MSIDOAuthErrorDomain
                                                 code:MSIDErrorServerInvalidRequest
                                             userInfo:@{MSIDOAuthErrorKey: protocolError,
                                                        MSIDHTTPHeadersKey: @{@"DPoP-Nonce": @"synthetic-test-nonce"}}];
        MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
        factory.verificationError = challenge;
        MSIDTokenResponse *response = [MSIDTokenResponse new];
        response.clientData = @"synthetic-service-diagnostics";
        NSError *error = nil;
        MSIDTokenResult *result = [[MSIDTokenResponseValidator new] validateTokenResponse:response
                                                                            oauthFactory:factory
                                                                           configuration:self.configuration
                                                                          requestAccount:nil
                                                                           correlationID:[NSUUID UUID]
                                                                                   error:&error];
        XCTAssertNil(result);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], protocolError);
        XCTAssertEqualObjects(error.userInfo[NSUnderlyingErrorKey], challenge);
        XCTAssertEqualObjects(error.userInfo[MSIDHTTPHeadersKey], challenge.userInfo[MSIDHTTPHeadersKey]);
        XCTAssertEqualObjects(error.userInfo[MSID_CLIENT_DATA_RESPONSE], response.clientData);
    }
}

- (void)testResponseValidation_whenIssuerRequiresCallerProof_shouldTerminateOnlyDPoP
{
    for (NSNumber *dpop in @[@YES, @NO])
    {
        self.configuration.authScheme = dpop.boolValue ? [self schemeForKey:@"Key-X"] : [MSIDAuthenticationScheme new];
        for (NSString *protocolError in @[@"use_dpop_nonce", @"invalid_dpop_proof"])
        {
            MSIDAADV2TokenResponse *response = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:@{
                @"error": protocolError, @"error_description": @"Synthetic unsupported proof profile."
            } error:nil];
            NSError *error = nil;
            MSIDTokenResult *result = [[MSIDTokenResponseValidator new] validateTokenResponse:response
                                                                                oauthFactory:[MSIDAADV2Oauth2Factory new]
                                                                               configuration:self.configuration
                                                                              requestAccount:nil
                                                                               correlationID:[NSUUID UUID]
                                                                                       error:&error];
            XCTAssertNil(result);
            XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], protocolError);
            if (dpop.boolValue)
            {
                XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
                XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
                XCTAssertNotNil(error.userInfo[NSUnderlyingErrorKey]);
            }
            else
            {
                XCTAssertEqualObjects(error.domain, MSIDOAuthErrorDomain);
                XCTAssertNotEqual(error.code, MSIDErrorUnsupportedFunctionality);
            }
        }
    }
}

- (void)testResponseValidation_whenProofErrorIsWrapped_shouldPreserveCompleteDiagnosticProjection
{
    [self enableDPoP];
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    for (NSString *protocolError in @[MSID_OAUTH2_ERROR_USE_DPOP_NONCE, MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF])
    {
        NSError *challenge = [NSError errorWithDomain:MSIDOAuthErrorDomain
                                                 code:MSIDErrorServerInvalidRequest
                                             userInfo:@{MSIDOAuthErrorKey: protocolError,
                                                        MSIDHTTPHeadersKey: @{@"DPoP-Nonce": @"synthetic-nonce"},
                                                        @"diagnostic": @{@"trace": @"synthetic-trace"}}];
        MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
        factory.verificationError = challenge;
        MSIDTokenResponse *response = [MSIDTokenResponse new];
        response.clientData = @"synthetic-client-data";
        NSUUID *correlationId = NSUUID.UUID;
        NSMutableDictionary *expectedInfo = [challenge.userInfo mutableCopy];
        expectedInfo[MSID_CLIENT_DATA_RESPONSE] = response.clientData;
        NSError *expected = MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality,
                                             @"Caller-key DPoP token-endpoint proofs are not supported.",
                                             protocolError, nil, challenge, correlationId, expectedInfo, NO);
        NSError *error = nil;
        XCTAssertNil([[MSIDTokenResponseValidator new] validateTokenResponse:response
                                                                oauthFactory:factory
                                                               configuration:self.configuration
                                                              requestAccount:nil
                                                               correlationID:correlationId
                                                                       error:&error]);
        XCTAssertEqualObjects(error.domain, expected.domain);
        XCTAssertEqual(error.code, expected.code);
        XCTAssertEqualObjects(error.userInfo, expected.userInfo);
        XCTAssertEqual(error.userInfo[NSUnderlyingErrorKey], challenge);
    }
}

- (void)testResponseValidation_whenTypeMissingOrBindingDiffers_shouldRejectBeforeFactory
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    MSIDTokenResponseValidator *validator = [MSIDTokenResponseValidator new];
    for (NSString *type in @[@"", @"Bearer", @"Pop", @"DPoP"])
    {
        MSIDTokenResponse *response = [MSIDTokenResponse new];
        response.tokenType = type;
        response.requestConf = [type isEqualToString:@"DPoP"] ? @"Key-Y" : @"Key-X";
        NSError *error = nil;
        MSIDTokenResult *result = [validator createTokenResultFromResponse:response
                                                             oauthFactory:[MSIDOauth2Factory new]
                                                            configuration:self.configuration
                                                           requestAccount:nil
                                                            correlationID:[NSUUID UUID]
                                                                    error:&error];
        XCTAssertNil(result);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
    }
}

- (void)testResponseValidation_whenDPoPTypeMatchesAndConfirmationIsOptional_shouldPreserveOpaqueToken
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:self.configuration.authScheme];
    for (id confirmation in @[@"Key-X", NSNull.null])
    {
        MSIDTokenResponse *response = [MSIDTokenResponse new];
        response.tokenType = @"dpop";
        response.requestConf = confirmation == NSNull.null ? nil : confirmation;
        NSError *error = nil;
        MSIDTokenResult *result = [[MSIDTokenResponseValidator new] createTokenResultFromResponse:response
                                                                                  oauthFactory:factory
                                                                                 configuration:self.configuration
                                                                                requestAccount:self.account
                                                                                 correlationID:[NSUUID UUID]
                                                                                         error:&error];
        XCTAssertNotNil(result);
        XCTAssertNil(error);
        XCTAssertEqual(result.accessToken, factory.tokenToReturn);
        XCTAssertEqualObjects(result.accessToken.accessToken, @"synthetic-access-token");
        XCTAssertEqualObjects(result.accessToken.kid, @"Key-X");
    }
}

- (void)testMatching_whenTypeOrKeyDiffers_shouldRejectToken
{
    MSIDAuthenticationScheme *scheme = [self schemeForKey:@"Key-X"];
    MSIDAccessToken *token = [self tokenForScheme:scheme];
    XCTAssertTrue([scheme matchAccessTokenKeyThumbprint:token]);
    token.tokenType = @"dPoP";
    XCTAssertTrue([scheme matchAccessTokenKeyThumbprint:token]);
    token.kid = @"key-x";
    XCTAssertFalse([scheme matchAccessTokenKeyThumbprint:token]);
    token.kid = @"Key-X";
    token.tokenType = @"Pop";
    XCTAssertFalse([scheme matchAccessTokenKeyThumbprint:token]);
}

- (void)testResponseValidation_whenJSONConfirmationIsMalformed_shouldRejectBeforeCacheWrite
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.msidConfiguration = self.configuration;
    parameters.correlationId = [NSUUID UUID];
    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:self.configuration.authScheme];

    for (Class responseClass in @[MSIDTokenResponse.class, MSIDAADV2TokenResponse.class])
    {
        for (id confirmation in @[@42, @{@"kid": @"Key-X"}, @[@"Key-X"], NSNull.null,
                                   @"", @" \t", @"key-x", @"Key-Y"])
        {
            NSDictionary *json = @{MSID_OAUTH2_ACCESS_TOKEN: @"synthetic-access-token",
                                   MSID_OAUTH2_TOKEN_TYPE: @"dPoP",
                                   MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation};
            NSError *parseError = nil;
            MSIDTokenResponse *response = [[responseClass alloc] initWithJSONDictionary:json error:&parseError];
            XCTAssertNotNil(response);
            XCTAssertNil(parseError);
            NSError *error = nil;

            MSIDTokenResult *result = [[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:response
                                                                                      oauthFactory:factory
                                                                                        tokenCache:self.cache
                                                                              accountMetadataCache:nil
                                                                                 requestParameters:parameters
                                                                                  saveSSOStateOnly:NO
                                                                                             error:&error];

            XCTAssertNil(result, @"%@ must reject supplied confirmation %@", responseClass, confirmation);
            XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
            XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
            XCTAssertEqual(self.dataSource.saveCount, 0U);
            XCTAssertEqual(self.dataSource.removeCount, 0U);
            XCTAssertEqual([self.cache allTokensWithContext:nil error:nil].count, 0U);
        }
    }
}

- (void)testResponseValidation_whenJSONConfirmationIsOmittedOrMatching_shouldCacheOpaqueToken
{
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.msidConfiguration = self.configuration;
    parameters.correlationId = [NSUUID UUID];
    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:self.configuration.authScheme];
    factory.tokenToReturn.tokenType = @"dPoP";

    for (Class responseClass in @[MSIDTokenResponse.class, MSIDAADV2TokenResponse.class])
    {
        for (NSDictionary *confirmation in @[@{}, @{MSID_OAUTH2_REQUEST_CONFIRMATION: @"Key-X"}])
        {
            [self.dataSource reset];
            NSUInteger savesBefore = self.dataSource.saveCount;
            NSMutableDictionary *json = [@{MSID_OAUTH2_ACCESS_TOKEN: @"synthetic-access-token",
                                           MSID_OAUTH2_TOKEN_TYPE: @"dPoP"} mutableCopy];
            [json addEntriesFromDictionary:confirmation];
            NSError *parseError = nil;
            MSIDTokenResponse *response = [[responseClass alloc] initWithJSONDictionary:json error:&parseError];
            XCTAssertNotNil(response);
            XCTAssertNil(parseError);
            NSError *error = nil;

            MSIDTokenResult *result = [[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:response
                                                                                      oauthFactory:factory
                                                                                        tokenCache:self.cache
                                                                              accountMetadataCache:nil
                                                                                 requestParameters:parameters
                                                                                  saveSSOStateOnly:NO
                                                                                             error:&error];

            XCTAssertNotNil(result);
            XCTAssertNil(error);
            XCTAssertEqual(self.dataSource.saveCount, savesBefore + 1);
            MSIDAccessToken *restored = [self.cache getAccessTokenForAccount:self.account
                                                             configuration:self.configuration
                                                                   context:nil
                                                                     error:&error];
            XCTAssertNotNil(restored);
            XCTAssertNil(error);
            XCTAssertEqualObjects(restored.accessToken, response.accessToken);
            XCTAssertEqualObjects(restored.kid, @"Key-X");
            XCTAssertEqual([self.cache allTokensWithContext:nil error:nil].count, 1U);
        }
    }
}

- (void)testCredentialCache_whenGeneratedKeyIsNil_shouldRejectWithoutCallingDataSource
{
    MSIDCredentialCacheItem *credential = [MSIDDPoPTestUnkeyedCredential new];
    credential.credentialType = MSIDRefreshTokenType;
    NSError *saveError = nil;
    XCTAssertFalse([self.cache.accountCredentialCache saveCredential:credential context:nil error:&saveError]);
    XCTAssertEqualObjects(saveError.domain, MSIDErrorDomain);
    XCTAssertEqual(saveError.code, MSIDErrorInvalidInternalParameter);
    XCTAssertEqual(self.dataSource.saveCount, 0U);

    NSError *removeError = nil;
    XCTAssertFalse([self.cache.accountCredentialCache removeCredential:credential context:nil error:&removeError]);
    XCTAssertEqualObjects(removeError.domain, MSIDErrorDomain);
    XCTAssertEqual(removeError.code, MSIDErrorInvalidInternalParameter);
    XCTAssertEqual(self.dataSource.removeCount, 0U);
    XCTAssertNil([self.dataSource wipeInfo:nil error:nil]);
}

- (void)testCredentialCache_whenRemovingBrokerCredential_shouldPreserveAppKeyOnlyOnRemoval
{
    MSIDCredentialCacheItem *credential = [self tokenForScheme:[self schemeForKey:@"Key-X"]].tokenCacheItem;
    credential.appKey = @"synthetic-broker-app-key";
    credential.applicationIdentifier = @"app.bundle.id";
    credential.requestedClaims = @"synthetic-claims";
    MSIDCacheKey *brokerKey = credential.generateCacheKey;
    brokerKey.appKey = credential.appKey;
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    NSError *error = nil;
    XCTAssertTrue([self.dataSource saveToken:credential key:brokerKey serializer:serializer context:nil error:&error]);
    XCTAssertNil(error);

    XCTAssertTrue([self.cache.accountCredentialCache saveCredential:credential context:nil error:&error]);
    XCTAssertNil(error);
    MSIDCacheKey *savedKey = self.dataSource.savedKey;
    XCTAssertNil(savedKey.appKey);
    XCTAssertNotEqualObjects(savedKey.service, brokerKey.service);
    XCTAssertTrue([self.cache.accountCredentialCache removeCredential:credential context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertEqualObjects(self.dataSource.removedKey.appKey, credential.appKey);
    XCTAssertEqualObjects(self.dataSource.removedKey.service, brokerKey.service);
    XCTAssertNil([self.dataSource tokenWithKey:brokerKey serializer:serializer context:nil error:&error]);
    XCTAssertNotNil([self.dataSource tokenWithKey:savedKey serializer:serializer context:nil error:&error]);
    XCTAssertNil(error);
}

- (void)testCache_whenKeysDiffer_shouldPreserveBothAcrossReopenAndRemoval
{
    MSIDAuthenticationScheme *firstScheme = [self schemeForKey:@"Key-X"];
    MSIDAuthenticationScheme *secondScheme = [self schemeForKey:@"key-x"];
    MSIDAccessToken *first = [self tokenForScheme:firstScheme];
    MSIDAccessToken *second = [self tokenForScheme:secondScheme];
    XCTAssertTrue([self.cache saveToken:first context:nil error:nil]);
    XCTAssertTrue([self.cache saveToken:second context:nil error:nil]);

    self.cache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:self.dataSource otherCacheAccessors:nil];
    self.configuration.authScheme = firstScheme;
    MSIDAccessToken *restoredFirst = [self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil];
    XCTAssertEqualObjects(restoredFirst.kid, first.kid);
    self.configuration.authScheme = secondScheme;
    MSIDAccessToken *restoredSecond = [self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil];
    XCTAssertEqualObjects(restoredSecond.kid, second.kid);
    XCTAssertTrue([self.cache removeToken:restoredFirst context:nil error:nil]);
    XCTAssertNotNil([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil]);
    self.configuration.authScheme = firstScheme;
    XCTAssertNil([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil]);
}

- (void)testAccounts_whenOnlyDPoPAndIDTokensSupportAccounts_shouldEnumerateAndClearOnlyTheSelectedAccount
{
    MSIDAADV2Oauth2Factory *factory = [MSIDAADV2Oauth2Factory new];
    NSArray<NSString *> *accountIds = @[@"test-account", @"sibling-account"];
    NSMutableSet<NSString *> *expectedHomeAccountIds = [NSMutableSet new];
    for (NSString *uid in accountIds)
    {
        NSString *username = [uid stringByAppendingString:@"@contoso.com"];
        NSString *tenantId = self.configuration.authority.realm;
        MSIDConfiguration *configuration = [self.configuration copy];
        configuration.authScheme = [self schemeForKey:uid];
        NSDictionary *json = @{
            MSID_OAUTH2_ACCESS_TOKEN: [uid stringByAppendingString:@"-raw-access-token"],
            MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
            MSID_OAUTH2_REQUEST_CONFIRMATION: uid,
            MSID_OAUTH2_SCOPE: self.configuration.target,
            MSID_OAUTH2_EXPIRES_IN: @"3600",
            MSID_OAUTH2_CLIENT_INFO: [@{@"uid": uid, @"utid": tenantId} msidBase64UrlJson],
            MSID_OAUTH2_ID_TOKEN: [MSIDTestIdTokenUtil idTokenWithPreferredUsername:username
                                                                          subject:uid
                                                                        givenName:@"Test"
                                                                       familyName:@"User"
                                                                             name:uid
                                                                          version:@"2.0"
                                                                              tid:tenantId]
        };
        NSError *error = nil;
        MSIDTokenResponse *response = [factory tokenResponseFromJSON:json context:nil error:&error];
        XCTAssertNotNil(response);
        XCTAssertNil(error);
        XCTAssertTrue([self.cache saveTokensWithConfiguration:configuration response:response factory:factory context:nil error:&error]);
        XCTAssertNil(error);
        [expectedHomeAccountIds addObject:[NSString stringWithFormat:@"%@.%@", uid, tenantId]];
    }

    MSIDDefaultTokenCacheAccessor *reopened = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:self.dataSource otherCacheAccessors:nil];
    NSError *error = nil;
    NSArray<MSIDAccount *> *accounts = [reopened accountsWithAuthority:self.configuration.authority
                                                             clientId:self.configuration.clientId
                                                             familyId:nil
                                                    accountIdentifier:nil
                                                 accountMetadataCache:nil
                                                 signedInAccountsOnly:NO
                                                              context:nil
                                                                error:&error];
    XCTAssertNotNil(accounts);
    XCTAssertNil(error);
    NSMutableSet<NSString *> *actualHomeAccountIds = [NSMutableSet new];
    for (MSIDAccount *account in accounts)
    {
        [actualHomeAccountIds addObject:account.accountIdentifier.homeAccountId];
        XCTAssertNotNil(account.idTokenClaims);
        MSIDConfiguration *configuration = [self.configuration copy];
        configuration.authScheme = [self schemeForKey:account.accountIdentifier.uid];
        MSIDAccessToken *token = [reopened getAccessTokenForAccount:account.accountIdentifier configuration:configuration context:nil error:&error];
        XCTAssertNotNil(token);
        XCTAssertNil(error);
        XCTAssertEqual(token.credentialType, MSIDAccessTokenDPoPType);
        XCTAssertEqualObjects(token.tokenType, MSID_OAUTH2_DPOP);
        XCTAssertEqualObjects(token.kid, account.accountIdentifier.uid);
        XCTAssertNil([reopened getRefreshTokenWithAccount:account.accountIdentifier familyId:nil configuration:self.configuration context:nil error:&error]);
        XCTAssertNil(error);
    }
    XCTAssertEqualObjects(actualHomeAccountIds, expectedHomeAccountIds);
    XCTAssertTrue([reopened clearCacheForAccount:self.account
                                       authority:self.configuration.authority
                                        clientId:self.configuration.clientId
                                        familyId:nil
                                   clearAccounts:YES
                                         context:nil
                                           error:&error]);
    XCTAssertNil(error);
    accounts = [reopened accountsWithAuthority:self.configuration.authority
                                      clientId:self.configuration.clientId
                                      familyId:nil
                             accountIdentifier:nil
                          accountMetadataCache:nil
                          signedInAccountsOnly:NO
                                       context:nil
                                         error:&error];
    XCTAssertNotNil(accounts);
    XCTAssertNil(error);
    XCTAssertEqual(accounts.count, 1U);
    MSIDAccount *sibling = accounts.firstObject;
    XCTAssertEqualObjects(sibling.accountIdentifier.homeAccountId, @"sibling-account.test-tenant");
    self.configuration.authScheme = [self schemeForKey:@"test-account"];
    XCTAssertNil([reopened getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertNil([reopened getIDTokenForAccount:self.account configuration:self.configuration idTokenType:MSIDIDTokenType context:nil error:&error]);
    XCTAssertNil(error);
    self.configuration.authScheme = [self schemeForKey:@"sibling-account"];
    MSIDAccessToken *token = [reopened getAccessTokenForAccount:sibling.accountIdentifier configuration:self.configuration context:nil error:&error];
    XCTAssertNotNil(token);
    XCTAssertNil(error);
    XCTAssertEqualObjects(token.accessToken, @"sibling-account-raw-access-token");
    XCTAssertEqualObjects(token.kid, @"sibling-account");
    XCTAssertNotNil(sibling.idTokenClaims);
}

- (void)testCache_whenScopesOverlap_shouldReplaceOnlyMatchingKey
{
    MSIDAuthenticationScheme *firstScheme = [self schemeForKey:@"Key-X"];
    MSIDAuthenticationScheme *secondScheme = [self schemeForKey:@"Key-Y"];
    XCTAssertTrue([self.cache saveToken:[self tokenForScheme:firstScheme] context:nil error:nil]);
    XCTAssertTrue([self.cache saveToken:[self tokenForScheme:secondScheme] context:nil error:nil]);

    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:firstScheme];
    factory.tokenToReturn.scopes = [NSOrderedSet orderedSetWithObject:@"scope.one"];
    factory.tokenToReturn.accessToken = @"replacement-access-token";
    self.configuration.authScheme = firstScheme;
    XCTAssertTrue([self.cache saveAccessTokenWithConfiguration:self.configuration response:nil factory:factory context:nil error:nil]);
    MSIDAccessToken *replacement = [self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil];
    XCTAssertEqualObjects(replacement.accessToken, factory.tokenToReturn.accessToken);
    self.configuration.authScheme = secondScheme;
    MSIDAccessToken *second = [self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil];
    XCTAssertEqualObjects(second.kid, @"Key-Y");
}

- (MSIDAADV2TokenResponse *)cacheResponseForAccount:(MSIDAccountIdentifier *)account
                                            scope:(NSString *)scope
                                              raw:(NSString *)raw
                                        expiresIn:(NSTimeInterval)expiresIn
{
    return [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:@{
        @"access_token": raw, @"token_type": @"DPoP", @"scope": scope,
        @"expires_on": [NSString stringWithFormat:@"%.0f", NSDate.date.timeIntervalSince1970 + expiresIn],
        @"client_info": [@{@"uid": account.uid, @"utid": account.utid} msidBase64UrlJson]
    } error:nil];
}

- (void)saveValidatedCacheResponse:(MSIDAADV2TokenResponse *)response configuration:(MSIDConfiguration *)configuration
{
    MSIDAADV2Oauth2Factory *factory = [MSIDAADV2Oauth2Factory new];
    response.idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:@"cache@example.invalid"
                                                              subject:@"cache-user" givenName:@"Cache" familyName:@"Test"
                                                                 name:@"Cache Test" version:@"2.0" tid:configuration.authority.realm];
    NSError *error = nil;
    XCTAssertNotNil([[MSIDTokenResponseValidator new] validateTokenResponse:response oauthFactory:factory
                                                              configuration:configuration requestAccount:self.account correlationID:NSUUID.UUID error:&error]);
    XCTAssertNil(error);
    XCTAssertTrue([self.cache saveTokensWithConfiguration:configuration response:response factory:factory context:nil error:&error]);
    XCTAssertNil(error);
}

- (void)testCache_whenSameDPoPKeyHasDisjointScopes_shouldReplaceOnlyIntersectingScopes
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self.dataSource reset];
        MSIDConfiguration *one = [self.configuration copy];
        one.authScheme = [self schemeForKey:@"Key-X"];
        MSIDConfiguration *two = [[MSIDConfiguration alloc] initWithAuthority:one.authority redirectUri:one.redirectUri
                                                                    clientId:one.clientId target:@"scope.two"];
        two.authScheme = one.authScheme;
        MSIDConfiguration *sibling = [one copy];
        sibling.authScheme = [self schemeForKey:@"Key-Y"];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:one.target raw:@"one" expiresIn:3600] configuration:one];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:two.target raw:@"two" expiresIn:3600] configuration:two];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:sibling.target raw:@"sibling" expiresIn:3600] configuration:sibling];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:one.target raw:@"replacement" expiresIn:3600] configuration:one];
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:one context:nil error:nil].accessToken, @"replacement");
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:two context:nil error:nil].accessToken, @"two");
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:sibling context:nil error:nil].accessToken, @"sibling");
    }
}

- (void)testCache_whenSameDPoPKeyUsesTwoRealms_shouldKeepLookupReplacementAndRemovalTenantScoped
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self.dataSource reset];
        MSIDConfiguration *first = [self.configuration copy];
        first.authScheme = [self schemeForKey:@"Key-X"];
        MSIDConfiguration *second = [first copy];
        second.authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/other-tenant"]
                                                     rawTenant:nil context:nil error:nil];
        MSIDConfiguration *sibling = [first copy];
        sibling.authScheme = [self schemeForKey:@"Key-Y"];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:first.target raw:@"tenant-one" expiresIn:3600] configuration:first];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:second.target raw:@"tenant-two" expiresIn:3600] configuration:second];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:sibling.target raw:@"sibling" expiresIn:3600] configuration:sibling];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:first.target raw:@"replacement" expiresIn:3600] configuration:first];
        MSIDAccessToken *replacement = [self.cache getAccessTokenForAccount:self.account configuration:first context:nil error:nil];
        XCTAssertEqualObjects(replacement.accessToken, @"replacement");
        MSIDAccessToken *otherRealm = [self.cache getAccessTokenForAccount:self.account configuration:second context:nil error:nil];
        XCTAssertEqualObjects(otherRealm.accessToken, @"tenant-two");
        XCTAssertEqualObjects(otherRealm.realm, @"other-tenant");
        XCTAssertEqualObjects(replacement.realm, @"test-tenant");
        XCTAssertEqualObjects(otherRealm.accountIdentifier.homeAccountId, replacement.accountIdentifier.homeAccountId);
        XCTAssertTrue([self.cache removeToken:replacement context:nil error:nil]);
        XCTAssertNil([self.cache getAccessTokenForAccount:self.account configuration:first context:nil error:nil]);
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:second context:nil error:nil].accessToken, @"tenant-two");
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:sibling context:nil error:nil].accessToken, @"sibling");
    }
}

- (void)testCache_whenDPoPExpires_shouldNotServeOrDeleteUnexpiredSiblingOrOtherTenant
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self.dataSource reset];
        MSIDConfiguration *expired = [self.configuration copy];
        expired.authScheme = [self schemeForKey:@"Key-X"];
        MSIDConfiguration *sibling = [expired copy];
        sibling.authScheme = [self schemeForKey:@"Key-Y"];
        MSIDConfiguration *otherTenant = [expired copy];
        otherTenant.authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/other-tenant"]
                                                          rawTenant:nil context:nil error:nil];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:expired.target raw:@"expired" expiresIn:-3600] configuration:expired];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:sibling.target raw:@"unexpired-sibling" expiresIn:3600] configuration:sibling];
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:otherTenant.target raw:@"other-tenant" expiresIn:3600] configuration:otherTenant];
        MSIDRefreshToken *refreshToken = [MSIDRefreshToken new];
        refreshToken.environment = expired.authority.environment;
        refreshToken.clientId = expired.clientId;
        refreshToken.accountIdentifier = self.account;
        refreshToken.refreshToken = @"surviving-refresh-token";
        XCTAssertTrue([self.cache saveToken:refreshToken context:nil error:nil]);
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.authScheme = expired.authScheme;
        parameters.accountIdentifier = self.account;
        parameters.tokenExpirationBuffer = 300;
        for (NSNumber *useSibling in @[@NO, @YES])
        {
            parameters.authScheme = useSibling.boolValue ? sibling.authScheme : expired.authScheme;
            MSIDDefaultSilentTokenRequest *request = [[MSIDDefaultSilentTokenRequest alloc] initWithRequestParameters:parameters
                forceRefresh:NO oauthFactory:[MSIDAADV2Oauth2Factory new] tokenResponseValidator:[MSIDTokenResponseValidator new]
                tokenCache:self.cache accountMetadataCache:[[MSIDAccountMetadataCacheAccessor alloc] initWithDataSource:self.dataSource]];
            request.skipLocalRt = YES;
            __block NSUInteger completions = 0;
            [request executeRequestImpl:^(MSIDTokenResult *result, NSError *error)
            {
                completions++;
                XCTAssertNil(error);
                if (useSibling.boolValue)
                {
                    XCTAssertEqualObjects(result.accessToken.accessToken, @"unexpired-sibling");
                    XCTAssertEqualObjects(result.accessToken.kid, @"Key-Y");
                }
                else
                {
                    XCTAssertNil(result);
                }
            }];
            XCTAssertEqual(completions, 1U);
        }
        // Re-seed the expired item so the explicit deletion API is exercised independently.
        [self saveValidatedCacheResponse:[self cacheResponseForAccount:self.account scope:expired.target raw:@"expired" expiresIn:-3600] configuration:expired];
        MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
        query.homeAccountId = self.account.homeAccountId;
        query.environment = expired.authority.environment;
        query.realm = expired.authority.realm;
        query.clientId = expired.clientId;
        query.credentialType = MSIDAccessTokenDPoPType;
        query.tokenType = @"DPoP";
        query.kid = @"Key-X";
        XCTAssertTrue([self.cache.accountCredentialCache removeExpiredAccessTokensCredentialsWithQuery:query context:nil error:nil]);
        XCTAssertNil([self.cache getAccessTokenForAccount:self.account configuration:expired context:nil error:nil]);
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:sibling context:nil error:nil].accessToken, @"unexpired-sibling");
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:otherTenant context:nil error:nil].accessToken, @"other-tenant");
        XCTAssertEqualObjects([self.cache getRefreshTokenWithAccount:self.account familyId:nil configuration:expired context:nil error:nil].refreshToken, @"surviving-refresh-token");
    }
}

- (void)testCache_whenOpaqueKeyContainsDelimiters_shouldNotCollideWithScopeAddress
{
    MSIDAuthenticationScheme *firstScheme = [self schemeForKey:@"key-a-dpop|Key-B"];
    MSIDAuthenticationScheme *secondScheme = [self schemeForKey:@"Key-B"];
    MSIDAccessToken *first = [self tokenForScheme:firstScheme];
    first.scopes = [NSOrderedSet orderedSetWithObject:@"scope.one"];
    MSIDAccessToken *second = [self tokenForScheme:secondScheme];
    second.scopes = [NSOrderedSet orderedSetWithObject:@"scope.one-dpop|key-a"];
    XCTAssertTrue([self.cache saveToken:first context:nil error:nil]);
    XCTAssertTrue([self.cache saveToken:second context:nil error:nil]);
    self.configuration.authScheme = firstScheme;
    XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil].kid, first.kid);
    MSIDConfiguration *secondConfiguration = [[MSIDConfiguration alloc] initWithAuthority:self.configuration.authority
                                                                            redirectUri:self.configuration.redirectUri
                                                                               clientId:self.configuration.clientId
                                                                                 target:@"scope.one-dpop|key-a"];
    secondConfiguration.authScheme = secondScheme;
    XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:secondConfiguration context:nil error:nil].kid, second.kid);
}

- (void)testCache_whenLegacyPoPQueries_shouldNotReadOrEvictDPoP
{
    MSIDAuthenticationScheme *scheme = [self schemeForKey:@"Key-X"];
    XCTAssertTrue([self.cache saveToken:[self tokenForScheme:scheme] context:nil error:nil]);
    MSIDDefaultCredentialCacheQuery *legacyQuery = [MSIDDefaultCredentialCacheQuery new];
    legacyQuery.homeAccountId = self.account.homeAccountId;
    legacyQuery.environment = self.configuration.authority.environment;
    legacyQuery.clientId = self.configuration.clientId;
    legacyQuery.realm = self.configuration.authority.realm;
    legacyQuery.target = @"scope.one";
    legacyQuery.targetMatchingOptions = MSIDIntersect;
    legacyQuery.credentialType = MSIDAccessTokenWithAuthSchemeType;
    legacyQuery.tokenType = @"Pop";
    XCTAssertEqual([self.cache.accountCredentialCache getCredentialsWithQuery:legacyQuery context:nil error:nil].count, 0);
    XCTAssertTrue([self.cache.accountCredentialCache removeCredentialsWithQuery:legacyQuery context:nil error:nil]);
    self.configuration.authScheme = scheme;
    XCTAssertNotNil([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil]);
}

- (void)testCacheRestoration_whenDPoPCategoryHasWrongTypeOrKey_shouldReject
{
    MSIDAccessToken *token = [self tokenForScheme:[self schemeForKey:@"Key-X"]];
    MSIDCredentialCacheItem *item = token.tokenCacheItem;
    XCTAssertNotNil([item tokenWithType:MSIDAccessTokenDPoPType]);
    item.tokenType = @"dPoP";
    XCTAssertNotNil([item tokenWithType:MSIDAccessTokenDPoPType]);
    XCTAssertNil([item tokenWithType:MSIDAccessTokenWithAuthSchemeType]);

    for (NSString *type in @[MSID_OAUTH2_POP, @"Bearer"])
    {
        item.tokenType = type;
        XCTAssertNil([item tokenWithType:MSIDAccessTokenDPoPType]);
    }

    item.tokenType = MSID_OAUTH2_DPOP;
    item.kid = @" \t";
    XCTAssertNil([item tokenWithType:MSIDAccessTokenDPoPType]);
}

- (void)testCache_whenDPoPCallerKeyChanges_shouldReuseRefreshTokenWithoutRebindingIt
{
    MSIDRefreshToken *refreshToken = [MSIDRefreshToken new];
    refreshToken.environment = self.configuration.authority.environment;
    refreshToken.clientId = self.configuration.clientId;
    refreshToken.accountIdentifier = self.account;
    refreshToken.refreshToken = @"synthetic-refresh-token";
    NSError *error = nil;
    XCTAssertTrue([self.cache saveToken:refreshToken context:nil error:&error]);
    XCTAssertNil(error);

    for (NSString *key in @[@"Key-X", @"Key-Y"])
    {
        self.configuration.authScheme = [self schemeForKey:key];
        MSIDRefreshToken *restored = [self.cache getRefreshTokenWithAccount:self.account
                                                                  familyId:nil
                                                             configuration:self.configuration
                                                                   context:nil
                                                                     error:&error];

        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        XCTAssertEqualObjects(restored.refreshToken, refreshToken.refreshToken);
        XCTAssertEqualObjects(restored.tokenCacheItem.generateCacheKey, refreshToken.tokenCacheItem.generateCacheKey);
        XCTAssertNil(restored.tokenCacheItem.kid);
    }
}

- (void)testCache_whenDPoPTypeOrKeyIsInvalid_shouldRejectBeforePersistence
{
    for (NSDictionary *values in @[@{@"type": @"Bearer", @"kid": @"Key-X"},
                                   @{@"type": @"DPoP", @"kid": @" \t"}])
    {
        MSIDAccessToken *token = [self tokenForScheme:[self schemeForKey:@"Key-X"]];
        token.tokenType = values[@"type"];
        token.kid = values[@"kid"];
        NSError *error = nil;

        BOOL saved = [self.cache saveToken:token context:nil error:&error];

        XCTAssertFalse(saved);
        XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
        XCTAssertEqual([self.cache allTokensWithContext:nil error:nil].count, 0U);
    }
}

- (void)testInteractiveAuto_whenDPoPBrokerIsSelected_shouldSkipLocalRefreshAndCompleteOnce
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.xpcMode = MSIDXpcModeDisabled;
    parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                          testError:nil
                                                                              testWebMSAuthResponse:nil];
    NSError *error = nil;

    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                                       tokenRequestProvider:provider
                                                                                                      error:&error];

    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    XCTestExpectation *completion = [self expectationWithDescription:@"Broker-only automatic UI completes once"];
    completion.assertForOverFulfill = YES;
    __block NSUInteger completionCount = 0;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *acquireError)
    {
        completionCount++;
        XCTAssertNil(result);
        XCTAssertEqual(acquireError.code, MSIDErrorUnsupportedFunctionality);
        [completion fulfill];
    }];
    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertEqual(completionCount, 1U);
    XCTAssertTrue(provider.silentRequest.skipLocalRt);
    XCTAssertNil(s_dpopLocalController);
}

- (void)testSilentController_whenDPoPForcesLocalRefreshWithoutBroker_shouldRetainBrokerOnlyPolicy
{
    [self enableDPoP];
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.brokerDisabled = YES;
    parameters.xpcMode = MSIDXpcModeDisabled;
    parameters.allowUsingLocalCachedRtWhenSsoExtFailed = YES;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:[MSIDTokenResult new]
                                                                                          testError:nil
                                                                              testWebMSAuthResponse:nil];
    NSError *error = nil;

    id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                                         forceRefresh:YES
                                                                                          skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                                                 tokenRequestProvider:provider
                                                                                                error:&error];

    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    __block NSUInteger completionCount = 0;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *acquireError)
    {
        completionCount++;
        XCTAssertNil(result);
        XCTAssertEqual(acquireError.code, MSIDErrorInteractionRequired);
    }];
    XCTAssertEqual(completionCount, 1U);
    XCTAssertTrue(provider.silentRequest.skipLocalRt);
}

- (void)testInteractiveController_whenNoSupportedBrokerAvailable_shouldNotFallBackToDirectAcquisition
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self enableDPoP];
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.xpcMode = MSIDXpcModeDisabled;
        NSError *error = nil;

        id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                      tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                     error:&error];

        XCTAssertNil(controller);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertTrue(s_dpopFallbackWasNil);
        XCTAssertNil(s_dpopLocalController);
    }
#if TARGET_OS_IOS
    XCTAssertTrue(s_dpopBrokerControllerRequested);
    XCTAssertFalse(s_dpopSSOControllerRequested);
#else
    XCTAssertTrue(s_dpopSSOControllerRequested);
    XCTAssertFalse(s_dpopBrokerControllerRequested);
#endif
}

- (void)testInteractiveController_whenBrokerAvailable_shouldUseSupportedPlatformRouteWithoutDirectFallback
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [MSIDDPoPTestInteractiveParameters new];
    parameters.authScheme = [self schemeForKey:@"Key-X"];
#if TARGET_OS_OSX
    // Both broker transports are available, but local acquisition must remain excluded.
    parameters.xpcMode = MSIDXpcModeSSOExtBackup;
#else
    parameters.xpcMode = MSIDXpcModeDisabled;
#endif
    NSError *error = nil;
    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                  tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                 error:&error];
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
#if TARGET_OS_IOS
    XCTAssertTrue(s_dpopFallbackWasNil);
    XCTAssertTrue(s_dpopBrokerControllerRequested);
    XCTAssertFalse(s_dpopSSOControllerRequested);
#else
    XCTAssertFalse(s_dpopFallbackWasNil);
    XCTAssertTrue(s_dpopSSOControllerRequested);
    XCTAssertFalse(s_dpopBrokerControllerRequested);
    XCTAssertTrue(s_dpopXpcControllerRequested);
#endif
    XCTAssertNil(s_dpopLocalController);
}

- (void)testInteractiveController_whenBrokerOrRequestedTransportIsUnsupported_shouldRejectBeforeRouting
{
    [self enableDPoP];
#if TARGET_OS_OSX
    NSArray<NSNumber *> *brokerDisabledValues = @[@YES];
#else
    NSArray<NSNumber *> *brokerDisabledValues = @[@YES, @NO];
#endif
    for (NSNumber *brokerDisabled in brokerDisabledValues)
    {
        MSIDDPoPTestInteractiveParameters *parameters = [MSIDDPoPTestInteractiveParameters new];
        parameters.authScheme = [self schemeForKey:@"Key-X"];
        parameters.brokerDisabled = brokerDisabled.boolValue;
        parameters.xpcMode = brokerDisabled.boolValue ? MSIDXpcModeDisabled : MSIDXpcModePrimary;
        NSError *error = nil;
        id controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                               error:&error];
        XCTAssertNil(controller);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertFalse(s_dpopSSOControllerRequested);
        XCTAssertFalse(s_dpopBrokerControllerRequested);
    }
}

#if TARGET_OS_OSX
- (void)testInteractiveController_whenDPoPXpcIsSelected_shouldUseXpcWithoutFallback
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [MSIDDPoPTestInteractiveParameters new];
    parameters.authScheme = [self schemeForKey:@"Key-X"];
    parameters.xpcMode = MSIDXpcModePrimary;
    NSError *error = nil;
    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                  tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                 error:&error];
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    XCTAssertTrue(s_dpopXpcControllerRequested);
    XCTAssertFalse(s_dpopSSOControllerRequested);
    XCTAssertTrue(s_dpopFallbackWasNil);
    XCTAssertNil(s_dpopLocalController);
}
#else
- (void)testSilentController_whenDPoPXpcIsRequestedOnOtherPlatforms_shouldReject
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self enableDPoP];
        MSIDRequestParameters *parameters = [MSIDRequestParameters new];
        parameters.authScheme = [self schemeForKey:@"Key-X"];
        parameters.xpcMode = MSIDXpcModePrimary;
        NSError *error = nil;
        id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                                             forceRefresh:NO
                                                                                              skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                                                     tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                    error:&error];
        XCTAssertNil(controller);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
    }
}

- (void)testInteractiveAuto_whenDPoPXpcIsRequestedOnOtherPlatforms_shouldRejectBeforeRouting
{
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        [self enableDPoP];
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.xpcMode = MSIDXpcModePrimary;
        parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
        NSError *error = nil;
        id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                                           tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                          error:&error];
        XCTAssertNil(controller);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertNil(s_dpopLocalController);
        XCTAssertFalse(s_dpopBrokerControllerRequested);
        XCTAssertFalse(s_dpopSSOControllerRequested);
    }
}
#endif

#if TARGET_OS_OSX

- (MSIDDPoPBrokerRecoveryTestProvider *)recoveryProviderForParameters:(MSIDRequestParameters *)parameters
                                                          ssoError:(NSError *)error
{
    MSIDDPoPBrokerRecoveryTestProvider *provider = [[MSIDDPoPBrokerRecoveryTestProvider alloc] initWithTestResponse:nil
                                                                                                    testError:nil
                                                                                        testWebMSAuthResponse:nil];
    MSIDTokenResult *result = [MSIDTokenResult new];
    result.accessToken = [self tokenForScheme:parameters.authScheme];
    result.rawIdToken = @"synthetic-id-token";
    result.account = [MSIDAccount new];
    result.authority = parameters.authority;
    result.correlationId = parameters.correlationId;
    provider.brokerResult = result;
    provider.ssoError = error;
    return provider;
}

- (id<MSIDRequestControlling>)recoveryControllerForParameters:(MSIDInteractiveTokenRequestParameters *)parameters
                                                   provider:(MSIDDPoPBrokerRecoveryTestProvider *)provider
                                                     silent:(BOOL)silent
{
    [MSIDDIContainer.sharedInstance registerClass:MSIDXpcSilentTokenRequestController.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id { return MSIDDPoPRecoveryXpcSilentController.class; }];
    parameters.allowUsingLocalCachedRtWhenSsoExtFailed = YES;
    NSError *error = nil;
    id<MSIDRequestControlling> controller = nil;
    if (silent)
    {
        controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                    forceRefresh:NO
                                                                     skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                            tokenRequestProvider:provider
                                                                           error:&error];
    }
    else
    {
        controller = [MSIDDPoPBrokerRecoveryControllerFactory platformInteractiveController:parameters
                                                                     tokenRequestProvider:provider
                                                                                    error:&error];
    }
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    return controller;
}

- (void)testBrokerRecovery_whenSSOReturnsNotHandled_shouldRetryXpcWithSameDPoPBinding
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    s_dpopXpcControllerAvailable = YES;

    for (NSNumber *silent in @[@NO, @YES])
    {
        for (NSNumber *mode in @[@(MSIDXpcModeSSOExtCompanion), @(MSIDXpcModeSSOExtBackup)])
        {
            MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
            parameters.xpcMode = mode.unsignedIntegerValue;
            NSError *ssoError = [NSError errorWithDomain:ASAuthorizationErrorDomain
                                                  code:ASAuthorizationErrorNotHandled
                                              userInfo:nil];
            MSIDDPoPBrokerRecoveryTestProvider *provider = [self recoveryProviderForParameters:parameters ssoError:ssoError];
            id<MSIDRequestControlling> controller = [self recoveryControllerForParameters:parameters provider:provider silent:silent.boolValue];
            XCTestExpectation *completion = [self expectationWithDescription:@"SSO recovers through XPC with the same DPoP request"];
            completion.assertForOverFulfill = YES;
            __block NSUInteger completionCount = 0;
            [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
            {
                completionCount++;
                XCTAssertEqual(result, provider.brokerResult);
                XCTAssertNil(error);
                XCTAssertEqualObjects(result.accessToken.tokenType, MSID_OAUTH2_DPOP);
                XCTAssertTrue([parameters.authScheme matchAccessTokenKeyThumbprint:result.accessToken]);
                [completion fulfill];
            }];
            [self waitForExpectations:@[completion] timeout:1];
            XCTAssertEqual(completionCount, 1U);
            XCTAssertEqual(provider.ssoParameters, parameters);
            XCTAssertEqual(provider.xpcParameters, parameters);
            XCTAssertEqual(provider.xpcParameters.authScheme, parameters.authScheme);
            XCTAssertNil(s_dpopLocalController);
            if (silent.boolValue)
            {
                XCTAssertTrue(provider.silentRequest.skipLocalRt);
            }
        }
    }
}

- (void)testBrokerRecovery_whenDPoPValidationFails_shouldPreserveErrorWithoutXpc
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    s_dpopXpcControllerAvailable = YES;
    NSArray<NSError *> *errors = @[
        MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse, @"Synthetic binding mismatch.", nil, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorInvalidInternalParameter, @"Synthetic malformed confirmation.", nil, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Synthetic disabled admission.", @"dpop_disabled", nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Synthetic proof error.", MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Synthetic nonce challenge.", MSID_OAUTH2_ERROR_USE_DPOP_NONCE, nil, nil, nil, nil, NO)
    ];

    for (NSNumber *silent in @[@NO, @YES])
    {
        for (NSError *expected in errors)
        {
            MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
            parameters.xpcMode = MSIDXpcModeSSOExtBackup;
            MSIDDPoPBrokerRecoveryTestProvider *provider = [self recoveryProviderForParameters:parameters ssoError:expected];
            id<MSIDRequestControlling> controller = [self recoveryControllerForParameters:parameters provider:provider silent:silent.boolValue];
            XCTestExpectation *completion = [self expectationWithDescription:@"Terminal DPoP errors do not change broker transport"];
            completion.assertForOverFulfill = YES;
            __block NSUInteger completionCount = 0;
            [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
            {
                completionCount++;
                XCTAssertNil(result);
                XCTAssertEqual(error, expected);
                [completion fulfill];
            }];
            [self waitForExpectations:@[completion] timeout:1];
            XCTAssertEqual(completionCount, 1U);
            XCTAssertNil(provider.xpcParameters);
            XCTAssertNil(s_dpopLocalController);
        }
    }
}

- (void)testBrokerRecovery_whenInteractiveRequestIsCancelled_shouldNotInvokeXpc
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    s_dpopXpcControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.xpcMode = MSIDXpcModeSSOExtBackup;
    NSError *expected = [NSError errorWithDomain:ASAuthorizationErrorDomain code:ASAuthorizationErrorCanceled userInfo:nil];
    MSIDDPoPBrokerRecoveryTestProvider *provider = [self recoveryProviderForParameters:parameters ssoError:expected];
    id<MSIDRequestControlling> controller = [self recoveryControllerForParameters:parameters provider:provider silent:NO];
    XCTestExpectation *completion = [self expectationWithDescription:@"Interactive cancellation does not start another broker"];
    completion.assertForOverFulfill = YES;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
    {
        XCTAssertNil(result);
        XCTAssertEqual(error, expected);
        [completion fulfill];
    }];
    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertNil(provider.xpcParameters);
    XCTAssertNil(s_dpopLocalController);
}

- (void)testBrokerRecovery_whenXpcIsUnavailable_shouldNotFallBackToLocalAcquisition
{
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    s_dpopXpcControllerAvailable = NO;
    NSError *expected = [NSError errorWithDomain:ASAuthorizationErrorDomain code:ASAuthorizationErrorNotHandled userInfo:nil];

    for (NSNumber *silent in @[@NO, @YES])
    {
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.xpcMode = MSIDXpcModeSSOExtBackup;
        MSIDDPoPBrokerRecoveryTestProvider *provider = [self recoveryProviderForParameters:parameters ssoError:expected];
        id<MSIDRequestControlling> controller = [self recoveryControllerForParameters:parameters provider:provider silent:silent.boolValue];
        XCTestExpectation *completion = [self expectationWithDescription:@"No local acquisition after broker failure"];
        completion.assertForOverFulfill = YES;
        [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
        {
            XCTAssertNil(result);
            XCTAssertEqual(error, expected);
            [completion fulfill];
        }];
        [self waitForExpectations:@[completion] timeout:1];
        XCTAssertNil(provider.xpcParameters);
        XCTAssertNil(s_dpopLocalController);
        if (silent.boolValue)
        {
            XCTAssertTrue(provider.silentRequest.skipLocalRt);
        }
    }
}

- (void)testBrokerRecovery_whenSsoIsUnavailable_shouldUseXpcDirectlyForDPoP
{
    [self enableDPoP];
    s_dpopControllerAvailable = NO;
    s_dpopXpcControllerAvailable = YES;

    for (NSNumber *silent in @[@NO, @YES])
    {
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.xpcMode = MSIDXpcModeSSOExtBackup;
        MSIDDPoPBrokerRecoveryTestProvider *provider = [self recoveryProviderForParameters:parameters ssoError:nil];
        id<MSIDRequestControlling> controller = [self recoveryControllerForParameters:parameters provider:provider silent:silent.boolValue];
        XCTestExpectation *completion = [self expectationWithDescription:@"XPC handles DPoP without an SSO extension"];
        completion.assertForOverFulfill = YES;
        [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
        {
            XCTAssertEqual(result, provider.brokerResult);
            XCTAssertNil(error);
            [completion fulfill];
        }];
        [self waitForExpectations:@[completion] timeout:1];
        XCTAssertNil(provider.ssoParameters);
        XCTAssertEqual(provider.xpcParameters, parameters);
        XCTAssertEqual(provider.xpcParameters.authScheme, parameters.authScheme);
        XCTAssertNil(s_dpopLocalController);
    }
}

#endif

- (void)testInteractiveController_whenParityIsEnabled_shouldUseLocalAcquisitionWithoutBroker
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    [self enableDPoP];
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.brokerDisabled = YES;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                          testError:nil
                                                                              testWebMSAuthResponse:nil];
    NSError *error = nil;

    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                  tokenRequestProvider:provider
                                                                                                 error:&error];

    XCTAssertNotNil(s_dpopLocalController);
    XCTAssertEqual(controller, s_dpopLocalController);
    XCTAssertNil(error);
    XCTAssertFalse(s_dpopSSOControllerRequested);
    XCTAssertFalse(s_dpopBrokerControllerRequested);
}

- (void)testInteractiveController_whenParityIsEnabledAndBrokerIsUnavailable_shouldReturnLocalController
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    [self enableDPoP];
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    NSError *error = nil;

    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                  tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                 error:&error];

    XCTAssertNotNil(s_dpopLocalController);
    XCTAssertEqual(controller, s_dpopLocalController);
    XCTAssertNil(error);
    XCTAssertFalse(s_dpopFallbackWasNil);
}

- (void)testInteractiveController_whenParityIsEnabled_shouldPreserveConfiguredBrokerFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
#if TARGET_OS_OSX
    parameters.xpcMode = MSIDXpcModeSSOExtBackup;
#endif
    NSError *error = nil;

    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory platformInteractiveController:parameters
                                                                                  tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                                 error:&error];

    XCTAssertNotNil(controller);
    XCTAssertNotEqual(controller, s_dpopLocalController);
    XCTAssertNotNil(s_dpopLocalController);
    XCTAssertFalse(s_dpopFallbackWasNil);
    XCTAssertNil(error);
#if TARGET_OS_OSX
    XCTAssertTrue(s_dpopSSOControllerRequested);
    XCTAssertTrue(s_dpopXpcControllerRequested);
#else
    XCTAssertTrue(s_dpopBrokerControllerRequested);
#endif
}

- (void)testInteractiveAuto_whenParityIsEnabled_shouldUseLocalRefreshBeforeInteractiveFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    [self enableDPoP];
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.brokerDisabled = YES;
    parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
    MSIDTokenResult *expected = [MSIDTokenResult new];
    expected.accessToken = [self tokenForScheme:parameters.authScheme];
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:expected
                                                                                          testError:nil
                                                                              testWebMSAuthResponse:nil];
    NSError *error = nil;
    id<MSIDRequestControlling> controller = [MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                                       tokenRequestProvider:provider
                                                                                                      error:&error];
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    XCTestExpectation *completion = [self expectationWithDescription:@"Local DPoP refresh completes"];
    completion.expectedFulfillmentCount = 1;
    completion.assertForOverFulfill = YES;
    __block NSUInteger completionCount = 0;

    [controller acquireToken:^(MSIDTokenResult *result, NSError *acquireError)
    {
        completionCount++;
        XCTAssertEqual(result, expected);
        XCTAssertNil(acquireError);
        [completion fulfill];
    }];

    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertEqual(completionCount, 1U);
    XCTAssertFalse(provider.silentRequest.skipLocalRt);
}

- (void)testSilentController_whenParityIsEnabled_shouldHonorFallbackPolicy
{
    for (NSNumber *allowLocalFallback in @[@NO, @YES])
    {
#if TARGET_OS_OSX
        [self assertSilentFallbackWithXpcMode:MSIDXpcModeSSOExtCompanion allowLocalFallback:allowLocalFallback.boolValue];
#else
        [self assertSilentFallbackWithXpcMode:MSIDXpcModeDisabled allowLocalFallback:allowLocalFallback.boolValue];
#endif
    }
}

#if TARGET_OS_OSX
- (void)testSilentController_whenParityIsEnabledAndXpcIsPrimary_shouldHonorLocalFallbackPolicy
{
    [self assertSilentFallbackWithXpcMode:MSIDXpcModePrimary allowLocalFallback:NO];
    [self assertSilentFallbackWithXpcMode:MSIDXpcModePrimary allowLocalFallback:YES];
}
#endif

- (void)assertSilentFallbackWithXpcMode:(MSIDXpcMode)xpcMode allowLocalFallback:(BOOL)allowLocalFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    [self enableDPoP];
    s_dpopControllerAvailable = YES;
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.xpcMode = xpcMode;
    parameters.allowUsingLocalCachedRtWhenSsoExtFailed = allowLocalFallback;
    MSIDTokenResult *expected = [MSIDTokenResult new];
    expected.accessToken = [self tokenForScheme:parameters.authScheme];
    MSIDDPoPFallbackTestProvider *provider = [[MSIDDPoPFallbackTestProvider alloc] initWithTestResponse:expected
                                                                                         testError:nil
                                                                             testWebMSAuthResponse:nil];
    NSError *error = nil;
    id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                                         forceRefresh:NO
                                                                                          skipLocalRt:MSIDSilentControllerUndefinedLocalRtUsage
                                                                                 tokenRequestProvider:provider
                                                                                                error:&error];
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    XCTestExpectation *completion = [self expectationWithDescription:@"Configured fallback completes"];
    completion.expectedFulfillmentCount = 1;
    completion.assertForOverFulfill = YES;
    __block NSUInteger completionCount = 0;

    [controller acquireToken:^(MSIDTokenResult *result, NSError *acquireError)
    {
        completionCount++;
        if (allowLocalFallback)
        {
            XCTAssertEqual(result, expected);
            XCTAssertNil(acquireError);
        }
        else
        {
            XCTAssertNil(result);
            XCTAssertEqual(acquireError.code, MSIDErrorInteractionRequired);
        }
        [completion fulfill];
    }];

    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertEqual(completionCount, 1U);
    XCTAssertEqual(provider.localRequestCount, allowLocalFallback ? 2U : 1U);
    XCTAssertEqual(provider.ssoRequestCount, xpcMode == MSIDXpcModePrimary ? 0U : 1U);
#if TARGET_OS_OSX
    XCTAssertEqual(provider.xpcRequestCount, 1U);
#endif
}

- (void)testAuthorizationParameters_whenParityIsEnabled_shouldBindCodeToTheCallerConfirmation
{
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    NSString *confirmation = parameters.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION];
    MSIDWebviewFactory *factory = [MSIDWebviewFactory new];
    MSIDPkce *pkce = [MSIDPkce new];

    for (NSDictionary *flights in @[@{},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        self.flightProvider.boolForKeyContainer = flights;
        BOOL enabled = [flights[MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY] boolValue];
        NSDictionary *authorize = [factory authorizationParametersFromRequestParameters:parameters pkce:pkce requestState:@"state"];

        XCTAssertEqualObjects(authorize[MSID_OAUTH2_REQUEST_CONFIRMATION], enabled ? confirmation : nil);
        XCTAssertEqualObjects(authorize[MSID_OAUTH2_CODE_CHALLENGE], pkce.codeChallenge);
        XCTAssertEqualObjects(parameters.authScheme.tokenEndpointParameters[MSID_OAUTH2_REQUEST_CONFIRMATION], confirmation);
    }

    MSIDAuthenticationSchemePop *pop = [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation
    }];
    XCTAssertFalse(pop.requiresBroker);
    XCTAssertEqual(pop.authorizationEndpointParameters.count, 0U);
}

- (void)testValidateParameters_whenDPoPExtraTokenParametersConflict_shouldReject
{
    [self enableDPoP];
    NSArray<NSDictionary *> *conflicts = @[
        @{MSID_OAUTH2_TOKEN_TYPE: MSIDAuthSchemeParamFromType(MSIDAuthSchemeBearer)},
        @{MSID_OAUTH2_REQUEST_CONFIRMATION: [self parametersForKey:@"Key-Y"][MSID_OAUTH2_REQUEST_CONFIRMATION]},
        @{MSID_OAUTH2_REQUEST_CONFIRMATION: @1}
    ];
    for (NSDictionary *extraParameters in conflicts)
    {
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.extraTokenRequestParameters = extraParameters;
        NSError *error = nil;

        BOOL valid = [parameters validateParametersWithError:&error];

        XCTAssertFalse(valid);
        XCTAssertEqual(error.code, MSIDErrorInvalidDeveloperParameter);

        parameters.brokerDisabled = YES;
        MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                              testError:nil
                                                                                  testWebMSAuthResponse:nil];
        error = nil;
        id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                                              forceRefresh:YES
                                                                                               skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                                                      tokenRequestProvider:provider
                                                                                                     error:&error];
        XCTAssertNil(controller);
        XCTAssertEqual(error.code, MSIDErrorInvalidDeveloperParameter);
        XCTAssertNil(provider.silentRequest);
    }

    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    parameters.extraTokenRequestParameters = @{
        MSID_OAUTH2_TOKEN_TYPE: @"dpop",
        MSID_OAUTH2_REQUEST_CONFIRMATION: parameters.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]
    };
    NSError *error = nil;
    XCTAssertTrue([parameters validateParametersWithError:&error]);
    XCTAssertNil(error);
}

- (void)testTokenGrantSerialization_whenExtrasReplaceSchemeFields_shouldProtectDPoPWithoutChangingPoP
{
    MSIDAuthenticationScheme *dpop = [self schemeForKey:@"Key-X"];
    MSIDAuthenticationSchemePop *pop = [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: dpop.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]
    }];
    NSDictionary *extraParameters = @{
        MSID_OAUTH2_TOKEN_TYPE: MSIDAuthSchemeParamFromType(MSIDAuthSchemeBearer),
        MSID_OAUTH2_REQUEST_CONFIRMATION: [self parametersForKey:@"Key-Y"][MSID_OAUTH2_REQUEST_CONFIRMATION],
        MSID_OAUTH2_CLIENT_INFO: @"1"
    };
    NSURL *endpoint = [NSURL URLWithString:@"https://example.invalid/token"];
    for (MSIDAuthenticationScheme *scheme in @[dpop, pop])
    {
        MSIDAuthorizationCodeGrantRequest *codeRequest = [[MSIDAuthorizationCodeGrantRequest alloc] initWithEndpoint:endpoint
                                                                                                          authScheme:scheme
                                                                                                            clientId:self.configuration.clientId
                                                                                                               scope:self.configuration.target
                                                                                                         redirectUri:self.configuration.redirectUri
                                                                                                                code:@"synthetic-code"
                                                                                                              claims:nil
                                                                                                        codeVerifier:@"synthetic-verifier"
                                                                                                     extraParameters:extraParameters
                                                                                                          ssoContext:nil
                                                                                                             context:nil];
        MSIDRefreshTokenGrantRequest *refreshRequest = [[MSIDRefreshTokenGrantRequest alloc] initWithEndpoint:endpoint
                                                                                                  authScheme:scheme
                                                                                                    clientId:self.configuration.clientId
                                                                                                       scope:self.configuration.target
                                                                                                refreshToken:@"synthetic-refresh-token"
                                                                                                 redirectUri:self.configuration.redirectUri
                                                                                             extraParameters:extraParameters
                                                                                                  ssoContext:nil
                                                                                                     context:nil];
        BOOL protectsBinding = scheme.authScheme == MSIDAuthSchemeDPoP;
        NSString *expectedType = protectsBinding ? scheme.tokenType : extraParameters[MSID_OAUTH2_TOKEN_TYPE];
        NSString *expectedConfirmation = protectsBinding ? scheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION] : extraParameters[MSID_OAUTH2_REQUEST_CONFIRMATION];

        for (MSIDTokenRequest *request in @[codeRequest, refreshRequest])
        {
            NSURLRequest *serialized = [request.requestSerializer serializeWithRequest:request.urlRequest
                                                                             parameters:request.parameters
                                                                                headers:request.headers];
            NSString *body = [[NSString alloc] initWithData:serialized.HTTPBody encoding:NSUTF8StringEncoding];
            NSDictionary *parameters = [NSDictionary msidDictionaryFromWWWFormURLEncodedString:body];

            XCTAssertEqualObjects(serialized.HTTPMethod, @"POST");
            XCTAssertEqualObjects(parameters[MSID_OAUTH2_TOKEN_TYPE], expectedType);
            XCTAssertEqualObjects(parameters[MSID_OAUTH2_REQUEST_CONFIRMATION], expectedConfirmation);
            XCTAssertEqualObjects(parameters[MSID_OAUTH2_CLIENT_INFO], @"1");
            XCTAssertNil([serialized valueForHTTPHeaderField:MSID_OAUTH2_DPOP]);
        }
        XCTAssertEqualObjects(codeRequest.parameters[MSID_OAUTH2_CODE_VERIFIER], @"synthetic-verifier");
        XCTAssertEqualObjects(refreshRequest.parameters[MSID_OAUTH2_REFRESH_TOKEN], @"synthetic-refresh-token");
    }
}

#if TARGET_OS_OSX
- (void)testMacStorage_whenRoundTripped_shouldRetainSeparateKeyAddresses
{
    MSIDMacCredentialStorageItem *storage = [MSIDMacCredentialStorageItem new];
    for (NSString *key in @[@"Key-X", @"key-x"])
    {
        MSIDCredentialCacheItem *item = [self tokenForScheme:[self schemeForKey:key]].tokenCacheItem;
        [storage storeItem:item forKey:[item generateCacheKey]];
    }
    NSError *error = nil;
    MSIDMacCredentialStorageItem *restored = [[MSIDMacCredentialStorageItem alloc] initWithJSONDictionary:[storage jsonDictionary] error:&error];
    XCTAssertNotNil(restored);
    XCTAssertNil(error);
    for (NSString *key in @[@"Key-X", @"key-x"])
    {
        MSIDCredentialCacheItem *item = [self tokenForScheme:[self schemeForKey:key]].tokenCacheItem;
        NSArray<id<MSIDJsonSerializable>> *matches = [restored storedItemsForKey:[item generateCacheKey]];
        XCTAssertEqual(matches.count, 1U);
        XCTAssertEqualObjects([matches.firstObject jsonDictionary], item.jsonDictionary);
    }
}
#endif

- (void)testFlight_whenProviderOrKeyIsMissingOrFalse_shouldRejectOperationsWithoutChangingType
{
    s_dpopControllerAvailable = YES;
    for (NSNumber *state in @[@0, @1, @2, @3])
    {
        BOOL enabled = state.integerValue == 3;
        self.flightProvider.boolForKeyContainer = state.integerValue < 2 ? @{} : @{MSID_FLIGHT_ENABLE_DPOP: @(enabled)};
        MSIDFlightManager.sharedInstance.flightProvider = state.integerValue == 0 ? nil : self.flightProvider;
        s_dpopBrokerControllerRequested = NO;
        s_dpopSSOControllerRequested = NO;
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.xpcMode = MSIDXpcModeDisabled;
        parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
        XCTAssertEqual(parameters.authScheme.authScheme, MSIDAuthSchemeDPoP);
        XCTAssertEqual(parameters.authScheme.accessToken.credentialType, MSIDAccessTokenDPoPType);
        XCTAssertEqual([MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:nil error:nil], enabled);
        self.configuration.authScheme = parameters.authScheme;
        NSMutableDictionary *json = [[self.configuration jsonDictionary] mutableCopy];
        json[MSID_PROVIDER_TYPE_JSON_KEY] = MSIDProviderTypeToString(MSIDProviderTypeAADV2);
        NSError *parseError = nil;
        MSIDConfiguration *restored = [[MSIDConfiguration alloc] initWithJSONDictionary:json error:&parseError];
        XCTAssertNotNil(restored);
        XCTAssertNil(parseError);
        XCTAssertEqual(restored.authScheme.authScheme, MSIDAuthSchemeDPoP);

        NSError *interactiveError = nil;
        id interactive = [MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                     tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                    error:&interactiveError];
        NSError *silentError = nil;
        id silent = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                    forceRefresh:NO
                                                                     skipLocalRt:MSIDSilentControllerUndefinedLocalRtUsage
                                                            tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                           error:&silentError];
        if (enabled)
        {
            XCTAssertNotNil(interactive);
            XCTAssertNotNil(silent);
            XCTAssertNil(interactiveError);
            XCTAssertNil(silentError);
#if TARGET_OS_IOS
            XCTAssertTrue(s_dpopBrokerControllerRequested);
#else
            XCTAssertTrue(s_dpopSSOControllerRequested);
#endif
        }
        else
        {
            XCTAssertNil(interactive);
            XCTAssertNil(silent);
            XCTAssertEqualObjects(interactiveError.domain, MSIDErrorDomain);
            XCTAssertEqual(interactiveError.code, MSIDErrorUnsupportedFunctionality);
            XCTAssertEqualObjects(silentError.domain, MSIDErrorDomain);
            XCTAssertEqual(silentError.code, MSIDErrorUnsupportedFunctionality);
            if (!enabled)
            {
                XCTAssertEqualObjects(interactiveError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
                XCTAssertEqualObjects(silentError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
            }
            XCTAssertFalse(s_dpopBrokerControllerRequested);
        }
        XCTAssertNil(s_dpopLocalController);
#if TARGET_OS_IOS
        XCTAssertFalse(s_dpopSSOControllerRequested);
#else
        XCTAssertEqual(s_dpopSSOControllerRequested, enabled);
#endif
        XCTAssertFalse(s_dpopXpcControllerRequested);
    }

    MSIDFlightManager.sharedInstance.flightProvider = nil;
    MSIDDPoPTestInteractiveParameters *legacy = [self routingParameters];
    legacy.authScheme = [MSIDAuthenticationScheme new];
    legacy.brokerDisabled = YES;
    legacy.xpcMode = MSIDXpcModeDisabled;
    NSError *error = nil;
    XCTAssertNotNil([MSIDDPoPTestControllerFactory platformInteractiveController:legacy
                                                           tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                          error:&error]);
    XCTAssertNil(error);
    XCTAssertNotNil(s_dpopLocalController);
}

- (void)testSilentAdmission_whenCachedDPoPExistsButFlightIsOff_shouldRejectWithoutRequest
{
    NSArray<MSIDBaseToken *> *tokens = [self seedRollbackTokens];
    MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:[MSIDTokenResult new]
                                                                                          testError:nil
                                                                              testWebMSAuthResponse:nil];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    NSError *admissionError = nil;
    id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                                         forceRefresh:NO
                                                                                          skipLocalRt:MSIDSilentControllerUndefinedLocalRtUsage
                                                                                 tokenRequestProvider:provider
                                                                                                error:&admissionError];
    XCTAssertNil(controller);
    XCTAssertEqualObjects(admissionError.domain, MSIDErrorDomain);
    XCTAssertEqual(admissionError.code, MSIDErrorUnsupportedFunctionality);
    XCTAssertEqualObjects(admissionError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
    XCTAssertNil(provider.silentRequest);
    [self assertPersistedTokensEqual:tokens];
    XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:nil].accessToken,
                          tokens.firstObject.tokenCacheItem.secret);
}

- (void)testAdmission_whenOtherRoutesAreEligible_shouldHonorMasterOffWithoutBrokerRequirement
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    s_dpopControllerAvailable = YES;
    for (NSNumber *xpcMode in @[@(MSIDXpcModeDisabled), @(MSIDXpcModePrimary), @(MSIDXpcModeSSOExtBackup)])
    {
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.authScheme = [[MSIDDPoPTestNonBrokerScheme alloc] initWithSchemeParameters:[self parametersForKey:@"Key-X"]];
        parameters.xpcMode = xpcMode.integerValue;
        parameters.allowUsingLocalCachedRtWhenSsoExtFailed = YES;
        parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
        XCTAssertFalse(parameters.authScheme.requiresBroker);
        NSError *interactiveError = nil;
        XCTAssertNil([MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                   tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                                  error:&interactiveError]);
        NSError *silentError = nil;
        XCTAssertNil([MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                    forceRefresh:NO
                                                                     skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                            tokenRequestProvider:[MSIDDefaultTokenRequestProvider new]
                                                                           error:&silentError]);
        XCTAssertEqualObjects(interactiveError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
        XCTAssertEqualObjects(silentError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
        XCTAssertFalse(s_dpopBrokerControllerRequested);
        XCTAssertFalse(s_dpopSSOControllerRequested);
        XCTAssertFalse(s_dpopXpcControllerRequested);
        XCTAssertNil(s_dpopLocalController);
    }
}

- (void)testAdmission_whenMasterIsAbsentOrOffAndNativeRoutesAreEligible_shouldPreserveCachedCredentials
{
    NSArray<MSIDBaseToken *> *tokens = [self seedRollbackTokens];
    NSUInteger saves = self.dataSource.saveCount;
    NSUInteger removals = self.dataSource.removeCount;
    s_dpopControllerAvailable = YES;
    NSArray<NSDictionary *> *flightStates = @[
        @{MSID_FLIGHT_BROKER_XPC_INSTANCE_CACHE_ENABLED: @YES},
        @{MSID_FLIGHT_BROKER_XPC_INSTANCE_CACHE_ENABLED: @YES, MSID_FLIGHT_ENABLE_DPOP: @NO}
    ];
    for (NSDictionary *flights in flightStates)
    {
        self.flightProvider.boolForKeyContainer = flights;
        for (NSNumber *xpcMode in @[@(MSIDXpcModeDisabled), @(MSIDXpcModePrimary),
                                    @(MSIDXpcModeSSOExtCompanion), @(MSIDXpcModeSSOExtBackup)])
        {
            MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
            parameters.authScheme = [[MSIDDPoPTestNonBrokerScheme alloc] initWithSchemeParameters:[self parametersForKey:@"Key-X"]];
            parameters.xpcMode = xpcMode.integerValue;
            parameters.allowUsingLocalCachedRtWhenSsoExtFailed = YES;
            parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
            MSIDTokenResult *bearerResult = [MSIDTokenResult new];
            bearerResult.accessToken = [self tokenForScheme:[MSIDAuthenticationScheme new]];
            MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:bearerResult
                                                                                                  testError:nil
                                                                                      testWebMSAuthResponse:nil];
            NSError *interactiveError = nil;
            XCTAssertNil([MSIDDPoPTestControllerFactory interactiveControllerForParameters:parameters
                                                                       tokenRequestProvider:provider
                                                                                      error:&interactiveError]);
            NSError *silentError = nil;
            XCTAssertNil([MSIDRequestControllerFactory silentControllerForParameters:parameters
                                                                        forceRefresh:NO
                                                                         skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                                tokenRequestProvider:provider
                                                                               error:&silentError]);
            XCTAssertEqualObjects(interactiveError.domain, MSIDErrorDomain);
            XCTAssertEqual(interactiveError.code, MSIDErrorUnsupportedFunctionality);
            XCTAssertEqualObjects(interactiveError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
            XCTAssertEqualObjects(silentError.domain, MSIDErrorDomain);
            XCTAssertEqual(silentError.code, MSIDErrorUnsupportedFunctionality);
            XCTAssertEqualObjects(silentError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
            XCTAssertEqual(parameters.authScheme.authScheme, MSIDAuthSchemeDPoP);
            XCTAssertFalse(parameters.authScheme.requiresBroker);
            XCTAssertNil(provider.silentRequest);
            XCTAssertNil(s_dpopLocalController);
            XCTAssertFalse(s_dpopBrokerControllerRequested);
            XCTAssertFalse(s_dpopSSOControllerRequested);
            XCTAssertFalse(s_dpopXpcControllerRequested);
            XCTAssertEqual(self.dataSource.saveCount, saves);
            XCTAssertEqual(self.dataSource.removeCount, removals);
            [self assertPersistedTokensEqual:tokens];
        }
    }
}

- (void)testSilentFallback_whenDisabledErrorOutlivesFlight_shouldRemainTerminalWithoutBrokerRequirement
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    NSError *disabledError = nil;
    XCTAssertFalse([MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:NSUUID.UUID error:&disabledError]);
    XCTAssertEqualObjects(disabledError.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
    [self enableDPoP];
    NSError *unrelatedError = MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality,
                                               @"Unrelated synthetic unsupported operation.",
                                               nil, nil, nil, nil, nil, NO);

    for (NSError *requestError in @[disabledError, unrelatedError])
    {
        MSIDDPoPTestInteractiveParameters *parameters = [self routingParameters];
        parameters.authScheme = [[MSIDDPoPTestNonBrokerScheme alloc] initWithSchemeParameters:[self parametersForKey:@"Key-X"]];
        XCTAssertNotNil(parameters.authScheme);
        XCTAssertFalse(parameters.authScheme.requiresBroker);
        MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                              testError:requestError
                                                                                  testWebMSAuthResponse:nil];
        MSIDDPoPTestController *fallback = [MSIDDPoPTestController new];
        MSIDSilentController *controller = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                                    forceRefresh:NO
                                                                            tokenRequestProvider:provider
                                                                   fallbackInteractiveController:fallback
                                                                                           error:nil];
        XCTAssertNotNil(controller);
        __block NSUInteger completions = 0;
        [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
        {
            completions++;
            XCTAssertNil(result);
            if (requestError == disabledError)
            {
                XCTAssertEqual(error, disabledError);
            }
            else
            {
                XCTAssertNotEqual(error, requestError);
                XCTAssertNil(error.userInfo[MSIDOAuthErrorKey]);
            }
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertNotNil(provider.silentRequest);
        XCTAssertEqual(fallback.acquireCount, requestError == disabledError ? 0U : 1U);
    }
}

- (void)testErrorClassification_whenDPoPErrorsAreChecked_shouldPreserveBrokerAndLocalPolicy
{
    NSArray<MSIDAuthenticationScheme *> *schemes = @[
        [self schemeForKey:@"Key-X"],
        [[MSIDDPoPTestNonBrokerScheme alloc] initWithSchemeParameters:[self parametersForKey:@"Key-X"]]
    ];
    NSArray<NSDictionary *> *cases = @[
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse, @"Invalid binding.", nil, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @YES},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorInvalidInternalParameter, @"Invalid confirmation.", nil, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @YES},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Captured admission denial.", MSID_DPOP_DISABLED_ERROR, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @YES},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Proof rejected.", MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @YES},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Nonce required.", MSID_OAUTH2_ERROR_USE_DPOP_NONCE, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @YES},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Unrelated unsupported operation.", nil, nil, nil, nil, nil, NO),
          @"broker": @YES, @"local": @NO},
        @{@"error": MSIDCreateError(MSIDErrorDomain, MSIDErrorBrokerXpcUnexpectedError, @"Transport unavailable.", nil, nil, nil, nil, nil, NO),
          @"broker": @NO, @"local": @NO},
        @{@"error": MSIDCreateError(MSIDOAuthErrorDomain, MSIDErrorServerInvalidGrant, @"Consent required.", @"invalid_grant", nil, nil, nil, nil, NO),
          @"broker": @NO, @"local": @NO},
        @{@"error": [NSError errorWithDomain:@"other-domain" code:MSIDErrorServerInvalidResponse userInfo:nil],
          @"broker": @NO, @"local": @NO}
    ];
    for (MSIDAuthenticationScheme *scheme in schemes)
    {
        for (NSDictionary *testCase in cases)
        {
            NSError *error = testCase[@"error"];
            NSDictionary *originalUserInfo = [error.userInfo copy];
            NSNumber *expected = scheme.requiresBroker ? testCase[@"broker"] : testCase[@"local"];
            XCTAssertEqual([error msidIsTerminalDPoPErrorForAuthScheme:scheme], expected.boolValue);
            XCTAssertEqualObjects(error.userInfo, originalUserInfo);
        }
    }
}

- (void)testErrorClassification_whenLegacySchemeIsSelected_shouldNotTreatDPoPErrorsAsTerminal
{
    NSMutableDictionary *popParameters = [[self parametersForKey:@"Key-X"] mutableCopy];
    popParameters[MSID_OAUTH2_TOKEN_TYPE] = MSID_OAUTH2_POP;
    NSArray<MSIDAuthenticationScheme *> *schemes = @[
        [MSIDAuthenticationScheme new],
        [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:popParameters]
    ];
    NSArray<NSError *> *errors = @[
        MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse, @"Invalid response.", nil, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorInvalidInternalParameter, @"Invalid parameter.", nil, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Captured admission denial.", MSID_DPOP_DISABLED_ERROR, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Proof rejected.", MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, nil, nil, nil, nil, NO),
        MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality, @"Nonce required.", MSID_OAUTH2_ERROR_USE_DPOP_NONCE, nil, nil, nil, nil, NO)
    ];
    for (MSIDAuthenticationScheme *scheme in schemes)
    {
        for (NSError *error in errors)
        {
            XCTAssertFalse([error msidIsTerminalDPoPErrorForAuthScheme:scheme]);
        }
    }
}

- (NSArray<MSIDBaseToken *> *)seedRollbackTokens
{
    [self enableDPoP];
    self.configuration.authScheme = [self schemeForKey:@"Key-X"];
    MSIDAccessToken *dpop = [self tokenForScheme:self.configuration.authScheme];
    MSIDAccessToken *bearer = [self tokenForScheme:[MSIDAuthenticationScheme new]];
    NSMutableDictionary *popParameters = [[self parametersForKey:@"Key-X"] mutableCopy];
    popParameters[MSID_OAUTH2_TOKEN_TYPE] = MSID_OAUTH2_POP;
    MSIDAccessToken *pop = [self tokenForScheme:[self schemeWithParameters:popParameters]];
    MSIDRefreshToken *refresh = [MSIDRefreshToken new];
    refresh.environment = self.configuration.authority.environment;
    refresh.clientId = self.configuration.clientId;
    refresh.accountIdentifier = self.account;
    refresh.refreshToken = @"unchanged-synthetic-refresh-token";
    NSArray *tokens = @[dpop, bearer, pop, refresh];
    for (MSIDBaseToken *token in tokens)
    {
        NSError *error = nil;
        XCTAssertTrue([self.cache saveToken:token context:nil error:&error]);
        XCTAssertNil(error);
    }
    return tokens;
}

- (void)assertPersistedTokensEqual:(NSArray<MSIDBaseToken *> *)tokens
{
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    for (MSIDBaseToken *token in tokens)
    {
        MSIDCredentialCacheItem *expected = token.tokenCacheItem;
        NSError *error = nil;
        MSIDCredentialCacheItem *actual = [self.dataSource tokenWithKey:expected.generateCacheKey
                                                            serializer:serializer context:nil error:&error];
        XCTAssertNotNil(actual);
        XCTAssertNil(error);
        XCTAssertEqualObjects(actual.jsonDictionary, expected.jsonDictionary);
    }
    XCTAssertEqual([self.cache allTokensWithContext:nil error:nil].count, tokens.count);
}

- (void)testRollback_whenAdmittedResponseArrivesAfterOff_shouldFinishAndPreserveUnrelatedRecords
{
    NSArray<MSIDBaseToken *> *tokens = [self seedRollbackTokens];
    NSUInteger saves = self.dataSource.saveCount;
    NSUInteger removals = self.dataSource.removeCount;
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:self.configuration.authScheme];
    factory.tokenToReturn.accessToken = @"admitted-before-rollback";
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.msidConfiguration = self.configuration;
    MSIDTokenResponse *response = [MSIDTokenResponse new];
    response.tokenType = MSID_OAUTH2_DPOP;
    response.accessToken = factory.tokenToReturn.accessToken;
    response.requestConf = @"Key-X";
    NSError *error = nil;
    [self assertPersistedTokensEqual:tokens];
    XCTAssertEqual(self.dataSource.saveCount, saves);
    XCTAssertEqual(self.dataSource.removeCount, removals);
    MSIDTokenResult *result = [[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:response
                                                                              oauthFactory:factory
                                                                                tokenCache:self.cache
                                                                      accountMetadataCache:nil
                                                                         requestParameters:parameters
                                                                          saveSSOStateOnly:NO
                                                                                     error:&error];
    XCTAssertNotNil(result);
    XCTAssertNil(error);
    XCTAssertEqual(self.dataSource.saveCount, saves + 1);
    XCTAssertEqual(self.dataSource.removeCount, removals + 1);
    [self assertPersistedTokensEqual:@[factory.tokenToReturn, tokens[1], tokens[2], tokens[3]]];
    XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:&error].accessToken,
                          factory.tokenToReturn.accessToken);
    XCTAssertNil(error);
    for (MSIDBaseToken *token in @[tokens[1], tokens[2]])
    {
        MSIDConfiguration *legacy = [self.configuration copy];
        legacy.authScheme = token.credentialType == MSIDAccessTokenType ? [MSIDAuthenticationScheme new] :
            [self schemeWithParameters:@{MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
                                        MSID_OAUTH2_REQUEST_CONFIRMATION: self.configuration.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]}];
        XCTAssertNotNil([self.cache getAccessTokenForAccount:self.account configuration:legacy context:nil error:nil]);
    }
    [self enableDPoP];
    error = nil;
    MSIDAccessToken *reused = [self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:&error];
    XCTAssertNotNil(reused);
    XCTAssertNil(error);
    XCTAssertEqualObjects(reused.accessToken, factory.tokenToReturn.accessToken);
    XCTAssertEqual(self.dataSource.saveCount, saves + 1);
    XCTAssertEqual(self.dataSource.removeCount, removals + 1);
}

- (void)testRollback_whenOff_shouldAllowLowLevelRestorationAndExplicitCleanup
{
    NSArray<MSIDBaseToken *> *tokens = [self seedRollbackTokens];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    NSError *error = nil;
    XCTAssertTrue([self.cache saveToken:tokens.firstObject context:nil error:&error]);
    XCTAssertNil(error);
    [self assertPersistedTokensEqual:tokens];
    XCTAssertTrue([self.cache removeToken:tokens.firstObject context:nil error:&error]);
    XCTAssertNil(error);
    [self assertPersistedTokensEqual:[tokens subarrayWithRange:NSMakeRange(1, tokens.count - 1)]];
}

- (void)testRollback_whenOffDuringDataReplacement_shouldFinishWithoutTouchingLegacyOrRefreshTokens
{
    NSArray<MSIDBaseToken *> *tokens = [self seedRollbackTokens];
    MSIDDPoPTestOauth2Factory *factory = [MSIDDPoPTestOauth2Factory new];
    factory.tokenToReturn = [self tokenForScheme:self.configuration.authScheme];
    factory.tokenToReturn.accessToken = @"admitted-replacement";
    NSUInteger saves = self.dataSource.saveCount;
    NSUInteger removals = self.dataSource.removeCount;
    MSIDFlightManagerMockProvider *provider = self.flightProvider;
    self.dataSource.onRemove = ^
    {
        provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
    };
    NSError *error = nil;
    XCTAssertTrue([self.cache saveAccessTokenWithConfiguration:self.configuration response:nil factory:factory context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertFalse([MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:nil error:nil]);
    XCTAssertEqual(self.dataSource.removeCount, removals + 1);
    XCTAssertEqual(self.dataSource.saveCount, saves + 1);
    [self assertPersistedTokensEqual:@[factory.tokenToReturn, tokens[1], tokens[2], tokens[3]]];
    [self enableDPoP];
    XCTAssertEqualObjects([self.cache getAccessTokenForAccount:self.account configuration:self.configuration context:nil error:&error].accessToken,
                          factory.tokenToReturn.accessToken);
    XCTAssertNil(error);
}

- (void)testBrowserRequest_whenEitherTypeIsDPoP_shouldRejectInBothLegacyPoPFlightStates
{
    id<MSIDFlightManagerInterface> previousProvider = MSIDFlightManager.sharedInstance.flightProvider;
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = provider;
    for (NSNumber *disabled in @[@NO, @YES])
    {
        provider.boolForKeyContainer = @{MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: disabled};
        for (NSDictionary *types in @[@{@"tokenType": @"DPoP"},
                                      @{@"extraParameters": @{@"tokenType": @"dpop"}},
                                      @{@"tokenType": @"DPoP", @"extraParameters": @{@"tokenType": @"Bearer"}},
                                      @{@"tokenType": @"Bearer", @"extraParameters": @{@"tokenType": @"DPoP"}}])
        {
            NSMutableDictionary *request = [@{@"clientId": @"test-client",
                                             @"scope": @"scope.one",
                                             @"redirectUri": @"https://example.invalid"} mutableCopy];
            [request addEntriesFromDictionary:types];
            NSError *error = nil;
            id operation = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:@{@"sender": @"https://example.invalid",
                                                                                                     @"request": request}
                                                                                            error:&error];
            XCTAssertNil(operation);
            XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        }
    }
    MSIDFlightManager.sharedInstance.flightProvider = previousProvider;
}

@end
