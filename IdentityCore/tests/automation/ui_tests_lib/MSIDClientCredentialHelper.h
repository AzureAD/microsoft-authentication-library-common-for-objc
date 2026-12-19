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

@interface MSIDClientCredentialHelper : NSObject

#if TARGET_OS_OSX
+ (NSURLSessionConfiguration *)discoverySessionConfiguration NS_SWIFT_NAME(discoveryConfiguration());
+ (NSURLSession *)discoverySessionWithConfiguration:(NSURLSessionConfiguration *)configuration NS_SWIFT_NAME(discoverySession(configuration:));
+ (NSString *)discoveryBearerFromData:(NSData *)data NS_SWIFT_NAME(discoveryBearer(from:));
// Builds, but never sends or caches, the request for the prevalidated authority endpoint.
+ (NSURLRequest *)discoveryTokenRequestForEndpoint:(NSURL *)endpoint
                                          resource:(NSString *)resource
                                          clientId:(NSString *)clientId
                                       certificate:(NSData *)certificate
                               certificatePassword:(NSString *)password NS_SWIFT_NAME(discoveryTokenRequest(endpoint:resource:clientId:certificate:password:));
#endif

+ (void)getAccessTokenForAuthority:(NSString *)authority
                          resource:(NSString *)resource
                          clientId:(NSString *)clientId
                  clientCredential:(NSString *)clientCredential
                 completionHandler:(void (^)(NSString *, NSError *))completionHandler;

+ (void)getAccessTokenForAuthority:(NSString *)authority
                          resource:(NSString *)resource
                          clientId:(NSString *)clientId
                       certificate:(NSData *)certificateData
               certificatePassword:(NSString *)password
                 completionHandler:(void (^)(NSString *accessToken, NSError *error))completionHandler;

@end
