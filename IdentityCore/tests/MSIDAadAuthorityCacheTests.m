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
#import "MSIDAadAuthorityCache.h"
#import "MSIDAadAuthorityCacheRecord.h"
#import "MSIDAADAuthority.h"
#import "MSIDAuthority+Internal.h"
#import "MSIDAADNetworkConfiguration.h"

@interface MSIDAadAuthorityCache ()

- (NSURL *)networkUrlForAuthorityImpl:(MSIDAADAuthority *)authority;
- (NSURL *)cacheUrlForAuthorityImpl:(MSIDAADAuthority *)authority;

@end

@interface MSIDAadAuthorityCacheTests : XCTestCase

@end

@implementation MSIDAadAuthorityCacheTests

- (void)setUp
{
    [super setUp];
}

- (void)tearDown
{
    [super tearDown];
}

#pragma mark - Tests


#pragma mark -
#pragma mark Network URL Utility Tests

- (void)testNetworkUrlForAuthority_whenCachedNotValid_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    [cache setObject:[MSIDAadAuthorityCacheRecord new] forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedNotValidWithPort_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    [cache setObject:[MSIDAadAuthorityCacheRecord new] forKey:@"fakeauthority.com:444"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedValidNoPreferredNetwork_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCacheMismatchOnPort_shouldReturnNil
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache sharedInstance];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNil(cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedValidSamePreferredNetwork_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"fakeauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedValidDifferentPreferredNetwork_shouldReturnPreferredURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"preferredauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSURL *expectedAuthorityUrl = [NSURL URLWithString:@"https://preferredauthority.com/common"];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(expectedAuthorityUrl, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedValidDifferentPreferredNetworkAndURLContainsNonStandardPort_shouldReturnPreferredURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"preferredauthority.com:444";
    [cache setObject:record forKey:@"fakeauthority.com:444"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSURL *expectedAuthorityUrl = [NSURL URLWithString:@"https://preferredauthority.com:444/common"];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(expectedAuthorityUrl, cachedAuthorityUrl);
}

- (void)testNetworkUrlForAuthority_whenCachedValidDifferentPreferredNetworkAndURLContainsPort_shouldReturnPreferredURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"preferredauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:443/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSURL *expectedAuthorityUrl = [NSURL URLWithString:@"https://preferredauthority.com/common"];
    
    NSURL *cachedAuthorityUrl = [cache networkUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(expectedAuthorityUrl, cachedAuthorityUrl);
}

#pragma mark -
#pragma mark Cache URL Utility Tests

- (void)testCacheUrlForAuthority_whenNotCached_shouldReturnNil
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNil(cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCachedNotValid_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    [cache setObject:[MSIDAadAuthorityCacheRecord new] forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCachedNotValidWithPort_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    [cache setObject:[MSIDAadAuthorityCacheRecord new] forKey:@"fakeauthority.com:444"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCacheMismatchOnPort_shouldReturnNil
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache sharedInstance];
    [cache setObject:[MSIDAadAuthorityCacheRecord new] forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNil(cachedAuthorityUrl);
}


- (void)testCacheUrlForAuthority_whenCachedValidNoPreferredCache_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCachedValidSameCacheNetwork_shouldReturnSameURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.cacheHost = @"fakeauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(authority.url, cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCachedValidDifferentPreferredNetwork_shouldReturnPreferredURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.cacheHost = @"preferredauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSURL *expectedAuthorityUrl = [NSURL URLWithString:@"https://preferredauthority.com/common"];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(expectedAuthorityUrl, cachedAuthorityUrl);
}

- (void)testCacheUrlForAuthority_whenCachedValidDifferentPreferredNetworkAndUrlIncludesPort_shouldReturnPreferredURL
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.cacheHost = @"preferredauthority.com";
    [cache setObject:record forKey:@"fakeauthority.com"];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:443/common/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSURL *expectedAuthorityUrl = [NSURL URLWithString:@"https://preferredauthority.com/common"];
    
    NSURL *cachedAuthorityUrl = [cache cacheUrlForAuthorityImpl:authority];
    
    XCTAssertNotNil(cachedAuthorityUrl);
    XCTAssertEqualObjects(expectedAuthorityUrl, cachedAuthorityUrl);
}

#pragma mark -
#pragma mark Cache Aliases tests

- (void)testCacheAliasesForAuthority_whenNilAuhority_shouldReturnEmptyArray
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache new];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:nil];
    
    XCTAssertEqualObjects(aliases, @[]);
}

- (void)testCacheAliasesForAuthority_whenNilCache_shouldReturnArrayWithAuthority
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://login.contoso.com/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:authority];
    
    XCTAssertEqualObjects(aliases, @[authority.url]);
}

- (void)testCacheAliasesForAuthority_withNoMetadata_shouldReturnArrayWithAuthority
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://login.contoso.com/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    [cache setObject:record forKey:@"login.contoso.com"];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:authority];
    
    XCTAssertEqualObjects(aliases, @[authority.url]);
}

- (void)testCacheAliasesForAuthority_withSimpleMetadata_shouldReturnArrayWithAuthority
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://login.contoso.com/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"login.contoso.com";
    record.cacheHost = @"login.contoso.com";
    record.aliases = @[ @"login.contoso.com" ];
    [cache setObject:record forKey:@"login.contoso.com"];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:authority];
    
    XCTAssertEqualObjects(aliases, @[authority.url]);
}

- (void)testCacheAliasesForAuthority_withDifferentPreferredCache_shouldReturnArrayInProperOrder
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://login.contoso.com/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"login.contoso.com";
    record.cacheHost = @"login.contoso.net";
    record.aliases = @[ @"sts.contoso.com", @"login.contoso.net", @"sts.contoso.net", @"login.contoso.com" ];
    [cache setObject:record forKey:@"login.contoso.com"];
                          // cacheAliasesForAuthority should be returning the preferred host first
    NSArray *expected = @[[NSURL URLWithString:@"https://login.contoso.net/endpoint"],
                          // The host the API was called with second
                          authority.url,
                          // And then any remaining hosts in the alias list
                          [NSURL URLWithString:@"https://sts.contoso.com/endpoint"],
                          [NSURL URLWithString:@"https://sts.contoso.net/endpoint"]];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:authority];
    
    XCTAssertEqualObjects(aliases, expected);
}

- (void)testCacheAliasesForAuthority_withPortDifferentPreferredCache_shouldReturnArrayInProperOrder
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://login.contoso.com:8888/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    __auto_type record = [MSIDAadAuthorityCacheRecord new];
    record.validated = YES;
    record.networkHost = @"login.contoso.com:8888";
    record.cacheHost = @"login.contoso.net:9000";
    record.aliases = @[ @"sts.contoso.com", @"login.contoso.net:9000", @"sts.contoso.net", @"login.contoso.com:8888" ];
    [cache setObject:record forKey:@"login.contoso.com:8888"];
    // cacheAliasesForAuthority should be returning the preferred host first
    NSArray *expected = @[[NSURL URLWithString:@"https://login.contoso.net:9000/endpoint"],
                          // The host the API was called with second
                          authority.url,
                          // And then any remaining hosts in the alias list
                          [NSURL URLWithString:@"https://sts.contoso.com/endpoint"],
                          [NSURL URLWithString:@"https://sts.contoso.net/endpoint"]];
    
    NSArray *aliases = [cache cacheAliasesForAuthority:authority];
    
    XCTAssertEqualObjects(aliases, expected);
}

#pragma mark -
#pragma mark Process Metadata tests

- (void)testProcessMetadata_whenDiscoveryHostIsNotTrusted_shouldCacheOnlyRequestedAuthority
{
    NSArray *discoveryHosts = @[@"login.contoso.com:444",
                                @"login.microsoftonline.com.contoso.com",
                                @"login.microsoftonline.com:444",
                                @""];
    for (NSString *discoveryHost in discoveryHosts)
    {
        MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache new];
        __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.contoso.com:444/common"] context:nil error:nil];
        authority.isDeveloperKnown = YES;
        NSArray *metadata = @[@{@"preferred_network" : @"other.contoso.com",
                                @"preferred_cache" : @"login.windows.net",
                                @"aliases" : @[@"login.contoso.com:444", @"login.microsoftonline.com", @"login.windows.net", @"other.contoso.com"]}];

        XCTestExpectation *expectation = [self expectationWithDescription:@"Scope custom discovery"];
        [cache processMetadata:metadata discoveryHost:discoveryHost openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
        {
            XCTAssertTrue(result);
            XCTAssertNil(error);
            MSIDAadAuthorityCacheRecord *record = [cache objectForKey:authority.environment];
            XCTAssertTrue(record.validated);
            XCTAssertEqualObjects(record.networkHost, authority.environment);
            XCTAssertEqualObjects(record.cacheHost, authority.environment);
            XCTAssertEqualObjects([cache cacheAliasesForEnvironment:authority.environment], @[authority.environment]);
            XCTAssertEqualObjects([cache networkUrlForAuthority:authority context:nil], authority.url);
            XCTAssertNil([cache objectForKey:@"login.microsoftonline.com"]);
            XCTAssertNil([cache objectForKey:@"login.windows.net"]);
            XCTAssertNil([cache objectForKey:@"other.contoso.com"]);
            XCTAssertNil([cache objectForKey:@"login.contoso.com"]);
            XCTAssertNil(cache.allCloudNetworkEnvironments);
            [expectation fulfill];
        }];
        [self waitForExpectationsWithTimeout:1 handler:nil];
    }
}

- (void)testProcessMetadata_whenCustomDiscoveryFollowsTrustedDiscovery_shouldPreserveCloudRecords
{
    MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache new];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common"] context:nil error:nil];
    NSArray *metadata = @[@{@"preferred_network" : @"login.microsoftonline.com",
                            @"preferred_cache" : @"login.windows.net",
                            @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net"]}];
    XCTestExpectation *trustedExpectation = [self expectationWithDescription:@"Trusted discovery"];
    [cache processMetadata:metadata discoveryHost:@"LOGIN.MICROSOFTONLINE.COM" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
    {
        XCTAssertTrue(result);
        XCTAssertNil(error);
        [trustedExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1 handler:nil];

    MSIDAadAuthorityCacheRecord *originalRecord = [cache objectForKey:authority.environment];
    NSSet *originalClouds = cache.allCloudNetworkEnvironments;
    __auto_type customAuthority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.contoso.com/common"] context:nil error:nil];
    customAuthority.isDeveloperKnown = YES;
    NSArray *customMetadata = @[@{@"preferred_network" : @"login.contoso.com",
                                  @"preferred_cache" : @"login.contoso.com",
                                  @"aliases" : @[@"login.microsoftonline.com", @"login.windows.net", @"login.contoso.com"]}];
    XCTestExpectation *customExpectation = [self expectationWithDescription:@"Custom discovery"];
    [cache processMetadata:customMetadata discoveryHost:customAuthority.environment openIdConfigEndpoint:nil authority:customAuthority context:nil completion:^(BOOL result, NSError *error)
    {
        XCTAssertTrue(result);
        XCTAssertNil(error);
        XCTAssertEqual([cache objectForKey:authority.environment], originalRecord);
        XCTAssertEqual([cache objectForKey:@"login.windows.net"], originalRecord);
        XCTAssertEqualObjects([cache networkUrlForAuthority:authority context:nil], authority.url);
        XCTAssertEqualObjects([cache cacheEnvironmentForEnvironment:authority.environment context:nil], @"login.windows.net");
        XCTAssertEqualObjects(cache.allCloudNetworkEnvironments, originalClouds);
        [customExpectation fulfill];
    }];
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenDiscoveryIsFromAnyTrustedCloud_shouldPreserveAliasing
{
    for (NSString *discoveryHost in MSIDAADNetworkConfiguration.defaultConfiguration.trustedHosts)
    {
        MSIDAadAuthorityCache *cache = [MSIDAadAuthorityCache new];
        __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.contoso.com/common"] context:nil error:nil];
        NSArray *aliases = @[@"login.contoso.com", @"network.contoso.com", @"cache.contoso.com"];
        NSArray *metadata = @[@{@"preferred_network" : @"network.contoso.com",
                                @"preferred_cache" : @"cache.contoso.com",
                                @"aliases" : aliases}];
        XCTestExpectation *expectation = [self expectationWithDescription:@"Trusted cloud aliasing"];
        [cache processMetadata:metadata discoveryHost:discoveryHost openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
        {
            XCTAssertTrue(result);
            XCTAssertNil(error);
            XCTAssertEqualObjects([cache networkUrlForAuthority:authority context:nil].host, @"network.contoso.com");
            XCTAssertEqualObjects([cache cacheEnvironmentForEnvironment:authority.environment context:nil], @"cache.contoso.com");
            for (NSString *alias in aliases)
            {
                MSIDAadAuthorityCacheRecord *record = [cache objectForKey:alias];
                XCTAssertTrue(record.validated);
                XCTAssertEqualObjects(record.aliases, aliases);
            }
            XCTAssertEqualObjects(cache.allCloudNetworkEnvironments, [NSSet setWithObject:@"network.contoso.com"]);
            [expectation fulfill];
        }];
        [self waitForExpectationsWithTimeout:1 handler:nil];
    }
}

- (void)testProcessMetadata_whenNilMetadata_shouldCreateDefaultEntry
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:nil discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertTrue(result);
         XCTAssertNil(error);
         MSIDAadAuthorityCacheRecord *record = [cache objectForKey:expectedHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedHost, record.networkHost);
         XCTAssertEqualObjects(expectedHost, record.cacheHost);
         XCTAssertNil(record.aliases);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenMetadataProvided_shouldCreateExpectedRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedCacheHost, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertTrue(result);
         XCTAssertNil(error);
         // A record should be created for each of the aliases, and each of those records should be
         // identical
         MSIDAadAuthorityCacheRecord *record = [cache objectForKey:expectedHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedNetworkHost, record.networkHost);
         XCTAssertEqualObjects(expectedCacheHost, record.cacheHost);
         XCTAssertEqualObjects(expectedAliases, record.aliases);
         record = [cache objectForKey:expectedNetworkHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedNetworkHost, record.networkHost);
         XCTAssertEqualObjects(expectedCacheHost, record.cacheHost);
         XCTAssertEqualObjects(expectedAliases, record.aliases);
         record = [cache objectForKey:expectedCacheHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedNetworkHost, record.networkHost);
         XCTAssertEqualObjects(expectedCacheHost, record.cacheHost);
         XCTAssertEqualObjects(expectedAliases, record.aliases);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenMetadataProvidedUsingAuthorityWithPort_shouldCreateExpectedRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:443/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSArray *metadata = @[ @{ @"preferred_network" : expectedHost,
                              @"preferred_cache" :  expectedHost,
                              @"aliases" : @[ expectedHost ] } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertTrue(result);
         XCTAssertNil(error);
         // A record should be created for each of the aliases, and each of those records should be
         // identical
         MSIDAadAuthorityCacheRecord *record = [cache objectForKey:expectedHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedHost, record.networkHost);
         XCTAssertEqualObjects(expectedHost, record.cacheHost);
         XCTAssertEqualObjects(@[ expectedHost ], record.aliases);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenMetadataProvidedWithNonStandardPortUsingAuthorityWithNonStandardPort_shouldCreateExpectedRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com:444/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com:444";
    NSArray *metadata = @[ @{ @"preferred_network" : expectedHost,
                              @"preferred_cache" :  expectedHost,
                              @"aliases" : @[ expectedHost ] } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertTrue(result);
         XCTAssertNil(error);
         // A record should be created for each of the aliases, and each of those records should be
         // identical
         MSIDAadAuthorityCacheRecord *record = [cache objectForKey:expectedHost];
         XCTAssertNotNil(record);
         XCTAssertEqualObjects(expectedHost, record.networkHost);
         XCTAssertEqualObjects(expectedHost, record.cacheHost);
         XCTAssertEqualObjects(@[ expectedHost ], record.aliases);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenBadMetadataWrongNetworkHostType_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedCacheHost, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : @1,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenBadMetadataWrongCacheHostType_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedCacheHost, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  @1,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenBadMetadataWrongAliasesType_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : @1 } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenBadMetadataWrongTypeInAliases_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, @1, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidHostInPreferredNetwork_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : @"bad920354@#%$90-213423!!!:43",
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidHostInPreferredCache_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  @"bad920354@#%$90-213423!!!:43",
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidHostInAliases_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost, @"bad920354@#%$90-213423!!!:43" ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidPortInPreferredNetwork_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : @"sts.contoso.com:4sde3as",
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidPortInPreferredCache_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  @"sts.contoso.com:43as",
                              @"aliases" : expectedAliases } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenInvalidPortInAliases_shouldReturnErrorCreateNoRecords
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedNetworkHost, expectedCacheHost, @"sts.contoso.com:43as" ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];

    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(BOOL result, NSError *error)
     {
         XCTAssertFalse(result);
         // Verify the correct error code is returned and no records were added to the cache
         XCTAssertNotNil(error);
         XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenMetadataProvidedAndInvokedOnMainThread_shouldCreateExpectedRecordsAndReturnOnBgThread
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedCacheHost, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(__unused BOOL result, __unused NSError *error)
     {
         XCTAssertFalse([NSThread isMainThread]);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testProcessMetadata_whenMetadataProvidedAndInvokedOnBgThread_shouldCreateExpectedRecordsAndReturnOnSameThread
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    NSString *expectedHost = @"fakeauthority.com";
    NSString *expectedNetworkHost = @"fakeauthority.net";
    NSString *expectedCacheHost = @"sts.fakeauthority.com";
    NSArray *expectedAliases = @[ expectedHost, expectedCacheHost, expectedNetworkHost ];
    NSArray *metadata = @[ @{ @"preferred_network" : expectedNetworkHost,
                              @"preferred_cache" :  expectedCacheHost,
                              @"aliases" : expectedAliases } ];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    dispatch_queue_global_t bgQueue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(bgQueue, ^{
        const char *l1 = dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL);
        [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(__unused BOOL result, __unused NSError *error)
         {
             const char *l2 = dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL);
             XCTAssertEqual(l1, l2);
             
             [expectation fulfill];
         }];
    });
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

- (void)testAllCloudNetworkEnvironments_whenNoRecord_shouldReturnNil
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    
    XCTAssertNil(cache.allCloudNetworkEnvironments);
}

- (void)testAllCloudNetworkEnvironments_AfterParsingRecords_shouldReturnValidSet
{
    MSIDAadAuthorityCache *cache = [[MSIDAadAuthorityCache alloc] init];
    
    NSArray *metadata = @[ @{ @"preferred_network" : @"cloudA",
                              @"preferred_cache" :  @"cloudA",
                              @"aliases" : @[@"cloudA1", @"cloudA2"] },
                            @{ @"preferred_network" : @"cloudB",
                                                      @"preferred_cache" :  @"cloudB",
                                                      @"aliases" : @[@"cloudB1", @"cloudB2"] }];
    NSURL *authorityUrl = [NSURL URLWithString:@"https://fakeauthority.com/v2/oauth/endpoint"];
    __auto_type authority = [[MSIDAADAuthority alloc] initWithURL:authorityUrl context:nil error:nil];
    
    XCTestExpectation *expectation = [self expectationWithDescription:@"Process Metadata."];
    [cache processMetadata:metadata discoveryHost:@"login.microsoftonline.com" openIdConfigEndpoint:nil authority:authority context:nil completion:^(__unused BOOL result, __unused NSError *error)
     {
        NSSet *expectedEnvironments = [[NSSet alloc] initWithArray:@[@"cloudA", @"cloudB"]];
        XCTAssertTrue([cache.allCloudNetworkEnvironments isEqualToSet:expectedEnvironments]);
         
         [expectation fulfill];
     }];
    
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

@end

