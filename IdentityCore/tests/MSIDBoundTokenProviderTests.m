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
#import "MSIDBoundTokenProvider.h"
#import "MSIDBrowserNativeMessageGetTokenRequest.h"
#import "MSIDInteractiveTokenRequestParameters+BrowserNativeMessageGetToken.h"
#import "MSIDInteractiveTokenRequestParameters.h"
#import "MSIDSPATokenAcquisitionResult.h"
#import "MSIDTokenResult.h"
#import "MSIDAccessToken.h"
#import "MSIDAccount.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDAADAuthority.h"
#import "MSIDError.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"

@interface MSIDSPATokenAcquirerMock : NSObject <MSIDSPATokenAcquiring>

@property (nonatomic) NSUInteger silentCallCount;
@property (nonatomic) NSUInteger interactiveCallCount;
@property (nonatomic) NSUInteger parameterCallCount;
@property (nonatomic, nullable) NSError *parametersError;
@property (nonatomic, nullable) MSIDSPATokenAcquisitionResult *silentOutcome;
@property (nonatomic, nullable) NSError *silentError;
@property (nonatomic, nullable) MSIDSPATokenAcquisitionResult *interactiveOutcome;
@property (nonatomic, nullable) NSError *interactiveError;
@property (nonatomic) BOOL deferSilentCompletion;
@property (nonatomic, copy) MSIDSPATokenAcquirerCompletionBlock pendingCompletion;

@end

@implementation MSIDSPATokenAcquirerMock

- (nullable MSIDInteractiveTokenRequestParameters *)requestParametersForRequest:(MSIDBrowserNativeMessageGetTokenRequest *)request
                                                                        context:(nullable id<MSIDRequestContext>)context
                                                                          error:(NSError *_Nullable __autoreleasing *_Nullable)error
{
    self.parameterCallCount++;
    if (self.parametersError)
    {
        if (error) *error = self.parametersError;
        return nil;
    }

    return [MSIDInteractiveTokenRequestParameters msidParametersWithGetTokenRequest:request
                                                                       requestType:MSIDRequestBrokeredType
                                                     boundAppRefreshTokenRequested:YES
                                                             correlationIdOverride:context.correlationId
                                                                             error:error];
}

- (void)acquireSilentWithParameters:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                            request:(__unused MSIDBrowserNativeMessageGetTokenRequest *)request
                            context:(nullable __unused id<MSIDRequestContext>)context
                    completionBlock:(MSIDSPATokenAcquirerCompletionBlock)completionBlock
{
    self.silentCallCount++;
    if (self.deferSilentCompletion)
    {
        self.pendingCompletion = completionBlock;
        return;
    }
    completionBlock(self.silentOutcome, self.silentError);
}

- (void)acquireInteractiveWithParameters:(__unused MSIDInteractiveTokenRequestParameters *)parameters
                                request:(__unused MSIDBrowserNativeMessageGetTokenRequest *)request
                                context:(nullable __unused id<MSIDRequestContext>)context
                        completionBlock:(MSIDSPATokenAcquirerCompletionBlock)completionBlock
{
    self.interactiveCallCount++;
    completionBlock(self.interactiveOutcome, self.interactiveError);
}

@end

@interface MSIDBoundTokenProviderTests : XCTestCase
@property (nonatomic) id<MSIDFlightManagerInterface> previousFlightProvider;
@end

@implementation MSIDBoundTokenProviderTests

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

- (void)enableBrowserDPoP
{
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                    MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = provider;
}

- (MSIDBrowserNativeMessageGetTokenRequest *)validRequest
{
    MSIDBrowserNativeMessageGetTokenRequest *request = [MSIDBrowserNativeMessageGetTokenRequest new];
    request.clientId = @"00000000-0000-0000-0000-000000000001";
    request.redirectUri = @"brk-com.microsoft.test://auth";
    request.authority = [[MSIDAADAuthority alloc] initWithURL:[NSURL URLWithString:@"https://login.microsoftonline.com/common"]
                                                    rawTenant:nil
                                                      context:nil
                                                        error:nil];
    request.scopes = @"user.read";
    request.state = @"test-state";
    request.prompt = MSIDPromptTypeDefault;
    request.canShowUI = YES;
    request.loginHint = @"user@contoso.com";
    request.accountId = [[MSIDAccountIdentifier alloc] initWithDisplayableId:request.loginHint
                                                              homeAccountId:@"uid.utid"];
    return request;
}

- (MSIDSPATokenAcquisitionResult *)successfulOutcome
{
    MSIDAccessToken *accessToken = [MSIDAccessToken new];
    accessToken.accessToken = @"access-token";
    accessToken.tokenType = @"Bearer";
    accessToken.scopes = [NSOrderedSet orderedSetWithObject:@"user.read"];
    MSIDAccount *account = [MSIDAccount new];
    account.username = @"user@contoso.com";
    account.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:account.username
                                                                      homeAccountId:@"uid.utid"];
    MSIDTokenResult *tokenResult = [MSIDTokenResult new];
    tokenResult.accessToken = accessToken;
    tokenResult.account = account;
    MSIDSPATokenAcquisitionResult *outcome = [MSIDSPATokenAcquisitionResult new];
    outcome.tokenResult = tokenResult;
    outcome.fallbackRequestAccountUpn = account.username;
    return outcome;
}

- (NSDictionary *)payloadFromResponse:(NSString *)response
{
    NSData *data = [response dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error = nil;
    id payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
    XCTAssertNotNil(payload, @"Failed to parse response JSON: %@", error);
    XCTAssertTrue([payload isKindOfClass:NSDictionary.class]);
    return [payload isKindOfClass:NSDictionary.class] ? payload : nil;
}

- (void)testAcquireBoundToken_whenSilentSucceeds_shouldReturnBrowserResponse
{
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.silentOutcome = [self successfulOutcome];
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSString *response = nil;
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:[self validRequest]
                                   context:nil
                           completionBlock:^(NSString *result, NSError *error) {
        response = result;
        responseError = error;
    }];
    NSDictionary *payload = [self payloadFromResponse:response];
    XCTAssertNil(responseError);
    XCTAssertEqual(acquirer.silentCallCount, 1);
    XCTAssertEqual(acquirer.interactiveCallCount, 0);
    XCTAssertEqualObjects(payload[@"access_token"], @"access-token");
    XCTAssertEqualObjects(payload[@"account"][@"userName"], @"user@contoso.com");
    XCTAssertEqualObjects(payload[@"state"], @"test-state");
}

- (void)testAcquireBoundToken_whenPromptRequiresUI_shouldUseInteractiveBackend
{
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.interactiveOutcome = [self successfulOutcome];
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    MSIDBrowserNativeMessageGetTokenRequest *request = [self validRequest];
    request.prompt = MSIDPromptTypeSelectAccount;
    __block NSString *response = nil;
    [provider acquireBoundTokenWithRequest:request
                                   context:nil
                           completionBlock:^(NSString *result, __unused NSError *error) {
        response = result;
    }];
    XCTAssertEqual(acquirer.silentCallCount, 0);
    XCTAssertEqual(acquirer.interactiveCallCount, 1);
    XCTAssertEqualObjects([self payloadFromResponse:response][@"access_token"], @"access-token");
}

- (void)testAcquireBoundToken_whenSilentRequiresInteraction_shouldFallbackOnce
{
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.silentError = MSIDCreateError(MSIDErrorDomain, MSIDErrorInteractionRequired,
                                           @"Interaction required.", nil, nil, nil, nil, nil, YES);
    acquirer.interactiveOutcome = [self successfulOutcome];
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSString *response = nil;
    [provider acquireBoundTokenWithRequest:[self validRequest]
                                   context:nil
                           completionBlock:^(NSString *result, __unused NSError *error) {
        response = result;
    }];
    XCTAssertEqual(acquirer.silentCallCount, 1);
    XCTAssertEqual(acquirer.interactiveCallCount, 1);
    XCTAssertNotNil(response);
}

- (void)testAcquireBoundToken_whenDPoPCacheMisses_shouldHonorPromptAndUIWithoutChangingBackendContract
{
    [self enableBrowserDPoP];
    for (NSNumber *canShowUI in @[@NO, @YES])
    {
        for (NSNumber *prompt in @[@(MSIDPromptTypeDefault), @(MSIDPromptTypeNever), @(MSIDPromptTypeSelectAccount)])
        {
            MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
            request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
                initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
            request.canShowUI = canShowUI.boolValue;
            request.prompt = prompt.integerValue;
            MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
            acquirer.silentError = MSIDCreateError(MSIDErrorDomain, MSIDErrorInteractionRequired, @"Ordinary cache miss.", nil, nil, nil, nil, nil, NO);
            acquirer.interactiveOutcome = self.successfulOutcome;
            acquirer.interactiveOutcome.tokenResult.accessToken = request.authScheme.accessToken;
            acquirer.interactiveOutcome.tokenResult.accessToken.accessToken = @"matching-ui-dpop-token";
            MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
            BOOL permitsUI = canShowUI.boolValue && request.prompt != MSIDPromptTypeNever;
            __block NSUInteger completions = 0;
            [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
            {
                completions++;
                if (permitsUI)
                {
                    XCTAssertNil(error);
                    XCTAssertEqualObjects([self payloadFromResponse:response][@"access_token"], @"matching-ui-dpop-token");
                    XCTAssertEqualObjects([self payloadFromResponse:response][@"token_type"], @"DPoP");
                }
                else
                {
                    XCTAssertNil(response);
                    XCTAssertEqual(error.code, MSIDErrorInteractionRequired);
                    NSString *status = request.prompt == MSIDPromptTypeNever ? @"USER_INTERACTION_REQUIRED" : @"UI_NOT_ALLOWED";
                    XCTAssertEqualObjects(error.userInfo[@"MSALBrowserNativeMessageErrorStatus"], status);
                }
            }];
            XCTAssertEqual(completions, 1U);
            XCTAssertEqual(acquirer.silentCallCount, request.prompt == MSIDPromptTypeSelectAccount ? 0U : 1U);
            XCTAssertEqual(acquirer.interactiveCallCount, permitsUI ? 1U : 0U);
            if (permitsUI)
            {
                acquirer.interactiveOutcome = nil;
                NSError *unsupported = MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality,
                                                         @"The existing backend does not implement interaction.", nil, nil, nil, nil, nil, NO);
                acquirer.interactiveError = unsupported;
                [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
                {
                    completions++;
                    XCTAssertNil(response);
                    XCTAssertEqual(error, unsupported);
                }];
                XCTAssertEqual(completions, 2U);
            }
        }
    }
}

- (void)testAcquireBoundToken_whenUIIsBlocked_shouldReturnInteractionRequired
{
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.silentError = MSIDCreateError(MSIDErrorDomain, MSIDErrorInteractionRequired,
                                           @"Interaction required.", nil, nil, nil, nil, nil, YES);
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    MSIDBrowserNativeMessageGetTokenRequest *request = [self validRequest];
    request.canShowUI = NO;
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:request
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(acquirer.silentCallCount, 1);
    XCTAssertEqual(acquirer.interactiveCallCount, 0);
    XCTAssertEqual(responseError.code, MSIDErrorInteractionRequired);
    XCTAssertEqualObjects(responseError.userInfo[@"MSALBrowserNativeMessageErrorStatus"], @"UI_NOT_ALLOWED");
    XCTAssertEqual(responseError.userInfo[NSUnderlyingErrorKey], acquirer.silentError);
    request.prompt = MSIDPromptTypeNever;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqualObjects(responseError.userInfo[@"MSALBrowserNativeMessageErrorStatus"], @"USER_INTERACTION_REQUIRED");
}

- (void)testAcquireBoundToken_whenSilentFailsHard_shouldReturnOriginalError
{
    NSError *silentError = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerOauth,
                                           @"Server error.", nil, nil, nil, nil, nil, NO);
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.silentError = silentError;
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:[self validRequest]
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(responseError, silentError);
    XCTAssertEqual(acquirer.interactiveCallCount, 0);
}

- (void)testAcquireBoundToken_whenParameterMappingFails_shouldReturnDeveloperError
{
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.parametersError = MSIDCreateError(MSIDErrorDomain, MSIDErrorInvalidInternalParameter,
                                               @"Mapping failed.", nil, nil, nil, nil, nil, NO);
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:[self validRequest]
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(responseError.code, MSIDErrorInvalidDeveloperParameter);
    XCTAssertEqual(responseError.userInfo[NSUnderlyingErrorKey], acquirer.parametersError);
}

- (void)testAcquireBoundToken_whenRequestIsNil_shouldReturnInvalidInternalParameter
{
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:[MSIDSPATokenAcquirerMock new]];
    MSIDBrowserNativeMessageGetTokenRequest *nilRequest = nil;
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:nilRequest
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(responseError.code, MSIDErrorInvalidInternalParameter);
}

- (void)testAcquireBoundToken_whenClientIdIsMissing_shouldReturnInvalidDeveloperParameter
{
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:[MSIDSPATokenAcquirerMock new]];
    MSIDBrowserNativeMessageGetTokenRequest *request = [self validRequest];
    request.clientId = @"";
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:request
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(responseError.code, MSIDErrorInvalidDeveloperParameter);
}

- (void)testAcquireBoundToken_whenRedirectUriIsMissing_shouldReturnInvalidDeveloperParameter
{
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:[MSIDSPATokenAcquirerMock new]];
    MSIDBrowserNativeMessageGetTokenRequest *request = [self validRequest];
    request.redirectUri = @"";
    __block NSError *responseError = nil;
    [provider acquireBoundTokenWithRequest:request
                                   context:nil
                           completionBlock:^(__unused NSString *result, NSError *error) {
        responseError = error;
    }];
    XCTAssertEqual(responseError.code, MSIDErrorInvalidDeveloperParameter);
}

- (void)testAcquireBoundToken_whenDPoPResultHasWrongTypeOrKey_shouldFailOnceWithoutInteractiveFallback
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    for (NSDictionary *binding in @[@{@"type": @"Bearer", @"key": @"Key-X"},
                                    @{@"type": @"Pop", @"key": @"Key-X"},
                                    @{@"type": @"DPoP", @"key": @"key-x"},
                                    @{@"type": @"DPoP", @"key": @""}])
    {
        MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
        acquirer.silentOutcome = self.successfulOutcome;
        acquirer.silentOutcome.tokenResult.accessToken = request.authScheme.accessToken;
        acquirer.silentOutcome.tokenResult.accessToken.accessToken = @"raw-access-token";
        acquirer.silentOutcome.tokenResult.accessToken.tokenType = binding[@"type"];
        acquirer.silentOutcome.tokenResult.accessToken.kid = binding[@"key"];
        MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
        __block NSUInteger completions = 0;
        [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
        {
            completions++;
            XCTAssertNil(response);
            XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertEqual(acquirer.interactiveCallCount, 0U);
    }
}

- (void)testAcquireBoundToken_whenDPoPGateIsOff_shouldNotInvokeAnyAcquirer
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    for (NSDictionary *values in @[@{MSID_FLIGHT_ENABLE_DPOP: @YES},
                                   @{MSID_FLIGHT_ENABLE_DPOP: @YES, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @NO},
                                   @{MSID_FLIGHT_ENABLE_DPOP: @YES, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
                                     MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES}])
    {
        flights.boolForKeyContainer = values;
        MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
        MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
        __block NSUInteger completions = 0;
        [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
        {
            completions++;
            XCTAssertNil(response);
            XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertEqual(acquirer.silentCallCount, 0U);
        XCTAssertEqual(acquirer.interactiveCallCount, 0U);
    }
}

- (void)testAcquireBoundToken_whenCoreMasterIsAbsentOrOff_shouldRejectBeforeMappingOrAcquisition
{
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    for (NSDictionary *master in @[@{}, @{MSID_FLIGHT_ENABLE_DPOP: @NO}])
    {
        NSMutableDictionary *values = [@{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
                                         MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES} mutableCopy];
        [values addEntriesFromDictionary:master];
        flights.boolForKeyContainer = values;
        for (NSNumber *prompt in @[@(MSIDPromptTypeDefault), @(MSIDPromptTypeLogin)])
        {
            request.prompt = prompt.integerValue;
            MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
            acquirer.silentOutcome = self.successfulOutcome;
            acquirer.silentOutcome.tokenResult.accessToken = request.authScheme.accessToken;
            acquirer.silentOutcome.tokenResult.accessToken.accessToken = @"cached-token-must-not-be-returned";
            MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
            __block NSUInteger completions = 0;
            [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
            {
                completions++;
                XCTAssertNil(response);
                XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
                XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
                XCTAssertEqualObjects(error.userInfo[MSIDOAuthErrorKey], MSID_DPOP_DISABLED_ERROR);
            }];
            XCTAssertEqual(completions, 1U);
            XCTAssertEqual(acquirer.parameterCallCount, 0U);
            XCTAssertEqual(acquirer.silentCallCount, 0U);
            XCTAssertEqual(acquirer.interactiveCallCount, 0U);
            XCTAssertEqual(request.authScheme.class, MSIDAuthenticationSchemeDPoP.class);
            XCTAssertEqualObjects(request.authScheme.tokenEndpointParameters[@"req_cnf"], @"eyJraWQiOiJLZXktWCJ9");
        }
    }
}

- (void)testAcquireBoundToken_whenMasterTurnsOffAfterAdmission_shouldFinishNormalValidation
{
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES,
                                    MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
                                    MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.deferSilentCompletion = YES;
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSUInteger completions = 0;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(error);
        XCTAssertEqualObjects([self payloadFromResponse:response][@"access_token"], @"admitted-raw-token");
        XCTAssertEqualObjects([self payloadFromResponse:response][@"token_type"], @"DPoP");
    }];
    XCTAssertEqual(completions, 0U);
    XCTAssertEqual(acquirer.silentCallCount, 1U);
    NSMutableDictionary *disabledFlights = [flights.boolForKeyContainer mutableCopy];
    disabledFlights[MSID_FLIGHT_ENABLE_DPOP] = @NO;
    flights.boolForKeyContainer = disabledFlights;
    MSIDSPATokenAcquisitionResult *outcome = self.successfulOutcome;
    outcome.tokenResult.accessToken = request.authScheme.accessToken;
    outcome.tokenResult.accessToken.accessToken = @"admitted-raw-token";
    acquirer.pendingCompletion(outcome, nil);
    XCTAssertEqual(completions, 1U);
    XCTAssertEqual(acquirer.interactiveCallCount, 0U);
}

- (void)testAcquireBoundToken_whenDPoPServiceRejectsProofOrBinding_shouldPreserveTerminalErrorAndPermitNextRequest
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    for (NSString *protocolError in @[@"invalid_dpop_proof", @"use_dpop_nonce", @"binding_mismatch"])
    {
        acquirer.silentError = MSIDCreateError(MSIDErrorDomain, MSIDErrorServerInvalidResponse,
                                                @"Issuer rejected the request.", protocolError, nil, nil, nil,
                                                @{MSIDHTTPHeadersKey: @{@"DPoP-Nonce": @"issuer-nonce"}}, NO);
        __block NSUInteger completions = 0;
        [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
        {
            completions++;
            XCTAssertNil(response);
            XCTAssertEqual(error, acquirer.silentError);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertEqual(acquirer.interactiveCallCount, 0U);
    }
    acquirer.silentError = nil;
    acquirer.silentOutcome = self.successfulOutcome;
    acquirer.silentOutcome.tokenResult.accessToken = request.authScheme.accessToken;
    acquirer.silentOutcome.tokenResult.accessToken.accessToken = @"unchanged.raw-token";
    __block NSUInteger completions = 0;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(error);
        XCTAssertEqualObjects([self payloadFromResponse:response][@"access_token"], @"unchanged.raw-token");
        XCTAssertEqualObjects([self payloadFromResponse:response][@"token_type"], @"DPoP");
    }];
    XCTAssertEqual(completions, 1U);
}

- (void)testAcquireBoundToken_whenDPoPRequestMutatesDuringAcquisition_shouldValidateAgainstSavedScheme
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.deferSilentCompletion = YES;
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSUInteger completions = 0;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(response);
        XCTAssertEqual(error.code, MSIDErrorServerInvalidResponse);
    }];
    XCTAssertEqual(completions, 0U);
    MSIDSPATokenAcquisitionResult *outcome = self.successfulOutcome;
    outcome.tokenResult.accessToken = request.authScheme.accessToken;
    outcome.tokenResult.accessToken.accessToken = @"raw-access-token";
    outcome.tokenResult.accessToken.kid = @"key-x";
    request.authScheme = [MSIDAuthenticationScheme new];
    acquirer.pendingCompletion(outcome, nil);
    XCTAssertEqual(completions, 1U);
    XCTAssertEqual(acquirer.interactiveCallCount, 0U);
}

- (void)testAcquireBoundToken_whenDPoPIsCancelled_shouldCompleteOnceAndAllowRetry
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.deferSilentCompletion = YES;
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    NSError *cancel = MSIDCreateError(MSIDErrorDomain, MSIDErrorUserCancel, @"Cancelled.", nil, nil, nil, nil, nil, NO);
    __block NSUInteger completions = 0;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(response);
        XCTAssertEqual(error, cancel);
    }];
    acquirer.pendingCompletion(nil, cancel);
    XCTAssertEqual(completions, 1U);
    acquirer.deferSilentCompletion = NO;
    acquirer.silentOutcome = self.successfulOutcome;
    acquirer.silentOutcome.tokenResult.accessToken = request.authScheme.accessToken;
    acquirer.silentOutcome.tokenResult.accessToken.accessToken = @"raw-retry-token";
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(error);
        XCTAssertEqualObjects([self payloadFromResponse:response][@"access_token"], @"raw-retry-token");
    }];
    XCTAssertEqual(completions, 2U);
    XCTAssertEqual(acquirer.silentCallCount, 2U);
    XCTAssertEqual(acquirer.interactiveCallCount, 0U);
}

- (void)testAcquireBoundToken_whenDPoPHasResultAndErrorOrUnsupportedParameters_shouldReturnOriginalError
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.validRequest;
    request.authScheme = [[MSIDAuthenticationSchemeDPoP alloc]
        initWithSchemeParameters:@{@"token_type": @"DPoP", @"req_cnf": @"eyJraWQiOiJLZXktWCJ9"}];
    NSError *original = MSIDCreateError(MSIDErrorDomain, MSIDErrorUnsupportedFunctionality,
                                          @"Issuer proof profile is unsupported.", @"invalid_dpop_proof", nil, nil, nil, nil, NO);
    for (NSNumber *parameterFailure in @[@NO, @YES])
    {
        MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
        acquirer.silentOutcome = self.successfulOutcome;
        acquirer.silentOutcome.tokenResult.accessToken = request.authScheme.accessToken;
        acquirer.silentOutcome.tokenResult.accessToken.accessToken = @"must-not-be-returned";
        acquirer.silentError = original;
        acquirer.parametersError = parameterFailure.boolValue ? original : nil;
        MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
        __block NSUInteger completions = 0;
        [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
        {
            completions++;
            XCTAssertNil(response);
            XCTAssertEqual(error, original);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertEqual(acquirer.interactiveCallCount, 0U);
    }
}

- (MSIDBrowserNativeMessageGetTokenRequest *)publishedSDKL1Request
{
    NSError *error = nil;
    MSIDBrowserNativeMessageGetTokenRequest *request =
    [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:@{
        @"method": @"GetToken", @"sender": @"https://contoso.com",
        @"request": @{@"clientId": @"browser-client", @"redirectUri": @"https://contoso.com/auth",
                       @"scope": @"user.read openid profile", @"accountId": @"uid.utid",
                       @"tokenType": @"dpop+proof", @"preferBinding": @"attested",
                       @"reqCnf": @"eyJraWQiOiJLZXktWCJ9", @"state": @"l1-state", @"nonce": @"l1-nonce"}}
        error:&error];
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    return request;
}

- (void)testAcquireBoundToken_whenNegotiatedL1CompletesAfterMutationAndMasterOff_shouldPreserveBindingAndCompleteOnce
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.publishedSDKL1Request;
    MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
    acquirer.deferSilentCompletion = YES;
    MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
    __block NSUInteger completions = 0;
    [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
    {
        completions++;
        XCTAssertNil(error);
        NSDictionary *json = [self payloadFromResponse:response];
        XCTAssertEqualObjects(json[@"access_token"], @"raw-l1-token");
        XCTAssertEqualObjects(json[@"properties"][@"token_type"], @"DPoP");
        XCTAssertEqualObjects(json[@"properties"][@"binding_attested"], @"False");
        XCTAssertNil(json[@"token_type"]);
        XCTAssertNil(json[@"refresh_token"]);
        XCTAssertNil(json[@"properties"][@"DPoP"]);
    }];
    XCTAssertEqual(completions, 0U);
    XCTAssertEqual(acquirer.silentCallCount, 1U);
    MSIDSPATokenAcquisitionResult *outcome = self.successfulOutcome;
    outcome.tokenResult.accessToken = request.dpopL1AuthScheme.accessToken;
    outcome.tokenResult.accessToken.accessToken = @"raw-l1-token";
    request.authScheme = [MSIDAuthenticationScheme new];
    MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
    flights.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = flights;
    acquirer.pendingCompletion(outcome, nil);
    XCTAssertEqual(completions, 1U);
    XCTAssertEqual(acquirer.interactiveCallCount, 0U);
}

- (void)testAcquireBoundToken_whenNegotiatedL1AdmissionIsDisabled_shouldNotMapAcquireOrDowngrade
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request = self.publishedSDKL1Request;
    request.authScheme = [MSIDAuthenticationScheme new];
    for (NSDictionary *values in @[
        @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES, MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES},
        @{MSID_FLIGHT_ENABLE_DPOP: @NO, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES, MSID_FLIGHT_ENABLE_DPOP_ACQUISITION_PARITY: @YES},
        @{MSID_FLIGHT_ENABLE_DPOP: @YES},
        @{MSID_FLIGHT_ENABLE_DPOP: @YES, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @NO},
        @{MSID_FLIGHT_ENABLE_DPOP: @YES, MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES, MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES}
    ])
    {
        MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
        flights.boolForKeyContainer = values;
        MSIDFlightManager.sharedInstance.flightProvider = flights;
        MSIDSPATokenAcquirerMock *acquirer = [MSIDSPATokenAcquirerMock new];
        MSIDBoundTokenProvider *provider = [[MSIDBoundTokenProvider alloc] initWithAcquirer:acquirer];
        __block NSUInteger completions = 0;
        [provider acquireBoundTokenWithRequest:request context:nil completionBlock:^(NSString *response, NSError *error)
        {
            completions++;
            XCTAssertNil(response);
            XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        }];
        XCTAssertEqual(completions, 1U);
        XCTAssertEqual(acquirer.parameterCallCount, 0U);
        XCTAssertEqual(acquirer.silentCallCount, 0U);
        XCTAssertEqual(acquirer.interactiveCallCount, 0U);
    }
}

@end
