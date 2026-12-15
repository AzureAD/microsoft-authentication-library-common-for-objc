// Copyright (c) Microsoft Corporation.
// All rights reserved.
//
// This code is licensed under the MIT License.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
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

#import <XCTest/XCTest.h>
#import "automation/ui_tests_lib/MSIDClientCredentialHelper.h"
#import "MSIDDIContainer.h"
#import "MSIDTestURLSession.h"
#import "MSIDTestURLResponse.h"
#import "MSIDLegacyTokenCacheKey.h"
#import "MSIDError.h"

@interface MSIDClientCredentialHelper (Tests)
+ (NSMutableDictionary *)accessTokenCache;
@end

@interface MSIDClientCredentialHelperTests : XCTestCase
@property (nonatomic) MSIDLegacyTokenCacheKey *cacheKey;
@end

@implementation MSIDClientCredentialHelperTests

- (void)setUp
{
    [super setUp];
    [MSIDTestURLSession clearResponses];
    self.cacheKey = [[MSIDLegacyTokenCacheKey alloc] initWithAuthority:[NSURL URLWithString:@"https://login.microsoftonline.com/common"]
                                                              clientId:@"unit-test-client-id"
                                                              resource:@"https://resource.invalid"
                                                          legacyUserId:@"unit-test-client-id"];
    [MSIDClientCredentialHelper.accessTokenCache removeObjectForKey:self.cacheKey];
    NSURLSession *session = [MSIDTestURLSession createMockSession];
    [MSIDDIContainer.sharedInstance registerClass:NSURLSession.class
                                         lifetime:MSIDDIContainerLifetimeSingleton
                                          factory:^id
    {
        return session;
    }];
}

- (void)tearDown
{
    [MSIDClientCredentialHelper.accessTokenCache removeObjectForKey:self.cacheKey];
    [MSIDTestURLSession clearResponses];
    [MSIDDIContainer.sharedInstance reset];
    [super tearDown];
}

- (void)testGetAccessToken_whenIssuerRejectsClient_shouldCompleteOnceWithIssuerError
{
    __auto_type response = [MSIDTestURLResponse requestURLString:@"https://login.microsoftonline.com/common/oauth2/token"
                                                 requestHeaders:@{@"Content-Type": @"application/x-www-form-urlencoded"}
                                              requestParamsBody:@{@"client_id": @"unit-test-client-id",
                                                                  @"grant_type": @"client_credentials",
                                                                  @"client_secret": @"unit-test-credential",
                                                                  @"resource": @"https://resource.invalid"}
                                              responseURLString:@"https://login.microsoftonline.com/common/oauth2/token"
                                                   responseCode:400
                                               httpHeaderFields:@{@"Content-Type": @"application/json"}
                                               dictionaryAsJSON:@{@"error": @"invalid_client",
                                                                  @"error_description": @"Synthetic client rejection."}];
    [MSIDTestURLSession addResponse:response];
    __block NSUInteger completionCount = 0;
    __block NSString *returnedToken = nil;
    __block NSError *returnedError = nil;

    [MSIDClientCredentialHelper getAccessTokenForAuthority:@"https://login.microsoftonline.com/common"
                                                resource:@"https://resource.invalid"
                                                clientId:@"unit-test-client-id"
                                        clientCredential:@"unit-test-credential"
                                       completionHandler:^(NSString *accessToken, NSError *error)
    {
        completionCount++;
        returnedToken = accessToken;
        returnedError = error;
    }];

    XCTAssertEqual(completionCount, 1u);
    XCTAssertNil(returnedToken);
    XCTAssertNotNil(returnedError);
    XCTAssertEqualObjects(returnedError.userInfo[MSIDOAuthErrorKey], @"invalid_client");
    XCTAssertNil(MSIDClientCredentialHelper.accessTokenCache[self.cacheKey]);
    XCTAssertTrue(MSIDTestURLSession.noResponsesLeft);
}

- (void)testGetAccessToken_whenIssuerReturnsToken_shouldCompleteOnceAndReuseCachedToken
{
    __auto_type response = [MSIDTestURLResponse requestURLString:@"https://login.microsoftonline.com/common/oauth2/token"
                                                 requestHeaders:@{@"Content-Type": @"application/x-www-form-urlencoded"}
                                              requestParamsBody:@{@"client_id": @"unit-test-client-id",
                                                                  @"grant_type": @"client_credentials",
                                                                  @"client_secret": @"unit-test-credential",
                                                                  @"resource": @"https://resource.invalid"}
                                              responseURLString:@"https://login.microsoftonline.com/common/oauth2/token"
                                                   responseCode:200
                                               httpHeaderFields:@{@"Content-Type": @"application/json"}
                                               dictionaryAsJSON:@{@"access_token": @"unit-test-access-token",
                                                                  @"token_type": @"Bearer",
                                                                  @"expires_in": @"3600",
                                                                  @"resource": @"https://resource.invalid"}];
    [MSIDTestURLSession addResponse:response];
    __block NSUInteger completionCount = 0;
    void (^completion)(NSString *, NSError *) = ^(NSString *accessToken, NSError *error)
    {
        completionCount++;
        XCTAssertEqualObjects(accessToken, @"unit-test-access-token");
        XCTAssertNil(error);
    };

    [MSIDClientCredentialHelper getAccessTokenForAuthority:@"https://login.microsoftonline.com/common"
                                                resource:@"https://resource.invalid"
                                                clientId:@"unit-test-client-id"
                                        clientCredential:@"unit-test-credential"
                                       completionHandler:completion];

    XCTAssertEqual(completionCount, 1u);
    XCTAssertTrue(MSIDTestURLSession.noResponsesLeft);

    [MSIDClientCredentialHelper getAccessTokenForAuthority:@"https://login.microsoftonline.com/common"
                                                resource:@"https://resource.invalid"
                                                clientId:@"unit-test-client-id"
                                        clientCredential:@"unit-test-credential"
                                       completionHandler:completion];

    XCTAssertEqual(completionCount, 2u);
    XCTAssertTrue(MSIDTestURLSession.noResponsesLeft);
}

@end
