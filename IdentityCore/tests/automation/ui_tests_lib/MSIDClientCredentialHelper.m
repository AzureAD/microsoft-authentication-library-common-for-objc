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

#import "MSIDClientCredentialHelper.h"
#import "NSData+MSIDExtensions.h"
#import "MSIDJWTHelper.h"
#import "MSIDLegacyTokenCacheKey.h"
#import "MSIDAccessToken.h"
#import "MSIDAADV1TokenResponse.h"
#import "MSIDAADV1Oauth2Factory.h"
#import "NSDictionary+MSIDExtensions.h"
#import "MSIDAADAuthority.h"
#import "MSIDJwtAlgorithm.h"
#import "MSIDKeyOperationUtil.h"
#import <CommonCrypto/CommonDigest.h>

#if TARGET_OS_OSX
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

@implementation MSIDClientCredentialHelper

+ (NSMutableDictionary<MSIDLegacyTokenCacheKey *, MSIDAccessToken *> *)accessTokenCache
{
    static dispatch_once_t once;
    static NSMutableDictionary<MSIDLegacyTokenCacheKey *, MSIDAccessToken *> *accessTokenCache = nil;
    
    dispatch_once(&once, ^{
        accessTokenCache = [NSMutableDictionary dictionary];
    });
    
    return accessTokenCache;
}

+ (void)getAccessTokenForAuthority:(NSString *)authority
                          resource:(NSString *)resource
                          clientId:(NSString *)clientId
                  clientCredential:(NSString *)clientCredential
                 completionHandler:(void (^)(NSString *, NSError *))completionHandler
{
    // Validate required parameters
    if (!authority || !resource || !clientId || !clientCredential)
    {
        if (completionHandler)
        {
            NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Missing required parameters for client credential flow.", nil, nil, nil, nil, nil, YES);
            completionHandler(nil, error);
        }
        return;
    }
    
    MSIDLegacyTokenCacheKey *cacheKey = [[MSIDLegacyTokenCacheKey alloc] initWithAuthority:[NSURL URLWithString:authority]
                                                                                  clientId:clientId
                                                                                  resource:resource
                                                                              legacyUserId:clientId];
    
    MSIDAccessToken *accessToken = self.accessTokenCache[cacheKey];
    
    if (accessToken && !accessToken.isExpired)
    {
        if (completionHandler)
        {
            completionHandler(accessToken.accessToken, nil);
        }
        
        return;
    }
    
    NSDictionary *postParams = @{@"client_id": clientId,
                                 @"grant_type": @"client_credentials",
                                 @"client_secret": clientCredential,
                                 @"resource": resource,
                                 };
    
    [self getAccessTokenForAuthority:authority
                            resource:resource
                            clientId:clientId
                      postParameters:postParams
                   completionHandler:completionHandler];
}

+ (void)getAccessTokenForAuthority:(NSString *)authorityString
                          resource:(NSString *)resource
                          clientId:(NSString *)clientId
                       certificate:(NSData *)certificateData
               certificatePassword:(NSString *)password
                 completionHandler:(void (^)(NSString *accessToken, NSError *error))completionHandler
{
    // Validate required parameters (password can be empty for passwordless certs like LabAuth)
    if (!authorityString || !resource || !clientId || !certificateData)
    {
        if (completionHandler)
        {
            NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Missing required parameters for certificate-based client credential flow.", nil, nil, nil, nil, nil, YES);
            completionHandler(nil, error);
        }
        return;
    }
    
    // Default to empty string for passwordless certs
    if (!password) password = @"";
    
    MSIDLegacyTokenCacheKey *cacheKey = [[MSIDLegacyTokenCacheKey alloc] initWithAuthority:[NSURL URLWithString:authorityString]
                                                                                  clientId:clientId
                                                                                  resource:resource
                                                                              legacyUserId:clientId];
    
    MSIDAccessToken *accessToken = self.accessTokenCache[cacheKey];
    if (accessToken && !accessToken.isExpired)
    {
        if (completionHandler)
        {
            completionHandler(accessToken.accessToken, nil);
        }
        return;
    }
    
    NSString *tokenEndpoint = [NSString stringWithFormat:@"%@/oauth2/token", authorityString];
    NSDictionary *postParams = [self certificateParametersForAudience:tokenEndpoint resource:resource clientId:clientId
                                                           certificate:certificateData password:password memoryOnly:NO];
    
    if (!postParams)
    {
        if (completionHandler)
        {
            NSError *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Couldn't create assertion.", nil, nil, nil, nil, nil, YES);
            completionHandler(nil, error);
        }
        
        return;
    }
    
    [self getAccessTokenForAuthority:authorityString
                            resource:resource
                            clientId:clientId
                      postParameters:postParams
                   completionHandler:completionHandler];
}

+ (NSDictionary *)certificateParametersForAudience:(NSString *)audience
                                          resource:(NSString *)resource
                                          clientId:(NSString *)clientId
                                       certificate:(NSData *)certificate
                                          password:(NSString *)password
                                        memoryOnly:(BOOL)memoryOnly
{
    NSString *assertion = [self clientCertificateAssertionForAudience:audience clientId:clientId
                                                      certificateData:certificate password:password memoryOnly:memoryOnly];
    if (!assertion)
    {
        return nil;
    }
    return @{@"client_id":clientId, @"grant_type":@"client_credentials",
             @"client_assertion_type":@"urn:ietf:params:oauth:client-assertion-type:jwt-bearer",
             @"resource":resource, @"client_assertion":assertion};
}

#if TARGET_OS_OSX
+ (NSURLSessionConfiguration *)discoverySessionConfiguration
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

+ (NSURLSession *)discoverySessionWithConfiguration:(NSURLSessionConfiguration *)configuration
{
    return [NSURLSession sessionWithConfiguration:configuration delegate:[MSIDDiscoverySessionDelegate new] delegateQueue:NSOperationQueue.mainQueue];
}

+ (NSString *)discoveryBearerFromData:(NSData *)data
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

+ (NSURLRequest *)discoveryTokenRequestForEndpoint:(NSURL *)endpoint
                                          resource:(NSString *)resource
                                          clientId:(NSString *)clientId
                                       certificate:(NSData *)certificate
                               certificatePassword:(NSString *)password
{
    NSDictionary *parameters = [self certificateParametersForAudience:endpoint.absoluteString resource:resource clientId:clientId
                                                         certificate:certificate password:password memoryOnly:YES];
    return parameters ? [self tokenRequestForEndpoint:endpoint postParameters:parameters] : nil;
}
#endif

+ (NSURLRequest *)tokenRequestForEndpoint:(NSURL *)endpoint postParameters:(NSDictionary *)postParams
{
    NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:endpoint];
    [request setHTTPMethod:@"POST"];
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];

    NSData *requestBody = [[postParams msidWWWFormURLEncode] dataUsingEncoding:NSUTF8StringEncoding];
    [request setHTTPBody:requestBody];
    return request;
}

+ (void)getAccessTokenForAuthority:(NSString *)authorityString
                          resource:(NSString *)resource
                          clientId:(NSString *)clientId
                    postParameters:(NSDictionary *)postParams
                 completionHandler:(void (^)(NSString *accessToken, NSError *error))completionHandler
{
    NSString *tokenEndpoint = [NSString stringWithFormat:@"%@/oauth2/token", authorityString];
    NSURLRequest *request = [self tokenRequestForEndpoint:[NSURL URLWithString:tokenEndpoint] postParameters:postParams];
    
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration];
    
    [[session dataTaskWithRequest:request
                completionHandler:^(NSData * _Nullable data,
                                    __unused NSURLResponse * _Nullable response, NSError * _Nullable error)
      {
          if (error)
          {
              if (completionHandler)
              {
                  completionHandler(nil, error);
              }
              return;
          }
          
          NSDictionary *result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
          
          NSError *msidError = nil;
          MSIDAADV1TokenResponse *tokenResponse = [[MSIDAADV1TokenResponse alloc] initWithJSONDictionary:result error:&msidError];
          
          if (msidError)
          {
              if (completionHandler)
              {
                  completionHandler(nil, msidError);
              }
              
              return;
          }
          
          __auto_type authorityUrl = [[NSURL alloc] initWithString:authorityString];
          __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl rawTenant:nil context:nil error:nil];
          
          MSIDConfiguration *configuration = [[MSIDConfiguration alloc] initWithAuthority:authority
                                                                              redirectUri:nil
                                                                                 clientId:clientId
                                                                                   target:resource];
          
          MSIDAADV1Oauth2Factory *factory = [MSIDAADV1Oauth2Factory new];
          
          BOOL checkResult = [factory verifyResponse:tokenResponse context:nil error:&msidError];
          
          if (!checkResult)
          {
              if (completionHandler)
              {
                  completionHandler(nil, msidError);
              }
          }
          
          MSIDAccessToken *accessToken = [factory accessTokenFromResponse:tokenResponse configuration:configuration];
          
          MSIDLegacyTokenCacheKey *cacheKey = [[MSIDLegacyTokenCacheKey alloc] initWithAuthority:[NSURL URLWithString:authorityString]
                                                                                        clientId:clientId
                                                                                        resource:resource
                                                                                    legacyUserId:clientId];
          
          self.accessTokenCache[cacheKey] = accessToken;
          
          if (completionHandler)
          {
              completionHandler(accessToken.accessToken, nil);
          }
          
      }] resume];
    
}

+ (NSString *)clientCertificateAssertionForAudience:(NSString *)audience
                                           clientId:(NSString *)clientID
                                    certificateData:(NSData *)certificateData
                                           password:(NSString *)password
                                         memoryOnly:(BOOL)memoryOnly
{
    SecIdentityRef identity = [self createIdentityFromData:certificateData password:password memoryOnly:memoryOnly];
    
    if (!identity)
    {
        if (!memoryOnly)
        {
            NSLog(@"Couldn't load identity!");
        }
        return nil;
    }
    
    SecKeyRef privateKey = nil;
    OSStatus result = SecIdentityCopyPrivateKey(identity, &privateKey);
    
    if (result != errSecSuccess)
    {
        CFRelease(identity);
        if (!memoryOnly)
        {
            NSLog(@"Couldn't copy private key");
        }
        return nil;
    }
    
    SecCertificateRef certificate = nil;
    result = SecIdentityCopyCertificate(identity, &certificate);
    CFRelease(identity);
    
    if (result != errSecSuccess)
    {
        CFRelease(privateKey);
        if (!memoryOnly)
        {
            NSLog(@"Couldn't copy certificate");
        }
        return nil;
    }
    
    CFDataRef data = SecCertificateCopyData(certificate);
    
    if (!data)
    {
        CFRelease(privateKey);
        CFRelease(certificate);
        if (!memoryOnly)
        {
            NSLog(@"Couldn't copy certificate data");
        }
        return nil;
    }
    
    NSData *certData = CFBridgingRelease(data);
    
    NSString *thumbprint = [self sha1FromData:certData].msidBase64UrlEncodedString;
    CFRelease(certificate);
    NSError *algError;
    MSIDJwtAlgorithm alg = [[MSIDKeyOperationUtil sharedInstance] getJwtAlgorithmForKey:privateKey context:nil error:&algError];
    if ([NSString msidIsStringNilOrBlank:alg])
    {
        if (!memoryOnly)
        {
            NSLog(@"Signing algorithm not supported by key : %@", algError);
        }
        CFRelease(privateKey);
        return nil;
    }

    NSDictionary *header = @{@"alg" : alg,
                             @"typ" : @"JWT",
                             @"x5t" : thumbprint,
                             @"x5c" : [certData base64EncodedStringWithOptions:0]};
    
    NSNumber *expDate = @((long)[[NSDate dateWithTimeIntervalSinceNow:3600] timeIntervalSince1970]);
    NSNumber *notBeforeDate = @((long)[[NSDate date] timeIntervalSince1970]);
    NSDictionary *payload = @{@"aud" : audience,
                              @"exp": expDate,
                              @"iss": clientID,
                              @"jti": [[NSUUID UUID] UUIDString],
                              @"nbf": notBeforeDate,
                              @"sub": clientID
                              };
    
    NSString *assertion = [MSIDJWTHelper createSignedJWTforHeader:header payload:payload signingKey:privateKey];
    CFRelease(privateKey);
    if (memoryOnly && [assertion rangeOfString:@"\\A[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\z"
                                        options:NSRegularExpressionSearch].location == NSNotFound)
    {
        return nil;
    }
    
    return assertion;
}

+ (SecIdentityRef)createIdentityFromData:(NSData *)data password:(NSString *)password memoryOnly:(BOOL)memoryOnly
{
    CFArrayRef resultArray = nil;
    // Use empty string for passwordless certs (LabAuth from Key Vault has no password)
    NSString *effectivePassword = password ?: @"";
    NSMutableDictionary *options = [@{(id)kSecImportExportPassphrase : effectivePassword} mutableCopy];
    if (memoryOnly)
    {
#if TARGET_OS_OSX && __MAC_OS_X_VERSION_MAX_ALLOWED >= 150000
        if (@available(macOS 15.0, *))
        {
            options[(id)kSecImportToMemoryOnly] = @YES;
        }
        else
#endif
        {
            return nil;
        }
    }
    OSStatus result = SecPKCS12Import((CFDataRef)data, (CFDictionaryRef)options, &resultArray);
    
    if (result != errSecSuccess)
    {
        return nil;
    }
    
    NSArray *items = CFBridgingRelease(resultArray);
    
    if ([items count])
    {
        NSDictionary *dictionary = items[0];
        return (SecIdentityRef)CFBridgingRetain((dictionary[(id)kSecImportItemIdentity]));
    }
    
    return nil;
}

// Use of sha1 is permissible here since this is not part of production library and is only used for testing
// WARNING! Use of SHA-1 is not permitted in production code. Hash collisions are computationally feasible for these algorithms, which effectively "breaks" them.
+ (NSData *)sha1FromData:(NSData *)inputData
{
    unsigned char hash[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(inputData.bytes, (CC_LONG)inputData.length, hash);
    return [NSData dataWithBytes:hash length:CC_SHA1_DIGEST_LENGTH];
}

@end

