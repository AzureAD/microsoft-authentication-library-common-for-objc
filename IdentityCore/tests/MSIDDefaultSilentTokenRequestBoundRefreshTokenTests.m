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
#import "MSIDDefaultSilentTokenRequest.h"
#import "MSIDAADV2Oauth2Factory.h"
#import "MSIDTokenResponseValidator.h"
#import "MSIDDefaultTokenCacheAccessor.h"
#import "MSIDAccountMetadataCacheAccessor.h"
#import "MSIDTestCacheDataSource.h"
#import "MSIDRequestParameters.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDRefreshToken.h"
#import "MSIDBoundRefreshToken.h"
#import "MSIDBaseToken.h"
#import "MSIDRefreshableToken.h"
#import "MSIDTestIdentifiers.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDDefaultTokenRequestProvider.h"
#import "MSIDDefaultTokenRequestProvider+Internal.h"
#import "MSIDDefaultTokenResponseValidator.h"
#import "MSIDSilentController.h"
#import "MSIDRequestControllerFactory.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDTestTokenRequestProvider.h"
#import "MSIDTokenResponse.h"
#import "MSIDTokenResult.h"
#import "MSIDAccessToken.h"
#import "MSIDConfiguration.h"
#import "MSIDAuthority.h"
#import "MSIDAuthority+Internal.h"
#import "MSIDAadAuthorityCache.h"
#import "MSIDLRUCache.h"
#import "MSIDAADNetworkConfiguration.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDTestURLSession.h"
#import "MSIDTestURLResponse+Util.h"
#import "MSIDDIContainer.h"
#import "MSIDURLSessionManager.h"
#import "MSIDAADRefreshTokenGrantRequest.h"
#import "MSIDAADTokenResponseSerializer.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDTestIdTokenUtil.h"
#import "NSDictionary+MSIDTestUtil.h"
#import "MSIDCredentialCacheItem.h"
#import "MSIDBoundRefreshToken+Redemption.h"
#import "MSIDBoundRefreshTokenRedemptionParameters.h"
#import "MSIDWorkPlaceJoinUtil.h"
#import "MSIDWPJKeyPairWithCert.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDIntuneEnrollmentIdsCache.h"
#import "MSIDIntuneInMemoryCacheDataSource.h"

@interface MSIDDefaultSilentTokenRequest (BoundRefreshTokenTests)

- (MSIDRefreshToken *)familyRefreshTokenWithError:(NSError *__autoreleasing *)error;
- (MSIDBaseToken<MSIDRefreshableToken> *)appRefreshTokenWithError:(NSError *__autoreleasing *)error;
- (void)tryRefreshToken:(MSIDBaseToken<MSIDRefreshableToken> *)refreshToken
              tokenType:(NSInteger)tokenType
        completionBlock:(MSIDRequestCompletionBlock)completionBlock;

- (void)redeemAccessTokenWith:(MSIDBaseToken<MSIDRefreshableToken> *)refreshToken
              completionBlock:(MSIDRequestCompletionBlock)completionBlock;

@end

@interface MSIDReceiptMismatchSilentTokenRequest : MSIDDefaultSilentTokenRequest

@property (nonatomic) NSError *receiptError;
@property (nonatomic) NSUInteger redemptionCount;
@property (nonatomic) NSUInteger familyTokenLookupCount;

@end

@implementation MSIDReceiptMismatchSilentTokenRequest

- (MSIDRefreshToken *)familyRefreshTokenWithError:(__unused NSError *__autoreleasing *)error
{
    self.familyTokenLookupCount++;
    MSIDRefreshToken *token = [MSIDRefreshToken new];
    token.refreshToken = @"family-token";
    return token;
}

- (void)redeemAccessTokenWith:(__unused MSIDBaseToken<MSIDRefreshableToken> *)refreshToken
              completionBlock:(MSIDRequestCompletionBlock)completionBlock
{
    self.redemptionCount++;
    completionBlock(nil, self.receiptError);
}

@end

@interface MSIDBoundRefreshTokenCacheAccessorMock : MSIDDefaultTokenCacheAccessor

@property (nonatomic) MSIDRefreshToken *refreshToken;
@property (nonatomic) NSUInteger refreshTokenLookupCount;

@end

@implementation MSIDBoundRefreshTokenCacheAccessorMock

- (MSIDRefreshToken *)getRefreshTokenWithAccount:(__unused MSIDAccountIdentifier *)account
                                        familyId:(__unused NSString *)familyId
                                   configuration:(__unused MSIDConfiguration *)configuration
                                         context:(__unused id<MSIDRequestContext>)context
                                           error:(__unused NSError *__autoreleasing *)error
{
    self.refreshTokenLookupCount++;
    return self.refreshToken;
}

@end

@interface MSIDDefaultSilentTokenRequestBoundRefreshTokenTests : XCTestCase

@end

@implementation MSIDDefaultSilentTokenRequestBoundRefreshTokenTests

- (void)testExecuteRequest_whenReceiptMismatches_shouldNotRetryOrRemapError
{
    MSIDRefreshToken *regular = [MSIDRefreshToken new];
    regular.refreshToken = @"app-token";
    MSIDBoundRefreshToken *bound = [[MSIDBoundRefreshToken alloc] initWithRefreshToken:regular boundDeviceId:@"device-id"];
    for (MSIDRefreshToken *token in @[regular, bound])
    {
        MSIDReceiptMismatchSilentTokenRequest *request = [MSIDReceiptMismatchSilentTokenRequest new];
        request.receiptError = MSIDCreateError(MSIDOAuthErrorDomain, MSIDErrorAgeAssuranceTargetMismatch,
                                               @"Receipt mismatch.", @"age_assurance_target_mismatch",
                                               nil, nil, nil, nil, NO);
        __block BOOL completed = NO;
        // App refresh-token path: a generic OAuth error would otherwise try FRT or become interaction-required.
        [request tryRefreshToken:token tokenType:0 completionBlock:^(MSIDTokenResult *result, NSError *error)
         {
            completed = YES;
            XCTAssertNil(result);
            XCTAssertEqualObjects(error, request.receiptError);
         }];
        XCTAssertTrue(completed);
        XCTAssertEqual(request.redemptionCount, 1u);
        XCTAssertEqual(request.familyTokenLookupCount, 0u);
        XCTAssertFalse(request.shouldSkipBoundAppRefreshTokenUsage);
    }
}

- (MSIDBoundRefreshTokenCacheAccessorMock *)tokenCacheWithRefreshToken:(MSIDRefreshToken *)refreshToken
{
    MSIDBoundRefreshTokenCacheAccessorMock *tokenCache =
    [[MSIDBoundRefreshTokenCacheAccessorMock alloc] initWithDataSource:[MSIDTestCacheDataSource new]
                                                   otherCacheAccessors:nil];
    tokenCache.refreshToken = refreshToken;
    return tokenCache;
}

- (MSIDDefaultSilentTokenRequest *)silentRequestWithTokenCache:(MSIDDefaultTokenCacheAccessor *)tokenCache
{
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.authority = [DEFAULT_TEST_AUTHORITY_GUID aadAuthority];
    parameters.clientId = @"client-id";
    parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"user@contoso.com"
                                                                          homeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID];

    MSIDAccountMetadataCacheAccessor *metadataCache =
    [[MSIDAccountMetadataCacheAccessor alloc] initWithDataSource:[MSIDTestCacheDataSource new]];

    return [[MSIDDefaultSilentTokenRequest alloc] initWithRequestParameters:parameters
                                                               forceRefresh:NO
                                                               oauthFactory:[MSIDAADV2Oauth2Factory new]
                                                     tokenResponseValidator:[MSIDTokenResponseValidator new]
                                                                 tokenCache:tokenCache
                                                       accountMetadataCache:metadataCache];
}

- (void)testRequiresBoundRefreshToken_whenNotSet_shouldAllowRegularRefreshToken
{
    MSIDRefreshToken *refreshToken = [MSIDRefreshToken new];
    MSIDBoundRefreshTokenCacheAccessorMock *tokenCache = [self tokenCacheWithRefreshToken:refreshToken];
    MSIDDefaultSilentTokenRequest *silentRequest = [self silentRequestWithTokenCache:tokenCache];

    XCTAssertFalse(silentRequest.requiresBoundRefreshToken);
    XCTAssertEqual([silentRequest appRefreshTokenWithError:nil], refreshToken);
    XCTAssertEqual(tokenCache.refreshTokenLookupCount, 1u);
}

- (void)testRequiresBoundRefreshToken_whenRegularRefreshTokenFound_shouldRejectToken
{
    MSIDRefreshToken *refreshToken = [MSIDRefreshToken new];
    MSIDBoundRefreshTokenCacheAccessorMock *tokenCache = [self tokenCacheWithRefreshToken:refreshToken];
    MSIDDefaultSilentTokenRequest *silentRequest = [self silentRequestWithTokenCache:tokenCache];
    silentRequest.requiresBoundRefreshToken = YES;

    XCTAssertNil([silentRequest appRefreshTokenWithError:nil]);
    XCTAssertEqual(tokenCache.refreshTokenLookupCount, 1u);
}

- (void)testRequiresBoundRefreshToken_whenBoundRefreshTokenFound_shouldReturnToken
{
    MSIDRefreshToken *regularRefreshToken = [MSIDRefreshToken new];
    MSIDBoundRefreshToken *refreshToken = [[MSIDBoundRefreshToken alloc] initWithRefreshToken:regularRefreshToken
                                                                               boundDeviceId:@"device-id"];
    MSIDBoundRefreshTokenCacheAccessorMock *tokenCache = [self tokenCacheWithRefreshToken:refreshToken];
    MSIDDefaultSilentTokenRequest *silentRequest = [self silentRequestWithTokenCache:tokenCache];
    silentRequest.requiresBoundRefreshToken = YES;

    XCTAssertEqual([silentRequest appRefreshTokenWithError:nil], refreshToken);
    XCTAssertEqual(tokenCache.refreshTokenLookupCount, 1u);
}

- (void)testRequiresBoundRefreshToken_whenFamilyRefreshTokenRequested_shouldSkipLookup
{
    MSIDRefreshToken *refreshToken = [MSIDRefreshToken new];
    MSIDBoundRefreshTokenCacheAccessorMock *tokenCache = [self tokenCacheWithRefreshToken:refreshToken];
    MSIDDefaultSilentTokenRequest *silentRequest = [self silentRequestWithTokenCache:tokenCache];
    silentRequest.requiresBoundRefreshToken = YES;

    XCTAssertNil([silentRequest familyRefreshTokenWithError:nil]);
    XCTAssertEqual(tokenCache.refreshTokenLookupCount, 0u);
}

@end

@interface MSIDDPoPRefreshCacheAccessor : MSIDDefaultTokenCacheAccessor
@property (nonatomic) MSIDBoundRefreshToken *boundToken;
@end

@implementation MSIDDPoPRefreshCacheAccessor

- (MSIDRefreshToken *)getRefreshTokenWithAccount:(MSIDAccountIdentifier *)account
                                        familyId:(NSString *)familyId
                                   configuration:(MSIDConfiguration *)configuration
                                         context:(id<MSIDRequestContext>)context
                                           error:(NSError *__autoreleasing *)error
{
    if (!familyId && self.boundToken && !self.shouldSkipBoundAppRefreshTokenLookup)
    {
        return self.boundToken;
    }
    return [super getRefreshTokenWithAccount:account familyId:familyId configuration:configuration context:context error:error];
}

@end

@interface MSIDDPoPRefreshBoundFactory : MSIDAADV2Oauth2Factory
@end

@implementation MSIDDPoPRefreshBoundFactory

- (MSIDAADRefreshTokenGrantRequest *)boundRefreshTokenRequestWithRequestParameters:(MSIDRequestParameters *)parameters
                                                                      refreshToken:(MSIDBoundRefreshToken *)refreshToken
                                                                    requestContext:(id<MSIDRequestContext>)context
                                                                             error:(__unused NSError *__autoreleasing *)error
{
    // Isolate BART cryptography; exercise real HTTP serialization and response validation.
    MSIDAADRefreshTokenGrantRequest *request = [[MSIDAADRefreshTokenGrantRequest alloc] initWithEndpoint:parameters.tokenEndpoint
                                                                                         authScheme:parameters.authScheme
                                                                                           clientId:parameters.clientId
                                                                                        redirectUri:parameters.redirectUri
                                                                                       enrollmentId:nil
                                                                                              scope:parameters.allTokenRequestScopes
                                                                                       refreshToken:refreshToken.refreshToken
                                                                                             claims:nil
                                                                                    extraParameters:parameters.extraTokenRequestParameters
                                                                                         ssoContext:nil
                                                                                            context:context];
    request.responseSerializer = [[MSIDAADTokenResponseSerializer alloc] initWithOauth2Factory:self];
    return request;
}

@end

@interface MSIDDPoPRefreshWPJMetadata : MSIDWPJKeyPairWithCert
@end

@implementation MSIDDPoPRefreshWPJMetadata

- (NSString *)certificateSubject
{
    return @"fixture-device";
}

@end

@interface MSIDDPoPRefreshWPJUtil : MSIDWorkPlaceJoinUtil
@property (class, nonatomic, readonly) NSUInteger lookupCount;
+ (void)reset;
@end

@implementation MSIDDPoPRefreshWPJUtil

static NSUInteger MSIDDPoPRefreshWPJLookupCount = 0;

+ (NSUInteger)lookupCount
{
    return MSIDDPoPRefreshWPJLookupCount;
}

+ (void)reset
{
    MSIDDPoPRefreshWPJLookupCount = 0;
}

+ (MSIDWPJKeyPairWithCert *)getWPJKeysWithTenantId:(__unused NSString *)tenantId
                                            context:(__unused id<MSIDRequestContext>)context
{
    MSIDDPoPRefreshWPJLookupCount++;
    return [MSIDDPoPRefreshWPJMetadata new];
}

@end

@interface MSIDDPoPRefreshSerializedBoundToken : MSIDBoundRefreshToken
@property (nonatomic) MSIDBoundRefreshTokenRedemptionParameters *redemptionParameters;
@property (nonatomic) NSDictionary *serializedPayload;
@property (nonatomic) NSUInteger serializationCount;
@property (nonatomic, copy) void (^requestPrepared)(NSString *jwt);
@end

@implementation MSIDDPoPRefreshSerializedBoundToken

- (NSString *)getTokenRedemptionJwtForTenantId:(__unused NSString *)tenantId
                     tokenRedemptionParameters:(MSIDBoundRefreshTokenRedemptionParameters *)parameters
                                       context:(__unused id<MSIDRequestContext>)context
                                     jweCrypto:(MSIDJWECrypto *__autoreleasing *)jweCrypto
                                         error:(__unused NSError *__autoreleasing *)error
{
    self.serializationCount++;
    self.redemptionParameters = parameters;
    NSMutableDictionary *payload = parameters.jsonDictionary;
    payload[MSID_OAUTH2_REFRESH_TOKEN] = self.refreshToken;
    self.serializedPayload = payload;
    // Stub session signing/encryption only; the builder and payload serialization remain real.
    NSString *jwt = [NSString stringWithFormat:@"%@.%@.session-signing-stub",
                     [@{@"alg": @"test-session-stub", @"typ": @"JWT"} msidBase64UrlJson],
                     [payload msidBase64UrlJson]];
    if (jweCrypto)
    {
        *jweCrypto = nil;
    }
    if (self.requestPrepared)
    {
        self.requestPrepared(jwt);
    }
    return jwt;
}

@end

@interface MSIDDPoPRefreshValidator : MSIDDefaultTokenResponseValidator
@property (nonatomic) NSError *validationError;
@end

@implementation MSIDDPoPRefreshValidator

- (MSIDTokenResult *)validateTokenResponse:(MSIDTokenResponse *)response
                              oauthFactory:(MSIDOauth2Factory *)factory
                             configuration:(MSIDConfiguration *)configuration
                            requestAccount:(MSIDAccountIdentifier *)account
                             correlationID:(NSUUID *)correlationID
                                     error:(NSError *__autoreleasing *)error
{
    MSIDTokenResult *result = [super validateTokenResponse:response
                                             oauthFactory:factory
                                            configuration:configuration
                                           requestAccount:account
                                            correlationID:correlationID
                                                    error:error];
    if (!result && error)
    {
        self.validationError = *error;
    }
    return result;
}

@end

@interface MSIDDPoPRefreshRequest : MSIDDefaultSilentTokenRequest
@property (nonatomic) NSMutableArray<NSString *> *redemptions;
@property (nonatomic) NSUInteger familyLookupCount;
@end

@implementation MSIDDPoPRefreshRequest

- (MSIDRefreshToken *)familyRefreshTokenWithError:(NSError *__autoreleasing *)error
{
    self.familyLookupCount++;
    return [super familyRefreshTokenWithError:error];
}

- (void)redeemAccessTokenWith:(MSIDBaseToken<MSIDRefreshableToken> *)refreshToken
              completionBlock:(MSIDRequestCompletionBlock)completionBlock
{
    [self.redemptions addObject:refreshToken.refreshToken];
    [super redeemAccessTokenWith:refreshToken completionBlock:completionBlock];
}

@end

@interface MSIDDPoPRefreshProvider : MSIDDefaultTokenRequestProvider
@property (nonatomic) MSIDDPoPRefreshRequest *lastRequest;
@property (nonatomic) NSUInteger interactiveRequestCount;
@property (nonatomic) NSError *interactiveError;
@end

@implementation MSIDDPoPRefreshProvider

- (MSIDSilentTokenRequest *)silentTokenRequestWithParameters:(MSIDRequestParameters *)parameters
                                               forceRefresh:(BOOL)forceRefresh
{
    self.lastRequest = [[MSIDDPoPRefreshRequest alloc] initWithRequestParameters:parameters
                                                                 forceRefresh:forceRefresh
                                                                 oauthFactory:self.oauthFactory
                                                       tokenResponseValidator:self.tokenResponseValidator
                                                                   tokenCache:self.tokenCache
                                                         accountMetadataCache:self.accountMetadataCache];
    self.lastRequest.redemptions = [NSMutableArray new];
    return self.lastRequest;
}

- (id<MSIDInteractiveRequestControlling>)interactiveTokenRequestWithParameters:(MSIDInteractiveTokenRequestParameters *)parameters
{
    self.interactiveRequestCount++;
    MSIDTestTokenRequestProvider *provider = [[MSIDTestTokenRequestProvider alloc] initWithTestResponse:nil
                                                                                            testError:self.interactiveError
                                                                                testWebMSAuthResponse:nil];
    return [provider interactiveTokenRequestWithParameters:parameters];
}

@end

@interface MSIDDPoPRefreshFallback : NSObject <MSIDRequestControlling>
@property (nonatomic) NSUInteger invocationCount;
@property (nonatomic) NSError *error;
@end

@implementation MSIDDPoPRefreshFallback

- (void)acquireToken:(MSIDRequestCompletionBlock)completionBlock
{
    self.invocationCount++;
    completionBlock(nil, self.error);
}

@end

@interface MSIDSilentController (DPoPRefreshTests)
@property (nonatomic, readonly) MSIDSilentTokenRequest *currentRequest;
@end

@interface MSIDDPoPRefreshRecoveryTests : XCTestCase
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlights;
@property (nonatomic) NSString *previousApiVersion;
@property (nonatomic) MSIDFlightManagerMockProvider *flights;
@property (nonatomic) MSIDInteractiveTokenRequestParameters *parameters;
@property (nonatomic) MSIDDPoPRefreshCacheAccessor *cache;
@property (nonatomic) MSIDDPoPRefreshValidator *validator;
@property (nonatomic) MSIDDPoPRefreshProvider *provider;
@property (nonatomic) MSIDIntuneEnrollmentIdsCache *previousEnrollmentCache;
@end

@implementation MSIDDPoPRefreshRecoveryTests

- (void)setUp
{
    [super setUp];
    self.previousFlights = MSIDFlightManager.sharedInstance.flightProvider;
    self.flights = [MSIDFlightManagerMockProvider new];
    self.flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                       MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = self.flights;
    self.previousApiVersion = MSIDAADNetworkConfiguration.defaultConfiguration.aadApiVersion;
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:@"v2.0" forKey:@"aadApiVersion"];
    self.previousEnrollmentCache = MSIDIntuneEnrollmentIdsCache.sharedCache;
    MSIDIntuneEnrollmentIdsCache.sharedCache = [[MSIDIntuneEnrollmentIdsCache alloc] initWithDataSource:[MSIDIntuneInMemoryCacheDataSource new]];
    [MSIDDPoPRefreshWPJUtil reset];

    MSIDDIContainer *container = MSIDDIContainer.sharedInstance;
    [container reset];
    [container registerClass:MSIDURLSessionManager.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.URLCache = nil;
        configuration.HTTPCookieStorage = nil;
        configuration.URLCredentialStorage = nil;
        return [[MSIDURLSessionManager alloc] initWithConfiguration:configuration delegate:nil delegateQueue:nil];
    }];
    [container registerClass:NSURLCache.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return [[NSURLCache alloc] initWithMemoryCapacity:0 diskCapacity:0 diskPath:nil];
    }];
    [container registerClass:MSIDAADV2Oauth2Factory.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return MSIDDPoPRefreshBoundFactory.class;
    }];
}

- (void)tearDown
{
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    [MSIDTestURLSession clearResponses];
    [MSIDAadAuthorityCache.sharedInstance removeAllObjects];
    [MSIDAuthority.openIdConfigurationCache removeAllObjects];
    [MSIDLRUCache.sharedInstance removeAllObjects:nil];
    [MSIDDIContainer.sharedInstance reset];
    [MSIDDPoPRefreshWPJUtil reset];
    MSIDIntuneEnrollmentIdsCache.sharedCache = self.previousEnrollmentCache;
    MSIDFlightManager.sharedInstance.flightProvider = self.previousFlights;
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:self.previousApiVersion forKey:@"aadApiVersion"];
    [super tearDown];
}

- (MSIDAuthenticationScheme *)dpopScheme
{
    return [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJLZXktWCJ9"
    }];
}

- (void)prepareWithScheme:(MSIDAuthenticationScheme *)scheme appToken:(BOOL)appToken familyToken:(BOOL)familyToken
{
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    [MSIDAadAuthorityCache.sharedInstance removeAllObjects];
    [MSIDAuthority.openIdConfigurationCache removeAllObjects];
    [MSIDLRUCache.sharedInstance removeAllObjects:nil];
    self.parameters = [MSIDInteractiveTokenRequestParameters new];
    self.parameters.authority = [DEFAULT_TEST_AUTHORITY_GUID aadAuthority];
    self.parameters.clientId = @"my_client_id";
    self.parameters.redirectUri = @"my_redirect_uri";
    self.parameters.target = @"user.read tasks.read";
    self.parameters.oidcScope = @"openid profile offline_access";
    self.parameters.correlationId = NSUUID.UUID;
    self.parameters.telemetryRequestId = NSUUID.UUID.UUIDString;
    self.parameters.requestType = MSIDRequestLocalType;
    self.parameters.authScheme = scheme;
    self.parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                             homeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID];
    MSIDTestCacheDataSource *dataSource = [MSIDTestCacheDataSource new];
    self.cache = [[MSIDDPoPRefreshCacheAccessor alloc] initWithDataSource:dataSource otherCacheAccessors:nil];
    self.validator = [MSIDDPoPRefreshValidator new];
    self.provider = [[MSIDDPoPRefreshProvider alloc] initWithOauthFactory:[MSIDAADV2Oauth2Factory new]
                                                        defaultAccessor:self.cache
                                                accountMetadataAccessor:[[MSIDAccountMetadataCacheAccessor alloc] initWithDataSource:dataSource]
                                                 tokenResponseValidator:self.validator];
    self.provider.interactiveError = MSIDCreateError(MSIDErrorDomain, MSIDErrorUserCancel, @"Synthetic browser boundary.",
                                                     nil, nil, nil, self.parameters.correlationId, nil, NO);
    if (appToken)
    {
        [self saveRefreshToken:@"app-refresh" familyId:nil];
    }
    if (familyToken)
    {
        [self saveRefreshToken:@"family-refresh" familyId:MSID_DEFAULT_FAMILY_ID];
    }
    [MSIDTestURLSession addResponse:[MSIDTestURLResponse discoveryResponseForAuthority:DEFAULT_TEST_AUTHORITY_GUID]];
}

- (MSIDRefreshToken *)saveRefreshToken:(NSString *)secret familyId:(NSString *)familyId
{
    return [self saveRefreshToken:secret familyId:familyId storageEnvironment:nil];
}

- (MSIDRefreshToken *)saveRefreshToken:(NSString *)secret
                              familyId:(NSString *)familyId
                    storageEnvironment:(NSString *)storageEnvironment
{
    MSIDRefreshToken *token = [MSIDRefreshToken new];
    token.environment = self.parameters.authority.environment;
    token.storageEnvironment = storageEnvironment;
    token.clientId = self.parameters.clientId;
    token.accountIdentifier = self.parameters.accountIdentifier;
    token.refreshToken = secret;
    token.familyId = familyId;
    NSError *error = nil;
    XCTAssertTrue([self.cache saveToken:token context:self.parameters error:&error]);
    XCTAssertNil(error);
    return token;
}

- (NSDictionary *)successResponse
{
    NSMutableDictionary *response = [[MSIDTestURLResponse tokenResponseWithAT:@"new-access-token"
                                                                  responseRT:@"new-refresh-token"
                                                                  responseID:nil
                                                               responseScope:self.parameters.target
                                                          responseClientInfo:nil
                                                                   expiresIn:@"3600"
                                                                        foci:nil
                                                                extExpiresIn:nil] mutableCopy];
    response[MSID_OAUTH2_TOKEN_TYPE] = self.parameters.authScheme.tokenType ?: @"Bearer";
    if (self.parameters.authScheme.authScheme == MSIDAuthSchemeDPoP)
    {
        response[MSID_OAUTH2_REQUEST_CONFIRMATION] = @"Key-X";
    }
    return response;
}

- (NSMutableDictionary *)cacheableResponse
{
    NSMutableDictionary *response = [self.successResponse mutableCopy];
    response[MSID_OAUTH2_ID_TOKEN] = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                            subject:@"sub"
                                                                          givenName:@"Test"
                                                                         familyName:@"User"
                                                                               name:@"Test Name"
                                                                            version:@"2.0"
                                                                                tid:DEFAULT_TEST_UTID];
    response[MSID_OAUTH2_CLIENT_INFO] = [@{@"uid": DEFAULT_TEST_UID, @"utid": DEFAULT_TEST_UTID} msidBase64UrlJson];
    return response;
}

- (MSIDAccessToken *)saveResponseInCache:(NSDictionary *)json
{
    NSError *error = nil;
    MSIDTokenResponse *response = [self.provider.oauthFactory tokenResponseFromJSON:json context:self.parameters error:&error];
    XCTAssertNotNil(response);
    XCTAssertNil(error);
    XCTAssertTrue([self.cache saveTokensWithConfiguration:self.parameters.msidConfiguration
                                                response:response
                                                 factory:self.provider.oauthFactory
                                                 context:self.parameters
                                                   error:&error]);
    XCTAssertNil(error);
    MSIDAccessToken *token = [self.cache getAccessTokenForAccount:self.parameters.accountIdentifier
                                                  configuration:self.parameters.msidConfiguration
                                                        context:self.parameters
                                                          error:&error];
    XCTAssertNotNil(token);
    XCTAssertNil(error);
    return token;
}

- (MSIDConfiguration *)siblingConfiguration
{
    MSIDConfiguration *configuration = [self.parameters.msidConfiguration copy];
    configuration.authScheme = [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: [@{@"kid": @"key-x"} msidBase64UrlJson]
    }];
    return configuration;
}

- (void)saveSiblingAccessToken
{
    MSIDConfiguration *configuration = self.siblingConfiguration;
    MSIDAccessToken *token = configuration.authScheme.accessToken;
    token.environment = configuration.authority.environment;
    token.realm = configuration.authority.realm;
    token.clientId = configuration.clientId;
    token.accountIdentifier = self.parameters.accountIdentifier;
    token.scopes = [NSOrderedSet orderedSetWithArray:[self.parameters.target componentsSeparatedByString:@" "]];
    token.accessToken = @"sibling-key-access-token";
    token.expiresOn = [NSDate dateWithTimeIntervalSinceNow:3600];
    NSError *error = nil;
    XCTAssertTrue([self.cache saveToken:token context:self.parameters error:&error]);
    XCTAssertNil(error);
}

- (void)assertSiblingPreservedInCache:(MSIDDefaultTokenCacheAccessor *)cache
{
    NSError *error = nil;
    MSIDAccessToken *token = [cache getAccessTokenForAccount:self.parameters.accountIdentifier
                                             configuration:self.siblingConfiguration
                                                   context:self.parameters
                                                     error:&error];
    XCTAssertNotNil(token);
    XCTAssertNil(error);
    XCTAssertEqualObjects(token.accessToken, @"sibling-key-access-token");
    XCTAssertEqualObjects(token.kid, @"key-x");
}

- (void)useBoundRefreshToken
{
    MSIDRefreshToken *regular = [self saveRefreshToken:@"bound-refresh" familyId:nil];
    self.cache.boundToken = [[MSIDBoundRefreshToken alloc] initWithRefreshToken:regular boundDeviceId:@"fixture-device"];
    [self saveRefreshToken:@"app-refresh" familyId:nil];
}

- (void)addResponse:(NSDictionary *)json forRefreshToken:(NSString *)refreshToken
{
    [self addResponse:json forRefreshToken:refreshToken responseCode:json[@"error"] ? 400 : 200];
}

- (void)addResponse:(NSDictionary *)json forRefreshToken:(NSString *)refreshToken responseCode:(NSInteger)responseCode
{
    NSMutableDictionary *body = [@{
        @"client_id": self.parameters.clientId,
        @"scope": self.parameters.allTokenRequestScopes,
        @"grant_type": @"refresh_token",
        @"refresh_token": refreshToken,
        @"redirect_uri": self.parameters.redirectUri,
        @"client_info": @"1"
    } mutableCopy];
    if (self.parameters.extraTokenRequestParameters)
    {
        [body addEntriesFromDictionary:self.parameters.extraTokenRequestParameters];
    }
    [body addEntriesFromDictionary:self.parameters.authScheme.tokenEndpointParameters];
    NSMutableDictionary *headers = [[MSIDTestURLResponse msidDefaultRequestHeaders] mutableCopy];
    headers[@"Content-Type"] = @"application/x-www-form-urlencoded";
    MSIDTestURLResponse *response = [MSIDTestURLResponse requestURLString:DEFAULT_TEST_TOKEN_ENDPOINT_GUID
                                                         requestHeaders:headers
                                                      requestParamsBody:body
                                                      responseURLString:DEFAULT_TEST_TOKEN_ENDPOINT_GUID
                                                           responseCode:responseCode
                                                       httpHeaderFields:@{MSID_CLIENT_DATA_HEADER_KEY: @"refresh-diagnostics"}
                                                       dictionaryAsJSON:json];
    [response->_requestHeaders removeObjectForKey:@"Content-Length"];
    [MSIDTestURLSession addResponse:response];
}

- (void)addOidcAndResponse:(NSDictionary *)json forRefreshToken:(NSString *)refreshToken
{
    [MSIDTestURLSession addResponse:[MSIDTestURLResponse oidcResponseForAuthority:DEFAULT_TEST_AUTHORITY_GUID]];
    [self addResponse:json forRefreshToken:refreshToken];
}

- (void)addBoundResponse:(NSDictionary *)json requestJwt:(NSString *)jwt
{
    NSMutableDictionary *headers = [[MSIDTestURLResponse msidDefaultRequestHeaders] mutableCopy];
    headers[@"Content-Type"] = @"application/x-www-form-urlencoded";
    MSIDTestURLResponse *response = [MSIDTestURLResponse requestURLString:DEFAULT_TEST_TOKEN_ENDPOINT_GUID
                                                         requestHeaders:headers
                                                      requestParamsBody:@{@"client_info": @"1",
                                                                          @"grant_type": @"urn:ietf:params:oauth:grant-type:jwt-bearer",
                                                                          @"request": jwt}
                                                      responseURLString:DEFAULT_TEST_TOKEN_ENDPOINT_GUID
                                                           responseCode:200
                                                       httpHeaderFields:nil
                                                       dictionaryAsJSON:json];
    [response->_requestHeaders removeObjectForKey:@"Content-Length"];
    [MSIDTestURLSession addResponse:response];
}

- (NSError *)executeController:(id<MSIDRequestControlling>)controller
{
    XCTestExpectation *completion = [self expectationWithDescription:@"real refresh completion"];
    completion.assertForOverFulfill = YES;
    __block NSUInteger completions = 0;
    __block NSError *resultError = nil;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
    {
        completions++;
        XCTAssertNil(result);
        resultError = error;
        [completion fulfill];
    }];
    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertEqual(completions, 1U);
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    return resultError;
}

- (MSIDSilentController *)silentControllerWithForceRefresh:(BOOL)forceRefresh fallback:(id<MSIDRequestControlling>)fallback
{
    NSError *error = nil;
    MSIDSilentController *controller = [[MSIDSilentController alloc] initWithRequestParameters:self.parameters
                                                                               forceRefresh:forceRefresh
                                                                       tokenRequestProvider:self.provider
                                                              fallbackInteractiveController:fallback
                                                                                      error:&error];
    XCTAssertNotNil(controller);
    XCTAssertNil(error);
    return controller;
}

- (MSIDTokenResult *)acquireSuccessfulTokenWithController:(MSIDSilentController *)controller
                                     expectedAccessToken:(NSString *)accessToken
                                        extendedLifetime:(BOOL)extendedLifetime
{
    XCTestExpectation *completion = [self expectationWithDescription:@"successful bound-key acquisition"];
    completion.assertForOverFulfill = YES;
    __block NSUInteger completions = 0;
    __block MSIDTokenResult *tokenResult = nil;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
    {
        completions++;
        tokenResult = result;
        XCTAssertNotNil(result);
        XCTAssertNil(error);
        XCTAssertEqualObjects(result.accessToken.accessToken, accessToken);
        XCTAssertEqualObjects(result.accessToken.tokenType, MSID_OAUTH2_DPOP);
        XCTAssertEqualObjects(result.accessToken.kid, @"Key-X");
        XCTAssertEqual(result.extendedLifeTimeToken, extendedLifetime);
        [completion fulfill];
    }];
    [self waitForExpectations:@[completion] timeout:5];
    XCTAssertEqual(completions, 1U);
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    XCTAssertNil(controller.currentRequest);
    return tokenResult;
}

- (void)testFamilyRefresh_whenDPoPIsAccepted_shouldPreserveBindingAcrossCacheReopen
{
    [self prepareWithScheme:self.dpopScheme appToken:NO familyToken:NO];
    [self saveRefreshToken:@"family-refresh" familyId:MSID_DEFAULT_FAMILY_ID storageEnvironment:@"login.windows.net"];
    self.parameters.extraTokenRequestParameters = @{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJLZXktWCJ9",
        @"custom": @"family-parity"
    };
    [self saveSiblingAccessToken];
    NSMutableDictionary *response = self.cacheableResponse;
    response[MSID_OAUTH2_ACCESS_TOKEN] = @"family-issued-raw-access-token";
    response[MSID_OAUTH2_REFRESH_TOKEN] = @"rotated-family-refresh";
    response[@"foci"] = MSID_DEFAULT_FAMILY_ID;
    [self addOidcAndResponse:response forRefreshToken:@"family-refresh"];
    MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:nil];
    MSIDTokenResult *result = [self acquireSuccessfulTokenWithController:controller
                                                   expectedAccessToken:@"family-issued-raw-access-token"
                                                      extendedLifetime:NO];

    XCTAssertEqualObjects(result.refreshToken.refreshToken, @"rotated-family-refresh");
    XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"family-refresh"]));
    XCTAssertEqual(self.provider.lastRequest.familyLookupCount, 1U);
    XCTAssertEqual(self.provider.interactiveRequestCount, 0U);
    MSIDDefaultTokenCacheAccessor *reopened = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:self.cache.accountCredentialCache.dataSource
                                                                                otherCacheAccessors:nil];
    NSError *error = nil;
    MSIDAccessToken *cached = [reopened getAccessTokenForAccount:self.parameters.accountIdentifier
                                                 configuration:self.parameters.msidConfiguration
                                                       context:self.parameters
                                                         error:&error];
    XCTAssertNotNil(cached);
    XCTAssertNil(error);
    XCTAssertEqualObjects(cached.accessToken, result.accessToken.accessToken);
    XCTAssertEqualObjects(cached.tokenType, MSID_OAUTH2_DPOP);
    XCTAssertEqualObjects(cached.kid, @"Key-X");
    MSIDRefreshToken *familyToken = [reopened getRefreshTokenWithAccount:self.parameters.accountIdentifier
                                                               familyId:MSID_DEFAULT_FAMILY_ID
                                                          configuration:self.parameters.msidConfiguration
                                                                context:self.parameters
                                                                  error:&error];
    XCTAssertNotNil(familyToken);
    XCTAssertNil(error);
    XCTAssertEqualObjects(familyToken.refreshToken, @"rotated-family-refresh");
    XCTAssertNil(familyToken.tokenCacheItem.kid);
    [self assertSiblingPreservedInCache:reopened];
}

- (void)testBoundRefresh_whenRealBuilderSerializesDPoP_shouldPreserveBindingAndRejectInvalidResults
{
    [MSIDDIContainer.sharedInstance registerClass:MSIDAADV2Oauth2Factory.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id { return MSIDAADV2Oauth2Factory.class; }];
    [MSIDDIContainer.sharedInstance registerClass:MSIDWorkPlaceJoinUtil.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id { return MSIDDPoPRefreshWPJUtil.class; }];
    for (NSDictionary *overrides in @[@{}, @{MSID_OAUTH2_TOKEN_TYPE: @"Bearer"},
                                     @{MSID_OAUTH2_REQUEST_CONFIRMATION: @"other-key"}])
    {
        [MSIDDPoPRefreshWPJUtil reset];
        [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:YES];
        self.parameters.extraTokenRequestParameters = @{
            MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
            MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJLZXktWCJ9",
            @"custom": @"bart-parity"
        };
        [self saveSiblingAccessToken];
        MSIDRefreshToken *regular = [self saveRefreshToken:@"bound-refresh" familyId:nil];
        MSIDDPoPRefreshSerializedBoundToken *boundToken = [[MSIDDPoPRefreshSerializedBoundToken alloc] initWithRefreshToken:regular
                                                                                                         boundDeviceId:@"fixture-device"];
        self.cache.boundToken = boundToken;
        [self saveRefreshToken:@"app-refresh" familyId:nil];
        NSMutableDictionary *response = self.cacheableResponse;
        [response addEntriesFromDictionary:overrides];
        __block NSString *serializedJwt = nil;
        __weak MSIDDPoPRefreshRecoveryTests *weakSelf = self;
        boundToken.requestPrepared = ^(NSString *jwt)
        {
            serializedJwt = jwt;
            [weakSelf addBoundResponse:response requestJwt:jwt];
        };
        [MSIDTestURLSession addResponse:[MSIDTestURLResponse oidcResponseForAuthority:DEFAULT_TEST_AUTHORITY_GUID]];
        MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:nil];
        if (overrides.count == 0)
        {
            [self acquireSuccessfulTokenWithController:controller expectedAccessToken:@"new-access-token" extendedLifetime:NO];
        }
        else
        {
            NSError *error = [self executeController:controller];
            XCTAssertEqual(error, self.validator.validationError);
            XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
            XCTAssertFalse(self.provider.lastRequest.shouldSkipBoundAppRefreshTokenUsage);
            XCTAssertNil(controller.currentRequest);
            XCTAssertNil([self.cache getAccessTokenForAccount:self.parameters.accountIdentifier
                                                configuration:self.parameters.msidConfiguration
                                                      context:self.parameters
                                                        error:nil]);
        }
        boundToken.requestPrepared = nil;

        XCTAssertEqual(MSIDDPoPRefreshWPJUtil.lookupCount, 1U);
        XCTAssertEqual(boundToken.serializationCount, 1U);
        XCTAssertEqualObjects(boundToken.redemptionParameters.workplaceJoinInfo.certificateSubject, boundToken.boundDeviceId);
        NSArray<NSString *> *parts = [serializedJwt componentsSeparatedByString:@"."];
        XCTAssertEqual(parts.count, 3U);
        NSData *payloadData = [parts[1].msidBase64UrlDecode dataUsingEncoding:NSUTF8StringEncoding];
        NSError *error = nil;
        NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:payloadData options:0 error:&error];
        XCTAssertNotNil(payload);
        XCTAssertNil(error);
        XCTAssertEqualObjects(payload, boundToken.serializedPayload);
        XCTAssertEqualObjects(payload[MSID_OAUTH2_TOKEN_TYPE], MSID_OAUTH2_DPOP);
        XCTAssertEqualObjects(payload[MSID_OAUTH2_REQUEST_CONFIRMATION], @"eyJraWQiOiJLZXktWCJ9");
        XCTAssertEqualObjects(payload[@"custom"], @"bart-parity");
        XCTAssertEqualObjects(payload[MSID_OAUTH2_REFRESH_TOKEN], @"bound-refresh");
        XCTAssertEqualObjects(payload[MSID_OAUTH2_GRANT_TYPE], @"refresh_token");
        XCTAssertEqualObjects(payload[MSID_BOUND_RT_EXCHANGE], @1);
        XCTAssertEqualObjects(payload[MSID_OAUTH2_CLIENT_ID], self.parameters.clientId);
        XCTAssertEqualObjects(payload[@"aud"], DEFAULT_TEST_TOKEN_ENDPOINT_GUID);
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"bound-refresh"]));
        XCTAssertEqual(self.provider.lastRequest.familyLookupCount, 0U);
        XCTAssertEqual(self.provider.interactiveRequestCount, 0U);
        [self assertSiblingPreservedInCache:self.cache];
    }
}

- (void)testSilentDPoP_whenExpiryCrossesTheBuffer_shouldRefreshOnlyInsideAndPreserveSiblingKey
{
    for (NSNumber *insideBuffer in @[@NO, @YES])
    {
        [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:NO];
        self.parameters.tokenExpirationBuffer = 300;
        NSMutableDictionary *response = self.cacheableResponse;
        response[MSID_OAUTH2_ACCESS_TOKEN] = @"cached-bound-access-token";
        response[MSID_OAUTH2_REFRESH_TOKEN] = @"app-refresh";
        response[MSID_OAUTH2_EXPIRES_IN] = insideBuffer.boolValue ? @"270" : @"330";
        MSIDAccessToken *cached = [self saveResponseInCache:response];
        [self saveSiblingAccessToken];
        XCTAssertGreaterThan(cached.expiresOn.timeIntervalSinceNow, 0);
        if (insideBuffer.boolValue)
        {
            XCTAssertLessThan(cached.expiresOn.timeIntervalSinceNow, self.parameters.tokenExpirationBuffer);
            [self addOidcAndResponse:self.cacheableResponse forRefreshToken:@"app-refresh"];
        }
        else
        {
            XCTAssertGreaterThan(cached.expiresOn.timeIntervalSinceNow, self.parameters.tokenExpirationBuffer);
        }

        MSIDSilentController *controller = [self silentControllerWithForceRefresh:NO fallback:nil];
        NSString *expectedToken = insideBuffer.boolValue ? @"new-access-token" : @"cached-bound-access-token";
        [self acquireSuccessfulTokenWithController:controller expectedAccessToken:expectedToken extendedLifetime:NO];
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, insideBuffer.boolValue ? (@[@"app-refresh"]) : @[]);
        [self assertSiblingPreservedInCache:self.cache];
    }
}

- (void)testSilentDPoP_whenIssuerIsUnavailable_shouldRecoverOnlyTheRequestedKey
{
    for (NSString *mode in @[@"proactive", @"extended", @"wrong-key"])
    {
        [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:NO];
        self.parameters.extendedLifetimeEnabled = YES;
        BOOL proactive = [mode isEqualToString:@"proactive"];
        BOOL wrongKey = [mode isEqualToString:@"wrong-key"];
        NSMutableDictionary *response = self.cacheableResponse;
        response[MSID_OAUTH2_ACCESS_TOKEN] = @"outage-bound-access-token";
        response[MSID_OAUTH2_REFRESH_TOKEN] = @"app-refresh";
        response[MSID_OAUTH2_EXPIRES_IN] = proactive ? @"3600" : @"-1";
        response[@"ext_expires_in"] = @"3600";
        if (proactive)
        {
            response[@"refresh_in"] = @"-1";
        }
        MSIDAccessToken *cached = [self saveResponseInCache:response];
        [self saveSiblingAccessToken];
        if (wrongKey)
        {
            NSError *error = nil;
            XCTAssertTrue([self.cache removeToken:cached context:self.parameters error:&error]);
            XCTAssertNil(error);
        }
        else if (proactive)
        {
            XCTAssertTrue(cached.refreshNeeded);
            XCTAssertFalse([cached isExpiredWithExpiryBuffer:self.parameters.tokenExpirationBuffer]);
        }
        else
        {
            XCTAssertTrue([cached isExpiredWithExpiryBuffer:self.parameters.tokenExpirationBuffer]);
            XCTAssertTrue(cached.isExtendedLifetimeValid);
        }
        [MSIDTestURLSession addResponse:[MSIDTestURLResponse oidcResponseForAuthority:DEFAULT_TEST_AUTHORITY_GUID]];
        for (NSUInteger attempt = 0; attempt < 2; attempt++)
        {
            [self addResponse:@{@"error": @"temporarily_unavailable"} forRefreshToken:@"app-refresh" responseCode:500];
        }
        MSIDSilentController *controller = [self silentControllerWithForceRefresh:NO fallback:nil];
        if (wrongKey)
        {
            NSError *error = [self executeController:controller];
            XCTAssertNotNil(error);
            XCTAssertNotNil(error.userInfo[MSIDServerUnavailableStatusKey]);
            XCTAssertNil(controller.currentRequest);
        }
        else
        {
            [self acquireSuccessfulTokenWithController:controller
                                   expectedAccessToken:@"outage-bound-access-token"
                                      extendedLifetime:!proactive];
        }
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"app-refresh"]));
        [self assertSiblingPreservedInCache:self.cache];
    }
}

- (void)assertProofError:(NSString *)protocolError forceRefresh:(BOOL)forceRefresh familyToken:(BOOL)familyToken
{
    [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:familyToken];
    [self addOidcAndResponse:@{@"error": protocolError, @"error_description": @"Caller proof rejected.", @"suberror": @"proof-diagnostic"}
            forRefreshToken:@"app-refresh"];
    MSIDSilentController *controller = [self silentControllerWithForceRefresh:forceRefresh fallback:nil];
    NSError *error = [self executeController:controller];

    XCTAssertEqual(error, self.validator.validationError);
    XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
    XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
    XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], protocolError);
    XCTAssertEqualObjects(error.userInfo[MSID_CLIENT_DATA_RESPONSE], @"refresh-diagnostics");
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    XCTAssertEqualObjects(underlying.domain, MSIDOAuthErrorDomain);
    XCTAssertEqualObjects(underlying.userInfo[MSIDOAuthErrorKey], protocolError);
    XCTAssertEqualObjects(underlying.userInfo[MSIDOAuthSubErrorKey], @"proof-diagnostic");
    XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"app-refresh"]));
    XCTAssertEqual(self.provider.lastRequest.familyLookupCount, 0U);
    XCTAssertFalse(self.provider.lastRequest.shouldSkipBoundAppRefreshTokenUsage);
    XCTAssertNil(controller.currentRequest);
}

- (void)testRefresh_whenInvalidDPoPProofIsReturned_shouldPreserveOriginalError
{
    [self assertProofError:MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF forceRefresh:NO familyToken:NO];
    [self assertProofError:MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF forceRefresh:YES familyToken:NO];
}

- (void)testRefresh_whenDPoPNonceIsRequired_shouldPreserveOriginalError
{
    [self assertProofError:MSID_OAUTH2_ERROR_USE_DPOP_NONCE forceRefresh:NO familyToken:NO];
    [self assertProofError:MSID_OAUTH2_ERROR_USE_DPOP_NONCE forceRefresh:YES familyToken:NO];
}

- (void)testRefresh_whenTerminalDPoPErrorHasFamilyToken_shouldNotRedeemIt
{
    for (NSString *protocolError in @[MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, MSID_OAUTH2_ERROR_USE_DPOP_NONCE])
    {
        [self assertProofError:protocolError forceRefresh:YES familyToken:YES];
    }
}

- (void)testFamilyRefresh_whenDPoPProofIsRejected_shouldNotWrapOrFallback
{
    for (NSString *protocolError in @[MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, MSID_OAUTH2_ERROR_USE_DPOP_NONCE])
    {
        [self prepareWithScheme:self.dpopScheme appToken:NO familyToken:YES];
        [self addOidcAndResponse:@{@"error": protocolError} forRefreshToken:@"family-refresh"];
        MSIDDPoPRefreshFallback *fallback = [MSIDDPoPRefreshFallback new];
        fallback.error = self.provider.interactiveError;
        MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:fallback];
        NSError *error = [self executeController:controller];

        XCTAssertEqual(error, self.validator.validationError);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"family-refresh"]));
        XCTAssertEqual(fallback.invocationCount, 0U);
        XCTAssertNil(controller.currentRequest);
    }
}

- (void)testAutomaticInteractive_whenDPoPProofIsRejected_shouldNotOpenBrowser
{
    for (NSString *protocolError in @[MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, MSID_OAUTH2_ERROR_USE_DPOP_NONCE])
    {
        [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:NO];
        [self addOidcAndResponse:@{@"error": protocolError} forRefreshToken:@"app-refresh"];
        self.parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
        NSError *factoryError = nil;
        id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory interactiveControllerForParameters:self.parameters
                                                                                         tokenRequestProvider:self.provider
                                                                                                        error:&factoryError];
        XCTAssertNotNil(controller);
        XCTAssertNil(factoryError);
        NSError *error = [self executeController:controller];

        XCTAssertEqual(error, self.validator.validationError);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertEqual(self.provider.interactiveRequestCount, 0U);
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"app-refresh"]));
    }
}

- (void)testBoundRefresh_whenDPoPProofIsRejected_shouldNotRetryOrFallback
{
    for (NSString *protocolError in @[MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF, MSID_OAUTH2_ERROR_USE_DPOP_NONCE])
    {
        [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:YES];
        [self useBoundRefreshToken];
        [self addOidcAndResponse:@{@"error": protocolError} forRefreshToken:@"bound-refresh"];
        MSIDDPoPRefreshFallback *fallback = [MSIDDPoPRefreshFallback new];
        fallback.error = self.provider.interactiveError;
        MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:fallback];
        NSError *error = [self executeController:controller];

        XCTAssertEqual(error, self.validator.validationError);
        XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"bound-refresh"]));
        XCTAssertFalse(self.provider.lastRequest.shouldSkipBoundAppRefreshTokenUsage);
        XCTAssertEqual(self.provider.lastRequest.familyLookupCount, 0U);
        XCTAssertEqual(fallback.invocationCount, 0U);
        XCTAssertNil(controller.currentRequest);
    }
}

- (void)testRefresh_whenDPoPBindingOrTypeIsInvalid_shouldNotRetryOrFallback
{
    for (NSNumber *bound in @[@NO, @YES])
    {
        for (NSDictionary *overrides in @[@{MSID_OAUTH2_REQUEST_CONFIRMATION: @"different-key"},
                                          @{MSID_OAUTH2_TOKEN_TYPE: @"Bearer"}])
        {
            [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:YES];
            if (bound.boolValue)
            {
                [self useBoundRefreshToken];
            }
            NSString *expectedToken = bound.boolValue ? @"bound-refresh" : @"app-refresh";
            NSMutableDictionary *response = [self.successResponse mutableCopy];
            [response addEntriesFromDictionary:overrides];
            [self addOidcAndResponse:response forRefreshToken:expectedToken];
            MSIDDPoPRefreshFallback *fallback = [MSIDDPoPRefreshFallback new];
            fallback.error = self.provider.interactiveError;
            MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:fallback];
            NSError *error = [self executeController:controller];

            XCTAssertEqual(error, self.validator.validationError);
            XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
            XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
            XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[expectedToken]));
            XCTAssertFalse(self.provider.lastRequest.shouldSkipBoundAppRefreshTokenUsage);
            XCTAssertEqual(self.provider.lastRequest.familyLookupCount, 0U);
            XCTAssertEqual(fallback.invocationCount, 0U);
            XCTAssertNil(controller.currentRequest);
        }
    }
}

- (void)testRefresh_whenLegacySchemeProofErrorOccurs_shouldRetainFamilyRecoveryAndFallback
{
    MSIDAuthenticationSchemePop *pop = [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_POP,
        MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJLZXktWCJ9"
    }];
    for (MSIDAuthenticationScheme *scheme in @[[MSIDAuthenticationScheme new], pop])
    {
        [self prepareWithScheme:scheme appToken:YES familyToken:YES];
        [self addOidcAndResponse:@{@"error": MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF} forRefreshToken:@"app-refresh"];
        [self addResponse:@{@"error": @"invalid_grant", @"suberror": @"consent_required"} forRefreshToken:@"family-refresh"];
        MSIDDPoPRefreshFallback *fallback = [MSIDDPoPRefreshFallback new];
        fallback.error = self.provider.interactiveError;
        MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:fallback];
        NSError *error = [self executeController:controller];

        XCTAssertEqual(error, fallback.error);
        XCTAssertEqual(fallback.invocationCount, 1U);
        XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"app-refresh", @"family-refresh"]));
        XCTAssertNil(controller.currentRequest);
    }
}

- (void)testAutomaticInteractive_whenDPoPNeedsConsent_shouldRetainBrowserRecovery
{
    [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:NO];
    [self addOidcAndResponse:@{@"error": @"invalid_grant", @"suberror": @"consent_required"} forRefreshToken:@"app-refresh"];
    self.parameters.uiBehaviorType = MSIDUIBehaviorAutoType;
    NSError *factoryError = nil;
    id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory interactiveControllerForParameters:self.parameters
                                                                                     tokenRequestProvider:self.provider
                                                                                                    error:&factoryError];
    XCTAssertNotNil(controller);
    XCTAssertNil(factoryError);

    XCTAssertEqual([self executeController:controller], self.provider.interactiveError);
    XCTAssertEqual(self.provider.interactiveRequestCount, 1U);
}

- (void)testBoundRefresh_whenDPoPGrantFailsNonterminally_shouldRetryRegularToken
{
    [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:NO];
    [self useBoundRefreshToken];
    [self addOidcAndResponse:@{@"error": @"invalid_client"} forRefreshToken:@"bound-refresh"];
    [self addResponse:self.successResponse forRefreshToken:@"app-refresh"];
    MSIDSilentController *controller = [self silentControllerWithForceRefresh:YES fallback:nil];
    XCTestExpectation *completion = [self expectationWithDescription:@"regular RT recovery"];
    completion.assertForOverFulfill = YES;
    __block NSUInteger completions = 0;
    [controller acquireToken:^(MSIDTokenResult *result, NSError *error)
    {
        completions++;
        XCTAssertNotNil(result);
        XCTAssertNil(error);
        XCTAssertEqualObjects(result.accessToken.tokenType, MSID_OAUTH2_DPOP);
        XCTAssertEqualObjects(result.accessToken.kid, @"Key-X");
        [completion fulfill];
    }];
    [self waitForExpectations:@[completion] timeout:1];
    XCTAssertEqual(completions, 1U);
    XCTAssertEqualObjects(self.provider.lastRequest.redemptions, (@[@"bound-refresh", @"app-refresh"]));
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    XCTAssertNil(controller.currentRequest);
}

- (void)testRefresh_whenParityIsDisabled_shouldNotRedeemLocalToken
{
    self.flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                       MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO};
    [self prepareWithScheme:self.dpopScheme appToken:YES familyToken:YES];
    NSError *factoryError = nil;
    id<MSIDRequestControlling> controller = [MSIDRequestControllerFactory silentControllerForParameters:self.parameters
                                                                                         forceRefresh:YES
                                                                                          skipLocalRt:MSIDSilentControllerForceUsingLocalRt
                                                                                 tokenRequestProvider:self.provider
                                                                                                error:&factoryError];
    XCTAssertNotNil(controller);
    XCTAssertNil(factoryError);
    NSError *error = [self executeController:controller];

    XCTAssertEqual(error.code, MSIDErrorInteractionRequired);
    XCTAssertEqual(self.provider.lastRequest.redemptions.count, 0U);
    XCTAssertTrue(self.provider.lastRequest.skipLocalRt);
}

@end
