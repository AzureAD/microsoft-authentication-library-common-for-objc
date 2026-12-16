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

#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAccessToken.h"
#import "MSIDAuthScheme.h"
#import "MSIDJsonSerializableFactory.h"
#import "MSIDOAuth2Constants.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDFlightManager.h"
#import "MSIDAccessTokenDPoP.h"
#import "NSDictionary+MSIDExtensions.h"
#if !EXCLUDE_FROM_MSALCPP
#import "MSIDTelemetryAPIEvent.h"
#import "MSIDTelemetryEventStrings.h"
#endif

@implementation MSIDAuthenticationSchemeDPoP

+ (void)load
{
    [MSIDJsonSerializableFactory registerClass:self forClassType:MSID_OAUTH2_DPOP];
}

+ (MSIDAuthScheme)authSchemeType
{
    return MSIDAuthSchemeDPoP;
}

- (instancetype)initWithSchemeParameters:(NSDictionary *)schemeParameters
{
    NSString *type = [schemeParameters msidStringObjectForKey:MSID_OAUTH2_TOKEN_TYPE];
    NSString *confirmation = [schemeParameters msidStringObjectForKey:MSID_OAUTH2_REQUEST_CONFIRMATION];
    if (MSIDAuthSchemeTypeFromString(type) != MSIDAuthSchemeDPoP || [NSString msidIsStringNilOrBlank:confirmation])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Invalid caller-key DPoP scheme or confirmation.");
        return nil;
    }

    NSDictionary *parameters = @{MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
                                  MSID_OAUTH2_REQUEST_CONFIRMATION: [confirmation copy]};
    self = [super initWithSchemeParameters:parameters];
    if (self && [NSString msidIsStringNilOrBlank:self.accessToken.kid])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Caller-key DPoP confirmation requires a nonblank key.");
        return nil;
    }

    return self;
}

- (instancetype)initWithJSONDictionary:(NSDictionary *)json error:(NSError *__autoreleasing *)error
{
    MSIDAuthenticationSchemeDPoP *scheme = [self initWithSchemeParameters:json];
    if (!scheme)
    {
        MSIDFillAndLogError(error, MSIDErrorInvalidInternalParameter, @"Invalid caller-key DPoP configuration.", nil);
    }
    return scheme;
}

- (MSIDCredentialType)credentialType
{
    return MSIDAccessTokenDPoPType;
}

- (MSIDAccessToken *)accessToken
{
    MSIDAccessTokenDPoP *token = [MSIDAccessTokenDPoP new];
    token.tokenType = self.tokenType;
    token.kid = self.kid;
    return token;
}

- (BOOL)requiresBroker
{
    return ![MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY];
}

- (NSDictionary *)authorizationEndpointParameters
{
    if (self.requiresBroker)
    {
        return @{};
    }

    return @{MSID_OAUTH2_REQUEST_CONFIRMATION: self.schemeParameters[MSID_OAUTH2_REQUEST_CONFIRMATION]};
}

- (NSDictionary *)protectedTokenEndpointParameters
{
    return self.tokenEndpointParameters;
}

#if !EXCLUDE_FROM_MSALCPP
- (void)configureTelemetryEvent:(MSIDTelemetryAPIEvent *)event
{
    [event setProperty:MSID_TELEMETRY_KEY_POP_KEY_SOURCE value:MSID_TELEMETRY_VALUE_EXTERNAL];
}
#endif

- (BOOL)matchAccessTokenKeyThumbprint:(MSIDAccessToken *)accessToken
{
    BOOL matchesType = [accessToken.tokenType.lowercaseString isEqualToString:MSID_OAUTH2_DPOP.lowercaseString];
    return matchesType && [super matchAccessTokenKeyThumbprint:accessToken];
}

- (BOOL)isTerminalError:(NSError *)error
{
    if (![error.domain isEqualToString:MSIDErrorDomain])
    {
        return NO;
    }

    switch (error.code)
    {
        case MSIDErrorServerInvalidResponse:
        case MSIDErrorInvalidInternalParameter:
            return YES;

        case MSIDErrorUnsupportedFunctionality:
        {
            if (self.requiresBroker)
            {
                return YES;
            }

            NSString *protocolError = [error.userInfo msidStringObjectForKey:MSIDOAuthErrorKey];
            BOOL nonceRequired = [protocolError isEqualToString:MSID_OAUTH2_ERROR_USE_DPOP_NONCE];
            BOOL invalidProof = [protocolError isEqualToString:MSID_OAUTH2_ERROR_INVALID_DPOP_PROOF];
            return nonceRequired || invalidProof;
        }

        default:
            return NO;
    }
}

@end
