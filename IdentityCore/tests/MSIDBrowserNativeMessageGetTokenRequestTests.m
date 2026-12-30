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
#import "MSIDBrowserNativeMessageGetTokenRequest.h"
#import "MSIDAADAuthority.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDClaimsRequest.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDError.h"
#import "MSIDConstants.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAccessTokenDPoP.h"
#import "NSString+MSIDExtensions.h"

@interface MSIDBrowserNativeMessageGetTokenRequestTests : XCTestCase

@end

@implementation MSIDBrowserNativeMessageGetTokenRequestTests

- (void)setUp 
{
}

- (void)tearDown 
{
    MSIDFlightManager.sharedInstance.flightProvider = nil;
    [super tearDown];
}

- (void)testOperation_shouldBeCorrect
{
    XCTAssertEqualObjects(@"GetToken", [MSIDBrowserNativeMessageGetTokenRequest operation]);
}

- (void)testJsonDictionary_shouldThrow
{
    __auto_type request = [MSIDBrowserNativeMessageGetTokenRequest new];

    XCTAssertThrows([request jsonDictionary]);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndAllFieldsProvided_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndRequiredOnlyFieldsProvided_shouldInit
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    
    // Assert default values for optional fields
    XCTAssertNil(request.accountId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertNotNil(request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeDefault, request.prompt);
    XCTAssertFalse(request.isSts);
    XCTAssertTrue(request.canShowUI);
    XCTAssertNil(request.nonce);
    XCTAssertNil(request.state);
    XCTAssertNil(request.loginHint);
    XCTAssertFalse(request.instanceAware);
    XCTAssertNil(request.extraParameters);
}

- (void)testInitWithJSONDictionary_whenAuthorityNotProvided_shouldUseDefaultAuthority
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNotNil(request.authority);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
}

- (void)testInitWithJSONDictionary_whenCorrelationIdNotProvided_shouldGenerateCorrelationId
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNotNil(request.correlationId);
    XCTAssertNotNil(request.correlationId.UUIDString);
}

- (void)testInitWithJSONDictionary_whenPromptNotProvided_shouldUseDefaultPrompt
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqual(MSIDPromptTypeDefault, request.prompt);
}

- (void)testInitWithJSONDictionary_whenIsStsNotProvided_shouldDefaultToNo
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertFalse(request.isSts);
}

- (void)testInitWithJSONDictionary_whenNonceNotProvided_shouldBeNil
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.nonce);
}

- (void)testInitWithJSONDictionary_whenStateNotProvided_shouldBeNil
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.state);
}

- (void)testInitWithJSONDictionary_whenLoginHintNotProvided_shouldBeNil
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.loginHint);
    XCTAssertNil(request.accountId);
}

- (void)testInitWithJSONDictionary_whenInstanceAwareNotProvided_shouldDefaultToNo
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertFalse(request.instanceAware);
}

- (void)testInitWithJSONDictionary_whenExtraParametersNotProvided_shouldBeNil
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.extraParameters);
}

- (void)testInitWithJSONDictionary_whenExtraParametersWrongType_shouldNotFail
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"extraParameters": @"not_a_dictionary"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.extraParameters);
}

- (void)testInitWithJSONDictionary_whenExtraParametersNumberType_shouldNotFail
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"extraParameters": @1
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNil(request.extraParameters);
}

- (void)testInitWithJSONDictionary_whenCorrelationIdProvidedInWrongFormat_shouldGenerateCorrelationId
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"abc",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertTrue(request.canShowUI);
    XCTAssertNotNil(request.correlationId.UUIDString);
}

- (void)testInitWithJSONDictionary_whenCorrelationIdProvidedAsWrongType_shouldGenerateCorrelationId
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @(12345),
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertTrue(request.canShowUI);
    XCTAssertNotNil(request.correlationId);
    XCTAssertNotNil(request.correlationId.UUIDString);
}

- (void)testInitWithJSONDictionary_whenAuthorityInvalid_shouldFail
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"authority": @"https://login.microsoftonline.com",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDErrorDescriptionKey], @"authority must have AAD tenant.");
}

- (void)testInitWithJSONDictionary_whenAccountIdInvalid_shouldFail
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"accountId": @"uidutid",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.userInfo[MSIDErrorDescriptionKey], @"account Id is invalid.");
}


- (void)testLocalizedApplicationInfo_whenClientIdAndRedirectUri_shouldReturnClientIDandRedirectUri
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"Client ID: 29a788ca-7bcf-4732-b23c-c8d294347e5b Redirect URI: https://login.microsoft.com", request.localizedApplicationInfo);
}

#pragma mark - Claims

- (void)testInitWithJSONDictionary_whenJsonValidAndClaimsProvided_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"claims": @"{\"id_token\":{\"deviceid\":{\"essential\":true}}}"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.claimsRequest);
    XCTAssertTrue(request.claimsRequest.hasClaims);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndNumberClaims_shouldNotFail
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"claims": @1
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertNil(request.claimsRequest);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndNumberClaimsAsEQP_shouldNotFail
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"claims": @1
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertNil(request.claimsRequest);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndInvalidClaimsProvided_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"claims": @"{abdd}"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.claimsRequest);
    XCTAssertFalse(request.claimsRequest.hasClaims);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndClaimsProivedInEQP_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"claims": @"{\"id_token\":{\"deviceid\":{\"essential\":true}}}"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.claimsRequest);
    XCTAssertTrue(request.claimsRequest.hasClaims);
}

#pragma mark - authScheme

- (void)testInitWithJSONDictionary_whenJsonValidAndNoTokenType_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.authScheme);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenAuthenticationSchemeProvided_shouldBeIgnoredAndDefaultToBearer
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"authenticationScheme": @"pop",
            @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.authScheme);
    // authenticationScheme is not read; only tokenType is honored, so this defaults to Bearer.
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndPopTokenType_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"tokenType": @"pop",
            @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNotNil(request.authScheme);
    XCTAssertEqual(MSIDAuthSchemePop, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenBothAuthenticationSchemeAndTokenType_shouldUseTokenType
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"authenticationScheme": @"pop",
            @"tokenType": @"bearer",
            @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNotNil(request.authScheme);
    // authenticationScheme is ignored; tokenType ("bearer") is used.
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndPopTokenTypeInEQP_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"tokenType": @"pop",
        @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.authScheme);
    // tokenType is read from extraParameters first.
    XCTAssertEqual(MSIDAuthSchemePop, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenTokenTypeInBothEQPAndTopLevel_shouldPrioritizeEQP
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"tokenType": @"pop",
        @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"tokenType": @"bearer",
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertNotNil(request.authScheme);
    // tokenType in extraParameters ("pop") wins over the top-level tokenType ("bearer").
    XCTAssertEqual(MSIDAuthSchemePop, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndInvalidPopTokenTypeReqCnf_shouldInit
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"tokenType": @"pop",
            @"reqCnf": @"qwe"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(error);
    XCTAssertNotNil(request);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.sender.absoluteString);
    XCTAssertEqualObjects(@"uid", request.accountId.uid);
    XCTAssertEqualObjects(@"utid", request.accountId.utid);
    XCTAssertEqualObjects(@"29a788ca-7bcf-4732-b23c-c8d294347e5b", request.clientId);
    XCTAssertEqualObjects(@"https://login.microsoftonline.com/common", request.authority.url.absoluteString);
    XCTAssertEqualObjects(@"user.read openid profile offline_access", request.scopes);
    XCTAssertEqualObjects(@"https://login.microsoft.com", request.redirectUri);
    XCTAssertEqualObjects(@"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D", request.correlationId.UUIDString);
    XCTAssertEqual(MSIDPromptTypeLogin, request.prompt);
    XCTAssertTrue(request.isSts);
    XCTAssertFalse(request.canShowUI);
    XCTAssertEqualObjects(@"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47", request.nonce);
    XCTAssertEqualObjects(@"state1", request.state);
    XCTAssertEqualObjects(@"user@microsoft.com", request.loginHint);
    XCTAssertTrue(request.instanceAware);
    XCTAssertEqualObjects(extraParameters, request.extraParameters);
    XCTAssertNotNil(request.authScheme);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndNumberReqCnf_shouldReturnNilWithError
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"tokenType": @"pop",
            @"reqCnf": @1
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndNumberTokenType_shouldNotFail
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
            @"tokenType": @1,
            @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeInEQPAndReqCnfAsNumber_shouldReturnNilWithError
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"tokenType": @"pop",
        @"reqCnf": @1
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    // tokenType in extraParameters is Pop but reqCnf is not a valid string, so the request is rejected.
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testInitWithJSONDictionary_whenJsonValidAndNumberTokenTypeAsEQP_shouldNotFail
{
    __auto_type extraParameters = @{
        @"k1": @"v1",
        @"k2": @"v2",
        @"tokenType": @1,
        @"reqCnf": @"eyJraWQiOiJYaU1hYWdoSXdCWXQwLWU2RUFydWxuaWtLbExVdVlrcXVHRk05YmE5RDF3In0"
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"accountId": @"uid.utid",
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"prompt": @"login",
            @"isSts": @(YES),
            @"canShowUI": @(NO),
            @"nonce": @"e98aba90-bc47-4ff9-8809-b6e1c7e7cd47",
            @"state": @"state1",
            @"loginHint": @"user@microsoft.com",
            @"instance_aware": @(YES),
            @"extraParameters": extraParameters,
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    // tokenType in extraParameters is not a string, so it is ignored and defaults to Bearer.
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeAndNilReqCnf_shouldReturnNilWithError
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"tokenType": @"pop",
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeAndEmptyReqCnf_shouldReturnNilWithError
{
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"tokenType": @"pop",
            @"reqCnf": @""
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeInEQPAndNilReqCnf_shouldReturnNilWithError
{
    __auto_type extraParameters = @{
        @"tokenType": @"pop",
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"extraParameters": extraParameters,
        }
    };
    
    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];
    
    // tokenType in extraParameters is Pop but reqCnf is missing, so the request is rejected.
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeAndNilReqCnfAndValidationDisabledByFlight_shouldInitWithDefaultScheme
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_BROWSER_CORE_DISABLE_REQ_CNF_VALIDATION: @YES };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"tokenType": @"pop",
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    // Kill switch is enabled, so the missing reqCnf validation is skipped. Initialization succeeds; the Pop scheme
    // cannot be built without reqCnf, so the request falls back to the default (Bearer) scheme instead of failing.
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeInEQPAndNilReqCnfAndValidationDisabledByFlight_shouldInitWithDefaultScheme
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_BROWSER_CORE_DISABLE_REQ_CNF_VALIDATION: @YES };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    __auto_type extraParameters = @{
        @"tokenType": @"pop",
    };
    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"extraParameters": extraParameters,
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeAndEmptyReqCnfAndValidationDisabledByFlight_shouldInitWithDefaultScheme
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_BROWSER_CORE_DISABLE_REQ_CNF_VALIDATION: @YES };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"tokenType": @"pop",
            @"reqCnf": @""
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    // Kill switch is enabled, so the empty reqCnf validation is skipped. Initialization succeeds; the Pop scheme
    // cannot be built without reqCnf, so the request falls back to the default (Bearer) scheme instead of failing.
    XCTAssertNotNil(request);
    XCTAssertNil(error);
    XCTAssertEqual(MSIDAuthSchemeBearer, request.authScheme.authScheme);
}

- (void)testInitWithJSONDictionary_whenPopTokenTypeAndNilReqCnfAndValidationEnabledByDefaultFlight_shouldReturnNilWithError
{
    MSIDFlightManagerMockProvider *flightProvider = [MSIDFlightManagerMockProvider new];
    flightProvider.boolForKeyContainer = @{ MSID_FLIGHT_BROWSER_CORE_DISABLE_REQ_CNF_VALIDATION: @NO };
    MSIDFlightManager.sharedInstance.flightProvider = flightProvider;

    __auto_type json = @{
        @"sender": @"https://login.microsoft.com",
        @"request": @{
            @"clientId": @"29a788ca-7bcf-4732-b23c-c8d294347e5b",
            @"authority": @"https://login.microsoftonline.com/common",
            @"scope": @"user.read openid profile offline_access",
            @"redirectUri": @"https://login.microsoft.com",
            @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
            @"isSts": @(YES),
            @"tokenType": @"pop",
        }
    };

    NSError *error;
    __auto_type request = [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:json error:&error];

    // Kill switch is explicitly off, so validation remains active and the request is rejected.
    XCTAssertNil(request);
    XCTAssertNotNil(error);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (NSString *)dpopConfirmation
{
    return [@"{ \"kid\": \"Key-X\", \"xms_ksl\": \"sw\" }" msidBase64UrlEncode];
}

- (MSIDBrowserNativeMessageGetTokenRequest *)dpopRequestWithFields:(NSDictionary *)fields error:(NSError *__autoreleasing *)error
{
    NSMutableDictionary *request = [@{@"clientId": @"browser-client",
                                      @"scope": @"user.read openid profile",
                                      @"redirectUri": @"https://contoso.com/auth",
                                      @"correlationId": @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D",
                                      @"nonce": @"browser-nonce"} mutableCopy];
    [request addEntriesFromDictionary:fields];
    return [[MSIDBrowserNativeMessageGetTokenRequest alloc] initWithJSONDictionary:@{@"method": @"GetToken",
                                                                                    @"sender": @"https://contoso.com",
                                                                                    @"request": request}
                                                                           error:error];
}

- (void)enableBrowserDPoP
{
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = provider;
}

- (void)testDPoPRequest_whenEachSupportedPlacementIsUsed_shouldPreserveOriginalConfirmation
{
    [self enableBrowserDPoP];
    NSString *confirmation = self.dpopConfirmation;
    NSArray<NSDictionary *> *placements = @[
        @{@"tokenType": @"DPoP", @"reqCnf": confirmation},
        @{@"extraParameters": @{@"tokenType": @"dpop", @"reqCnf": confirmation}},
        @{@"tokenType": @"DPOP", @"extraParameters": @{@"reqCnf": confirmation}},
        @{@"reqCnf": confirmation, @"extraParameters": @{@"tokenType": @"DPoP"}},
        @{@"tokenType": @"DPoP", @"reqCnf": confirmation,
          @"extraParameters": @{@"tokenType": @"dpop", @"reqCnf": confirmation}},
        @{@"tokenType": @"DPoP", @"reqCnf": confirmation,
          @"extraParameters": @{@"token_type": @"dpop", @"req_cnf": confirmation, @"custom": @"value"}}
    ];
    for (NSDictionary *placement in placements)
    {
        NSError *error = nil;
        MSIDBrowserNativeMessageGetTokenRequest *request = [self dpopRequestWithFields:placement error:&error];
        XCTAssertNotNil(request, @"%@", placement);
        XCTAssertNil(error);
        XCTAssertEqual(request.authScheme.class, MSIDAuthenticationSchemeDPoP.class);
        XCTAssertEqual(request.authScheme.accessToken.class, MSIDAccessTokenDPoP.class);
        XCTAssertEqualObjects(request.authScheme.tokenEndpointParameters[@"token_type"], @"DPoP");
        XCTAssertEqualObjects(request.authScheme.tokenEndpointParameters[@"req_cnf"], confirmation);
        XCTAssertEqualObjects(request.authScheme.accessToken.kid, @"Key-X");
        MSIDAuthenticationScheme *copy = [request.authScheme copy];
        XCTAssertEqual(copy.class, MSIDAuthenticationSchemeDPoP.class);
        XCTAssertEqualObjects(copy.tokenEndpointParameters, request.authScheme.tokenEndpointParameters);
        XCTAssertEqualObjects(request.extraParameters, placement[@"extraParameters"]);
        XCTAssertEqualObjects(request.sender.absoluteString, @"https://contoso.com");
        XCTAssertEqualObjects(request.nonce, @"browser-nonce");
        XCTAssertEqualObjects(request.correlationId.UUIDString, @"9BBCA391-33A9-4EC9-A00E-A0FBFA71013D");
        XCTAssertEqual(request.requestType, 0);
    }
}

- (void)testDPoPRequestDescription_whenExtraParametersContainConfirmation_shouldRedactBothAliasesWithoutMutation
{
    [self enableBrowserDPoP];
    NSString *confirmation = self.dpopConfirmation;
    NSString *diagnosticValue = @"visible-browser-diagnostic";
    NSArray<NSDictionary *> *placements = @[
        @{@"extraParameters": @{@"tokenType": @"DPoP", @"reqCnf": confirmation, @"custom": diagnosticValue}},
        @{@"tokenType": @"DPoP", @"reqCnf": confirmation,
          @"extraParameters": @{@"token_type": @"dpop", @"req_cnf": confirmation, @"custom": diagnosticValue}},
        @{@"extraParameters": @{@"tokenType": @"DPoP", @"reqCnf": confirmation,
                                @"req_cnf": confirmation, @"custom": diagnosticValue}}
    ];
    for (NSDictionary *placement in placements)
    {
        NSError *error = nil;
        MSIDBrowserNativeMessageGetTokenRequest *request = [self dpopRequestWithFields:placement error:&error];
        XCTAssertNotNil(request);
        XCTAssertNil(error);
        if (!request)
        {
            return;
        }
        NSDictionary *acquisitionParameters = [request.authScheme.tokenEndpointParameters copy];

        NSString *logMessage = [NSString stringWithFormat:@"Request: %@", request];

        XCTAssertFalse([logMessage containsString:confirmation]);
        XCTAssertFalse([logMessage containsString:@"reqCnf"]);
        XCTAssertFalse([logMessage containsString:@"req_cnf"]);
        XCTAssertTrue([logMessage containsString:diagnosticValue]);
        XCTAssertEqualObjects(request.extraParameters, placement[@"extraParameters"]);
        XCTAssertEqualObjects(request.authScheme.tokenEndpointParameters, acquisitionParameters);
        XCTAssertEqualObjects(request.authScheme.tokenEndpointParameters[@"req_cnf"], confirmation);
    }
}

- (void)testDPoPRequest_whenGateIsAbsentOrOffOrPoPIsDisabled_shouldFailClosed
{
    for (NSDictionary *flights in @[@{},
                                    @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @NO},
                                    @{MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES},
                                    @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @NO, MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES},
                                    @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES, MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES}])
    {
        MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
        provider.boolForKeyContainer = flights;
        MSIDFlightManager.sharedInstance.flightProvider = provider;
        for (NSDictionary *fields in @[@{@"tokenType": @"DPoP", @"reqCnf": self.dpopConfirmation},
                                       @{@"extraParameters": @{@"tokenType": @"DPoP", @"reqCnf": self.dpopConfirmation}}])
        {
            NSError *error = nil;
            XCTAssertNil([self dpopRequestWithFields:fields error:&error]);
            XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
        }
    }
}

- (void)testDPoPRequest_whenConfirmationIsMissingMalformedOrBlank_shouldNeverBecomeBearer
{
    [self enableBrowserDPoP];
    NSArray *invalidConfirmations = @[@1, NSNull.null, @"", @" \t", @"not-json",
                                      [@"[]" msidBase64UrlEncode],
                                      [@"{}" msidBase64UrlEncode],
                                      [@"{\"kid\":1}" msidBase64UrlEncode],
                                      [@"{\"kid\":\" \"}" msidBase64UrlEncode]];
    for (NSString *location in @[@"top", @"extra"])
    {
        for (id confirmation in invalidConfirmations)
        {
            NSDictionary *fields = @{@"tokenType": @"DPoP", @"reqCnf": confirmation};
            if ([location isEqualToString:@"extra"])
            {
                fields = @{@"extraParameters": fields};
            }
            NSError *error = nil;
            XCTAssertNil([self dpopRequestWithFields:fields error:&error], @"%@ %@", location, confirmation);
            XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
        }
    }
    NSError *error = nil;
    XCTAssertNil([self dpopRequestWithFields:@{@"tokenType": @"DPoP"} error:&error]);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
    XCTAssertNil(([self dpopRequestWithFields:@{@"tokenType": @"DPoP", @"token_binding_key_id": @"Key-X"} error:&error]));
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES,
                                    MSID_FLIGHT_BROWSER_CORE_DISABLE_REQ_CNF_VALIDATION: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = provider;
    XCTAssertNil([self dpopRequestWithFields:@{@"tokenType": @"DPoP"} error:&error]);
    XCTAssertEqual(error.code, MSIDErrorInvalidInternalParameter);
}

- (void)testDPoPRequest_whenInputsConflict_shouldRejectIncludingCaseOnlyKeyDifferences
{
    [self enableBrowserDPoP];
    NSString *confirmation = self.dpopConfirmation;
    NSString *otherKey = [@"{\"kid\":\"key-x\"}" msidBase64UrlEncode];
    NSArray<NSDictionary *> *conflicts = @[
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"tokenType": @"Bearer"}},
        @{@"tokenType": @"Pop", @"extraParameters": @{@"tokenType": @"DPoP"}},
        @{@"tokenType": @1, @"extraParameters": @{@"tokenType": @"DPoP"}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"tokenType": NSNull.null}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"tokenType": @""}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"reqCnf": otherKey}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"reqCnf": @1}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"token_type": @"Bearer"}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"req_cnf": otherKey}},
        @{@"tokenType": @"DPoP", @"extraParameters": @{@"req_cnf": NSNull.null}},
        @{@"tokenType": @"DPoP", @"extraParameters": @1},
        @{@"extraParameters": @{@"token_type": @"DPoP", @"req_cnf": confirmation}}
    ];
    for (NSDictionary *conflict in conflicts)
    {
        NSMutableDictionary *fields = [@{@"reqCnf": confirmation} mutableCopy];
        [fields addEntriesFromDictionary:conflict];
        NSError *error = nil;
        XCTAssertNil([self dpopRequestWithFields:fields error:&error], @"%@", conflict);
        XCTAssertNotNil(error);
    }
}

- (void)testDPoPRequest_whenBrowserSuppliesNativeTransport_shouldNotPromoteIt
{
    [self enableBrowserDPoP];
    MSIDBrowserNativeMessageGetTokenRequest *request =
    [self dpopRequestWithFields:@{@"tokenType": @"DPoP", @"reqCnf": self.dpopConfirmation, @"requestType": @999}
                         error:nil];
    XCTAssertNotNil(request);
    XCTAssertEqual(request.requestType, 0);
}

- (void)testDPoPL1Request_whenPublishedSDKAndPlainRequestsAreValid_shouldRetainSelectedCallerBinding
{
    [self enableBrowserDPoP];
    NSString *confirmation = self.dpopConfirmation;
    NSArray<NSDictionary *> *placements = @[
        @{@"tokenType": @"dpop+proof", @"preferBinding": @"attested", @"reqCnf": confirmation},
        @{@"extraParameters": @{@"tokenType": @"DPOP+PROOF", @"preferBinding": @"attested", @"reqCnf": confirmation}},
        @{@"tokenType": @"dpop+proof", @"preferBinding": @"attested", @"reqCnf": confirmation,
          @"extraParameters": @{@"token_type": @"DPOP+PROOF", @"preferBinding": @"attested",
                                 @"req_cnf": confirmation, @"custom": @"visible-diagnostic"}},
        @{@"tokenType": @"DPoP", @"preferBinding": @"attested", @"reqCnf": confirmation},
        @{@"tokenType": @"DPoP", @"reqCnf": confirmation}
    ];
    for (NSDictionary *fields in placements)
    {
        NSError *error = nil;
        MSIDBrowserNativeMessageGetTokenRequest *request = [self dpopRequestWithFields:fields error:&error];
        XCTAssertNotNil(request);
        XCTAssertNil(error);
        XCTAssertEqual(request.dpopL1AuthScheme.class, MSIDAuthenticationSchemeDPoP.class);
        XCTAssertEqualObjects(request.dpopL1AuthScheme.tokenEndpointParameters,
                              (@{@"token_type": @"DPoP", @"req_cnf": confirmation}));
        XCTAssertEqualObjects(request.authScheme.schemeParameters, request.dpopL1AuthScheme.schemeParameters);
        XCTAssertEqual(request.prefersAttestedDPoPBinding, fields[@"preferBinding"] != nil || fields[@"extraParameters"][@"preferBinding"] != nil);
        XCTAssertEqualObjects(request.extraParameters, fields[@"extraParameters"]);
        XCTAssertFalse([request.description containsString:confirmation]);
        XCTAssertFalse([request.description containsString:@"reqCnf"]);
        XCTAssertFalse([request.description containsString:@"req_cnf"]);
        request.authScheme = [MSIDAuthenticationScheme new];
        XCTAssertEqualObjects(request.dpopL1AuthScheme.accessToken.kid, @"Key-X");
        XCTAssertEqualObjects(request.dpopL1AuthScheme.tokenEndpointParameters[@"req_cnf"], confirmation);
        XCTAssertFalse([request.description containsString:confirmation]);
    }
}

- (void)testDPoPL1Request_whenBindingNegotiationIsUnsupportedMalformedOrConflicting_shouldNeverBecomeBearer
{
    [self enableBrowserDPoP];
    NSString *confirmation = self.dpopConfirmation;
    NSArray<NSDictionary *> *invalidFields = @[
        @{@"reqCnf": NSNull.null},
        @{@"reqCnf": @1},
        @{@"reqCnf": @""},
        @{@"reqCnf": @"not-json"},
        @{@"reqCnf": [@"{\"kid\":\" \"}" msidBase64UrlEncode]},
        @{@"preferBinding": NSNull.null},
        @{@"preferBinding": @1},
        @{@"preferBinding": @""},
        @{@"preferBinding": @"caller-key"},
        @{@"tokenType": @"Bearer"},
        @{@"tokenType": @"Pop"},
        @{@"tokenType": @1},
        @{@"token_type": @"DPoP"},
        @{@"req_cnf": [@"{\"kid\":\"key-x\"}" msidBase64UrlEncode]},
        @{@"extraParameters": @{@"tokenType": @"DPoP"}},
        @{@"extraParameters": @{@"token_type": @"Bearer"}},
        @{@"extraParameters": @{@"tokenType": NSNull.null}},
        @{@"extraParameters": @{@"preferBinding": @"none"}},
        @{@"extraParameters": @{@"preferBinding": NSNull.null}},
        @{@"extraParameters": @{@"reqCnf": [@"{\"kid\":\"key-x\"}" msidBase64UrlEncode]}},
        @{@"extraParameters": @{@"req_cnf": NSNull.null}},
        @{@"extraParameters": @1}
    ];
    for (NSDictionary *invalid in invalidFields)
    {
        NSMutableDictionary *fields = [@{@"tokenType": @"dpop+proof", @"preferBinding": @"attested",
                                         @"reqCnf": confirmation} mutableCopy];
        [fields addEntriesFromDictionary:invalid];
        NSError *error = nil;
        XCTAssertNil([self dpopRequestWithFields:fields error:&error], @"%@", invalid);
        XCTAssertNotNil(error);
    }
    for (NSDictionary *fields in @[
        @{@"tokenType": @"dpop+proof", @"reqCnf": confirmation},
        @{@"tokenType": @" dpop+proof ", @"reqCnf": confirmation},
        @{@"tokenType": @"dpop+proof", @"preferBinding": @"attested"},
        @{@"tokenType": @"DPoP", @"preferBinding": @"attested"},
        @{@"preferBinding": @"attested", @"reqCnf": confirmation},
        @{@"extraParameters": @{@"token_type": @"dpop+proof", @"preferBinding": @"attested", @"req_cnf": confirmation}}
    ])
    {
        NSError *error = nil;
        XCTAssertNil([self dpopRequestWithFields:fields error:&error]);
        XCTAssertNotNil(error);
    }
}

- (void)testDPoPL1Request_whenBrowserFlightIsAbsentOffOrPoPDisabled_shouldFailClosed
{
    for (NSDictionary *values in @[@{}, @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @NO},
                                   @{MSID_FLIGHT_ENABLE_BROWSER_DPOP: @YES, MSID_FLIGHT_BROWSER_CORE_DISABLE_POP: @YES}])
    {
        MSIDFlightManagerMockProvider *flights = [MSIDFlightManagerMockProvider new];
        flights.boolForKeyContainer = values;
        MSIDFlightManager.sharedInstance.flightProvider = flights;
        NSError *error = nil;
        XCTAssertNil(([self dpopRequestWithFields:@{@"tokenType": @"dpop+proof", @"preferBinding": @"attested",
                                                    @"reqCnf": self.dpopConfirmation} error:&error]));
        XCTAssertEqual(error.code, MSIDErrorUnsupportedFunctionality);
    }
}

@end
