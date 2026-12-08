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
#import "MSIDDevicePopManager.h"
#import "MSIDCacheConfig.h"
#import "MSIDAssymetricKeyKeychainGenerator.h"
#import "MSIDAssymetricKeyLookupAttributes.h"
#import "MSIDAssymetricKeyPair.h"
#if !TARGET_OS_IPHONE
#import "MSIDAssymetricKeyLoginKeychainGenerator.h"
#endif
#import "MSIDConstants.h"
#import "MSIDAssymetricKeyLookupAttributes.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDError.h"
#import "MSIDKeyOperationUtil.h"

@interface MSIDDevicePopManagerTest : XCTestCase

@end

@implementation MSIDDevicePopManagerTest

#if TARGET_OS_IPHONE
NSString *const mockDefaultKeychainGroup = @"com.microsoft.MSIDTestsHostApp";
#else
NSString *const mockDefaultKeychainGroup = @"com.apple.dt.xctest.tool";
#endif

- (MSIDDevicePopManager *)test_initWithValidCacheConfig
{
    MSIDDevicePopManager *manager;
    MSIDCacheConfig *msidCacheConfig;
    NSError *error;
    
    MSIDAssymetricKeyLookupAttributes *keyPairAttributes;
    
#if TARGET_OS_IPHONE
    
    msidCacheConfig = [[MSIDCacheConfig alloc] initWithKeychainGroup:mockDefaultKeychainGroup];
    keyPairAttributes = [MSIDAssymetricKeyLookupAttributes new];

#else

    keyPairAttributes = [[MSIDAssymetricKeyLookupAttributes alloc] init];
    msidCacheConfig = [[MSIDCacheConfig alloc] initWithKeychainGroup:mockDefaultKeychainGroup];

#endif
    keyPairAttributes.privateKeyIdentifier = MSID_POP_TOKEN_PRIVATE_KEY;
    
    manager = [[MSIDDevicePopManager alloc] initWithCacheConfig:msidCacheConfig keyPairAttributes:keyPairAttributes];
    XCTAssertNil(error);
    XCTAssertNotNil(manager);
    [manager setValue:[self keyGenerator] forKey:@"keyGeneratorFactory"];
    return manager;
}

- (void)test_createSignedAccess_ValidInput_ShouldReturnSignedAT
{
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"accesToken";
    NSString *httpMethod = @"Post";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net/api/validateSHR";
    NSString *nonce = @"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC";
    NSError *error = nil;
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);

    NSArray<NSString *> *jwtParts = [signedAT componentsSeparatedByString:@"."];
    XCTAssertEqual(jwtParts.count, 3);
    NSDictionary *header = [[jwtParts.firstObject msidBase64UrlDecode] msidJson];
    XCTAssertEqualObjects(header[@"typ"], @"pop");
}

- (void)test_initWithExternalKeyPair_ShouldUseProvidedPairWithoutKeyGenerator
{
    MSIDAssymetricKeyKeychainGenerator *generator = [self keyGenerator];
    MSIDAssymetricKeyLookupAttributes *attributes = [MSIDAssymetricKeyLookupAttributes new];
    attributes.privateKeyIdentifier = [NSString stringWithFormat:@"%@.%@", MSID_POP_TOKEN_PRIVATE_KEY, NSUUID.UUID.UUIDString];
    NSError *error = nil;
    MSIDAssymetricKeyPair *keyPair = [generator generateKeyPairForAttributes:attributes error:&error];
    XCTAssertNotNil(keyPair);
    XCTAssertNil(error);

    MSIDDevicePopManager *manager = [[MSIDDevicePopManager alloc] initWithExternalKeyPair:keyPair];
    XCTAssertEqual(manager.keyPair, keyPair);
    XCTAssertNil([manager valueForKey:@"keyGeneratorFactory"]);
    XCTAssertNil([manager valueForKey:@"keyPairAttributes"]);

    [self deleteKeyWithTag:attributes.privateKeyIdentifier];
}

- (void)test_initWithExternalKeyPair_NilKeyPair_ShouldReturnNil
{
    MSIDDevicePopManager *manager = [[MSIDDevicePopManager alloc] initWithExternalKeyPair:nil];
    XCTAssertNil(manager);
}

- (void)test_initWithExternalKeyPair_MismatchedPair_ShouldReturnNilAndError
{
    MSIDAssymetricKeyKeychainGenerator *generator = [self keyGenerator];
    MSIDAssymetricKeyLookupAttributes *firstAttributes = [MSIDAssymetricKeyLookupAttributes new];
    firstAttributes.privateKeyIdentifier = [NSString stringWithFormat:@"%@.%@", MSID_POP_TOKEN_PRIVATE_KEY, NSUUID.UUID.UUIDString];
    MSIDAssymetricKeyLookupAttributes *secondAttributes = [MSIDAssymetricKeyLookupAttributes new];
    secondAttributes.privateKeyIdentifier = [NSString stringWithFormat:@"%@.%@", MSID_POP_TOKEN_PRIVATE_KEY, NSUUID.UUID.UUIDString];
    NSError *error = nil;
    MSIDAssymetricKeyPair *firstKeyPair = [generator generateKeyPairForAttributes:firstAttributes error:&error];
    XCTAssertNotNil(firstKeyPair);
    XCTAssertNil(error);
    MSIDAssymetricKeyPair *secondKeyPair = [generator generateKeyPairForAttributes:secondAttributes error:&error];
    XCTAssertNotNil(secondKeyPair);
    XCTAssertNil(error);

    MSIDAssymetricKeyPair *mismatchedKeyPair = [[MSIDAssymetricKeyPair alloc] initWithPrivateKey:firstKeyPair.privateKeyRef
                                                                                       publicKey:secondKeyPair.publicKeyRef
                                                                                  privateKeyDict:@{}];
    MSIDDevicePopManager *manager = [[MSIDDevicePopManager alloc] initWithExternalKeyPair:mismatchedKeyPair
                                                                                  context:nil
                                                                                    error:&error];
    XCTAssertNil(manager);
    XCTAssertNotNil(error);
    XCTAssertEqualObjects(error.domain, MSIDErrorDomain);
    XCTAssertEqual(error.code, MSIDErrorInternal);
    XCTAssertEqual([error.userInfo[MSIDExternalKeyPairValidationFailureReasonKey] integerValue],
                   MSIDExternalKeyPairValidationFailureReasonKeyPairMismatch);

    [self deleteKeyWithTag:firstAttributes.privateKeyIdentifier];
    [self deleteKeyWithTag:secondAttributes.privateKeyIdentifier];
}

- (void)test_createSignedAccess_withExternalKeyPair_ShouldReturnSignedAT
{
    MSIDAssymetricKeyKeychainGenerator *generator = [self keyGenerator];
    MSIDAssymetricKeyLookupAttributes *attributes = [MSIDAssymetricKeyLookupAttributes new];
    attributes.privateKeyIdentifier = [NSString stringWithFormat:@"%@.%@", MSID_POP_TOKEN_PRIVATE_KEY, NSUUID.UUID.UUIDString];
    NSError *error = nil;
    MSIDAssymetricKeyPair *keyPair = [generator generateKeyPairForAttributes:attributes error:&error];
    XCTAssertNotNil(keyPair);
    XCTAssertNil(error);

    MSIDDevicePopManager *manager = [[MSIDDevicePopManager alloc] initWithExternalKeyPair:keyPair
                                                                                  context:nil
                                                                                    error:&error];
    XCTAssertNotNil(manager);
    XCTAssertNil(error);
    XCTAssertEqual(manager.keyPair, keyPair);

    NSString *signedAT = [manager createSignedAccessToken:@"accessToken"
                                               httpMethod:@"POST"
                                               requestUrl:@"https://signedhttprequest.azurewebsites.net/api/validateSHR"
                                                    nonce:@"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC"
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);
    XCTAssertEqual(manager.keyPair, keyPair);

    [self deleteKeyWithTag:attributes.privateKeyIdentifier];
}

- (void)test_keyPair_whenExternalPairIsCleared_ShouldNotGenerateReplacement
{
    MSIDAssymetricKeyKeychainGenerator *generator = [self keyGenerator];
    MSIDAssymetricKeyLookupAttributes *attributes = [MSIDAssymetricKeyLookupAttributes new];
    attributes.privateKeyIdentifier = [NSString stringWithFormat:@"%@.%@", MSID_POP_TOKEN_PRIVATE_KEY, NSUUID.UUID.UUIDString];
    NSError *error = nil;
    MSIDAssymetricKeyPair *keyPair = [generator generateKeyPairForAttributes:attributes error:&error];
    XCTAssertNotNil(keyPair);
    XCTAssertNil(error);

    MSIDDevicePopManager *manager = [[MSIDDevicePopManager alloc] initWithExternalKeyPair:keyPair];
    [manager setValue:generator forKey:@"keyGeneratorFactory"];
    [manager setValue:attributes forKey:@"keyPairAttributes"];
    [manager setValue:nil forKey:@"keyPair"];

    XCTAssertNil(manager.keyPair);

    [self deleteKeyWithTag:attributes.privateKeyIdentifier];
}

- (void)test_createSignedAccess_DeletePublickey_ShouldRegeneratePublicKey_AndReturnSignedAT
{
    
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"accesToken";
    NSString *httpMethod = @"Post";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net/api/validateSHR";
    NSString *nonce = @"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC";
    NSError *error = nil;
    
    // Delete privateKey
    [self deleteKeyWithTag:MSID_POP_TOKEN_PRIVATE_KEY];
    
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);
}

- (void)test_createSignedAccess_InvalidAcessToken_ShouldReturnNilAndError
{
    
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"";
    NSString *httpMethod = @"Post";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net/api/validateSHR";
    NSString *nonce = @"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC";
    NSError *error = nil;
    
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(error);
    XCTAssertNil(signedAT);
}

- (void)test_createSignedAccess_InvalidHTTPMethod_ShouldReturnSignedAT
{
    
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"accessToken";
    NSString *httpMethod = @"";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net/api/validateSHR";
    NSString *nonce = @"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC";
    NSError *error = nil;
    
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);
}

- (void)test_createSignedAccess_InvalidRequestURL_ShouldReturnSignedAT
{
    
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"accessToken";
    NSString *httpMethod = @"POST";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net";
    NSString *nonce = @"48D1E0E2-2AB4-491A-87F9-BCBAAAD777CC";
    NSError *error = nil;
    
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);
}

- (void)test_createSignedAccess_InvalidNonce_ShouldReturnSignedAT
{
    
    MSIDDevicePopManager *manager = [self test_initWithValidCacheConfig];
    NSString *accesToken = @"accessToken";
    NSString *httpMethod = @"POST";
    NSString *requestUrl = @"https://signedhttprequest.azurewebsites.net/api/validateSHR";
    NSString *nonce = @"";
    NSError *error = nil;
    
    NSString *signedAT = [manager createSignedAccessToken:accesToken
                                               httpMethod:httpMethod
                                               requestUrl:requestUrl
                                                    nonce:nonce
                                                    error:&error];
    XCTAssertNotNil(signedAT);
    XCTAssertNil(error);
}

- (void)deleteKeyWithTag:(NSString *)tag
{
    NSDictionary *deleteKeyAttr = @{(id)kSecClass : (id)kSecClassKey,
                                    (id)kSecAttrApplicationTag : (id)[tag dataUsingEncoding:NSUTF8StringEncoding]};
    
    OSStatus status = SecItemDelete((CFDictionaryRef)deleteKeyAttr);
    BOOL deletionSucceeded = status == errSecSuccess || status == errSecItemNotFound;
    XCTAssertTrue(deletionSucceeded);
}

- (MSIDAssymetricKeyKeychainGenerator *)keyGenerator
{
#if TARGET_OS_IPHONE
    return [[MSIDAssymetricKeyKeychainGenerator alloc] initWithGroup:mockDefaultKeychainGroup error:nil];
#else
    return [[MSIDAssymetricKeyLoginKeychainGenerator alloc] initWithGroup:nil error:nil];
#endif
}

@end
