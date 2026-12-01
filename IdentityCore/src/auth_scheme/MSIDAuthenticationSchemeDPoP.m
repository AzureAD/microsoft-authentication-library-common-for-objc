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
    NSData *data = [[confirmation msidBase64UrlDecode] dataUsingEncoding:NSUTF8StringEncoding];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *key = [json isKindOfClass:NSDictionary.class] ? [json msidStringObjectForKey:MSID_KID_CACHE_KEY] : nil;
    if (MSIDAuthSchemeTypeFromString(type) != MSIDAuthSchemeDPoP || [NSString msidIsStringNilOrBlank:key])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Invalid caller-key DPoP scheme or confirmation.");
        return nil;
    }

    NSDictionary *parameters = @{MSID_OAUTH2_TOKEN_TYPE: MSID_OAUTH2_DPOP,
                                  MSID_OAUTH2_REQUEST_CONFIRMATION: [confirmation copy]};
    return [super initWithSchemeParameters:parameters];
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

- (BOOL)matchAccessTokenKeyThumbprint:(MSIDAccessToken *)accessToken
{
    BOOL matchesType = [accessToken.tokenType.lowercaseString isEqualToString:MSID_OAUTH2_DPOP.lowercaseString];
    return matchesType && [super matchAccessTokenKeyThumbprint:accessToken];
}

@end
