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

#import "MSIDAuthorizeWebRequestConfiguration.h"
#import "MSIDPkce.h"
#import "MSIDWebviewFactory.h"
#import "MSIDCBAWebAADAuthResponse.h"

#if (TARGET_OS_IPHONE || TARGET_OS_OSX) && !MSID_EXCLUDE_SYSTEMWV
#import "MSIDCertAuthManager.h"
#endif

@interface MSIDAuthorizeWebRequestConfiguration ()

@property (nonatomic, copy) NSString *pendingInitialAuthorizeOwnerAppId;

@end

@implementation MSIDAuthorizeWebRequestConfiguration

@synthesize pendingInitialAuthorizeOwnerAppId = _pendingInitialAuthorizeOwnerAppId;

- (instancetype)initWithStartURL:(NSURL *)startURL
                  endRedirectUri:(NSString *)endRedirectUri
                            pkce:(MSIDPkce *)pkce
                           state:(NSString *)state
              ignoreInvalidState:(BOOL)ignoreInvalidState
                      ssoContext:(MSIDExternalSSOContext *)ssoContext
{
    self = [super initWithStartURL:startURL
                    endRedirectUri:endRedirectUri
                             state:state
                ignoreInvalidState:ignoreInvalidState
                        ssoContext:ssoContext];
    
    if (self)
    {
        _initialAuthorizeURL = [startURL copy];
        _pkce = pkce;
    }
    
    return self;
}

- (void)setPendingInitialAuthorizeOwnerAppId:(NSString *)appId
{
    @synchronized (self)
    {
        _pendingInitialAuthorizeOwnerAppId = [appId copy];
    }
}

- (NSString *)consumePendingInitialAuthorizeOwnerAppId
{
    @synchronized (self)
    {
        NSString *appId = _pendingInitialAuthorizeOwnerAppId;
        _pendingInitialAuthorizeOwnerAppId = nil;
        return appId;
    }
}

- (MSIDWebviewResponse *)responseWithResultURL:(NSURL *)url
                                       factory:(MSIDWebviewFactory *)factory
                                       context:(id<MSIDRequestContext>)context
                                         error:(NSError *__autoreleasing*)error
{
    NSString *expectedRedirectUri = self.endRedirectUrl;

#if (TARGET_OS_IPHONE || TARGET_OS_OSX) && !MSID_EXCLUDE_SYSTEMWV
    if ([MSIDCBAWebAADAuthResponse isCBAWebAADAuthResponse:url])
    {
        expectedRedirectUri = [MSIDCertAuthManager.sharedInstance effectiveRedirectUriForRedirectUri:self.endRedirectUrl];
    }
#endif

    return [factory oAuthResponseWithURL:url
                            requestState:self.state
                      ignoreInvalidState:self.ignoreInvalidState
                          endRedirectUri:expectedRedirectUri
                                 context:context
                                   error:error];
}

@end
