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

#import "MSIDRequestControllerFactory.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDLocalInteractiveController.h"
#import "MSIDSilentController.h"
#import "MSIDExecutionFlowLogger.h"
#import "MSIDExecutionFlowConstants.h"
#if TARGET_OS_IPHONE
#import "MSIDAppExtensionUtil.h"
#import "MSIDBrokerInteractiveController.h"
#endif
#import "MSIDSSOExtensionSilentTokenRequestController.h"
#import "MSIDSSOExtensionSignoutController.h"
#import "MSIDSSOExtensionInteractiveTokenRequestController.h"
#import "MSIDRequestParameters+Broker.h"
#import "MSIDAuthority.h"
#import "MSIDSignoutController.h"
#import "MSIDDIContainer.h"
#if TARGET_OS_OSX
#import "MSIDXpcSilentTokenRequestController.h"
#import "MSIDXpcInteractiveTokenRequestController.h"
#endif

@implementation MSIDRequestControllerFactory

+ (nullable id<MSIDRequestControlling>)silentControllerForParameters:(MSIDRequestParameters *)parameters
                                                        forceRefresh:(BOOL)forceRefresh
                                                         skipLocalRt:(MSIDSilentControllerLocalRtUsageType)skipLocalRt
                                                tokenRequestProvider:(id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                               error:(NSError *__autoreleasing*)error
{
    BOOL isDPoP = parameters.authScheme.authScheme == MSIDAuthSchemeDPoP;
    if (isDPoP && ![MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:parameters.correlationId error:error])
    {
        return nil;
    }
#if !TARGET_OS_OSX
    if (isDPoP && parameters.xpcMode != MSIDXpcModeDisabled)
    {
        MSIDFillAndLogError(error, MSIDErrorUnsupportedFunctionality, @"Caller-key DPoP does not support XPC.", parameters.correlationId);
        return nil;
    }
#endif

    MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerForParametersTag),
                                   @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.xpcMode)},
                                   parameters.correlationId);
    if (parameters.xpcMode == MSIDXpcModeDisabled)
    {
        return [self SilentControllerWithoutXpcForParameters:parameters
                                                forceRefresh:forceRefresh
                                                 skipLocalRt:skipLocalRt
                                        tokenRequestProvider:tokenRequestProvider
                                                       error:error];
    }
    else
    {
        return [self silentControllerWithXpcForParameters:parameters
                                             forceRefresh:forceRefresh
                                              skipLocalRt:skipLocalRt
                                     tokenRequestProvider:tokenRequestProvider
                                                    error:error];
    }
}

+ (nullable id<MSIDRequestControlling>)SilentControllerWithoutXpcForParameters:(MSIDRequestParameters *)parameters
                                                                  forceRefresh:(BOOL)forceRefresh
                                                                   skipLocalRt:(MSIDSilentControllerLocalRtUsageType)skipLocalRt
                                                          tokenRequestProvider:(id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                                         error:(NSError *__autoreleasing*)error
{
    // Nested auth protocol - Reverse client id & redirect uri
    if ([parameters isNestedAuthProtocol])
    {
        [parameters reverseNestedAuthParametersIfNeeded];
    }

    MSIDSilentController *brokerController;
    
    if ([parameters shouldUseBroker])
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerShouldUseBrokerTag),
                                       nil,
                                       parameters.correlationId);
        Class ssoControllerClass = [MSIDDIContainer.sharedInstance resolveImplClassForClass:MSIDSSOExtensionSilentTokenRequestController.class
                                                                                orDefault:^Class { return MSIDSSOExtensionSilentTokenRequestController.class; }];
        if ([ssoControllerClass canPerformRequest])
        {
            MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerCanPerformSsoExtTag),
                                           @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.allowUsingLocalCachedRtWhenSsoExtFailed)},
                                           parameters.correlationId);
            MSIDSilentController *localController = nil;
            if (parameters.allowUsingLocalCachedRtWhenSsoExtFailed && !parameters.authScheme.requiresBroker)
            {
                localController = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                             forceRefresh:YES
                                                                     tokenRequestProvider:tokenRequestProvider
                                                                                    error:error];
                localController.isLocalFallbackMode = YES;
            }

            brokerController = [[ssoControllerClass alloc] initWithRequestParameters:parameters
                                                                                                  forceRefresh:forceRefresh
                                                                                          tokenRequestProvider:tokenRequestProvider
                                                                                 fallbackInteractiveController:localController
                                                                                                         error:error];
        }
    }
    
    // TODO: Performance optimization: check account source.
    // if (parameters.accountIdentifier.source == BROKER) return brokerController;
    
    if (!brokerController)
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerNoBrokerFallbackTag),
                                       @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.allowUsingLocalCachedRtWhenSsoExtFailed)},
                                       parameters.correlationId);
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, parameters, @"No fallback brokerController is provided", nil);
    }
    
    __auto_type localController = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                             forceRefresh:forceRefresh
                                                                     tokenRequestProvider:tokenRequestProvider
                                                            fallbackInteractiveController:brokerController
                                                                                    error:error];
    if (!localController)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, parameters, @"failed to initialize silentController, return early", nil);
        return nil;
    }
    
    switch (skipLocalRt) {
        case MSIDSilentControllerForceSkippingLocalRt:
            localController.skipLocalRt = YES;
            break;
        case MSIDSilentControllerForceUsingLocalRt:
            localController.skipLocalRt = NO;
            break;
        case MSIDSilentControllerUndefinedLocalRtUsage:
            if (brokerController) localController.skipLocalRt = YES;
            break;
        default:
            break;
    }

    if (parameters.authScheme.requiresBroker)
    {
        localController.skipLocalRt = YES;
    }
    
    MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerFinishTag),
                                   @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(localController.skipLocalRt)},
                                   parameters.correlationId);
    
    return localController;
}

+ (nullable id<MSIDRequestControlling>)silentControllerWithXpcForParameters:(MSIDRequestParameters *)parameters
                                                               forceRefresh:(BOOL)forceRefresh
                                                                skipLocalRt:(MSIDSilentControllerLocalRtUsageType)skipLocalRt
                                                       tokenRequestProvider:(id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                                      error:(NSError *__autoreleasing*)error
{
    // Nested auth protocol - Reverse client id & redirect uri
    if ([parameters isNestedAuthProtocol])
    {
        [parameters reverseNestedAuthParametersIfNeeded];
    }
    
    BOOL requiresBroker = parameters.authScheme.requiresBroker;
    MSIDSilentController *fallbackController = nil;
    
    if ([parameters shouldUseBroker])
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerShouldUseBrokerTag),
                                       @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.allowUsingLocalCachedRtWhenSsoExtFailed)},
                                       parameters.correlationId);
        if (parameters.allowUsingLocalCachedRtWhenSsoExtFailed && !requiresBroker)
        {
            fallbackController = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                         forceRefresh:YES
                                                                 tokenRequestProvider:tokenRequestProvider
                                                                                error:error];
            fallbackController.isLocalFallbackMode = YES;
        }
    
        MSIDSilentController *xpcController = nil;
#if TARGET_OS_OSX
        Class xpcControllerClass = [MSIDDIContainer.sharedInstance resolveImplClassForClass:MSIDXpcSilentTokenRequestController.class
                                                                                orDefault:^Class { return MSIDXpcSilentTokenRequestController.class; }];
        BOOL xpcAvailable = [xpcControllerClass canPerformRequest];
        if (parameters.xpcMode != MSIDXpcModeDisabled && xpcAvailable)
        {
            MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerCanPerformBrokerXpcTag),
                                           @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.xpcMode)},
                                           parameters.correlationId);
            xpcController = [[xpcControllerClass alloc] initWithRequestParameters:parameters
                                                                                           forceRefresh:forceRefresh
                                                                                   tokenRequestProvider:tokenRequestProvider
                                                                          fallbackInteractiveController:fallbackController
                                                                                                  error:error];
            if (parameters.xpcMode == MSIDXpcModeSSOExtBackup || parameters.xpcMode == MSIDXpcModePrimary)
            {
                // If in Xpc full mode, the XPCController will work as a isolated controller when SsoExtension cannotPerformRequest
                fallbackController = xpcController;
                xpcController = nil;
            }
        }
#endif
        
        BOOL shouldSkipSsoExtension = parameters.xpcMode == MSIDXpcModePrimary;
        
        Class ssoControllerClass = [MSIDDIContainer.sharedInstance resolveImplClassForClass:MSIDSSOExtensionSilentTokenRequestController.class
                                                                                orDefault:^Class { return MSIDSSOExtensionSilentTokenRequestController.class; }];
        BOOL ssoAvailable = !shouldSkipSsoExtension && [ssoControllerClass canPerformRequest];
        if (ssoAvailable)
        {
            MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerCanPerformSsoExtTag),
                                           nil,
                                           parameters.correlationId);
            // Broker-only requests may still recover through another broker transport.
            MSIDSilentController *ssoFallbackController = xpcController ?: fallbackController;
            fallbackController = [[ssoControllerClass alloc] initWithRequestParameters:parameters
                                                                                                    forceRefresh:forceRefresh
                                                                                            tokenRequestProvider:tokenRequestProvider
                                                                                   fallbackInteractiveController:ssoFallbackController
                                                                                                           error:error];
        }
    }
    
    if (!fallbackController)
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerNoBrokerFallbackTag),
                                       @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.allowUsingLocalCachedRtWhenSsoExtFailed)},
                                       parameters.correlationId);
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, parameters, @"No fallbackController is provided", nil);
    }
    
    MSIDSilentController *silentController = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                                       forceRefresh:forceRefresh
                                                                               tokenRequestProvider:tokenRequestProvider
                                                                      fallbackInteractiveController:fallbackController
                                                                                              error:error];
    if (!silentController)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, parameters, @"failed to initialize silentController, return early", nil);
        return nil;
    }
    
    switch (skipLocalRt) {
        case MSIDSilentControllerForceSkippingLocalRt:
            silentController.skipLocalRt = YES;
            break;
        case MSIDSilentControllerForceUsingLocalRt:
            silentController.skipLocalRt = NO;
            break;
        case MSIDSilentControllerUndefinedLocalRtUsage:
            if (fallbackController) silentController.skipLocalRt = YES;
            break;
        default:
            break;
    }
    
    if (requiresBroker)
    {
        silentController.skipLocalRt = YES;
    }

    MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDSilentControllerFinishTag),
                                   @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(silentController.skipLocalRt)},
                                   parameters.correlationId);
    return silentController;
    
}

+ (nullable id<MSIDRequestControlling>)interactiveControllerForParameters:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                                     tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                                    error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    if (parameters.authScheme.authScheme == MSIDAuthSchemeDPoP &&
        ![MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:parameters.correlationId error:error])
    {
        return nil;
    }

    // Nested auth protocol - Reverse client id & redirect uri
    if ([parameters isNestedAuthProtocol])
    {
        [parameters reverseNestedAuthParametersIfNeeded];
    }

    MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerForParametersTag),
                                   @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.xpcMode)},
                                   parameters.correlationId);

    id<MSIDRequestControlling> interactiveController = [self platformInteractiveController:parameters
                                                                      tokenRequestProvider:tokenRequestProvider
                                                                                     error:error];
    if (!interactiveController && parameters.authScheme.authScheme == MSIDAuthSchemeDPoP)
    {
        return nil;
    }

    id<MSIDRequestControlling> finalController = interactiveController;

    if (parameters.uiBehaviorType == MSIDUIBehaviorAutoType)
    {
        MSIDSilentController *silentController = [[MSIDSilentController alloc] initWithRequestParameters:parameters
                                                                     forceRefresh:NO
                                                             tokenRequestProvider:tokenRequestProvider
                                                    fallbackInteractiveController:interactiveController
                                                                            error:error];
        if (parameters.authScheme.requiresBroker)
        {
            if (!interactiveController)
            {
                return nil;
            }
            silentController.skipLocalRt = YES;
        }
        finalController = silentController;
    }

    MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerFinishTag),
                                   @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.uiBehaviorType)},
                                   parameters.correlationId);

    return finalController;
}

+ (nullable id<MSIDRequestControlling>)callerKeyDPoPBrokerController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                               tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                              error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    BOOL useBroker = [parameters shouldUseBroker];
#if !TARGET_OS_OSX
    useBroker = useBroker && parameters.xpcMode == MSIDXpcModeDisabled;
#endif
    if (!useBroker)
    {
        MSIDFillAndLogError(error, MSIDErrorUnsupportedFunctionality, @"Caller-key DPoP requires a supported broker transport.", parameters.correlationId);
        return nil;
    }

#if TARGET_OS_IOS || TARGET_OS_OSX
    NSError *transportError = nil;
    id<MSIDRequestControlling> controller = [self brokerController:parameters
                                              tokenRequestProvider:tokenRequestProvider
                                                fallbackController:nil
                                                             error:&transportError];
    if (!controller && !transportError)
    {
        MSIDFillAndLogError(&transportError, MSIDErrorUnsupportedFunctionality, @"No caller-key DPoP broker transport is available.", parameters.correlationId);
    }
    if (!controller && error)
    {
        *error = transportError;
    }
    return controller;
#else
    MSIDFillAndLogError(error, MSIDErrorUnsupportedFunctionality, @"Caller-key DPoP is not supported on this platform.", parameters.correlationId);
    return nil;
#endif
}

+ (nullable id<MSIDRequestControlling>)platformInteractiveController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                                tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                               error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
#if !TARGET_OS_OSX
    BOOL isDPoP = parameters.authScheme.authScheme == MSIDAuthSchemeDPoP;
    BOOL xpcRequested = parameters.xpcMode != MSIDXpcModeDisabled;
    if (isDPoP && xpcRequested)
    {
        MSIDFillAndLogError(error, MSIDErrorUnsupportedFunctionality, @"Caller-key DPoP does not support XPC.", parameters.correlationId);
        return nil;
    }
#endif

    if (parameters.authScheme.requiresBroker)
    {
        return [self callerKeyDPoPBrokerController:parameters tokenRequestProvider:tokenRequestProvider error:error];
    }

    id<MSIDRequestControlling> localController = [self localInteractiveController:parameters
                                                             tokenRequestProvider:tokenRequestProvider
                                                                            error:error];
    
    if (!localController)
    {
        return nil;
    }
    
    if ([parameters shouldUseBroker])
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerShouldUseBrokerTag),
                                       nil,
                                       parameters.correlationId);
        id<MSIDRequestControlling> brokerController = [self brokerController:parameters
                                                        tokenRequestProvider:tokenRequestProvider
                                                          fallbackController:localController
                                                                       error:error];
        
        if (brokerController)
        {
            return brokerController;
        }

        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerNoBrokerFallbackTag),
                                       nil,
                                       parameters.correlationId);
    }

    return localController;
}

#if TARGET_OS_IPHONE
+ (nullable id<MSIDRequestControlling>)brokerController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                   tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                     fallbackController:(nullable id<MSIDRequestControlling>)fallbackController
                                                  error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    MSIDBrokerInteractiveController *brokerController = nil;
    
    NSError *brokerControllerError;
    if ([MSIDBrokerInteractiveController canPerformRequest:parameters])
    {
        brokerController = [[MSIDBrokerInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                                    tokenRequestProvider:tokenRequestProvider
                                                                                      fallbackController:fallbackController
                                                                                                   error:&brokerControllerError];
        
        if (brokerControllerError)
        {
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Encountered an error creating broker controller %@", MSID_PII_LOG_MASKABLE(brokerControllerError));
        }
    }
    
    brokerController.sdkBrokerCapabilities = @[MSID_BROKER_SDK_SSO_EXTENSION_CAPABILITY];
    
    id<MSIDRequestControlling> ssoExtensionController = [self ssoExtensionInteractiveController:parameters
                                                                           tokenRequestProvider:tokenRequestProvider
                                                                             fallbackController:brokerController
                                                                                          error:&brokerControllerError];
    
    if (ssoExtensionController)
    {
        return ssoExtensionController;
    }
    
    if (brokerControllerError)
    {
        if (error) *error = brokerControllerError;
        return nil;
    }
    else if (brokerController)
    {
        return brokerController;
    }
    
    return nil;
}
#else

+ (nullable id<MSIDRequestControlling>)brokerController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                   tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                     fallbackController:(nullable id<MSIDRequestControlling>)fallbackController
                                                  error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    id<MSIDRequestControlling> xpcController = nil;
    BOOL requiresBroker = parameters.authScheme.requiresBroker;
    
    // By default the xpc flow is disable, and should fallback to previous flow in else condition
    if (parameters.xpcMode != MSIDXpcModeDisabled)
    {
        xpcController = [self xpcInteractiveController:parameters
                                  tokenRequestProvider:tokenRequestProvider
                                    fallbackController:fallbackController
                                                 error:error];
        if (parameters.xpcMode == MSIDXpcModeSSOExtCompanion || parameters.xpcMode == MSIDXpcModeSSOExtBackup)
        {
            NSError *ssoExtensionError = nil;
            id<MSIDRequestControlling> ssoFallbackController = xpcController;
            if (!ssoFallbackController && !requiresBroker)
            {
                ssoFallbackController = fallbackController;
            }
            id<MSIDRequestControlling> ssoExtensionController = [self ssoExtensionInteractiveController:parameters
                                                                                   tokenRequestProvider:tokenRequestProvider
                                                                                     fallbackController:ssoFallbackController
                                                                                                  error:&ssoExtensionError];
            if (!ssoExtensionController && ssoExtensionError)
            {
                if (error)
                {
                    *error = ssoExtensionError;
                }
                if (requiresBroker)
                {
                    return nil;
                }
            }
            if (parameters.xpcMode == MSIDXpcModeSSOExtBackup && !ssoExtensionController)
            {
                return xpcController;
            }
            
            return ssoExtensionController;
        }
        else
        {
            // Development only: MSIDXpcModePrimary
            return xpcController;
        }
    }
    else
    {
        return [self ssoExtensionInteractiveController:parameters
                                  tokenRequestProvider:tokenRequestProvider
                                    fallbackController:fallbackController
                                                 error:error];
    }
}
#endif

+ (nullable id<MSIDRequestControlling>)ssoExtensionInteractiveController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                                    tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                      fallbackController:(nullable id<MSIDRequestControlling>)fallbackController
                                                                   error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    if ([MSIDSSOExtensionInteractiveTokenRequestController canPerformRequest])
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerCanPerformSsoExtTag),
                                       nil,
                                       parameters.correlationId);
        return [[MSIDSSOExtensionInteractiveTokenRequestController alloc] initWithInteractiveRequestParameters:parameters
                                                                                          tokenRequestProvider:tokenRequestProvider
                                                                                            fallbackController:fallbackController
                                                                                                         error:error];
    }
    
    return nil;
}

#if TARGET_OS_OSX
+ (nullable id<MSIDRequestControlling>)xpcInteractiveController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                           tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                             fallbackController:(nullable id<MSIDRequestControlling>)fallbackController
                                                          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    if ([MSIDXpcInteractiveTokenRequestController canPerformRequest])
    {
        MSIDExecutionFlowInsertTag(MSIDStringFromRequestControllerFactoryTag(MSIDInteractiveControllerCanPerformBrokerXpcTag),
                                       @{MSID_EXECUTION_FLOW_DIAGNOSTIC_ID:@(parameters.xpcMode)},
                                       parameters.correlationId);
        return [[MSIDXpcInteractiveTokenRequestController alloc] initWithInteractiveRequestParameters:parameters
                                                                                 tokenRequestProvider:tokenRequestProvider
                                                                                   fallbackController:fallbackController
                                                                                                error:error];
    }
    
    return nil;
}
#endif

+ (nullable id<MSIDRequestControlling>)localInteractiveController:(nonnull MSIDInteractiveTokenRequestParameters *)parameters
                                             tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                                                            error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
#if TARGET_OS_IPHONE
    if ([MSIDAppExtensionUtil isExecutingInAppExtension]
        && !(parameters.webviewType == MSIDWebviewTypeWKWebView && parameters.customWebview))
    {
        // If developer provides us an custom webview, we should be able to use it for authentication in app extension
        BOOL hasSupportedEmbeddedWebView = parameters.webviewType == MSIDWebviewTypeWKWebView && parameters.customWebview;
        BOOL hasSupportedSystemWebView = parameters.webviewType == MSIDWebviewTypeSafariViewController && parameters.parentViewController;
        
        if (!hasSupportedEmbeddedWebView && !hasSupportedSystemWebView)
        {
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorUINotSupportedInExtension, @"Interaction is not supported in an app extension.", nil, nil, nil, parameters.correlationId, nil, YES);
            }
            
            return nil;
        }
    }
#endif
    
    return [[MSIDLocalInteractiveController alloc] initWithInteractiveRequestParameters:parameters
                                                                   tokenRequestProvider:tokenRequestProvider
                                                                                  error:error];
}

+ (nullable MSIDSignoutController *)signoutControllerForParameters:(MSIDInteractiveRequestParameters *)parameters
                                                      oauthFactory:(MSIDOauth2Factory *)oauthFactory
                                          shouldSignoutFromBrowser:(BOOL)shouldSignoutFromBrowser
                                                 shouldWipeAccount:(BOOL)shouldWipeAccount
                                     shouldWipeCacheForAllAccounts:(BOOL)shouldWipeCacheForAllAccounts
                                                             error:(NSError *__autoreleasing*)error
{
    if ([parameters shouldUseBroker])
    {
        if ([MSIDSSOExtensionSignoutController canPerformRequest])
        {
            return [[MSIDSSOExtensionSignoutController alloc] initWithRequestParameters:parameters
                                                               shouldSignoutFromBrowser:shouldSignoutFromBrowser
                                                                      shouldWipeAccount:shouldWipeAccount
                                                          shouldWipeCacheForAllAccounts:shouldWipeCacheForAllAccounts
                                                                           oauthFactory:oauthFactory
                                                                                  error:error];
        }
    }
    
    return [[MSIDSignoutController alloc] initWithRequestParameters:parameters
                                           shouldSignoutFromBrowser:shouldSignoutFromBrowser
                                                       oauthFactory:oauthFactory
                                                              error:error];
}

@end
