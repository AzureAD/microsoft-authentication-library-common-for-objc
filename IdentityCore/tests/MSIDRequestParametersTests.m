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
#import "MSIDTestIdentifiers.h"
#import "MSIDRequestParameters.h"
#import "MSIDVersion.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAuthenticationSchemeSshCert.h"
#import "MSIDConfiguration.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDExecutionFlowLogger.h"
#import "MSIDExecutionFlowConstants.h"
#import "MSIDClaimsRequest.h"
#import "MSIDIndividualClaimRequest.h"
#import "MSIDIndividualClaimRequestAdditionalInfo.h"
#import "NSDictionary+MSIDTestUtil.h"

@interface MSIDRequestParametersTests : XCTestCase

@end

@implementation MSIDRequestParametersTests

- (void)testCopy_whenTargetChanges_shouldPreserveAuthenticationSchemeAndOriginalRequest
{
    NSString *confirmation = [@{@"kid": @"Case-Sensitive-Key"} msidBase64UrlJson];
    NSArray<MSIDAuthenticationScheme *> *schemes = @[
        [MSIDAuthenticationScheme new],
        [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:@{
            MSID_OAUTH2_TOKEN_TYPE: @"Pop",
            MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation
        }],
        [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
            MSID_OAUTH2_TOKEN_TYPE: @"DPoP",
            MSID_OAUTH2_REQUEST_CONFIRMATION: confirmation
        }]
    ];

    for (MSIDAuthenticationScheme *scheme in schemes)
    {
        MSIDRequestParameters *parameters = [MSIDRequestParameters new];
        parameters.authScheme = scheme;
        parameters.target = @"primary.scope";
        MSIDRequestParameters *copied = [parameters copy];
        XCTAssertEqual(copied.authScheme.authScheme, scheme.authScheme);
        XCTAssertTrue([copied.authScheme isKindOfClass:scheme.class]);
        XCTAssertEqualObjects(copied.authScheme.schemeParameters, scheme.schemeParameters);

        copied.target = @"additional.scope";
        XCTAssertEqualObjects(copied.msidConfiguration.target, @"additional.scope");
        XCTAssertEqual(copied.msidConfiguration.authScheme.authScheme, scheme.authScheme);
        XCTAssertEqualObjects(copied.msidConfiguration.authScheme.schemeParameters, scheme.schemeParameters);
        XCTAssertEqualObjects(parameters.target, @"primary.scope");
        XCTAssertEqualObjects(parameters.msidConfiguration.target, @"primary.scope");
        XCTAssertEqual(parameters.authScheme.authScheme, scheme.authScheme);
        XCTAssertEqualObjects(parameters.authScheme.schemeParameters, scheme.schemeParameters);
    }
}

- (void)testAgeAssuranceTargetIdentifiers_whenClaimsChange_shouldRetainOperationSnapshot
{
    MSIDClaimsRequest *claims = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[@"target-mc"]}}} error:nil];
    MSIDRequestParameters *first = [MSIDRequestParameters new];
    first.claimsRequest = claims;
    MSIDRequestParameters *copy = [first copy];
    [claims claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo.additionalProperties = @[@"target-vg"];
    MSIDRequestParameters *second = [MSIDRequestParameters new];
    second.claimsRequest = claims;
    NSString *token = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], [@{@"xms_agvt": @"-mc"} msidBase64UrlJson]];
    XCTAssertTrue([first validateAgeAssuranceIdToken:token error:nil]);
    XCTAssertTrue([copy validateAgeAssuranceIdToken:token error:nil]);
    NSError *error = nil;
    XCTAssertFalse([second validateAgeAssuranceIdToken:token error:&error]);
    XCTAssertEqual(error.code, MSIDErrorAgeAssuranceTargetMismatch);
    XCTAssertEqualObjects(first.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"mc"]);
    XCTAssertEqualObjects(second.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"vg"]);
    XCTAssertEqualObjects([first.claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo.additionalProperties, @[@"target-mc"]);
    XCTAssertEqualObjects([copy.claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo.additionalProperties, @[@"target-mc"]);
}

- (void)testAgeAssuranceTargetIdentifiers_whenTargetStringsMutate_shouldRetainSnapshot
{
    NSMutableString *target = [@"target-mc" mutableCopy];
    MSIDClaimsRequest *claims = [[MSIDClaimsRequest alloc] initWithJSONDictionary:@{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[target]}}} error:nil];
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.claimsRequest = claims;
    [target setString:@"target-vg"];
    [claims removeClaimRequestWithName:@"xms_agvs" target:MSIDClaimsRequestTargetIdToken error:nil];
    XCTAssertEqualObjects(parameters.ageAssuranceTargetIdentifiers, [NSSet setWithObject:@"mc"]);
    XCTAssertEqualObjects([parameters.claimsRequest claimsRequestsForTarget:MSIDClaimsRequestTargetIdToken].firstObject.additionalInfo.additionalProperties, @[@"target-mc"]);
}

- (void)testAgeAssuranceTargetIdentifiers_whenTargetsAreAddedLater_shouldKeepOriginalOperationUntargeted
{
    MSIDClaimsRequest *claims = [MSIDClaimsRequest new];
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.claimsRequest = claims;
    MSIDIndividualClaimRequest *target = [[MSIDIndividualClaimRequest alloc] initWithName:@"xms_agvs"];
    target.additionalInfo = [MSIDIndividualClaimRequestAdditionalInfo new];
    target.additionalInfo.additionalProperties = @[@"target-mc"];
    [claims requestClaim:target forTarget:MSIDClaimsRequestTargetIdToken error:nil];
    XCTAssertFalse(parameters.claimsRequest.hasClaims);
    XCTAssertEqual(parameters.ageAssuranceTargetIdentifiers.count, 0);
    XCTAssertTrue([parameters validateAgeAssuranceIdToken:nil error:nil]);
    MSIDRequestParameters *copy = [parameters copy];
    NSString *namedReceipt = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], [@{@"xms_agvt": @"+mc"} msidBase64UrlJson]];
    NSString *allReceipt = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], [@{@"xms_agvt": @"-ALL"} msidBase64UrlJson]];
    XCTAssertFalse([parameters validateAgeAssuranceIdToken:namedReceipt error:nil]);
    XCTAssertFalse([copy validateAgeAssuranceIdToken:namedReceipt error:nil]);
    XCTAssertTrue([parameters validateAgeAssuranceIdToken:allReceipt error:nil]);
    XCTAssertTrue([copy validateAgeAssuranceIdToken:allReceipt error:nil]);
}

- (void)testAgeAssuranceTargetIdentifiers_whenRequestsAreConcurrent_shouldKeepTargetsIndependent
{
    NSArray *targets = @[@"mc", @"vg"];
    NSMutableArray<MSIDRequestParameters *> *requests = [NSMutableArray new];
    for (NSString *target in targets)
    {
        MSIDRequestParameters *parameters = [MSIDRequestParameters new];
        parameters.claimsRequest = [[MSIDClaimsRequest alloc] initWithJSONDictionary:
                                    @{@"id_token": @{@"xms_agvs": @{@"additionalProperties": @[[@"target-" stringByAppendingString:target]]}}} error:nil];
        [requests addObject:parameters];
    }
    dispatch_apply(targets.count, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t index) {
        NSString *matching = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], [@{@"xms_agvt": [@"-" stringByAppendingString:targets[index]]} msidBase64UrlJson]];
        NSString *other = [NSString stringWithFormat:@"%@.%@.", [@{} msidBase64UrlJson], [@{@"xms_agvt": [@"+" stringByAppendingString:targets[1 - index]]} msidBase64UrlJson]];
        XCTAssertTrue([requests[index] validateAgeAssuranceIdToken:matching error:nil]);
        XCTAssertFalse([requests[index] validateAgeAssuranceIdToken:other error:nil]);
    });
}


- (void )testInitParameters_withValidParameters_shouldInitReturnNonNil
{
    [self testInitParameters_withValidParameters_shouldInitReturnNonNil_withAuthScheme:[MSIDAuthenticationScheme new]];
    [self testInitParameters_withValidParameters_shouldInitReturnNonNil_withAuthScheme:[MSIDAuthenticationSchemePop new]];
    [self testInitParameters_withValidParameters_shouldInitReturnNonNil_withAuthScheme:[MSIDAuthenticationSchemeSshCert new]];
}

- (void)testInitParameters_withValidParameters_shouldInitReturnNonNil_withAuthScheme:(MSIDAuthenticationScheme *)authScheme
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:authScheme
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqualObjects(parameters.authority, authority);
    XCTAssertEqualObjects(parameters.redirectUri, @"myredirect");
    XCTAssertEqualObjects(parameters.clientId, @"myclient_id");
    XCTAssertEqualObjects(parameters.target, @"myscope1 myscope2");
    XCTAssertEqualObjects(parameters.oidcScope, @"openid offline_access profile");
    XCTAssertNotNil(parameters.correlationId);
    XCTAssertNotNil(parameters.telemetryRequestId);
    XCTAssertEqualObjects(parameters.logComponent, [MSIDVersion sdkName]);
    XCTAssertNotNil(parameters.appRequestMetadata);
    XCTAssertEqualObjects(parameters.intuneApplicationIdentifier, @"com.microsoft.mytest");
    XCTAssertEqualObjects(parameters.authScheme, authScheme);
}
- (void)testInitParameters_withIntersectingOIDCScopes_shouldFailAndReturnNil_withAuthScheme
{
    [self testInitParameters_withIntersectingOIDCScopes_shouldFailAndReturnNil_withAuthScheme:[MSIDAuthenticationScheme new]];
    [self testInitParameters_withIntersectingOIDCScopes_shouldFailAndReturnNil_withAuthScheme:[MSIDAuthenticationSchemePop new]];
    [self testInitParameters_withIntersectingOIDCScopes_shouldFailAndReturnNil_withAuthScheme:[MSIDAuthenticationSchemeSshCert new]];
}

- (void)testInitParameters_withIntersectingOIDCScopes_shouldFailAndReturnNil_withAuthScheme:(MSIDAuthenticationScheme *)authScheme
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", @"offline_access", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:authScheme
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];

    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidDeveloperParameter);
    XCTAssertNil(parameters);
}

- (void)testInitParameters_withClientIdAsScope_andAADAuthority_shouldFailAndReturnNil
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", @"myclient_id", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];

    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidDeveloperParameter);
    XCTAssertNil(parameters);
}

- (void)testInitParameters_withClientIdAsScope_andB2CAuthority_shouldInitReturnNonNil
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/tfp/contoso.com/B2C_1_Signin" b2cAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", @"myclient_id", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqualObjects(parameters.authority, authority);
    XCTAssertEqualObjects(parameters.redirectUri, @"myredirect");
    XCTAssertEqualObjects(parameters.clientId, @"myclient_id");
    XCTAssertEqualObjects(parameters.target, @"myscope1 myscope2 myclient_id");
    XCTAssertEqualObjects(parameters.oidcScope, @"openid offline_access profile");
    XCTAssertNotNil(parameters.correlationId);
    XCTAssertNotNil(parameters.telemetryRequestId);
    XCTAssertEqualObjects(parameters.logComponent, [MSIDVersion sdkName]);
    XCTAssertNotNil(parameters.appRequestMetadata);
}

- (void)testParameterValidation_withNoBypassRedirectUriValidation_andNilRedirectUri_shouldFail
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:nil
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    
    parameters.bypassRedirectURIValidation = false;
    BOOL result = [parameters validateParametersWithError:&error];
    
    XCTAssertNotNil(error);
    XCTAssertEqual(result, false);
    XCTAssertEqual(error.code, MSIDErrorInvalidDeveloperParameter);
}

- (void)testParameterValidation_withBypassRedirectUriValidation_andNilRedirectUri_shouldNotFail
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];

    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:nil
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    
    parameters.bypassRedirectURIValidation = true;
    BOOL result = [parameters validateParametersWithError:&error];
    
    XCTAssertNil(error);
    XCTAssertEqual(result, true);
}

- (void)testUpdateAppRequestMetadata_whenAccountIdIsNil_shouldNotChangeMetadata
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.appRequestMetadata = @{};
    
    [parameters updateAppRequestMetadata:nil];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(0, parameters.appRequestMetadata.count);
}

- (void)testUpdateAppRequestMetadata_whenAccountIdIsNotNil_shouldSetCSSHintWithId
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:nil homeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID];
    parameters.appRequestMetadata = @{};
    
    [parameters updateAppRequestMetadata:nil];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(1, parameters.appRequestMetadata.count);
    XCTAssertEqualObjects(parameters.appRequestMetadata[MSID_CCS_HINT_KEY], @"Oid:fedcba98-7654-3210-0000-000000000000@00000000-0000-1234-5678-90abcdefffff");
}

- (void)testUpdateAppRequestMetadata_whenAccountIdIsNilAndNewIdProvided_shouldSetCSSHintWithNewId
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.appRequestMetadata = @{};
    
    [parameters updateAppRequestMetadata:DEFAULT_TEST_HOME_ACCOUNT_ID];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(1, parameters.appRequestMetadata.count);
    XCTAssertEqualObjects(parameters.appRequestMetadata[MSID_CCS_HINT_KEY], @"Oid:fedcba98-7654-3210-0000-000000000000@00000000-0000-1234-5678-90abcdefffff");
}

- (void)testUpdateAppRequestMetadata_whenCSSHintIsNotNilAndNewCSSHintAvailable_shouldUpdateCSSHint
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.appRequestMetadata = @{MSID_CCS_HINT_KEY: @"UPN:user2@contoso.com"};
    
    [parameters updateAppRequestMetadata:DEFAULT_TEST_HOME_ACCOUNT_ID];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(1, parameters.appRequestMetadata.count);
    XCTAssertEqualObjects(parameters.appRequestMetadata[MSID_CCS_HINT_KEY], @"Oid:fedcba98-7654-3210-0000-000000000000@00000000-0000-1234-5678-90abcdefffff");
}

- (void)testUpdateAppRequestMetadata_whenCSSHintIsNotNilAndNewCSSHintIsNotAvailable_shouldDeleteCSSHint
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.appRequestMetadata = @{MSID_CCS_HINT_KEY: @"UPN:user2@contoso.com"};
    
    [parameters updateAppRequestMetadata:nil];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(0, parameters.appRequestMetadata.count);
}

- (void)testUpdateAppRequestMetadata_whenAccountIdIsNotNilAndNewIdProvided_shouldSetCSSHintWithNewId
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:nil homeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID];
    parameters.appRequestMetadata = @{};
    
    [parameters updateAppRequestMetadata:@"uid1.utid1"];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(1, parameters.appRequestMetadata.count);
    XCTAssertEqualObjects(parameters.appRequestMetadata[MSID_CCS_HINT_KEY], @"Oid:uid1@utid1");
}

- (void)testUpdateAppRequestMetadata_whenAccountIdContainsUpnOnly_shouldSetCSSHint
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:@"user2@contoso.com" homeAccountId:nil];
    parameters.appRequestMetadata = @{};
    
    [parameters updateAppRequestMetadata:nil];

    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    XCTAssertEqual(1, parameters.appRequestMetadata.count);
    XCTAssertEqualObjects(parameters.appRequestMetadata[MSID_CCS_HINT_KEY], @"UPN:user2@contoso.com");
}

- (void)testReverseNestedAuth_whenNoNestedAuthParametersPresent_shouldNotReverse
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    
    [parameters reverseNestedAuthParametersIfNeeded];
    
    XCTAssertEqualObjects(parameters.clientId, @"myclient_id");
    XCTAssertEqualObjects(parameters.redirectUri, @"myredirect");
    XCTAssertNil(parameters.nestedAuthBrokerClientId);
    XCTAssertNil(parameters.nestedAuthBrokerRedirectUri);
}

- (void)testReverseNestedAuth_whenNestedAuthParametersPresent_shouldReverse
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    
    parameters.nestedAuthBrokerClientId = @"nested_client_id";
    parameters.nestedAuthBrokerRedirectUri = @"brk-nested_redirect";
    
    [parameters reverseNestedAuthParametersIfNeeded];
    
    XCTAssertEqualObjects(parameters.clientId, @"nested_client_id");
    XCTAssertEqualObjects(parameters.redirectUri, @"brk-nested_redirect");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerClientId, @"myclient_id");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerRedirectUri, @"myredirect");
}

- (void)testReverseNestedAuth_whenNestedAuthParametersPresentCalledTwice_shouldReverseOnce
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", @"myscope2", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", @"offline_access", @"profile", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                              authScheme:[MSIDAuthenticationScheme new]
                                                                             redirectUri:@"myredirect"
                                                                                clientId:@"myclient_id"
                                                                                  scopes:scopes
                                                                              oidcScopes:oidcScopes
                                                                           correlationId:nil
                                                                          telemetryApiId:nil
                                                                     intuneAppIdentifier:@"com.microsoft.mytest"
                                                                             requestType:MSIDRequestLocalType
                                                                                   error:&error];
    
    parameters.nestedAuthBrokerClientId = @"nested_client_id";
    parameters.nestedAuthBrokerRedirectUri = @"brk-nested_redirect";
        
    [parameters reverseNestedAuthParametersIfNeeded];
    // Call again
    [parameters reverseNestedAuthParametersIfNeeded];
    
    XCTAssertEqualObjects(parameters.clientId, @"nested_client_id");
    XCTAssertEqualObjects(parameters.redirectUri, @"brk-nested_redirect");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerClientId, @"myclient_id");
    XCTAssertEqualObjects(parameters.nestedAuthBrokerRedirectUri, @"myredirect");
}

#pragma mark - setCloudAuthorityWithCloudHostName

- (void)testSetCloudAuthorityWithCloudHostName_whenKnownPublicCloudHost_shouldSetCloudAuthority
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:nil
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    [parameters setCloudAuthorityWithCloudHostName:@"login.microsoftonline.com"];

    XCTAssertNotNil(parameters.cloudAuthority);
    XCTAssertEqualObjects(parameters.cloudAuthority.environment, @"login.microsoftonline.com");
}

- (void)testSetCloudAuthorityWithCloudHostName_whenKnownSovereignCloudHost_shouldSetCloudAuthority
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:nil
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    [parameters setCloudAuthorityWithCloudHostName:@"login.microsoftonline.de"];

    XCTAssertNotNil(parameters.cloudAuthority);
    XCTAssertEqualObjects(parameters.cloudAuthority.environment, @"login.microsoftonline.de");
}

- (void)testSetCloudAuthorityWithCloudHostName_whenUnknownHost_shouldNotSetCloudAuthority
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:nil
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    [parameters setCloudAuthorityWithCloudHostName:@"unknown-host.example.com"];

    XCTAssertNil(parameters.cloudAuthority);
}

- (void)testSetCloudAuthorityWithCloudHostName_whenNilHost_shouldNotSetCloudAuthority
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:nil
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    [parameters setCloudAuthorityWithCloudHostName:nil];

    XCTAssertNil(parameters.cloudAuthority);
}

- (void)testSetCloudAuthorityWithCloudHostName_whenBlankHost_shouldNotSetCloudAuthority
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:nil
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    [parameters setCloudAuthorityWithCloudHostName:@"   "];

    XCTAssertNil(parameters.cloudAuthority);
}

- (void)testSetCloudAuthorityWithCloudHostName_whenUnknownHostAndCorrelationIdAvailable_shouldRecordExecutionFlowTag
{
    MSIDAuthority *authority = [@"https://login.microsoftonline.com/common" aadAuthority];
    NSOrderedSet *scopes = [NSOrderedSet orderedSetWithObjects:@"myscope1", nil];
    NSOrderedSet *oidcScopes = [NSOrderedSet orderedSetWithObjects:@"openid", nil];
    NSUUID *correlationId = [NSUUID new];
    NSError *error = nil;
    MSIDRequestParameters *parameters = [[MSIDRequestParameters alloc] initWithAuthority:authority
                                                                          authScheme:[MSIDAuthenticationScheme new]
                                                                         redirectUri:@"myredirect"
                                                                            clientId:@"myclient_id"
                                                                              scopes:scopes
                                                                          oidcScopes:oidcScopes
                                                                       correlationId:correlationId
                                                                      telemetryApiId:nil
                                                                 intuneAppIdentifier:@"com.microsoft.mytest"
                                                                         requestType:MSIDRequestLocalType
                                                                               error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);

    MSIDExecutionFlowRegister(parameters.correlationId);

    [parameters setCloudAuthorityWithCloudHostName:@"unknown-host.example.com"];

    XCTAssertNil(parameters.cloudAuthority);

    XCTestExpectation *flowExpectation = [self expectationWithDescription:@"execution flow should record the ignored cloud host tag"];
    MSIDExecutionFlowRetrieve(parameters.correlationId, nil, YES, ^(NSString * _Nullable executionFlow) {
        XCTAssertNotNil(executionFlow);
        XCTAssertTrue([executionFlow containsString:MSIDStringFromCloudInstanceHostNameTag(MSIDCloudInstanceHostNameIgnoredTag)], @"Flow should record the ignored cloud host tag");
        [flowExpectation fulfill];
    });
    [self waitForExpectationsWithTimeout:1 handler:nil];
}

@end
