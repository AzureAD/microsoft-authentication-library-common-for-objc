//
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
#import "MSIDLocalSPATokenAcquirer.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDAADAuthority.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDDefaultSilentTokenRequest.h"
#import "MSIDTokenResult.h"
#import "MSIDAccount.h"
#import "MSIDError.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"

@interface MSIDLocalSPASilentRequestMock : MSIDDefaultSilentTokenRequest

@property (nonatomic, nullable) MSIDTokenResult *result;
@property (nonatomic, nullable) NSError *error;

@end

@implementation MSIDLocalSPASilentRequestMock

- (void)executeRequestWithCompletion:(MSIDRequestCompletionBlock)completionBlock
{
    completionBlock(self.result, self.error);
}

@end

@interface MSIDLocalSPATokenAcquirerTests : XCTestCase

@property (nonatomic, nullable) MSIDLocalSPASilentRequestMock *silentRequest;
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlightProvider;

@end

@implementation MSIDLocalSPATokenAcquirerTests

- (void)setUp
{
    [super setUp];
    self.previousFlightProvider = MSIDFlightManager.sharedInstance.flightProvider;
}

- (void)tearDown
{
    MSIDFlightManager.sharedInstance.flightProvider = self.previousFlightProvider;
    [super tearDown];
}

- (MSIDBrowserNativeMessageGetTokenRequest *)request
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [MSIDBrowserNativeMessageGetTokenRequest new];
    request.clientId = @"00000000-0000-0000-0000-000000000001";
    request.redirectUri = @"brk-com.microsoft.test://auth";
    request.authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common"]
                                                    rawTenant:nil
                                                      context:nil
                                                        error:nil];
    request.scopes = @"user.read";
    request.loginHint = @"user@contoso.com";
    request.accountId = [[MSIDAccountIdentifier alloc] initWithDisplayableId:request.loginHint
                                                              homeAccountId:@"uid.utid"];
    return request;
}

- (MSIDLocalSPATokenAcquirer *)acquirerWithResult:(MSIDTokenResult *)result error:(NSError *)error
{
    return [[MSIDLocalSPATokenAcquirer alloc]
            initWithSilentTokenRequestProvider:^MSIDDefaultSilentTokenRequest *(__unused MSIDInteractiveTokenRequestParameters *parameters,
                                                                                __unused id<MSIDRequestContext> context) {
        self.silentRequest = [MSIDLocalSPASilentRequestMock new];
        self.silentRequest.result = result;
        self.silentRequest.error = error;
        return self.silentRequest;
    }];
}

- (MSIDInteractiveTokenRequestParameters *)parametersWithAcquirer:(MSIDLocalSPATokenAcquirer *)acquirer
{
    NSError *error = nil;
    MSIDInteractiveTokenRequestParameters *parameters =
    [acquirer requestParametersForRequest:[self request] context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parameters);
    return parameters;
}

- (void)testRequestParametersForRequest_whenLocalBackend_shouldRequestAppBoundToken
{
    MSIDLocalSPATokenAcquirer *acquirer = [MSIDLocalSPATokenAcquirer new];
    MSIDInteractiveTokenRequestParameters *parameters = [self parametersWithAcquirer:acquirer];
    XCTAssertEqual(parameters.requestType, MSIDRequestBrokeredType);
    XCTAssertTrue(parameters.isBoundAppRefreshTokenRequested);
    XCTAssertEqualObjects(parameters.accountIdentifier.homeAccountId, @"uid.utid");
}

- (void)testAcquireSilent_whenEngineReturnsUsername_shouldUseExpectedFallbackAndRequireBoundRefreshToken
{
    MSIDTokenResult *result = [MSIDTokenResult new];
    result.account = [MSIDAccount new];
    result.account.username = @"";
    MSIDLocalSPATokenAcquirer *acquirer = [self acquirerWithResult:result error:nil];
    __block MSIDSPATokenAcquisitionResult *outcome = nil;
    __block NSError *acquisitionError = nil;
    [acquirer acquireSilentWithParameters:[self parametersWithAcquirer:acquirer]
                                  request:[self request]
                                  context:nil
                          completionBlock:^(MSIDSPATokenAcquisitionResult *resultOutcome, NSError *error) {
        outcome = resultOutcome;
        acquisitionError = error;
    }];
    XCTAssertNil(acquisitionError);
    XCTAssertEqualObjects(outcome.fallbackRequestAccountUpn, @"user@contoso.com");
    XCTAssertTrue(self.silentRequest.requiresBoundRefreshToken);
    result.account.username = @"cached@contoso.com";
    [acquirer acquireSilentWithParameters:[self parametersWithAcquirer:acquirer] request:[self request] context:nil
                          completionBlock:^(MSIDSPATokenAcquisitionResult *resultOutcome, __unused NSError *error) { outcome = resultOutcome; }];
    XCTAssertEqualObjects(outcome.fallbackRequestAccountUpn, @"cached@contoso.com");
}

- (void)testAcquireSilent_whenEngineFails_shouldReturnOriginalError
{
    NSError *engineError = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerOauth,
                                           @"Server rejected the request.", nil, nil, nil, nil, nil, NO);
    MSIDLocalSPATokenAcquirer *acquirer = [self acquirerWithResult:nil error:engineError];
    __block NSError *acquisitionError = nil;
    [acquirer acquireSilentWithParameters:[self parametersWithAcquirer:acquirer]
                                  request:[self request]
                                  context:nil
                          completionBlock:^(__unused MSIDSPATokenAcquisitionResult *outcome, NSError *error) {
        acquisitionError = error;
    }];
    XCTAssertEqual(acquisitionError, engineError);
}

- (void)testAcquireSilent_whenBARTRedemptionFails_shouldRequireInteractionWithoutRegularRTFallback
{
    NSError *bartError = MSIDCreateError(MSIDErrorDomain, MSIDErrorBoundAppRefreshTokenRedemptionError,
                                         @"BART redemption failed.", nil, nil, nil, nil, nil, YES);
    MSIDLocalSPATokenAcquirer *acquirer = [self acquirerWithResult:nil error:bartError];
    __block NSError *acquisitionError = nil;
    [acquirer acquireSilentWithParameters:[self parametersWithAcquirer:acquirer]
                                  request:[self request]
                                  context:nil
                          completionBlock:^(__unused MSIDSPATokenAcquisitionResult *outcome, NSError *error) {
        acquisitionError = error;
    }];
    XCTAssertEqualObjects(acquisitionError.domain, MSIDErrorDomain);
    XCTAssertEqual(acquisitionError.code, MSIDErrorInteractionRequired);
    XCTAssertEqual(acquisitionError.userInfo[NSUnderlyingErrorKey], bartError);
}

- (void)testAcquireSilent_whenCacheUnavailable_shouldReturnInteractionRequired
{
    MSIDLocalSPATokenAcquirer *acquirer = [[MSIDLocalSPATokenAcquirer alloc]
        initWithSilentTokenRequestProvider:^MSIDDefaultSilentTokenRequest *(__unused MSIDInteractiveTokenRequestParameters *parameters,
                                                                            __unused id<MSIDRequestContext> context) {
        return nil;
    }];
    __block NSError *acquisitionError = nil;
    [acquirer acquireSilentWithParameters:[self parametersWithAcquirer:acquirer]
                                  request:[self request]
                                  context:nil
                          completionBlock:^(__unused MSIDSPATokenAcquisitionResult *outcome, NSError *error) {
        acquisitionError = error;
    }];
    XCTAssertEqualObjects(acquisitionError.domain, MSIDErrorDomain);
    XCTAssertEqual(acquisitionError.code, MSIDErrorInteractionRequired);
}

- (void)testAcquireInteractive_whenNotImplemented_shouldReturnInteractionRequired
{
    MSIDLocalSPATokenAcquirer *acquirer = [MSIDLocalSPATokenAcquirer new];
    __block NSError *acquisitionError = nil;
    [acquirer acquireInteractiveWithParameters:[self parametersWithAcquirer:acquirer]
                                       request:[self request]
                                       context:nil
                               completionBlock:^(__unused MSIDSPATokenAcquisitionResult *outcome, NSError *error) {
        acquisitionError = error;
    }];
    XCTAssertEqual(acquisitionError.code, MSIDErrorInteractionRequired);
}

- (void)testDPoPParameters_whenAcquisitionParityIsAbsentOffOrOn_shouldPreserveLocalAdmissionPolicy
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.request;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDLocalSPATokenAcquirer *acquirer = [MSIDLocalSPATokenAcquirer new];
    for (NSDictionary *flights in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @NO},
                                    @{MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES}])
    {
        MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
        provider.boolForKeyContainer = flights;
        MSIDFlightManager.sharedInstance.flightProvider = provider;
        NSError *error = nil;
        MSIDInteractiveTokenRequestParameters *parameters = [acquirer requestParametersForRequest:request context:nil error:&error];
        if ([flights[MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY] boolValue])
        {
            XCTAssertNotNil(parameters);
            XCTAssertNil(error);
            XCTAssertEqual(parameters.authScheme, request.authScheme);
        }
        else
        {
            XCTAssertNil(parameters);
            XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        }
    }
}

- (void)testDPoPServiceError_whenWrappedByBARTRedemption_shouldRemainTerminalAndPreserveUnderlyingError
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.request;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    for (NSString *protocolError in @[@"invalid_dpop_proof", @"use_dpop_nonce", @"binding_mismatch"])
    {
        NSError *original = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse,
                                             @"Issuer rejected the request.", protocolError, nil, nil, nil,
                                             @{MSIDHTTPHeadersKey: @{@"DPoP-Nonce": @"issuer-nonce"}}, NO);
        NSError *wrapped = MSIDCreateError(MSIDErrorDomain, MSIDErrorBoundAppRefreshTokenRedemptionError,
                                            @"BART redemption failed.", protocolError, nil, original, nil, nil, NO);
        MSIDLocalSPATokenAcquirer *acquirer = [self acquirerWithResult:nil error:wrapped];
        MSIDInteractiveTokenRequestParameters *parameters = [MSIDInteractiveTokenRequestParameters new];
        parameters.authScheme = request.authScheme;
        __block NSUInteger completions = 0;
        [acquirer acquireSilentWithParameters:parameters request:request context:nil
                              completionBlock:^(MSIDSPATokenAcquisitionResult *result, NSError *error)
        {
            completions++;
            XCTAssertNil(result);
            XCTAssertEqual(error, original);
        }];
        XCTAssertEqual(completions, 1U);
    }
}

- (void)testDPoPServiceError_whenAnAdditionalResultExists_shouldNotReturnSuccess
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.request;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDInteractiveTokenRequestParameters *parameters = [MSIDInteractiveTokenRequestParameters new];
    parameters.authScheme = request.authScheme;
    NSError *original = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse,
                                          @"Invalid binding.", nil, nil, nil, nil, nil, NO);
    MSIDLocalSPATokenAcquirer *acquirer = [self acquirerWithResult:[MSIDTokenResult new] error:original];
    __block NSUInteger completions = 0;
    [acquirer acquireSilentWithParameters:parameters request:request context:nil
                          completionBlock:^(MSIDSPATokenAcquisitionResult *result, NSError *error)
    {
        completions++;
        XCTAssertNil(result);
        XCTAssertEqual(error, original);
    }];
    XCTAssertEqual(completions, 1U);
}

@end
