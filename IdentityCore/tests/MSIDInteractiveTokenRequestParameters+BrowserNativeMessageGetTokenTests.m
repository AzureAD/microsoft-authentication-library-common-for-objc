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
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.
//
//------------------------------------------------------------------------------

#import <XCTest/XCTest.h>
#import "MSIDInteractiveTokenRequestParameters+BrowserNativeMessageGetToken.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDAADAuthority.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDClaimsRequest.h"
#import "MSIDIndividualClaimRequest.h"
#import "MSIDIndividualClaimRequestAdditionalInfo.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAccessTokenDPoP.h"
#import "MSIDAccessToken.h"
#import "MSIDConfiguration.h"
#import "MSIDBrokerOperationBrowserNativeMessageRequest.h"
#import "MSIDBrokerOperationBrowserNativeMessageResponse.h"
#import "MSIDBrokerOperationInteractiveTokenRequest.h"
#import "MSIDBrokerOperationSilentTokenRequest.h"
#import "MSIDBrokerOperationTokenResponse.h"
#import "MSIDBrowserNativeMessageGetTokenResponse.h"
#import "MSIDBrowserNativeMessageGetSupportedContractsResponse.h"
#import "MSIDJsonSerializableFactory.h"
#import "MSIDJsonSerializableTypes.h"
#import "MSIDTokenResponseValidator.h"
#import "MSIDTokenResult.h"
#import "MSIDAADV2Oauth2Factory.h"
#import "MSIDAADV2TokenResponse.h"
#import "MSIDTestCacheDataSource.h"
#import "MSIDDefaultTokenCacheAccessor.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "NSString+MSIDExtensions.h"
#import "NSDictionary+MSIDExtensions.h"
#import "MSIDSSOTokenResponseHandler.h"

@interface MSIDInteractiveTokenRequestParametersBrowserNativeMessageGetTokenTests : XCTestCase

@end

static BOOL MSIDBrowserFillInMemoryTransportKey(MSIDBrokerOperationRequest *request, id<MSIDRequestContext> context)
{
    request.brokerKey = @"existing-in-memory-native-transport-key";
    request.protocolVersion = 4;
    request.correlationId = context.correlationId;
    return YES;
}

@interface MSIDBrowserDPoPInteractiveRequest : MSIDBrokerOperationInteractiveTokenRequest
@end

@implementation MSIDBrowserDPoPInteractiveRequest
+ (BOOL)fillRequest:(MSIDBrokerOperationRequest *)request
 keychainAccessGroup:(__unused NSString *)keychainAccessGroup
     clientMetadata:(__unused NSDictionary *)clientMetadata
clientBrokerKeyCapabilityNotSupported:(__unused BOOL)clientBrokerKeyCapabilityNotSupported
            context:(id<MSIDRequestContext>)context
{
    return MSIDBrowserFillInMemoryTransportKey(request, context);
}
@end

@interface MSIDBrowserDPoPSilentRequest : MSIDBrokerOperationSilentTokenRequest
@end

@implementation MSIDBrowserDPoPSilentRequest
+ (BOOL)fillRequest:(MSIDBrokerOperationRequest *)request
 keychainAccessGroup:(__unused NSString *)keychainAccessGroup
     clientMetadata:(__unused NSDictionary *)clientMetadata
clientBrokerKeyCapabilityNotSupported:(__unused BOOL)clientBrokerKeyCapabilityNotSupported
            context:(id<MSIDRequestContext>)context
{
    return MSIDBrowserFillInMemoryTransportKey(request, context);
}
@end

@interface MSIDBrowserDPoPIntegrationTests : XCTestCase
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlightProvider;
@property (nonatomic) MSIDFlightManagerMockProvider *flightProvider;
@property (nonatomic) MSIDDefaultTokenCacheAccessor *cache;
@end

@implementation MSIDBrowserDPoPIntegrationTests

- (void)setUp
{
    [super setUp];
    self.previousFlightProvider = MSIDFlightManager.sharedInstance.flightProvider;
    self.flightProvider = [MSIDFlightManagerMockProvider new];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                              MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = self.flightProvider;
    self.cache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:[MSIDTestCacheDataSource new] otherCacheAccessors:nil];
}

- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = self.previousFlightProvider;
    [super tearDown];
}

- (MSIDBrowserNativeMessageGetTokenRequest *)browserRequestForKey:(NSString *)key type:(NSString *)type
{
    NSString *confirmation = [[NSString stringWithFormat:@"{ \"kid\": \"%@\", \"xms_ksl\": \"sw\" }", key] msidBase64UrlEncode];
    NSDictionary *payload = @{@"method": @"GetToken",
                               @"sender": @"https://contoso.com",
                               @"request": @{@"clientId": @"browser-client",
                                             @"redirectUri": @"https://contoso.com/auth",
                                             @"scope": @"user.read openid profile offline_access",
                                             @"accountId": @"uid.utid",
                                             @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
                                             @"nonce": @"browser-nonce",
                                             @"state": @"opaque-browser-state",
                                             @"tokenType": type,
                                             @"reqCnf": confirmation,
                                             @"extraParameters": @{@"custom": @"value"}}};
    NSDictionary *envelope = @{@"broker_key": @"existing-in-memory-native-transport-key",
                                @"msg_protocol_ver": @"4",
                                @"payload": [payload msidJSONSerializeWithContext:nil]};
    NSError *error = nil;
    MSIDBrokerOperationBrowserNativeMessageRequest *nativeEnvelope =
    [[MSIDBrokerOperationBrowserNativeMessageRequest alloc] initWithJSONDictionary:envelope error:&error];
    XCTAssertNotNil(nativeEnvelope);
    XCTAssertNil(error);
    XCTAssertEqual([MSIDJsonSerializableFactory createFromJSONDictionary:nativeEnvelope.payloadJson
                                                               classType:nativeEnvelope.method
                                                       assertKindOfClass:MSIDBrowserNativeMessageGetTokenRequest.class
                                                                   error:&error].class,
                   MSIDBrowserNativeMessageGetTokenRequest.class);
    XCTAssertNil(error);
    return [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:nativeEnvelope.payloadJson error:&error];
}

- (MSIDInteractiveTokenRequestParameters *)parametersForRequest:(MSIDBrowserNativeMessageGetTokenRequest *)request
{
    NSError *error = nil;
    MSIDInteractiveTokenRequestParameters *parameters =
    [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                 requestType:MSIDRequestLocalType
                                               boundAppRefreshTokenRequested:NO
                                                       correlationIdOverride:nil
                                                                       error:&error];
    XCTAssertNotNil(parameters);
    XCTAssertNil(error);
    return parameters;
}

- (MSIDAADV2TokenResponse *)responseForType:(NSString *)type key:(NSString *)key rawToken:(NSString *)rawToken
{
    return [self responseForType:type key:key rawToken:rawToken scope:@"user.read openid profile"];
}

- (MSIDAADV2TokenResponse *)responseForType:(NSString *)type key:(NSString *)key rawToken:(NSString *)rawToken scope:(NSString *)scope
{
    NSMutableDictionary *json = [@{@"access_token": rawToken,
                                   @"scope": scope,
                                   @"expires_in": @"3600",
                                   @"client_info": [@"{\"uid\":\"uid\",\"utid\":\"utid\"}" msidBase64UrlEncode]} mutableCopy];
    json[@"token_type"] = type;
    json[@"req_cnf"] = key;
    return [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:json error:nil];
}

- (void)testBrowserDPoP_whenNativeFactoriesSerializeBothRoutes_shouldPreserveConfigurationAndRequestContext
{
    MSIDBrowserNativeMessageGetTokenRequest *browser = [self browserRequestForKey:@"Key-X" type:@"DPoP"];
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:browser];
    MSIDBrokerOperationInteractiveTokenRequest *interactive =
    [MSIDBrowserDPoPInteractiveRequest tokenRequestWithParameters:parameters providerType:MSIDProviderTypeAADV2
                                                  enrollmentIds:nil mamResources:nil requestSentDate:[NSDate date]];
    MSIDBrokerOperationSilentTokenRequest *silent =
    [MSIDBrowserDPoPSilentRequest tokenRequestWithParameters:parameters providerType:MSIDProviderTypeAADV2
                                             enrollmentIds:nil mamResources:nil requestSentDate:[NSDate date]];
    for (MSIDBrokerOperationTokenRequest *native in @[interactive, silent])
    {
        NSDictionary *json = native.jsonDictionary;
        XCTAssertNotNil(json);
        NSError *error = nil;
        MSIDConfiguration *restored = [[MSIDConfiguration alloc] initWithJSONDictionary:json error:&error];
        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        XCTAssertEqual(restored.authScheme.class, MSIDAuthenticationSchemeDPoP.class);
        XCTAssertEqualObjects(restored.authScheme.tokenEndpointParameters, parameters.authScheme.tokenEndpointParameters);
        XCTAssertEqualObjects(restored.authScheme.accessToken.kid, @"Key-X");
        XCTAssertEqualObjects(json[@"token_type"], @"DPoP");
        XCTAssertEqualObjects(json[@"req_cnf"], browser.authScheme.tokenEndpointParameters[@"req_cnf"]);
        XCTAssertEqualObjects(native.nonce, @"browser-nonce");
        XCTAssertEqualObjects(native.webPageUri, @"https://contoso.com");
        XCTAssertEqualObjects(native.correlationId, browser.correlationId);
        XCTAssertEqualObjects(native.extraQueryParameters[@"custom"], @"value");
        XCTAssertEqual(native.requestType, 0);
        XCTAssertNil(json[@"requestType"]);
        XCTAssertNil(json[@"DPoP"]);
    }
}

- (void)testBrowserDPoP_whenValidatedFreshThenCached_shouldPreserveRawTokenAndIsolateSchemeAndExactKey
{
    MSIDTokenResponseValidator *validator = [MSIDTokenResponseValidator new];
    MSIDAADV2Oauth2Factory *factory = [MSIDAADV2Oauth2Factory new];
    NSArray<NSDictionary *> *bindings = @[@{@"type": @"DPoP", @"key": @"Key-X", @"raw": @"opaque+first/token"},
                                          @{@"type": @"DPoP", @"key": @"key-x", @"raw": @"opaque+second/token"},
                                          @{@"type": @"Pop", @"key": @"Key-X", @"raw": @"opaque+legacy/token"}];
    for (NSDictionary *binding in bindings)
    {
        MSIDBrowserNativeMessageGetTokenRequest *request = [self browserRequestForKey:binding[@"key"] type:binding[@"type"]];
        MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
        MSIDAADV2TokenResponse *wire = [self responseForType:binding[@"type"] key:nil rawToken:binding[@"raw"]];
        NSError *error = nil;
        MSIDTokenResult *validated = [validator validateAndSaveTokenResponse:wire oauthFactory:factory tokenCache:self.cache
                                                       accountMetadataCache:nil requestParameters:parameters saveSSOStateOnly:NO error:&error];
        XCTAssertNotNil(validated, @"%@", error);
        XCTAssertNil(error);
        XCTAssertEqualObjects(validated.accessToken.accessToken, binding[@"raw"]);
        if ([binding[@"type"] isEqualToString:@"DPoP"])
        {
            XCTAssertEqual(validated.accessToken.class, MSIDAccessTokenDPoP.class);
            for (NSNumber *sanitize in @[@NO, @YES])
            {
                self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                    MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
                    MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: sanitize};
                MSIDBrowserNativeMessageGetTokenResponse *fresh =
                [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:validated
                                                                                state:request.state fallbackRequestAccountUpn:nil];
                XCTAssertEqualObjects(fresh.jsonDictionary[@"access_token"], binding[@"raw"]);
                XCTAssertEqualObjects(fresh.jsonDictionary[@"token_type"], @"DPoP");
                XCTAssertNil(fresh.jsonDictionary[@"token_binding_key_id"]);
            }
        }
    }
    for (NSDictionary *binding in bindings)
    {
        MSIDBrowserNativeMessageGetTokenRequest *request = [self browserRequestForKey:binding[@"key"] type:binding[@"type"]];
        MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
        NSError *error = nil;
        MSIDAccessToken *cached = [self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration context:parameters error:&error];
        XCTAssertNotNil(cached, @"%@", error);
        XCTAssertNil(error);
        XCTAssertEqualObjects(cached.accessToken, binding[@"raw"]);
        XCTAssertEqualObjects(cached.kid, binding[@"key"]);
        MSIDTokenResult *result = [MSIDTokenResult new];
        result.accessToken = cached;
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:request.state fallbackRequestAccountUpn:nil];
        MSIDBrokerOperationBrowserNativeMessageResponse *nativeResponse =
        [[MSIDBrokerOperationBrowserNativeMessageResponse alloc] initWithDeviceInfo:nil];
        nativeResponse.success = YES;
        nativeResponse.operation = MSIDBrokerOperationBrowserNativeMessageRequest.operation;
        nativeResponse.payload = [response.jsonDictionary msidJSONSerializeWithContext:nil];
        XCTAssertNotNil(nativeResponse.jsonDictionary);
        MSIDBrokerOperationBrowserNativeMessageResponse *restored =
        [[MSIDBrokerOperationBrowserNativeMessageResponse alloc] initWithJSONDictionary:nativeResponse.jsonDictionary error:&error];
        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        NSDictionary *payload = [NSDictionary msidDictionaryFromJSONString:restored.payload];
        XCTAssertEqualObjects(payload[@"access_token"], binding[@"raw"]);
        XCTAssertEqualObjects(payload[@"token_type"], binding[@"type"]);
        XCTAssertEqualObjects(payload[@"state"], @"opaque-browser-state");
        XCTAssertNil(payload[@"refresh_token"]);
    }
}

- (void)testBrowserDPoP_whenNativeTypeOrKeyIsWrong_shouldRejectBeforeCaching
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self browserRequestForKey:@"Key-X" type:@"DPoP"];
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
    MSIDTokenResponseValidator *validator = [MSIDTokenResponseValidator new];
    for (NSDictionary *binding in @[@{@"type": @"Bearer", @"key": @"Key-X"},
                                    @{@"type": @"Pop", @"key": @"Key-X"},
                                    @{@"type": @"", @"key": @"Key-X"},
                                    @{@"type": @"DPoP", @"key": @"key-x"},
                                    @{@"type": @"DPoP", @"key": @""}])
    {
        MSIDAADV2TokenResponse *wire = [self responseForType:binding[@"type"] key:binding[@"key"] rawToken:@"must-not-be-cached"];
        NSError *error = nil;
        XCTAssertNil([validator validateAndSaveTokenResponse:wire oauthFactory:[MSIDAADV2Oauth2Factory new] tokenCache:self.cache
                                       accountMetadataCache:nil requestParameters:parameters saveSSOStateOnly:NO error:&error]);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
        XCTAssertNil([self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration context:parameters error:nil]);
    }
}

- (void)testSSOResponse_whenOptionalAdditionalDPoPIsInvalid_shouldContinueValidPrimaryWithoutCachingAdditional
{
    for (NSString *type in @[@"DPoP", @"Bearer", @"Pop"])
    {
        MSIDBrowserNativeMessageGetTokenRequest *request = [self browserRequestForKey:@"Key-X" type:type];
        MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
        for (NSNumber *wrongKey in @[@NO, @YES])
        {
            if (wrongKey.boolValue && ![type isEqualToString:@"DPoP"])
            {
                continue;
            }
            self.cache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:[MSIDTestCacheDataSource new] otherCacheAccessors:nil];
            NSString *wrongType = [type isEqualToString:@"DPoP"] ? @"Bearer" : @"DPoP";
            MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
            operation.tokenResponse = [self responseForType:type key:@"Key-X" rawToken:@"valid-primary"];
            operation.additionalTokenResponse = [self responseForType:wrongKey.boolValue ? type : wrongType
                                                                  key:wrongKey.boolValue ? @"key-x" : @"Key-X"
                                                             rawToken:@"invalid-additional" scope:@"scope.additional"];
            __block NSUInteger completions = 0;
            [[MSIDSSOTokenResponseHandler new] handleOperationResponse:operation requestParameters:parameters
                tokenResponseValidator:[MSIDTokenResponseValidator new] oauthFactory:[MSIDAADV2Oauth2Factory new]
                tokenCache:self.cache accountMetadataCache:nil validateAccount:NO error:nil
                completionBlock:^(MSIDTokenResult *result, NSError *error)
            {
                completions++;
                XCTAssertNil(error);
                XCTAssertEqualObjects(result.accessToken.accessToken, @"valid-primary");
            }];
            XCTAssertEqual(completions, 1U);
            XCTAssertEqualObjects([self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration context:nil error:nil].accessToken, @"valid-primary");
            MSIDConfiguration *additional = [[MSIDConfiguration alloc] initWithAuthority:parameters.authority
                redirectUri:parameters.redirectUri clientId:parameters.clientId target:@"scope.additional"];
            additional.authScheme = [parameters.authScheme copy];
            XCTAssertNil([self.cache getAccessTokenForAccount:request.accountId configuration:additional context:nil error:nil]);
            XCTAssertEqual([self.cache allTokensWithContext:nil error:nil].count, 1U, @"primary=%@ wrongKey=%@", type, wrongKey);
        }
    }
}

- (void)testSSOResponse_whenPrimaryDPoPIsInvalid_shouldNotReturnAttachedAdditionalAsSuccess
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self browserRequestForKey:@"Key-X" type:@"DPoP"];
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
    for (NSString *primaryType in @[@"Bearer", @"DPoP"])
    {
        self.cache = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:[MSIDTestCacheDataSource new] otherCacheAccessors:nil];
        MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
        operation.tokenResponse = [self responseForType:primaryType key:@"key-x" rawToken:@"invalid-primary"];
        operation.additionalTokenResponse = [self responseForType:@"DPoP" key:@"Key-X" rawToken:@"valid-additional" scope:@"scope.additional"];
        __block NSUInteger completions = 0;
        [[MSIDSSOTokenResponseHandler new] handleOperationResponse:operation requestParameters:parameters
            tokenResponseValidator:[MSIDTokenResponseValidator new] oauthFactory:[MSIDAADV2Oauth2Factory new]
            tokenCache:self.cache accountMetadataCache:nil validateAccount:NO error:nil
            completionBlock:^(MSIDTokenResult *result, NSError *error)
        {
            completions++;
            XCTAssertNil(result);
            XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertNil([self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration context:nil error:nil]);
        MSIDConfiguration *additional = [[MSIDConfiguration alloc] initWithAuthority:parameters.authority
            redirectUri:parameters.redirectUri clientId:parameters.clientId target:@"scope.additional"];
        additional.authScheme = [parameters.authScheme copy];
        XCTAssertEqualObjects([self.cache getAccessTokenForAccount:request.accountId configuration:additional context:nil error:nil].accessToken, @"valid-additional");
    }
}

- (void)testBrowserDPoP_whenIssuerRequiresCallerProof_shouldRemainTerminalWithOriginalProtocolDetails
{
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:[self browserRequestForKey:@"Key-X" type:@"DPoP"]];
    for (NSString *protocolError in @[@"invalid_dpop_proof", @"use_dpop_nonce"])
    {
        MSIDAADV2TokenResponse *wire = [[MSIDAADV2TokenResponse alloc]
            initWithJSONDictionary:@{@"error": protocolError, @"error_description": @"Issuer requires its proof-bound profile."} error:nil];
        NSError *error = nil;
        XCTAssertNil([[MSIDTokenResponseValidator new] validateTokenResponse:wire oauthFactory:[MSIDAADV2Oauth2Factory new]
                                                              configuration:parameters.msidConfiguration requestAccount:parameters.accountIdentifier
                                                              correlationID:parameters.correlationId error:&error]);
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], protocolError);
        XCTAssertNotNil(error.userInfo[NSUnderlyingErrorKey]);
    }
}

- (void)testBrowserDPoP_whenMethodOrSenderIsInvalid_shouldNotCreateTokenRequest
{
    NSError *error = nil;
    XCTAssertNil([MSIDJsonSerializableFactory createFromJSONDictionary:@{@"method": @"UnsupportedGetToken"}
                                                              classType:@"UnsupportedGetToken"
                                                      assertKindOfClass:MSIDBrowserNativeMessageGetTokenRequest.class error:&error]);
    XCTAssertNotNil(error);
    error = nil;
    XCTAssertNil(([MSIDJsonSerializableFactory createFromJSONDictionary:@{@"method": @"GetCookies", @"sender": @"https://contoso.com", @"uri": @"https://contoso.com"}
                                                              classType:@"GetCookies"
                                                      assertKindOfClass:MSIDBrowserNativeMessageGetTokenRequest.class error:&error]));
    XCTAssertNotNil(error);
    error = nil;
    XCTAssertNil(([[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:@{@"sender": @1, @"request": @{@"tokenType": @"DPoP"}} error:&error]));
    XCTAssertNotNil(error);
}

- (MSIDBrowserNativeMessageGetTokenRequest *)negotiatedL1BrowserRequest
{
    NSString *confirmation = [@"{\"kid\":\"Key-X\",\"xms_ksl\":\"sw\"}" msidBase64UrlEncode];
    NSDictionary *payload = @{@"method": @"GetToken", @"sender": @"https://contoso.com",
        @"request": @{@"clientId": @"browser-client", @"redirectUri": @"https://contoso.com/auth",
                       @"scope": @"user.read openid profile offline_access", @"accountId": @"uid.utid",
                       @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
                       @"nonce": @"browser-nonce", @"state": @"opaque-browser-state",
                       @"tokenType": @"dpop+proof", @"preferBinding": @"attested", @"reqCnf": confirmation,
                       @"extraParameters": @{@"token_type": @"dpop+proof", @"req_cnf": confirmation,
                                              @"tokenType": @"dpop+proof", @"reqCnf": confirmation,
                                              @"preferBinding": @"attested", @"custom": @"value"}}};
    NSDictionary *envelope = @{@"broker_key": @"existing-in-memory-native-transport-key",
                                @"msg_protocol_ver": @"4", @"payload": [payload msidJSONSerializeWithContext:nil]};
    NSError *error = nil;
    MSIDBrokerOperationBrowserNativeMessageRequest *native =
    [[MSIDBrokerOperationBrowserNativeMessageRequest alloc] initWithJSONDictionary:envelope error:&error];
    XCTAssertNotNil(native);
    XCTAssertNil(error);
    MSIDBrowserNativeMessageGetTokenRequest *request =
    [MSIDJsonSerializableFactory createFromJSONDictionary:native.payloadJson classType:native.method
                                      assertKindOfClass:MSIDBrowserNativeMessageGetTokenRequest.class error:&error];
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    return request;
}

- (void)testBrowserDPoPL1_whenPublishedSDKRequestMapsAndSerializes_shouldUseOnlyCallerDPoPGrantAndCanonicalResponse
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.negotiatedL1BrowserRequest;
    NSDictionary *originalExtras = [request.extraParameters copy];
    NSString *confirmation = request.dpopL1AuthScheme.tokenEndpointParameters[@"req_cnf"];
    request.authScheme = [MSIDAuthenticationScheme new];
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
    XCTAssertEqualObjects(parameters.extraURLQueryParameters, (@{@"custom": @"value"}));
    XCTAssertEqualObjects(request.extraParameters, originalExtras);
    XCTAssertEqual(parameters.authScheme.class, MSIDAuthenticationSchemeDPoP.class);
    XCTAssertEqualObjects(parameters.authScheme.tokenEndpointParameters,
                          (@{@"token_type": @"DPoP", @"req_cnf": confirmation}));
    NSArray<MSIDBrokerOperationTokenRequest *> *nativeRequests = @[
        [MSIDBrowserDPoPInteractiveRequest tokenRequestWithParameters:parameters providerType:MSIDProviderTypeAADV2
                                                       enrollmentIds:nil mamResources:nil requestSentDate:[NSDate date]],
        [MSIDBrowserDPoPSilentRequest tokenRequestWithParameters:parameters providerType:MSIDProviderTypeAADV2
                                                  enrollmentIds:nil mamResources:nil requestSentDate:[NSDate date]]
    ];
    for (MSIDBrokerOperationTokenRequest *native in nativeRequests)
    {
        XCTAssertEqualObjects(native.jsonDictionary[@"token_type"], @"DPoP");
        XCTAssertEqualObjects(native.jsonDictionary[@"req_cnf"], confirmation);
        XCTAssertEqualObjects(native.extraQueryParameters, (@{@"custom": @"value"}));
        XCTAssertEqualObjects(native.nonce, @"browser-nonce");
        XCTAssertEqualObjects(native.webPageUri, @"https://contoso.com");
        XCTAssertEqualObjects(native.correlationId, request.correlationId);
        XCTAssertNil(native.jsonDictionary[@"preferBinding"]);
        XCTAssertNil(native.jsonDictionary[@"DPoP"]);
    }

    MSIDAADV2TokenResponse *wire = [self responseForType:@"DPoP" key:nil rawToken:@"raw-l1-fresh-and-cached"];
    NSError *error = nil;
    MSIDTokenResult *fresh = [[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:wire
        oauthFactory:[MSIDAADV2Oauth2Factory new] tokenCache:self.cache accountMetadataCache:nil
        requestParameters:parameters saveSSOStateOnly:NO error:&error];
    XCTAssertNotNil(fresh);
    XCTAssertNil(error);
    MSIDTokenResult *cached = [MSIDTokenResult new];
    cached.accessToken = [self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration
                                                     context:parameters error:&error];
    XCTAssertNotNil(cached.accessToken);
    XCTAssertNil(error);
    for (MSIDTokenResult *result in @[fresh, cached])
    {
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result request:request
                                                  fallbackRequestAccountUpn:nil error:&error];
        XCTAssertNotNil(response);
        XCTAssertNil(error);
        MSIDBrokerOperationBrowserNativeMessageResponse *native =
        [[MSIDBrokerOperationBrowserNativeMessageResponse alloc] initWithDeviceInfo:nil];
        native.success = YES;
        native.operation = MSIDBrokerOperationBrowserNativeMessageRequest.operation;
        native.payload = [response.jsonDictionary msidJSONSerializeWithContext:nil];
        MSIDBrokerOperationBrowserNativeMessageResponse *restored =
        [[MSIDBrokerOperationBrowserNativeMessageResponse alloc] initWithJSONDictionary:native.jsonDictionary error:&error];
        XCTAssertNotNil(restored);
        XCTAssertNil(error);
        NSDictionary *json = [NSDictionary msidDictionaryFromJSONString:restored.payload];
        XCTAssertEqualObjects(json[@"access_token"], @"raw-l1-fresh-and-cached");
        XCTAssertEqualObjects(json[@"properties"][@"token_type"], @"DPoP");
        XCTAssertEqualObjects(json[@"properties"][@"binding_attested"], @"False");
        XCTAssertEqualObjects(json[@"state"], @"opaque-browser-state");
        XCTAssertNil(json[@"token_type"]);
        XCTAssertNil(json[@"refresh_token"]);
        XCTAssertNil(json[@"properties"][@"DPoP"]);
        XCTAssertEqualObjects(result.accessToken.kid, @"Key-X");
    }
}

- (void)testBrowserDPoPL1_whenIssuerReturnsAnotherTypeOrExactKey_shouldRejectBeforeCachingWithoutDowngrade
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.negotiatedL1BrowserRequest;
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
    for (NSDictionary *binding in @[@{@"type": @"Bearer", @"key": @"Key-X"},
                                    @{@"type": @"Pop", @"key": @"Key-X"},
                                    @{@"type": @"DPoP", @"key": @"key-x"}])
    {
        MSIDAADV2TokenResponse *wire = [self responseForType:binding[@"type"] key:binding[@"key"] rawToken:@"must-not-cache"];
        NSError *error = nil;
        XCTAssertNil([[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:wire oauthFactory:[MSIDAADV2Oauth2Factory new]
            tokenCache:self.cache accountMetadataCache:nil requestParameters:parameters saveSSOStateOnly:NO error:&error]);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
        XCTAssertNil([self.cache getAccessTokenForAccount:request.accountId configuration:parameters.msidConfiguration context:parameters error:nil]);
        XCTAssertEqualObjects(parameters.authScheme.tokenEndpointParameters[@"token_type"], @"DPoP");
    }
}

- (void)testBrowserDPoPL1_whenVerifiedInnerOperationRoundTripsFactory_shouldKeepNegotiationAndActualReturnedKey
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.negotiatedL1BrowserRequest;
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersForRequest:request];
    NSError *error = nil;
    MSIDTokenResult *verified = [[MSIDTokenResponseValidator new] validateAndSaveTokenResponse:
        [self responseForType:@"DPoP" key:nil rawToken:@"raw-verified-native-l1"]
        oauthFactory:[MSIDAADV2Oauth2Factory new] tokenCache:self.cache accountMetadataCache:nil
        requestParameters:parameters saveSSOStateOnly:NO error:&error];
    XCTAssertNotNil(verified);
    XCTAssertNil(error);
    MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
    operation.success = YES;
    operation.operation = @"login";
    operation.authority = request.authority;
    operation.tokenResponse = [self responseForType:verified.accessToken.tokenType key:verified.accessToken.kid
                                           rawToken:verified.accessToken.accessToken];
    MSIDBrokerOperationTokenResponse *restored =
    [MSIDJsonSerializableFactory createFromJSONDictionary:operation.jsonDictionary
                                               classType:MSIDBrokerOperationTokenResponse.responseType
                                       assertKindOfClass:MSIDBrokerOperationTokenResponse.class error:&error];
    XCTAssertNotNil(restored);
    XCTAssertNil(error);
    XCTAssertEqualObjects(restored.tokenResponse.requestConf, verified.accessToken.kid);
    request.authScheme = [MSIDAuthenticationScheme new];
    MSIDBrowserNativeMessageGetTokenResponse *browser =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:restored request:request error:&error];
    XCTAssertNotNil(browser);
    XCTAssertNil(error);
    NSDictionary *json = browser.jsonDictionary;
    XCTAssertEqualObjects(json[@"access_token"], @"raw-verified-native-l1");
    XCTAssertEqualObjects(json[@"properties"][@"token_type"], @"DPoP");
    XCTAssertEqualObjects(json[@"properties"][@"binding_attested"], @"False");
    XCTAssertEqualObjects(json[@"state"], @"opaque-browser-state");
    XCTAssertNil(json[@"token_type"]);
    XCTAssertNil(json[@"refresh_token"]);
    XCTAssertNil(json[@"properties"][@"DPoP"]);
}

@end

@implementation MSIDInteractiveTokenRequestParametersBrowserNativeMessageGetTokenTests

- (MSIDBrowserNativeMessageGetTokenRequest *)request
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [MSIDBrowserNativeMessageGetTokenRequest new];
    request.authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common"]
                                                    rawTenant:nil
                                                      context:nil
                                                        error:nil];
    request.authScheme = [MSIDAuthenticationScheme new];
    request.clientId = @"parent-client";
    request.redirectUri = @"parent://redirect";
    request.scopes = @"User.Read OPENID profile offline_access user.read";
    request.accountId = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"user@contoso.com"
                                                              homeAccountId:@"uid.utid"];
    request.prompt = MSIDPromptTypeConsent;
    request.loginHint = @"hint@contoso.com";
    request.claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"access_token": @{}}
                                                                        error:nil];
    request.nonce = @"nonce";
    request.instanceAware = YES;
    request.sender = [NSURL URLWithString:@"https://contoso.com/page"];
    request.platformSequence = @"browser|1,broker|2";
    request.extraParameters = @{@"custom": @"value",
                                @"child_client_id": @"child-client",
                                @"child_redirect_uri": @"child://redirect"};
    request.correlationId = [NSUUID UUID];
    return request;
}

- (void)testRequestParametersWithRequest_copiesAndTransformsCompleteRequest
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self request];
    NSDictionary *claimsJson = @{@"id_token": @{@"xms_agvs": @{@"value": @0, @"additionalProperties": @[@"target-one"]}}};
    request.claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJson error:nil];
    XCTAssertNotNil(request.claimsRequest);
    NSUUID *correlationOverride = [NSUUID UUID];
    NSError *error = nil;

    MSIDInteractiveTokenRequestParameters *parameters =
    [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                                requestType:MSIDRequestBrokeredType
                                                            boundAppRefreshTokenRequested:YES
                                                                       correlationIdOverride:correlationOverride
                                                                                     error:&error];

    XCTAssertNotNil(parameters);
    XCTAssertNil(error);
    XCTAssertEqualObjects(parameters.target, @"user.read");
    XCTAssertEqualObjects(parameters.oidcScope, @"openid profile offline_access");
    XCTAssertEqualObjects(parameters.clientId, @"child-client");
    XCTAssertEqualObjects(parameters.redirectUri, @"child://redirect");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerClientId, @"parent-client");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerRedirectUri, @"parent://redirect");
    XCTAssertEqualObjects(parameters.extraURLQueryParameters, @{@"custom": @"value"});
    XCTAssertEqual(parameters.authScheme, request.authScheme);
    XCTAssertEqual(parameters.authority, request.authority);
    XCTAssertEqual(parameters.accountIdentifier, request.accountId);
    XCTAssertEqual(parameters.promptType, request.prompt);
    XCTAssertEqualObjects(parameters.loginHint, request.loginHint);
    XCTAssertNotEqual(parameters.claimsRequest, request.claimsRequest);
    XCTAssertEqualObjects(parameters.claimsRequest.jsonDictionary, request.claimsRequest.jsonDictionary);
    XCTAssertEqualObjects(parameters.claimsRequest.jsonDictionary, claimsJson);
    XCTAssertEqualObjects(parameters.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"one"]);
    XCTAssertEqualObjects(parameters.nonce, request.nonce);
    XCTAssertTrue(parameters.instanceAware);
    XCTAssertEqualObjects(parameters.webPageUri, request.sender.absoluteString);
    XCTAssertEqualObjects(parameters.platformSequence, request.platformSequence);
    XCTAssertTrue(parameters.allowAnyExtraURLQueryParameters);
    XCTAssertTrue(parameters.ignoreScopeValidation);
    XCTAssertTrue(parameters.bypassRedirectURIValidation);
    XCTAssertEqual(parameters.requestType, MSIDRequestBrokeredType);
    XCTAssertTrue(parameters.isBoundAppRefreshTokenRequested);
    XCTAssertEqualObjects(parameters.correlationId, correlationOverride);

    MSIDIndividualClaimRequestAdditionalInfo *requestInfo =
    [request.claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo;
    requestInfo.value = @1;
    requestInfo.additionalProperties = @[@"target-two"];
    XCTAssertEqualObjects(parameters.claimsRequest.jsonDictionary, claimsJson);
    XCTAssertEqualObjects(parameters.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"one"]);
    XCTAssertEqualObjects(request.claimsRequest.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"two"]);

    MSIDIndividualClaimRequestAdditionalInfo *operationInfo =
    [parameters.claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo;
    operationInfo.value = @2;
    operationInfo.additionalProperties = @[@"target-three"];
    XCTAssertEqualObjects(requestInfo.value, @1);
    XCTAssertEqualObjects(requestInfo.additionalProperties, @[@"target-two"]);
    XCTAssertEqualObjects(parameters.claimsRequest.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"three"]);
    XCTAssertEqualObjects(parameters.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"one"]);
}

- (void)testRequestParametersWithRequest_unpairedChildParameter_isForwardedWithoutNesting
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self request];
    request.extraParameters = @{@"child_client_id": @"child-client", @"custom": @"value"};

    MSIDInteractiveTokenRequestParameters *parameters =
    [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                                requestType:MSIDRequestLocalType
                                                            boundAppRefreshTokenRequested:NO
                                                                       correlationIdOverride:nil
                                                                                     error:nil];

    XCTAssertEqualObjects(parameters.clientId, @"parent-client");
    XCTAssertEqualObjects(parameters.redirectUri, @"parent://redirect");
    XCTAssertNil(parameters.nestedAuthBrokerClientId);
    XCTAssertNil(parameters.nestedAuthBrokerRedirectUri);
    XCTAssertEqualObjects(parameters.extraURLQueryParameters, request.extraParameters);
    XCTAssertEqual(parameters.requestType, MSIDRequestLocalType);
    XCTAssertFalse(parameters.isBoundAppRefreshTokenRequested);
    XCTAssertEqualObjects(parameters.correlationId, request.correlationId);
}

- (void)testRequestParametersWithRequest_missingAuthority_returnsError
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self request];
    request.authority = nil;
    NSError *error = nil;

    MSIDInteractiveTokenRequestParameters *parameters =
    [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                                requestType:MSIDRequestLocalType
                                                            boundAppRefreshTokenRequested:NO
                                                                       correlationIdOverride:nil
                                                                                     error:&error];

    XCTAssertNil(parameters);
    XCTAssertNotNil(error);
}

- (void)testRequestParametersWithRequest_preservesParsedPopAuthenticationScheme
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [self request];
    NSDictionary *schemeParameters = @{MSID_OAUTH2_TOKEN_TYPE: @"Pop",
                                       MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJraWQifQ"};
    request.authScheme = [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:schemeParameters];
    NSError *error = nil;

    MSIDInteractiveTokenRequestParameters *parameters =
    [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                                requestType:MSIDRequestLocalType
                                                            boundAppRefreshTokenRequested:NO
                                                                       correlationIdOverride:nil
                                                                                     error:&error];

    XCTAssertNotNil(parameters);
    XCTAssertNil(error);
    XCTAssertEqual(parameters.authScheme, request.authScheme);
    XCTAssertEqual(parameters.authScheme.authScheme, MSIDAuthSchemePop);
    XCTAssertEqualObjects(parameters.authScheme.schemeParameters[MSID_OAUTH2_TOKEN_TYPE], @"Pop");
    XCTAssertEqualObjects(parameters.authScheme.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION], @"eyJraWQiOiJraWQifQ");
}

@end
