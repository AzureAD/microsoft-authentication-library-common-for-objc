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

#import <XCTest/XCTest.h>
#import "MSIDAuthority.h"
#import "MSIDTestURLResponse.h"
#import "MSIDTestURLSession.h"
#import "MSIDOpenIdProviderMetadata.h"
#import "MSIDDeviceId.h"
#import "MSIDAadAuthorityCache.h"
#import "MSIDAdfsAuthorityResolver.h"
#import "MSIDAADNetworkConfiguration.h"
#import "MSIDAADEndpointProvider.h"
#import "MSIDB2CAuthority.h"
#import "MSIDAADAuthority.h"
#import "MSIDADFSAuthority.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDAuthority+Internal.h"
#import "MSIDWorkplaceJoinConstants.h"
#import "MSIDAadAuthorityCacheRecord.h"
#import "MSIDAADAuthorityMetadataRequest.h"

@interface MSIDAuthorityIntegrationTests : XCTestCase

@end

@implementation MSIDAuthorityIntegrationTests

- (void)setUp
{
    [super setUp];
    MSIDAADNetworkConfiguration.defaultConfiguration.endpointProvider = [MSIDAADEndpointProvider new];
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:nil forKey:@"aadApiVersion"];
}

- (void)tearDown
{
    [super tearDown];

    [MSIDAuthority.openIdConfigurationCache removeAllObjects];
    [[MSIDAadAuthorityCache sharedInstance] removeAllObjects];
    [MSIDAdfsAuthorityResolver.cache removeAllObjects];

    [MSIDTestURLSession clearResponses];
}

#pragma mark - loadOpenIdConfigurationInfo

- (void)testLoadOpenIdConfigurationInfo_whenSent2Times_shouldUseCacheFor2ndRequest
{
    __auto_type openIdConfigurationUrl = [[NSURL alloc] initWithString:@"https://login.microsoftonline.com/common/v2.0/.well-known/openid-configuration"];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];

    __auto_type requestUrl = [@"https://example.com/common/.well-known/openid-configuration" msidUrl];

    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    __auto_type responseJson = @{
                                 @"authorization_endpoint" : @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
                                 @"token_endpoint" : @"https://login.microsoftonline.com/common/oauth2/v2.0/token",
                                 @"issuer" : @"https://login.microsoftonline.com/{tenantid}/v2.0"
                                 };
    [response setResponseJSON:responseJson];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:response];

    __auto_type authority = [self loadAuthorityWithOpenIdConfigurationEndpoint:openIdConfigurationUrl];

    // Cache is empty, 'loadOpenIdConfigurationInfo' should make network request and save result into the cache (no network error).
    XCTestExpectation *expectation = [self expectationWithDescription:@"GET OpenId Configuration Request"];

    [authority loadOpenIdMetadataWithContext:nil completionBlock:^(MSIDOpenIdProviderMetadata *metadata, NSError *error)
     {
         XCTAssertNil(error);
         XCTAssertNotNil(metadata);
         XCTAssertTrue([metadata isKindOfClass:MSIDOpenIdProviderMetadata.class]);
         XCTAssertEqualObjects(metadata.authorizationEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize");
         XCTAssertEqualObjects(metadata.tokenEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/token");
         XCTAssertEqualObjects(metadata.issuer.absoluteString, @"https://login.microsoftonline.com/common/v2.0");
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    // Send same request 2nd time. Now 'loadOpenIdConfigurationInfo' should not make network request, but take result from cache.
    expectation = [self expectationWithDescription:@"GET OpenId Configuration From Cache"];
    [authority loadOpenIdMetadataWithContext:nil completionBlock:^(MSIDOpenIdProviderMetadata *metadata, NSError *error)
     {
         XCTAssertNil(error);
         XCTAssertNotNil(metadata);
         XCTAssertTrue([metadata isKindOfClass:MSIDOpenIdProviderMetadata.class]);
         XCTAssertEqualObjects(metadata.authorizationEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize");
         XCTAssertEqualObjects(metadata.tokenEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/token");
         XCTAssertEqualObjects(metadata.issuer.absoluteString, @"https://login.microsoftonline.com/common/v2.0");
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testLoadOpenIdConfigurationInfo_whenSent2TimesAnd1stResponseWasWithError_shouldNotUseCacheFor2ndRequest
{
    __auto_type openIdConfigurationUrl = [[NSURL alloc] initWithString:@"https://login.microsoftonline.com/common/v2.0/.well-known/openid-configuration"];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://example.com/common/.well-known/openid-configuration" msidUrl];

    MSIDTestURLResponse *responseWithError = [MSIDTestURLResponse request:requestUrl
                                                         respondWithError:[NSError new]];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    responseWithError->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:responseWithError];

    __auto_type authority = [self loadAuthorityWithOpenIdConfigurationEndpoint:openIdConfigurationUrl];

    // 1st response with error.
    XCTestExpectation *expectation = [self expectationWithDescription:@"GET OpenId Configuration Request"];
    [authority loadOpenIdMetadataWithContext:nil completionBlock:^(MSIDOpenIdProviderMetadata *metadata, NSError *error)
     {
         XCTAssertNil(metadata);
         XCTAssertNotNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    __auto_type responseJson = @{
                                 @"authorization_endpoint" : @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
                                 @"token_endpoint" : @"https://login.microsoftonline.com/common/oauth2/v2.0/token",
                                 @"issuer" : @"https://login.microsoftonline.com/{tenantid}/v2.0"
                                 };
    [response setResponseJSON:responseJson];
    response->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:response];

    // 2nd response is valid and contains metadata.
    expectation = [self expectationWithDescription:@"GET OpenId Configuration From Cache"];
    [authority loadOpenIdMetadataWithContext:nil completionBlock:^(MSIDOpenIdProviderMetadata *metadata, NSError *error)
     {
         XCTAssertNil(error);
         XCTAssertNotNil(metadata);
         XCTAssertTrue([metadata isKindOfClass:MSIDOpenIdProviderMetadata.class]);
         XCTAssertEqualObjects(metadata.authorizationEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/authorize");
         XCTAssertEqualObjects(metadata.tokenEndpoint.absoluteString, @"https://login.microsoftonline.com/common/oauth2/v2.0/token");
         XCTAssertEqualObjects(metadata.issuer.absoluteString, @"https://login.microsoftonline.com/common/v2.0");
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

#pragma mark - discoverAuthority, B2C

- (void)testDiscoverAuthority_whenAuthorityIsB2CValidateYesAuthroityIsKnown_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.microsoftonline.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy/qwe" msidUrl];
    __auto_type authority = [[MSIDB2CAuthority alloc] initWithURL:authorityUrl context:nil error:nil];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover B2C Authority"];

    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testDiscoverAuthority_whenAuthorityIsB2CValidateYesAuthroityIsNotKnown_shouldReturnError
{
    __auto_type authorityUrl = [@"https://example.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy/policy/qwe" msidUrl];
    __auto_type authority = [[MSIDB2CAuthority alloc] initWithURL:authorityUrl context:nil error:nil];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover B2C Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testDiscoverAuthority_whenAuthorityIsB2CValidateNoAuthroityIsNotKnown_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://example.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy/qwe" msidUrl];
    __auto_type authority = [[MSIDB2CAuthority alloc] initWithURL:authorityUrl context:nil error:nil];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover B2C Authority"];
    [authority resolveAndValidate:NO userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://example.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy", authority.url.absoluteString);
         XCTAssertEqualObjects(@"https://example.com/tfp/8eaef023-2b34-4da1-9baa-8bc8c9d6a490/policy/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

#pragma mark - discoverAuthority, AAD

- (void)testDiscoverAuthority_whenDeveloperKnown_shouldNotPublishCrossHostAliases
{
    for (NSNumber *validate in @[@YES, @NO])
    {
        [[MSIDAadAuthorityCache sharedInstance] removeAllObjects];
        __auto_type authority = [@"https://custom.example/common" aadAuthority];
        authority.isDeveloperKnown = YES;
        [self addDiscoveryResponseForAuthority:authority source:@"custom.example" status:200 body:@{
            @"tenant_discovery_endpoint": @"https://custom.example/common/.well-known/openid-configuration",
            @"metadata": @[@{
                @"preferred_network": @"custom.example",
                @"preferred_cache": @"login.windows.net",
                @"aliases": @[@"custom.example", @"login.microsoftonline.com", @"other.example"]
            }]
        }];
        for (NSUInteger requestIndex = 0; requestIndex < 2; requestIndex++)
        {
            XCTestExpectation *expectation = [self expectationWithDescription:@"Resolve developer-known authority"];
            [authority resolveAndValidate:validate.boolValue userPrincipalName:nil context:nil completionBlock:^(NSURL *endpoint, BOOL validated, NSError *error)
            {
                XCTAssertNil(error);
                XCTAssertTrue(validated);
                XCTAssertEqualObjects(endpoint.host, @"custom.example");
                XCTAssertNil([[MSIDAadAuthorityCache sharedInstance] objectForKey:@"login.microsoftonline.com"]);
                XCTAssertNil([[MSIDAadAuthorityCache sharedInstance] objectForKey:@"other.example"]);
                XCTAssertEqualObjects([authority networkUrlWithContext:nil].host, @"custom.example");
                XCTAssertEqualObjects([[MSIDAadAuthorityCache sharedInstance] cacheEnvironmentForEnvironment:@"custom.example" context:nil], @"custom.example");
                [expectation fulfill];
            }];
            [self waitForExpectationsWithTimeout:1 handler:nil];
        }
        XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
    }
}

- (void)testDiscoverAuthority_whenLocalRecordExists_shouldStillValidateUnknownAuthorityWithMicrosoft
{
    __auto_type cache = [MSIDAadAuthorityCache sharedInstance];
    __auto_type localRecord = [MSIDAadAuthorityCacheRecord new];
    localRecord.validated = YES;
    localRecord.requiresDeveloperKnownAuthority = YES;
    localRecord.networkHost = @"custom.example";
    localRecord.cacheHost = @"custom.example";
    [cache setObject:localRecord forKey:@"custom.example"];
    __auto_type authority = [@"https://custom.example/common" aadAuthority];
    [self addDiscoveryResponseForAuthority:authority source:@"login.microsoftonline.com" status:400 body:@{
        @"error": @"invalid_instance", @"error_description": @"Unknown instance."
    }];
    XCTestExpectation *expectation = [self expectationWithDescription:@"Validate independently of developer-local cache"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL *endpoint, BOOL validated, NSError *error)
    {
        XCTAssertNil(endpoint);
        XCTAssertFalse(validated);
        XCTAssertEqual(error.code, MSIDErrorAuthorityValidation);
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1 handler:nil];
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenErrorStatusContainsMetadata_shouldNotCacheAndRespectValidation
{
    for (NSNumber *status in @[@400, @401])
    {
        for (NSNumber *validate in @[@YES, @NO])
        {
            __auto_type authority = [@"https://login.microsoftonline.com/common" aadAuthority];
            [self addDiscoveryResponseForAuthority:authority source:@"login.microsoftonline.com" status:status.integerValue body:@{
                @"tenant_discovery_endpoint": @"https://login.microsoftonline.com/common/.well-known/openid-configuration",
                @"metadata": @[@{
                    @"preferred_network": @"example.com", @"preferred_cache": @"example.com",
                    @"aliases": @[@"login.microsoftonline.com"]
                }]
            }];
            XCTestExpectation *expectation = [self expectationWithDescription:@"Reject metadata on HTTP failure"];
            [authority resolveAndValidate:validate.boolValue userPrincipalName:nil context:nil completionBlock:^(NSURL *endpoint, BOOL validated, NSError *error)
            {
                XCTAssertFalse(validated);
                if (validate.boolValue)
                {
                    XCTAssertNil(endpoint);
                    XCTAssertEqual(error.code, MSIDErrorAuthorityValidation);
                }
                else
                {
                    XCTAssertNil(error);
                    XCTAssertEqualObjects(endpoint.host, @"login.microsoftonline.com");
                }
                XCTAssertNil([[MSIDAadAuthorityCache sharedInstance] objectForKey:authority.environment]);
                [expectation fulfill];
            }];
            [self waitForExpectationsWithTimeout:1 handler:nil];
            XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
        }
    }
}

- (void)testDiscoveryRequest_whenCachedAliasExists_shouldUseOriginalDiscoveryEndpoint
{
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.networkHost = @"alias.example";
    [[MSIDAadAuthorityCache sharedInstance] setObject:record forKey:@"login.microsoftonline.com"];
    NSURL *endpoint = [NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"];
    __auto_type request = [[MSIDAADAuthorityMetadataRequest alloc] initWithEndpoint:endpoint
                                                                       authority:[NSURL URLWithString:@"https://login.microsoftonline.com/common"] context:nil];
    XCTAssertEqualObjects(request.urlRequest.URL, endpoint);
}

- (void)testDiscoverAuthority_whenSovereignDiscoveryVouchesForCustomAlias_shouldPreserveMapping
{
    __auto_type authority = [@"https://login.microsoftonline.us/common" aadAuthority];
    [self addDiscoveryResponseForAuthority:authority source:@"login.microsoftonline.us" status:200 body:@{
        @"tenant_discovery_endpoint": @"https://login.microsoftonline.us/common/.well-known/openid-configuration",
        @"metadata": @[@{
            @"preferred_network": @"login.microsoftonline.us", @"preferred_cache": @"login.microsoftonline.us",
            @"aliases": @[@"login.microsoftonline.us", @"custom.example"]
        }]
    }];
    XCTestExpectation *expectation = [self expectationWithDescription:@"Trusted sovereign aliases"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(__unused NSURL *endpoint, BOOL validated, NSError *error)
    {
        XCTAssertTrue(validated);
        XCTAssertNil(error);
        MSIDAadAuthorityCacheRecord *record = [[MSIDAadAuthorityCache sharedInstance] objectForKey:@"custom.example"];
        XCTAssertNotNil(record);
        XCTAssertFalse(record.requiresDeveloperKnownAuthority);
        XCTAssertEqualObjects(record.networkHost, @"login.microsoftonline.us");
        [expectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1 handler:nil];
    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenAuthorityIsAADValidateYesAuthroityIsKnown_shouldReturnErrorNil
{
    __auto_type authority = [@"https://login.microsoftonline.com/common/qwe" aadAuthority];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?api-version=1.1&authorization_endpoint=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2%2Fauthorize&" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : @"https://login.microsoftonline.com/common/.well-known/openid-configuration",
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"login.microsoftonline.com",
                                             @"preferred_cache" : @"login.windows.net",
                                             @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", authority.url.absoluteString);
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/common/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenAuthorityIsAADValidateYesAuthroityIsNotKnown_shouldReturnErrorNil
{
    __auto_type authority = [@"https://example.com/common/qwe" aadAuthority];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?api-version=1.1&authorization_endpoint=https%3A%2F%2Fexample.com%2Fcommon%2Foauth2%2Fauthorize&" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : @"https://example.com/common/.well-known/openid-configuration",
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"example.com",
                                             @"preferred_cache" : @"example.com",
                                             @"aliases" : @[@"example.com"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://example.com/common", authority.url.absoluteString);
         XCTAssertEqualObjects(@"https://example.com/common/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenSent2Times_shouldUseCacheFor2ndRequest
{
    __auto_type authorityUrl = [@"https://login.microsoftonline.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?&api-version=1.1&authorization_endpoint=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2%2Fauthorize" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : @"https://login.microsoftonline.com/common/.well-known/openid-configuration",
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"login.microsoftonline.com",
                                             @"preferred_cache" : @"login.windows.net",
                                             @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // 1st request
    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/common/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    // 2nd request
    expectation = [self expectationWithDescription:@"Get Authority Info From Cache"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *error)
     {
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/common/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(error);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenSent2TimesAnd1stResponseWasWithError_shouldNotUseCacheFor2ndRequest
{
    __auto_type authorityUrl = [@"https://login.microsoftonline.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?&api-version=1.1&authorization_endpoint=https%3A%2F%2Flogin.microsoftonline.com%2Fcommon%2Foauth2%2Fauthorize" msidUrl];
    __auto_type error = [[NSError alloc] initWithDomain:@"Test domain" code:-1 userInfo:nil];
    MSIDTestURLResponse *responseWithError = [MSIDTestURLResponse request:requestUrl
                                                         respondWithError:error];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    responseWithError->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:responseWithError];

    // 1st request
    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : @"https://login.microsoftonline.com/common/.well-known/openid-configuration",
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"login.microsoftonline.com",
                                             @"preferred_cache" : @"login.windows.net",
                                             @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // 2nd request
    expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.microsoftonline.com/common/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenAuthorityIsAADValidateYesAuthroityIsInvalid_shouldReturnError
{
    __auto_type authorityUrl = [@"https://example.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:400 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?api-version=1.1&authorization_endpoint=https%3A%2F%2Fexample.com%2Fcommon%2Foauth2%2Fauthorize" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"error" : @"invalid_instance"};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:3 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenAuthorityIsInvalid_shoulStoreInvalidRecordInCache
{
    __auto_type authorityUrl = [@"https://example.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:400 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?api-version=1.1&authorization_endpoint=https%3A%2F%2Fexample.com%2Fcommon%2Foauth2%2Fauthorize&" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"error" : @"invalid_instance"};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // 1st request
    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    // 2nd request (no network call should happen)
    expectation = [self expectationWithDescription:@"Read Invalid Authority From Cache"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(openIdConfigurationEndpoint.absoluteString, @"https://example.com/common/.well-known/openid-configuration");
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenAuthorityIsAADValidateYesAuthroityIsKnownAADApiVersionV2_shouldReturnErrorNil
{
    [MSIDAADNetworkConfiguration.defaultConfiguration setValue:@"v2.0" forKey:@"aadApiVersion"];

    __auto_type authorityUrl = [@"https://example.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?api-version=1.1&authorization_endpoint=https%3A%2F%2Fexample.com%2Fcommon%2Foauth2%2Fv2.0%2Fauthorize&" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : @"https://login.microsoftonline.com/common/.well-known/openid-configuration",
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"login.microsoftonline.com",
                                             @"preferred_cache" : @"login.windows.net",
                                             @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://example.com/common/v2.0/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

#pragma mark - discoverAuthority, ADFS

- (void)testDiscoverAuthority_whenAuthorityIsADFSValidateNo_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:NO userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenValidOnPremADFSAuthorityValidateYes_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"IdentityProviderService" : @{@"PassiveAuthEndpoint" : @"https://example.com/adfs/ls"}};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // Web finger response.
    __auto_type webFingerRequestUrl = [@"https://example.com/.well-known/webfinger?resource=https%3A%2F%2Flogin.windows.com%2Fadfs" msidUrl];
    response = [MSIDTestURLResponse request:webFingerRequestUrl
                                    reponse:httpResponse];
    responseJson = @{@"links" : @[@{@"rel": @"http://schemas.microsoft.com/rel/trusted-realm",
                                    @"href" : @"https://login.windows.com/adfs"}]};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenWebFingerRequestFailed_shouldReturnError
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"IdentityProviderService" : @{@"PassiveAuthEndpoint" : @"https://example.com/adfs/ls"}};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // Web finger response.
    __auto_type webFingerRequestUrl = [@"https://example.com/.well-known/webfinger?resource=https%3A%2F%2Flogin.windows.com%2Fadfs" msidUrl];
    __auto_type error = [[NSError alloc] initWithDomain:@"Test domain" code:-1 userInfo:nil];
    MSIDTestURLResponse *responseWithError = [MSIDTestURLResponse request:webFingerRequestUrl
                                                         respondWithError:error];
    responseWithError->_requestHeaders = nil;
    [MSIDTestURLSession addResponse:responseWithError];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenValidCloudADFSAuthorityValidateYes_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    __auto_type error = [[NSError alloc] initWithDomain:@"Test domain" code:-1 userInfo:nil];
    MSIDTestURLResponse *responseWithError = [MSIDTestURLResponse request:requestUrl
                                                         respondWithError:error];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    responseWithError->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:responseWithError];

    // Cloud Drs Response
    requestUrl = [@"https://enterpriseregistration.windows.net/microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type response = [MSIDTestURLResponse request:requestUrl
                                                reponse:httpResponse];
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"IdentityProviderService" : @{@"PassiveAuthEndpoint" : @"https://example.com/adfs/ls"}};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // Web finger response.
    __auto_type webFingerRequestUrl = [@"https://example.com/.well-known/webfinger?resource=https%3A%2F%2Flogin.windows.com%2Fadfs" msidUrl];
    response = [MSIDTestURLResponse request:webFingerRequestUrl
                                    reponse:httpResponse];
    responseJson = @{@"links" : @[@{@"rel": @"http://schemas.microsoft.com/rel/trusted-realm",
                                    @"href" : @"https://login.windows.com/adfs"}]};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenValidCloudADFSWithNilResponseAndErrorAuthorityValidateYes_shouldReturnError
{
    __auto_type authority = [@"https://login.windows.com/adfs/qwe" adfsAuthority];
    __auto_type upn = @"user@microsoft.com";

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    __auto_type error = [[NSError alloc] initWithDomain:@"Test domain" code:-1 userInfo:nil];
    MSIDTestURLResponse *responseWithError = [MSIDTestURLResponse request:requestUrl
                                                         respondWithError:error];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    responseWithError->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:responseWithError];

    // Cloud Drs Response
    requestUrl = [@"https://enterpriseregistration.windows.net/microsoft.com/enrollmentserver/contract?api-version=1.0&" msidUrl];
    responseWithError = [MSIDTestURLResponse request:requestUrl
                                    respondWithError:error];
    responseWithError->_requestHeaders = headers;
    [MSIDTestURLSession addResponse:responseWithError];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];

    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenValidateNo_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:NO userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testDiscoverAuthority_whenSent2Requests_shouldUseCacheFor2ndRequest
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"IdentityProviderService" : @{@"PassiveAuthEndpoint" : @"https://example.com/adfs/ls"}};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // Web finger response.
    __auto_type webFingerRequestUrl = [@"https://example.com/.well-known/webfinger?resource=https%3A%2F%2Flogin.windows.com%2Fadfs" msidUrl];
    response = [MSIDTestURLResponse request:webFingerRequestUrl
                                    reponse:httpResponse];
    responseJson = @{@"links" : @[@{@"rel": @"http://schemas.microsoft.com/rel/trusted-realm",
                                    @"href" : @"https://login.windows.com/adfs"}]};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // 1st request
    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    // 2nd request
    expectation = [self expectationWithDescription:@"Discover ADFS Authority (Using Cache)"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs", authority.url.absoluteString);
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertTrue(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenWebFingerResponseShowsThatAuthorityIsNotValid_shouldReturnError
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type upn = @"user@microsoft.com";
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL new] statusCode:200 HTTPVersion:nil headerFields:nil];

    // On Prem Drs Response
    __auto_type requestUrl = [@"https://enterpriseregistration.microsoft.com/enrollmentserver/contract?&api-version=1.0" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{@"IdentityProviderService" : @{@"PassiveAuthEndpoint" : @"https://example.com/adfs/ls"}};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    // Web finger response.
    __auto_type webFingerRequestUrl = [@"https://example.com/.well-known/webfinger?resource=https%3A%2F%2Flogin.windows.com%2Fadfs" msidUrl];
    response = [MSIDTestURLResponse request:webFingerRequestUrl
                                    reponse:httpResponse];
    responseJson = @{@"links" : @[@{@"rel": @"http://schemas.microsoft.com/rel/trusted-realm",
                                    @"href" : @"https://otherhost.com/adfs"}]};
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:upn context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    XCTAssertTrue([MSIDTestURLSession noResponsesLeft]);
}

- (void)testDiscoverAuthority_whenValidateYesUpnNil_shouldReturnError
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:YES userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertNil(openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNotNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testDiscoverAuthority_whenValidateNoUpnNil_shouldReturnErrorNil
{
    __auto_type authorityUrl = [@"https://login.windows.com/adfs/qwe" msidUrl];
    __auto_type authority = [[MSIDADFSAuthority alloc] initWithURL:authorityUrl context:nil error:nil];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover ADFS Authority"];
    [authority resolveAndValidate:NO userPrincipalName:nil context:nil completionBlock:^(NSURL * openIdConfigurationEndpoint, BOOL validated, NSError *resolveAndValidateError)
     {
         XCTAssertEqualObjects(@"https://login.windows.com/adfs/.well-known/openid-configuration", openIdConfigurationEndpoint.absoluteString);
         XCTAssertFalse(validated);
         XCTAssertNil(resolveAndValidateError);
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];
}

#pragma mark - Private

- (void)addDiscoveryResponseForAuthority:(MSIDAuthority *)authority
                                  source:(NSString *)source
                                  status:(NSInteger)status
                                    body:(NSDictionary *)body
{
    NSURL *endpoint = [MSIDAADNetworkConfiguration.defaultConfiguration.endpointProvider aadAuthorityDiscoveryEndpointWithHost:source];
    __auto_type request = [[MSIDAADAuthorityMetadataRequest alloc] initWithEndpoint:endpoint authority:authority.url context:nil];
    NSMutableArray *queryItems = [NSMutableArray new];
    for (NSString *key in request.parameters)
    {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:key value:request.parameters[key]]];
    }
    NSURLComponents *components = [NSURLComponents componentsWithURL:endpoint resolvingAgainstBaseURL:NO];
    components.queryItems = queryItems;
    NSHTTPURLResponse *httpResponse = [[NSHTTPURLResponse alloc] initWithURL:endpoint statusCode:status HTTPVersion:nil headerFields:nil];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:components.URL reponse:httpResponse];
    response->_requestHeaders = [request.urlRequest.allHTTPHeaderFields mutableCopy];
    [response setResponseJSON:body];
    [MSIDTestURLSession addResponse:response];
}

- (MSIDAADAuthority *)loadAuthorityWithOpenIdConfigurationEndpoint:(NSURL *)openIdConfigurationEndpoint
{
    __auto_type authorityUrl = [@"https://example.com/common/qwe" msidUrl];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type httpResponse = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common/discovery/instance"] statusCode:200 HTTPVersion:nil headerFields:nil];
    __auto_type requestUrl = [@"https://login.microsoftonline.com/common/discovery/instance?&api-version=1.1&authorization_endpoint=https%3A%2F%2Fexample.com%2Fcommon%2Foauth2%2Fauthorize" msidUrl];
    MSIDTestURLResponse *response = [MSIDTestURLResponse request:requestUrl
                                                         reponse:httpResponse];
    NSMutableDictionary *headers = [[MSIDDeviceId deviceId] mutableCopy];
    headers[@"Accept"] = @"application/json";
    headers[kMSIDPKeyAuthHeader] = @"1.0";
    response->_requestHeaders = headers;
    __auto_type responseJson = @{
                                 @"tenant_discovery_endpoint" : openIdConfigurationEndpoint.absoluteString,
                                 @"metadata" : @[
                                         @{
                                             @"preferred_network" : @"example.com",
                                             @"preferred_cache" : @"example.com",
                                             @"aliases" : @[@"example.com"]
                                             }
                                         ]
                                 };
    [response setResponseJSON:responseJson];
    [MSIDTestURLSession addResponse:response];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Discover AAD Authority"];
    [authority resolveAndValidate:YES
                userPrincipalName:nil
                          context:nil
                  completionBlock:^(__unused NSURL * endpoint, __unused BOOL validated, __unused NSError *error)
     {
         [expectation fulfill];
     }];

    [self waitForExpectationsWithTimeout:1 handler:nil];

    return authority;
}

@end
