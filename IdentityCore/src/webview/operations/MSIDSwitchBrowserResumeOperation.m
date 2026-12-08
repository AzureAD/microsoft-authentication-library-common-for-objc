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


#import "MSIDSwitchBrowserResumeOperation.h"
#import "MSIDSwitchBrowserResumeResponse.h"
#import "MSIDWebviewFactory.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDMobileOnboardingState.h"
#import "MSIDAuthorizeWebRequestConfiguration.h"
#import "MSIDMainThreadUtil.h"
#import "MSIDWebResponseOperationFactory.h"
#import "MSIDConstants.h"
#import "MSIDFlightManager.h"

@interface MSIDSwitchBrowserResumeOperation()

@property (nonatomic) MSIDSwitchBrowserResumeResponse *switchBrowserResumeResponse;

@end


@implementation MSIDSwitchBrowserResumeOperation

+ (void)load
{
    [MSIDWebResponseOperationFactory registerOperationClass:self forResponseClass:MSIDSwitchBrowserResumeResponse.class];
}

- (nullable instancetype)initWithResponse:(MSIDWebviewResponse *)response
                                    error:(NSError *__autoreleasing *)error
{
    self = [super initWithResponse:response error:error];
    if (self)
    {
        if (![response isKindOfClass:MSIDSwitchBrowserResumeResponse.class])
        {
            NSString *errorMsg = [NSString stringWithFormat:@"%@ is required for creating %@", MSIDSwitchBrowserResumeResponse.class, self.class];
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"%@", errorMsg);
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, errorMsg, nil, nil, nil, nil, nil, NO);
            }
            
            return nil;
        }
        
        _switchBrowserResumeResponse = (MSIDSwitchBrowserResumeResponse *)response;
        
        __auto_type parentResponse = _switchBrowserResumeResponse.parentResponse;
        if (![parentResponse isKindOfClass:MSIDSwitchBrowserResponse.class])
        {
            NSString *errorMsg = [NSString stringWithFormat:@"Parent response of type %@ is required for creating %@", MSIDSwitchBrowserResponse.class, self.class];
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"%@", errorMsg);
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, errorMsg, nil, nil, nil, nil, nil, NO);
            }
            
            return nil;
        }
    }
    
    return self;
}

- (void)invokeWithRequestParameters:(nonnull MSIDInteractiveTokenRequestParameters *)requestParameters
            webRequestConfiguration:(MSIDAuthorizeWebRequestConfiguration *)webRequestConfiguration
                       oauthFactory:(nonnull MSIDOauth2Factory *)oauthFactory
  decidePolicyForBrowserActionBlock:(nullable MSIDExternalDecidePolicyForBrowserActionBlock)decidePolicyForBrowserActionBlock
     webviewResponseCompletionBlock:(nonnull MSIDWebviewAuthCompletionHandler)webviewResponseCompletionBlock
   authorizationCodeCompletionBlock:(nonnull MSIDInteractiveAuthorizationCodeCompletionBlock)authorizationCodeCompletionBlock
{
    // Always consume any active nested switch_browser state on entry so it is strictly single-use.
    [requestParameters.mobileOnboardingState clearActiveNestedSwitchBrowserState];

    MSIDSwitchBrowserResponse *parentResponse = (MSIDSwitchBrowserResponse *)self.switchBrowserResumeResponse.parentResponse;
    BOOL isNestedFlow = parentResponse.isNestedIntuneSwitchBrowser || self.switchBrowserResumeResponse.isNestedIntuneSwitchBrowser;
    if (isNestedFlow)
    {
        if (!parentResponse.isNestedIntuneSwitchBrowser || !self.switchBrowserResumeResponse.isNestedIntuneSwitchBrowser)
        {
            NSError *mismatchError = MSIDCreateError(MSIDOAuthErrorDomain,
                                                     MSIDErrorServerInvalidState,
                                                     @"Mismatched nested switch_browser parent/resume state.",
                                                     nil,
                                                     MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH,
                                                     nil,
                                                     requestParameters.correlationId,
                                                     nil,
                                                     YES);
            if (webviewResponseCompletionBlock)
            {
                webviewResponseCompletionBlock(nil, mismatchError);
            }
            return;
        }

        if ([NSString msidIsStringNilOrBlank:parentResponse.state]
            || [NSString msidIsStringNilOrBlank:self.switchBrowserResumeResponse.state])
        {
            NSError *missingError = MSIDCreateError(MSIDOAuthErrorDomain,
                                                    MSIDErrorServerInvalidState,
                                                    @"Missing state in nested switch_browser_resume flow.",
                                                    nil,
                                                    MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISSING,
                                                    nil,
                                                    requestParameters.correlationId,
                                                    nil,
                                                    YES);
            if (webviewResponseCompletionBlock)
            {
                webviewResponseCompletionBlock(nil, missingError);
            }
            return;
        }

        if (![self.switchBrowserResumeResponse.state isEqualToString:parentResponse.state])
        {
            NSError *mismatchError = MSIDCreateError(MSIDOAuthErrorDomain,
                                                     MSIDErrorServerInvalidState,
                                                     @"State parameter mismatch in nested switch_browser_resume flow.",
                                                     nil,
                                                     MSID_SWITCH_BROWSER_SUB_ERROR_STATE_MISMATCH,
                                                     nil,
                                                     requestParameters.correlationId,
                                                     nil,
                                                     YES);
            if (webviewResponseCompletionBlock)
            {
                webviewResponseCompletionBlock(nil, mismatchError);
            }
            return;
        }
    }
    else if ([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_STATE_DUNA_CBA])
    {
        NSError *stateValidationError = nil;
        
        BOOL stateValidated = [MSIDSwitchBrowserResponse validateStateParameter:self.switchBrowserResumeResponse.state
                                                                  expectedState:parentResponse.state.msidBase64UrlDecode
                                                                          error:&stateValidationError];
        if (!stateValidated)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, requestParameters, @"Resume operation rejected due to state validation failure");
            if (webviewResponseCompletionBlock)
            {
                webviewResponseCompletionBlock(nil, stateValidationError);
            }
            return;
        }
    }

    BOOL requireAbsoluteAADHTTPS = isNestedFlow || self.switchBrowserResumeResponse.requiresAbsoluteAADHTTPSActionURI;
    if (![MSIDSwitchBrowserResponse isValidSwitchBrowserActionURI:self.switchBrowserResumeResponse.actionUri
                                          requireAbsoluteAADHTTPS:requireAbsoluteAADHTTPS])
    {
        NSError *invalidActionError = MSIDCreateError(MSIDOAuthErrorDomain,
                                                      MSIDErrorServerInvalidResponse,
                                                      @"action_uri is invalid or untrusted.",
                                                      nil,
                                                      MSID_SWITCH_BROWSER_SUB_ERROR_INVALID_ACTION_URI,
                                                      nil,
                                                      requestParameters.correlationId,
                                                      nil,
                                                      YES);
        if (webviewResponseCompletionBlock)
        {
            webviewResponseCompletionBlock(nil, invalidActionError);
        }
        return;
    }
    
    webRequestConfiguration.startURL = [[NSURL alloc] initWithString:self.switchBrowserResumeResponse.actionUri];
    // Never carry Sec-MS-AppId onto switch_browser_resume requests.
    [webRequestConfiguration consumePendingInitialAuthorizeOwnerAppId];
    NSMutableDictionary *customHeaders = [webRequestConfiguration.customHeaders mutableCopy] ?: [NSMutableDictionary new];
    customHeaders[@"Authorization"] = [NSString stringWithFormat:@"Bearer %@", self.switchBrowserResumeResponse.switchBrowserSessionToken];

    if (![MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_IGNORE_COOKIES_IN_DUNA_RESUME])
    {
        if (customHeaders[MSID_REFRESH_TOKEN_CREDENTIAL] && [customHeaders[@"Cookie"] isEqualToString:@""])
        {
            [customHeaders removeObjectForKey:@"Cookie"];
        }
    }
    
    webRequestConfiguration.customHeaders = customHeaders;
    
    NSObject<MSIDWebviewInteracting> *webView = [oauthFactory.webviewFactory webViewWithConfiguration:webRequestConfiguration
                                                                                    requestParameters:requestParameters
                                                                 externalDecidePolicyForBrowserAction:decidePolicyForBrowserActionBlock
                                                                                              context:requestParameters];
    
    if (!webView)
    {
        NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Unexpected error. Didn't find any supported web browsers.", nil, nil, nil, nil, nil, YES);
        if (webviewResponseCompletionBlock)
        {
            webviewResponseCompletionBlock(nil, error);
        }
        return;
    }

    if (requestParameters.webviewConfigurationBlock)
    {
        [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
            requestParameters.webviewConfigurationBlock(webView);
        }];
    }
    
    [MSIDWebviewAuthorization startSessionWithWebView:webView
                                        oauth2Factory:oauthFactory
                                        configuration:webRequestConfiguration
                                              context:requestParameters
                                    completionHandler:webviewResponseCompletionBlock];
}

@end
