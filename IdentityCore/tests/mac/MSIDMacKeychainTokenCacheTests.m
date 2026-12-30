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

#import "MSIDBasicContext.h"
#import "MSIDAccountCacheItem.h"
#import "MSIDCredentialCacheItem.h"
#import "MSIDAppMetadataCacheItem.h"
#import "MSIDAccountCredentialCache.h"
#import "MSIDCacheItemJsonSerializer.h"
#import "MSIDCacheKey.h"
#import "MSIDClientInfo.h"
#import "MSIDDefaultAccountCacheKey.h"
#import "MSIDDefaultAccountCacheQuery.h"
#import "MSIDMacKeychainTokenCache+Test.h"
#import "MSIDTestIdentifiers.h"
#import "NSDictionary+MSIDTestUtil.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDKeychainUtil.h"
#import "MSIDKeychainUtil+Internal.h"
#import <XCTest/XCTest.h>
#import <objc/runtime.h>
#import "MSIDTestIdTokenUtil.h"
#import "MSIDAppMetadataCacheKey.h"
#import "MSIDAccountMetadataCacheKey.h"
#import "MSIDAccountMetadata.h"
#import "MSIDAccountMetadataCacheItem.h"
#import "MSIDMacCredentialStorageItem.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDDefaultSilentTokenRequest.h"
#import "MSIDDefaultTokenCacheAccessor.h"
#import "MSIDDefaultTokenResponseValidator.h"
#import "MSIDAADV2Oauth2Factory.h"
#import "MSIDAccountMetadataCacheAccessor.h"
#import "MSIDAccountIdentifier.h"
#import "MSIDRequestParameters.h"
#import "MSIDTokenResult.h"
#import "MSIDAccessToken.h"
#import "MSIDAccount.h"
#import "NSString+MSIDTestUtil.h"
#import "MSIDOAuth2Constants.h"
#import "MSIDDIContainer.h"
#import "MSIDLoginKeychainUtil.h"
#import "NSDate+MSIDExtensions.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDFlightManager.h"
#import "MSIDConstants.h"

@interface MSIDMacCacheTestDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *values;
- (id)objectForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
@end

@implementation MSIDMacCacheTestDefaults

- (id)objectForKey:(NSString *)key
{
    return self.values[key];
}

- (BOOL)boolForKey:(NSString *)key
{
    return [self.values[key] boolValue];
}

- (NSString *)stringForKey:(NSString *)key
{
    return self.values[key];
}

- (void)setObject:(id)value forKey:(NSString *)key
{
    self.values[key] = value;
}

- (void)setBool:(BOOL)value forKey:(NSString *)key
{
    self.values[key] = @(value);
}

- (void)removeObjectForKey:(NSString *)key
{
    [self.values removeObjectForKey:key];
}

@end

@interface MSIDMacCacheTestKeychainUtil : NSObject
@property (nonatomic, copy) NSString *teamId;
@property (nonatomic, copy) NSString *applicationBundleIdentifier;
@property (nonatomic) BOOL isAppEntitled;
- (NSString *)accessGroup:(NSString *)group;
@end

@implementation MSIDMacCacheTestKeychainUtil

- (NSString *)accessGroup:(NSString *)group
{
    return [NSString stringWithFormat:@"%@.%@", self.teamId, group];
}

@end

@interface MSIDMacCacheTestStorageState : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSArray<NSString *> *, NSDictionary *> *items;
@property (nonatomic, strong) NSError *readError;
@property (nonatomic, strong) NSDictionary<NSString *, NSError *> *readErrorsByAccount;
@property (nonatomic, strong) NSDictionary<NSString *, NSError *> *mutationErrorsByAccount;
@property (nonatomic, strong) NSDictionary<NSNumber *, NSError *> *clearErrorsByCreator;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *clearAttempts;
@property (nonatomic, strong) NSError *initializationError;
@property (nonatomic) NSUInteger initializationAttempts;
@property (nonatomic) NSUInteger failingInitializationAttempt;
@property (nonatomic) NSUInteger mutationAttempts;
@end

@implementation MSIDMacCacheTestStorageState
@end

@interface MSIDMacCacheTestStorage : MSIDMacACLKeychainAccessor
@property (nonatomic, strong) MSIDMacCacheTestStorageState *state;
@end

@implementation MSIDMacCacheTestStorage

- (nullable instancetype)initWithTrustedApplications:(nullable __unused NSArray *)applications
                                        accessLabel:(nonnull __unused NSString *)label
                                              error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    self = [super init];
    if (self)
    {
        _state = [MSIDDIContainer.sharedInstance resolveClass:MSIDMacCacheTestStorageState.class];
        _state.initializationAttempts++;
        if (_state.initializationError && _state.initializationAttempts == _state.failingInitializationAttempt)
        {
            if (error)
            {
                *error = _state.initializationError;
            }
            return nil;
        }
    }
    return self;
}

- (nonnull id)accessControlForSharedItems
{
    return @"test-shared-access-control";
}

- (nonnull id)accessControlForNonSharedItems
{
    return @"test-app-access-control";
}

- (nullable NSData *)getDataWithAttributes:(nonnull NSDictionary *)attributes
                                  context:(nullable __unused id<MSIDRequestContext>)context
                                    error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    NSError *readError = self.state.readErrorsByAccount[attributes[(id)kSecAttrAccount]];
    if (!readError)
    {
        readError = self.state.readError;
    }
    if (readError)
    {
        if (error)
        {
            *error = readError;
        }
        return nil;
    }
    NSArray *key = @[attributes[(id)kSecAttrAccount], attributes[(id)kSecAttrService]];
    return self.state.items[key][@"data"];
}

- (BOOL)saveData:(nonnull NSData *)data
     attributes:(nonnull NSDictionary *)attributes
        context:(nullable __unused id<MSIDRequestContext>)context
          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    self.state.mutationAttempts++;
    NSError *mutationError = self.state.mutationErrorsByAccount[attributes[(id)kSecAttrAccount]];
    if (mutationError)
    {
        if (error)
        {
            *error = mutationError;
        }
        return NO;
    }
    NSArray *key = @[attributes[(id)kSecAttrAccount], attributes[(id)kSecAttrService]];
    self.state.items[key] = @{@"data": [data copy], @"attributes": [attributes copy]};
    return YES;
}

- (BOOL)removeItemWithAttributes:(nonnull NSDictionary *)attributes
                        context:(nullable __unused id<MSIDRequestContext>)context
                          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    self.state.mutationAttempts++;
    NSError *mutationError = self.state.mutationErrorsByAccount[attributes[(id)kSecAttrAccount]];
    if (mutationError)
    {
        if (error)
        {
            *error = mutationError;
        }
        return NO;
    }
    NSArray *key = @[attributes[(id)kSecAttrAccount], attributes[(id)kSecAttrService]];
    [self.state.items removeObjectForKey:key];
    return YES;
}

- (BOOL)clearWithAttributes:(nonnull NSDictionary *)attributes
                   context:(nullable __unused id<MSIDRequestContext>)context
                     error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    NSNumber *creator = attributes[(id)kSecAttrCreator];
    [self.state.clearAttempts addObject:creator];
    NSError *clearError = self.state.clearErrorsByCreator[creator];
    if (clearError)
    {
        if (error)
        {
            *error = clearError;
        }
        return NO;
    }
    for (NSArray *key in self.state.items.allKeys)
    {
        NSDictionary *savedAttributes = self.state.items[key][@"attributes"];
        BOOL matches = YES;
        for (id attribute in attributes)
        {
            matches &= [savedAttributes[attribute] isEqual:attributes[attribute]];
        }
        if (matches)
        {
            [self.state.items removeObjectForKey:key];
        }
    }
    return YES;
}

@end

@interface MSIDDefaultSilentTokenRequest (DPoPCacheTests)

- (void)executeRequestImpl:(MSIDRequestCompletionBlock)completionBlock;

@end

@interface MSIDMacKeychainTokenCache (Internal)

- (MSIDMacCredentialStorageItem *)queryStorageItem:(BOOL)isShared
                                        serializer:(id<MSIDCacheItemSerializing>)serializer
                                           context:(id<MSIDRequestContext>)context
                                             error:(NSError **)error;

// Provide access to this internal method for testing:
- (BOOL)checkIfRecentlyModifiedItem:(nullable id<MSIDRequestContext>)context
                               time:(NSDate *)lastModificationTime
                                app:(NSString *)lastModificationApp;

@end

@interface MSIDMacKeychainTokenCacheTests : XCTestCase
{
    MSIDMacKeychainTokenCache *_dataSource;
    MSIDAccountCredentialCache *_cache;
    MSIDCacheItemJsonSerializer *_serializer;
    MSIDAccountCacheItem *_testAccount;
    MSIDDefaultAccountCacheKey *_testAccountKey;

    MSIDAccountCacheItem* _accountA;
    MSIDAccountCacheItem* _accountB;
    MSIDAccountCacheItem* _accountC;
    NSString* _homeAccountIdA;
    NSString* _homeAccountIdB;
    NSString* _homeAccountIdC;
    MSIDDefaultAccountCacheKey *_keyA;
    MSIDDefaultAccountCacheKey *_keyB;
    MSIDDefaultAccountCacheKey *_keyC;
    MSIDDefaultAccountCacheQuery *_queryAll;
}
@property (nonatomic, copy) NSString *testKeychainGroup;
@property (nonatomic, strong) NSMutableDictionary<NSArray<NSString *> *, NSDictionary *> *memoryStorage;
@property (nonatomic, strong) MSIDMacCacheTestDefaults *cacheDefaults;
@property (nonatomic, strong) MSIDMacCacheTestStorageState *storageState;
@end

@implementation MSIDMacKeychainTokenCacheTests

- (void)setUp
{
    [super setUp];
    [self installInMemoryStorage];
    NSError *error = nil;
    self.testKeychainGroup = [@"identitycore-cache-test." stringByAppendingString:[NSUUID UUID].UUIDString];
    // To ensure that the _dataSource is initialized, we need mark the loginKeychain as non-empty.
    // MSIDMacKeychainTokenCache::kLoginKeychainEmpty = @"LoginKeychainEmpty"
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    _dataSource = [self openTestKeychainCache];
    _cache = [[MSIDAccountCredentialCache alloc] initWithDataSource:_dataSource];
    _serializer = [MSIDCacheItemJsonSerializer new];
    XCTAssertTrue([_cache clearWithContext:nil error:&error]);
    XCTAssertNil(error);

    _homeAccountIdA = @"aaaaaaaa-0000-0000-0000-000000000000.00000000-0000-0000-0000-aaaaaaaaaaaa";
    _homeAccountIdB = @"bbbbbbbb-0000-0000-0000-000000000000.00000000-0000-0000-0000-bbbbbbbbbbbb";
    _homeAccountIdC = @"aaaaaaaa-0000-0000-0000-000000000000.00000000-0000-0000-0000-cccccccccccc";

    NSDictionary *accountDictionary = @{@"authority_type": @"MSSTS",
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": @"contoso.com",
                                         @"local_account_id": @"0000004-0000004-000004",
                                         @"given_name": @"First name",
                                         @"family_name": @"Last name",
                                         @"test": @"test2",
                                         @"test3": @"test4",
                                         @"home_account_id": DEFAULT_TEST_HOME_ACCOUNT_ID,
                                         @"username": @"username",
                                         @"alternative_account_id": @"alt",
                                         @"name": @"test user"
                                         };
    _testAccount = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionary error:&error];
    XCTAssertNil(error);
    _testAccountKey = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:_testAccount.homeAccountId
                                                                    environment:_testAccount.environment
                                                                          realm:_testAccount.realm
                                                                           type:_testAccount.accountType];
    _testAccountKey.username = _testAccount.username;

    NSDictionary *accountDictionaryA = @{@"authority_type": @"MSSTS",
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": @"realmA",
                                         @"local_account_id": @"localAccountIdA",
                                         @"given_name": @"GivenNameA",
                                         @"family_name": @"FamilyNameA",
                                         @"middle_name": @"MiddleNameA",
                                         @"home_account_id": _homeAccountIdA,
                                         @"username": @"usernameA",
                                         @"alternative_account_id": @"AltIdA",
                                         @"name": @"NameA"
                                         };
    NSDictionary *accountDictionaryB = @{@"authority_type": accountDictionaryA[@"authority_type"],
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": accountDictionaryA[@"realm"],
                                         @"local_account_id": @"localAccountIdB",
                                         @"given_name": @"GivenNameB",
                                         @"family_name": @"FamilyNameB",
                                         @"middle_name": @"MiddleNameB",
                                         @"home_account_id": _homeAccountIdB,
                                         @"username": @"usernameB",
                                         @"alternative_account_id": @"AltIdB",
                                         @"name": @"NameB"
                                         };
    NSDictionary *accountDictionaryC = @{@"authority_type": @"MSA",
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": accountDictionaryA[@"realm"],
                                         @"local_account_id": @"localAccountIdC",
                                         @"given_name": @"GivenNameC",
                                         @"family_name": @"FamilyNameC",
                                         @"middle_name": @"MiddleNameC",
                                         @"home_account_id": _homeAccountIdC,
                                         @"username": @"usernameC",
                                         @"alternative_account_id": @"AltIdC",
                                         @"name": @"NameC"
                                         };
    _accountA = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionaryA error:&error];
    XCTAssertNil(error);
    _accountB = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionaryB error:&error];
    XCTAssertNil(error);
    _accountC = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionaryC error:&error];
    XCTAssertNil(error);

    _keyA = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:_accountA.homeAccountId
                                                          environment:_accountA.environment
                                                                realm:_accountA.realm
                                                                 type:_accountA.accountType];
    _keyB = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:_accountB.homeAccountId
                                                          environment:_accountB.environment
                                                                realm:_accountB.realm
                                                                 type:_accountB.accountType];
    _keyC = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:_accountC.homeAccountId
                                                          environment:_accountC.environment
                                                                realm:_accountC.realm
                                                                 type:_accountC.accountType];
    _keyA.username = _accountA.username;
    _keyB.username = _accountB.username;
    _keyC.username = _accountC.username;

    // Ensure these test accounts don't already exist:
    BOOL result = [_dataSource removeAccountsWithKey:_keyA context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    result = [_dataSource removeAccountsWithKey:_keyB context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    result = [_dataSource removeAccountsWithKey:_keyC context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    _queryAll = [MSIDDefaultAccountCacheQuery new];
    _queryAll.realm = _accountA.realm;
    _queryAll.accountType = MSIDAccountTypeMSSTS;
    // Ensure accounts don't already match the queryAll search key:
    NSArray<MSIDAccountCacheItem *> *accountList = [_cache getAccountsWithQuery:_queryAll context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertTrue(accountList.count == 0);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
}

// Several tests utilize multiple accounts
- (void)multiAccountTestSetup
{
    // Write multiple accounts:
    NSError *error;
    BOOL result = [_dataSource saveAccount:_accountA key:_keyA serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    result = [_dataSource saveAccount:_accountB key:_keyB serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    result = [_dataSource saveAccount:_accountC key:_keyC serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
}

- (void)multiAccountTestCleanup
{
    // Post-test cleanup:
    NSError *error;
    BOOL result = [_dataSource removeAccountsWithKey:_keyA context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    result = [_dataSource removeAccountsWithKey:_keyB context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    result = [_dataSource removeAccountsWithKey:_keyC context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    NSArray<MSIDAccountCacheItem *> *accountList = [_dataSource accountsWithKey:_queryAll serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertTrue(accountList.count == 0);
}

- (MSIDMacKeychainTokenCache *)openTestKeychainCache
{
    NSError *error = nil;
    MSIDMacKeychainTokenCache *cache = [[MSIDMacKeychainTokenCache alloc] initWithGroup:self.testKeychainGroup
                                                                trustedApplications:nil
                                                                              error:&error];
    XCTAssertNotNil(cache);
    XCTAssertNil(error);
    return cache;
}

- (void)installInMemoryStorage
{
    MSIDDIContainer *container = MSIDDIContainer.sharedInstance;
    [container reset];
    self.memoryStorage = [NSMutableDictionary new];
    self.storageState = [MSIDMacCacheTestStorageState new];
    self.storageState.items = self.memoryStorage;
    self.storageState.clearAttempts = [NSMutableArray new];
    self.cacheDefaults = [MSIDMacCacheTestDefaults new];
    self.cacheDefaults.values = [NSMutableDictionary new];
    MSIDMacCacheTestStorageState *state = self.storageState;
    MSIDMacCacheTestDefaults *defaults = self.cacheDefaults;
    MSIDMacCacheTestKeychainUtil *keychainUtil = [MSIDMacCacheTestKeychainUtil new];
    keychainUtil.teamId = @"FakeTeamId";
    keychainUtil.applicationBundleIdentifier = @"identitycore.cache.tests";
    keychainUtil.isAppEntitled = YES;

    [container registerClass:MSIDMacCacheTestStorageState.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return state;
    }];
    [container registerClass:MSIDMacACLKeychainAccessor.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return MSIDMacCacheTestStorage.class;
    }];
    [container registerClass:NSUserDefaults.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return defaults;
    }];
    [container registerClass:MSIDKeychainUtil.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return keychainUtil;
    }];
    [container registerClass:MSIDLoginKeychainUtil.class lifetime:MSIDDIContainerLifetimeSingleton factory:^id
    {
        return keychainUtil;
    }];
}

- (void)tearDown
{
    NSError *error = nil;
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    BOOL cleared = !_cache || [_cache clearWithContext:nil error:&error];
    _cache = nil;
    _dataSource = nil;
    XCTAssertEqual(self.memoryStorage.count, 0U);
    [MSIDDIContainer.sharedInstance reset];
    self.memoryStorage = nil;
    self.cacheDefaults = nil;
    self.storageState = nil;
    [super tearDown];
    XCTAssertTrue(cleared);
    XCTAssertNil(error);
}

- (void)testInitWithGroup_whenNoLoginKeychainEmptyKeySet_shouldReturnNonNil
{
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    
    NSError *error = nil;
    MSIDMacKeychainTokenCache *keychainTokenCache = [[MSIDMacKeychainTokenCache alloc] initWithGroup:nil trustedApplications:nil error:&error];
    
    XCTAssertNotNil(keychainTokenCache);
    XCTAssertNil(error);
}

- (void)testLegacyMutations_whenReadsAreSkipped_shouldFailWithoutChangingPersistedBlobs
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    MSIDAppMetadataCacheItem *appMetadata = [self createAppMetadataCacheItem:nil];
    MSIDCacheKey *appKey = [appMetadata generateCacheKey];
    MSIDAccountMetadataCacheItem *accountMetadata = [[MSIDAccountMetadataCacheItem alloc] initWithClientId:@"client"];
    MSIDAccountMetadataCacheKey *metadataKey = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:accountMetadata.clientId];
    XCTAssertTrue([_cache saveCredential:bearer context:nil error:&error]);
    XCTAssertTrue([_dataSource saveAccount:_testAccount key:_testAccountKey serializer:_serializer context:nil error:&error]);
    XCTAssertTrue([_dataSource saveAppMetadata:appMetadata key:appKey serializer:_serializer context:nil error:&error]);
    XCTAssertTrue([_dataSource saveAccountMetadata:accountMetadata key:metadataKey serializer:_serializer context:nil error:&error]);
    XCTAssertNil(error);
    NSDictionary *appBefore = [_dataSource queryStorageItem:NO serializer:_serializer context:nil error:&error].jsonDictionary;
    NSDictionary *sharedBefore = [_dataSource queryStorageItem:YES serializer:_serializer context:nil error:&error].jsonDictionary;
    XCTAssertNotNil(appBefore);
    XCTAssertNotNil(sharedBefore);
    XCTAssertNil(error);

    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    XCTAssertNil([reopened tokenWithKey:[bearer generateCacheKey] serializer:_serializer context:nil error:&error]);
    XCTAssertNil(error);
    NSArray *mutations = @[
        ^BOOL(NSError **mutationError)
        {
            return [reopened saveToken:bearer key:[bearer generateCacheKey] serializer:self->_serializer context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened saveAccount:self->_accountA key:self->_keyA serializer:self->_serializer context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened saveAppMetadata:appMetadata key:appKey serializer:self->_serializer context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened saveAccountMetadata:accountMetadata key:metadataKey serializer:self->_serializer context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened removeTokensWithKey:[bearer generateCacheKey] context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened removeAccountsWithKey:self->_testAccountKey context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened removeMetadataItemsWithKey:appKey context:nil error:mutationError];
        },
        ^BOOL(NSError **mutationError)
        {
            return [reopened removeAccountMetadataForKey:metadataKey context:nil error:mutationError];
        }
    ];
    for (BOOL (^mutation)(NSError **) in mutations)
    {
        NSError *mutationError = nil;
        XCTAssertFalse(mutation(&mutationError));
        XCTAssertEqualObjects(mutationError.domain, MSIDErrorDomain);
        XCTAssertEqual(mutationError.code, MSIDErrorInternal);
    }

    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *verified = [self openTestKeychainCache];
    XCTAssertEqualObjects([verified queryStorageItem:NO serializer:_serializer context:nil error:&error].jsonDictionary, appBefore);
    XCTAssertEqualObjects([verified queryStorageItem:YES serializer:_serializer context:nil error:&error].jsonDictionary, sharedBefore);
    XCTAssertNil(error);
}

- (void)testLegacyMutations_whenEmptySharedReadMarksHint_shouldAllowWarmedCleanup
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    XCTAssertTrue([_cache saveCredential:bearer context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertEqual([_dataSource accountsWithKey:_queryAll serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertNil(error);
    XCTAssertTrue([self.cacheDefaults boolForKey:@"LoginKeychainEmpty"]);

    MSIDCredentialCacheItem *replacement = [self createTestAccessTokenCacheItem];
    replacement.secret = @"replacement";
    XCTAssertTrue([_cache saveCredential:replacement context:nil error:&error]);
    XCTAssertNil(error);
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = bearer.homeAccountId;
    query.environment = bearer.environment;
    query.matchAnyCredentialType = YES;
    NSArray *enumerated = [_cache getCredentialsWithQuery:query context:nil error:&error];
    XCTAssertEqual(enumerated.count, 1U);
    XCTAssertNil(error);
    XCTAssertTrue([self.cacheDefaults boolForKey:@"LoginKeychainEmpty"]);

    // A second writer adds an item absent from the first cache's memory.
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDCredentialCacheItem *idToken = [self createTestIDTokenCacheItem];
    MSIDAccountCredentialCache *otherWriter = [[MSIDAccountCredentialCache alloc] initWithDataSource:[self openTestKeychainCache]];
    XCTAssertTrue([otherWriter saveCredential:idToken context:nil error:&error]);
    XCTAssertNil(error);
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    NSDictionary *beforeRemoval = [self.memoryStorage copy];
    self.storageState.readError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    XCTAssertFalse([_cache removeCredential:replacement context:nil error:&error]);
    XCTAssertEqualObjects(error, self.storageState.readError);
    XCTAssertEqualObjects(self.memoryStorage, beforeRemoval);
    self.storageState.readError = nil;
    error = nil;
    XCTAssertTrue([_cache removeCredentialsWithQuery:query context:nil error:&error]);
    XCTAssertNil(error);

    error = nil;
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDCredentialCacheItem *restored = [reopened tokenWithKey:[bearer generateCacheKey] serializer:_serializer context:nil error:&error];
    XCTAssertNil(restored);
    XCTAssertEqualObjects([reopened tokenWithKey:[idToken generateCacheKey] serializer:_serializer context:nil error:&error].secret, idToken.secret);
    XCTAssertNil(error);
}

- (void)testAccountAccessor_whenFirstSharedReadIsEmpty_shouldSaveFirstAccount
{
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDAccountCredentialCache *cache = [[MSIDAccountCredentialCache alloc] initWithDataSource:[self openTestKeychainCache]];
    NSError *error = nil;
    XCTAssertTrue([cache saveAccount:_testAccount context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertFalse([self.cacheDefaults boolForKey:@"LoginKeychainEmpty"]);

    MSIDAccountCredentialCache *reopened = [[MSIDAccountCredentialCache alloc] initWithDataSource:[self openTestKeychainCache]];
    NSArray *accounts = [reopened getAccountsWithQuery:[MSIDDefaultAccountCacheQuery new] context:nil error:&error];
    XCTAssertEqual(accounts.count, 1U);
    XCTAssertEqualObjects(accounts.firstObject, _testAccount);
    XCTAssertNil(error);
}

- (void)testAccountAccessor_whenAcquisitionHasOnlyATAndIDToken_shouldSaveAndReopen
{
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDAccountCredentialCache *cache = [[MSIDAccountCredentialCache alloc] initWithDataSource:[self openTestKeychainCache]];
    NSError *error = nil;
    MSIDCredentialCacheItem *accessToken = [self createTestAccessTokenCacheItem];
    MSIDCredentialCacheItem *idToken = [self createTestIDTokenCacheItem];
    XCTAssertTrue([cache saveCredential:accessToken context:nil error:&error]);
    XCTAssertTrue([cache saveCredential:idToken context:nil error:&error]);
    XCTAssertTrue([cache saveAccount:_testAccount context:nil error:&error]);
    XCTAssertNil(error);

    MSIDAccountCredentialCache *reopened = [[MSIDAccountCredentialCache alloc] initWithDataSource:[self openTestKeychainCache]];
    for (MSIDCredentialCacheItem *credential in @[accessToken, idToken])
    {
        MSIDDefaultCredentialCacheKey *key = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:credential.homeAccountId
                                                                                          environment:credential.environment
                                                                                             clientId:credential.clientId
                                                                                       credentialType:credential.credentialType];
        key.realm = credential.realm;
        key.target = credential.target;
        XCTAssertEqualObjects([reopened getCredential:key context:nil error:&error].secret, credential.secret);
        XCTAssertNil(error);
    }
    XCTAssertEqual([reopened getAccountsWithQuery:[MSIDDefaultAccountCacheQuery new] context:nil error:&error].count, 1U);
    XCTAssertNil(error);
}

- (void)testLegacyMutations_whenReadFails_shouldNotTreatStoreAsWarmed
{
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *cache = [self openTestKeychainCache];
    self.storageState.readError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    NSError *error = nil;
    XCTAssertNil([cache accountsWithKey:_queryAll serializer:_serializer context:nil error:&error]);
    XCTAssertEqualObjects(error, self.storageState.readError);
    self.storageState.readError = nil;
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    error = nil;
    XCTAssertFalse([cache saveAccount:_testAccount key:_testAccountKey serializer:_serializer context:nil error:&error]);
    XCTAssertEqual(error.code, MSIDErrorInternal);
    XCTAssertEqual(self.memoryStorage.count, 0U);
}

- (void)testDPoPCredentials_whenEmptyHintNamespaceFails_shouldPreserveInitializationOrReadError
{
    NSError *initializationError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecParam userInfo:nil];
    NSError *readError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    for (NSError *expectedError in @[initializationError, readError])
    {
        self.storageState.initializationError = initializationError;
        self.storageState.failingInitializationAttempt = expectedError == initializationError
            ? self.storageState.initializationAttempts + 2 : 0;
        self.storageState.readError = expectedError == readError ? readError : nil;
        NSError *error = nil;
        MSIDMacKeychainTokenCache *cache = [[MSIDMacKeychainTokenCache alloc] initWithGroup:self.testKeychainGroup
                                                                  trustedApplications:nil
                                                                                error:&error];
        XCTAssertNotNil(cache);
        XCTAssertNil(error);
        MSIDCredentialCacheItem *item = [self createDPoPAccessTokenForKey:@"Key-X"];
        XCTAssertNil([cache tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertEqualObjects(error, expectedError);
        XCTAssertEqual(self.memoryStorage.count, 0U);
        XCTAssertTrue([self.cacheDefaults boolForKey:@"LoginKeychainEmpty"]);
    }
    self.storageState.initializationError = nil;
    self.storageState.readError = nil;
}

- (void)testDPoPCredentials_whenEnumerationReadFails_shouldReturnOriginalErrorWithoutPartialResults
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    MSIDCredentialCacheItem *dpop = [self createTestAccessTokenCacheItem];
    dpop.credentialType = MSIDAccessTokenDPoPType;
    dpop.tokenType = @"DPoP";
    dpop.kid = @"Key-X";
    for (MSIDCredentialCacheItem *item in @[bearer, refreshToken, dpop])
    {
        XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
        XCTAssertNil(error);
    }

    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = bearer.homeAccountId;
    query.environment = bearer.environment;
    query.matchAnyCredentialType = YES;
    NSDictionary *persisted = [self.memoryStorage copy];
    for (NSArray<NSString *> *storageKey in persisted)
    {
        error = nil;
        MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
        XCTAssertNotNil([reopened tokenWithKey:[dpop generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertNil(error);
        NSError *expectedError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecInteractionNotAllowed userInfo:nil];
        self.storageState.readErrorsByAccount = @{storageKey.firstObject: expectedError};
        error = nil;
        XCTAssertNil([reopened tokensWithKey:query serializer:_serializer context:nil error:&error]);
        XCTAssertEqualObjects(error, expectedError);
        XCTAssertNil([reopened tokensWithKey:query serializer:_serializer context:nil error:nil]);
        XCTAssertEqualObjects(self.memoryStorage, persisted);
        self.storageState.readErrorsByAccount = nil;
    }
    XCTAssertEqual(persisted.count, 3U);
}

- (void)testLegacyMutations_whenSharedReadOrWriteFails_shouldContinueCleanupAndPreserveFirstError
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    MSIDCredentialCacheItem *dpop = [self createTestAccessTokenCacheItem];
    dpop.credentialType = MSIDAccessTokenDPoPType;
    dpop.tokenType = @"DPoP";
    dpop.kid = @"Key-X";
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = bearer.homeAccountId;
    query.environment = bearer.environment;
    query.matchAnyCredentialType = YES;
    NSString *sharedAccount = _dataSource.keychainGroup;
    NSString *appAccount = [sharedAccount stringByAppendingString:@"-identitycore.cache.tests"];
    NSString *dpopAccount = [NSString stringWithFormat:@"%@.caller-key-dpop-identitycore.cache.tests", sharedAccount];
    NSError *expectedError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecInteractionNotAllowed userInfo:nil];
    NSError *laterError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    for (NSNumber *failRead in @[@YES, @NO])
    {
        error = nil;
        XCTAssertTrue([_cache saveAccount:_testAccount context:nil error:&error]);
        for (MSIDCredentialCacheItem *item in @[bearer, refreshToken, dpop])
        {
            XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
            XCTAssertNil(error);
        }
        NSMutableDictionary *expectedPersisted = [self.memoryStorage mutableCopy];
        for (NSArray<NSString *> *storageKey in self.memoryStorage.allKeys)
        {
            if ([storageKey.firstObject isEqualToString:appAccount])
            {
                [expectedPersisted removeObjectForKey:storageKey];
            }
        }
        XCTAssertEqual(expectedPersisted.count, 2U);
        MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
        self.storageState.readErrorsByAccount = failRead.boolValue ? @{sharedAccount: expectedError} : nil;
        self.storageState.mutationErrorsByAccount = @{
            sharedAccount: expectedError,
            dpopAccount: laterError
        };
        self.storageState.mutationAttempts = 0;
        error = nil;
        XCTAssertFalse([reopened removeTokensWithKey:query context:nil error:&error]);
        XCTAssertEqualObjects(error, expectedError);
        XCTAssertEqual(self.storageState.mutationAttempts, failRead.boolValue ? 2U : 3U);
        XCTAssertEqualObjects(self.memoryStorage, expectedPersisted);
        self.storageState.readErrorsByAccount = nil;
        self.storageState.mutationErrorsByAccount = nil;
    }
}

- (void)testClearWithContext_whenNamespacesFail_shouldAttemptBothAndPreserveFirstError
{
    NSError *legacyError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecInteractionNotAllowed userInfo:nil];
    NSError *namespaceError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    NSNumber *legacyCreator = @((uint32_t)_dataSource.keychainGroup.hash);
    NSString *namespaceGroup = [_dataSource.keychainGroup stringByAppendingString:@".caller-key-dpop"];
    NSNumber *namespaceCreator = @((uint32_t)namespaceGroup.hash);
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    refreshToken.secret = @"test-refresh-token";
    MSIDCredentialCacheItem *dpop = [self createTestAccessTokenCacheItem];
    dpop.credentialType = MSIDAccessTokenDPoPType;
    dpop.tokenType = @"DPoP";
    dpop.kid = @"Key-X";
    NSArray<MSIDCredentialCacheItem *> *credentials = @[bearer, refreshToken, dpop];
    NSArray<MSIDCacheKey *> *keys = @[[bearer generateCacheKey], [refreshToken generateCacheKey], [dpop generateCacheKey]];

    for (NSNumber *allAccounts in @[@NO, @YES])
    {
        for (NSNumber *nullErrorPointer in @[@NO, @YES])
        {
            for (NSUInteger failures = 0; failures < 4; failures++)
            {
                NSString *iteration = [NSString stringWithFormat:@"failureMask=%lu entry=%@ nullErrorPointer=%@",
                                       (unsigned long)failures, allAccounts.boolValue ? @"allAccounts" : @"direct", nullErrorPointer];
                [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
                NSError * __autoreleasing error = nil;
                for (MSIDCredentialCacheItem *item in credentials)
                {
                    XCTAssertTrue([_cache saveCredential:item context:nil error:&error], @"%@ credentialType=%ld", iteration, (long)item.credentialType);
                    XCTAssertNil(error, @"%@ credentialType=%ld", iteration, (long)item.credentialType);
                }
                XCTAssertEqual(self.memoryStorage.count, 3U, @"%@", iteration);
                MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
                for (NSUInteger index = 0; index < credentials.count; index++)
                {
                    MSIDCredentialCacheItem *item = credentials[index];
                    NSError *readError = nil;
                    MSIDCredentialCacheItem *seeded = [reopened tokenWithKey:keys[index] serializer:_serializer context:nil error:&readError];
                    XCTAssertNotNil(seeded, @"%@ seed credentialType=%ld", iteration, (long)item.credentialType);
                    XCTAssertEqualObjects(seeded.secret, item.secret, @"%@ seed credentialType=%ld", iteration, (long)item.credentialType);
                    XCTAssertNil(readError, @"%@ seed credentialType=%ld", iteration, (long)item.credentialType);
                }
                NSMutableDictionary *clearErrors = [NSMutableDictionary new];
                if (failures & 1)
                {
                    clearErrors[legacyCreator] = legacyError;
                }
                if (failures & 2)
                {
                    clearErrors[namespaceCreator] = namespaceError;
                }
                self.storageState.clearErrorsByCreator = clearErrors;
                [self.storageState.clearAttempts removeAllObjects];
                MSIDDefaultTokenCacheAccessor *accessor = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:reopened otherCacheAccessors:nil];
                NSError * __autoreleasing *errorPointer = nullErrorPointer.boolValue ? nil : &error;
                BOOL cleared = allAccounts.boolValue
                    ? [accessor clearCacheForAllAccountsWithContext:nil error:errorPointer]
                    : [reopened clearWithContext:nil error:errorPointer];
                XCTAssertEqual(cleared, failures == 0, @"%@", iteration);
                XCTAssertEqualObjects(self.storageState.clearAttempts, (@[legacyCreator, namespaceCreator]), @"%@", iteration);
                NSError *expectedError = (failures & 1) ? legacyError : clearErrors[namespaceCreator];
                XCTAssertEqual(error, nullErrorPointer.boolValue ? nil : expectedError, @"%@", iteration);

                self.storageState.clearErrorsByCreator = nil;
                MSIDMacKeychainTokenCache *verified = [self openTestKeychainCache];
                for (NSUInteger index = 0; index < credentials.count; index++)
                {
                    MSIDCredentialCacheItem *item = credentials[index];
                    BOOL shouldRemain = item == dpop ? (failures & 2) != 0 : (failures & 1) != 0;
                    NSError *readError = nil;
                    MSIDCredentialCacheItem *restored = [verified tokenWithKey:keys[index] serializer:_serializer context:nil error:&readError];
                    XCTAssertEqual(restored != nil, shouldRemain, @"%@ retained credentialType=%ld", iteration, (long)item.credentialType);
                    if (shouldRemain)
                    {
                        XCTAssertEqualObjects(restored.secret, item.secret, @"%@ retained credentialType=%ld", iteration, (long)item.credentialType);
                    }
                    XCTAssertNil(readError, @"%@ retained credentialType=%ld", iteration, (long)item.credentialType);
                }
                NSError *cleanupError = nil;
                XCTAssertTrue([_cache clearWithContext:nil error:&cleanupError], @"%@", iteration);
                XCTAssertNil(cleanupError, @"%@", iteration);
                XCTAssertEqual(self.memoryStorage.count, 0U, @"%@", iteration);
            }
        }
    }
}

- (void)testDPoPCredentials_whenNamespaceRemovalFails_shouldKeepSuccessfulLegacyCleanup
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    MSIDCredentialCacheItem *dpop = [self createTestAccessTokenCacheItem];
    dpop.credentialType = MSIDAccessTokenDPoPType;
    dpop.tokenType = @"DPoP";
    dpop.kid = @"Key-X";
    for (MSIDCredentialCacheItem *item in @[bearer, refreshToken, dpop])
    {
        XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
        XCTAssertNil(error);
    }

    NSString *dpopAccount = [NSString stringWithFormat:@"%@.caller-key-dpop-identitycore.cache.tests", _dataSource.keychainGroup];
    NSMutableDictionary *expectedPersisted = [self.memoryStorage mutableCopy];
    for (NSArray<NSString *> *storageKey in self.memoryStorage.allKeys)
    {
        if (![storageKey.firstObject isEqualToString:dpopAccount])
        {
            [expectedPersisted removeObjectForKey:storageKey];
        }
    }
    XCTAssertEqual(expectedPersisted.count, 1U);
    NSError *expectedError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    self.storageState.mutationErrorsByAccount = @{dpopAccount: expectedError};
    self.storageState.mutationAttempts = 0;
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = bearer.homeAccountId;
    query.environment = bearer.environment;
    query.matchAnyCredentialType = YES;
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    XCTAssertFalse([reopened removeTokensWithKey:query context:nil error:&error]);
    XCTAssertEqualObjects(error, expectedError);
    XCTAssertEqual(self.storageState.mutationAttempts, 3U);
    XCTAssertEqualObjects(self.memoryStorage, expectedPersisted);
    self.storageState.mutationErrorsByAccount = nil;
}

- (void)testMacKeychainCache_whenAccountWritten_writesAccountToKeychain
{
    NSError *error;
    BOOL result = [_dataSource saveAccount:_testAccount key:_testAccountKey serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    // Verify that the account was written to the keychain by reading it back and comparing:
    MSIDAccountCacheItem *account2 = [_dataSource accountWithKey:_testAccountKey
                                                      serializer:_serializer
                                                         context:nil
                                                           error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(_testAccount, account2);
}

- (void)testMacKeychainCache_whenAccountOverwritten_writesMergedAccountToKeychain
{
    NSError *error;
    NSDictionary *accountDictionary1 = @{@"authority_type": @"MSSTS",
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": @"realmA",
                                         @"local_account_id": @"localAccountIdA",
                                         @"given_name": @"GivenNameA",
                                         @"family_name": @"FamilyNameA",
                                         @"middle_name": @"MiddleNameA",
                                         @"home_account_id": _homeAccountIdA,
                                         @"username": @"usernameA",
                                         @"alternative_account_id": @"AltIdA",
                                         @"name": @"NameA",
                                         @"key1": @"value1",
                                         @"key2": @"value2",
                                         };
    NSDictionary *accountDictionary2 = @{@"authority_type": @"MSSTS",
                                         @"environment": DEFAULT_TEST_ENVIRONMENT,
                                         @"realm": accountDictionary1[@"realm"],
                                         @"local_account_id": @"localAccountIdB",
                                         @"given_name": @"GivenNameB",
                                         @"family_name": @"FamilyNameB",
                                         @"middle_name": @"MiddleNameB",
                                         @"home_account_id": accountDictionary1[@"home_account_id"],
                                         @"username": @"usernameB",
                                         @"alternative_account_id": @"AltIdB",
                                         @"name": @"NameB",
                                         @"key1": @"VALUE1",
                                         @"key3": @"VALUE3",
                                         };
    MSIDAccountCacheItem* account1 = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionary1 error:&error];
    XCTAssertNil(error);
    MSIDAccountCacheItem* account2 = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:accountDictionary2 error:&error];
    XCTAssertNil(error);

    MSIDDefaultAccountCacheKey *key1 = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:account1.homeAccountId
                                                                                     environment:account1.environment
                                                                                           realm:account1.realm
                                                                                            type:account1.accountType];
    MSIDDefaultAccountCacheKey *key2 = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:account2.homeAccountId
                                                                                     environment:account2.environment
                                                                                           realm:account2.realm
                                                                                            type:account2.accountType];
    key1.username = account1.username;
    key2.username = account2.username;

    // Seed existing account data before exercising the merge, without marking the legacy store empty.
    BOOL result = [_dataSource saveAccount:account1 key:key1 serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    result = [_cache saveAccount:account2 context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    // merge the dictionaries
    NSMutableDictionary *expectedDictionary = [accountDictionary1 mutableCopy];
    [expectedDictionary addEntriesFromDictionary:accountDictionary2];
    MSIDAccountCacheItem* expectedAccount = [[MSIDAccountCacheItem alloc] initWithJSONDictionary:expectedDictionary error:&error];
    XCTAssertNil(error);

    MSIDAccountCacheItem *actualAccount = [_cache getAccount:key2
                                                     context:nil
                                                       error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(actualAccount);
    XCTAssertEqualObjects(expectedAccount, actualAccount);

    result = [_dataSource removeAccountsWithKey:key2 context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    // removing with key2 should delete the same keychain item referred to by key1 since they
    // have the same primary key values
    MSIDAccountCacheItem *deletedAccountA = [_dataSource accountWithKey:key1
                                                             serializer:_serializer
                                                                context:nil
                                                                  error:&error];
    XCTAssertNil(deletedAccountA);
}

- (void)testRemoveAccountsWithKey_whenKeyIsValid_shouldRemoveItem
{
    NSError *error;
    BOOL result = [_dataSource saveAccount:_testAccount key:_testAccountKey serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    MSIDAccountCacheItem *account2 = [_dataSource accountWithKey:_testAccountKey
                                                      serializer:_serializer
                                                         context:nil
                                                           error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(_testAccount, account2);

    result = [_dataSource removeAccountsWithKey:_testAccountKey context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    account2 = [_dataSource accountWithKey:_testAccountKey serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNil(account2);
}

- (void)testAccountsWithKey_whenAccountMissing_shouldNotReturnError
{
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    
    NSError *error;
    NSString* accountId = @"AnotherTestAccountId";
    MSIDDefaultAccountCacheKey *key = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:accountId
                                                                                    environment:_testAccount.environment
                                                                                          realm:_testAccount.realm
                                                                                           type:_testAccount.accountType];
    _testAccountKey.username = _testAccount.username;

    // make sure it's not there
    BOOL result = [_dataSource removeAccountsWithKey:key context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);

    // verify we can't retrieve it
    MSIDAccountCacheItem *account2 = [_dataSource accountWithKey:key serializer:_serializer context:nil error:&error];
    XCTAssertNil(error); // "not found" isn't an error
    XCTAssertNil(account2);
    
    BOOL loginKeychainEmptyKeySet = [self.cacheDefaults boolForKey:@"LoginKeychainEmpty"];

    XCTAssertEqual(loginKeychainEmptyKeySet, YES);
}

- (void)testAccountsWithKey_whenLoginKeychainEmptyKeySet_andAccountPresent_shouldNotReturnAccounts
{
    [self multiAccountTestSetup];
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    // remove accounts from memory only
    for (MSIDDefaultAccountCacheKey *key in @[_keyA, _keyB, _keyC]) {
        [_dataSource.sharedStorageItem removeStoredItemForKey:key];
    }
    NSError *error;
    NSArray<MSIDAccountCacheItem *> *foundAccounts = [_cache getAccountsWithQuery:_queryAll context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertEqual([foundAccounts count], 0);
}

- (void)testAccountsWithQuery_whenMultipleAccountsPresent_shouldReturnExpectedAccounts
{
    [self multiAccountTestSetup];

    // Verify reading multiple accounts returns the expected accounts:
    NSError *error;
    NSArray<MSIDAccountCacheItem *> *foundAccounts = [_cache getAccountsWithQuery:_queryAll context:nil error:&error];
    XCTAssertNil(error);
    NSArray<MSIDAccountCacheItem *> *expectedAccounts = [[NSArray alloc] initWithObjects:_accountA, _accountB, nil];
    BOOL isAccountListSame = [self arraysContainSameObjects:foundAccounts andOtherArray:expectedAccounts];
    XCTAssertTrue(isAccountListSame);
    [self multiAccountTestCleanup];
}

- (void)testAccountsWithQuery_whenRealmSpecified_shouldReturnExpectedAccounts
{
    [self multiAccountTestSetup];

    // Verify a smaller subset is retrieved with a different query
    NSError *error;
    MSIDDefaultAccountCacheQuery *query = [MSIDDefaultAccountCacheQuery new];
    query.realm = _accountA.realm;
    query.accountType = _accountA.accountType;
    NSArray<MSIDAccountCacheItem *> *foundAccounts = [_cache getAccountsWithQuery:query context:nil error:&error];
    XCTAssertNil(error);
    NSArray<MSIDAccountCacheItem *> *expectedAccounts = [[NSArray alloc] initWithObjects:_accountA, _accountB, nil];
    BOOL isAccountListSame = [self arraysContainSameObjects:foundAccounts andOtherArray:expectedAccounts];
    XCTAssertTrue(isAccountListSame);
    
    [self multiAccountTestCleanup];
}

- (void)testAccountsWithQuery_whenHomeAccountIdSpecified_shouldReturnExpectedAccount
{
    [self multiAccountTestSetup];

    // Verify a partial account key query
    NSError *error;
    NSArray<MSIDAccountCacheItem *> *accountList;
    MSIDAccountCacheItem *expectedAccount = _accountB;
    MSIDDefaultAccountCacheQuery *query = [MSIDDefaultAccountCacheQuery new];
    query.homeAccountId = _accountB.homeAccountId;
    query.accountType = MSIDAccountTypeMSSTS;
    accountList = [_cache getAccountsWithQuery:query context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertTrue(accountList.count == 1);
    MSIDAccountCacheItem *actualAccount = accountList.firstObject;
    XCTAssertNotNil(actualAccount);
    XCTAssertTrue([expectedAccount isEqual:actualAccount]);

    [self multiAccountTestCleanup];
}

- (void)testAccountWithKey_whenAccountPresent_shouldReturnExpectedAccount
{
    [self multiAccountTestSetup];

    // Verify reading accounts with one key returns only the one expected account:
    NSError *error;
    MSIDAccountCacheItem *expectedAccount = _accountC;
    MSIDAccountCacheItem *actualAccount = [_dataSource accountWithKey:_keyC serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(actualAccount);
    XCTAssertTrue([expectedAccount isEqual:actualAccount]);

    [self multiAccountTestCleanup];
}

- (void)testMacKeychainCache_whenAccessTokenWritten_writesAccessTokenToKeychain
{
    NSError *error;
    MSIDCredentialCacheItem *token1 = [self createTestAccessTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:token1.homeAccountId
                                                                                          environment:token1.environment
                                                                                             clientId:token1.clientId
                                                                                       credentialType:MSIDAccessTokenType];
    
    key.realm = @"contoso.com";
    key.target = @"user.read user.write";
    BOOL result = [_dataSource saveToken:token1 key:key serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    
    // Verify that the account was written to the keychain by reading it back and comparing:
    MSIDCredentialCacheItem *token2 = [_dataSource tokenWithKey:key
                                                   serializer:_serializer
                                                      context:nil
                                                        error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(token1, token2);
}

- (void)testMacKeychainCache_whenIdTokenWritten_writesIdTokenToKeychain
{
    NSError *error;
    MSIDCredentialCacheItem *token1 = [self createTestIDTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:token1.homeAccountId
                                                                                          environment:token1.environment
                                                                                             clientId:token1.clientId
                                                                                       credentialType:MSIDIDTokenType];
    
    key.realm = @"contoso.com";
    BOOL result = [_dataSource saveToken:token1 key:key serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    
    // Verify that the idtoken was written to the keychain by reading it back and comparing:
    MSIDCredentialCacheItem *token2 = [_dataSource tokenWithKey:key
                                                     serializer:_serializer
                                                        context:nil
                                                          error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(token1, token2);
}

- (void)testMacKeychainCache_whenAppMetadataWritten_writesAppMetadataToKeychain
{
    NSError *error;
    MSIDAppMetadataCacheItem *appMetadata1 = [self createAppMetadataCacheItem:nil];
    MSIDAppMetadataCacheKey *key = [[MSIDAppMetadataCacheKey alloc] initWithClientId:appMetadata1.clientId
                                                                         environment:appMetadata1.environment
                                                                            familyId:appMetadata1.familyId
                                                                         generalType:MSIDAppMetadataType];
    
    BOOL result = [_dataSource saveAppMetadata:appMetadata1 key:key serializer:_serializer context:nil error:&error];
    XCTAssertTrue(result);
    XCTAssertNil(error);
    
    // Verify that the appmetadata was written to the keychain by reading it back and comparing:
    NSArray<MSIDAppMetadataCacheItem *> *appMetadataItems = [_dataSource appMetadataEntriesWithKey:key serializer:_serializer context:nil error:&error];
    XCTAssertTrue([appMetadataItems count] == 1);
    XCTAssertEqualObjects(appMetadataItems[0], appMetadata1);
    XCTAssertNil(error);
}

- (void)testSaveAppMetadataWithKey_whenItemAlreadyExistInKeychain_shouldUpdateIt
{
    MSIDAppMetadataCacheItem *appMetadata1 = [MSIDAppMetadataCacheItem new];
    appMetadata1.clientId = @"clientId";
    appMetadata1.environment = @"login.microsoftonline.com";
    appMetadata1.familyId = @"1";
    MSIDAppMetadataCacheItem *appMetadata2 = [MSIDAppMetadataCacheItem new];
    appMetadata2.clientId = @"clientId";
    appMetadata2.environment = @"login.microsoftonline.com";
    appMetadata2.familyId = nil;
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    
    MSIDAppMetadataCacheKey *key = [[MSIDAppMetadataCacheKey alloc] initWithClientId:@"clientId"
                                                                         environment:@"login.microsoftonline.com"
                                                                            familyId:nil
                                                                         generalType:MSIDAppMetadataType];
    
    [_dataSource saveAppMetadata:appMetadata1 key:key serializer:serializer context:nil error:nil];
    [_dataSource saveAppMetadata:appMetadata2 key:key serializer:serializer context:nil error:nil];
    
    NSArray<MSIDAppMetadataCacheItem *> *appMetadataItems = [_dataSource appMetadataEntriesWithKey:key serializer:serializer context:nil error:nil];
    XCTAssertTrue([appMetadataItems count] == 1);
    XCTAssertEqualObjects(appMetadataItems[0], appMetadata2);
}

- (void)testRemoveTokensWithKey_whenKeysServiceAndAccountIsNil_shouldReturnFalseAndError
{
    MSIDCacheKey *key = [[MSIDCacheKey alloc] initWithAccount:nil service:nil generic:nil type:nil];
    NSError *error;
    
    BOOL result = [_dataSource removeTokensWithKey:key context:nil error:&error];
    
    XCTAssertFalse(result);
    XCTAssertNotNil(error);
}

- (void)testRemoveMetadataItemsWithKey_whenKeysServiceAndAccountIsNil_shouldReturnFalseAndError
{
    MSIDCacheKey *key = [[MSIDCacheKey alloc] initWithAccount:nil service:nil generic:nil type:nil];
    NSError *error;
    
    BOOL result = [_dataSource removeMetadataItemsWithKey:key context:nil error:&error];
    
    XCTAssertFalse(result);
    XCTAssertNotNil(error);
}

- (void)testTokensWithKey_whenBothSharedAndNonSharedCredentialsExist_shouldReturnCorrectSharedCredential
{
    // Item 1.
    MSIDCredentialCacheItem *token1 = [MSIDCredentialCacheItem new];
    token1.clientId = @"clientId";
    token1.environment = @"environment";
    token1.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    token1.secret = @"secret1";
    token1.target = @"user.read user.write";
    token1.credentialType = MSIDAccessTokenType;
    MSIDDefaultCredentialCacheKey *key1 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"environment"
                                                                                              clientId:@"clientId"
                                                                                        credentialType:MSIDAccessTokenType];
    key1.target = @"user.read user.write";
    [_dataSource saveToken:token1 key:key1 serializer:_serializer context:nil error:nil];
    
    // Item 2.
    MSIDCredentialCacheItem *token2 = [MSIDCredentialCacheItem new];
    token2.clientId = @"clientId";
    token2.environment = @"environment";
    token2.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    token2.secret = @"secret2";
    token2.credentialType = MSIDIDTokenType;
    
    MSIDDefaultCredentialCacheKey *key2 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"environment"
                                                                                              clientId:@"clientId"
                                                                                        credentialType:MSIDIDTokenType];
    
    [_dataSource saveToken:token2 key:key2 serializer:_serializer context:nil error:nil];
    
    // Item 3.
    MSIDCredentialCacheItem *token3 = [MSIDCredentialCacheItem new];
    token3.secret = @"secret3";
    token3.clientId = @"clientId";
    token3.environment = @"environment";
    token3.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    token3.credentialType = MSIDRefreshTokenType;
    
    MSIDDefaultCredentialCacheKey *key3 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"environment"
                                                                                              clientId:@"clientId"
                                                                                        credentialType:MSIDRefreshTokenType];
    
    [_dataSource saveToken:token3 key:key3 serializer:_serializer context:nil error:nil];
    
    MSIDDefaultCredentialCacheKey *query = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                            environment:@"environment"
                                                                                               clientId:@"clientId"
                                                                                         credentialType:MSIDRefreshTokenType];
    NSError *error;
    
    NSArray<MSIDCredentialCacheItem *> *items = [_dataSource tokensWithKey:query serializer:_serializer context:nil error:&error];
    
    XCTAssertEqual(items.count, 1);
    XCTAssertTrue([items containsObject:token3]);
    XCTAssertNil(error);
} 

- (void)testSaveAccount_whenAccountSaved_shouldSaveValidLastModInfo
{
    MSIDAccountCacheItem *account = [MSIDAccountCacheItem new];
    account.environment = DEFAULT_TEST_ENVIRONMENT;
    account.realm = @"Contoso.COM";
    account.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    account.localAccountId = @"homeAccountIdA";
    account.accountType = MSIDAccountTypeAADV1;
    account.username = @"UsernameA";
    account.givenName = @"GivenNameA";
    account.familyName = @"FamilyNameA";
    account.middleName = @"MiddleNameA";
    account.name = @"NameA";
    account.alternativeAccountId = @"AltIdA";
    
    MSIDDefaultAccountCacheKey *key = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:account.homeAccountId
                                                                                    environment:account.environment
                                                                                          realm:account.realm
                                                                                           type:account.accountType];
    
    NSError *error = nil;
    BOOL result = [_dataSource saveAccount:account key:key serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertTrue(result);
    NSString *writtenTimestamp = [account.lastModificationTime msidDateToFractionalTimestamp:3];
    XCTAssertNotNil(writtenTimestamp);
    XCTAssertLessThanOrEqual([account.lastModificationTime timeIntervalSinceNow], 0.0);
    
    // read the same account we just wrote
    account = [_dataSource accountWithKey:key serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(account);
    MSIDMacCacheTestKeychainUtil *keychainUtil = [MSIDDIContainer.sharedInstance resolveClass:MSIDKeychainUtil.class];
    NSString *lastModApp = [NSString stringWithFormat:@"%@;%d", keychainUtil.applicationBundleIdentifier,
                            NSProcessInfo.processInfo.processIdentifier];
    XCTAssertEqualObjects(account.lastModificationApp, lastModApp);
    XCTAssertEqualObjects([account.lastModificationTime msidDateToFractionalTimestamp:3], writtenTimestamp);
    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:account.lastModificationTime
                                                  app:account.lastModificationApp];
    XCTAssertFalse(result); // this check should ignore items our process has written
    
    // check behavior if item had been written by a different process:
    account.lastModificationApp = [NSString stringWithFormat:@"%@;%d", keychainUtil.applicationBundleIdentifier,
                                   (NSProcessInfo.processInfo.processIdentifier + 1)];
    account.lastModificationTime = [NSDate date];
    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:account.lastModificationTime
                                                  app:account.lastModificationApp];
    XCTAssertTrue(result); // a different process id, so it should be considered as recent
    
    [NSThread sleepForTimeInterval:1.0];
    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:account.lastModificationTime
                                                  app:account.lastModificationApp];
    XCTAssertFalse(result); // no longer "recent" due to the above delay
}

- (void)testSaveToken_whenTokenSaved_shouldSaveValidLastModInfo
{
    MSIDCredentialCacheItem *token = [MSIDCredentialCacheItem new];
    token.secret = @"secret";
    token.clientId = @"clientId";
    token.environment = @"login.microsoftonline.com";
    token.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    token.credentialType = MSIDRefreshTokenType;
    
    MSIDDefaultCredentialCacheKey *key = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                          environment:@"login.microsoftonline.com"
                                                                                             clientId:@"clientId"
                                                                                       credentialType:MSIDRefreshTokenType];
    
    NSError *error = nil;
    BOOL result = [_dataSource saveToken:token key:key serializer:_serializer context:nil error:nil];
    XCTAssertNil(error);
    XCTAssertTrue(result);
    NSString *writtenTimestamp = [token.lastModificationTime msidDateToFractionalTimestamp:3];
    XCTAssertNotNil(writtenTimestamp);
    XCTAssertLessThanOrEqual([token.lastModificationTime timeIntervalSinceNow], 0.0);
    
    // read the same token we just wrote
    token = [_dataSource tokenWithKey:key serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(token);
    MSIDMacCacheTestKeychainUtil *keychainUtil = [MSIDDIContainer.sharedInstance resolveClass:MSIDKeychainUtil.class];
    NSString *lastModApp = [NSString stringWithFormat:@"%@;%d", keychainUtil.applicationBundleIdentifier,
                            NSProcessInfo.processInfo.processIdentifier];
    XCTAssertEqualObjects(token.lastModificationApp, lastModApp);
    XCTAssertEqualObjects([token.lastModificationTime msidDateToFractionalTimestamp:3], writtenTimestamp);

    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:token.lastModificationTime
                                                  app:token.lastModificationApp];
    XCTAssertFalse(result); // this check should ignore items our process has written
    
    // check behavior if item had been written by a different process:
    token.lastModificationApp = [NSString stringWithFormat:@"%@;%d", keychainUtil.applicationBundleIdentifier,
                                 (NSProcessInfo.processInfo.processIdentifier + 1)];
    token.lastModificationTime = [NSDate date];
    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:token.lastModificationTime
                                                  app:token.lastModificationApp];
    XCTAssertTrue(result); // a different process id, so it should be considered as recent
    
    [NSThread sleepForTimeInterval:1.0];
    result = [_dataSource checkIfRecentlyModifiedItem:nil
                                                 time:token.lastModificationTime
                                                  app:token.lastModificationApp];
    XCTAssertFalse(result); // no longer "recent" due to the above delay
}

- (void)testTokensWithKey_whenQueryMatchesAnyCredentialType_shouldReturnAllTokens
{
    // Item 1.
    MSIDCredentialCacheItem *accessToken = [self createTestAccessTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key1 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDAccessTokenType];
    key1.target = @"user.read user.write";
    key1.realm = @"contoso.com";
    [_dataSource saveToken:accessToken key:key1 serializer:_serializer context:nil error:nil];
    
    // Item 2.
    MSIDCredentialCacheItem *idToken = [self createTestIDTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key2 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDIDTokenType];
    key2.realm = @"contoso.com";
    
    [_dataSource saveToken:idToken key:key2 serializer:_serializer context:nil error:nil];
    
    // Item 3.
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    MSIDDefaultCredentialCacheKey *key3 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDRefreshTokenType];
    
    [_dataSource saveToken:refreshToken key:key3 serializer:_serializer context:nil error:nil];
    
    //Item 4
    MSIDAppMetadataCacheItem *appMetadata1 = [self createAppMetadataCacheItem:nil];
    MSIDAppMetadataCacheKey *key4 = [[MSIDAppMetadataCacheKey alloc] initWithClientId:appMetadata1.clientId
                                                                         environment:appMetadata1.environment
                                                                            familyId:appMetadata1.familyId
                                                                         generalType:MSIDAppMetadataType];
    
    [_dataSource saveAppMetadata:appMetadata1 key:key4 serializer:_serializer context:nil error:nil];
    
    //Item 5
    MSIDDefaultAccountCacheKey *key5 = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID environment:@"login.microsoftonline.com" realm:@"realm" type:MSIDAccountTypeMSSTS];
    
    MSIDAccountCacheItem *account = [MSIDAccountCacheItem new];
    account.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    account.environment = @"login.microsoftonline.com";
    account.accountType = MSIDAccountTypeMSSTS;
    [_dataSource saveAccount:account key:key5 serializer:_serializer context:nil error:nil];
    
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.matchAnyCredentialType = YES;
    NSError *error = nil;
    NSArray<MSIDCredentialCacheItem *> *items = [_dataSource tokensWithKey:query serializer:_serializer context:nil error:&error];
    
    XCTAssertEqual(items.count, 3);
    XCTAssertTrue([items containsObject:accessToken]);
    XCTAssertTrue([items containsObject:idToken]);
    XCTAssertTrue([items containsObject:refreshToken]);
    XCTAssertNil(error);
}

- (void)testRemoveCredentialsWithQuery_whenQueryMatchesAnyCredentialType_shouldDeleteAllTokensWhichMatchesQuery
{
    // Item 1.
    MSIDCredentialCacheItem *accessToken = [self createTestAccessTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key1 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDAccessTokenType];
    key1.target = @"user.read user.write";
    key1.realm = @"contoso.com";
    [_dataSource saveToken:accessToken key:key1 serializer:_serializer context:nil error:nil];
    
    // Item 2.
    MSIDCredentialCacheItem *idToken = [self createTestIDTokenCacheItem];
    MSIDDefaultCredentialCacheKey *key2 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDIDTokenType];
    key2.realm = @"contoso.com";
    
    [_dataSource saveToken:idToken key:key2 serializer:_serializer context:nil error:nil];
    
    // Item 3.
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    MSIDDefaultCredentialCacheKey *key3 = [[MSIDDefaultCredentialCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID
                                                                                           environment:@"login.microsoftonline.com"
                                                                                              clientId:@"client"
                                                                                        credentialType:MSIDRefreshTokenType];
    
    [_dataSource saveToken:refreshToken key:key3 serializer:_serializer context:nil error:nil];
    
    //Item 4
    MSIDAppMetadataCacheItem *appMetadata1 = [self createAppMetadataCacheItem:nil];
    MSIDAppMetadataCacheKey *key4 = [[MSIDAppMetadataCacheKey alloc] initWithClientId:appMetadata1.clientId
                                                                          environment:appMetadata1.environment
                                                                             familyId:appMetadata1.familyId
                                                                          generalType:MSIDAppMetadataType];
    
    [_dataSource saveAppMetadata:appMetadata1 key:key4 serializer:_serializer context:nil error:nil];
    
    //Item 5
    MSIDDefaultAccountCacheKey *key5 = [[MSIDDefaultAccountCacheKey alloc] initWithHomeAccountId:DEFAULT_TEST_HOME_ACCOUNT_ID environment:@"login.microsoftonline.com" realm:@"realm" type:MSIDAccountTypeMSSTS];
    
    MSIDAccountCacheItem *account = [MSIDAccountCacheItem new];
    account.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    account.environment = @"login.microsoftonline.com";
    account.accountType = MSIDAccountTypeMSSTS;
    [_dataSource saveAccount:account key:key5 serializer:_serializer context:nil error:nil];
    
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    query.environment = @"login.microsoftonline.com";
    query.matchAnyCredentialType = YES;
    NSArray<MSIDCredentialCacheItem *> *items = [_dataSource tokensWithKey:query serializer:_serializer context:nil error:nil];
    
    XCTAssertEqual(items.count, 3);
    XCTAssertTrue([items containsObject:accessToken]);
    XCTAssertTrue([items containsObject:idToken]);
    XCTAssertTrue([items containsObject:refreshToken]);
    
    [_dataSource removeTokensWithKey:query context:nil error:nil];
    
    items = [_dataSource tokensWithKey:query serializer:_serializer context:nil error:nil];
    XCTAssertEqual(items.count, 0);

    // Verify that the appmetadata was written to the keychain by reading it back and comparing:
    NSArray<MSIDAppMetadataCacheItem *> *appMetadataItems = [_dataSource appMetadataEntriesWithKey:key4 serializer:_serializer context:nil error:nil];
    XCTAssertTrue([appMetadataItems count] == 1);
    XCTAssertEqualObjects(appMetadataItems[0], appMetadata1);
}
#pragma mark - DPoP namespace

- (void)seedMixedClearCredentials
{
    NSError *error = nil;
    MSIDCredentialCacheItem *dpop = [self createTestAccessTokenCacheItem];
    dpop.credentialType = MSIDAccessTokenDPoPType;
    dpop.tokenType = @"DPoP";
    dpop.kid = @"Key-X";
    MSIDCredentialCacheItem *refreshToken = [self createTestRefreshToken:nil];
    refreshToken.secret = @"test-refresh-token";
    XCTAssertTrue([_cache saveAccount:_testAccount context:nil error:&error]);
    for (MSIDCredentialCacheItem *item in @[[self createTestAccessTokenCacheItem], refreshToken,
                                           [self createTestIDTokenCacheItem], dpop])
    {
        XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
        XCTAssertNil(error);
        XCTAssertNotNil([_dataSource tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertNil(error);
    }
    XCTAssertNotNil([_dataSource accountWithKey:_testAccountKey serializer:_serializer context:nil error:&error]);
    XCTAssertNil(error);
}

- (void)testDPoPCredentials_whenMixedCacheIsCleared_shouldReopenWithoutAnyCredentialsOrAccounts
{
    [self seedMixedClearCredentials];
    [self.storageState.clearAttempts removeAllObjects];
    NSError *error = nil;
    XCTAssertTrue([_cache clearWithContext:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertEqual(self.storageState.clearAttempts.count, 2U);
    XCTAssertEqual(self.memoryStorage.count, 0U);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.matchAnyCredentialType = YES;
    XCTAssertEqual([reopened tokensWithKey:query serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertEqual([reopened accountsWithKey:_queryAll serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertNil(error);
}

- (void)testDPoPCredentials_whenWriteFails_shouldKeepOnlyPersistedTokensInMemory
{
    NSString *namespaceAccount = [NSString stringWithFormat:@"%@.caller-key-dpop-identitycore.cache.tests", _dataSource.keychainGroup];
    NSError *expectedError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];

    for (NSNumber *replaceExisting in @[@NO, @YES])
    {
        self.storageState.mutationErrorsByAccount = nil;
        NSError *error = nil;
        XCTAssertTrue([_dataSource clearWithContext:nil error:&error]);
        MSIDCredentialCacheItem *persisted = [self createDPoPAccessTokenForKey:@"Key-X"];
        persisted.secret = @"persisted-token";
        XCTAssertTrue([_cache saveCredential:persisted context:nil error:&error]);
        NSDictionary *beforeWrite = [self.memoryStorage copy];

        MSIDCredentialCacheItem *candidate = [self createDPoPAccessTokenForKey:replaceExisting.boolValue ? @"Key-X" : @"Key-Y"];
        candidate.secret = @"unsaved-token";
        self.storageState.mutationErrorsByAccount = @{namespaceAccount: expectedError};
        XCTAssertFalse([_cache saveCredential:candidate context:nil error:&error]);
        XCTAssertEqualObjects(error, expectedError);
        XCTAssertEqualObjects(self.memoryStorage, beforeWrite);

        error = nil;
        MSIDCredentialCacheItem *sameInstance = [_dataSource tokenWithKey:[candidate generateCacheKey]
                                                               serializer:_serializer
                                                                  context:nil
                                                                    error:&error];
        XCTAssertNil(error);
        XCTAssertEqualObjects(sameInstance.secret, replaceExisting.boolValue ? persisted.secret : nil);
        MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
        MSIDCredentialCacheItem *reloaded = [reopened tokenWithKey:[candidate generateCacheKey]
                                                      serializer:_serializer
                                                         context:nil
                                                           error:&error];
        XCTAssertNil(error);
        XCTAssertEqualObjects(reloaded.secret, sameInstance.secret);
    }
    self.storageState.mutationErrorsByAccount = nil;
}

- (void)testDPoPCredentials_whenAnotherCacheDeletesBinding_shouldNotResurrectItOnWrite
{
    for (NSNumber *keepSibling in @[@NO, @YES])
    {
        NSError *error = nil;
        XCTAssertTrue([_dataSource clearWithContext:nil error:&error]);
        MSIDCredentialCacheItem *removed = [self createDPoPAccessTokenForKey:@"Key-X"];
        MSIDCredentialCacheItem *sibling = [self createDPoPAccessTokenForKey:@"Key-Z"];
        XCTAssertTrue([_cache saveCredential:removed context:nil error:&error]);
        if (keepSibling.boolValue)
        {
            XCTAssertTrue([_cache saveCredential:sibling context:nil error:&error]);
        }
        MSIDMacKeychainTokenCache *warmed = [self openTestKeychainCache];
        XCTAssertNotNil([warmed tokenWithKey:[removed generateCacheKey] serializer:_serializer context:nil error:&error]);

        MSIDMacKeychainTokenCache *other = [self openTestKeychainCache];
        XCTAssertTrue([other removeTokensWithKey:[removed generateCacheKey] context:nil error:&error]);
        XCTAssertEqual(self.memoryStorage.count, keepSibling.boolValue ? 1U : 0U);

        MSIDCredentialCacheItem *added = [self createDPoPAccessTokenForKey:@"Key-Y"];
        XCTAssertTrue([warmed saveToken:added key:[added generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertNil(error);
        MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
        XCTAssertNil([reopened tokenWithKey:[removed generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertEqualObjects([reopened tokenWithKey:[added generateCacheKey] serializer:_serializer context:nil error:&error].kid, added.kid);
        if (keepSibling.boolValue)
        {
            XCTAssertEqualObjects([reopened tokenWithKey:[sibling generateCacheKey] serializer:_serializer context:nil error:&error].kid, sibling.kid);
        }
        XCTAssertNil(error);
    }
}

- (void)testDPoPCredentials_whenFlightTurnsOff_shouldStillCleanPersistedNamespace
{
    id<MSIDFlightManagerInterface> previousProvider = MSIDFlightManager.sharedInstance.flightProvider;
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = provider;
    @try
    {
        for (NSNumber *allAccounts in @[@NO, @YES])
        {
            provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES};
            NSError *error = nil;
            MSIDCredentialCacheItem *item = [self createDPoPAccessTokenForKey:@"Key-X"];
            XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
            XCTAssertNil(error);

            provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};
            [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
            MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
            if (allAccounts.boolValue)
            {
                MSIDDefaultTokenCacheAccessor *accessor = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:reopened otherCacheAccessors:nil];
                XCTAssertTrue([accessor clearCacheForAllAccountsWithContext:nil error:&error]);
            }
            else
            {
                MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
                query.homeAccountId = item.homeAccountId;
                query.environment = item.environment;
                query.matchAnyCredentialType = YES;
                XCTAssertTrue([reopened removeTokensWithKey:query context:nil error:&error]);
            }
            XCTAssertNil(error);
            MSIDMacKeychainTokenCache *verified = [self openTestKeychainCache];
            XCTAssertNil([verified tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error]);
            XCTAssertNil(error);
            XCTAssertEqual(self.memoryStorage.count, 0U);
        }
    }
    @finally
    {
        MSIDFlightManager.sharedInstance.flightProvider = previousProvider;
    }
}

- (void)testDPoPCredentials_whenAdmittedRequestFlightTurnsOff_shouldFinishCacheAccess
{
    id<MSIDFlightManagerInterface> previousProvider = MSIDFlightManager.sharedInstance.flightProvider;
    MSIDFlightManagerMockProvider *provider = [MSIDFlightManagerMockProvider new];
    MSIDFlightManager.sharedInstance.flightProvider = provider;
    @try
    {
        provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @YES};
        NSError *error = nil;
        XCTAssertTrue([MSIDAuthenticationSchemeDPoP validateEnabledWithCorrelationID:[NSUUID UUID] error:&error]);
        XCTAssertNil(error);
        provider.boolForKeyContainer = @{MSID_FLIGHT_ENABLE_DPOP: @NO};

        MSIDMacKeychainTokenCache *cache = [self openTestKeychainCache];
        MSIDCredentialCacheItem *item = [self createDPoPAccessTokenForKey:@"Key-X"];
        XCTAssertTrue([cache saveToken:item key:[item generateCacheKey] serializer:_serializer context:nil error:&error]);
        XCTAssertEqualObjects([cache tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error].secret, item.secret);
        XCTAssertNil(error);
    }
    @finally
    {
        MSIDFlightManager.sharedInstance.flightProvider = previousProvider;
    }
}

- (void)testInitialization_whenDPoPIsUnused_shouldDeferNamespaceErrorsUntilDPoPAccess
{
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    NSUInteger initializations = self.storageState.initializationAttempts;
    NSError *expectedError = [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil];
    self.storageState.initializationError = expectedError;
    self.storageState.failingInitializationAttempt = initializations + 2;
    NSError *error = nil;
    MSIDMacKeychainTokenCache *cache = [[MSIDMacKeychainTokenCache alloc] initWithGroup:self.testKeychainGroup
                                                                trustedApplications:nil
                                                                              error:&error];
    XCTAssertNotNil(cache);
    XCTAssertNil(error);
    XCTAssertEqual(self.storageState.initializationAttempts, initializations + 1);
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.matchAnyCredentialType = YES;
    XCTAssertEqual([cache tokensWithKey:query serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertNil(error);
    XCTAssertEqual(self.storageState.initializationAttempts, initializations + 1);

    MSIDCredentialCacheItem *item = [self createDPoPAccessTokenForKey:@"Key-X"];
    error = nil;
    XCTAssertNil([cache tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error]);
    XCTAssertEqualObjects(error, expectedError);
    self.storageState.initializationError = nil;
}

- (void)testEnumeration_whenDPoPIsUnused_shouldNotDependOnNamespaceReads
{
    NSError *error = nil;
    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    XCTAssertTrue([_cache saveCredential:bearer context:nil error:&error]);
    NSString *namespaceAccount = [NSString stringWithFormat:@"%@.caller-key-dpop-identitycore.cache.tests", _dataSource.keychainGroup];
    self.storageState.readErrorsByAccount = @{
        namespaceAccount: [NSError errorWithDomain:MSIDKeychainErrorDomain code:errSecAuthFailed userInfo:nil]
    };
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.matchAnyCredentialType = YES;
    NSArray<MSIDCredentialCacheItem *> *items = [reopened tokensWithKey:query serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertEqual(items.count, 1U);
    XCTAssertEqualObjects(items.firstObject.secret, bearer.secret);
    self.storageState.readErrorsByAccount = nil;
}

- (void)testDPoPCredentials_whenParentBlobIsRewritten_shouldSurviveReopenAndAccountCleanup
{
    NSError *error = nil;
    for (NSString *kid in @[@"Key-X", @"key-x"])
    {
        MSIDCredentialCacheItem *item = [self createTestAccessTokenCacheItem];
        item.credentialType = MSIDAccessTokenDPoPType;
        item.tokenType = @"DPoP";
        item.kid = kid;
        XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
        XCTAssertNil(error);
    }

    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    XCTAssertTrue([_cache saveCredential:bearer context:nil error:&error]);
    XCTAssertNil(error);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDCacheKey *dpopKey = [[self createDPoPAccessTokenForKey:@"Key-X"] generateCacheKey];
    XCTAssertNotNil([reopened tokenWithKey:dpopKey serializer:_serializer context:nil error:&error]);
    XCTAssertNil(error);
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    query.environment = @"login.microsoftonline.com";
    query.matchAnyCredentialType = YES;
    NSArray<MSIDCredentialCacheItem *> *items = [reopened tokensWithKey:query serializer:_serializer context:nil error:&error];
    XCTAssertNil(error);
    XCTAssertEqual(items.count, 3U);
    NSMutableSet *bindings = [NSMutableSet new];
    for (MSIDCredentialCacheItem *item in items)
    {
        if (item.credentialType == MSIDAccessTokenDPoPType)
        {
            [bindings addObject:item.kid];
        }
    }
    NSSet *expectedBindings = [NSSet setWithObjects:@"Key-X", @"key-x", nil];
    XCTAssertEqualObjects(bindings, expectedBindings);
    XCTAssertTrue([reopened removeTokensWithKey:query context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertEqual([reopened tokensWithKey:query serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertNil(error);
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
}

- (void)testDPoPCredentials_whenLegacyCacheIsEmpty_shouldCreateNamespaceAndReadItAfterReopen
{
    NSError *error = nil;
    MSIDCredentialCacheItem *item = [self createTestAccessTokenCacheItem];
    item.credentialType = MSIDAccessTokenDPoPType;
    item.tokenType = @"DPoP";
    item.kid = @"Key-X";
    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
    XCTAssertNil(error);

    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.matchAnyCredentialType = YES;
    NSArray *items = [_dataSource tokensWithKey:query serializer:_serializer context:nil error:&error];
    XCTAssertEqual(items.count, 1U);
    XCTAssertNil(error);
    XCTAssertTrue([self.cacheDefaults boolForKey:@"LoginKeychainEmpty"]);

    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDCredentialCacheItem *restored = [reopened tokenWithKey:[item generateCacheKey] serializer:_serializer context:nil error:&error];
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    XCTAssertEqualObjects(restored.kid, @"Key-X");
    XCTAssertNil(error);
}

- (void)testDPoPCredentials_whenReopenedWithLegacyEmptyFlag_shouldCompleteSilentCacheAcquisition
{
    NSError *error = nil;
    MSIDCredentialCacheItem *accessToken = [self createTestAccessTokenCacheItem];
    accessToken.credentialType = MSIDAccessTokenDPoPType;
    accessToken.tokenType = @"DPoP";
    accessToken.kid = @"Key-X";
    accessToken.expiresOn = [NSDate dateWithTimeIntervalSinceNow:3600];
    MSIDCredentialCacheItem *idToken = [self createTestIDTokenCacheItem];
    XCTAssertTrue([_cache saveCredential:accessToken context:nil error:&error]);
    XCTAssertTrue([_cache saveCredential:idToken context:nil error:&error]);
    XCTAssertTrue([_cache saveAccount:_testAccount context:nil error:&error]);
    XCTAssertNil(error);

    [self.cacheDefaults setBool:YES forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    MSIDDefaultTokenCacheAccessor *accessor = [[MSIDDefaultTokenCacheAccessor alloc] initWithDataSource:reopened otherCacheAccessors:nil];
    MSIDRequestParameters *parameters = [MSIDRequestParameters new];
    parameters.authority = [@"https://login.microsoftonline.com/contoso.com" aadAuthority];
    parameters.clientId = accessToken.clientId;
    parameters.target = accessToken.target;
    parameters.correlationId = [NSUUID new];
    parameters.accountIdentifier = [[MSIDAccountIdentifier alloc] initWithDisplayableId:_testAccount.username
                                                                        homeAccountId:accessToken.homeAccountId];
    parameters.authScheme = [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:@{
        MSID_OAUTH2_TOKEN_TYPE: @"DPoP",
        MSID_OAUTH2_REQUEST_CONFIRMATION: @"eyJraWQiOiJLZXktWCJ9"
    }];
    MSIDDefaultSilentTokenRequest *request = [[MSIDDefaultSilentTokenRequest alloc] initWithRequestParameters:parameters
                                                                                              forceRefresh:NO
                                                                                              oauthFactory:[MSIDAADV2Oauth2Factory new]
                                                                                    tokenResponseValidator:[MSIDDefaultTokenResponseValidator new]
                                                                                                tokenCache:accessor
                                                                                      accountMetadataCache:[[MSIDAccountMetadataCacheAccessor alloc] initWithDataSource:reopened]];
    request.skipLocalRt = YES;
    __block NSUInteger completions = 0;
    // Exercise the real silent cache flow without unrelated authority discovery.
    [request executeRequestImpl:^(MSIDTokenResult *result, NSError *acquireError)
    {
        completions++;
        XCTAssertNil(acquireError);
        XCTAssertEqualObjects(result.accessToken.accessToken, accessToken.secret);
        XCTAssertEqualObjects(result.accessToken.kid, accessToken.kid);
        XCTAssertEqualObjects(result.rawIdToken, idToken.secret);
        XCTAssertEqualObjects(result.account.accountIdentifier.homeAccountId, accessToken.homeAccountId);
    }];
    XCTAssertEqual(completions, 1U);
}

- (void)testDPoPCredentials_whenOneBindingIsRemoved_shouldPreserveSiblingAndBearerAfterReopen
{
    MSIDCredentialCacheItem *first = [self createTestAccessTokenCacheItem];
    first.credentialType = MSIDAccessTokenDPoPType;
    first.tokenType = @"DPoP";
    first.kid = @"Key-X";
    first.secret = @"synthetic-dpop-upper";

    MSIDCredentialCacheItem *second = [self createTestAccessTokenCacheItem];
    second.credentialType = MSIDAccessTokenDPoPType;
    second.tokenType = @"DPoP";
    second.kid = @"key-x";
    second.secret = @"synthetic-dpop-lower";

    MSIDCredentialCacheItem *bearer = [self createTestAccessTokenCacheItem];
    bearer.tokenType = @"Bearer";
    bearer.secret = @"synthetic-bearer";

    NSError *error = nil;
    for (MSIDCredentialCacheItem *item in @[first, second, bearer])
    {
        XCTAssertTrue([_cache saveCredential:item context:nil error:&error]);
        XCTAssertNil(error);
    }
    // The seeded legacy blob is present; its empty hint is independent of DPoP storage.
    [self.cacheDefaults setBool:NO forKey:@"LoginKeychainEmpty"];
    MSIDMacKeychainTokenCache *beforeRemoval = [self openTestKeychainCache];
    MSIDCredentialCacheItem *persistedBearer = [beforeRemoval tokenWithKey:[bearer generateCacheKey]
                                                              serializer:_serializer
                                                                 context:nil
                                                                   error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(persistedBearer.secret, bearer.secret);
    XCTAssertTrue([_dataSource removeTokensWithKey:[first generateCacheKey] context:nil error:&error]);
    XCTAssertNil(error);

    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    XCTAssertNil([reopened tokenWithKey:[first generateCacheKey] serializer:_serializer context:nil error:&error]);
    XCTAssertNil(error);

    MSIDCredentialCacheItem *restored = [reopened tokenWithKey:[second generateCacheKey]
                                                  serializer:_serializer
                                                     context:nil
                                                       error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(restored.secret, second.secret);
    XCTAssertEqualObjects(restored.kid, second.kid);
    XCTAssertEqualObjects(restored.tokenType, @"DPoP");

    MSIDCredentialCacheItem *restoredBearer = [reopened tokenWithKey:[bearer generateCacheKey]
                                                        serializer:_serializer
                                                           context:nil
                                                             error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(restoredBearer.secret, bearer.secret);
    XCTAssertEqual(restoredBearer.credentialType, MSIDAccessTokenType);

    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = first.homeAccountId;
    query.environment = first.environment;
    query.matchAnyCredentialType = YES;
    XCTAssertEqual([reopened tokensWithKey:query serializer:_serializer context:nil error:&error].count, 2U);
    XCTAssertNil(error);
}

- (void)testDPoPCredentials_whenAccountIsRemoved_shouldPreserveOtherAccountAfterReopen
{
    MSIDCredentialCacheItem *first = [self createTestAccessTokenCacheItem];
    first.credentialType = MSIDAccessTokenDPoPType;
    first.tokenType = @"DPoP";
    first.kid = @"Key-X";
    first.secret = @"synthetic-dpop-first-account";

    MSIDCredentialCacheItem *second = [self createTestAccessTokenCacheItem];
    second.homeAccountId = _homeAccountIdA;
    second.credentialType = MSIDAccessTokenDPoPType;
    second.tokenType = @"DPoP";
    second.kid = first.kid;
    second.secret = @"synthetic-dpop-second-account";

    NSError *error = nil;
    XCTAssertTrue([_cache saveCredential:first context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertTrue([_cache saveCredential:second context:nil error:&error]);
    XCTAssertNil(error);

    MSIDDefaultCredentialCacheQuery *query = [MSIDDefaultCredentialCacheQuery new];
    query.homeAccountId = first.homeAccountId;
    query.environment = first.environment;
    query.matchAnyCredentialType = YES;
    XCTAssertTrue([_dataSource removeTokensWithKey:query context:nil error:&error]);
    XCTAssertNil(error);

    MSIDMacKeychainTokenCache *reopened = [self openTestKeychainCache];
    XCTAssertEqual([reopened tokensWithKey:query serializer:_serializer context:nil error:&error].count, 0U);
    XCTAssertNil(error);

    MSIDCredentialCacheItem *restored = [reopened tokenWithKey:[second generateCacheKey]
                                                  serializer:_serializer
                                                     context:nil
                                                       error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(restored.secret, second.secret);
    XCTAssertEqualObjects(restored.kid, second.kid);
    XCTAssertEqualObjects(restored.tokenType, @"DPoP");

    query.homeAccountId = second.homeAccountId;
    XCTAssertEqual([reopened tokensWithKey:query serializer:_serializer context:nil error:&error].count, 1U);
    XCTAssertNil(error);
}

#pragma mark - Helpers

- (MSIDCredentialCacheItem *)createDPoPAccessTokenForKey:(NSString *)kid
{
    MSIDCredentialCacheItem *item = [self createTestAccessTokenCacheItem];
    item.credentialType = MSIDAccessTokenDPoPType;
    item.tokenType = @"DPoP";
    item.kid = kid;
    return item;
}

- (MSIDCredentialCacheItem *)createTestAccessTokenCacheItem
{
    MSIDCredentialCacheItem *item = [MSIDCredentialCacheItem new];
    item.credentialType = MSIDAccessTokenType;
    item.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    item.environment = @"login.microsoftonline.com";
    item.realm = @"contoso.com";
    item.clientId = @"client";
    item.target = @"user.read user.write";
    item.secret = @"at";
    return item;
}

- (MSIDCredentialCacheItem *)createTestIDTokenCacheItem
{
    return [self createTestIDTokenCacheItemWithUPN:@"user@upn.com"];
}

- (MSIDCredentialCacheItem *)createTestIDTokenCacheItemWithUPN:(NSString *)upn
{
    MSIDCredentialCacheItem *item = [MSIDCredentialCacheItem new];
    item.credentialType = MSIDIDTokenType;
    item.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    item.environment = @"login.microsoftonline.com";
    item.clientId = @"client";
    item.realm = @"contoso.com";
    
    NSString *idToken = [MSIDTestIdTokenUtil idTokenWithName:@"Name" upn:upn oid:nil tenantId:@"tid"];
    item.secret = idToken;
    
    return item;
}

- (MSIDAppMetadataCacheItem *)createAppMetadataCacheItem:(NSString *)familyId
{
    MSIDAppMetadataCacheItem *item = [MSIDAppMetadataCacheItem new];
    item.clientId = @"client";
    item.environment = @"login.microsoftonline.com";
    item.familyId = familyId;
    return item;
}

- (MSIDCredentialCacheItem *)createTestRefreshToken:(NSString *)familyId
{
    MSIDCredentialCacheItem *item = [MSIDCredentialCacheItem new];
    item.credentialType = MSIDRefreshTokenType;
    item.homeAccountId = DEFAULT_TEST_HOME_ACCOUNT_ID;
    item.environment = @"login.microsoftonline.com";
    item.clientId = @"client";
    item.familyId = familyId;
    return item;
}

- (BOOL)arraysContainSameObjects:(NSArray *)array1 andOtherArray:(NSArray *)array2 {
    // quit if array count is different
    if ([array1 count] != [array2 count]) return NO;
    
    BOOL bothArraysContainTheSameObjects = YES;
    
    for (id objectInArray1 in array1) {
        
        if (![array2 containsObject:objectInArray1])
        {
            bothArraysContainTheSameObjects = NO;
            break;
        }
        
    }
    
    return bothArraysContainTheSameObjects;
}

- (void)testSaveAccountMetadata_whenItemAlreadyExists_shouldUpdateItem
{
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    
    MSIDAccountMetadataCacheKey *key = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:@"clientId"];
    MSIDAccountMetadataCacheItem *cacheItem = [[MSIDAccountMetadataCacheItem alloc] initWithClientId:@"clientId"];
    MSIDAccountMetadata *metadata = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId" clientId:@"clientId"];
    [metadata setCachedURL:[NSURL URLWithString:@"https://internalContoso.com"] forRequestURL:[NSURL URLWithString:@"https://contoso.com"] instanceAware:NO error:nil];
    [cacheItem addAccountMetadata:metadata forHomeAccountId:@"homeAccountId" error:nil];
    
    NSError *error;
    XCTAssertTrue([_dataSource saveAccountMetadata:cacheItem key:key serializer:serializer context:nil error:&error]);
    XCTAssertNil(error);
    
    MSIDAccountMetadataCacheItem *itemFromCache = [_dataSource accountMetadataWithKey:key serializer:serializer context:nil error:&error];
    XCTAssertNotNil(itemFromCache);
    XCTAssertNil(error);
    XCTAssertEqualObjects(cacheItem, itemFromCache);
    
    // Resave with different item
    XCTAssertTrue([metadata setCachedURL:[NSURL URLWithString:@"https://internalContoso2.com"] forRequestURL:[NSURL URLWithString:@"https://contoso.com"] instanceAware:NO error:&error]);
    XCTAssertNil(error);
    
    XCTAssertTrue([_dataSource saveAccountMetadata:cacheItem key:key serializer:serializer context:nil error:&error]);
    itemFromCache = [_dataSource accountMetadataWithKey:key serializer:serializer context:nil error:&error];
    
    XCTAssertNotNil(itemFromCache);
    XCTAssertNil(error);
    XCTAssertEqualObjects(cacheItem, itemFromCache);
}

- (void)testRemoveAccountMetadata_shouldRemoveItem
{
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    
    MSIDAccountMetadataCacheKey *key = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:@"clientId"];
    MSIDAccountMetadataCacheItem *cacheItem = [[MSIDAccountMetadataCacheItem alloc] initWithClientId:@"clientId"];
    MSIDAccountMetadata *metadata = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId" clientId:@"clientId"];
    [metadata setCachedURL:[NSURL URLWithString:@"https://internalContoso.com"] forRequestURL:[NSURL URLWithString:@"https://contoso.com"] instanceAware:NO error:nil];
    [cacheItem addAccountMetadata:metadata forHomeAccountId:@"homeAccountId" error:nil];
    
    [_dataSource saveAccountMetadata:cacheItem key:key serializer:serializer context:nil error:nil];
    
    XCTAssertNotNil([_dataSource accountMetadataWithKey:key serializer:serializer context:nil error:nil]);
    
    NSError *error;
    XCTAssertTrue([_dataSource removeAccountMetadataForKey:key context:nil error:&error]);
    XCTAssertNil(error);
    XCTAssertNil([_dataSource accountMetadataWithKey:key serializer:serializer context:nil error:nil]);
}

- (void)testAccountsMetadataWithKey_whenMultipleAccountMetadata_shouldReturnThem
{
    MSIDCacheItemJsonSerializer *serializer = [MSIDCacheItemJsonSerializer new];
    
    // Save account metadata item 1
    MSIDAccountMetadataCacheKey *key1 = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:@"clientId1"];
    MSIDAccountMetadataCacheItem *cacheItem1 = [[MSIDAccountMetadataCacheItem alloc] initWithClientId:@"clientId1"];
    
    MSIDAccountMetadata *metadata1 = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId" clientId:@"clientId1"];
    [metadata1 setCachedURL:[NSURL URLWithString:@"https://internalContoso1.com"] forRequestURL:[NSURL URLWithString:@"https://contoso1.com"] instanceAware:NO error:nil];
    MSIDAccountMetadata *metadata2 = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId2" clientId:@"clientId1"];
    [metadata2 setCachedURL:[NSURL URLWithString:@"https://internalContoso2.com"] forRequestURL:[NSURL URLWithString:@"https://contoso2.com"] instanceAware:NO error:nil];
    [cacheItem1 addAccountMetadata:metadata1 forHomeAccountId:@"homeAccountId" error:nil];
    [cacheItem1 addAccountMetadata:metadata2 forHomeAccountId:@"homeAccountId2" error:nil];

    NSError *error;
    XCTAssertTrue([_dataSource saveAccountMetadata:cacheItem1 key:key1 serializer:serializer context:nil error:&error]);
    XCTAssertNil(error);
    
    // Save account metadata item 2
    MSIDAccountMetadataCacheKey *key2 = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:@"clientId2"];
    MSIDAccountMetadataCacheItem *cacheItem2 = [[MSIDAccountMetadataCacheItem alloc] initWithClientId:@"clientId2"];
    
    MSIDAccountMetadata *metadata3 = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId3" clientId:@"clientId2"];
    [metadata3 setCachedURL:[NSURL URLWithString:@"https://internalContoso3.com"] forRequestURL:[NSURL URLWithString:@"https://contoso3.com"] instanceAware:NO error:nil];
    MSIDAccountMetadata *metadata4 = [[MSIDAccountMetadata alloc] initWithHomeAccountId:@"homeAccountId4" clientId:@"clientId2"];
    [metadata4 setCachedURL:[NSURL URLWithString:@"https://internalContoso4.com"] forRequestURL:[NSURL URLWithString:@"https://contoso4.com"] instanceAware:NO error:nil];
    [cacheItem2 addAccountMetadata:metadata3 forHomeAccountId:@"homeAccountId3" error:nil];
    [cacheItem2 addAccountMetadata:metadata4 forHomeAccountId:@"homeAccountId4" error:nil];
    
    error = nil;
    XCTAssertTrue([_dataSource saveAccountMetadata:cacheItem2 key:key2 serializer:serializer context:nil error:&error]);
    XCTAssertNil(error);
    
    // Verify items from cache
    MSIDAccountMetadataCacheKey *retrieveKey = [[MSIDAccountMetadataCacheKey alloc] initWithClientId:nil];
    NSArray *itemsFromCache = [_dataSource accountsMetadataWithKey:retrieveKey serializer:serializer context:nil error:&error];
    
    XCTAssertNil(error);
    XCTAssertEqual(itemsFromCache.count, 2);
    
    XCTAssertEqualObjects(itemsFromCache[0], cacheItem1);
    XCTAssertEqualObjects(itemsFromCache[1], cacheItem2);
}

@end
