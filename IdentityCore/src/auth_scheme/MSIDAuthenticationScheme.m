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

#import "MSIDAuthenticationScheme.h"
#import "MSIDAccessToken.h"
#import "MSIDAuthScheme.h"
#import "MSIDOAuth2Constants.h"
#import "NSDictionary+MSIDExtensions.h"

@implementation MSIDAuthenticationScheme

- (instancetype)init
{
    self = [super init];
    if (self)
    {
        _authScheme = MSIDAuthSchemeBearer;
        _schemeParameters = [NSDictionary new];
    }
    
    return self;
}

- (instancetype)initWithSchemeParameters:(NSDictionary *)schemeParameters
{
    self = [super init];
    if (self)
    {
        _schemeParameters = schemeParameters;
        _authScheme = [self authSchemeFromParameters:schemeParameters];
    }
    
    return self;
}

- (MSIDAuthScheme)authSchemeFromParameters:(__unused NSDictionary *)schemeParameters
{
    return MSIDAuthSchemeBearer;
}

- (NSDictionary *)tokenEndpointParameters
{
    return self.schemeParameters;
}

- (BOOL)requiresBroker
{
    return NO;
}

- (NSDictionary *)authorizationEndpointParameters
{
    return @{};
}

- (NSDictionary *)protectedTokenEndpointParameters
{
    return @{};
}

- (BOOL)validateExtraTokenRequestParameters:(NSDictionary *)parameters
                                     error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    NSDictionary *protectedParameters = self.protectedTokenEndpointParameters;
    for (NSString *key in protectedParameters)
    {
        if (!parameters[key])
        {
            continue;
        }

        NSString *expected = protectedParameters[key];
        NSString *actual = [parameters msidStringObjectForKey:key];
        BOOL matches = [expected isEqualToString:actual];
        BOOL isTokenType = [key isEqualToString:MSID_OAUTH2_TOKEN_TYPE];
        if (isTokenType && actual)
        {
            matches = [expected caseInsensitiveCompare:actual] == NSOrderedSame;
        }

        if (!matches)
        {
            MSIDFillAndLogError(error, MSIDErrorInvalidDeveloperParameter,
                               @"Extra token parameters conflict with the selected authentication scheme.", nil);
            return NO;
        }
    }

    return YES;
}

- (MSIDCredentialType)credentialType
{
    return MSIDAccessTokenType;
}

- (NSString *)tokenType
{
    return nil;
}

- (nonnull MSIDAccessToken *)accessToken
{
    MSIDAccessToken *blankAccessToken = [MSIDAccessToken new];
    return blankAccessToken;
}

- (BOOL)matchAccessTokenKeyThumbprint:(__unused MSIDAccessToken *)accessToken
{
    return YES;
}

- (BOOL)isTerminalError:(__unused NSError *)error
{
    return NO;
}

#if !EXCLUDE_FROM_MSALCPP
- (void)configureTelemetryEvent:(__unused MSIDTelemetryAPIEvent *)event
{
}
#endif

- (instancetype)initWithJSONDictionary:(__unused NSDictionary *)json error:(__unused NSError *__autoreleasing*)error
{
    return [self initWithSchemeParameters:[NSDictionary new]];
}

- (NSDictionary *)jsonDictionary
{
    return [NSDictionary new];
}


- (id)copyWithZone:(NSZone *)zone
{
    MSIDAuthenticationScheme *authScheme = [[self.class allocWithZone:zone] init];
    authScheme->_authScheme = _authScheme;
    authScheme->_schemeParameters = [_schemeParameters copyWithZone:zone];
    return authScheme;
}

@end
