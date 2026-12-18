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

#import "MSIDAutomationOperationAPIRequestHandler.h"
#import "MSIDAutomation-Swift.h"
#import "MSIDClientCredentialHelper.h"
#if TARGET_OS_OSX
#import "MSIDTestAutomationAccountConfigurationRequest.h"
#endif

static NSURLRequest *MSIDOperationRequestWithToken(NSURL *url, NSString *method, NSString *accessToken)
{
    NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:url];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
    request.HTTPMethod = method;
    return request;
}

#if TARGET_OS_OSX

NSErrorDomain const MSIDAutomationDiscoveryErrorDomain = @"MSIDAutomationDiscovery";

static BOOL MSIDDiscoveryUUID(id value)
{
    return [value isKindOfClass:NSString.class] && [value length] == 36 &&
        [[NSUUID alloc] initWithUUIDString:value] && ![value isEqual:@"00000000-0000-0000-0000-000000000000"];
}

static NSURL *MSIDDiscoveryHTTPSURL(id value)
{
    // Accept unambiguous HTTPS bases only: DNS name, optional port and simple path segments.
    // Reject userinfo, escapes, query/fragment, backslashes, traversal and empty path segments.
    NSString *pattern = @"\\Ahttps://(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\\.)+"
                         "[a-zA-Z](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?::[1-9][0-9]{0,4})?(?:/[a-zA-Z0-9._~-]+)*/?\\z";
    if (![value isKindOfClass:NSString.class] || [value rangeOfString:pattern options:NSRegularExpressionSearch].location == NSNotFound)
    {
        return nil;
    }
    NSURL *url = [NSURL URLWithString:value];
    if (!url.host.length || url.host.length > 253 || url.port.integerValue > 65535 ||
        [url.pathComponents containsObject:@"."] || [url.pathComponents containsObject:@".."])
    {
        return nil;
    }
    return url;
}

static NSDictionary *MSIDDiscoveryProjection(NSDictionary *configuration)
{
    if (![configuration isKindOfClass:NSDictionary.class] || configuration.count != 4)
    {
        return nil;
    }
    for (NSString *key in @[@"operation_api_authority", @"operation_api_path", @"operation_api_resource", @"operation_api_client_id"])
    {
        if (![configuration[key] isKindOfClass:NSString.class])
        {
            return nil;
        }
    }
    NSDictionary *snapshot = [[NSDictionary alloc] initWithDictionary:configuration copyItems:YES];
    NSURL *authority = MSIDDiscoveryHTTPSURL(snapshot[@"operation_api_authority"]);
    NSURL *operation = MSIDDiscoveryHTTPSURL(snapshot[@"operation_api_path"]);
    NSString *resource = snapshot[@"operation_api_resource"];
    NSString *resourceID = [resource hasPrefix:@"api://"] ? [resource substringFromIndex:6] : resource;
    if (!authority || !operation || [authority.host caseInsensitiveCompare:operation.host] == NSOrderedSame ||
        [authority.host.lowercaseString hasSuffix:@".invalid"] != [operation.host.lowercaseString hasSuffix:@".invalid"] ||
        !MSIDDiscoveryUUID(snapshot[@"operation_api_client_id"]) || (!MSIDDiscoveryUUID(resourceID) && !MSIDDiscoveryHTTPSURL(resource)))
    {
        return nil;
    }
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 150000
    if (@available(macOS 15.0, *))
    {
        return snapshot;
    }
#endif
    return nil;
}

static NSError *MSIDDiscoveryFailure(NSInteger code)
{
    return [NSError errorWithDomain:MSIDAutomationDiscoveryErrorDomain code:code userInfo:nil];
}

static MSIDAutomationDiscoveryErrorCode MSIDDiscoveryTransportFailure(NSError *error)
{
    if ([error.domain isEqual:NSURLErrorDomain])
    {
        switch (error.code)
        {
            case NSURLErrorCancelled: return MSIDAutomationDiscoveryErrorCancelled;
            case NSURLErrorTimedOut: return MSIDAutomationDiscoveryErrorTimedOut;
            case NSURLErrorDNSLookupFailed:
            case NSURLErrorCannotFindHost: return MSIDAutomationDiscoveryErrorDNS;
            case NSURLErrorCannotConnectToHost: return MSIDAutomationDiscoveryErrorCannotConnect;
            case NSURLErrorNotConnectedToInternet: return MSIDAutomationDiscoveryErrorOffline;
            case NSURLErrorNetworkConnectionLost: return MSIDAutomationDiscoveryErrorConnectionLost;
            case NSURLErrorSecureConnectionFailed:
            case NSURLErrorServerCertificateHasBadDate:
            case NSURLErrorServerCertificateUntrusted:
            case NSURLErrorServerCertificateHasUnknownRoot:
            case NSURLErrorServerCertificateNotYetValid:
            case NSURLErrorClientCertificateRejected:
            case NSURLErrorClientCertificateRequired: return MSIDAutomationDiscoveryErrorTLS;
        }
    }
    return MSIDAutomationDiscoveryErrorUnverified;
}

static NSInteger MSIDDiscoveryResponseFailureCode(NSURL *endpoint, NSURLResponse *response, NSError *error, NSData *body)
{
    if (error)
    {
        return MSIDDiscoveryTransportFailure(error);
    }
    if (![response isKindOfClass:NSHTTPURLResponse.class])
    {
        return MSIDAutomationDiscoveryErrorUnverified;
    }
    if (![response.URL.absoluteString isEqual:endpoint.absoluteString])
    {
        return MSIDAutomationDiscoveryErrorResponseURLMismatch;
    }
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    if (status != 200)
    {
        return status >= 100 && status <= 599 ? status : MSIDAutomationDiscoveryErrorUnverified;
    }
    return body.length ? 0 : MSIDAutomationDiscoveryErrorEmptyBody;
}

static NSString *MSIDDiscoveryBearer(NSData *data)
{
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:NSDictionary.class] || json[@"error"] || ![json[@"token_type"] isKindOfClass:NSString.class] ||
        [json[@"token_type"] caseInsensitiveCompare:@"Bearer"] != NSOrderedSame)
    {
        return nil;
    }
    NSString *token = json[@"access_token"];
    if (![token isKindOfClass:NSString.class] ||
        [token rangeOfString:@"\\A[A-Za-z0-9._~+/\\-]+=*\\z" options:NSRegularExpressionSearch].location == NSNotFound)
    {
        return nil;
    }
    return token;
}

@interface MSIDDiscoverySessionDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation MSIDDiscoverySessionDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completion
{
    completion(nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion
{
    [self URLSession:session didReceiveChallenge:challenge completionHandler:completion];
}

- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion
{
    BOOL serverTrust = [challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
    completion(serverTrust ? NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
}
@end
#endif

@interface MSIDAutomationOperationAPIRequestHandler()

@property (nonatomic) NSString *labAPIPath;
@property (nonatomic) NSDictionary *configurationParams;
@property (nonatomic) NSDictionary *functionAppURL;
@property (nonatomic) NSString *encodedCertificate;
@property (nonatomic) NSString *certificatePassword;
#if TARGET_OS_OSX
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *discoveryProjection;
#endif

@end

@implementation MSIDAutomationOperationAPIRequestHandler

#pragma mark - Init

- (instancetype)initWithAPIPath:(NSString *)apiPath
             encodedCertificate:(NSString *)encodedCertificate
            certificatePassword:(NSString *)certificatePassword
      operationAPIConfiguration:(NSDictionary *)operationAPIConfiguration
     functionAppAPIConfiguration:(NSDictionary *)functionAppAPIConfiguration
{
    self = [super init];
    
    if (self)
    {
        _labAPIPath = apiPath;
        _configurationParams = operationAPIConfiguration;
        _functionAppURL = functionAppAPIConfiguration;
        _encodedCertificate = encodedCertificate;
        _certificatePassword = certificatePassword;
#if TARGET_OS_OSX
        if (!functionAppAPIConfiguration)
        {
            NSDictionary *snapshot = MSIDDiscoveryProjection(operationAPIConfiguration);
            if ([snapshot[@"operation_api_path"] isEqual:apiPath])
            {
                _discoveryProjection = snapshot;
            }
        }
#endif
    }
    
    return self;
}

- (instancetype)initWithAPIPath:(NSString *)apiPath
      operationAPIConfiguration:(NSDictionary *)operationAPIConfiguration
{
    return [self initWithAPIPath:apiPath
              encodedCertificate:nil
             certificatePassword:nil
       operationAPIConfiguration:operationAPIConfiguration
      functionAppAPIConfiguration:nil];
}

#pragma mark - Public

#if TARGET_OS_OSX
+ (BOOL)permitsIsolatedDiscoveryConfiguration:(NSDictionary *)configuration
{
    return MSIDDiscoveryProjection(configuration) != nil;
}

- (NSURLSessionConfiguration *)discoverySessionConfiguration
{
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.URLCredentialStorage = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForResource = 35;
    return config;
}

- (Class)discoveryCredentialHelper
{
    return MSIDClientCredentialHelper.class;
}

- (dispatch_block_t)executeIsolatedDiscoveryRequest:(MSIDAutomationBaseApiRequest *)request
                                   responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)response
                                 completionHandler:(void (^)(id, NSError *))completion
{
    NSDictionary *api = self.discoveryProjection;
    if (!completion)
    {
        return nil;
    }
    if (!NSThread.isMainThread || !api || ![request isKindOfClass:MSIDTestAutomationAccountConfigurationRequest.class] ||
        ![request.httpMethod isEqual:@"GET"] || self.apiCacheHandler || self.functionAppURL || !response ||
        ![self.encodedCertificate isKindOfClass:NSString.class] || ![self.certificatePassword isKindOfClass:NSString.class])
    {
        completion(nil, MSIDDiscoveryFailure(MSIDAutomationDiscoveryErrorRequestValidation));
        return nil;
    }
    NSString *operationBase = api[@"operation_api_path"];
    NSURL *queryURL = [[MSIDTestAutomationAccountConfigurationRequest new] msidDiscoveryURLWithAPIPath:operationBase];
    NSURL *tokenURL = [[NSURL URLWithString:api[@"operation_api_authority"]] URLByAppendingPathComponent:@"oauth2/token" isDirectory:NO];
    NSData *certificate = [[NSData alloc] initWithBase64EncodedString:self.encodedCertificate options:0];
    if (!queryURL || !tokenURL || !certificate.length)
    {
        completion(nil, MSIDDiscoveryFailure(MSIDAutomationDiscoveryErrorRequestValidation));
        return nil;
    }
    NSURLRequest *tokenRequest = [[self discoveryCredentialHelper] discoveryTokenRequestForEndpoint:tokenURL
        resource:api[@"operation_api_resource"] clientId:api[@"operation_api_client_id"] certificate:certificate
        certificatePassword:self.certificatePassword];
    if (![tokenRequest.URL.absoluteString isEqual:tokenURL.absoluteString] || ![tokenRequest.HTTPMethod isEqual:@"POST"])
    {
        completion(nil, MSIDDiscoveryFailure(tokenRequest ? MSIDAutomationDiscoveryErrorRequestValidation : MSIDAutomationDiscoveryErrorUnverified));
        return nil;
    }
    // Serialize callbacks and cancellation with the caller's stage transitions.
    __block NSURLSession *session = [NSURLSession sessionWithConfiguration:[self discoverySessionConfiguration]
                                                                  delegate:[MSIDDiscoverySessionDelegate new] delegateQueue:NSOperationQueue.mainQueue];
    __block void (^pending)(id, NSError *) = completion;
    void (^finish)(id, NSInteger) = ^(id result, NSInteger failureCode)
    {
        if (!pending)
        {
            return;
        }
        void (^reply)(id, NSError *) = pending;
        pending = nil;
        [session invalidateAndCancel];
        session = nil;
        reply(result, failureCode ? MSIDDiscoveryFailure(failureCode) : nil);
    };
    [[session dataTaskWithRequest:tokenRequest completionHandler:^(NSData *data, NSURLResponse *reply, NSError *error)
    {
        if (!pending)
        {
            return;
        }
        NSInteger failureCode = MSIDDiscoveryResponseFailureCode(tokenURL, reply, error, data);
        NSString *token = failureCode ? nil : MSIDDiscoveryBearer(data);
        if (!token)
        {
            finish(nil, failureCode ?: MSIDAutomationDiscoveryErrorInvalidResponseShape);
            return;
        }

        // The Broker's override marks the start of the account stage. Never send to its result.
        NSURL *requested = [request msidDiscoveryURLWithAPIPath:operationBase];
        if (![requested.absoluteString isEqual:queryURL.absoluteString] || ![request.httpMethod isEqual:@"GET"])
        {
            finish(nil, MSIDAutomationDiscoveryErrorRequestValidation);
            return;
        }
        NSURLRequest *query = MSIDOperationRequestWithToken(queryURL, @"GET", token);
        [[session dataTaskWithRequest:query completionHandler:^(NSData *body, NSURLResponse *queryReply, NSError *queryError)
        {
            if (!pending)
            {
                return;
            }
            NSInteger queryFailureCode = MSIDDiscoveryResponseFailureCode(queryURL, queryReply, queryError, body);
            if (queryFailureCode)
            {
                finish(nil, queryFailureCode);
                return;
            }
            id marker = [response responseFromData:body error:nil];
            BOOL valid = marker == (__bridge id)kCFBooleanTrue || marker == (__bridge id)kCFBooleanFalse;
            finish(valid ? marker : nil, valid ? 0 : MSIDAutomationDiscoveryErrorInvalidResponseShape);
        }] resume];
    }] resume];
    return ^{ finish(nil, MSIDAutomationDiscoveryErrorCancelled); };
}
#endif

- (void)executeAPIRequest:(MSIDAutomationBaseApiRequest *)apiRequest
          responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)responseHandler
        completionHandler:(void (^)(id result, NSError *error))completionHandler
{
    id cachedResponse = [self.apiCacheHandler cachedResponseForRequest:apiRequest];
    
    if (cachedResponse)
    {
        if (completionHandler)
        {
            dispatch_async(dispatch_get_main_queue(), ^{
                completionHandler(cachedResponse, nil);
            });
        }

        return;
    }
    
    // Check if we should use function app URLs (with bearer token authentication)
    // Only use Function App URL for operation requests, not for app configuration queries
    if (self.functionAppURL && self.functionAppURL[@"operation_api_path"] && [self shouldUseFunctionAppURLForRequest:apiRequest])
    {
        // Use function app URL API with bearer token
        [self getAccessTokenAndCallFunctionAppAPI:apiRequest
                                  responseHandler:responseHandler
                                completionHandler:completionHandler];
        return;
    }
    
    // Fall back to OAuth-based API (legacy) - used for app configuration and other queries
    [self getAccessTokenAndCallLabAPI:apiRequest
                      responseHandler:responseHandler
                    completionHandler:completionHandler];
}

#pragma mark - Helper

- (BOOL)shouldUseFunctionAppURLForRequest:(MSIDAutomationBaseApiRequest *)request
{
    // Get the class name of the request
    NSString *className = NSStringFromClass([request class]);
    
    // Function App URL should only be used for operation requests:
    // - MSIDAutomationResetAPIRequest (password reset)
    // - MSIDAutomationTemporaryAccountRequest (create temp user)
    // - MSIDAutomationDeleteDeviceAPIRequest (delete device)
    // - MSIDAutomationPolicyToggleAPIRequest (enable/disable policy)
    //
    // NOT for:
    // - MSIDTestAutomationAppConfigurationRequest (app configuration queries)
    // - Any other query/read requests
    
    return [className isEqualToString:@"MSIDAutomationResetAPIRequest"] ||
           [className isEqualToString:@"MSIDAutomationTemporaryAccountRequest"] ||
           [className isEqualToString:@"MSIDAutomationDeleteDeviceAPIRequest"] ||
           [className isEqualToString:@"MSIDAutomationPolicyToggleAPIRequest"];
}

#pragma mark - Get access token

- (void)getAccessTokenAndCallLabAPI:(MSIDAutomationBaseApiRequest *)request
                    responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)responseHandler
                  completionHandler:(void (^)(id result, NSError *error))completionHandler
{
    // Use certificate-based authentication if certificate is provided
    if (self.encodedCertificate && self.certificatePassword)
    {
        NSData *certificateData = [[NSData alloc] initWithBase64EncodedString:self.encodedCertificate options:0];
        
        [MSIDClientCredentialHelper getAccessTokenForAuthority:self.configurationParams[@"operation_api_authority"]
                                                      resource:self.configurationParams[@"operation_api_resource"]
                                                      clientId:self.configurationParams[@"operation_api_client_id"]
                                                   certificate:certificateData
                                           certificatePassword:self.certificatePassword
                                             completionHandler:^(NSString *accessToken, NSError *error) {
                                                 
                                                 if (!accessToken)
                                                 {
                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                         completionHandler(nil, error);
                                                     });
                                                     return;
                                                 }
                                                 
                                                 [self executeAPIRequestWithAccessToken:request
                                                                           responseHandler:responseHandler
                                                                               accessToken:accessToken
                                                                                   apiPath:self.labAPIPath
                                                                         completionHandler:completionHandler];
                                             }];
    }
    else
    {
        // Fall back to client secret authentication
        [MSIDClientCredentialHelper getAccessTokenForAuthority:self.configurationParams[@"operation_api_authority"]
                                                      resource:self.configurationParams[@"operation_api_resource"]
                                                      clientId:self.configurationParams[@"operation_api_client_id"]
                                              clientCredential:self.configurationParams[@"operation_api_client_secret"]
                                             completionHandler:^(NSString *accessToken, NSError *error) {
                                                 
                                                 if (!accessToken)
                                                 {
                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                         completionHandler(nil, error);
                                                     });
                                                     return;
                                                 }
                                                 
                                                 [self executeAPIRequestWithAccessToken:request
                                                                           responseHandler:responseHandler
                                                                               accessToken:accessToken
                                                                                   apiPath:self.labAPIPath
                                                                         completionHandler:completionHandler];
                                             }];
    }
}

- (void)getAccessTokenAndCallFunctionAppAPI:(MSIDAutomationBaseApiRequest *)request
                            responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)responseHandler
                          completionHandler:(void (^)(id result, NSError *error))completionHandler
{
    // Use certificate-based authentication to get bearer token
    if (self.encodedCertificate && self.certificatePassword)
    {
        NSData *certificateData = [[NSData alloc] initWithBase64EncodedString:self.encodedCertificate options:0];
        
        [MSIDClientCredentialHelper getAccessTokenForAuthority:self.configurationParams[@"operation_api_authority"]
                                                      resource:self.configurationParams[@"operation_api_resource"]
                                                      clientId:self.configurationParams[@"operation_api_client_id"]
                                                   certificate:certificateData
                                           certificatePassword:self.certificatePassword
                                             completionHandler:^(NSString *accessToken, NSError *error) {
                                                 
                                                 if (!accessToken)
                                                 {
                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                         completionHandler(nil, error);
                                                     });
                                                     return;
                                                 }
                                                 
                                                 NSString *functionAppAPIPath = self.functionAppURL[@"operation_api_path"];
                                                 [self executeAPIRequestWithAccessToken:request
                                                                           responseHandler:responseHandler
                                                                               accessToken:accessToken
                                                                                   apiPath:functionAppAPIPath
                                                                         completionHandler:completionHandler];
                                             }];
    }
    else
    {
        // Fall back to client secret authentication
        [MSIDClientCredentialHelper getAccessTokenForAuthority:self.configurationParams[@"operation_api_authority"]
                                                      resource:self.configurationParams[@"operation_api_resource"]
                                                      clientId:self.configurationParams[@"operation_api_client_id"]
                                              clientCredential:self.configurationParams[@"operation_api_client_secret"]
                                             completionHandler:^(NSString *accessToken, NSError *error) {
                                                 
                                                 if (!accessToken)
                                                 {
                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                         completionHandler(nil, error);
                                                     });
                                                     return;
                                                 }
                                                 
                                                 NSString *functionAppAPIPath = self.functionAppURL[@"operation_api_path"];
                                                 [self executeAPIRequestWithAccessToken:request
                                                                           responseHandler:responseHandler
                                                                               accessToken:accessToken
                                                                                   apiPath:functionAppAPIPath
                                                                         completionHandler:completionHandler];
                                             }];
    }
}

#pragma mark - Execute API request with bearer token

- (void)executeAPIRequestWithAccessToken:(MSIDAutomationBaseApiRequest *)request
                         responseHandler:(id<MSIDAutomationOperationAPIResponseHandler>)responseHandler
                             accessToken:(NSString *)accessToken
                                 apiPath:(NSString *)apiPath
                       completionHandler:(void (^)(id result, NSError *error))completionHandler
{
    NSURL *resultURL = [request requestURLWithAPIPath:apiPath];
    
    if (!resultURL)
    {
        NSError *error = [NSError errorWithDomain:@"MSIDAutomationOperationAPIRequestHandler"
                                             code:-1
                                         userInfo:@{NSLocalizedDescriptionKey: @"Failed to build API URL"}];
        dispatch_async(dispatch_get_main_queue(), ^{
            completionHandler(nil, error);
        });
        return;
    }
    
    NSURLRequest *urlRequest = MSIDOperationRequestWithToken(resultURL, request.httpMethod, accessToken);
    
    [[[NSURLSession sharedSession] dataTaskWithRequest:urlRequest
                                     completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error)
      {
          NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;

          if (httpResponse.statusCode >= 200 && httpResponse.statusCode < 300)
          {
              NSError *responseError = nil;
              id result = [responseHandler responseFromData:data error:&responseError];
              
              if (request.shouldCacheResponse)
              {
                  [self.apiCacheHandler cacheResponse:result forRequest:request];
              }
              
              dispatch_async(dispatch_get_main_queue(), ^{
                  completionHandler(result, responseError);
              });
              
              return;
          }
          
          NSError *apiError = error;
          if (!apiError && httpResponse)
          {
              NSString *errorMessage = [NSString stringWithFormat:@"API request failed with status code: %ld", (long)httpResponse.statusCode];
              if (data)
              {
                  NSString *responseBody = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                  errorMessage = [errorMessage stringByAppendingFormat:@"\nResponse: %@", responseBody];
              }
              apiError = [NSError errorWithDomain:@"MSIDAutomationOperationAPIRequestHandler"
                                             code:httpResponse.statusCode
                                         userInfo:@{NSLocalizedDescriptionKey: errorMessage}];
          }
          
          dispatch_async(dispatch_get_main_queue(), ^{
                completionHandler(nil, apiError);
          });
        
      }] resume];
}

@end
