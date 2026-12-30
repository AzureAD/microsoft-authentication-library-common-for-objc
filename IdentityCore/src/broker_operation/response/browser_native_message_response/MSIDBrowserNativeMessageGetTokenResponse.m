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


#import "MSIDBrowserNativeMessageGetTokenResponse.h"
#import "MSIDBrokerOperationTokenResponse.h"
#import "MSIDTokenResponse.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDBrokerOperationBrowserNativeMessageMATSReport.h"
#import "MSIDTokenResult.h"
#import "MSIDAccessToken.h"
#import "MSIDAccount.h"
#import "MSIDAccountIdentifier.h"
#import "NSString+MSIDExtensions.h"
#import "NSOrderedSet+MSIDExtensions.h"
#import "MSIDConstants.h"
#import "MSIDFlightManager.h"
#import "MSIDAuthScheme.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"

@interface MSIDBrowserNativeMessageGetTokenResponse()

@property (nonatomic) MSIDBrokerOperationTokenResponse *operationTokenResponse;
@property (nonatomic) MSIDTokenResult *tokenResult;
@property (nonatomic) MSIDAuthenticationScheme *dpopL1AuthScheme;
@property (nonatomic) BOOL prefersAttestedDPoPBinding;

@end

@implementation MSIDBrowserNativeMessageGetTokenResponse

- (instancetype)initWithTokenResponse:(MSIDBrokerOperationTokenResponse *)operationTokenResponse
{
    if (!operationTokenResponse)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to create browser 'GetToken' response: operation token response is nil.");
        return nil;
    }

    self = [super initWithDeviceInfo:operationTokenResponse.deviceInfo];
    if (self)
    {
        _operationTokenResponse = operationTokenResponse;
    }

    return self;
}

// Designated initializer: constructs the response from a single canonical token result.
- (instancetype)initWithTokenResult:(MSIDTokenResult *)result
                              state:(NSString *)state
          fallbackRequestAccountUpn:(NSString *)fallbackRequestAccountUpn
{
    if (!result.accessToken && !result.tokenResponse)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to create browser 'GetToken' response: result has no access token or token response.");
        return nil;
    }

    self = [super initWithDeviceInfo:nil];
    if (self)
    {
        _tokenResult = result;
        _state = state;
        _requestAccountUpn = fallbackRequestAccountUpn;
    }

    return self;
}

- (instancetype)initWithTokenResult:(MSIDTokenResult *)result
                            request:(MSIDBrowserNativeMessageGetTokenRequest *)request
          fallbackRequestAccountUpn:(NSString *)fallbackRequestAccountUpn
                              error:(NSError *__autoreleasing *)error
{
    if (!result.accessToken && !result.tokenResponse)
    {
        MSIDFillAndLogError(error, MSIDErrorInternal, @"Browser GetToken result has no token data.", request.correlationId);
        return nil;
    }
    self = [self initWithTokenResult:result state:request.state fallbackRequestAccountUpn:fallbackRequestAccountUpn];
    return [self configureL1ForRequest:request error:error] ? self : nil;
}

- (instancetype)initWithTokenResponse:(MSIDBrokerOperationTokenResponse *)tokenResponse
                              request:(MSIDBrowserNativeMessageGetTokenRequest *)request
                                error:(NSError *__autoreleasing *)error
{
    if (!tokenResponse.tokenResponse)
    {
        MSIDFillAndLogError(error, MSIDErrorInternal, @"Browser GetToken result has no token data.", request.correlationId);
        return nil;
    }
    self = [self initWithTokenResponse:tokenResponse];
    self.state = request.state;
    self.requestAccountUpn = request.accountId.displayableId ?: request.loginHint;
    return [self configureL1ForRequest:request error:error] ? self : nil;
}

- (BOOL)configureL1ForRequest:(MSIDBrowserNativeMessageGetTokenRequest *)request error:(NSError *__autoreleasing *)error
{
    self.dpopL1AuthScheme = [request.dpopL1AuthScheme copy];
    self.prefersAttestedDPoPBinding = request.prefersAttestedDPoPBinding;
    NSDictionary *payload = [self validateDPoPResponse] ? self.jsonDictionary : nil;
    if (!payload || ![NSJSONSerialization isValidJSONObject:payload])
    {
        MSIDFillAndLogError(error, MSIDErrorServerInvalidResponse, @"Browser GetToken result has an invalid binding or response payload.", request.correlationId);
        return NO;
    }
    return YES;
}

#pragma mark - MSIDJsonSerializable

// Deserialization is intentionally unsupported for this response (it is only ever produced, never
// parsed). The initializer throws instead of delegating to the designated initializer, so the
// convenience-initializer diagnostic is suppressed for this false positive.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)initWithJSONDictionary:(NSDictionary *)json error:(NSError *__autoreleasing*)error
{
    @throw MSIDException(MSIDGenericException, @"Not implemented.", nil);
}
#pragma clang diagnostic pop

- (NSMutableDictionary *)sanitizedTokenResponseDictionary:(NSDictionary *)tokenResponseJson
{
    // Browser GetToken response contract:
    // https://identitydivision.visualstudio.com/DevEx/_git/AuthLibrariesApiReview?path=/MSALJS/NativeBrokerExtension/broker_contract.md&_a=preview
    static NSArray<NSString *> *allowedKeys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowedKeys = @[MSID_OAUTH2_ACCESS_TOKEN,
                        MSID_OAUTH2_ID_TOKEN,
                        MSID_OAUTH2_EXPIRES_IN,
                        MSID_OAUTH2_SCOPE,
                        MSID_OAUTH2_CLIENT_INFO];
    });

    NSMutableDictionary *sanitizedResponse = [NSMutableDictionary new];
    for (NSString *key in allowedKeys)
    {
        id value = tokenResponseJson[key];
        if (value)
        {
            sanitizedResponse[key] = value;
        }
    }

    if (MSIDAuthSchemeTypeFromString([tokenResponseJson msidStringObjectForKey:MSID_OAUTH2_TOKEN_TYPE]) == MSIDAuthSchemeDPoP)
    {
        sanitizedResponse[MSID_OAUTH2_TOKEN_TYPE] = tokenResponseJson[MSID_OAUTH2_TOKEN_TYPE];
    }
    
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"'GetToken' response was sanitized.");

    return sanitizedResponse;
}

- (BOOL)validateDPoPResponse
{
    MSIDTokenResponse *response = self.operationTokenResponse.tokenResponse ?: self.tokenResult.tokenResponse;
    MSIDAccessToken *token = self.tokenResult.accessToken;
    BOOL matchesSelection = token
        ? [self.dpopL1AuthScheme matchAccessTokenKeyThumbprint:token]
        : self.operationTokenResponse &&
          MSIDAuthSchemeTypeFromString(response.tokenType) == MSIDAuthSchemeDPoP &&
          [response.requestConf isEqualToString:self.dpopL1AuthScheme.accessToken.kid];
    if (self.dpopL1AuthScheme && !matchesSelection)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Browser DPoP result does not match the selected caller-key binding.");
        return NO;
    }
    BOOL isDPoP = MSIDAuthSchemeTypeFromString(response.tokenType) == MSIDAuthSchemeDPoP ||
        MSIDAuthSchemeTypeFromString(token.tokenType) == MSIDAuthSchemeDPoP ||
        token.credentialType == MSIDAccessTokenDPoPType;
    if (!isDPoP)
    {
        return YES;
    }

    BOOL valid = ![NSString msidIsStringNilOrBlank:response ? response.accessToken : token.accessToken];
    if (response)
    {
        valid &= MSIDAuthSchemeTypeFromString(response.tokenType) == MSIDAuthSchemeDPoP;
        valid &= !response.requestConf || ![NSString msidIsStringNilOrBlank:response.requestConf];
    }
    if (token)
    {
        valid &= token.credentialType == MSIDAccessTokenDPoPType &&
            MSIDAuthSchemeTypeFromString(token.tokenType) == MSIDAuthSchemeDPoP &&
            ![NSString msidIsStringNilOrBlank:token.kid];
        if (response)
        {
            valid &= [response.accessToken isEqualToString:token.accessToken] &&
                (!response.requestConf || [response.requestConf isEqualToString:token.kid]);
        }
    }
    if (!valid)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Invalid browser DPoP token result.");
    }
    return valid;
}

- (void)addDPoPBindingToResponse:(NSMutableDictionary *)response properties:(NSMutableDictionary *)properties
{
    if (!self.dpopL1AuthScheme)
    {
        return;
    }
    properties[MSID_OAUTH2_TOKEN_TYPE] = self.dpopL1AuthScheme.tokenType;
    [response removeObjectsForKeys:@[@"DPoP", @"shr", @"binding_attested", MSID_OAUTH2_REFRESH_TOKEN]];
    if (self.prefersAttestedDPoPBinding)
    {
        properties[@"binding_attested"] = @"False";
        [response removeObjectForKey:MSID_OAUTH2_TOKEN_TYPE];
    }
}

// Shapes the GetToken payload from a single canonical token result. Base OAuth fields come from the
// server token response when present (wire parity with a freshly redeemed result); otherwise they are
// derived from the cached access token (access-token cache hit). Token-response-backed results retain
// the legacy wire shape for optional fields, while cache-only results omit blank values. The account,
// state, and properties blocks are shared across both sources.
- (NSDictionary *)jsonDictionary
{
    if (![self validateDPoPResponse])
    {
        return nil;
    }

    BOOL sanitizeResponse = [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_BROWSER_GETTOKEN_RESPONSE_SANITIZATION];

    if (self.operationTokenResponse)
    {
        MSIDTokenResponse *tokenResponse = self.operationTokenResponse.tokenResponse;
        NSMutableDictionary *response = [[tokenResponse jsonDictionary] mutableCopy];
        if (!response)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to create token json response.");
            return nil;
        }

        if (sanitizeResponse)
        {
            response = [self sanitizedTokenResponseDictionary:response];
        }
        if (MSIDAuthSchemeTypeFromString(tokenResponse.tokenType) == MSIDAuthSchemeDPoP)
        {
            [response removeObjectForKey:MSID_OAUTH2_REFRESH_TOKEN];
        }

        NSMutableDictionary *accountJson = [NSMutableDictionary new];
        accountJson[@"userName"] = tokenResponse.accountUpn ?: self.requestAccountUpn;
        accountJson[@"id"] = tokenResponse.accountIdentifier;

        response[@"account"] = accountJson;
        response[@"state"] = self.state;

        NSMutableDictionary *propertiesJson = [NSMutableDictionary new];
        propertiesJson[@"UPN"] = accountJson[@"userName"];
        propertiesJson[@"MATS"] = [self.matsReport jsonString];
        [self addDPoPBindingToResponse:response properties:propertiesJson];
        response[@"properties"] = propertiesJson;

        return response;
    }

    MSIDTokenResponse *tokenResponse = self.tokenResult.tokenResponse;
    MSIDAccessToken *accessToken = self.tokenResult.accessToken;

    // 1) Base OAuth fields.
    NSMutableDictionary *response;
    if (tokenResponse)
    {
        NSDictionary *tokenResponseJson = [tokenResponse jsonDictionary];
        if (!tokenResponseJson)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to create token json response.");
            return nil;
        }

        response = sanitizeResponse
        ? [self sanitizedTokenResponseDictionary:tokenResponseJson]
        : [tokenResponseJson mutableCopy];
        if (MSIDAuthSchemeTypeFromString(tokenResponse.tokenType) == MSIDAuthSchemeDPoP)
        {
            [response removeObjectForKey:MSID_OAUTH2_REFRESH_TOKEN];
        }
    }
    else
    {
        response = [NSMutableDictionary new];
        if (![NSString msidIsStringNilOrBlank:accessToken.accessToken])
        {
            response[@"access_token"] = accessToken.accessToken;
        }

        if (![NSString msidIsStringNilOrBlank:accessToken.tokenType])
        {
            response[@"token_type"] = accessToken.tokenType;
        }

        if (![NSString msidIsStringNilOrBlank:self.tokenResult.rawIdToken])
        {
            response[@"id_token"] = self.tokenResult.rawIdToken;
        }

        NSString *scope = [accessToken.scopes msidToString];
        if (![NSString msidIsStringNilOrBlank:scope])
        {
            response[@"scope"] = scope;
        }

        if (accessToken.expiresOn)
        {
            response[@"expires_on"] = [@((long long)[accessToken.expiresOn timeIntervalSince1970]) stringValue];
            response[@"expires_in"] = [@((long long)MAX(0, (NSInteger)[accessToken.expiresOn timeIntervalSinceNow])) stringValue];
        }
    }

    // 2) Account block. Identifiers are resolved from whichever source populated the result.
    NSString *userName = tokenResponse ? tokenResponse.accountUpn : self.tokenResult.account.username;
    if (tokenResponse)
    {
        userName = userName ?: self.requestAccountUpn;
    }
    else if ([NSString msidIsStringNilOrBlank:userName])
    {
        userName = self.requestAccountUpn;
    }

    NSString *accountId = tokenResponse ? tokenResponse.accountIdentifier
                                        : self.tokenResult.account.accountIdentifier.homeAccountId;

    NSMutableDictionary *account = [NSMutableDictionary new];
    if (![NSString msidIsStringNilOrBlank:accountId])
    {
        account[@"id"] = accountId;
    }

    BOOL includeUserName = tokenResponse ? userName != nil : ![NSString msidIsStringNilOrBlank:userName];
    if (includeUserName)
    {
        account[@"userName"] = userName;
    }

    if (account.count)
    {
        response[@"account"] = account;
    }

    // 3) State echo.
    BOOL includeState = tokenResponse ? self.state != nil : ![NSString msidIsStringNilOrBlank:self.state];
    if (includeState)
    {
        response[@"state"] = self.state;
    }

    // 4) Properties: UPN is always echoed when known; MATS is added only when a report exists.
    NSMutableDictionary *propertiesJson = [NSMutableDictionary new];
    // TODO: once ests follow the latest protocol, this should be removed. Account ID should be read from accountJson.
    if (includeUserName)
    {
        propertiesJson[@"UPN"] = userName;
    }

    NSString *matsReportJson = [self.matsReport jsonString];
    if (matsReportJson)
    {
        propertiesJson[@"MATS"] = matsReportJson;
    }
    [self addDPoPBindingToResponse:response properties:propertiesJson];

    if (tokenResponse || propertiesJson.count)
    {
        response[@"properties"] = propertiesJson;
    }

    return response;
}

@end
