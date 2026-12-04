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
#import "MSIDClaimsRequest.h"
#import "MSIDClaimsRequest+ClientCapabilities.h"
#import "MSIDIndividualClaimRequest.h"
#import "MSIDIndividualClaimRequestAdditionalInfo.h"
#import "NSDictionary+MSIDTestUtil.h"

@interface MSIDClaimsRequestTests : XCTestCase

@end

@implementation MSIDClaimsRequestTests

- (NSString *)ageAssuranceIdTokenWithClaims:(NSDictionary *)claims
{
    return [NSString stringWithFormat:@"%@.%@.", [@{@"alg": @"RS256"} msidBase64UrlJson], [claims msidBase64UrlJson]];
}

- (void)testValidateAgeAssuranceIdToken_whenTargetsAreRequested_shouldRequireExactSignedIdentitySet
{
    NSSet *expected = [NSSet setWithArray:@[@"mc", @"vg"]];
    for (NSString *receipt in @[@"+mc,-vg", @"-VG,+MC", @"-mc,-vg", @"+vg,+mc"])
    {
        NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvs": @0, @"xms_agvt": receipt}];
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:nil]);
    }
    for (id receipt in @[[NSNull null], @0, @[], @{}, @"", @"+mc", @"+mc,-vg,+extra",
                          @"+other,-vg", @"+mc,-mc", @"+mc,-MC,-vg", @"mc,vg", @"+mc,vg",
                          @"+mc,", @",+mc", @"+mc,,+vg", @"+mc, -vg", @" +mc,-vg",
                          @"++mc,-vg", @"+-mc,-vg", @"+mc,-", @"+mc,\n-vg"])
    {
        for (NSNumber *status in @[@0, @1])
        {
            NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvs": status, @"xms_agvt": receipt}];
            NSError *error = nil;
            XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:&error]);
            XCTAssertEqual(error.code, MSIDErrorAgeAssuranceTargetMismatch);
            XCTAssertEqualObjects(error.domain, MSIDOAuthErrorDomain);
            XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], @"age_assurance_target_mismatch");
        }
    }
    NSString *missing = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvs": @0}];
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:missing expectedTargets:expected correlationId:nil error:nil]);
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:expected correlationId:nil error:nil]);
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:@"malformed" expectedTargets:expected correlationId:nil error:nil]);
}

- (void)testValidateAgeAssuranceIdToken_whenTargetsContainOpaqueIdentifiers_shouldTreatAllLiterally
{
    for (NSString *identity in @[@"all", @"future.target/v2", @"vendor-name_v3", @"\u00e9"])
    {
        NSSet *expected = [NSSet setWithObject:identity];
        NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": [@"-" stringByAppendingString:identity]}];
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:nil]);
    }
    NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": @"+mc"}];
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:[NSSet setWithObject:@"all"] correlationId:nil error:nil]);
    token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": @"+all"}];
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:[NSSet setWithObject:@"mc"] correlationId:nil error:nil]);
    NSString *headerOnly = [NSString stringWithFormat:@"%@.%@.", [@{@"xms_agvt": @"+mc"} msidBase64UrlJson], [@{@"sub": @"subject"} msidBase64UrlJson]];
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:headerOnly expectedTargets:[NSSet setWithObject:@"mc"] correlationId:nil error:nil]);
}

- (void)testValidateAgeAssuranceIdToken_whenExpectedTargetsAreEmpty_shouldValidateReturnedReceipts
{
    for (NSSet *expected in @[[NSSet set], [MSIDClaimsRequest new].ageAssuranceTargetIdentifiers])
    {
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:expected correlationId:nil error:nil]);
        NSString *missing = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvs": @0}];
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:missing expectedTargets:expected correlationId:nil error:nil]);
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:missing expectedTargets:nil correlationId:nil error:nil]);
        for (NSString *receipt in @[@"", @"+all", @"-ALL"])
        {
            NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": receipt}];
            XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:nil]);
            XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:nil correlationId:nil error:nil]);
        }
        for (id receipt in @[@"+mc", @"-mc", @"+all,+mc", @"+all,-ALL", @"+all,+all", @"all",
                              @"+", @"-", @"++all", @"+-all", @"+all,", @",+all", @"+all,,",
                              @" ", @" +all", @"+all ", @"+all\n", NSNull.null, @0, @YES, @[], @{}])
        {
            NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvs": @0, @"xms_agvt": receipt}];
            NSError *error = nil;
            XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:&error]);
            XCTAssertEqual(error.code, MSIDErrorAgeAssuranceTargetMismatch);
            XCTAssertEqualObjects(error.domain, MSIDOAuthErrorDomain);
            XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:nil correlationId:nil error:nil]);
        }
    }
}

- (void)testValidateAgeAssuranceIdToken_whenTargetsAreEmptyAndTokenIsMalformed_shouldRejectToken
{
    XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:nil correlationId:nil error:nil]);
    NSString *arrayPayload = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], @"W10"];
    for (id token in @[@"", @" ", @"malformed", @"e30.!.", arrayPayload, NSNull.null, @0])
    {
        NSError *error = nil;
        XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:nil correlationId:nil error:&error]);
        XCTAssertEqual(error.code, MSIDErrorAgeAssuranceTargetMismatch);
    }
}

- (void)testValidateAgeAssuranceIdToken_whenAllIsExplicitlyRequested_shouldRequireReceipt
{
    NSSet *expected = [NSSet setWithObject:@"all"];
    for (NSDictionary *claims in @[@{}, @{@"xms_agvt": @""}, @{@"xms_agvt": NSNull.null}])
    {
        NSString *token = [self ageAssuranceIdTokenWithClaims:claims];
        XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:nil]);
    }
    for (NSString *receipt in @[@"+all", @"-ALL"])
    {
        NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": receipt}];
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:expected correlationId:nil error:nil]);
    }
    XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:expected correlationId:nil error:nil]);
}

- (void)testAgeAssuranceTargetIdentifiers_whenClaimsAreParsed_shouldValidateEmptyTargets
{
    MSIDClaimsRequest *request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:
                                 @{@"id_token": @{@"xms_agvs": @{@"value": @0, @"additionalProperties": @[@"TARGET-MC", @"target-mc", @"target-future.target/v2", @"other", @7]}}} error:nil];
    XCTAssertEqualObjects(request.ageAssuranceTargetIdentifiers, ([NSSet setWithArray:@[@"mc", @"future.target/v2"]]));
    for (NSDictionary *json in @[
        @{},
        @{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[]}}},
        @{@"id_token": @{@"xms_agvs": @{@"values": @[@1, @2]}}},
        @{@"access_token": @{@"xms_agvs": @{@"additionalProperties": @[@"target-mc"]}}},
        @{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[@" target-mc", @"unrelated"]}}},
        @{@"id_token": @{@"XMS_AGVS": @{@"additionalProperties": @[@"target-mc"]}}}
    ])
    {
        request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:json error:nil];
        XCTAssertEqual(request.ageAssuranceTargetIdentifiers.count, 0);
        XCTAssertTrue([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:request.ageAssuranceTargetIdentifiers correlationId:nil error:nil]);
        NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": @"+mc"}];
        XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:request.ageAssuranceTargetIdentifiers correlationId:nil error:nil]);
    }
    for (NSString *property in @[@"target-", @"target-mc ", @"target-+mc", @"target--mc", @"target-mc,vg"])
    {
        request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[property]}}} error:nil];
        XCTAssertEqual(request.ageAssuranceTargetIdentifiers.count, 1);
        NSString *token = [self ageAssuranceIdTokenWithClaims:@{@"xms_agvt": @"+mc"}];
        XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:token expectedTargets:request.ageAssuranceTargetIdentifiers correlationId:nil error:nil]);
        XCTAssertFalse([MSIDClaimsRequest validateAgeAssuranceIdToken:nil expectedTargets:request.ageAssuranceTargetIdentifiers correlationId:nil error:nil]);
    }
}

- (void)testAdditionalPropertiesRoundTripAndCopy
{
    for (NSDictionary *info in @[
        @{@"additionalProperties": @[@"property-one"]},
        @{@"essential": @YES, @"value": @0, @"values": @[@1, @2], @"additionalProperties": @[@"property-one", @"property-three"]},
        @{@"additionalProperties": @[]},
        @{@"essential": @NO, @"value": @0, @"values": @[]}
    ])
    {
        NSDictionary *json = @{@"id_token": @{@"custom_claim": info}};
        NSError *error = nil;
        MSIDClaimsRequest *request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:json error:&error];
        XCTAssertNotNil(request);
        XCTAssertNil(error);
        XCTAssertEqualObjects(request.jsonDictionary, json);
        MSIDClaimsRequest *copy = [request copy];
        XCTAssertEqualObjects(copy.jsonDictionary, json);
        MSIDClaimsRequest *reparsed = [[MSIDClaimsRequest alloc] initWithJSONDictionary:copy.jsonDictionary error:&error];
        XCTAssertEqualObjects(reparsed.jsonDictionary, json);
        MSIDIndividualClaimRequest *originalClaim = [request claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject;
        MSIDIndividualClaimRequest *reparsedClaim = [reparsed claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject;
        XCTAssertEqualObjects(originalClaim, reparsedClaim);
        XCTAssertEqual(originalClaim.hash, reparsedClaim.hash);
    }
}

- (void)testAdditionalPropertiesRejectsNonArrayAndCopiesArray
{
    NSError *error = nil;
    XCTAssertNil([[MSIDIndividualClaimRequestAdditionalInfo alloc] initWithJSONDictionary:@{@"additionalProperties": @"property-one"} error:&error]);
    XCTAssertNotNil(error);
    NSMutableArray *properties = [NSMutableArray arrayWithObject:@"property-one"];
    MSIDIndividualClaimRequestAdditionalInfo *info = [MSIDIndividualClaimRequestAdditionalInfo new];
    info.additionalProperties = properties;
    [properties removeAllObjects];
    XCTAssertEqualObjects(info.additionalProperties, @[@"property-one"]);
    info.additionalProperties = nil;
    XCTAssertNil(info.jsonDictionary[@"additionalProperties"]);
}

- (void)setUp
{
}

- (void)tearDown
{
}

- (void)testSetAdditionalProperties_whenPropertyOnlyClaimIsCleared_shouldRestoreDefaultClaim
{
    NSError *error = nil;
    MSIDClaimsRequest *request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:
                                 @{@"id_token": @{@"custom_claim": @{@"additionalProperties": @[@"property-one"]}}}
                                                                          error:&error];
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    [request claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo.additionalProperties = nil;
    XCTAssertEqualObjects(request.jsonDictionary, (@{@"id_token": @{@"custom_claim": NSNull.null}}));
    MSIDClaimsRequest *reparsed = [[MSIDClaimsRequest alloc] initWithJSONDictionary:request.jsonDictionary error:&error];
    XCTAssertNotNil(reparsed);
    XCTAssertNil(error);
    XCTAssertEqual([reparsed claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].count, 1);
    XCTAssertNil([reparsed claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo);
}

- (void)testRequestWithClientCapabilities_whenClaimsHaveAdditionalInfo_shouldPreserveCallerState
{
    NSDictionary *json = @{@"access_token": @{@"xms_cc": @{@"essential": @YES, @"value": @"opaque-value",
                                                         @"values": @[@"original-capability"],
                                                         @"additionalProperties": @[NSNull.null, @{@"property-one": NSNull.null}]}}};
    MSIDClaimsRequest *request = [[MSIDClaimsRequest alloc] initWithJSONDictionary:json error:nil];
    MSIDClaimsRequest *merged = [MSIDClaimsRequest claimsRequestFromCapabilities:@[@"new-capability"] claimsRequest:request];
    MSIDIndividualClaimRequestAdditionalInfo *info = [merged claimsRequestsForTarget:MSIDClaimsRequestTargetAccessToken].firstObject.additionalInfo;
    XCTAssertEqualObjects(info.values, @[@"new-capability"]);
    XCTAssertEqualObjects(info.essential, @YES);
    XCTAssertEqualObjects(info.value, @"opaque-value");
    XCTAssertEqualObjects(info.additionalProperties, (@[NSNull.null, @{@"property-one": NSNull.null}]));
    NSError *error = nil;
    MSIDClaimsRequest *reparsed = [[MSIDClaimsRequest alloc] initWithJSONDictionary:merged.jsonDictionary error:&error];
    XCTAssertNotNil(reparsed);
    XCTAssertNil(error);
    XCTAssertEqualObjects(reparsed.jsonDictionary, merged.jsonDictionary);
    XCTAssertEqualObjects(request.jsonDictionary, json);
}

#pragma mark - requestCapabilities

- (void)testRequestCapabilities_whenNilCapabilities_shouldIgnoreThem
{
    NSArray *inputCapabilities = nil;
    
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    
    [claimsRequest requestCapabilities:inputCapabilities];
    
    XCTAssertFalse(claimsRequest.hasClaims);
}

- (void)testRequestCapabilities_whenNonNilCapabilities_shouldRequestCapabilities
{
    NSArray *inputCapabilities = @[@"llt"];
    
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    
    [claimsRequest requestCapabilities:inputCapabilities];
    
    NSString *expectedResult = @"{\"access_token\":{\"xms_cc\":{\"values\":[\"llt\"]}}}";
    NSString *jsonString = [[claimsRequest jsonDictionary] msidJSONSerializeWithContext:nil];
    XCTAssertEqualObjects(jsonString, expectedResult);
}

- (void)testRequestCapabilities_whenNonNilCapabilitiesAndNonNilDeveloperClaims_shouldReturnBoth
{
    NSArray *inputCapabilities = @[@"llt"];
    MSIDClaimsRequest *claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"id_token":@{@"polids":@{@"essential":@YES,@"values":@[@"d77e91f0-fc60-45e4-97b8-14a1337faa28"]}}} error:nil];
    
    [claimsRequest requestCapabilities:inputCapabilities];
    
    NSString *expectedResult = @"{\"access_token\":{\"xms_cc\":{\"values\":[\"llt\"]}},\"id_token\":{\"polids\":{\"essential\":true,\"values\":[\"d77e91f0-fc60-45e4-97b8-14a1337faa28\"]}}}";
    NSString *jsonString = [[claimsRequest jsonDictionary] msidJSONSerializeWithContext:nil];
    XCTAssertEqualObjects(jsonString, expectedResult);
}

- (void)testRequestCapabilities_whenNonNilCapabilitiesAndNonNilDeveloperClaimsAndAccessTokenClaimsInBoth_shouldMergeClaims
{
    NSArray *inputCapabilities = @[@"cp1", @"llt"];
    MSIDClaimsRequest *claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"access_token":@{@"polids":@{@"essential":@YES,@"values":@[@"d77e91f0-fc60-45e4-97b8-14a1337faa28"]}}} error:nil];
    
    [claimsRequest requestCapabilities:inputCapabilities];
    
    NSString *expectedResult = @"{\"access_token\":{\"polids\":{\"essential\":true,\"values\":[\"d77e91f0-fc60-45e4-97b8-14a1337faa28\"]},\"xms_cc\":{\"values\":[\"cp1\",\"llt\"]}}}";
    NSString *jsonString = [[claimsRequest jsonDictionary] msidJSONSerializeWithContext:nil];
    XCTAssertEqualObjects(jsonString, expectedResult);
}

#pragma mark - testRequestClaim

- (void)testRequestClaim_whenSameClaimRequestedTwice_shouldReplaceCurrentRequest
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @2;
    
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    __auto_type requests = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertEqual(1, requests.count);
    MSIDIndividualClaimRequest *request = requests.firstObject;
    XCTAssertEqualObjects(@"sub", request.name);
    XCTAssertNotNil(request.additionalInfo);
    XCTAssertEqualObjects(@2, request.additionalInfo.value);
}

- (void)testRequestClaim_whenTargetIsIdToken_shouldRequestClaim
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    NSError *error;
    
    BOOL result = [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:&error];
    
    __auto_type requests = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertEqual(1, requests.count);
    MSIDIndividualClaimRequest *request = requests.firstObject;
    XCTAssertEqualObjects(@"sub", request.name);
    XCTAssertNotNil(request.additionalInfo);
    XCTAssertEqualObjects(@1, request.additionalInfo.value);
    XCTAssertTrue(result);
    XCTAssertNil(error);
}

- (void)testRequestClaim_whenTargetIsAccessToken_shouldRequestClaim
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetAccessToken error:nil];
    
    __auto_type requests = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetAccessToken];
    XCTAssertEqual(1, requests.count);
    MSIDIndividualClaimRequest *request = requests.firstObject;
    XCTAssertEqualObjects(@"sub", request.name);
    XCTAssertNotNil(request.additionalInfo);
    XCTAssertEqualObjects(@1, request.additionalInfo.value);
}

- (void)testRequestClaim_whenTargetIsInvalid_shouldIThrowException
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    
    XCTAssertThrows([claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetInvalid error:nil]);
}

#pragma mark - removeClaimRequestWithName

- (void)testRemoveClaimRequestWithName_whenClaimExistsInTarget_shouldRemoveIt
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"claim1": [NSNull new], @"claim2": [NSNull new], @"claim3": [NSNull new] }};
    NSError *error;
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:nil];

    BOOL result = [claimsRequest removeClaimRequestWithName:@"claim2" target:MSIDClaimsRequestTargetIdToken error:&error];

    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertTrue(result);
    XCTAssertEqual(claims.count, 2);
    MSIDIndividualClaimRequest *claim = claims[0];
    XCTAssertEqualObjects(@"claim1", claim.name);
    claim = claims[1];
    XCTAssertEqualObjects(@"claim3", claim.name);
}

- (void)testRemoveClaimRequestWithName_whenClaimDoesntExistInTarget_shouldIgnoreIt
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"claim1": [NSNull new], @"claim3": [NSNull new] }};
    NSError *error;
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:nil];

    BOOL result = [claimsRequest removeClaimRequestWithName:@"claim2" target:MSIDClaimsRequestTargetIdToken error:&error];

    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertFalse(result);
    XCTAssertEqual(claims.count, 2);
    MSIDIndividualClaimRequest *claim = claims[0];
    XCTAssertEqualObjects(@"claim1", claim.name);
    claim = claims[1];
    XCTAssertEqualObjects(@"claim3", claim.name);
}

#pragma mark - Init with json dictionary

- (void)testinitWithJSONDictionary_whenClaimRequestedInDefaultMannerInIdTokenTarget_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"nickname": [NSNull new] }};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"nickname", claim.name);
    XCTAssertNil(claim.additionalInfo);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedInDefaultMannerInIdAccessTokenTarget_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"access_token": @{@"nickname": [NSNull new] }};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetAccessToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"nickname", claim.name);
    XCTAssertNil(claim.additionalInfo);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedInTwoTargets_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"nickname": [NSNull new] }, @"access_token": @{@"some_claim": [NSNull new] }};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"nickname", claim.name);
    XCTAssertNil(claim.additionalInfo);
    claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetAccessToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    claim = claims.firstObject;
    XCTAssertEqualObjects(@"some_claim", claim.name);
    XCTAssertNil(claim.additionalInfo);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedWithEssentialFlag_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"given_name": @{@"essential": @YES}}};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"given_name", claim.name);
    XCTAssertNotNil(claim.additionalInfo);
    XCTAssertTrue(claim.additionalInfo.essential);
    XCTAssertNil(claim.additionalInfo.value);
    XCTAssertNil(claim.additionalInfo.values);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedWithValue_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"sub": @{@"value": @248289761001}}};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"sub", claim.name);
    XCTAssertNotNil(claim.additionalInfo);
    XCTAssertNil(claim.additionalInfo.essential);
    XCTAssertEqualObjects(@248289761001, claim.additionalInfo.value);
    XCTAssertNil(claim.additionalInfo.values);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedWithValues_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"acr": @{@"values": @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"]}}};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"acr", claim.name);
    XCTAssertNotNil(claim.additionalInfo);
    XCTAssertNil(claim.additionalInfo.essential);
    XCTAssertNil(claim.additionalInfo.value);
    __auto_type expectedValues = @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"];
    XCTAssertEqualObjects(expectedValues, claim.additionalInfo.values);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedWithDuplicateValues_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"acr": @{@"values": @[@"v1", @"v1"]}}};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];

    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"acr", claim.name);
    XCTAssertNotNil(claim.additionalInfo);
    XCTAssertNil(claim.additionalInfo.essential);
    XCTAssertNil(claim.additionalInfo.value);
    __auto_type expectedValues = @[@"v1", @"v1"];
    XCTAssertEqualObjects(expectedValues, claim.additionalInfo.values);
}

- (void)testinitWithJSONDictionary_whenClaimRequestedWithAllPossibleValues_shouldInitClaimRequest
{
    NSDictionary *claimsJsonDictionary = @{@"id_token": @{@"acr": @{@"essential": @YES, @"value": @248289761001, @"values": @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"]}}};
    NSError *error;
    
    __auto_type claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:claimsJsonDictionary error:&error];
    
    __auto_type claims = [claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken];
    XCTAssertNotNil(claimsRequest);
    XCTAssertNil(error);
    XCTAssertEqual(claims.count, 1);
    MSIDIndividualClaimRequest *claim = claims.firstObject;
    XCTAssertEqualObjects(@"acr", claim.name);
    XCTAssertNotNil(claim.additionalInfo);
    XCTAssertTrue(claim.additionalInfo.essential);
    XCTAssertEqualObjects(@248289761001, claim.additionalInfo.value);
    __auto_type expectedValues = @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"];
    XCTAssertEqualObjects(expectedValues, claim.additionalInfo.values);
}

#pragma mark - jsonDictionary

- (void)testJsonDictionary_whenClaimsRequestWithoutClaims_shouldReturnValidJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedInDefaultManner_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"nickname"];
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"nickname": [NSNull new]}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithEssentialFlag_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"given_name"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.essential = @YES;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"given_name":@{@"essential":@YES}}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithEssentialFlagAndItIs10_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"given_name"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.essential = @10;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"given_name":@{@"essential":@YES}}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithEssentialFlagAndItIs0_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"given_name"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.essential = @0;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"given_name":@{@"essential":@NO}}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithEssentialFlagAndItIsNegative1_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"given_name"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.essential = @-1;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"given_name":@{@"essential":@YES}}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithValue_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @248289761001;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    XCTAssertEqualObjects(@{@"id_token":@{@"sub":@{@"value":@248289761001}}}, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithValues_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"acr"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.values = @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"];
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    __auto_type expectedJsonDictionary = @{@"id_token":@{@"acr":@{@"values":@[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"]}}};
    XCTAssertEqualObjects(expectedJsonDictionary, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithAllPossibleValues_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"acr"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.essential = @YES;
    claimRequest.additionalInfo.value = @248289761001;
    claimRequest.additionalInfo.values = @[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"];
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    __auto_type expectedJsonDictionary = @{@"id_token":@{@"acr":@{@"value":@248289761001,@"values":@[@"urn:mace:incommon:iap:silver", @"urn:mace:incommon:iap:bronze"],@"essential":@YES}}};
    XCTAssertEqualObjects(expectedJsonDictionary, jsonDictionary);
}

- (void)testJsonDictionary_whenClaimRequestedWithValueAndRequestedTwice_shouldReturnProperJsonString
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @2;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    NSDictionary *jsonDictionary = [claimsRequest jsonDictionary];
    
    __auto_type expectedJsonString = @{@"id_token":@{@"sub":@{@"value":@2}}};
    XCTAssertEqualObjects(expectedJsonString, jsonDictionary);
}

#pragma mark - hasClaims

- (void)testHasClaims_whenNoClaims_shoudReturnNo
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    
    BOOL result = [claimsRequest hasClaims];
    
    XCTAssertFalse(result);
}

- (void)testHasClaims_whenThereIsClaim_shoudReturnYes
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    BOOL result = [claimsRequest hasClaims];
    
    XCTAssertTrue(result);
}

#pragma mark - Copy

- (void)testCopy_shouldCopyAllFields
{
    __auto_type claimsRequest = [MSIDClaimsRequest new];
    __auto_type claimRequest = [[MSIDIndividualClaimRequest alloc] initWithName:@"sub"];
    claimRequest.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    claimRequest.additionalInfo.value = @1;
    [claimsRequest requestClaim:claimRequest forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    
    MSIDClaimsRequest *claimsRequestCopy = [claimsRequest copy];
    
    NSDictionary *jsonDictionary = [claimsRequestCopy jsonDictionary];
    __auto_type expectedJsonString = @{@"id_token":@{@"sub":@{@"value":@1}}};
    XCTAssertEqualObjects(expectedJsonString, jsonDictionary);
}

@end
