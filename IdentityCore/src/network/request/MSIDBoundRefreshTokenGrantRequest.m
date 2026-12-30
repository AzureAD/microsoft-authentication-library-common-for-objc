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
#if !EXCLUDE_FROM_MSALCPP
#import "MSIDBoundRefreshTokenGrantRequest.h"
#import "MSIDBoundRefreshToken.h"
#import "MSIDBoundRefreshToken+Redemption.h"
#import "MSIDAADV1RefreshTokenGrantRequest.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDJweResponseDecryptPreProcessor.h"
#import "MSIDWPJKeyPairWithCert.h"
#import "MSIDJwtAlgorithm.h"
#import "MSIDHttpResponseSerializer.h"
#import "MSIDWorkPlaceJoinUtil.h"
#import "MSIDJsonResponsePreprocessor.h"
#import "MSIDAADRequestConfigurator.h"
#import "MSIDBrokerConstants.h"
#import "MSIDDIContainer.h"

@implementation MSIDBoundRefreshTokenGrantRequest

- (instancetype _Nullable)initWithEndpoint:(nonnull NSURL *)endpoint
                                authScheme:(nonnull MSIDAuthenticationScheme *)authScheme
                                  clientId:(nonnull NSString *)clientId
                                     scope:(nullable NSString *)scope
                         boundrefreshToken:(nonnull MSIDBoundRefreshToken *)boundRefreshToken
                               redirectUri:(nonnull NSString *)redirectUri
                              enrollmentId:(nullable NSString *)enrollmentId
                                    claims:(nullable NSString *)claims
                           extraParameters:(nullable NSDictionary *)extraParameters
                                ssoContext:(nullable MSIDExternalSSOContext *)ssoContext
                                   context:(nullable id<MSIDRequestContext>)context
                                     error:(NSError *__autoreleasing  _Nullable * _Nullable)error
{
    if (!boundRefreshToken)
    {
        return nil;
    }
    self = [super initWithEndpoint:endpoint
                        authScheme:authScheme
                          clientId:clientId
                             scope:scope
                      refreshToken:boundRefreshToken.refreshToken
                       redirectUri:redirectUri
                   extraParameters:extraParameters
                        ssoContext:ssoContext
                           context:context];
    if (self)
    {

        NSMutableDictionary *parameters = [_parameters mutableCopy];
        [parameters addEntriesFromDictionary:extraParameters];

        NSSet *scopes = parameters[MSID_OAUTH2_SCOPE] ? [NSSet setWithArray:[parameters[MSID_OAUTH2_SCOPE] componentsSeparatedByString:@" "]] : [NSSet set];

        Class wpjUtilClass = [MSIDDIContainer.sharedInstance resolveImplClassForClass:MSIDWorkPlaceJoinUtil.class
                                                                         orDefault:^Class { return MSIDWorkPlaceJoinUtil.class; }];
        MSIDWPJKeyPairWithCert *workplacejoinData = [wpjUtilClass getWPJKeysWithTenantId:boundRefreshToken.accountIdentifier.utid context:context];
        if (!workplacejoinData)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to retrieve WPJ keys for BART redemption using the refresh token's tenantID: %@", boundRefreshToken.accountIdentifier.utid);
        }
        MSIDBoundRefreshTokenRedemptionParameters *params = [[MSIDBoundRefreshTokenRedemptionParameters alloc]
                                                             initWithClientId:clientId
                                                            authorityEndpoint:endpoint
                                                                       scopes:scopes
                                                                        nonce:@""
                                                                  redirectUri:redirectUri
                                                           extraPayloadClaims:parameters
                                                            workplaceJoinInfo:workplacejoinData];

        MSIDJWECrypto *jweCrypto;
        NSString *jwt = [boundRefreshToken getTokenRedemptionJwtForTenantId:boundRefreshToken.accountIdentifier.utid
                                                  tokenRedemptionParameters:params
                                                                    context:context
                                                                  jweCrypto:&jweCrypto
                                                                      error:error];

        if ([NSString msidIsStringNilOrBlank:jwt])
        {
            if (error)
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to create JWT for BART redemption: %@", *error);
            }
            return nil;
        }
        _jweCrypto = jweCrypto;

        __auto_type requestConfigurator = [MSIDAADRequestConfigurator new];
        [requestConfigurator configure:self];

        NSMutableDictionary *requestParameters = [NSMutableDictionary new];
        requestParameters[MSID_OAUTH2_CLIENT_INFO] = @YES;
        if (claims)
        {
            requestParameters[MSID_OAUTH2_CLAIMS] = claims;
        }
        if (enrollmentId)
        {
            requestParameters[MSID_ENROLLMENT_ID] = enrollmentId;
        }
        requestParameters[MSID_OAUTH2_GRANT_TYPE] = @"urn:ietf:params:oauth:grant-type:jwt-bearer";
        requestParameters[@"request"] = jwt;

        _parameters = requestParameters;
        _wpjInfo = workplacejoinData;
    }

    return self;
}

- (void)configureDecryptionPreProcessorUsingKey
{
    MSIDHttpResponseSerializer *serializer = self.responseSerializer;
    if (serializer)
    {
        MSIDJsonResponsePreprocessor *preprocessor = serializer.preprocessor;
        if (self.wpjInfo.certificateSubject)
        {
            NSDictionary *additionalResponseClaims = @{
                MSID_BART_DEVICE_ID_KEY : self.wpjInfo.certificateSubject
            };
            preprocessor.jweDecryptPreProcessor =
            [[MSIDJweResponseDecryptPreProcessor alloc] initWithDecryptionKey:self.wpjInfo.privateTransportKeyRef
                                                                    jweCrypto:self.jweCrypto
                                                     additionalResponseClaims:additionalResponseClaims];
        }
        serializer.preprocessor = preprocessor;
        self.responseSerializer = serializer;
    }
}
@end
#endif
