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


#import <XCTest/XCTest.h>
#import "MSIDBrowserNativeMessageGetTokenResponse.h"
#import "MSIDBrokerOperationTokenResponse.h"
#import "MSIDAADV2TokenResponse.h"
#import "MSIDTestIdTokenUtil.h"
#import "MSIDTokenResponse.h"
#import "MSIDTestIdentifiers.h"
#import "MSIDTokenResult.h"
#import "MSIDAccessToken.h"
#import "MSIDAccount.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDConstants.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAccessTokenDPoP.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"

@interface MSIDTokenResponseMock : MSIDTokenResponse

@property (nonatomic) NSDictionary *responseJson;
@property (nonatomic) BOOL returnNilAccounUpn;
@property (nonatomic) NSString *accountUpnToReturn;

@end

@implementation MSIDTokenResponseMock

- (NSString *)accountUpn
{
    if (self.returnNilAccounUpn) return nil;

    if (self.accountUpnToReturn) return self.accountUpnToReturn;
    
    return [super accountUpn];
}

- (NSDictionary *)jsonDictionary
{
    return self.responseJson;
}

@end

@interface MSIDBrowserNativeMessageGetTokenResponseTests : XCTestCase

@end

@implementation MSIDBrowserNativeMessageGetTokenResponseTests

- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = nil;
    [super tearDown];
}

- (MSIDTokenResult *)tokenResultWithTokenResponse:(MSIDTokenResponse *)tokenResponse
{
    MSIDTokenResult *result = [MSIDTokenResult new];
    result.tokenResponse = tokenResponse;
    return result;
}

- (void)testResponseType_shouldBeGenericResponse
{
    // We don't use this operation directly, it is wrapped by "BrokerOperationBrowserNativeMessage" operation, so we don't care about response type and return generic response.
    XCTAssertEqualObjects(@"operation_generic_response", [MSIDBrowserNativeMessageGetTokenResponse responseType]);
}

- (void)testInitWithTokenResult_whenNoAccessTokenOrTokenResponse_shouldReturnNil
{
    MSIDTokenResult *result = [MSIDTokenResult new];
    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                                          state:nil
                                                                      fallbackRequestAccountUpn:nil];

    XCTAssertNil(response);
}

- (void)testJsonDictionary_whenPayloadExist_shouldBeCorrect
{
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                  subject:DEFAULT_TEST_ID_TOKEN_SUBJECT];
    
    NSDictionary *jsonInput = @{@"id_token": idToken};
    
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:jsonInput error:nil];
    tokenResponseMock.responseJson = @{@"some_key": @"some_value"};
    
    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                                          state:@"1234"
                                                                      fallbackRequestAccountUpn:nil];
    
    __auto_type expectedJson = @{
        @"account": @{
            @"id": tokenResponseMock.accountIdentifier,
            @"userName": tokenResponseMock.idTokenObj.username
        },
        @"properties": @{
            @"UPN": tokenResponseMock.idTokenObj.username
        },
        @"state": @"1234",
        @"some_key": @"some_value"
    };
    
    XCTAssertNotNil([response jsonDictionary]);
    XCTAssertEqualObjects(expectedJson, [response jsonDictionary]);
}

- (void)testJsonDictionary_whenInitializedWithLegacyTokenResponse_shouldPreserveLegacyShape
{
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                  subject:DEFAULT_TEST_ID_TOKEN_SUBJECT];
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{@"id_token": idToken} error:nil];
    tokenResponseMock.responseJson = @{@"some_key": @"some_value"};

    __auto_type operationTokenResponse = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
    operationTokenResponse.tokenResponse = tokenResponseMock;

    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operationTokenResponse];
    response.state = @"1234";
    response.requestAccountUpn = @"fallback@contoso.com";

    NSDictionary *json = [response jsonDictionary];

    XCTAssertEqualObjects(json[@"some_key"], @"some_value");
    XCTAssertEqualObjects(json[@"state"], @"1234");
    XCTAssertEqualObjects(json[@"account"][@"userName"], tokenResponseMock.accountUpn);
    XCTAssertEqualObjects(json[@"account"][@"id"], tokenResponseMock.accountIdentifier);
    XCTAssertEqualObjects(json[@"properties"][@"UPN"], tokenResponseMock.accountUpn);
}

- (void)testJsonDictionary_whenResponseSanitizationFlightEnabled_shouldOnlyIncludeBrowserContractFields
{
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                  subject:DEFAULT_TEST_ID_TOKEN_SUBJECT];
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{@"id_token": idToken} error:nil];
    tokenResponseMock.responseJson = @{
        @"access_token": @"synthetic-access-token",
        @"id_token": @"synthetic-id-token",
        @"token_type": @"Bearer",
        @"expires_in": @"3600",
        @"expires_on": @"2000000000",
        @"scope": @"openid profile",
        @"req_cnf": @"synthetic-request-confirmation",
        @"refresh_token": @"synthetic-refresh-token",
        @"client_info": @"synthetic-client-info",
        @"foci": @"1",
        @"adi": @"synthetic-adi",
        @"provider_type": @"aad",
        @"future_server_field": @"synthetic-future-value"
    };

    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:@"synthetic-state"
                                                fallbackRequestAccountUpn:nil];

    NSDictionary *expectedJson = @{
        @"access_token": @"synthetic-access-token",
        @"id_token": @"synthetic-id-token",
        @"expires_in": @"3600",
        @"scope": @"openid profile",
        @"client_info": @"synthetic-client-info",
        @"account": @{
            @"id": tokenResponseMock.accountIdentifier,
            @"userName": tokenResponseMock.accountUpn
        },
        @"state": @"synthetic-state",
        @"properties": @{
            @"UPN": tokenResponseMock.accountUpn
        }
    };

    XCTAssertEqualObjects(expectedJson, response.jsonDictionary);
}

- (void)testJsonDictionary_whenResponseSanitizationFlightDisabled_shouldPreserveLegacyPassthrough
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{@"future_server_field": @"synthetic-future-value"};

    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: @NO};
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:nil
                                                fallbackRequestAccountUpn:nil];

    XCTAssertEqualObjects(response.jsonDictionary, (@{
        @"future_server_field": @"synthetic-future-value",
        @"properties": @{}
    }));
}

- (void)testJsonDictionary_whenResponseSanitizationFlightIsAbsent_shouldPreserveLegacyPassthrough
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{@"future_server_field": @"synthetic-future-value"};

    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{};
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:nil
                                                fallbackRequestAccountUpn:nil];

    XCTAssertEqualObjects(response.jsonDictionary, (@{
        @"future_server_field": @"synthetic-future-value",
        @"properties": @{}
    }));
}

- (void)testJsonDictionary_whenLegacyResponseSanitizationFlightEnabled_shouldOnlyIncludeBrowserContractFields
{
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                  subject:DEFAULT_TEST_ID_TOKEN_SUBJECT];
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{@"id_token": idToken} error:nil];
    tokenResponseMock.responseJson = @{
        @"access_token": @"synthetic-access-token",
        @"client_info": @"synthetic-client-info",
        @"token_type": @"Bearer",
        @"expires_on": @"2000000000",
        @"req_cnf": @"synthetic-request-confirmation",
        @"refresh_token": @"synthetic-refresh-token"
    };

    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    MSIDBrokerOperationTokenResponse *operationTokenResponse = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
    operationTokenResponse.tokenResponse = tokenResponseMock;
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operationTokenResponse];
    response.state = @"synthetic-state";

    NSDictionary *expectedJson = @{
        @"access_token": @"synthetic-access-token",
        @"client_info": @"synthetic-client-info",
        @"account": @{
            @"id": tokenResponseMock.accountIdentifier,
            @"userName": tokenResponseMock.accountUpn
        },
        @"state": @"synthetic-state",
        @"properties": @{
            @"UPN": tokenResponseMock.accountUpn
        }
    };

    XCTAssertEqualObjects(expectedJson, response.jsonDictionary);
}

- (void)testJsonDictionary_whenTokenResponseDictionaryIsNil_shouldReturnNil
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = nil;

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:nil
                                                fallbackRequestAccountUpn:nil];

    XCTAssertNil(response.jsonDictionary);
}

- (void)testJsonDictionary_whenNoUpnInReponse_shouldUseProvidedUpn
{
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithPreferredUsername:DEFAULT_TEST_ID_TOKEN_USERNAME
                                                                  subject:DEFAULT_TEST_ID_TOKEN_SUBJECT];
    
    NSDictionary *jsonInput = @{@"id_token": idToken};
    
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:jsonInput error:nil];
    tokenResponseMock.returnNilAccounUpn = YES;
    tokenResponseMock.responseJson = @{@"some_key": @"some_value"};
    
    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                                          state:@"1234"
                                                                      fallbackRequestAccountUpn:@"a@b.c"];
    
    __auto_type expectedJson = @{
        @"account": @{
            @"id": tokenResponseMock.accountIdentifier,
            @"userName": @"a@b.c"
        },
        @"properties": @{
            @"UPN": @"a@b.c"
        },
        @"state": @"1234",
        @"some_key": @"some_value"
    };
    
    XCTAssertNotNil([response jsonDictionary]);
    XCTAssertEqualObjects(expectedJson, [response jsonDictionary]);
}

- (void)testJsonDictionary_whenTokenResponseStateIsEmptyOrWhitespace_shouldPreserveState
{
    for (NSString *state in @[@"", @" \t "])
    {
        MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
        tokenResponseMock.responseJson = @{};
        tokenResponseMock.returnNilAccounUpn = YES;

        MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                        state:state
                                                    fallbackRequestAccountUpn:nil];

        XCTAssertEqualObjects(response.jsonDictionary[@"state"], state);
    }
}

- (void)testJsonDictionary_whenTokenResponseUpnIsEmptyOrWhitespace_shouldPreserveResponseUpn
{
    for (NSString *responseUpn in @[@"", @" \t "])
    {
        MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
        tokenResponseMock.responseJson = @{};
        tokenResponseMock.accountUpnToReturn = responseUpn;

        MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                        state:nil
                                                    fallbackRequestAccountUpn:@"fallback@contoso.com"];

        NSDictionary *json = response.jsonDictionary;
        XCTAssertEqualObjects(json[@"account"][@"userName"], responseUpn);
        XCTAssertEqualObjects(json[@"properties"][@"UPN"], responseUpn);
    }
}

- (void)testJsonDictionary_whenTokenResponseUpnIsNil_shouldPreserveRequestUpnFallback
{
    for (NSString *requestUpn in @[@"fallback@contoso.com", @"", @" \t "])
    {
        MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
        tokenResponseMock.responseJson = @{};
        tokenResponseMock.returnNilAccounUpn = YES;

        MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                        state:nil
                                                    fallbackRequestAccountUpn:requestUpn];

        NSDictionary *json = response.jsonDictionary;
        XCTAssertEqualObjects(json[@"account"][@"userName"], requestUpn);
        XCTAssertEqualObjects(json[@"properties"][@"UPN"], requestUpn);
    }
}

- (void)testJsonDictionary_whenTokenResponseHasNoUpnOrMats_shouldIncludeEmptyProperties
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{};
    tokenResponseMock.returnNilAccounUpn = YES;

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:nil
                                                fallbackRequestAccountUpn:nil];

    NSDictionary *json = response.jsonDictionary;
    XCTAssertNotNil(json[@"properties"]);
    XCTAssertEqualObjects(json[@"properties"], @{});
    XCTAssertNil(json[@"account"][@"userName"]);
}

- (void)testJsonDictionary_whenResultHasTokenResponseAndAccessToken_shouldUseTokenResponseSemantics
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{};
    tokenResponseMock.accountUpnToReturn = @"";

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    result.accessToken = [MSIDAccessToken new];
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:@""
                                                fallbackRequestAccountUpn:@"fallback@contoso.com"];

    NSDictionary *json = response.jsonDictionary;
    XCTAssertEqualObjects(json[@"state"], @"");
    XCTAssertEqualObjects(json[@"account"][@"userName"], @"");
    XCTAssertEqualObjects(json[@"properties"][@"UPN"], @"");
}

- (void)testInitWithTokenResultStateAndFallbackUpn_setsConvenienceProperties
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{@"some_key": @"some_value"};

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                                          state:@"state"
                                                                      fallbackRequestAccountUpn:@"user@contoso.com"];

    XCTAssertEqualObjects(response.state, @"state");
    XCTAssertEqualObjects(response.requestAccountUpn, @"user@contoso.com");
}

// Lookup / discovery mode (nativebroker_mode = Lookup) returns a token response whose access_token
// and id_token are "none". The response must NOT be gated on a materialized access token; the raw
// token response fields pass through untouched. Mirrors dev behavior, which only required a non-nil
// underlying token response payload.
- (void)testJsonDictionary_whenLookupModeAccessTokenIsNone_passesThroughWithoutGating
{
    MSIDTokenResponseMock *tokenResponseMock = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{} error:nil];
    tokenResponseMock.responseJson = @{
        @"access_token": @"none",
        @"id_token": @"none",
        @"refresh_token": @"1.wqeqweqwe",
        @"token_type": @"Bearer",
        @"scope": @"https://management.core.windows.net//.default"
    };

    MSIDTokenResult *result = [self tokenResultWithTokenResponse:tokenResponseMock];
    // The result carries only a token response (no materialized MSIDAccessToken).
    XCTAssertNil(result.accessToken);
    XCTAssertNotNil(result.tokenResponse);

    __auto_type response = [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                                          state:@"1234"
                                                                      fallbackRequestAccountUpn:@"idlab@msidlab4.onmicrosoft.com"];

    NSDictionary *json = [response jsonDictionary];
    XCTAssertNotNil(json);
    XCTAssertEqualObjects(json[@"access_token"], @"none");
    XCTAssertEqualObjects(json[@"id_token"], @"none");
    XCTAssertEqualObjects(json[@"refresh_token"], @"1.wqeqweqwe");
    XCTAssertEqualObjects(json[@"state"], @"1234");
}

- (void)testJsonDictionary_whenAccessTokenComesFromCache_shouldBuildResponseFromResult
{
    MSIDAccessToken *accessToken = [MSIDAccessToken new];
    accessToken.accessToken = @"cached-access-token";
    accessToken.tokenType = @"Bearer";
    accessToken.scopes = [NSOrderedSet orderedSetWithArray:@[@"openid", @"profile", @"User.Read"]];
    accessToken.expiresOn = [NSDate dateWithTimeIntervalSince1970:2000000000];

    MSIDAccount *account = [MSIDAccount new];
    account.username = @"user@contoso.com";
    account.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:account.username
                                                                      homeAccountId:@"uid.utid"];

    MSIDTokenResult *result = [MSIDTokenResult new];
    result.accessToken = accessToken;
    result.rawIdToken = @"cached-id-token";
    result.account = account;

    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:@"state"
                                                fallbackRequestAccountUpn:nil];

    NSDictionary *json = [response jsonDictionary];

    XCTAssertEqualObjects(json[@"access_token"], @"cached-access-token");
    XCTAssertEqualObjects(json[@"token_type"], @"Bearer");
    XCTAssertEqualObjects(json[@"id_token"], @"cached-id-token");
    XCTAssertEqualObjects(json[@"scope"], @"openid profile User.Read");
    XCTAssertEqualObjects(json[@"expires_on"], @"2000000000");
    XCTAssertTrue([json[@"expires_in"] isKindOfClass:NSString.class]);
    XCTAssertEqualObjects(json[@"account"][@"id"], @"uid.utid");
    XCTAssertEqualObjects(json[@"account"][@"userName"], @"user@contoso.com");
    XCTAssertEqualObjects(json[@"properties"][@"UPN"], @"user@contoso.com");
    XCTAssertEqualObjects(json[@"state"], @"state");
}

- (void)testJsonDictionary_whenCachedResultHasNoOptionalValues_shouldOmitEmptyFields
{
    MSIDTokenResult *result = [MSIDTokenResult new];
    result.accessToken = [MSIDAccessToken new];

    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result
                                                                    state:nil
                                                fallbackRequestAccountUpn:nil];

    XCTAssertEqualObjects([response jsonDictionary], @{});
}

- (MSIDTokenResult *)dpopResult
{
    MSIDAuthenticationSchemeDPoP *scheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDTokenResult *result = [MSIDTokenResult new];
    result.accessToken = scheme.accessToken;
    result.accessToken.accessToken = @"opaque-access-token.with+unchanged/bytes";
    return result;
}

- (MSIDAADV2TokenResponse *)dpopTokenResponse
{
    return [[MSIDAADV2TokenResponse alloc]
        initWithJSONDictionary:@{@"access_token": @"opaque-access-token.with+unchanged/bytes",
                                 @"token_type": @"dpop",
                                 @"req_cnf": @"Key-X",
                                 @"refresh_token": @"must-not-reach-browser"}
                         error:nil];
}

- (void)testDPoPResponse_whenFreshCachedOrLegacy_shouldKeepActualTypeAndRawTokenWithEitherSanitizationState
{
    for (NSNumber *sanitize in @[@NO, @YES])
    {
        MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
        provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: sanitize};
        MSIDFlightManager.sharedInstance.flightProvider = provider;
        MSIDTokenResult *fresh = self.dpopResult;
        fresh.tokenResponse = self.dpopTokenResponse;
        MSIDTokenResult *cached = self.dpopResult;
        MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
        operation.tokenResponse = self.dpopTokenResponse;
        NSArray<MSIDBrowserNativeMessageGetTokenResponse *> *responses = @[
            [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:fresh state:@"state" fallbackRequestAccountUpn:nil],
            [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:cached state:@"state" fallbackRequestAccountUpn:nil],
            [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation]
        ];
        for (MSIDBrowserNativeMessageGetTokenResponse *response in responses)
        {
            NSDictionary *json = response.jsonDictionary;
            XCTAssertNotNil(json);
            XCTAssertEqualObjects([json[@"token_type"] lowercaseString], @"dpop");
            XCTAssertEqualObjects(json[@"access_token"], @"opaque-access-token.with+unchanged/bytes");
            XCTAssertNil(json[@"refresh_token"]);
            XCTAssertNil(json[@"token_binding_key_id"]);
        }
        XCTAssertEqualObjects(responses[0].jsonDictionary[@"state"], @"state");
        XCTAssertEqualObjects(responses[1].jsonDictionary[@"state"], @"state");
    }
}

- (void)testDPoPResponse_whenNativeResponseOmitsConfirmation_shouldPreserveSupportedAbsence
{
    for (NSNumber *hasTypedToken in @[@NO, @YES])
    {
        MSIDTokenResult *result = hasTypedToken.boolValue ? self.dpopResult : [MSIDTokenResult new];
        MSIDAADV2TokenResponse *tokenResponse = self.dpopTokenResponse;
        tokenResponse.requestConf = nil;
        result.tokenResponse = tokenResponse;
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:nil fallbackRequestAccountUpn:nil];
        XCTAssertEqualObjects(response.jsonDictionary[@"access_token"], tokenResponse.accessToken);
        XCTAssertEqualObjects(response.jsonDictionary[@"token_type"], @"dpop");
        XCTAssertNil(response.jsonDictionary[@"req_cnf"]);
    }
}

- (void)testDPoPResponse_whenActualTypeKeyOrRawTokenConflicts_shouldReject
{
    NSArray<NSDictionary *> *invalidResponses = @[
        @{@"token_type": @"Bearer", @"req_cnf": @"Key-X"},
        @{@"token_type": @"Pop", @"req_cnf": @"Key-X"},
        @{@"req_cnf": @"Key-X"},
        @{@"token_type": @"DPoP", @"req_cnf": @"key-x"},
        @{@"token_type": @"DPoP", @"req_cnf": @""},
        @{@"token_type": @"DPoP", @"access_token": @"different-raw-token"}
    ];
    for (NSDictionary *invalid in invalidResponses)
    {
        NSMutableDictionary *json = [@{@"access_token": @"opaque-access-token.with+unchanged/bytes",
                                       @"token_binding_key_id": @"Key-X"} mutableCopy];
        [json addEntriesFromDictionary:invalid];
        MSIDTokenResult *result = self.dpopResult;
        result.tokenResponse = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:json error:nil];
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:nil fallbackRequestAccountUpn:nil];
        XCTAssertNil(response.jsonDictionary, @"%@", invalid);
    }
    for (NSString *key in @[@"", @" \t"])
    {
        MSIDTokenResult *result = self.dpopResult;
        result.accessToken.kid = key;
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:nil fallbackRequestAccountUpn:nil];
        XCTAssertNil(response.jsonDictionary);
    }
    for (NSString *rawToken in @[@"", @" \t"])
    {
        MSIDTokenResult *result = self.dpopResult;
        result.accessToken.accessToken = rawToken;
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:nil fallbackRequestAccountUpn:nil];
        XCTAssertNil(response.jsonDictionary);
    }
}

- (MSIDBrowserNativeMessageGetTokenRequest *)l1RequestWithAttestedPreference:(BOOL)attested
{
    NSMutableDictionary *request = [@{@"clientId": @"browser-client", @"scope": @"user.read openid profile",
                                      @"redirectUri": @"https://contoso.com/auth", @"state": @"opaque-state",
                                      @"nonce": @"browser-nonce", @"reqCnf": @"eyJraWQiOiJLZXktWCJ9",
                                      @"tokenType": attested ? @"dpop+proof" : @"DPoP"} mutableCopy];
    if (attested)
    {
        request[@"preferBinding"] = @"attested";
    }
    NSError *error = nil;
    MSIDBrowserNativeMessageGetTokenRequest *result =
    [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:@{@"method": @"GetToken",
        @"sender": @"https://contoso.com", @"request": request} error:&error];
    XCTAssertNotNil(result);
    XCTAssertNil(error);
    return result;
}

- (void)testDPoPL1Response_whenPublishedSDKRequestIsFreshOrCached_shouldReturnCanonicalCallerBindingWithoutProofOrRT
{
    for (NSNumber *sanitize in @[@NO, @YES])
    {
        MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
        flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
            MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: sanitize};
        MSIDFlightManager.sharedInstance.flightProvider = flights;
        MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:YES];
        for (NSNumber *fresh in @[@NO, @YES])
        {
            MSIDTokenResult *result = self.dpopResult;
            if (fresh.boolValue)
            {
                result.tokenResponse = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:@{
                    @"access_token": result.accessToken.accessToken, @"token_type": @"DPoP",
                    @"refresh_token": @"must-not-reach-browser", @"DPoP": @"not-a-broker-proof",
                    @"shr": @"not-an-SHR", @"binding_attested": @"True",
                    @"properties": @{@"token_type": @"dpop+proof", @"binding_attested": @"True"}}
                    error:nil];
            }
            request.authScheme = [MSIDAuthenticationScheme new];
            MSIDBrowserNativeMessageGetTokenResponse *response =
            [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result request:request fallbackRequestAccountUpn:nil error:nil];
            NSDictionary *json = response.jsonDictionary;
            XCTAssertNotNil(json);
            XCTAssertEqualObjects(json[@"access_token"], @"opaque-access-token.with+unchanged/bytes");
            XCTAssertEqualObjects(json[@"state"], @"opaque-state");
            XCTAssertEqualObjects(json[@"properties"][@"token_type"], @"DPoP");
            XCTAssertEqualObjects(json[@"properties"][@"binding_attested"], @"False");
            XCTAssertTrue([json[@"properties"][@"binding_attested"] isKindOfClass:NSString.class]);
            for (NSString *key in @[@"token_type", @"refresh_token", @"DPoP", @"shr", @"binding_attested"])
            {
                XCTAssertNil(json[key]);
            }
            XCTAssertNil(json[@"properties"][@"DPoP"]);
            XCTAssertNil(json[@"properties"][@"token_binding_key_id"]);
        }
    }
}

- (void)testDPoPL1Response_whenActualTypeKeyOrTokenConflicts_shouldRejectDespiteUntrustedBindingMetadata
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:YES];
    for (NSDictionary *invalid in @[
        @{@"type": @"Bearer", @"key": @"Key-X", @"raw": @"opaque-access-token.with+unchanged/bytes"},
        @{@"type": @"Pop", @"key": @"Key-X", @"raw": @"opaque-access-token.with+unchanged/bytes"},
        @{@"type": @"DPoP", @"key": @"key-x", @"raw": @"opaque-access-token.with+unchanged/bytes"},
        @{@"type": @"DPoP", @"key": @"", @"raw": @"opaque-access-token.with+unchanged/bytes"},
        @{@"type": @"DPoP", @"key": @"Key-X", @"raw": @"different-raw-token"}
    ])
    {
        MSIDTokenResult *result = self.dpopResult;
        result.accessToken.tokenType = invalid[@"type"];
        result.accessToken.kid = invalid[@"key"];
        result.tokenResponse = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:@{
            @"access_token": invalid[@"raw"], @"token_type": @"DPoP",
            @"token_binding_key_id": @"Key-X",
            @"properties": @{@"token_type": @"DPoP", @"binding_attested": @"False"}} error:nil];
        NSError *error = nil;
        MSIDBrowserNativeMessageGetTokenResponse *response =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result request:request fallbackRequestAccountUpn:nil error:&error];
        XCTAssertNil(response, @"%@", invalid);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
    }
    MSIDTokenResult *unassociated = [MSIDTokenResult new];
    unassociated.tokenResponse = self.dpopTokenResponse;
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:unassociated request:request fallbackRequestAccountUpn:nil error:nil];
    XCTAssertNil(response);
}

- (void)testDPoPL1Response_whenPlainOrLegacyRequestIsUsed_shouldPreserveTypeWithoutInventingAttestation
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:NO];
    MSIDTokenResult *result = self.dpopResult;
    MSIDBrowserNativeMessageGetTokenResponse *response =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result request:request fallbackRequestAccountUpn:nil error:nil];
    XCTAssertEqualObjects(response.jsonDictionary[@"token_type"], @"DPoP");
    XCTAssertEqualObjects(response.jsonDictionary[@"properties"][@"token_type"], @"DPoP");
    XCTAssertNil(response.jsonDictionary[@"properties"][@"binding_attested"]);
    MSIDBrowserNativeMessageGetTokenResponse *legacy =
    [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result state:nil fallbackRequestAccountUpn:nil];
    XCTAssertEqualObjects(legacy.jsonDictionary[@"token_type"], @"DPoP");
    XCTAssertNil(legacy.jsonDictionary[@"properties"][@"binding_attested"]);
}

- (void)testDPoPL1OperationResponse_whenTrustedNativeResultCarriesActualBinding_shouldPreserveRawTokenAndCanonicalProperties
{
    for (NSNumber *sanitize in @[@NO, @YES])
    {
        MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
        flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
            MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: sanitize};
        MSIDFlightManager.sharedInstance.flightProvider = flights;
        for (NSNumber *attested in @[@NO, @YES])
        {
            MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:attested.boolValue];
            request.loginHint = @"unused-login-hint@contoso.com";
            request.accountId = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"fallback@contoso.com"
                                                                      homeAccountId:@"uid.utid"];
            request.authScheme = [MSIDAuthenticationScheme new];
            MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
            operation.tokenResponse = self.dpopTokenResponse;
            NSError *error = nil;
            MSIDBrowserNativeMessageGetTokenResponse *response =
            [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation request:request error:&error];
            XCTAssertNotNil(response);
            XCTAssertNil(error);
            NSDictionary *json = response.jsonDictionary;
            XCTAssertEqualObjects(json[@"access_token"], @"opaque-access-token.with+unchanged/bytes");
            XCTAssertEqualObjects(json[@"properties"][@"token_type"], @"DPoP");
            XCTAssertEqualObjects(json[@"properties"][@"binding_attested"], attested.boolValue ? @"False" : nil);
            XCTAssertEqualObjects(json[@"token_type"], attested.boolValue ? nil : @"dpop");
            XCTAssertEqualObjects(json[@"state"], @"opaque-state");
            XCTAssertEqualObjects(json[@"account"][@"userName"], @"fallback@contoso.com");
            XCTAssertNil(json[@"refresh_token"]);
            XCTAssertNil(json[@"DPoP"]);
            XCTAssertNil(json[@"shr"]);
            XCTAssertNil(json[@"properties"][@"DPoP"]);
        }
    }
}

- (void)testDPoPL1OperationResponse_whenReturnedTypeKeyOrTokenIsMissingOrWrong_shouldRejectWithoutUsingCallerEcho
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:YES];
    for (NSDictionary *invalid in @[
        @{@"token_type": @"Bearer"},
        @{@"token_type": @"Pop"},
        @{@"token_type": @"dpop+proof"},
        @{@"token_type": NSNull.null},
        @{@"req_cnf": NSNull.null},
        @{@"req_cnf": @1},
        @{@"req_cnf": @""},
        @{@"req_cnf": @"key-x"},
        @{@"req_cnf": @"eyJraWQiOiJLZXktWCJ9"},
        @{@"access_token": @""}
    ])
    {
        NSMutableDictionary *json = [@{@"token_type": @"DPoP", @"req_cnf": @"Key-X",
                                       @"access_token": @"raw-token", @"token_binding_key_id": @"Key-X",
                                       @"properties": @{@"binding_attested": @"False", @"token_type": @"DPoP"}} mutableCopy];
        [json addEntriesFromDictionary:invalid];
        MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
        operation.tokenResponse = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:json error:nil];
        NSError *error = nil;
        XCTAssertNil([[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation request:request error:&error]);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
    }
    NSError *error = nil;
    MSIDBrokerOperationTokenResponse *empty = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
    XCTAssertNil([[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:empty request:request error:&error]);
    XCTAssertEqual(error.code, MSIDErrorInternal);
}

- (void)testRequestAwareOperationResponse_whenBearerOrPoP_shouldKeepLegacyShapeWithoutL1Metadata
{
    for (NSString *type in @[@"Bearer", @"Pop"])
    {
        MSIDBrowserNativeMessageGetTokenRequest *request = [MSIDBrowserNativeMessageGetTokenRequest new];
        request.state = @"legacy-state";
        request.loginHint = @"legacy@contoso.com";
        MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
        operation.tokenResponse = [[MSIDAADV2TokenResponse alloc] initWithJSONDictionary:@{
            @"token_type": type, @"access_token": @"legacy-raw-token"} error:nil];
        NSError *error = nil;
        MSIDBrowserNativeMessageGetTokenResponse *aware =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation request:request error:&error];
        MSIDBrowserNativeMessageGetTokenResponse *legacy =
        [[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation];
        legacy.state = request.state;
        legacy.requestAccountUpn = request.loginHint;
        XCTAssertNotNil(aware);
        XCTAssertNil(error);
        XCTAssertEqualObjects(aware.jsonDictionary, legacy.jsonDictionary);
        XCTAssertNil(aware.jsonDictionary[@"properties"][@"binding_attested"]);
        XCTAssertNil(aware.jsonDictionary[@"properties"][@"token_type"]);
    }
}

- (void)testDPoPL1Response_whenPayloadCannotSerialize_shouldFailBothConstructorsBeforeReturningSuccess
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
        MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION: @NO};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    MSIDBrowserNativeMessageGetTokenRequest *request = [self l1RequestWithAttestedPreference:YES];
    for (NSNumber *missingPayload in @[@YES, @NO])
    {
        MSIDTokenResponseMock *tokenResponse = [[MSIDTokenResponseMock alloc] initWithJSONDictionary:@{
            @"access_token": @"opaque-access-token.with+unchanged/bytes",
            @"token_type": @"DPoP", @"req_cnf": @"Key-X"} error:nil];
        tokenResponse.responseJson = missingPayload.boolValue ? nil : @{
            @"access_token": tokenResponse.accessToken, @"token_type": @"DPoP", @"invalid_payload": [NSDate date]};
        MSIDTokenResult *result = self.dpopResult;
        result.tokenResponse = tokenResponse;
        MSIDBrokerOperationTokenResponse *operation = [[MSIDBrokerOperationTokenResponse alloc] initWithDeviceInfo:nil];
        operation.tokenResponse = tokenResponse;
        NSError *canonicalError = nil;
        XCTAssertNil([[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResult:result request:request
                                                              fallbackRequestAccountUpn:nil error:&canonicalError]);
        XCTAssertEqual(canonicalError.code, MSIDErrorServerInvalidResponse);
        NSError *operationError = nil;
        XCTAssertNil([[MSIDBrowserNativeMessageGetTokenResponse alloc] initWithTokenResponse:operation
                                                                                    request:request error:&operationError]);
        XCTAssertEqual(operationError.code, MSIDErrorServerInvalidResponse);
    }
}

@end
