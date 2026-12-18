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

#import <Foundation/Foundation.h>
#import "MSIDAutomationBaseApiRequest.h"

@protocol MSIDAutomationOperationAPIResponseHandler <NSObject>

- (id)responseFromData:(NSData *)response
                 error:(NSError *__autoreleasing*)error;

@end

@protocol MSIDAutomationOperationAPICacheHandler <NSObject>

- (id)cachedResponseForRequest:(id)request;
- (void)cacheResponse:(id)response forRequest:(id)request;

@end

#if TARGET_OS_OSX
#define MSID_AUTOMATION_ISOLATED_DISCOVERY_API_VERSION 1
#define MSID_AUTOMATION_ISOLATED_DISCOVERY_DIAGNOSTICS_VERSION 1

FOUNDATION_EXPORT NSErrorDomain const MSIDAutomationDiscoveryErrorDomain;

// userInfo is empty. Codes 100...599 (except 200) are exact HTTP statuses;
// all unrecognized codes and the original generic code 1 are unverified.
typedef NS_ERROR_ENUM(MSIDAutomationDiscoveryErrorDomain, MSIDAutomationDiscoveryErrorCode)
{
    MSIDAutomationDiscoveryErrorUnverified = 1,
    MSIDAutomationDiscoveryErrorRequestValidation = 2,
    MSIDAutomationDiscoveryErrorCancelled = 3,
    MSIDAutomationDiscoveryErrorTimedOut = 4,
    MSIDAutomationDiscoveryErrorDNS = 5,
    MSIDAutomationDiscoveryErrorCannotConnect = 6,
    MSIDAutomationDiscoveryErrorOffline = 7,
    MSIDAutomationDiscoveryErrorConnectionLost = 8,
    MSIDAutomationDiscoveryErrorTLS = 9,
    MSIDAutomationDiscoveryErrorResponseURLMismatch = 10,
    MSIDAutomationDiscoveryErrorEmptyBody = 11,
    MSIDAutomationDiscoveryErrorInvalidResponseShape = 12
};
#endif

@interface MSIDAutomationOperationAPIRequestHandler : NSObject

#if TARGET_OS_OSX
// Shape/preflight only, not a provenance check. Pass only the four Operation fields
// projected from the protected iOS automation configuration, never a branch or UI override.
+ (BOOL)permitsIsolatedDiscoveryConfiguration:(NSDictionary *)configuration;
// Certificate-only, one fixed User GET. Start/cancel on main; completion receives
// @YES (match), @NO (empty), or nil and a sanitized error. No cache or acquisition fallback.
- (dispatch_block_t)executeIsolatedDiscoveryRequest:(MSIDAutomationBaseApiRequest *)request
                                   responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)response
                                 completionHandler:(void (^)(id, NSError *))completion;
#endif

@property (nonatomic) id<MSIDAutomationOperationAPICacheHandler> apiCacheHandler;

- (instancetype)initWithAPIPath:(NSString *)apiPath
             encodedCertificate:(NSString *)encodedCertificate
            certificatePassword:(NSString *)certificatePassword
      operationAPIConfiguration:(NSDictionary *)operationAPIConfiguration
     functionAppAPIConfiguration:(NSDictionary *)functionAppAPIConfiguration;

- (void)executeAPIRequest:(MSIDAutomationBaseApiRequest *)apiRequest
          responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)responseHandler
        completionHandler:(void (^)(id result, NSError *error))completionHandler;

@end
