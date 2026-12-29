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

#import "MSIDBaseWebRequestConfiguration.h"
#import "NSURL+MSIDExtensions.h"

@implementation MSIDBaseWebRequestConfiguration

- (instancetype)initWithStartURL:(NSURL *)startURL
                  endRedirectUri:(NSString *)endRedirectUri
                           state:(NSString *)state
              ignoreInvalidState:(BOOL)ignoreInvalidState
                      ssoContext:(MSIDExternalSSOContext *)ssoContext
{
    self = [super init];
    
    if (self)
    {
        _startURL = startURL;
        _endRedirectUrl = endRedirectUri;
        _state = state;
        _ignoreInvalidState = ignoreInvalidState;
        _ssoContext = ssoContext;
        _initialBrowserCapabilities = [MSIDBaseWebRequestConfiguration browserCapabilitiesFromURL:startURL];
    }
    
    return self;
}

+ (NSDictionary<NSString *, NSString *> *)browserCapabilitiesFromURL:(NSURL *)url
{
    NSMutableDictionary<NSString *, NSString *> *capabilities = [NSMutableDictionary new];
    NSDictionary *queryParams = [url msidQueryParameters];

    NSString *webauthn = queryParams[MSID_OAUTH2_WEBAUTHN_QUERY_PARAM];
    if ([webauthn isKindOfClass:NSString.class] && webauthn.length > 0)
    {
        capabilities[MSID_OAUTH2_WEBAUTHN_QUERY_PARAM] = webauthn;
    }

    NSString *switchBrowser = queryParams[MSID_BROWSER_RESPONSE_SWITCH_BROWSER];
    if ([switchBrowser isKindOfClass:NSString.class] && switchBrowser.length > 0)
    {
        capabilities[MSID_BROWSER_RESPONSE_SWITCH_BROWSER] = switchBrowser;
    }

    return [capabilities copy];
}

- (instancetype)initWithStartURL:(NSURL *)startURL
                  endRedirectUri:(NSString *)endRedirectUri
                           state:(NSString *)state
              ignoreInvalidState:(BOOL)ignoreInvalidState
{
    return [self initWithStartURL:startURL
                   endRedirectUri:endRedirectUri
                            state:state
               ignoreInvalidState:ignoreInvalidState
                       ssoContext:nil];
}

- (MSIDWebviewResponse *)responseWithResultURL:(__unused NSURL *)url
                                       factory:(__unused MSIDWebviewFactory *)factory
                                       context:(__unused id<MSIDRequestContext>)context
                                         error:(__unused NSError *__autoreleasing*)error
{
    return nil;
}

@end
