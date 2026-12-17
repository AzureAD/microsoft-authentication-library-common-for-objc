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

#import "MSIDSilentController+Internal.h"
#import "MSIDSilentTokenRequest.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDTelemetry+Internal.h"
#import "MSIDTelemetryAPIEvent.h"
#import "MSIDTelemetryEventStrings.h"
#import "MSIDTokenResult.h"
#import "MSIDAccount.h"
#import "MSIDAADRequestErrorHandler.h"
#import "MSIDFlightManager.h"
#import "MSIDConstants.h"
#if TARGET_OS_IPHONE
#import "MSIDBackgroundTaskManager.h"
#endif

@interface MSIDSilentController()

@property (nonatomic, readwrite) BOOL forceRefresh;
@property (nonatomic) MSIDSilentTokenRequest *currentRequest;

@end

@implementation MSIDSilentController

#pragma mark - Init

- (nullable instancetype)initWithRequestParameters:(nonnull MSIDRequestParameters *)parameters
                                      forceRefresh:(BOOL)forceRefresh
                              tokenRequestProvider:(id<MSIDTokenRequestProviding>)tokenRequestProvider
                                             error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self initWithRequestParameters:parameters
                              forceRefresh:forceRefresh
                      tokenRequestProvider:tokenRequestProvider
             fallbackInteractiveController:nil
                                     error:error];
}

- (nullable instancetype)initWithRequestParameters:(nonnull MSIDRequestParameters *)parameters
                                      forceRefresh:(BOOL)forceRefresh
                              tokenRequestProvider:(nonnull id<MSIDTokenRequestProviding>)tokenRequestProvider
                     fallbackInteractiveController:(nullable id<MSIDRequestControlling>)fallbackController
                                             error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    self = [super initWithRequestParameters:parameters
                       tokenRequestProvider:tokenRequestProvider
                         fallbackController:fallbackController
                                      error:error];
    
    if (self)
    {
        _forceRefresh = forceRefresh;
    }
    
    return self;
}

#pragma mark - MSIDRequestControlling

- (void)acquireToken:(nonnull MSIDRequestCompletionBlock)completionBlock
{
    BOOL enableImprovements = [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_SILENT_REQUEST_AUTHORITY_AND_BG_TASK_IMPROVEMENTS];
    __auto_type request = [self.tokenRequestProvider silentTokenRequestWithParameters:self.requestParameters
                                                                         forceRefresh:self.forceRefresh];
    request.skipLocalRt = self.skipLocalRt;

    __block BOOL isCompleted = NO;
    NSObject *completionLock = [NSObject new];
#if TARGET_OS_IPHONE
    __block NSUUID *bgTaskToken = nil;
    if (enableImprovements)
    {
        __weak typeof(self) weakSelf = self;
        bgTaskToken = [[MSIDBackgroundTaskManager sharedInstance] startOperationWithType:MSIDBackgroundTaskTypeSilentRequest
                                                                       expirationHandler:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [request cancel];
            BOOL shouldInvokeCompletion = NO;
            @synchronized (completionLock)
            {
                if (!isCompleted)
                {
                    isCompleted = YES;
                    shouldInvokeCompletion = YES;
                }
            }
            if (shouldInvokeCompletion)
            {
                NSError *cancelError = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
                MSID_LOG_WITH_CTX(MSIDLogLevelInfo, strongSelf.requestParameters, @"Silent flow cancelled on background task expiration. Error: %ld error domain: %@", (long)cancelError.code, cancelError.domain);
                strongSelf.currentRequest = nil;
                completionBlock(nil, cancelError);
            }
        }];
    }
    else
    {
        [[MSIDBackgroundTaskManager sharedInstance] startOperationWithType:MSIDBackgroundTaskTypeSilentRequest];
    }
#endif
    
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.requestParameters, @"Beginning silent flow.");
    
    MSIDRequestCompletionBlock completionBlockWrapper = ^(MSIDTokenResult * _Nullable result, NSError * _Nullable error)
    {
        if (enableImprovements)
        {
            @synchronized (completionLock)
            {
                if (isCompleted)
                {
                    return;
                }
                isCompleted = YES;
            }
#if TARGET_OS_IPHONE
            [[MSIDBackgroundTaskManager sharedInstance] stopOperationWithType:MSIDBackgroundTaskTypeSilentRequest token:bgTaskToken];
#endif
        }
        else
        {
#if TARGET_OS_IPHONE
            [[MSIDBackgroundTaskManager sharedInstance] stopOperationWithType:MSIDBackgroundTaskTypeSilentRequest];
#endif
        }
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, self.requestParameters, @"Silent flow finished. Result %@, error: %ld error domain: %@", _PII_NULLIFY(result), (long)error.code, error.domain);
        completionBlock(result, error);
    };
    
    [self acquireTokenWithRequest:request completionBlock:completionBlockWrapper];
}

#pragma mark - Protected

- (void)acquireTokenWithRequest:(MSIDSilentTokenRequest *)request
                completionBlock:(MSIDRequestCompletionBlock)completionBlock
{
    if (!completionBlock)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Passed nil completionBlock");
        return;
    }

    CONDITIONAL_START_EVENT(CONDITIONAL_SHARED_INSTANCE, self.requestParameters.telemetryRequestId, MSID_TELEMETRY_EVENT_API_EVENT);
    self.currentRequest = request;
    [request executeRequestWithCompletion:^(MSIDTokenResult *result, NSError *error)
    {
        if (error)
        {
            if (request.shouldSkipBoundAppRefreshTokenUsage
                && [error.domain isEqualToString:MSIDErrorDomain]
                && error.code == MSIDErrorBoundAppRefreshTokenRedemptionError)
            {
                [request executeRequestWithCompletion:^(MSIDTokenResult * _Nullable retryResult, NSError * _Nullable retryError)
                {
                    [self processResponse:retryResult error:retryError completionBlock:completionBlock];
                }];
                return;
            }
        }
        [self processResponse:result error:error completionBlock:completionBlock];
    }];
}

- (void)processResponse:(MSIDTokenResult *)result
                  error:(NSError *)error
        completionBlock:(MSIDRequestCompletionBlock)completionBlock
{
    if (error && [MSIDAADRequestErrorHandler shouldRetryNetworkingFailure:error.code]) {
        completionBlock(result, error);
        return;
    }
    
    BOOL ageAssuranceMismatch = [error.domain isEqualToString:MSIDOAuthErrorDomain]
        && error.code == MSIDErrorAgeAssuranceTargetMismatch;
    if (result || !self.fallbackController || ageAssuranceMismatch)
    {
#if !EXCLUDE_FROM_MSALCPP
        MSIDTelemetryAPIEvent *telemetryEvent = [self telemetryAPIEvent];
        [telemetryEvent setUserInformation:result.account];
        [telemetryEvent setIsExtendedLifeTimeToken:result.extendedLifeTimeToken ? MSID_TELEMETRY_VALUE_YES : MSID_TELEMETRY_VALUE_NO];
        if (self.isLocalFallbackMode)
        {
            [telemetryEvent setSsoExtFallBackFlow:1];
        }
        
        [self stopTelemetryEvent:telemetryEvent error:error];
#endif
        self.currentRequest = nil;
        
        completionBlock(result, error);
        return;
    }
    
    self.currentRequest = nil;
    MSIDRequestCompletionBlock completionBlockWrapper = ^(MSIDTokenResult *fallResult, NSError *fallError)
    {
        // We don't have any meaningful information from fallback controller (edge case of SSO/Xpc error) so we use the local controller result earlier
        if (!fallResult && (fallError.code == MSIDErrorSSOExtensionUnexpectedError || fallError.code == MSIDErrorBrokerXpcUnexpectedError))
        {
            completionBlock(result, error);
        }
        else
        {
            completionBlock(fallResult, fallError);
        }
    };
    
    [self.fallbackController acquireToken:completionBlockWrapper];
}

@end
