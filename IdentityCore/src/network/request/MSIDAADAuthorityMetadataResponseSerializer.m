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

#import "MSIDAADAuthorityMetadataResponseSerializer.h"
#import "MSIDAADAuthorityMetadataResponse.h"
#import "MSIDAADJsonResponsePreprocessor.h"
#import "MSIDAADNetworkConfiguration.h"

@implementation MSIDAADAuthorityMetadataResponseSerializer

- (instancetype)init
{
    self = [super init];
    if (self)
    {
        self.preprocessor = [MSIDAADJsonResponsePreprocessor new];
    }
    return self;
}

- (id)responseObjectForResponse:(NSHTTPURLResponse *)httpResponse
                           data:(NSData *)data
                        context:(id <MSIDRequestContext>)context
                          error:(NSError *__autoreleasing*)error
{
    NSURL *responseURL = httpResponse.URL;
    BOOL sameOrigin = [responseURL.host.lowercaseString isEqualToString:self.discoveryEndpoint.host.lowercaseString]
        && (responseURL.port.integerValue ?: 443) == (self.discoveryEndpoint.port.integerValue ?: 443);
    BOOL trustedRedirect = [MSIDAADNetworkConfiguration.defaultConfiguration isTrustedAADDiscoveryURL:self.discoveryEndpoint]
        && [MSIDAADNetworkConfiguration.defaultConfiguration isTrustedAADDiscoveryURL:responseURL];
    if (![responseURL.scheme.lowercaseString isEqualToString:@"https"]
        || ![self.discoveryEndpoint.scheme.lowercaseString isEqualToString:@"https"]
        || responseURL.user || responseURL.password
        || (!sameOrigin && !trustedRedirect))
    {
        if (error)
        {
            *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorAuthorityValidation,
                                    @"Authority discovery response has an unexpected origin.",
                                    nil, nil, nil, context.correlationId, nil, YES);
        }
        return nil;
    }

    NSError *jsonError;
    NSDictionary *jsonObject = [super responseObjectForResponse:httpResponse data:data context:context error:&jsonError];
    
    if (!jsonObject)
    {
        if (error) *error = jsonError;
        return nil;
    }
    
    NSString *oauthError = [jsonObject msidStringObjectForKey:MSID_OAUTH2_ERROR];
    
    if (jsonObject[MSID_OAUTH2_ERROR] && !oauthError)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, context, @"oauth error is not a string, ignoring it.");
    }
    
    if (oauthError)
    {
        NSString *oauthErrorDescription = [jsonObject msidStringObjectForKey:MSID_OAUTH2_ERROR_DESCRIPTION];
        
        NSError *localError = MSIDCreateError(MSIDErrorDomain,
                                              MSIDErrorAuthorityValidation,
                                              oauthErrorDescription,
                                              oauthError,
                                              nil,
                                              nil,
                                              context.correlationId,
                                              nil, YES);
        
        if (error) *error = localError;
        
        return nil;
    }
    
    if (httpResponse.statusCode != 200)
    {
        if (error)
        {
            *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorAuthorityValidation,
                                    @"Authority discovery requires an HTTP 200 response.",
                                    nil, nil, nil, context.correlationId, nil, YES);
        }
        return nil;
    }

    __auto_type reponse = [MSIDAADAuthorityMetadataResponse new];
    reponse.discoveryEndpoint = responseURL;
    
    if (![jsonObject msidAssertType:NSArray.class ofKey:@"metadata" required:NO error:error]) return nil;
    reponse.metadata = jsonObject[@"metadata"];
    
    if (![jsonObject msidAssertType:NSString.class ofKey:@"tenant_discovery_endpoint" required:YES error:error]) return nil;
    __auto_type endpoint = (NSString *)jsonObject[@"tenant_discovery_endpoint"];
    
    reponse.openIdConfigurationEndpoint = [NSURL URLWithString:endpoint];
    
    return reponse;
}

@end
