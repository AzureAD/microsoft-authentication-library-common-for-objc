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

#import "MSIDOAuth2EmbeddedWebviewController.h"
#import "MSIDError.h"
#import "MSIDChallengeHandler.h"
#import "MSIDAuthority.h"
#import "MSIDWorkPlaceJoinConstants.h"
#import "MSIDAADNetworkConfiguration.h"
#import "MSIDNotifications.h"

#import "MSIDTelemetry+Internal.h"
#import "MSIDTelemetryUIEvent.h"
#import "MSIDTelemetryEventStrings.h"
#import "MSIDMainThreadUtil.h"
#import "MSIDAppExtensionUtil.h"
#import "MSIDFlightManager.h"
#import "MSIDWebviewNavigationDecision.h"
#import "MSIDOnboardingBlobBuilder.h"
#import "MSIDOnboardingBlobFieldKeys.h"
#import "MSIDWebAuthNUtil.h"
#import "MSIDInteractiveRequestParameters.h"
#import "MSIDExecutionFlowConstants.h"
#import "MSIDExecutionFlowLogger.h"
#import "MSIDAADAuthority.h"
#import "MSIDWebviewConstants.h"
#import "MSIDMobileOnboardingState.h"
#import "MSIDSwitchBrowserResponse.h"
#import "NSURL+MSIDExtensions.h"
#if TARGET_OS_IPHONE && !MSID_EXCLUDE_WEBKIT
#import "MSIDWebCPScriptMessageHandler.h"
#import "MSIDWebCPOnboardingReadinessContract.h"
#endif

#if !MSID_EXCLUDE_WEBKIT

@interface MSIDOAuth2EmbeddedWebviewController()

@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *customHeaders;
@property (nonatomic) NSLock *ownerHeaderLock;
@property (nonatomic, copy) NSString *pendingInitialAuthorizeOwnerAppId;
@property (nonatomic, copy) NSURL *initialAuthorizeWireGateURL;
@property (nonatomic) BOOL allowInitialAuthorizeWireOwnerHeader;
@property (nonatomic) BOOL usedCustomHeaderProviderReloadForOwnerHeader;
@property (nonatomic) NSUInteger navigationLifecycleGeneration;
#if TARGET_OS_IPHONE
@property (nonatomic) MSIDWebCPScriptMessageHandler *webCPScriptMessageHandler;
#endif

@end

@implementation MSIDOAuth2EmbeddedWebviewController
{
    NSURL *_endURL;
    MSIDWebUICompletionHandler _completionHandler;

    NSLock *_completionLock;
    NSTimer *_spinnerTimer; // Used for managing the activity spinner
    
    id<MSIDRequestContext> _context;
    
    NSString *_telemetryRequestId;
#if !EXCLUDE_FROM_MSALCPP
    MSIDTelemetryUIEvent *_telemetryEvent;
#endif
}

// Backed by readonly properties declared in the public header.
@synthesize endURL = _endURL;

#if AD_BROKER
NSString *const SSO_EXTENSION_USER_DEFAULTS_KEY = @"group.com.microsoft.azureauthenticator.sso";
NSString *const CAMERA_CONSENT_PROMPT_SUPPRESS_KEY = @"Microsoft.Broker.Feature.suppress_camera_consent";
NSString *const SDM_CAMERA_CONSENT_PROMPT_SUPPRESS_KEY = @"Microsoft.Broker.Feature.sdm_suppress_camera_consent";
#endif

- (id)initWithStartURL:(NSURL *)startURL
                endURL:(NSURL *)endURL
               webview:(WKWebView *)webview
         customHeaders:(NSDictionary<NSString *, NSString *> *)customHeaders
        platfromParams:(MSIDWebViewPlatformParams *)platformParams
               context:(id<MSIDRequestContext>)context
{
    if (!startURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning,context, @"Attempted to start with nil URL");
        return nil;
    }
    
    if (!endURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning,context, @"Attempted to start with nil endURL");
        return nil;
    }
    
    self = [super initWithContext:context
                   platformParams:platformParams];

    if (self)
    {
        self.webView = webview;
        _startURL = startURL;
        _initialAuthorizeURL = [startURL copy];
        _endURL = endURL;
        self.customHeaders = customHeaders;
        
        _completionLock = [[NSLock alloc] init];
        _ownerHeaderLock = [[NSLock alloc] init];

        _context = context;
        
        self.complete = NO;
        _navigationLifecycleGeneration = 0;
    }
    
    return self;
}

- (void)setCustomHeaders:(NSDictionary<NSString *, NSString *> *)customHeaders
{
    _customHeaders = [MSIDBaseWebRequestConfiguration dictionaryByStrippingEwvOwnerHeader:customHeaders];
}

- (void)setPendingInitialAuthorizeOwnerAppId:(NSString *)appId
{
    [self.ownerHeaderLock lock];
    _pendingInitialAuthorizeOwnerAppId = [appId copy];
    [self.ownerHeaderLock unlock];
}

- (NSString *)consumePendingInitialAuthorizeOwnerAppId
{
    [self.ownerHeaderLock lock];
    NSString *appId = _pendingInitialAuthorizeOwnerAppId;
    _pendingInitialAuthorizeOwnerAppId = nil;
    [self.ownerHeaderLock unlock];
    return appId;
}

+ (BOOL)isURL:(NSURL *)candidate equivalentToInitialAuthorizeURL:(NSURL *)expected
{
    if (![candidate msidIsStrictHTTPSURL] || ![expected msidIsStrictHTTPSURL])
    {
        return NO;
    }

    if ([candidate.host caseInsensitiveCompare:expected.host] != NSOrderedSame)
    {
        return NO;
    }

    NSURLComponents *candidateComponents = [NSURLComponents componentsWithURL:candidate resolvingAgainstBaseURL:NO];
    NSURLComponents *expectedComponents = [NSURLComponents componentsWithURL:expected resolvingAgainstBaseURL:NO];
    if (!candidateComponents || !expectedComponents)
    {
        return NO;
    }

    NSString *candidatePath = candidateComponents.percentEncodedPath.length ? candidateComponents.percentEncodedPath : @"/";
    NSString *expectedPath = expectedComponents.percentEncodedPath.length ? expectedComponents.percentEncodedPath : @"/";
    if (![candidatePath isEqualToString:expectedPath])
    {
        return NO;
    }

    NSString *candidateQuery = candidateComponents.percentEncodedQuery ?: @"";
    NSString *expectedQuery = expectedComponents.percentEncodedQuery ?: @"";
    return [candidateQuery isEqualToString:expectedQuery];
}

+ (void)purgeEwvOwnerCookiesFromCookieStore:(WKHTTPCookieStore *)cookieStore
                                 completion:(void (^)(void))completion
{
    if (!cookieStore)
    {
        if (completion)
        {
            completion();
        }
        return;
    }

    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        [cookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
            NSMutableArray<NSHTTPCookie *> *matchingCookies = [NSMutableArray new];
            for (NSHTTPCookie *cookie in cookies)
            {
                if ([cookie.name caseInsensitiveCompare:MSID_EWV_OWNER_COOKIE_NAME] == NSOrderedSame)
                {
                    [matchingCookies addObject:cookie];
                }
            }

            if (matchingCookies.count == 0)
            {
                if (completion)
                {
                    completion();
                }
                return;
            }

            dispatch_group_t group = dispatch_group_create();
            for (NSHTTPCookie *cookie in matchingCookies)
            {
                dispatch_group_enter(group);
                [cookieStore deleteCookie:cookie completionHandler:^{
                    dispatch_group_leave(group);
                }];
            }

            dispatch_group_notify(group, dispatch_get_main_queue(), ^{
                if (completion)
                {
                    completion();
                }
            });
        }];
    }];
}

- (BOOL)requestContainsEwvOwnerHeader:(NSURLRequest *)request
{
    for (NSString *headerKey in request.allHTTPHeaderFields)
    {
        if ([headerKey caseInsensitiveCompare:MSID_EWV_OWNER_APP_ID_HEADER_NAME] == NSOrderedSame)
        {
            return YES;
        }
    }
    return NO;
}

- (NSMutableURLRequest *)mutableRequestByStrippingEwvOwnerHeader:(NSURLRequest *)request
{
    NSMutableURLRequest *mutableRequest = [request mutableCopy];
    NSArray<NSString *> *keys = [mutableRequest.allHTTPHeaderFields.allKeys copy];
    for (NSString *key in keys)
    {
        if ([key caseInsensitiveCompare:MSID_EWV_OWNER_APP_ID_HEADER_NAME] == NSOrderedSame)
        {
            [mutableRequest setValue:nil forHTTPHeaderField:key];
        }
    }
    return mutableRequest;
}

- (BOOL)enforceEwvOwnerHeaderWireGateForNavigationAction:(WKNavigationAction *)navigationAction
                                         decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
    BOOL isMainFrame = (!navigationAction.targetFrame || navigationAction.targetFrame.isMainFrame);
    if (![self requestContainsEwvOwnerHeader:navigationAction.request])
    {
        if (isMainFrame)
        {
            self.allowInitialAuthorizeWireOwnerHeader = NO;
            self.initialAuthorizeWireGateURL = nil;
        }
        return YES;
    }

    BOOL isEligible = self.allowInitialAuthorizeWireOwnerHeader
        && isMainFrame
        && [MSIDAADAuthority isRecognizedAADHost:navigationAction.request.URL.host]
        && [self.class isURL:navigationAction.request.URL equivalentToInitialAuthorizeURL:self.initialAuthorizeWireGateURL];

    self.allowInitialAuthorizeWireOwnerHeader = NO;
    self.initialAuthorizeWireGateURL = nil;

    if (isEligible)
    {
        return YES;
    }

    MSID_LOG_WITH_CTX(MSIDLogLevelWarning, self.context, @"Stripping Sec-MS-AppId header from non-initial or mismatched navigation.");
    decisionHandler(WKNavigationActionPolicyCancel);
    if (navigationAction.request.HTTPBodyStream)
    {
        NSError *streamError = MSIDCreateError(MSIDErrorDomain,
                                               MSIDErrorInternal,
                                               @"Blocked unexpected Sec-MS-AppId header on streamed navigation request.",
                                               nil,
                                               nil,
                                               nil,
                                               self.context.correlationId,
                                               nil,
                                               NO);
        [self endWebAuthWithURL:nil error:streamError];
    }
    else
    {
        NSMutableURLRequest *sanitizedRequest = [self mutableRequestByStrippingEwvOwnerHeader:navigationAction.request];
        [self loadRequest:sanitizedRequest];
    }
    return NO;
}

-(void)dealloc
{
#if TARGET_OS_IPHONE
    WKWebView *webView = self.webView;
    MSIDWebCPScriptMessageHandler *handler = self.webCPScriptMessageHandler;
    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        [handler detachFromWebView:webView];
    }];
#endif
    if ([self.webView.navigationDelegate isEqual:self])
    {
        [self.webView setNavigationDelegate:nil];
    }
    if ([self.webView.UIDelegate isEqual:self])
    {
        [self.webView setUIDelegate:nil];
    }
    
    self.webView = nil;
}

- (void)startWithCompletionHandler:(MSIDWebUICompletionHandler)completionHandler
{
    if (!completionHandler)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning,_context, @"CompletionHandler cannot be nil for interactive session.");
        return;
    }
    
    // Save the completion block
    _completionHandler = [completionHandler copy];
    
    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        
        NSError *error = nil;
        [self loadView:&error];
        if (error)
        {
            [self endWebAuthWithURL:nil error:error];
            return;
        }
        
        NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:self.startURL];
        for (NSString *headerKey in self.customHeaders)
        {
            [request addValue:self.customHeaders[headerKey] forHTTPHeaderField:headerKey];
        }

        self.initialAuthorizeWireGateURL = nil;
        self.allowInitialAuthorizeWireOwnerHeader = NO;
        self.usedCustomHeaderProviderReloadForOwnerHeader = NO;

        NSString *pendingOwnerAppId = [self consumePendingInitialAuthorizeOwnerAppId];
        NSObject *contextObject = (NSObject *)self.context;
        MSIDInteractiveRequestParameters *interactiveParams = [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
            ? (MSIDInteractiveRequestParameters *)contextObject
            : nil;

        if (![NSString msidIsStringNilOrBlank:pendingOwnerAppId]
            && [self.startURL msidIsStrictHTTPSURL]
            && [MSIDAADAuthority isRecognizedAADHost:self.startURL.host])
        {
            [request setValue:pendingOwnerAppId forHTTPHeaderField:MSID_EWV_OWNER_APP_ID_HEADER_NAME];
            self.initialAuthorizeWireGateURL = self.startURL;
            self.allowInitialAuthorizeWireOwnerHeader = YES;
            if (self.webView)
            {
                interactiveParams.mobileOnboardingState.didSendEwvOwnerHeaderInWebView = YES;
            }
        }

        MSIDMobileOnboardingState *onboardingState = interactiveParams.mobileOnboardingState;
        WKHTTPCookieStore *cookieStore = self.webView.configuration.websiteDataStore.httpCookieStore;
        if (onboardingState.hasRecordedInitialAuthorizeOwnerDecision
            && !onboardingState.isEwvOwnerProtocolEnabled
            && cookieStore)
        {
            NSUInteger generation = self.navigationLifecycleGeneration;
            [self.class purgeEwvOwnerCookiesFromCookieStore:cookieStore completion:^{
                if (self.complete || self.navigationLifecycleGeneration != generation)
                {
                    return;
                }
                [self startRequest:request];
            }];
            return;
        }
        
        [self startRequest:request];
        
    }];
}

- (void)cancelProgrammatically
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Canceled web view controller.");
    
    // End web auth with error
    NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorSessionCanceledProgrammatically, @"Authorization session was cancelled programmatically.", nil, nil, nil, self.context.correlationId, nil, NO);
    
    CONDITIONAL_UI_EVENT_SET_IS_CANCELLED(_telemetryEvent, YES);
    [self endWebAuthWithURL:nil error:error];
}

- (void)dismiss
{
    [self cancelProgrammatically];
}

- (void)userCancel
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Canceled web view controller by the user.");
    
    // End web auth with error
    NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorUserCancel, @"User cancelled the authorization session.", nil, nil, nil, self.context.correlationId, nil, NO);
    
    CONDITIONAL_UI_EVENT_SET_IS_CANCELLED(_telemetryEvent, YES);
    [self endWebAuthWithURL:nil error:error];
}

- (BOOL)loadView:(NSError *__autoreleasing*)error
{
    // create and load the view if not provided
    BOOL result = [super loadView:error];

#if TARGET_OS_IPHONE
    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    if (result && self.webView && bundlePath.length > 0
        && ![bundlePath.pathExtension.lowercaseString isEqualToString:@"appex"]
        && ![MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_DISABLE_WEBCP_ONBOARDING_READINESS])
    {
        self.webCPScriptMessageHandler = [MSIDWebCPScriptMessageHandler
                                          attachToWebView:self.webView
                                          readinessProvider:nil
                                          readinessContract:[MSIDWebCPOnboardingReadinessContract new]];
    }
#endif
    
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;

#if !EXCLUDE_FROM_MSALCPP
#if DEBUG
    // Allows debugging using Safari Web Tools when physical device connected to Mac
    if (@available(iOS 16.4, macOS 13.3, *)) {
        [self.webView setInspectable:YES];
    }
#endif
#endif
    
    return result;
}

- (void)endWebAuthWithURL:(NSURL *)endURL
                    error:(NSError *)error
{
    if (self.complete)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"endWebAuthWithURL called for a second time, disregarding");
        return;
    }
#if TARGET_OS_IPHONE
    WKWebView *readinessWebView = self.webView;
    MSIDWebCPScriptMessageHandler *webCPHandler = self.webCPScriptMessageHandler;
    self.webCPScriptMessageHandler = nil;
    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        [webCPHandler detachFromWebView:readinessWebView];
    }];
#endif
    self.navigationLifecycleGeneration++;
    self.allowInitialAuthorizeWireOwnerHeader = NO;
    self.initialAuthorizeWireGateURL = nil;
    [self consumePendingInitialAuthorizeOwnerAppId];
    self.complete = YES;
    
    // Record the terminal onboarding step on the shared builder
    if (_onboardingBlobBuilder)
    {
        [_onboardingBlobBuilder finalizeForEndURL:endURL error:error];
        _onboardingBlobBuilder = nil;
    }

    BOOL enableSpinnerFix = [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SPINNER_FIX];
    
    if (enableSpinnerFix)
    {
        [self stopSpinner];
    }
    
    if (error)
    {
        // TODO: https://identitydivision.visualstudio.com/Engineering/_workitems/edit/3539094
        [MSIDNotifications notifyWebAuthDidFailWithError:error];
    }
    else
    {
        [MSIDNotifications notifyWebAuthDidCompleteWithURL:endURL];
    }
    
    CONDITIONAL_STOP_EVENT(CONDITIONAL_SHARED_INSTANCE, _telemetryRequestId, _telemetryEvent);
    
    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Dismissed web view controller.");
        [self dismissWebview:^{[self dispatchCompletionBlock:endURL error:error];}];
    }];
    
    return;
}

- (void)dispatchCompletionBlock:(NSURL *)url error:(NSError *)error
{
    // NOTE: It is possible that competition between a successful completion
    //       and the user cancelling the authentication dialog can
    //       occur causing this method to be called twice. The competition
    //       cannot be blocked at its root, and so this method must
    //       be resilient to this condition and should not generate
    //       two callbacks.
    [_completionLock lock];
    
    [MSIDChallengeHandler resetHandlers];
    
    if (_completionHandler)
    {
        MSIDWebUICompletionHandler completionHandler = _completionHandler;
        _completionHandler = nil;
        [_completionLock unlock];
        
        completionHandler(url, error);
    }
    else
    {
        [_completionLock unlock];
    }
}

- (void)startRequest:(NSURLRequest *)request
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Presenting web view controller.");
    
    _telemetryRequestId = [_context telemetryRequestId];
    CONDITIONAL_START_EVENT(CONDITIONAL_SHARED_INSTANCE, _telemetryRequestId, MSID_TELEMETRY_EVENT_UI_EVENT);
#if !EXCLUDE_FROM_MSALCPP
    _telemetryEvent = [[MSIDTelemetryUIEvent alloc] initWithName:MSID_TELEMETRY_EVENT_UI_EVENT
                                                         context:_context];
#endif
    [self loadRequest:request];
    [self presentView];
}

- (void)loadRequest:(NSURLRequest *)request
{
    [self.webView loadRequest:request];
}

#pragma mark - WKNavigationDelegate Protocol

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
    NSURL *requestURL = navigationAction.request.URL;
    
    MSID_LOG_WITH_CTX_PII(MSIDLogLevelVerbose, self.context, @"-decidePolicyForNavigationAction host: %@", MSID_PII_LOG_TRACKABLE(requestURL.host));
    
    if ([self shouldSendNavigationNotification:requestURL navigationAction:navigationAction])
    {
        [MSIDNotifications notifyWebAuthDidStartLoad:requestURL userInfo:webView ? @{@"webview" : webView} : nil];
    }

    [self decidePolicyForNavigationAction:navigationAction webview:webView decisionHandler:decisionHandler];
}

- (void)webView:(__unused WKWebView *)webView didStartProvisionalNavigation:(null_unspecified __unused WKNavigation *)navigation
{
    if (!self.loading)
    {
        self.loading = YES;
        if (_spinnerTimer)
        {
            [_spinnerTimer invalidate];
        }
        _spinnerTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                         target:self
                                                       selector:@selector(onStartLoadingIndicator:)
                                                       userInfo:nil
                                                        repeats:NO];
        [_spinnerTimer setTolerance:0.3];
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(null_unspecified __unused WKNavigation *)navigation
{
    NSURL *url = webView.URL;
#if MSAL_JS_AUTOMATION
    [webView evaluateJavaScript:self.clientAutomationScript completionHandler:nil];
#endif
    
    [self notifyFinishedNavigation:url webView:webView];
}

- (void)webView:(__unused WKWebView *)webView didFailNavigation:(null_unspecified __unused WKNavigation *)navigation withError:(NSError *)error
{
    [self webAuthFailWithError:error];
}

- (void)webView:(__unused WKWebView *)webView didFailProvisionalNavigation:(__unused WKNavigation *)navigation withError:(NSError *)error
{
    [self webAuthFailWithError:error];
}

- (void)webView:(WKWebView *)webView didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(ChallengeCompletionHandler)completionHandler
{
    NSString *authMethod = [challenge.protectionSpace.authenticationMethod lowercaseString];
    
    MSID_LOG_WITH_CTX(MSIDLogLevelVerbose,self.context,
                     @"%@ - %@. Previous challenge failure count: %ld",
                     @"webView:didReceiveAuthenticationChallenge:completionHandler",
                     authMethod, (long)challenge.previousFailureCount);
    
    [MSIDChallengeHandler handleChallenge:challenge
                                  webview:webView
#if TARGET_OS_IPHONE
                         parentController:self.parentController
#endif
                                  context:self.context
                        completionHandler:completionHandler];
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler
{
    WKNavigationResponsePolicy responsePolicy = WKNavigationResponsePolicyAllow;

    NSHTTPURLResponse *response = nil;
    if (navigationResponse && [navigationResponse.response isKindOfClass:[NSHTTPURLResponse class]])
    {
        response = (NSHTTPURLResponse *)navigationResponse.response;
    }

    if (response)
    {
        id contextObject = self.context;
        MSIDInteractiveRequestParameters *interactiveRequestParameters =
            [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
                ? (MSIDInteractiveRequestParameters *)contextObject : nil;

        if (interactiveRequestParameters.isNewMobileOnboardingFlow)
        {
            // In the new onboarding flow, the navigation delegate processes telemetry
            // and checks for ASWebAuthenticationSession hand-off in a single call.
            id<MSIDWebviewNavigationDelegate> strongNavigationDelegate = self.navigationDelegate;
            if ((strongNavigationDelegate)
                && [strongNavigationDelegate respondsToSelector:@selector(processNavigationResponseAndCheckForASWebAuthHandoff:embeddedWebviewController:)])
            {
                BOOL didHandoff = [strongNavigationDelegate processNavigationResponseAndCheckForASWebAuthHandoff:response
                                                            embeddedWebviewController:self];

#if !MSID_EXCLUDE_SYSTEMWV
                // If a hand-off is signaled, and the navigation delegate implements the hand-off method, perform the hand-off to ASWebAuthenticationSession and cancel the current navigation.
                if (didHandoff
                    && [strongNavigationDelegate respondsToSelector:@selector(performASWebAuthenticationHandoffWithCompletion:)])
                {
                    NSURL *responseURL = response.URL;
                    responsePolicy = WKNavigationResponsePolicyCancel;
                    [strongNavigationDelegate performASWebAuthenticationHandoffWithCompletion:^(MSIDWebviewNavigationDecision *decision, NSError *error)
                    {
                        [self performNavigationDecision:decision
                                             requestURL:responseURL
                                                  error:error];
                    }];
                }
#endif // !MSID_EXCLUDE_SYSTEMWV
            }
        }
        else
        {
            // Legacy flow: process onboarding telemetry locally.
            MSIDOnboardingBlobBuilder *builder = self.onboardingBlobBuilder;
            if (builder && response)
            {
                [builder processResponseHeaders:response.allHeaderFields responseURL:response.URL];
            }
        }

        if (self.navigationResponseBlock)
        {
            self.navigationResponseBlock(response);
        }
    }

    decisionHandler(responsePolicy);
}

- (void)completeWebAuthWithURL:(NSURL *)endURL
{
    MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, self.context, @"-completeWebAuthWithURL: %@", [endURL msidPIINullifiedURL]);
    
    [self endWebAuthWithURL:endURL error:nil];
}

// Authentication failed somewhere
- (void)webAuthFailWithError:(NSError *)error
{
    if (self.complete)
    {
        return;
    }
    
    if ([error.domain isEqualToString:NSURLErrorDomain] && NSURLErrorCancelled == error.code)
    {
        //This is a common error that webview generates and could be ignored.
        //See this thread for details: https://discussions.apple.com/thread/1727260
        return;
    }
    
    [self stopSpinner];
    
    // WebKitErrorDomain includes WebKitErrorFrameLoadInterruptedByPolicyChange and
    // other web page errors like JavaUnavailable etc. Ignore them here.
    if([error.domain isEqualToString:@"WebKitErrorDomain"])
    {
        return;
    }
    
    MSID_LOG_WITH_CTX_PII(MSIDLogLevelError, self.context, @"-webAuthFailWithError: %@", MSID_PII_LOG_MASKABLE(error));
    
    [self endWebAuthWithURL:nil error:error];
}

#pragma mark - URL scheme helpers

- (BOOL)shouldOpenURLInSystemBrowser:(NSURL *)url targetFrame:(WKFrameInfo *)targetFrame
{
    NSString *scheme = url.scheme.lowercaseString;

    if (!scheme.length)
    {
        return NO;
    }

    // Open https links targeting a new window (targetFrame == nil) or non-http(s) scheme URLs
    return ([scheme isEqualToString:@"https"] && !targetFrame) || ![scheme hasPrefix:@"http"];
}

- (void)decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                                webview:(__unused WKWebView *)webView
                        decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
    NSURL *requestURL = navigationAction.request.URL;
    NSString *requestURLString = [requestURL.absoluteString lowercaseString];
    
    // Stop at the end URL.
    if ([requestURLString hasPrefix:[_endURL.absoluteString lowercaseString]])
    {
        if (([MSIDSwitchBrowserResponse isDUNAActionUrl:requestURL operation:MSID_BROWSER_RESPONSE_SWITCH_BROWSER]
             || [MSIDSwitchBrowserResponse isDUNAActionUrl:requestURL operation:MSID_BROWSER_RESPONSE_SWITCH_BROWSER_RESUME])
            && ((navigationAction.sourceFrame && !navigationAction.sourceFrame.isMainFrame)
                || (navigationAction.targetFrame && !navigationAction.targetFrame.isMainFrame)))
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelWarning, self.context,
                              @"Rejecting switch_browser redirect outside the main frame.");
            decisionHandler(WKNavigationActionPolicyCancel);
            return;
        }

        NSURL *url = navigationAction.request.URL;
        [self completeWebAuthWithURL:url];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    
    if ([requestURLString isEqualToString:@"about:blank"] || [requestURLString isEqualToString:@"about:srcdoc"])
    {
        decisionHandler(WKNavigationActionPolicyAllow);
        return;
    }
    
    // Handle anchor links that were clicked
    if ([navigationAction navigationType] == WKNavigationTypeLinkActivated)
    {
        //Open secure web links with target=new window in default browser or non-web links with URL schemes that can be opened by the application
        // If the target of the navigation is a new window, navigationAction.targetFrame is nil. (See discussions in : https://developer.apple.com/documentation/webkit/wknavigationaction/1401918-targetframe?language=objc)
        if ([self shouldOpenURLInSystemBrowser:requestURL targetFrame:navigationAction.targetFrame])
        {
            MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, self.context, @"Opening URL outside embedded webview with scheme: %@ host: %@", requestURL.scheme, MSID_PII_LOG_TRACKABLE(requestURL.host));
            [MSIDAppExtensionUtil sharedApplicationOpenURL:requestURL];
            [self notifyFinishedNavigation:requestURL webView:webView];
            decisionHandler(WKNavigationActionPolicyCancel);
            return;
        }
    }
    
    // redirecting to non-https url is not allowed
    if (![requestURL.scheme.lowercaseString isEqualToString:@"https"])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Server is redirecting to a non-https url");
        
        NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerNonHttpsRedirect, @"The server has redirected to a non-https url.", nil, nil, nil, self.context.correlationId, nil, NO);
        [self endWebAuthWithURL:nil error:error];
        
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    
    if (self.customHeaderProvider)
    {
        // Only forward custom headers to a recognized AAD host (known static cloud or a cloud
        // discovered via instance metadata), matching the hosts the custom header provider accepts.
        // requestURL.host can be nil even for https URLs; treat a missing host as untrusted so we
        // never hand a nil host to the trust check or the provider, and let navigation continue.
        NSString *requestHost = requestURL.host.lowercaseString;
        if ([NSString msidIsStringNilOrBlank:requestHost] || ![MSIDAADAuthority isRecognizedAADHost:requestHost])
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context, @"Skipped attaching custom headers because the navigation host is not a known AAD host.");

            if (self.context.correlationId)
            {
                MSIDExecutionFlowInsertTag(MSIDCustomHeaderTagToString(MSIDCustomHeaderSkippedUntrustedHostTag), nil, self.context.correlationId);
            }

            if (![self enforceEwvOwnerHeaderWireGateForNavigationAction:navigationAction decisionHandler:decisionHandler])
            {
                return;
            }
            decisionHandler(WKNavigationActionPolicyAllow);
            return;
        }

        NSUInteger generation = self.navigationLifecycleGeneration;
        [self.customHeaderProvider getCustomHeaders:navigationAction.request
                                            forHost:requestURL.host
                                    completionBlock:^(NSDictionary<NSString *, NSString *> *extraHeaders, NSError *error){
            [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
                if (self.complete || self.navigationLifecycleGeneration != generation)
                {
                    decisionHandler(WKNavigationActionPolicyCancel);
                    return;
                }

                NSDictionary<NSString *, NSString *> *sanitizedExtraHeaders = [MSIDBaseWebRequestConfiguration dictionaryByStrippingEwvOwnerHeader:extraHeaders];
                if (sanitizedExtraHeaders && sanitizedExtraHeaders.count > 0)
                {
                    NSMutableURLRequest *newUrlRequest = [navigationAction.request mutableCopy];
                    BOOL didApplyHeader = NO;

                    for (NSString *headerKey in sanitizedExtraHeaders)
                    {
                        if (![NSString msidIsStringNilOrBlank:sanitizedExtraHeaders[headerKey]])
                        {
                            [newUrlRequest setValue:sanitizedExtraHeaders[headerKey] forHTTPHeaderField:headerKey];
                            didApplyHeader = YES;
                        }
                    }

                    // Only cancel + reload when at least one nonblank header was actually attached.
                    // A dictionary of only blank values would otherwise reload the identical request,
                    // looping on every navigation while falsely recording that headers were added.
                    if (didApplyHeader)
                    {
                        if ([self requestContainsEwvOwnerHeader:newUrlRequest])
                        {
                            BOOL isMainFrame = (!navigationAction.targetFrame || navigationAction.targetFrame.isMainFrame);
                            BOOL canPreserveOwnerHeaderOnReload = self.allowInitialAuthorizeWireOwnerHeader
                                && !self.usedCustomHeaderProviderReloadForOwnerHeader
                                && isMainFrame
                                && [MSIDAADAuthority isRecognizedAADHost:navigationAction.request.URL.host]
                                && [self.class isURL:navigationAction.request.URL equivalentToInitialAuthorizeURL:self.initialAuthorizeWireGateURL];
                            if (canPreserveOwnerHeaderOnReload)
                            {
                                self.usedCustomHeaderProviderReloadForOwnerHeader = YES;
                            }
                            else
                            {
                                self.allowInitialAuthorizeWireOwnerHeader = NO;
                                self.initialAuthorizeWireGateURL = nil;
                                if (navigationAction.request.HTTPBodyStream)
                                {
                                    decisionHandler(WKNavigationActionPolicyCancel);
                                    NSError *streamError = MSIDCreateError(MSIDErrorDomain,
                                                                           MSIDErrorInternal,
                                                                           @"Blocked unexpected Sec-MS-AppId header on streamed navigation request.",
                                                                           nil,
                                                                           nil,
                                                                           nil,
                                                                           self.context.correlationId,
                                                                           nil,
                                                                           NO);
                                    [self endWebAuthWithURL:nil error:streamError];
                                    return;
                                }
                                newUrlRequest = [self mutableRequestByStrippingEwvOwnerHeader:newUrlRequest];
                            }
                        }

                        if (self.context.correlationId)
                        {
                            MSIDExecutionFlowInsertTag(MSIDCustomHeaderTagToString(MSIDCustomHeaderAddedTag), nil, self.context.correlationId);
                        }

                        decisionHandler(WKNavigationActionPolicyCancel);
                        [self loadRequest:newUrlRequest];
                        return;
                    }
                }
                
                if (error)
                {
                    MSID_LOG_WITH_CTX_PII(MSIDLogLevelError, nil, @"Error received while getting custom headers in embedded webview: %@", MSID_PII_LOG_MASKABLE(error));
                }
                
                if (![self enforceEwvOwnerHeaderWireGateForNavigationAction:navigationAction decisionHandler:decisionHandler])
                {
                    return;
                }
                decisionHandler(WKNavigationActionPolicyAllow);
                return;
            }];
        }];
    }
    else
    {
        if (![self enforceEwvOwnerHeaderWireGateForNavigationAction:navigationAction decisionHandler:decisionHandler])
        {
            return;
        }
        decisionHandler(WKNavigationActionPolicyAllow);
    }
}

- (void)webView:(WKWebView *)webView didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation
{
    NSURL *url = webView.URL;
    if (url && [url.absoluteString containsString:[NSString stringWithFormat:@"%@=", MSID_SSO_NONCE_QUERY_PARAM_KEY]])
    {
        [self completeWebAuthWithURL:url];
    }
}

#pragma mark - WKUIDelegate Protocol

- (WKWebView *)webView:(WKWebView *)webView
createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)navigationAction
        windowFeatures:(WKWindowFeatures *)windowFeatures
{
    if ([[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_DISABLE_OPEN_NEW_WINDOW_IN_BROWSER])
    {
        return nil;
    }

    NSURL *requestURL = navigationAction.request.URL;

    // Skip link-activated navigations — decidePolicyForNavigationAction: already handles
    // target="_blank" anchor clicks by opening them in the system browser.
    if (navigationAction.navigationType == WKNavigationTypeLinkActivated)
    {
        return nil;
    }

    // For other new-window requests (e.g. window.open()), use the same scheme gating
    // as decidePolicyForNavigationAction:. targetFrame is nil for new-window requests.
    if ([self shouldOpenURLInSystemBrowser:requestURL targetFrame:nil])
    {
        MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, self.context, @"Opening new window URL in system browser with scheme: %@ host: %@", requestURL.scheme, MSID_PII_LOG_TRACKABLE(requestURL.host));
        [MSIDAppExtensionUtil sharedApplicationOpenURL:requestURL];
        [self notifyFinishedNavigation:requestURL webView:webView];
    }

    // Return nil to prevent WKWebView from creating a new web view
    return nil;
}

#if AD_BROKER
- (void) webView:(WKWebView *)webView
requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin
initiatedByFrame:(WKFrameInfo *)frame
            type:(WKMediaCaptureType)type
 decisionHandler:(void (^)(WKPermissionDecision decision))decisionHandler API_AVAILABLE(ios(15.0), macos(12.0))
{
    // Prompt suppression is only allowed for the camera
    if (type == WKMediaCaptureTypeCamera)
    {
        NSUserDefaults *userDefaults = [[NSUserDefaults alloc] initWithSuiteName:SSO_EXTENSION_USER_DEFAULTS_KEY];
        id cameraConsentValue = [userDefaults objectForKey:CAMERA_CONSENT_PROMPT_SUPPRESS_KEY];
        id sdmCameraConsentValue = [userDefaults objectForKey:SDM_CAMERA_CONSENT_PROMPT_SUPPRESS_KEY];
        
        if (cameraConsentValue && ([cameraConsentValue isKindOfClass:NSNumber.class] || [cameraConsentValue isKindOfClass:NSString.class]))
        {
            if ([cameraConsentValue boolValue])
            {
                decisionHandler(WKPermissionDecisionGrant);
                return;
            }
        }
        else if (sdmCameraConsentValue && ([sdmCameraConsentValue isKindOfClass:NSNumber.class] || [sdmCameraConsentValue isKindOfClass:NSString.class]))
        {
            if ([sdmCameraConsentValue boolValue])
            {
                decisionHandler(WKPermissionDecisionGrant);
                return;
            }
        }
    }

    decisionHandler(WKPermissionDecisionPrompt);
}
#endif

#pragma mark - Loading Indicator

- (void)onStartLoadingIndicator:(__unused id)sender
{
    if (self.loading)
    {
        [self showLoadingIndicator];
    }
    _spinnerTimer = nil;
}

- (void)stopSpinner
{
    if (!self.loading)
    {
        return;
    }
    
    self.loading = NO;
    if (_spinnerTimer)
    {
        [_spinnerTimer invalidate];
        _spinnerTimer = nil;
    }
    
    [self dismissLoadingIndicator];
}

- (void)notifyFinishedNavigation:(NSURL *)url webView:(WKWebView *)webView
{
    MSID_LOG_WITH_CTX_PII(MSIDLogLevelVerbose, self.context, @"-didFinishNavigation host: %@", MSID_PII_LOG_TRACKABLE(url.host));
    
    [MSIDNotifications notifyWebAuthDidFinishLoad:url userInfo:webView ? @{@"webview": webView} : nil];
    
    [self stopSpinner];
}

- (BOOL)shouldSendNavigationNotification:(NSURL *)requestURL navigationAction:(WKNavigationAction *)navigationAction
{
    NSString *requestURLString = [requestURL.absoluteString lowercaseString];
    if ([requestURLString isEqualToString:@"about:blank"] || [requestURLString isEqualToString:@"about:srcdoc"])
    {
        return NO;
    }
    
    if (!navigationAction.targetFrame.isMainFrame)
    {
        return NO;
    }
    
    return YES;
}

#pragma mark - Navigation Decision

- (void)performNavigationDecision:(MSIDWebviewNavigationDecision *)navigationDecision
                       requestURL:(NSURL *)requestURL
                            error:(NSError *)error
{
    [MSIDMainThreadUtil executeOnMainThreadIfNeeded:^{
        if (error)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, self.context,
                              @"Navigation delegate returned error: %@", error);
            [self endWebAuthWithURL:nil error:error];
            return;
        }
        
        // Default to completing the web auth with the current URL if no decision is returned
        if (!navigationDecision)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, self.context,
                              @"Navigation delegate returned nil action");
            [self completeWebAuthWithURL:requestURL];
            return;
        }
        
        // Check validity
        if (![navigationDecision isValid])
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelWarning, self.context,
                              @"Navigation validation failed, using fallback");
            [self completeWebAuthWithURL:requestURL];
            return;
        }
        
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context,
                          @"Applying navigation decision type: %ld", (long)navigationDecision.type);
        
        switch (navigationDecision.type)
        {
            case MSIDWebviewNavigationDecisionLoadRequest:
            {
                MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, self.context,
                                      @"Loading request: %@",
                                      MSID_PII_LOG_MASKABLE(navigationDecision.request.URL));
                [self loadRequest:navigationDecision.request];
                break;
            }
                
            case MSIDWebviewNavigationDecisionCompleteWithURL:
            {
                MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, self.context,
                                      @"Completing webauth with URL: %@",
                                      MSID_PII_LOG_MASKABLE(navigationDecision.URL));
                [self completeWebAuthWithURL:navigationDecision.URL];
                break;
            }
                
            case MSIDWebviewNavigationDecisionFailWithError:
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelError, self.context,
                                  @"Failing webauth with error: %@", navigationDecision.error);
                [self endWebAuthWithURL:nil error:navigationDecision.error];
                break;
            }
                
            case MSIDWebviewNavigationDecisionContinueDefault:
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.context,
                                  @"Continuing with default behavior");
                [self completeWebAuthWithURL:requestURL];
                break;
            }
                
            default:
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelWarning, self.context,
                                  @"Unknown decision type: %ld, using fallback", (long)navigationDecision.type);
                [self completeWebAuthWithURL:requestURL];
                break;
            }
        }
    }];
}

@end

#endif
