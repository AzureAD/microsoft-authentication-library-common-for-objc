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
#import "ui_tests_lib/MSIDClientCredentialHelper.h"
#import "ui_tests_lib/lab_api/MSIDAutomationOperationAPIRequestHandler.h"
#import "ui_tests_lib/lab_api/MSIDTestAutomationAccountConfigurationRequest.h"

@interface MSIDAutomationOperationAPIRequestHandler (TestSeams)
- (NSURLSessionConfiguration *)discoverySessionConfiguration;
- (Class)discoveryCredentialHelper;
@end

@interface MSIDDiscoverySessionDelegate : NSObject <NSURLSessionTaskDelegate>
@end

static NSString * const MSIDFixtureClient = @"00000000-0000-0000-0000-000000000001";
static NSString * const MSIDFixtureResource = @"api://00000000-0000-0000-0000-000000000002";
static NSString * const MSIDFixtureStarted = @"MSIDFixtureStarted";
static NSString * const MSIDFixtureStopped = @"MSIDFixtureStopped";

@interface MSIDFixtureInvalidation : NSObject <NSURLSessionDelegate>
@property (nonatomic) XCTestExpectation *invalidated;
@end

@implementation MSIDFixtureInvalidation
- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)error
{
    XCTAssertNil(error);
    [self.invalidated fulfill];
}
@end

static MSIDFixtureInvalidation *MSIDTokenSessionObserver;

static BOOL MSIDUseUnsignedFixture(void)
{
    return [NSProcessInfo.processInfo.environment[@"MSID_DISCOVERY_UNSIGNED_FIXTURE"] isEqual:@"1"];
}

@interface MSIDUnsignedFixtureCredentialHelper : MSIDClientCredentialHelper
@end

@implementation MSIDUnsignedFixtureCredentialHelper
+ (NSString *)clientCertificateAssertionForAudience:(NSString *)audience clientId:(NSString *)clientID
                                    certificateData:(NSData *)certificate password:(NSString *)password isolatedDiscovery:(BOOL)isolatedDiscovery
{
    return isolatedDiscovery && [certificate isEqual:[@"fixture" dataUsingEncoding:NSUTF8StringEncoding]] ? @"unsigned-fixture" : nil;
}
@end

static NSDictionary *MSIDFixtureProjection(NSString *authority, NSString *operation)
{
    return @{@"operation_api_authority":authority, @"operation_api_path":operation,
             @"operation_api_resource":MSIDFixtureResource, @"operation_api_client_id":MSIDFixtureClient};
}

static NSDictionary *MSIDFixtureClaims(NSString *assertion)
{
    NSArray *parts = [assertion componentsSeparatedByString:@"."];
    if (parts.count != 3 || ![parts[2] length])
    {
        return nil;
    }
    NSString *base64 = [[parts[1] stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                        stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    base64 = [base64 stringByPaddingToLength:(base64.length + 3) / 4 * 4 withString:@"=" startingAtIndex:0];
    NSData *payload = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
    return payload ? [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil] : nil;
}

@interface MSIDFixtureURLProtocol : NSURLProtocol
@end

@implementation MSIDFixtureURLProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request
{
    return YES;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request
{
    return request;
}

- (void)stopLoading
{
    if ([self.request.URL.path hasPrefix:@"/hold/"])
    {
        [NSNotificationCenter.defaultCenter postNotificationName:MSIDFixtureStopped object:nil];
    }
}

- (void)startLoading
{
    NSURL *url = self.request.URL;
    NSInteger status = 400;
    NSString *body = @"fixture-response-detail";
    if ([url.host isEqual:@"token-session.invalid"] && [self.request.HTTPMethod isEqual:@"POST"])
    {
        status = 200;
        body = @"{\"access_token\":\"noncredential\",\"token_type\":\"Bearer\",\"expires_in\":\"3600\"}";
    }
    else if ([self.request.HTTPMethod isEqual:@"POST"] && [@[@"authority.example", @"authority.invalid"] containsObject:url.host])
    {
        NSData *data = self.request.HTTPBody;
        NSInputStream *stream = self.request.HTTPBodyStream;
        if (!data && stream)
        {
            NSMutableData *read = [NSMutableData new];
            uint8_t bytes[2048];
            NSInteger count;
            [stream open];
            while ((count = [stream read:bytes maxLength:sizeof(bytes)]) > 0)
            {
                [read appendBytes:bytes length:(NSUInteger)count];
            }
            [stream close];
            data = read;
        }
        NSURLComponents *form = [NSURLComponents new];
        form.percentEncodedQuery = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSMutableDictionary *parameters = [NSMutableDictionary new];
        for (NSURLQueryItem *item in form.queryItems)
        {
            parameters[item.name] = item.value;
        }
        NSDictionary *claims = MSIDFixtureClaims(parameters[@"client_assertion"]);
        BOOL valid = !url.query && [url.path hasSuffix:@"/oauth2/token"] &&
            ![self.request valueForHTTPHeaderField:@"Authorization"] && parameters.count == 5 &&
            [parameters[@"grant_type"] isEqual:@"client_credentials"] && [parameters[@"resource"] isEqual:MSIDFixtureResource] &&
            [parameters[@"client_assertion_type"] isEqual:@"urn:ietf:params:oauth:client-assertion-type:jwt-bearer"] &&
            [parameters[@"client_id"] isEqual:MSIDFixtureClient] &&
            (MSIDUseUnsignedFixture() ? [parameters[@"client_assertion"] isEqual:@"unsigned-fixture"] :
             ([claims[@"iss"] isEqual:MSIDFixtureClient] && [claims[@"aud"] isEqual:url.absoluteString]));
        XCTAssertTrue(valid, @"Unexpected authority request shape");
        if ([url.path hasPrefix:@"/hold/"])
        {
            [NSNotificationCenter.defaultCenter postNotificationName:MSIDFixtureStarted object:nil];
            return;
        }
        status = valid ? 200 : 400;
        body = [url.path hasPrefix:@"/reject/"] ? @"{\"error\":\"fixture-response-detail\",\"access_token\":\"unused\",\"token_type\":\"Bearer\"}"
            : @"{\"access_token\":\"noncredential\",\"token_type\":\"Bearer\"}";
    }
    else if ([self.request.HTTPMethod isEqual:@"GET"] && [@[@"operation.example", @"operation.invalid"] containsObject:url.host])
    {
        NSSet *expected = [NSSet setWithArray:@[@"mfa=none", @"usertype=cloud", @"protectionpolicy=none", @"azureenvironment=azurecloud"]];
        XCTAssertTrue([url.lastPathComponent isEqual:@"User"] && !self.request.HTTPBody && !self.request.HTTPBodyStream &&
                      [[NSSet setWithArray:[url.query componentsSeparatedByString:@"&"]] isEqualToSet:expected] &&
                      [[self.request valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer noncredential"]);
        if ([url.path isEqual:@"/hold/User"])
        {
            [NSNotificationCenter.defaultCenter postNotificationName:MSIDFixtureStarted object:nil];
            return;
        }
        XCTAssertFalse([url.path hasPrefix:@"/never-query/"]);
        status = [url.path hasPrefix:@"/reject/"] ? 403 : 200;
        if (status == 200 && ![url.path hasPrefix:@"/malformed/"])
        {
            body = [url.path hasPrefix:@"/matched/"] ? @"[{\"fixture\":true}]" : @"[]";
        }
    }
    else
    {
        XCTFail(@"Unexpected credential destination or method");
    }
    if ([url.path hasPrefix:@"/wrong-response/"])
    {
        url = [NSURL URLWithString:@"https://other.example/"];
    }
    NSString *scenario = self.request.URL.pathComponents[1];
    NSDictionary *transportCodes = @{@"timeout":@(NSURLErrorTimedOut), @"dns":@(NSURLErrorCannotFindHost),
        @"connect":@(NSURLErrorCannotConnectToHost), @"offline":@(NSURLErrorNotConnectedToInternet),
        @"lost":@(NSURLErrorNetworkConnectionLost), @"tls":@(NSURLErrorServerCertificateUntrusted),
        @"cancelled":@(NSURLErrorCancelled), @"unknown-code":@403, @"unknown-domain":@(NSURLErrorTimedOut)};
    if (transportCodes[scenario])
    {
        NSString *domain = [scenario isEqual:@"unknown-domain"] ? @"fixture-response-detail" : NSURLErrorDomain;
        NSError *privateError = [NSError errorWithDomain:@"fixture-response-detail" code:200 userInfo:nil];
        NSError *error = [NSError errorWithDomain:domain code:[transportCodes[scenario] integerValue]
            userInfo:@{NSLocalizedDescriptionKey:@"fixture-response-detail", NSURLErrorFailingURLErrorKey:url, NSUnderlyingErrorKey:privateError}];
        [self.client URLProtocol:self didFailWithError:error];
        return;
    }
    if ([scenario hasPrefix:@"http-"])
    {
        status = [[scenario substringFromIndex:5] integerValue];
    }
    if ([scenario isEqual:@"no-body"])
    {
        body = @"";
    }
    NSURLResponse *reply = [scenario isEqual:@"non-http"] ?
        [[NSURLResponse alloc] initWithURL:url MIMEType:nil expectedContentLength:0 textEncodingName:nil] :
        [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{@"X-Fixture":@"fixture-response-detail"}];
    [self.client URLProtocol:self didReceiveResponse:reply cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

@interface MSIDFixtureTokenHelper : MSIDClientCredentialHelper
@end

@implementation MSIDFixtureTokenHelper
+ (NSURLSession *)tokenSessionWithConfiguration:(NSURLSessionConfiguration *)config
{
    XCTAssertNil(config.URLCache);
    XCTAssertNil(config.HTTPCookieStorage);
    XCTAssertNil(config.URLCredentialStorage);
    XCTAssertFalse(config.HTTPShouldSetCookies);
    XCTAssertEqual(config.requestCachePolicy, NSURLRequestReloadIgnoringLocalCacheData);
    config.protocolClasses = @[MSIDFixtureURLProtocol.class];
    return [NSURLSession sessionWithConfiguration:config delegate:MSIDTokenSessionObserver delegateQueue:nil];
}
@end

@interface MSIDFixtureOperation : MSIDAutomationOperationAPIRequestHandler
@end

@implementation MSIDFixtureOperation
- (Class)discoveryCredentialHelper
{
    return MSIDUseUnsignedFixture() ? MSIDUnsignedFixtureCredentialHelper.class : [super discoveryCredentialHelper];
}

- (NSURLSessionConfiguration *)discoverySessionConfiguration
{
    NSURLSessionConfiguration *config = [super discoverySessionConfiguration];
    config.protocolClasses = @[MSIDFixtureURLProtocol.class];
    return config;
}
@end

@interface MSIDFixtureQuery : MSIDTestAutomationAccountConfigurationRequest <MSIDAutomationOperationAPIResponseHandler>
@property (nonatomic) NSUInteger requests;
@property (nonatomic) NSUInteger decodes;
@property (nonatomic) NSURL *substitution;
@property (nonatomic) BOOL returnsRows;
@end

@implementation MSIDFixtureQuery
- (NSURL *)requestURLWithAPIPath:(NSString *)path
{
    self.requests++;
    return self.substitution ?: [super requestURLWithAPIPath:path];
}

- (id)responseFromData:(NSData *)data error:(NSError *__autoreleasing *)error
{
    self.decodes++;
    if (self.returnsRows)
    {
        return @[@"fixture"];
    }
    if ([data isEqual:[@"[]" dataUsingEncoding:NSUTF8StringEncoding]])
    {
        return @NO;
    }
    if ([data isEqual:[@"[{\"fixture\":true}]" dataUsingEncoding:NSUTF8StringEncoding]])
    {
        return @YES;
    }
    return nil;
}
@end

@interface MSIDIsolatedDiscoveryTests : XCTestCase <NSURLAuthenticationChallengeSender>
@end

@implementation MSIDIsolatedDiscoveryTests
- (NSString *)encodedFixtureCertificate
{
    if (MSIDUseUnsignedFixture())
    {
        return [[@"fixture" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    }
    NSURL *fixture = [[NSBundle bundleForClass:self.class] URLForResource:@"fixture" withExtension:@"p12"];
    NSData *data = [NSData dataWithContentsOfURL:fixture];
    XCTAssertTrue(data.length > 0);
    return [data base64EncodedStringWithOptions:0];
}

- (MSIDFixtureOperation *)operationWithProjection:(NSDictionary *)projection
{
    return [[MSIDFixtureOperation alloc] initWithAPIPath:projection[@"operation_api_path"]
        encodedCertificate:[self encodedFixtureCertificate] certificatePassword:@""
        operationAPIConfiguration:projection functionAppAPIConfiguration:nil];
}

- (void)useCredential:(NSURLCredential *)credential forAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
    XCTFail(@"Unexpected credential handoff");
}
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
    XCTFail(@"Expected a delegate completion instead");
}
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
    XCTFail(@"Expected a delegate completion instead");
}

- (void)testQuery_whenEitherLegIsRejected_shouldReturnOnlyFailureAtTheAttemptedStage
{
    for (NSString *scenario in @[@"token", @"operation", @"empty", @"matched", @"malformed", @"rows", @"authorityResponse", @"operationResponse", @"fixture"])
    {
        BOOL tokenRejected = [scenario isEqual:@"token"] || [scenario isEqual:@"authorityResponse"];
        BOOL matched = [scenario isEqual:@"matched"];
        BOOL fixture = [scenario isEqual:@"fixture"];
        BOOL success = matched || [scenario isEqual:@"empty"] || fixture;
        BOOL decoded = success || [scenario isEqual:@"malformed"] || [scenario isEqual:@"rows"];
        NSDictionary *paths = @{@"operation":@"reject", @"authorityResponse":@"never-query", @"token":@"never-query",
                                @"operationResponse":@"wrong-response"};
        NSString *api = fixture ? @"https://operation.invalid" :
            [@"https://operation.example/" stringByAppendingString:paths[scenario] ?: scenario];
        NSString *authorityPath = [scenario isEqual:@"authorityResponse"] ? @"wrong-response" : @"reject";
        NSString *authority = fixture ? @"https://authority.invalid" :
            [@"https://authority.example/" stringByAppendingString:tokenRejected ? authorityPath : @"tenant"];
        MSIDFixtureOperation *operation = [self operationWithProjection:MSIDFixtureProjection(authority, api)];
        MSIDFixtureQuery *query = [MSIDFixtureQuery new];
        query.returnsRows = [scenario isEqual:@"rows"];
        XCTestExpectation *done = [self expectationWithDescription:@"fixed outcome"];
        done.assertForOverFulfill = YES;
        dispatch_block_t stop = [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
        {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertTrue(success ? marker == (matched ? (__bridge id)kCFBooleanTrue : (__bridge id)kCFBooleanFalse) && !error : !marker && error);
            XCTAssertEqual(error.userInfo.count, 0u);
            if (!success)
            {
                XCTAssertEqualObjects(error.domain, MSIDAutomationDiscoveryErrorDomain);
                NSDictionary *failures = @{@"operation":@403, @"operationResponse":@(MSIDAutomationDiscoveryErrorResponseURLMismatch),
                                           @"authorityResponse":@(MSIDAutomationDiscoveryErrorResponseURLMismatch)};
                XCTAssertEqual(error.code, [failures[scenario] ?: @(MSIDAutomationDiscoveryErrorInvalidResponseShape) integerValue]);
            }
            [done fulfill];
        }];
        XCTAssertNotNil(stop);
        [self waitForExpectations:@[done] timeout:10];
        if (stop)
        {
            stop();
        }
        XCTAssertEqual(query.requests, tokenRejected ? 0u : 1u);
        XCTAssertEqual(query.decodes, decoded ? 1u : 0u);
    }
}

- (void)testDiagnostics_onEitherLegReturnOnlyAllowlistedCodes
{
    NSDictionary *expected = @{@"timeout":@(MSIDAutomationDiscoveryErrorTimedOut), @"dns":@(MSIDAutomationDiscoveryErrorDNS),
        @"connect":@(MSIDAutomationDiscoveryErrorCannotConnect), @"offline":@(MSIDAutomationDiscoveryErrorOffline),
        @"lost":@(MSIDAutomationDiscoveryErrorConnectionLost), @"tls":@(MSIDAutomationDiscoveryErrorTLS),
        @"cancelled":@(MSIDAutomationDiscoveryErrorCancelled), @"unknown-code":@(MSIDAutomationDiscoveryErrorUnverified),
        @"unknown-domain":@(MSIDAutomationDiscoveryErrorUnverified), @"non-http":@(MSIDAutomationDiscoveryErrorUnverified),
        @"no-body":@(MSIDAutomationDiscoveryErrorEmptyBody), @"http-99":@(MSIDAutomationDiscoveryErrorUnverified),
        @"http-100":@100, @"http-201":@201, @"http-302":@302,
        @"http-401":@401, @"http-599":@599, @"http-600":@(MSIDAutomationDiscoveryErrorUnverified)};
    for (NSString *scenario in expected)
    {
        for (NSNumber *atAuthority in @[@YES, @NO])
        {
            NSString *authority = [@"https://authority.invalid/" stringByAppendingString:atAuthority.boolValue ? scenario : @"tenant"];
            NSString *api = [@"https://operation.invalid/" stringByAppendingString:atAuthority.boolValue ? @"never-query" : scenario];
            MSIDFixtureOperation *operation = [self operationWithProjection:MSIDFixtureProjection(authority, api)];
            MSIDFixtureQuery *query = [MSIDFixtureQuery new];
            XCTestExpectation *done = [self expectationWithDescription:scenario];
            done.assertForOverFulfill = YES;
            [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
            {
                XCTAssertNil(marker);
                XCTAssertEqualObjects(error.domain, MSIDAutomationDiscoveryErrorDomain);
                XCTAssertEqual(error.code, [expected[scenario] integerValue], @"%@", scenario);
                XCTAssertEqual(error.userInfo.count, 0u);
                [done fulfill];
            }];
            [self waitForExpectations:@[done] timeout:10];
            XCTAssertEqual(query.requests, atAuthority.boolValue ? 0u : 1u);
            XCTAssertEqual(query.decodes, 0u);
        }
    }
}

- (void)testSession_whenCreatedForDiscovery_shouldHaveNoSharedStores
{
    NSURLSessionConfiguration *config = [[MSIDAutomationOperationAPIRequestHandler new] discoverySessionConfiguration];
    XCTAssertNil(config.URLCache);
    XCTAssertNil(config.HTTPCookieStorage);
    XCTAssertNil(config.URLCredentialStorage);
    XCTAssertFalse(config.HTTPShouldSetCookies);
    XCTAssertEqual(config.requestCachePolicy, NSURLRequestReloadIgnoringLocalCacheData);
}

- (void)testOrdinaryTokenRequest_finishesOwnedSessionOnSuccessAndTransportError
{
    for (NSString *scenario in @[@"success", @"timeout"])
    {
        BOOL success = [scenario isEqual:@"success"];
        XCTestExpectation *done = [self expectationWithDescription:@"ordinary token response"];
        MSIDTokenSessionObserver = [MSIDFixtureInvalidation new];
        MSIDTokenSessionObserver.invalidated = [self expectationWithDescription:@"owned session invalidated"];
        NSString *authority = [@"https://token-session.invalid/" stringByAppendingString:scenario];
        [MSIDFixtureTokenHelper getAccessTokenForAuthority:authority resource:MSIDFixtureResource clientId:MSIDFixtureClient
                                         clientCredential:@"fixture-only" completionHandler:^(NSString *token, NSError *error)
        {
            XCTAssertTrue(success ? [token isEqual:@"noncredential"] && !error : !token && error.code == NSURLErrorTimedOut);
            [done fulfill];
        }];
        [self waitForExpectations:@[done, MSIDTokenSessionObserver.invalidated] timeout:5];
        MSIDTokenSessionObserver = nil;
    }
}

- (void)testQuery_whenOnlyOneOriginIsAFixture_shouldRejectBeforeTokenOrAccountRequest
{
    for (NSNumber *badAuthority in @[@YES, @NO])
    {
        NSString *api = badAuthority.boolValue ? @"https://operation.invalid" : @"https://operation.example";
        NSString *authority = badAuthority.boolValue ? @"https://authority.example" : @"https://authority.invalid";
        NSDictionary *projection = MSIDFixtureProjection(authority, api);
        XCTAssertFalse([MSIDFixtureOperation permitsIsolatedDiscoveryConfiguration:projection]);
        MSIDFixtureOperation *operation = [self operationWithProjection:projection];
        MSIDFixtureQuery *query = [MSIDFixtureQuery new];
        __block NSUInteger replies = 0;
        dispatch_block_t stop = [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
        {
            replies++;
            XCTAssertNil(marker);
            XCTAssertNotNil(error);
            XCTAssertEqual(error.userInfo.count, 0u);
        }];
        XCTAssertNil(stop);
        XCTAssertEqual(replies, 1u);
        XCTAssertEqual(query.requests, 0u);
    }
}

- (void)testRequestURL_whenBaseHasAPathAndPort_shouldRetainTheHTTPSOriginAndQuery
{
    MSIDTestAutomationAccountConfigurationRequest *request = [MSIDTestAutomationAccountConfigurationRequest new];
    NSURL *url = [request msidDiscoveryURLWithAPIPath:@"https://operation.invalid:7443/fixture"];
    XCTAssertEqualObjects(url.scheme, @"https");
    XCTAssertEqualObjects(url.host, @"operation.invalid");
    XCTAssertEqualObjects(url.port, @7443);
    XCTAssertEqualObjects(url.path, @"/fixture/User");
    XCTAssertTrue(url.query.length > 0);
}

- (void)testPolicy_rejectsAmbiguousEndpointsMissingFieldsAndNonOperationInputs
{
    NSDictionary *valid = MSIDFixtureProjection(@"https://authority.example/tenant", @"https://operation.example:7443/api/");
    XCTAssertTrue([MSIDFixtureOperation permitsIsolatedDiscoveryConfiguration:valid]);
    NSArray *invalid = @[@"http://wrong.example", @"https://user@wrong.example", @"https://wrong.example/a?b",
                         @"https://wrong.example/#fragment", @"https://wrong.example/a/../b", @"https://wrong.example/%2Fpath",
                         @"https://wrong.example:65536", @"https://wrong.example\\@other.example", NSNull.null];
    for (NSString *key in @[@"operation_api_path", @"operation_api_authority"])
    {
        for (id value in invalid)
        {
            NSMutableDictionary *bad = [valid mutableCopy];
            bad[key] = value;
            XCTAssertFalse([MSIDFixtureOperation permitsIsolatedDiscoveryConfiguration:bad]);
        }
    }
    for (NSDictionary *override in @[@{@"operation_api_authority":@"https://operation.example/tenant"},
                                     @{@"operation_api_client_id":@"not-a-client-id"}, @{@"operation_api_resource":@"file:///tmp"},
                                     @{@"operation_api_client_secret":@"fixture-only"}])
    {
        NSMutableDictionary *bad = [valid mutableCopy];
        [bad addEntriesFromDictionary:override];
        XCTAssertFalse([MSIDFixtureOperation permitsIsolatedDiscoveryConfiguration:bad]);
    }
    XCTAssertFalse([MSIDFixtureOperation permitsIsolatedDiscoveryConfiguration:@{}]);
}

- (void)testBinding_usesImmutablePolicyAndRejectsAnAlteredUserDestination
{
    NSMutableString *apiPath = [@"https://operation.example/matched" mutableCopy];
    NSMutableDictionary *projection = [MSIDFixtureProjection(@"https://authority.example/tenant", apiPath) mutableCopy];
    MSIDFixtureOperation *operation = [self operationWithProjection:projection];
    [apiPath setString:@"https://other.example"];
    projection[@"operation_api_authority"] = @"https://other.example";
    for (NSString *replacement in @[@"", @"https://other.example/User", @"https://operation.example:444/matched/User",
                                   @"/matched/User?mfa=other", @"/other/User"])
    {
        MSIDFixtureQuery *query = [MSIDFixtureQuery new];
        BOOL valid = !replacement.length;
        query.substitution = valid ? nil : [NSURL URLWithString:replacement];
        XCTestExpectation *done = [self expectationWithDescription:@"checked destination"];
        [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
        {
            XCTAssertTrue(valid ? marker == (__bridge id)kCFBooleanTrue && !error : !marker && error);
            if (!valid)
            {
                XCTAssertEqual(error.code, MSIDAutomationDiscoveryErrorRequestValidation);
                XCTAssertEqual(error.userInfo.count, 0u);
            }
            [done fulfill];
        }];
        [self waitForExpectations:@[done] timeout:10];
        XCTAssertEqual(query.requests, 1u);
        XCTAssertEqual(query.decodes, valid ? 1u : 0u);
    }
}

- (void)testTransport_rejectsMismatchedPathFunctionAppAndInvalidCertificate
{
    NSDictionary *projection = MSIDFixtureProjection(@"https://authority.example", @"https://operation.example");
    for (NSString *scenario in @[@"path", @"function", @"certificate"])
    {
        NSString *base = [scenario isEqual:@"path"] ? @"https://other.example" : projection[@"operation_api_path"];
        NSString *certificate = [scenario isEqual:@"certificate"] ? @"AA==" : [self encodedFixtureCertificate];
        MSIDFixtureOperation *operation = [[MSIDFixtureOperation alloc] initWithAPIPath:base encodedCertificate:certificate
            certificatePassword:@"" operationAPIConfiguration:projection functionAppAPIConfiguration:[scenario isEqual:@"function"] ? @{} : nil];
        MSIDFixtureQuery *query = [MSIDFixtureQuery new];
        __block NSUInteger replies = 0;
        dispatch_block_t cancel = [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
        {
            replies++;
            XCTAssertNil(marker);
            XCTAssertEqual(error.code, [scenario isEqual:@"certificate"] ? MSIDAutomationDiscoveryErrorUnverified : MSIDAutomationDiscoveryErrorRequestValidation);
            XCTAssertEqual(error.userInfo.count, 0u);
        }];
        XCTAssertNil(cancel);
        XCTAssertEqual(replies, 1u);
        XCTAssertEqual(query.requests, 0u);
    }
}

- (void)testCancel_duringEitherLegStopsLoadingWithoutDecodingOrCompletingTwice
{
    for (NSNumber *duringAuthority in @[@YES, @NO])
    {
        NSString *authority = duringAuthority.boolValue ? @"https://authority.example/hold" : @"https://authority.example";
        NSString *path = duringAuthority.boolValue ? @"https://operation.example/never-query" : @"https://operation.example/hold";
        MSIDFixtureOperation *operation = [self operationWithProjection:MSIDFixtureProjection(authority, path)];
        MSIDFixtureQuery *query = [MSIDFixtureQuery new];
        XCTestExpectation *started = [self expectationForNotification:MSIDFixtureStarted object:nil handler:nil];
        XCTestExpectation *stopped = [self expectationForNotification:MSIDFixtureStopped object:nil handler:nil];
        XCTestExpectation *done = [self expectationWithDescription:@"sanitized cancellation"];
        done.assertForOverFulfill = YES;
        dispatch_block_t cancel = [operation executeIsolatedDiscoveryRequest:query responseHandler:query completionHandler:^(id marker, NSError *error)
        {
            XCTAssertNil(marker);
            XCTAssertEqual(error.code, MSIDAutomationDiscoveryErrorCancelled);
            XCTAssertEqual(error.userInfo.count, 0u);
            [done fulfill];
        }];
        XCTAssertNotNil(cancel);
        [self waitForExpectations:@[started] timeout:10];
        if (cancel)
        {
            cancel();
            cancel();
        }
        [self waitForExpectations:@[done, stopped] timeout:10];
        XCTAssertEqual(query.requests, duringAuthority.boolValue ? 0u : 1u);
        XCTAssertEqual(query.decodes, 0u);
    }
}

- (void)testSessionDelegate_whenChallengedOrRedirected_shouldNeverProvideCredentialsOrFollow
{
    MSIDDiscoverySessionDelegate *delegate = [MSIDDiscoverySessionDelegate new];
    NSURLRequest *redirect = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://redirect.invalid"]];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    NSURLSessionTask *task = [session dataTaskWithRequest:redirect];
    NSHTTPURLResponse *http = [[NSHTTPURLResponse alloc] initWithURL:redirect.URL statusCode:302 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    __block NSUInteger decisions = 0;
    [delegate URLSession:session task:task willPerformHTTPRedirection:http newRequest:redirect completionHandler:^(NSURLRequest *next)
    {
        decisions++;
        XCTAssertNil(next);
    }];
    for (NSString *method in @[NSURLAuthenticationMethodServerTrust, NSURLAuthenticationMethodClientCertificate,
                               NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodNegotiate])
    {
        NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] initWithHost:@"fixture.invalid" port:443
            protocol:@"https" realm:nil authenticationMethod:method];
        NSURLAuthenticationChallenge *challenge = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:nil
            previousFailureCount:0 failureResponse:nil error:nil sender:self];
        [delegate URLSession:session task:task didReceiveChallenge:challenge completionHandler:^(NSURLSessionAuthChallengeDisposition decision, NSURLCredential *credential)
        {
            decisions++;
            XCTAssertNil(credential);
            XCTAssertEqual(decision, [method isEqual:NSURLAuthenticationMethodServerTrust] ?
                NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeCancelAuthenticationChallenge);
        }];
    }
    [session invalidateAndCancel];
    XCTAssertEqual(decisions, 5u);
}
@end
