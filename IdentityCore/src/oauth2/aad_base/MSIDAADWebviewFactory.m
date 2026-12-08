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

#import "MSIDAADWebviewFactory.h"
#import "MSIDAADAuthority.h"
#import "MSIDAuthorizeWebRequestConfiguration.h"
#import "MSIDMobileOnboardingState.h"
#import "NSOrderedSet+MSIDExtensions.h"
#import "MSIDWebWPJResponse.h"
#import "MSIDWebMDMEnrollmentCompletionResponse.h"
#import "MSIDWebUpgradeRegResponse.h"
#import "MSIDWebAADAuthCodeResponse.h"
#import "MSIDDeviceId.h"
#import "MSIDAADOAuthEmbeddedWebviewController.h"
#import "MSIDWebviewSession.h"
#import "MSIDWebOpenBrowserResponse.h"
#import "MSIDInteractiveRequestParameters.h"
#import "MSIDAuthority.h"
#import "MSIDCBAWebAADAuthResponse.h"
#import "MSIDClaimsRequest+ClientCapabilities.h"
#import "MSIDSignoutWebRequestConfiguration.h"
#import "NSURL+MSIDAADUtils.h"
#import "NSURL+MSIDExtensions.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDSwitchBrowserResponse.h"
#import "MSIDSwitchBrowserResumeResponse.h"
#import "MSIDFlightManager.h"
#import "MSIDAccountIdentifier.h"

#if !EXCLUDE_FROM_MSALCPP
#import "MSIDJITTroubleshootingResponse.h"
#endif

@implementation MSIDAADWebviewFactory

+ (BOOL)isEwvOwnerHeaderDisabledForParameters:(MSIDInteractiveRequestParameters *)parameters
{
    if ([[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_DISABLE_EWV_OWNER_HEADER])
    {
        return YES;
    }

    NSString *utid = parameters.accountIdentifier.utid;
    if (![NSString msidIsStringNilOrBlank:utid]
        && [[MSIDFlightManager sharedInstanceByQueryKey:utid keyType:MSIDFlightManagerQueryKeyTypeTenantId] boolForKey:MSID_FLIGHT_DISABLE_EWV_OWNER_HEADER])
    {
        return YES;
    }

    NSString *realm = parameters.authority.realm;
    if (![NSString msidIsStringNilOrBlank:realm]
        && [[MSIDFlightManager sharedInstanceByQueryKey:realm keyType:MSIDFlightManagerQueryKeyTypeTenantId] boolForKey:MSID_FLIGHT_DISABLE_EWV_OWNER_HEADER])
    {
        return YES;
    }

    return NO;
}

- (MSIDAuthorizeWebRequestConfiguration *)authorizeWebRequestConfigurationWithRequestParameters:(MSIDInteractiveTokenRequestParameters *)parameters
{
    MSIDAuthorizeWebRequestConfiguration *configuration = [super authorizeWebRequestConfigurationWithRequestParameters:parameters];
    if (!configuration)
    {
        return nil;
    }

    // Only stamp Sec-MS-AppId on the initial outer /authorize request when:
    // 1. Authority is AAD (not B2C/ADFS/CIAM-non-AAD)
    // 2. Request is not Nested App Auth (NAA)
    // 3. We have a non-empty owning clientId
    // 4. Start URL is strict HTTPS (no HTTP, custom port, or credentials)
    // 5. Start URL host is a recognized AAD login host
    // 6. The disable_ewv_owner_header kill-switch flight is off (global & tenant)
    BOOL isAADAuthority = [parameters.authority isKindOfClass:[MSIDAADAuthority class]];
    BOOL isEligible = isAADAuthority
        && ![parameters isNestedAuthProtocol]
        && ![NSString msidIsStringNilOrBlank:parameters.clientId]
        && [configuration.startURL msidIsStrictHTTPSURL]
        && [MSIDAADAuthority isRecognizedAADHost:configuration.startURL.host]
        && ![self.class isEwvOwnerHeaderDisabledForParameters:parameters];

    MSIDMobileOnboardingState *onboardingState = [parameters ensureMobileOnboardingState];
    if ([onboardingState tryConsumeInitialAuthorizeOwnerHeaderSlotWithDecision:isEligible])
    {
        [configuration setPendingInitialAuthorizeOwnerAppId:parameters.clientId];
    }

    return configuration;
}

#pragma mark - Private Methods

- (BOOL)isDUNASupportedForTenantId:(NSString *)tenantId
{
    BOOL allowDUNAGlobal = [[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA];
    
    if (allowDUNAGlobal)
    {
        return YES;
    }
    
    BOOL allowDUNAByTenant = NO;
    MSIDFlightManager *flightManager;
    
    if (![NSString msidIsStringNilOrBlank:tenantId])
    {
        flightManager = [MSIDFlightManager sharedInstanceByQueryKey:tenantId keyType:MSIDFlightManagerQueryKeyTypeTenantId];
    }
    if (flightManager)
    {
        allowDUNAByTenant = [flightManager boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA];
    }
    
    return allowDUNAByTenant;
}

#pragma mark - Public Methods

- (NSMutableDictionary<NSString *, NSString *> *)authorizationParametersFromRequestParameters:(MSIDInteractiveTokenRequestParameters *)parameters
                                                                                         pkce:(MSIDPkce *)pkce
                                                                                 requestState:(NSString *)state
{
    NSMutableDictionary<NSString *, NSString *> *result = [super authorizationParametersFromRequestParameters:parameters
                                                                                                         pkce:pkce
                                                                                                 requestState:state];
    
    if (parameters.instanceAware) result[@"instance_aware"] = @"true";
    
    MSIDClaimsRequest *claimsRequest = [MSIDClaimsRequest claimsRequestFromCapabilities:parameters.clientCapabilities
                                                                          claimsRequest:parameters.claimsRequest];
    NSString *claims = [[claimsRequest jsonDictionary] msidJSONSerializeWithContext:parameters];
    
    result[MSID_OAUTH2_CLAIMS] = claims;

    return result;
}

- (NSDictionary<NSString *, NSString *> *)metadataFromRequestParameters:(MSIDInteractiveRequestParameters *)parameters
{
    NSMutableDictionary *result = [NSMutableDictionary new];
    [result addEntriesFromDictionary:[super metadataFromRequestParameters:parameters]];
    
    if (parameters.correlationId)
    {
        [result addEntriesFromDictionary:
         @{
            MSID_OAUTH2_CORRELATION_ID_REQUEST : @"true",
            MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE : [parameters.correlationId UUIDString]
        }];
    }
    
    result[@"haschrome"] = @"1";
    [result addEntriesFromDictionary:MSIDDeviceId.deviceId];
        
#if TARGET_OS_IPHONE || TARGET_OS_OSX
    if ([self isDUNASupportedForTenantId:parameters.accountIdentifier.utid]
        || [self isDUNASupportedForTenantId:parameters.authority.realm])
    {
        // Let server know that we support new cba flow
        result[MSID_BROWSER_RESPONSE_SWITCH_BROWSER] = @"1";
    }
#endif
    
    return result;
}

#if !MSID_EXCLUDE_WEBKIT

- (NSObject<MSIDWebviewInteracting> *)embeddedWebviewFromConfiguration:(MSIDBaseWebRequestConfiguration *)configuration
                                                         customWebview:(WKWebView *)webview
                                  externalDecidePolicyForBrowserAction:(MSIDExternalDecidePolicyForBrowserActionBlock)externalDecidePolicyForBrowserAction
                                                               context:(id<MSIDRequestContext>)context
{
    if (![NSThread isMainThread])
    {
        __block NSObject<MSIDWebviewInteracting> *session;
        dispatch_sync(dispatch_get_main_queue(), ^{
            session = [self embeddedWebviewFromConfiguration:configuration
                                               customWebview:webview
                        externalDecidePolicyForBrowserAction:externalDecidePolicyForBrowserAction
                                                     context:context];
        });
        
        return session;
    }
    
    MSIDWebViewPlatformParams *platformParams = nil;
    
    if (configuration.ssoContext)
    {
        platformParams = [[MSIDWebViewPlatformParams alloc] initWithExternalSSOContext:configuration.ssoContext];
    }
    
    MSIDAADOAuthEmbeddedWebviewController *embeddedWebviewController
      = [[MSIDAADOAuthEmbeddedWebviewController alloc] initWithStartURL:configuration.startURL
                                                                 endURL:[NSURL URLWithString:configuration.endRedirectUrl]
                                                                webview:webview
                                                          customHeaders:configuration.customHeaders
                                                         platfromParams:platformParams
                                                                context:context];

    if ([configuration isKindOfClass:MSIDAuthorizeWebRequestConfiguration.class])
    {
        MSIDAuthorizeWebRequestConfiguration *authConfiguration = (MSIDAuthorizeWebRequestConfiguration *)configuration;
        if (authConfiguration.initialAuthorizeURL)
        {
            embeddedWebviewController.initialAuthorizeURL = authConfiguration.initialAuthorizeURL;
        }
        [embeddedWebviewController setPendingInitialAuthorizeOwnerAppId:[authConfiguration consumePendingInitialAuthorizeOwnerAppId]];
    }
                                                                
#if MSAL_JS_AUTOMATION
    embeddedWebviewController.clientAutomationScript = configuration.clientAutomationScript;
#endif
    
#if TARGET_OS_IPHONE
    embeddedWebviewController.parentController = configuration.parentController;
    embeddedWebviewController.presentationType = configuration.presentationType;
#endif
    
    embeddedWebviewController.externalDecidePolicyForBrowserAction = externalDecidePolicyForBrowserAction;
    embeddedWebviewController.customHeaderProvider = configuration.customHeaderProvider;
    embeddedWebviewController.onboardingBlobBuilder = configuration.onboardingBlobBuilder;

    return embeddedWebviewController;
}

#endif

- (MSIDWebviewResponse *)oAuthResponseWithURL:(NSURL *)url
                                 requestState:(NSString *)requestState
                           ignoreInvalidState:(BOOL)ignoreInvalidState
                               endRedirectUri:(NSString *)endRedirectUri
                                      context:(id<MSIDRequestContext>)context
                                        error:(NSError *__autoreleasing*)error
{
    // Try to create CBA response
#if AD_BROKER
    BOOL isCBAResponse = [MSIDCBAWebAADAuthResponse isCBAWebAADAuthResponse:url];

    if (isCBAResponse)
    {
        NSError *cbaError = nil;
        MSIDCBAWebAADAuthResponse *cbaResponse = [[MSIDCBAWebAADAuthResponse alloc] initWithURL:url
                                                                           expectedRedirectUri:endRedirectUri
                                                                                   requestState:requestState
                                                                             ignoreInvalidState:ignoreInvalidState
                                                                                        context:context
                                                                                          error:&cbaError];
        if (cbaResponse) return cbaResponse;

        if ([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_CBA_OAUTH_RESPONSE_VALIDATION])
        {
            if (error)
            {
                *error = cbaError;
            }

            return nil;
        }
    }
    
    if ([url.absoluteString containsString:[NSString stringWithFormat:@"%@=", MSID_SSO_NONCE_QUERY_PARAM_KEY]])
    {
        NSString *ssoNonce = [[url msidQueryParameters] valueForKey:MSID_SSO_NONCE_QUERY_PARAM_KEY];
        if (![NSString msidIsStringNilOrBlank:ssoNonce] && error)
        {
            NSDictionary *userInfo = @{MSID_SSO_NONCE_QUERY_PARAM_KEY : ssoNonce};
            *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorAuthorizationFailed, @"Nonce in JWT headers is likely expired, received SSO nonce redirect response.", nil, nil, nil, context.correlationId, userInfo, NO);
            return nil;
        }
    }
    
#if !EXCLUDE_FROM_MSALCPP
    // Try to create JIT troubleshooting response
    MSIDJITTroubleshootingResponse *jitResponse = [[MSIDJITTroubleshootingResponse alloc] initWithURL:url context:context error:nil];
    if (jitResponse)
    {
        // Get error from response's status
        NSError *jitError = [jitResponse getErrorFromResponseWithContext:context];
        if (jitError && error)
        {
            *error = jitError;
        }
        
        return nil;
    }
#endif
    
#endif

    // Try to create a MDM Enrollment Completion response
    MSIDWebMDMEnrollmentCompletionResponse *mdmEnrollmentCompletionResponse = [[MSIDWebMDMEnrollmentCompletionResponse alloc] initWithURL:url
                                                                                                                                  context:context
                                                                                                                                    error:nil];
    if (mdmEnrollmentCompletionResponse) return mdmEnrollmentCompletionResponse;
    
    // Try to create a upgrade registration response
    MSIDWebUpgradeRegResponse *upgradeRegResponse = [[MSIDWebUpgradeRegResponse alloc] initWithURL:url context:context error:nil];
    if (upgradeRegResponse) return upgradeRegResponse;

    // Try to create a WPJ response
    MSIDWebWPJResponse *wpjResponse = [[MSIDWebWPJResponse alloc] initWithURL:url context:context error:nil];
    if (wpjResponse) return wpjResponse;

    // Try to create a browser response
    MSIDWebOpenBrowserResponse *browserResponse = [[MSIDWebOpenBrowserResponse alloc] initWithURL:url
                                                                                          context:context
                                                                                            error:nil];
    if (browserResponse) return browserResponse;
        
    NSObject *contextObject = (NSObject *)context;
    MSIDInteractiveRequestParameters *interactiveParams = [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
        ? (MSIDInteractiveRequestParameters *)contextObject
        : nil;
    MSIDRequestParameters *requestParams = [contextObject isKindOfClass:[MSIDRequestParameters class]]
        ? (MSIDRequestParameters *)contextObject
        : nil;
    BOOL isNestedIntuneDunaSupported = interactiveParams.mobileOnboardingState.isEwvOwnerProtocolEnabled
        && interactiveParams.mobileOnboardingState.isNestedIntuneDunaArmed;

    if ([self isDUNASupportedForTenantId:requestParams.accountIdentifier.utid]
        || [self isDUNASupportedForTenantId:requestParams.authority.realm]
        || isNestedIntuneDunaSupported)
    {
        // Only surface initializer errors for URLs that are actually switch-browser action URLs.
        // isDUNAActionUrl: is a cheap path-component check, so a non-DUNA URL still falls through to the
        // generic auth-code response below exactly as before.
        //
        // Without this gate the initializer errors were discarded (error:nil) and two things went wrong:
        //   1. The sub-errors identifying WHY the response was rejected never reached the caller.
        //   2. A malformed switch-browser URL - e.g. missing action_uri but carrying a code - fell
        //      through and could be accepted as an ordinary authorization-code response.
        NSError *switchBrowserError = nil;

        if ([MSIDSwitchBrowserResponse isDUNAActionUrl:url operation:[MSIDSwitchBrowserResponse.class operation]])
        {
            MSIDSwitchBrowserResponse *switchBrowserResponse = [[MSIDSwitchBrowserResponse alloc] initWithURL:url
                                                                                                  redirectUri:endRedirectUri
                                                                                                 requestState:requestState
                                                                                                      context:context
                                                                                                        error:&switchBrowserError];
            if (switchBrowserResponse) return switchBrowserResponse;

            if (switchBrowserError)
            {
                if (error) *error = switchBrowserError;
                return nil;
            }
        }

        if ([MSIDSwitchBrowserResponse isDUNAActionUrl:url operation:[MSIDSwitchBrowserResumeResponse.class operation]])
        {
            MSIDSwitchBrowserResumeResponse *switchBrowserResumeResponse = [[MSIDSwitchBrowserResumeResponse alloc] initWithURL:url
                                                                                                                    redirectUri:endRedirectUri
                                                                                                                   requestState:requestState
                                                                                                                        context:context
                                                                                                                          error:&switchBrowserError];
            if (switchBrowserResumeResponse) return switchBrowserResumeResponse;

            if (switchBrowserError)
            {
                if (error) *error = switchBrowserError;
                return nil;
            }
        }
    }
    
    // Try to create AAD Auth response or Error response (all other reponses don't handle errors).
    MSIDWebAADAuthCodeResponse *response = [[MSIDWebAADAuthCodeResponse alloc] initWithURL:url
                                                                              requestState:requestState
                                                                        ignoreInvalidState:ignoreInvalidState
                                                                                   context:context
                                                                                     error:error];
    
    return response;
}

@end
