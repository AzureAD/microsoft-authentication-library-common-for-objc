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

#import "MSIDWebviewNavigationDecisionResolver.h"
#import "MSIDWebviewNavigationDecision.h"
#import "MSIDWebviewConstants.h"
#import "MSIDSSOExtensionInteractiveTokenRequestController.h"
#import "MSIDConstants.h"
#import "MSIDIntuneDeviceIdCache.h"
#import "MSIDOnboardingBlobFieldKeys.h"
#import "MSIDVersion.h"
#import "MSIDUXCallbackProvider.h"
#import "MSIDOnboardingBlobBuilder.h"
#import "MSIDOAuth2EmbeddedWebviewController.h"
#import "MSIDFlightManager.h"
#import "MSIDInteractiveRequestParameters.h"
#import "MSIDMobileOnboardingState.h"
#import "MSIDBaseWebRequestConfiguration.h"
#import "MSIDOAuth2Constants.h"
#import "NSURL+MSIDExtensions.h"

#if !MSID_EXCLUDE_WEBKIT

@implementation MSIDWebviewNavigationDecisionResolver

+ (instancetype)sharedInstance
{
    static MSIDWebviewNavigationDecisionResolver *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[MSIDWebviewNavigationDecisionResolver alloc] init];
    });
    return sharedInstance;
}

#pragma mark - Public API

- (MSIDWebviewNavigationDecision * _Nullable)resolveDecisionForURL:(NSURL * _Nullable)URL
                                         embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
                                                 additionalHeaders:(NSDictionary<NSString *, NSString *> * _Nullable)additionalHeaders
{
    if (!URL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[NavDecision] Cannot resolve: URL is nil.");
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Cannot resolve navigation decision: URL is nil.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }
    
    NSString *scheme = URL.scheme.lowercaseString;

    if (scheme.length == 0)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[NavDecision] Cannot resolve: URL scheme is missing or empty. URL: %@", MSID_PII_LOG_MASKABLE(URL));
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Cannot resolve navigation decision: URL scheme is missing or empty.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }
    
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[NavDecision] Resolving decision for scheme '%@'.", scheme);
    
    // Route based on scheme
    if ([scheme isEqualToString:MSID_SCHEME_MSAUTH])
    {
        // Handle msauth:// URLs
        return [self handleMSAuthURL:URL
           embeddedWebviewController:embeddedWebviewController
                       callerHeaders:additionalHeaders];
    }
    else if ([scheme isEqualToString:MSID_SCHEME_BROWSER])
    {
        // Handle browser:// URLs - use default decision for legacy browser flow
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[NavDecision] 'browser' scheme detected; continuing with default decision.");
        return [MSIDWebviewNavigationDecision continueDefault];
    }
    else
    {
        // Unknown scheme - continue with default decision
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[NavDecision] Unhandled scheme '%@'; continuing with default decision.", scheme);
        return [MSIDWebviewNavigationDecision continueDefault];
    }
}

#pragma mark - Scheme Handlers

- (MSIDWebviewNavigationDecision *)handleMSAuthURL:(NSURL *)URL
                         embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
                                     callerHeaders:(NSDictionary<NSString *, NSString *> * _Nullable)callerHeaders
{
    NSString *host = URL.host.lowercaseString;

    // Validate host
    if (host.length == 0)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[NavDecision] Cannot resolve 'msauth' URL: host is missing or empty. URL: %@", MSID_PII_LOG_MASKABLE(URL));
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Cannot resolve 'msauth' URL: host is missing or empty.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }
    
    // Parse query parameters
    NSDictionary<NSString *, NSString *> *params = [URL msidQueryParameters];
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[NavDecision] Resolving decision for msauth host '%@'.", host);
    
    // Route based on host
    if ([host isEqualToString:MSID_MDM_ENROLL_HOST])
    {
        return [self decisionForEnrollURL:params
                embeddedWebviewController:embeddedWebviewController
                            callerHeaders:callerHeaders];
    }
    else if ([host isEqualToString:MSID_MDM_PROFILE_DOWNLOAD_COMPLETE_HOST])
    {
        return [self decisionForProfileDownloadComplete:params
                              embeddedWebviewController:embeddedWebviewController];
    }
    else if ([host isEqualToString:MSID_COMPLIANCE_HOST])
    {
        return [self decisionForComplianceURL:params
                    embeddedWebviewController:embeddedWebviewController];
    }
    else if ([host isEqualToString:MSID_MDM_ENROLLMENT_COMPLETION_HOST])
    {
        return [self decisionForEnrollmentCompletionURL:URL
                                                 params:params
                              embeddedWebviewController:embeddedWebviewController];
    }
    else
    {
        // Unknown host - continue with default decision
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[NavDecision] Unhandled msauth host '%@'; continuing with default decision.", host);
        return [MSIDWebviewNavigationDecision continueDefault];
    }
}

#pragma mark - URL Decision Resolvers

- (MSIDWebviewNavigationDecision *)decisionForEnrollURL:(NSDictionary *)params
                             embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
                                         callerHeaders:(NSDictionary<NSString *, NSString *> * _Nullable)additionalHeaders
{
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = embeddedWebviewController.onboardingBlobBuilder;

    // The non-brokered flow cannot read the intermediate 302 response headers.
    // ESTS pairs msauth://enroll with error 530003 when MDM enrollment is required,
    // so record the blocking error from the redirect instead.
    [onboardingBlobBuilder addBlockingError:@"530003"];
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[Enroll] Building enrollment request from msauth redirect.");

    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    // Extract intuneUrl from query parameters (fatal if missing).
    NSString *intuneURLString = [params[MSID_INTUNE_URL_KEY] stringByTrimmingCharactersInSet:whitespace];
    if (intuneURLString.length == 0)
    {
        [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepMdmEnrollmentUrlMissing timestamp:[NSDate date]];
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[Enroll] Missing required intuneUrl parameter in msauth enrollment URL.");
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Missing required intuneUrl parameter in enrollment URL.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }

    // URL-decode in case the value is percent-encoded; fall back to raw value on failure.
    NSString *decodedIntuneURL = [intuneURLString stringByRemovingPercentEncoding];
    if (!decodedIntuneURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[Enroll] Failed to percent-decode intuneUrl; falling back to raw value.");
        decodedIntuneURL = intuneURLString;
    }

    // Build query parameters for enrollment.
    NSMutableDictionary *allQueryParams = [NSMutableDictionary dictionary];

    // Copy additional params from the original msauth URL (excluding intuneUrl itself).
    for (NSString *key in params)
    {
        if (![key isEqualToString:MSID_INTUNE_URL_KEY])
        {
            allQueryParams[key] = params[key];
        }
    }

    // Add enrollment-specific parameters.
    allQueryParams[MSID_IN_APP_KEY] = @"true";
    BOOL shouldArmNestedDuna = [self configureMobileOnboardingAuthParamsInQueryParams:allQueryParams
                                                                      intuneURLString:decodedIntuneURL
                                                                         isEnrollFlow:YES
                                                            embeddedWebviewController:embeddedWebviewController];

    id contextObject = embeddedWebviewController.context;
    MSIDInteractiveRequestParameters *interactiveRequestParameters =
        [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
            ? (MSIDInteractiveRequestParameters *)contextObject : nil;
    MSIDMobileOnboardingState *onboardingState = interactiveRequestParameters.mobileOnboardingState;
    
    // Re-attach intuneDeviceId from keychain if it was captured during a prior
    // profile download complete redirect and is not already present in the URL.
    if (!allQueryParams[MSID_INTUNE_DEVICE_ID_KEY])
    {
        NSError *cacheReadError = nil;
        NSString *cachedDeviceId = [[MSIDIntuneDeviceIdCache sharedCache] intuneDeviceIdWithContext:nil
                                                                                              error:&cacheReadError];
        if (cacheReadError)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil,
                              @"[Enroll] Failed to read cached intuneDeviceId; proceeding without it. Error: %@",
                              MSID_PII_LOG_MASKABLE(cacheReadError));
        }

        if (cachedDeviceId.length > 0)
        {
            allQueryParams[MSID_INTUNE_DEVICE_ID_KEY] = cachedDeviceId;
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[Enroll] Attached cached intuneDeviceId to enrollment request.");
        }
        else
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[Enroll] No cached intuneDeviceId available; proceeding without it.");
        }
    }

    // Prepare additional headers for enrollment (strip any smuggled Sec-MS-AppId).
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, NSString *> *sanitizedAdditionalHeaders =
        [MSIDBaseWebRequestConfiguration dictionaryByStrippingEwvOwnerHeader:additionalHeaders];

    // Merge caller-supplied headers first, then stamp the SDK-controlled values so they
    // are authoritative and cannot be overridden by a caller.
    if (sanitizedAdditionalHeaders.count > 0)
    {
        [headers addEntriesFromDictionary:sanitizedAdditionalHeaders];
    }
    
    NSString *platformName = [MSIDVersion platformName];
    if (platformName.length > 0)
    {
        headers[MSID_PLATFORM_KEY] = platformName;
    }

    NSString *sdkVersion = [MSIDVersion sdkVersion];
    if (sdkVersion.length > 0)
    {
        headers[MSID_VERSION_KEY] = sdkVersion;
    }

    return [self finalizeIntuneOnboardingDecisionForURLString:decodedIntuneURL
                                                 extraHeaders:headers
                                                  extraParams:allQueryParams
                                          shouldArmNestedDuna:shouldArmNestedDuna
                                                 isEnrollFlow:YES
                                              onboardingState:onboardingState
                                    embeddedWebviewController:embeddedWebviewController];
}

- (MSIDWebviewNavigationDecision *)decisionForProfileDownloadComplete:(NSDictionary *)params
                                           embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
{
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = embeddedWebviewController.onboardingBlobBuilder;
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[ProfileDownload] Processing MDM profile download completion redirect.");

    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    // Extract and cache intuneDeviceId (non-fatal if missing: enrollment can recover server-side).
    NSString *intuneDeviceId = [params[MSID_INTUNE_DEVICE_ID_KEY] stringByTrimmingCharactersInSet:whitespace];
    if (intuneDeviceId.length == 0)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[ProfileDownload] Missing Intune device ID in profile download completion redirect.");
    }
    else
    {
        // Persist intuneDeviceId in keychain so it can be re-attached to the
        // subsequent enrollment request if the MDM profile installation is interrupted.
        NSError *cacheError = nil;
        BOOL cached = [[MSIDIntuneDeviceIdCache sharedCache] setIntuneDeviceId:intuneDeviceId
                                                                      context:nil
                                                                        error:&cacheError];
        if (!cached)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil,
                              @"[ProfileDownload] Failed to cache intuneDeviceId; continuing with profile download. Error: %@",
                              MSID_PII_LOG_MASKABLE(cacheError));
        }
        else
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[ProfileDownload] Cached intuneDeviceId for subsequent enrollment.");
        }
    }

    // Extract profileInstallUrl (fatal if missing).
    NSString *profileInstallURL = [params[MSID_INTUNE_PROFILE_INSTALL_URL_KEY] stringByTrimmingCharactersInSet:whitespace];
    if (profileInstallURL.length == 0)
    {
        [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepProfileInstallUrlMissing timestamp:[NSDate date]];
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[ProfileDownload] Missing required profile install URL in profile download completion redirect.");
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Missing required profile install URL in profile download completion redirect.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }

    // URL-decode in case the value is percent-encoded; fall back to raw value on failure.
    NSString *decodedProfileInstallURL = [profileInstallURL stringByRemovingPercentEncoding];
    if (!decodedProfileInstallURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[ProfileDownload] Failed to percent-decode profile install URL; falling back to raw value.");
        decodedProfileInstallURL = profileInstallURL;
    }

    // TODO: Add any additional headers or parameters needed for the profile installation request.

    NSURL *profileURL = [NSURL URLWithString:decodedProfileInstallURL];
    if (!profileURL || profileURL.scheme.length == 0 || profileURL.host.length == 0)
    {
        [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepProfileInstallUrlMalformed timestamp:[NSDate date]];
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil,
                          @"[ProfileDownload] Profile install URL is malformed (missing scheme or host). URL: %@",
                          MSID_PII_LOG_MASKABLE(decodedProfileInstallURL));
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Invalid profile install URL: missing scheme or host.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }

    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[ProfileDownload] Built profile install request for host '%@'.", profileURL.host);

    // The MDM profile-installed reminder is scheduled earlier, in
    // MSIDWebviewNavigationHandler, at the ASWebAuthenticationSession hand-off launch
    // (before the user leaves for Settings). Here we only record that the profile
    // download itself completed and the install redirect returned.
    [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepProfileDownloadCompleted timestamp:[NSDate date]];
    return [MSIDWebviewNavigationDecision loadRequest:[NSURLRequest requestWithURL:profileURL]];
}


- (MSIDWebviewNavigationDecision *)decisionForEnrollmentCompletionURL:(NSURL *)URL
                                                               params:(NSDictionary *)params
                                           embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
{
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = embeddedWebviewController.onboardingBlobBuilder;
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[EnrollmentCompletion] Processing enrollment completion redirect.");

    id contextObject = embeddedWebviewController.context;
    MSIDInteractiveRequestParameters *interactiveRequestParameters =
        [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
            ? (MSIDInteractiveRequestParameters *)contextObject : nil;
    [interactiveRequestParameters.mobileOnboardingState clearNestedIntuneDuna];

    // Cancel any previously scheduled MDM profile installed notification
    id<MSIDUXCallbackProtocol> provider = MSIDUXCallbackProvider.uxCallbackProvider;
    if ([provider respondsToSelector:@selector(cancelMDMProfileInstalledNotification)])
    {
        [provider cancelMDMProfileInstalledNotification];
    }

    // Check if SSO extension can perform request
    if ([MSIDSSOExtensionInteractiveTokenRequestController canPerformRequest])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[EnrollmentCompletion] SSO extension available; completing web auth with enrollment completion URL.");
        return [MSIDWebviewNavigationDecision completeWithURL:URL];
    }
    
    // SSO extension not available - load error URL if provided.
    [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepSSOExtensionUnavailable timestamp:[NSDate date]];
    MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[EnrollmentCompletion] SSO extension is not available; attempting fallback error URL.");

    NSString *errorUrlString = [params[MSID_MDM_ENROLLMENT_COMPLETION_ERROR_URL_KEY]
                                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (errorUrlString.length > 0)
    {
        // URL-decode in case the value is percent-encoded; fall back to raw value on failure.
        NSString *decodedErrorUrlString = [errorUrlString stringByRemovingPercentEncoding];
        if (!decodedErrorUrlString)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[EnrollmentCompletion] Failed to percent-decode fallback error URL; falling back to raw value.");
            decodedErrorUrlString = errorUrlString;
        }

        NSURL *errorURL = [NSURL URLWithString:decodedErrorUrlString];
        if (errorURL)
        {
            [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepMdmEnrollmentCompletionRetryStarted timestamp:[NSDate date]];
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[EnrollmentCompletion] Loading fallback error URL in webview (host: '%@').", errorURL.host);
            return [MSIDWebviewNavigationDecision loadRequest:[NSURLRequest requestWithURL:errorURL]];
        }

        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[EnrollmentCompletion] Fallback error URL is not parseable: %@", MSID_PII_LOG_MASKABLE(decodedErrorUrlString));
    }
    else
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[EnrollmentCompletion] No fallback error URL provided in redirect.");
    }

    // No valid error URL - return error decision.
    NSError *error = MSIDCreateError(MSIDErrorDomain,
                                     MSIDErrorInternal,
                                     @"SSO extension is not available and no valid fallback error URL was provided for enrollment completion.",
                                     nil, nil, nil, nil, nil, YES);
    return [MSIDWebviewNavigationDecision failWithError:error];
}

- (MSIDWebviewNavigationDecision *)decisionForComplianceURL:(NSDictionary *)params
                                  embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
{
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = embeddedWebviewController.onboardingBlobBuilder;
    [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepComplianceRemediationMSAuthRedirect timestamp:[NSDate date]];
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[Compliance] Building compliance request from msauth redirect.");

    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    // Extract intuneUrl from query parameters (fatal if missing).
    NSString *intuneURLString = [params[MSID_INTUNE_URL_KEY] stringByTrimmingCharactersInSet:whitespace];
    if (intuneURLString.length == 0)
    {
        [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepComplianceRemediationUrlMissing timestamp:[NSDate date]];
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[Compliance] Missing required intuneUrl parameter in msauth compliance URL.");
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         @"Missing required intuneUrl parameter in compliance URL.",
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }

    // URL-decode in case the value is percent-encoded; fall back to raw value on failure.
    NSString *decodedIntuneURL = [intuneURLString stringByRemovingPercentEncoding];
    if (!decodedIntuneURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[Compliance] Failed to percent-decode intuneUrl; falling back to raw value.");
        decodedIntuneURL = intuneURLString;
    }

    // Build query parameters for compliance check (copy all params except intuneUrl itself).
    NSMutableDictionary *allQueryParams = [NSMutableDictionary dictionary];
    for (NSString *key in params)
    {
        if (![key isEqualToString:MSID_INTUNE_URL_KEY])
        {
            allQueryParams[key] = params[key];
        }
    }

    id contextObject = embeddedWebviewController.context;
    MSIDInteractiveRequestParameters *interactiveRequestParameters =
        [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
            ? (MSIDInteractiveRequestParameters *)contextObject : nil;
    MSIDMobileOnboardingState *onboardingState = interactiveRequestParameters.mobileOnboardingState;
    BOOL allowComplianceInAppAlways =
        [[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_DISABLE_ENROLL_ONLY_MOBILE_ONBOARDING];
    if (interactiveRequestParameters.isNewMobileOnboardingFlow || allowComplianceInAppAlways)
    {
        allQueryParams[MSID_IN_APP_KEY] = @"true";
    }
    BOOL shouldArmNestedDuna = [self configureMobileOnboardingAuthParamsInQueryParams:allQueryParams
                                                                      intuneURLString:decodedIntuneURL
                                                                         isEnrollFlow:NO
                                                            embeddedWebviewController:embeddedWebviewController];

    return [self finalizeIntuneOnboardingDecisionForURLString:decodedIntuneURL
                                                 extraHeaders:nil
                                                  extraParams:allQueryParams
                                          shouldArmNestedDuna:shouldArmNestedDuna
                                                 isEnrollFlow:NO
                                              onboardingState:onboardingState
                                    embeddedWebviewController:embeddedWebviewController];
}

#pragma mark - Helper Methods

- (MSIDWebviewNavigationDecision *)finalizeIntuneOnboardingDecisionForURLString:(NSString *)decodedIntuneURL
                                                                   extraHeaders:(NSDictionary *)extraHeaders
                                                                    extraParams:(NSDictionary *)extraParams
                                                            shouldArmNestedDuna:(BOOL)shouldArmNestedDuna
                                                                   isEnrollFlow:(BOOL)isEnrollFlow
                                                                onboardingState:(MSIDMobileOnboardingState * _Nullable)onboardingState
                                                      embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
{
    MSIDOnboardingBlobBuilder *onboardingBlobBuilder = embeddedWebviewController.onboardingBlobBuilder;
    NSString *flowName = isEnrollFlow ? @"Enroll" : @"Compliance";
    NSString *flowDescription = isEnrollFlow ? @"enrollment" : @"compliance";

    NSURLRequest *request = [self buildRequestForURL:decodedIntuneURL
                                        extraHeaders:extraHeaders
                                         extraParams:extraParams
                                             context:embeddedWebviewController.context];
    if (!request)
    {
        [onboardingState clearNestedIntuneDuna];
        NSString *malformedStep = isEnrollFlow
            ? MSIDOnboardingBlobStepMdmEnrollmentRequestMalformed
            : MSIDOnboardingBlobStepComplianceRemediationRequestMalformed;
        [onboardingBlobBuilder addStep:malformedStep timestamp:[NSDate date]];
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[%@] Failed to build %@ request from intuneUrl: %@",
                          flowName, flowDescription, MSID_PII_LOG_MASKABLE(decodedIntuneURL));
        NSString *errorDescription = [NSString stringWithFormat:@"Failed to construct %@ request URL.", flowDescription];
        NSError *error = MSIDCreateError(MSIDErrorDomain,
                                         MSIDErrorInvalidInternalParameter,
                                         errorDescription,
                                         nil, nil, nil, nil, nil, YES);
        return [MSIDWebviewNavigationDecision failWithError:error];
    }

    NSURLRequest *updatedRequest = [self externallyOverriddenRequestForRequest:request
                                                    embeddedWebviewController:embeddedWebviewController
                                                                    flowName:flowName];
    if (updatedRequest)
    {
        [onboardingState clearNestedIntuneDuna];
        if (isEnrollFlow)
        {
            [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepJITTroubleshootingFlowStarted timestamp:[NSDate date]];
        }
        return [MSIDWebviewNavigationDecision loadRequest:updatedRequest];
    }

    if (shouldArmNestedDuna)
    {
        [onboardingState armNestedIntuneDunaIfEligible];
    }
    else
    {
        [onboardingState clearNestedIntuneDuna];
    }

    if (isEnrollFlow)
    {
        [onboardingBlobBuilder addStep:MSIDOnboardingBlobStepMdmEnrollmentStarted timestamp:[NSDate date]];
    }

    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[%@] Built %@ request for host '%@'.", flowName, flowDescription, request.URL.host);
    return [MSIDWebviewNavigationDecision loadRequest:request];
}

- (NSURLRequest * _Nullable)externallyOverriddenRequestForRequest:(NSURLRequest *)request
                                       embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
                                                       flowName:(NSString *)flowName
{
    if (!embeddedWebviewController ||
        !embeddedWebviewController.externalDecidePolicyForBrowserAction ||
        ![request.URL.scheme.lowercaseString isEqualToString:@"https"])
    {
        return nil;
    }

    NSURLComponents *urlComponents = [NSURLComponents componentsWithURL:request.URL
                                                    resolvingAgainstBaseURL:NO];
    urlComponents.scheme = MSID_SCHEME_BROWSER;
    NSURL *browserURL = urlComponents.URL;

    if (!browserURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"[%@] Failed to build 'browser' scheme URL; skipping external navigation.", flowName);
        return nil;
    }

    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[%@] Invoking external navigation block with 'browser' scheme (host: '%@').", flowName, browserURL.host);
    NSURLRequest *updatedRequest =
        embeddedWebviewController.externalDecidePolicyForBrowserAction(embeddedWebviewController, browserURL);

    if (updatedRequest)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"[%@] External navigation block returned overridden request (host: '%@').", flowName, updatedRequest.URL.host);
    }

    return updatedRequest;
}

- (BOOL)isTrustedIntuneHTTPSURLString:(NSString *)urlString
{
    if ([NSString msidIsStringNilOrBlank:urlString])
    {
        return NO;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    if (![NSURL msidIsStrictHTTPSComponents:components])
    {
        return NO;
    }

    return [MSIDASWebAuthenticationConstants.asWebAuthAllowedDomains containsObject:components.host.lowercaseString];
}

- (BOOL)configureMobileOnboardingAuthParamsInQueryParams:(NSMutableDictionary *)allQueryParams
                                         intuneURLString:(NSString *)decodedIntuneURL
                                            isEnrollFlow:(BOOL)isEnrollFlow
                               embeddedWebviewController:(MSIDOAuth2EmbeddedWebviewController * _Nullable)embeddedWebviewController
{
    // Strip any untrusted smuggled webauthn or switch_browser parameters from the redirect URL.
    for (NSString *key in [allQueryParams.allKeys copy])
    {
        if ([key caseInsensitiveCompare:MSID_WEBAUTHN_QUERY_PARAM_KEY] == NSOrderedSame
            || [key caseInsensitiveCompare:MSID_BROWSER_RESPONSE_SWITCH_BROWSER] == NSOrderedSame)
        {
            [allQueryParams removeObjectForKey:key];
        }
    }

    id contextObject = embeddedWebviewController.context;
    MSIDInteractiveRequestParameters *interactiveParams =
        [contextObject isKindOfClass:[MSIDInteractiveRequestParameters class]]
            ? (MSIDInteractiveRequestParameters *)contextObject : nil;
    MSIDMobileOnboardingState *onboardingState = interactiveParams.mobileOnboardingState;

    BOOL allowComplianceInAppAlways =
        [[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_DISABLE_ENROLL_ONLY_MOBILE_ONBOARDING];
    BOOL isEmbeddedContinuation = isEnrollFlow ? YES : (interactiveParams.isNewMobileOnboardingFlow || allowComplianceInAppAlways);
    BOOL isTrustedIntuneHTTPS = [self isTrustedIntuneHTTPSURLString:decodedIntuneURL];

    if (!isTrustedIntuneHTTPS || !isEmbeddedContinuation)
    {
        return NO;
    }

    BOOL initialHadWebAuthn = NO;
    BOOL initialHadSwitchBrowser = NO;
    NSURL *authorizeURL = embeddedWebviewController.initialAuthorizeURL ?: embeddedWebviewController.startURL;
    if (authorizeURL)
    {
        NSURLComponents *authorizeComponents = [NSURLComponents componentsWithURL:authorizeURL resolvingAgainstBaseURL:NO];
        for (NSURLQueryItem *item in authorizeComponents.queryItems)
        {
            if ([item.name caseInsensitiveCompare:MSID_WEBAUTHN_QUERY_PARAM_KEY] == NSOrderedSame
                && [item.value isEqualToString:@"1"])
            {
                initialHadWebAuthn = YES;
            }
            else if ([item.name caseInsensitiveCompare:MSID_BROWSER_RESPONSE_SWITCH_BROWSER] == NSOrderedSame
                     && [item.value isEqualToString:@"1"])
            {
                initialHadSwitchBrowser = YES;
            }
        }
    }

    if (isEnrollFlow || initialHadWebAuthn)
    {
        allQueryParams[MSID_WEBAUTHN_QUERY_PARAM_KEY] = @"1";
    }

    if (onboardingState.isEwvOwnerProtocolEnabled && initialHadWebAuthn && initialHadSwitchBrowser)
    {
        allQueryParams[MSID_BROWSER_RESPONSE_SWITCH_BROWSER] = @"1";
        return YES;
    }

    return NO;
}

- (nullable NSURLRequest *)buildRequestForURL:(NSString *)URLString
                                 extraHeaders:(nullable NSDictionary<NSString *, NSString *> *)extraHeaders
                                  extraParams:(nullable NSDictionary<NSString *, NSString *> *)extraParams
                                      context:(nullable id<MSIDRequestContext>)context
{
    // Validate input URL string.
    if (URLString.length == 0)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[NavDecision] buildRequestForURL: URL string is nil or empty.");
        return nil;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:URLString];
    if (!components)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[NavDecision] buildRequestForURL: failed to parse URL components from string: %@", MSID_PII_LOG_MASKABLE(URLString));
        return nil;
    }

    NSMutableArray<NSURLQueryItem *> *queryItems = [components.queryItems mutableCopy] ?: [NSMutableArray new];
    // Strip any smuggled or duplicate webauthn/switch_browser items embedded inside intuneRedirectUrl.
    NSIndexSet *smuggledAuthParamIndexes = [queryItems indexesOfObjectsPassingTest:^BOOL(NSURLQueryItem *queryItem, NSUInteger __unused idx, BOOL * __unused stop)
    {
        return [queryItem.name caseInsensitiveCompare:MSID_WEBAUTHN_QUERY_PARAM_KEY] == NSOrderedSame
            || [queryItem.name caseInsensitiveCompare:MSID_BROWSER_RESPONSE_SWITCH_BROWSER] == NSOrderedSame;
    }];
    [queryItems removeObjectsAtIndexes:smuggledAuthParamIndexes];

    for (NSString *key in extraParams)
    {
        NSString *value = extraParams[key];
        if (key.length > 0 && value != nil)
        {
            [queryItems addObject:[NSURLQueryItem queryItemWithName:key value:value]];
        }
    }

    if ([extraParams[MSID_IN_APP_KEY] isEqualToString:@"true"])
    {
        NSIndexSet *existingInAppIndexes = [queryItems indexesOfObjectsPassingTest:^BOOL(NSURLQueryItem *queryItem, NSUInteger __unused idx, BOOL * __unused stop)
        {
            return [queryItem.name caseInsensitiveCompare:MSID_IN_APP_KEY] == NSOrderedSame;
        }];
        [queryItems removeObjectsAtIndexes:existingInAppIndexes];
        [queryItems addObject:[NSURLQueryItem queryItemWithName:MSID_IN_APP_KEY value:@"true"]];
    }

    if (queryItems.count > 0)
    {
        components.queryItems = queryItems;
    }

    // Create the final URL from components.
    NSURL *finalURL = components.URL;
    if (!finalURL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"[NavDecision] buildRequestForURL: failed to assemble final URL from components.");
        return nil;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:finalURL];

    // Apply additional headers, if any.
    if (extraHeaders.count > 0)
    {
        for (NSString *key in extraHeaders)
        {
            NSString *value = extraHeaders[key];
            if (key.length > 0 && value != nil)
            {
                [request setValue:value forHTTPHeaderField:key];
            }
        }
    }

    [request setValue:context.correlationId.UUIDString forHTTPHeaderField:MSID_OAUTH2_CORRELATION_ID_REQUEST_VALUE];

    return request;
}


@end

#endif // !MSID_EXCLUDE_WEBKIT
