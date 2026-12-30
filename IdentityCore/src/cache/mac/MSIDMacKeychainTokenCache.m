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

#import <Foundation/Foundation.h>
#import "MSIDAccountCacheItem.h"
#import "MSIDAccountType.h"
#import "MSIDCredentialCacheItem.h"
#import "MSIDCredentialType.h"
#import "MSIDError.h"
#import "MSIDJsonSerializer.h"
#import "MSIDLogger+Internal.h"
#import "MSIDLogger.h"
#import "MSIDLogger+Trace.h"
#import "MSIDMacKeychainTokenCache.h"
#import "MSIDUserInformation.h"
#import "NSString+MSIDExtensions.h"
#import "MSIDKeychainUtil.h"
#import "MSIDDefaultAccountCacheKey.h"
#import "MSIDJsonObject.h"
#import "MSIDAccountMetadataCacheKey.h"
#import "MSIDExtendedCacheItemSerializing.h"
#import "MSIDAppMetadataCacheItem.h"
#import "MSIDMacCredentialStorageItem.h"
#import "MSIDAccountMetadataCacheItem.h"
#import "MSIDCacheItemJsonSerializer.h"
#import "MSIDDefaultCredentialCacheQuery.h"
#import "MSIDConstants.h"
#import "MSIDLoginKeychainUtil.h"
#import "MSIDKeychainUtil+MacInternal.h"
#import "MSIDDIContainer.h"

/**
 This Mac cache stores serialized cache credentials in the macOS "login" Keychain.
 There are two types of items stored:
 1) Shared Blob (SSO credentials: Refresh tokens, accounts).
 2) Non-Shared Blob (Access Tokens, Id Tokens, App Metadata, Account Metadata).
 
 In addition to the basic account & credential properties, the following definitions are used below:
 <account_id>    :  For account - <home_account_id>-<environment>
                    For app metadata - <environment>
                    For account metadata - <home_account_id>
 
 <service_id>    :  For account - <realm>
                    For app metadata - <"appmetadata">-<client_id>
                    For account metadata - <"authority_map">-<client_id>
 
 <generic_id>    :  For account - <username>
                    For app metadata - <family_id>
                    For account metadata - <nil>
 
 <credential_id> : “<credential_type>-<client_id>-<realm>”
 <access_group>  : e.g. "<team_id>.com.microsoft.officecache"
 <username>      : e.g. "joe@contoso.com"
 
 Below, attributes marked with "*" are primary keys for the keychain.
 For password items, the primary attributes are kSecAttrAccount and kSecAttrService.
 Other secondary attributes do not make items unique, only the primary attributes.
 
 Type 1 (Shared Blob) Keychain Item Attributes
 ============================================================
 ATTRIBUTE         VALUE
 ~~~~~~~~~         ~~~~~~~~~~~~~~~~~~~~~~~~
 *kSecClass        kSecClassGenericPassword
 *kSecAttrAccount  <access_group>
 *kSecAttrService  “Microsoft Credentials”
  kSecValueData    JSON data (UTF8 encoded) – shared cache items (multiple account and refresh token entries in one keychain item).
 
 Type 1 JSON Data Example:
 {
    "RefreshToken": {
                        "<home_account_id>-<environment>-<credential_type>-<client_id>-<realm>-<target>":
                        {
                            "secret": "secret",
                            "environment": "login.windows.net",
                            "credential_type": "RefreshToken",
                            "last_modification_time": "1562842351.202",
                            "last_modification_app": "com.microsoft.MSALMacTestApp;1493",
                            "client_id": "client_id"
                        }
                    },
    "Account":      {
                        "<home_account_id>-<environment>-<realm>":
                        {
                            "client_info": "client_info",
                            "last_modification_app": "com.microsoft.MSALMacTestApp;1493",
                            "local_account_id": "local_account_id",
                            "home_account_id": "home_account_id",
                            "username": "username",
                            "environment": "login.windows.net",
                            "realm": "realm",
                            "authority_type": "MSSTS",
                            "name": "Cloud IDLAB MAM CA User",
                            "last_modification_time": "1562842342.293"
                        }
                    }
 }

 
 Type 2 (Non-Shared Blob) Keychain Item Attributes
 ================================================================
 ATTRIBUTE         VALUE
 ~~~~~~~~~         ~~~~~~~~~~~~~~~~~~~~~~~~
 *kSecClass        kSecClassGenericPassword
 *kSecAttrAccount  <access_group>-<bundle_id>
 *kSecAttrService  "Microsoft Credentials"
 kSecValueData     JSON data (UTF8 encoded) – shared cache items (multiple account and refresh token entries in one keychain item).
 
 Type 2 JSON Data Example:
 {
 "IdToken":         {
                        "<home_account_id>-<environment>-<credential_type>-<client_id>-<realm>-<target>":
                        {
                            "secret": "secret",
                            "environment": "login.windows.net",
                            "credential_type": "IdToken",
                            "last_modification_time": "1562842342.243",
                            "realm": "realm",
                            "client_id": "client_id",
                            "last_modification_app": "com.microsoft.MSALMacTestApp;1493"
                        }
                    },
 
 "AppMetadata":     {
                        "<environment>-"appmetadata"-<client_id>":
                        {
                            "client_id": "client_id",
                            "family_id": "1",
                            "environment": "environment"
                        }
                    },
 
 "AccessToken":      {
                        "<home_account_id>-<environment>-<credential_type>-<client_id>-<realm>-<target>":
                        {
                            "secret": "secret",
                            "credential_type": "AccessToken",
                            "last_modification_time": "1562842342.227",
                            "expires_on": "1562845942",
                            "target": "target",
                            "cached_at": "1562842342",
                            "last_modification_app": "com.microsoft.MSALMacTestApp;1493",
                            "home_account_id": "home_account_id",
                            "client_id": "client_id",
                            "environment": "login.windows.net",
                            "realm": "realm",
                            "extended_expires_on": "1562845942"
                        }
                    },
 
 "AccountMetadata": {
                        "<home_account_id>-"authority_map"-<client_id>":
                        {
                            "client_id": "client_id",
                            "account_metadata": {
                            "URLMap": {
                                         "https:\/\/login.microsoftonline.com\/common": "https:\/\/login.microsoftonline.com\/<realm>"
                                       }
                            },
                            "home_account_id": "home_account_id"
                        }
                    }
 }
 
 Error handling:
 * Generally this class has three error cases: success, recoverable
 error, and unrecoverable error. Whenever possible, recoverable
 errors should be handled here, locally, without surfacing them
 to the caller. (For example, when writing an account to the
 keychain, the SecItemUpdate() may fail since the item isn't in
 the keychian yet. This is normal, and the code continues using
 SecItemAdd() without returning an error. If this add failed, a
 non-recoverable error would be returned to the caller.) Where
 applicable, macOS keychain OSStatus results are surfaced to the
 caller as MSID-standard NSError objects.
 
 Additional Notes:
 * For a given <access_group>, multiple credentials are stored in
 a single Type 1 keychain item.  This is a work-around for a macOS
 keychain limitation related to ACLs (Access Control Lists) and
 is intended to minimize macOS keychain access prompts.  Once
 an application has access to the keychain item it can generally
 access and update credentials without further keychain prompts.
 
 Reference(s):
 * Apple Keychain Services: https://developer.apple.com/documentation/security/keychain_services?language=objc
 * Schema:
 https://identitydivision.visualstudio.com/DevEx/_git/AuthLibrariesApiReview?path=%2FUnifiedSchema%2FSchema.md&version=GBdev
 
*/

/**
Access Control Lists
 
Since MSAL has no knowledge of which applications need to access
our keychain cache, the application developer needs to specify
a list of SecTrustedApplicationRef.  By default, if no such
information was specified, MSAL will assume that the token cache
will only be accessible by the current application.  In that case,
the access control list of Type 1 and Type 3 will be the same.

As stated above, there are two types of keychain items:
 1) Shared Blob (SSO credentials: Refresh tokens, accounts)
 2) Non-Shared Blob (Access Tokens, Id Tokens, App Metadata, Account Metadata).
 
Type 1 Shared Blob (SSO credentials: Refresh tokens, accounts)
=============================================================
SecAccess: {
  SecACL[0] : {
    Description: "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationChangeACL
    }
    TrustedApps: {
       <List of SecTrustedApplicationRef supplied by the caller>
    }
  }
  SecACL[1] : {
    Description "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationEncrypt
    }
    TrustedApps: nil // denotes all applications have access
  }
  SecACL[2] : {
    Description "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationDecrypt
      kSecACLAuthorizationDerive
      kSecACLAuthorizationExportClear
      kSecACLAuthorizationExportWrapped
      kSecACLAuthorizationMAC
      kSecACLAuthorizationSign
    }
    TrustedApps: {
      <List of SecTrustedApplicationRef supplied by the caller>
    }
  }
}

Type 2 Non-Shared Blob (Access Tokens, Id Tokens, App Metadata, Account Metadata).
============================================================
SecAccess: {
  SecACL[0] : {
    Description: "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationChangeACL
    }
    TrustedApps: {
       <SecTrustedApplicationRef denoting the current application>
    }
  }
  SecACL[1] : {
    Description "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationEncrypt
    }
    TrustedApps: nil // denotes all applications have access
  }
  SecACL[2] : {
    Description "Microsoft Credentials"
    Operations: {
      kSecACLAuthorizationDecrypt
      kSecACLAuthorizationDerive
      kSecACLAuthorizationExportClear
      kSecACLAuthorizationExportWrapped
      kSecACLAuthorizationMAC
      kSecACLAuthorizationSign
    }
    TrustedApps: {
      <SecTrustedApplicationRef denoting the current application>
    }
  }
}

References(s):
* Apple Keychain Services Access Control Lists:
 https://developer.apple.com/documentation/security/ksecattraccess?language=objc
*/

static NSString *s_defaultKeychainGroup = @"com.microsoft.identity.universalstorage";
static NSString *s_defaultKeychainLabel = @"Microsoft Credentials";
static MSIDMacKeychainTokenCache *s_defaultCache = nil;
static NSString *kLoginKeychainEmptyKey = @"LoginKeychainEmpty";

@interface MSIDMacKeychainTokenCache ()

@property (nonatomic) MSIDMacKeychainTokenCache *dpopNamespaceCache;
@property (nonatomic) BOOL usesDPoPNamespace;
@property (nonatomic) BOOL requiresLegacySupportingData;
@property (atomic) BOOL hasReadLegacyStorage;
@property (nonatomic, strong) MSIDMacACLKeychainAccessor *storageAccessor;
@property (nonatomic, strong) NSUserDefaults *userDefaults;
@property (nonatomic, strong) MSIDKeychainUtil *applicationKeychainUtil;

@property (atomic, readwrite, nonnull) NSString *keychainGroup;
@property (atomic, readwrite, nonnull) NSDictionary *defaultCacheQuery;
@property (atomic, readwrite, nonnull) NSString *appIdentifier;
@property (atomic) MSIDMacCredentialStorageItem *appStorageItem;
@property (atomic) MSIDMacCredentialStorageItem *sharedStorageItem;
@property (atomic) MSIDCacheItemJsonSerializer *serializer;

@end

@implementation MSIDMacKeychainTokenCache

#pragma mark - Public

+ (NSString *)defaultKeychainGroup
{
    return s_defaultKeychainGroup;
}

// Set the default keychain group
//
// Errors:
// * @throw - attempt to change the default keychain group after being initialized
//
+ (void)setDefaultKeychainGroup:(NSString *)defaultKeychainGroup
{
    MSID_TRACE;

    if (s_defaultCache)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to set default keychain group, default keychain cache has already been instantiated.");

        @throw MSIDException(MSIDGenericException, @"Attempting to change the keychain group once AuthenticationContexts have been created or the default keychain cache has been retrieved is invalid. The default keychain group should only be set once for the lifetime of an application.", nil);
    }

    MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, nil, @"Setting default keychain group to %@", MSID_PII_LOG_MASKABLE(defaultKeychainGroup));

    if ([defaultKeychainGroup isEqualToString:s_defaultKeychainGroup])
    {
        return;
    }

    if (!defaultKeychainGroup)
    {
        defaultKeychainGroup = [[MSIDKeychainUtil sharedInstance] applicationBundleIdentifier];
    }

    s_defaultKeychainGroup = [defaultKeychainGroup copy];
}

+ (MSIDMacKeychainTokenCache *)defaultKeychainCache
{
    static dispatch_once_t s_once;

    dispatch_once(&s_once, ^{
        s_defaultCache = [MSIDMacKeychainTokenCache new];
    });

    return s_defaultCache;
}

#pragma mark - init

- (BOOL)shouldUseLoginKeychain
{
    if (self.usesDPoPNamespace || self.requiresLegacySupportingData)
    {
        return YES;
    }

    if ([self.userDefaults boolForKey:kLoginKeychainEmptyKey])
    {
#if MS_INTERNAL_BUILD
        return !self.applicationKeychainUtil.isAppEntitled;
#else
        return NO;
#endif
    }
    else
    {
        // if kLoginKeychainEmptyKey is not set
        return YES;
    }
}

// Initialize with defaultKeychainGroup
- (nonnull instancetype)init
{
    return [self initWithGroup:s_defaultKeychainGroup trustedApplications:nil error:nil];
}

// Initialize with a keychain group
//
// @param keychainGroup Optional. If the application needs to share the cached tokens
// with other applications from the same vendor, the app will need to specify the
// shared group here. If set to 'nil' the main bundle's identifier will be used instead.
//
- (nullable instancetype)initWithGroup:(nullable NSString *)keychainGroup
                   trustedApplications:(nullable NSArray *)trustedApplications
                                 error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self initWithGroup:keychainGroup trustedApplications:trustedApplications usesDPoPNamespace:NO error:error];
}

- (nullable instancetype)initWithGroup:(nullable NSString *)keychainGroup
                   trustedApplications:(nullable NSArray *)trustedApplications
                     usesDPoPNamespace:(BOOL)usesDPoPNamespace
                                 error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    MSID_TRACE;

    self = [super init];
    if (self)
    {
        MSIDDIContainer *container = MSIDDIContainer.sharedInstance;
        Class storageClass = [container resolveImplClassForClass:MSIDMacACLKeychainAccessor.class
                                                      orDefault:^Class
        {
            return MSIDMacACLKeychainAccessor.class;
        }];
        _storageAccessor = [[storageClass alloc] initWithTrustedApplications:trustedApplications
                                                               accessLabel:s_defaultKeychainLabel
                                                                     error:error];
        if (!_storageAccessor)
        {
            return nil;
        }
        _userDefaults = [container resolveClass:NSUserDefaults.class orDefault:^id
        {
            return NSUserDefaults.standardUserDefaults;
        }];
        MSIDKeychainUtil *keychainUtil = [container resolveClass:MSIDLoginKeychainUtil.class orDefault:^id
        {
            return MSIDLoginKeychainUtil.sharedInstance;
        }];
        _applicationKeychainUtil = [container resolveClass:MSIDKeychainUtil.class orDefault:^id
        {
            return MSIDKeychainUtil.sharedInstance;
        }];
        self.usesDPoPNamespace = usesDPoPNamespace;
        // The legacy-empty hint must not hide DPoP tokens or their supporting data.
        self.appStorageItem = [MSIDMacCredentialStorageItem new];
        self.sharedStorageItem = [MSIDMacCredentialStorageItem new];
        self.serializer = [MSIDCacheItemJsonSerializer new];
        
        if (!keychainGroup)
        {
            keychainGroup = self.applicationKeychainUtil.applicationBundleIdentifier;
        }

        if (!keychainUtil.teamId)
        {
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Failed to retrieve teamId from keychain.", nil, nil, nil, nil, nil, NO);
            }
            
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to retrieve teamId from keychain.");
            return nil;
        }
        
        // Add team prefix to keychain group if it is missed.
        if (![keychainGroup hasPrefix:keychainUtil.teamId])
        {
            keychainGroup = [keychainUtil accessGroup:keychainGroup];
        }

        self.keychainGroup = keychainGroup;

        if (!self.keychainGroup)
        {
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Failed to set keychain access group.", nil, nil, nil, nil, nil, NO);
            }
            
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to set keychain access group.");
            return nil;
        }
        
        self.appIdentifier = [NSString stringWithFormat:@"%@;%d", self.applicationKeychainUtil.applicationBundleIdentifier,
                              NSProcessInfo.processInfo.processIdentifier];

        self.defaultCacheQuery = @{
                                   // All account items are saved as generic passwords.
                                   (id)kSecClass: (id)kSecClassGenericPassword,
                                   
                                   // Add the access group as it's own field for query filtering.
                                   // Since the attribute is an NSNumber, hash the string.
                                   (id)kSecAttrCreator: [NSNumber numberWithUnsignedInt:(uint32_t)self.keychainGroup.hash],
                                   
                                   // Add a marker for all cache items in the keychain for additional query filtering.
                                   (id)kSecAttrLabel: s_defaultKeychainLabel
                                   
                                   };
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"Init MSIDMacKeychainTokenCache with keychainGroup: %@.", [self keychainGroupLoggingName]);
    }

    return self;
}

#pragma mark - Storage collaborator

- (nonnull id)accessControlForSharedItems
{
    return self.storageAccessor.accessControlForSharedItems;
}

- (nonnull id)accessControlForNonSharedItems
{
    return self.storageAccessor.accessControlForNonSharedItems;
}

- (nullable NSData *)getDataWithAttributes:(nonnull NSDictionary *)attributes
                                  context:(nullable id<MSIDRequestContext>)context
                                    error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self.storageAccessor getDataWithAttributes:attributes context:context error:error];
}

- (BOOL)saveData:(nonnull NSData *)data
     attributes:(nonnull NSDictionary *)attributes
        context:(nullable id<MSIDRequestContext>)context
          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self.storageAccessor saveData:data attributes:attributes context:context error:error];
}

- (BOOL)removeItemWithAttributes:(nonnull NSDictionary *)attributes
                        context:(nullable id<MSIDRequestContext>)context
                          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self.storageAccessor removeItemWithAttributes:attributes context:context error:error];
}

- (BOOL)clearWithAttributes:(nonnull NSDictionary *)attributes
                   context:(nullable id<MSIDRequestContext>)context
                     error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    return [self.storageAccessor clearWithAttributes:attributes context:context error:error];
}

#pragma mark - Accounts

// Write an account to the macOS keychain cache.
//
// Errors:
// * MSIDErrorDomain/MSIDErrorInternal: invalid key or json deserialization error
// * MSIDKeychainErrorDomain/OSStatus: Apple status codes from SecItemUpdate()/SecItemAdd()
//
- (BOOL)saveAccount:(MSIDAccountCacheItem *)account
                key:(MSIDCacheKey *)key
         serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
            context:(id<MSIDRequestContext>)context
              error:(NSError *__autoreleasing*)error
{
    assert(account);
    assert(serializer);
    
    [self updateLastModifiedForAccount:account context:context];
    MSIDMacCredentialStorageItem *storageItem = [self storageItemForMutation:key.isShared serializer:serializer context:context error:error];
    if (!storageItem)
    {
        return NO;
    }
    [storageItem storeItem:account forKey:key];
    return [self saveStorageItem:storageItem isShared:key.isShared serializer:serializer context:context error:error];
}

// Read a single account from the macOS keychain cache.
// If multiple matches are found, return nil and set an error.
//
// Errors:
// * MSIDErrorDomain/MSIDErrorCacheMultipleUsers: more than one keychain item matched the account key
//
- (MSIDAccountCacheItem *)accountWithKey:(MSIDCacheKey *)key
                              serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                                 context:(id<MSIDRequestContext>)context
                                   error:(NSError *__autoreleasing*)error
{
    MSID_TRACE;
    NSArray<MSIDAccountCacheItem *> *items = [self accountsWithKey:key
                                                        serializer:serializer
                                                           context:context
                                                             error:error];

    if (items.count > 1)
    {
        [self createError:@"The token cache store for this resource contains more than one user."
                   domain:MSIDErrorDomain errorCode:MSIDErrorCacheMultipleUsers error:error context:context];
        return nil;
    }

    return items.firstObject;
}

// Read one or more accounts from the keychain that match the key (see accountItem:matchesKey).
// If not found, return an empty list without setting an error.
//
// Errors:
// * MSIDKeychainErrorDomain/OSStatus: Apple status codes from SecItemCopyMatching()
//
- (NSArray<MSIDAccountCacheItem *> *)accountsWithKey:(MSIDCacheKey *)key
                                          serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                                             context:(id<MSIDRequestContext>)context
                                               error:(NSError *__autoreleasing*)error
{
    MSIDMacCredentialStorageItem *storageItem = [self syncStorageItem:key.isShared serializer:serializer context:context error:error];
    NSArray *itemList = [storageItem storedItemsForKey:key];
    return itemList;
}

// Remove one or more accounts from the keychain that match the key.
//
// Errors:
// * MSIDKeychainErrorDomain/OSStatus: Apple status codes from SecItemDelete()
//
- (BOOL)removeAccountsWithKey:(MSIDCacheKey *)key
                      context:(id<MSIDRequestContext>)context
                        error:(NSError *__autoreleasing*)error
{
    return [self removeItemsWithKey:key context:context inBucket:MSID_ACCOUNT_CACHE_TYPE error:error];
}

- (NSArray<MSIDJsonObject *> *)jsonObjectsWithKey:(__unused MSIDCacheKey *)key serializer:(__unused id<MSIDExtendedCacheItemSerializing>)serializer context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Skipping jsonObjectsWithKey:serializer:context:error: in MSIDMacKeychainTokenCache.");
    return nil;
}


- (BOOL)saveJsonObject:(__unused MSIDJsonObject *)jsonObject serializer:(__unused id<MSIDExtendedCacheItemSerializing>)serializer key:(__unused MSIDCacheKey *)key context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Skipping saveJsonObject:serializer:key:context:error: in MSIDMacKeychainTokenCache.");
    
    return NO;
}


#pragma mark - Credentials

// Write a credential to the macOS keychain cache.
- (BOOL)saveToken:(MSIDCredentialCacheItem *)credential
              key:(MSIDCacheKey *)key
       serializer:(id<MSIDCacheItemSerializing>)serializer
          context:(id<MSIDRequestContext>)context
            error:(NSError *__autoreleasing*)error
{
    if ([self requiresDPoPNamespaceForKey:key])
    {
        MSIDMacKeychainTokenCache *cache = [self dpopCacheWithError:error];
        BOOL saved = cache && [cache saveToken:credential key:key serializer:serializer context:context error:error];
        if (saved)
        {
            self.requiresLegacySupportingData = YES;
        }
        return saved;
    }

    assert(credential);
    assert(serializer);
    
    [self updateLastModifiedForCredential:credential context:context];
    MSIDMacCredentialStorageItem *storageItem = [self storageItemForMutation:key.isShared serializer:serializer context:context error:error];
    if (!storageItem)
    {
        return NO;
    }
    [storageItem storeItem:credential forKey:key];
    return [self saveStorageItem:storageItem isShared:key.isShared serializer:serializer context:context error:error];
}

// Read a single credential from the macOS keychain cache.
// If multiple matches are found, return nil and set an error.
- (MSIDCredentialCacheItem *)tokenWithKey:(MSIDCacheKey *)key
                               serializer:(id<MSIDCacheItemSerializing>)serializer
                                  context:(id<MSIDRequestContext>)context
                                    error:(NSError *__autoreleasing*)error
{
    MSID_TRACE;
    NSArray<MSIDCredentialCacheItem *> *items = [self tokensWithKey:key
                                                         serializer:serializer
                                                            context:context
                                                              error:error];
    
    if (items.count > 1)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"The token cache store for this resource contains more than one token.");
        [self createError:@"The token cache store for this resource contains more than one token."
                   domain:MSIDErrorDomain errorCode:MSIDErrorCacheMultipleUsers error:error context:context];
        return nil;
    }
    
    return items.firstObject;
}

// Read one or more credentials from the keychain that match the key (see credentialItem:matchesKey).
// If not found, return an empty list without setting an error.
- (NSArray<MSIDCredentialCacheItem *> *)tokensWithKey:(MSIDCacheKey *)key
                                           serializer:(id<MSIDCacheItemSerializing>)serializer
                                              context:(id<MSIDRequestContext>)context
                                                error:(NSError *__autoreleasing*)error
{
    if ([self requiresDPoPNamespaceForKey:key])
    {
        MSIDMacKeychainTokenCache *cache = [self dpopCacheWithError:error];
        NSArray *items = [cache tokensWithKey:key serializer:serializer context:context error:error];
        if (items.count)
        {
            self.requiresLegacySupportingData = YES;
        }
        return items;
    }

    NSArray *itemList;
    
    /*
     For refresh tokens, always merge with persistence to get the most recent refresh token as it is shared across apps from same publisher.
     For AT/ID tokens, two apps sharing the same client id can write to the same entry to the keychain. In this case, it is possible that the first app is trying to read a credential which is not currently in its own memory but is written in persistence by the second app sharing the same client id. To find this credential, it is important to merge in memory cache with persistence.
     */
    
    MSIDDefaultCredentialCacheQuery *query = (MSIDDefaultCredentialCacheQuery *)key;
    if ([query isKindOfClass:[MSIDDefaultCredentialCacheQuery class]] && query.matchAnyCredentialType)
    {
        itemList = [self getAllItemsWithKey:key context:context serializer:serializer error:error];
        if (!itemList)
        {
            return nil;
        }
    }
    
    else
    {
        MSIDMacCredentialStorageItem *storageItem = key.isShared ? self.sharedStorageItem : self.appStorageItem;
        
        if (!key.isShared)
        {
            itemList = [storageItem storedItemsForKey:key];
            if ([itemList count])
            {
                return itemList;
            }
        }
        
        storageItem = [self syncStorageItem:key.isShared serializer:serializer context:context error:error];
        if (!storageItem)
        {
            return nil;
        }
        itemList = [storageItem storedItemsForKey:key];
    }
    
    NSMutableArray *tokenItems = [self filterTokenItemsFromKeychainItems:itemList
                                                              serializer:serializer
                                                                 context:context];
    
    MSID_LOG_WITH_CTX(MSIDLogLevelVerbose,context, @"Found %lu items.", (unsigned long)tokenItems.count);
    
    return tokenItems;
}

- (NSMutableArray<MSIDCredentialCacheItem *> *)filterTokenItemsFromKeychainItems:(NSArray *)items
                                                                      serializer:(__unused id<MSIDCacheItemSerializing>)serializer
                                                                         context:(__unused id<MSIDRequestContext>)context
{
    NSMutableArray *tokenItems = [[NSMutableArray<MSIDCredentialCacheItem *> alloc] initWithCapacity:items.count];
    
    for (id item in items)
    {
        if ([item isKindOfClass:[MSIDCredentialCacheItem class]])
        {
            [tokenItems addObject:(MSIDCredentialCacheItem *)item];
        }
    }
    
    return tokenItems;
}

/*
 Gets all items
 */
- (nullable NSArray<MSIDCredentialCacheItem *> *)getAllItemsWithKey:(MSIDCacheKey *)key
                                                            context:(nullable id<MSIDRequestContext>)context
                                                         serializer:(id<MSIDCacheItemSerializing>)serializer
                                                              error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    NSMutableArray *allTokens = [NSMutableArray new];
    
    MSIDMacCredentialStorageItem *appItem = [self syncStorageItem:NO serializer:serializer context:context error:error];
    if (!appItem)
    {
        return nil;
    }
    [allTokens addObjectsFromArray:[appItem storedItemsForKey:key]];

    if (self.usesDPoPNamespace)
    {
        return allTokens;
    }
    
    MSIDMacCredentialStorageItem *sharedItem = [self syncStorageItem:YES serializer:serializer context:context error:error];
    if (!sharedItem)
    {
        return nil;
    }
    [allTokens addObjectsFromArray:[sharedItem storedItemsForKey:key]];

    MSIDMacKeychainTokenCache *dpopCache = nil;
    @synchronized(self)
    {
        dpopCache = self.dpopNamespaceCache;
    }
    if (dpopCache)
    {
        NSArray *dpopItems = [dpopCache getAllItemsWithKey:key context:context serializer:serializer error:error];
        if (!dpopItems)
        {
            return nil;
        }
        [allTokens addObjectsFromArray:dpopItems];
        if (dpopItems.count)
        {
            self.requiresLegacySupportingData = YES;
        }
    }
    
    return allTokens;
}

/*
 Removes all items
 */
- (BOOL)removeAllMatchingTokens:(MSIDCacheKey *)key
                        context:(id<MSIDRequestContext>)context
                     serializer:(__unused id<MSIDCacheItemSerializing>)serializer
                       isShared:(BOOL)isShared
                      forceRead:(BOOL)forceRead
                          error:(NSError * _Nullable __autoreleasing * _Nullable)error
{
    BOOL result = YES;
    MSIDMacCredentialStorageItem *storageItem = nil;
    if (forceRead)
    {
        // Broad cleanup must inspect persistence even when legacy reads were marked empty.
        storageItem = [self syncStorageItem:isShared serializer:self.serializer context:context forMutation:YES error:error];
    }
    else
    {
        storageItem = [self storageItemForMutation:isShared serializer:self.serializer context:context error:error];
    }
    if (!storageItem)
    {
        return NO;
    }
    [storageItem removeStoredItemForKey:key];
    
    if ([storageItem count])
    {
        result &= [self saveStorageItem:storageItem isShared:isShared serializer:self.serializer context:context error:error];
    }
    else
    {
        result &= [self removeStorageItem:isShared context:context error:error];
    }
    
    return result;
}

// Remove one or more credentials from the keychain that match the key (see credentialItem:matchesKey).
- (BOOL)removeTokensWithKey:(MSIDCacheKey *)key context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    if ([self requiresDPoPNamespaceForKey:key])
    {
        MSIDMacKeychainTokenCache *cache = [self dpopCacheWithError:error];
        return cache && [cache removeTokensWithKey:key context:context error:error];
    }

    MSID_TRACE;
    
    if (!key || !(key.account || key.service))
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Key is nil or one of the key attributes account or service is nil.");
        [self createError:@"Key is nil or one of the key attributes account or service is nil."
                   domain:MSIDErrorDomain errorCode:MSIDErrorInvalidDeveloperParameter error:error context:context];
        return NO;
    }
    
    MSIDDefaultCredentialCacheQuery *query = (MSIDDefaultCredentialCacheQuery *)key;
    if ([query isKindOfClass:[MSIDDefaultCredentialCacheQuery class]] && query.matchAnyCredentialType)
    {
        /*
         For this particular case, we need to remove tokens from both shared and non-shared blob
         */
        BOOL result = YES;
        NSError *firstError = nil;
        if (!self.usesDPoPNamespace)
        {
            NSError *sharedError = nil;
            if (![self removeAllMatchingTokens:key context:context serializer:self.serializer isShared:YES forceRead:YES error:&sharedError])
            {
                result = NO;
                firstError = sharedError;
            }
            NSError *namespaceError = nil;
            MSIDMacKeychainTokenCache *cache = [self dpopCacheWithError:&namespaceError];
            if (!cache || ![cache removeTokensWithKey:key context:context error:&namespaceError])
            {
                result = NO;
                if (!firstError)
                {
                    firstError = namespaceError;
                }
            }
        }
        NSError *appError = nil;
        if (![self removeAllMatchingTokens:key context:context serializer:self.serializer isShared:NO forceRead:YES error:&appError])
        {
            result = NO;
            if (!firstError)
            {
                firstError = appError;
            }
        }
        if (!result && error)
        {
            *error = firstError;
        }
        return result;
    }
    
    return [self removeAllMatchingTokens:key context:context serializer:self.serializer isShared:key.isShared forceRead:NO error:error];
}

- (BOOL)requiresDPoPNamespaceForKey:(MSIDCacheKey *)key
{
    return !self.usesDPoPNamespace &&
        [key.type isEqualToNumber:[MSIDCredentialTypeHelpers credentialTypeNumber:MSIDAccessTokenDPoPType]];
}

- (MSIDMacKeychainTokenCache *)dpopCacheWithError:(NSError *__autoreleasing *)error
{
    @synchronized(self)
    {
        if (!self.dpopNamespaceCache)
        {
            // Older blob writers discard unknown categories; keep caller-key ATs
            // in a separate app-local item using the existing ACL implementation.
            NSString *group = [self.keychainGroup stringByAppendingString:@".caller-key-dpop"];
            MSIDMacKeychainTokenCache *cache = [[MSIDMacKeychainTokenCache alloc] initWithGroup:group
                                                                         trustedApplications:nil
                                                                          usesDPoPNamespace:YES
                                                                                       error:error];
            if (!cache)
            {
                return nil;
            }
            self.dpopNamespaceCache = cache;
        }
        if (self.dpopNamespaceCache.appStorageItem.count)
        {
            // Keep existing account and ID-token records readable for this cache's lifetime.
            self.requiresLegacySupportingData = YES;
        }
        return self.dpopNamespaceCache;
    }
}

- (MSIDMacCredentialStorageItem *)storageItemForMutation:(BOOL)isShared
                                              serializer:(id<MSIDCacheItemSerializing>)serializer
                                                 context:(id<MSIDRequestContext>)context
                                                   error:(NSError *__autoreleasing *)error
{
    if (![self shouldUseLoginKeychain] && !self.hasReadLegacyStorage)
    {
        [self createError:@"Cannot mutate the login keychain while legacy reads are disabled."
                   domain:MSIDErrorDomain errorCode:MSIDErrorInternal error:error context:context];
        return nil;
    }

    return [self syncStorageItem:isShared serializer:serializer context:context forMutation:YES error:error];
}

- (MSIDMacCredentialStorageItem *)syncStorageItem:(BOOL)isShared
                                       serializer:(id<MSIDCacheItemSerializing>)serializer
                                          context:(id<MSIDRequestContext>)context
                                            error:(NSError *__autoreleasing*)error
{
    return [self syncStorageItem:isShared serializer:serializer context:context forMutation:NO error:error];
}

- (MSIDMacCredentialStorageItem *)syncStorageItem:(BOOL)isShared
                                       serializer:(id<MSIDCacheItemSerializing>)serializer
                                          context:(id<MSIDRequestContext>)context
                                      forMutation:(BOOL)forMutation
                                            error:(NSError *__autoreleasing*)error
{
    /*
     Sync in memory cache with persistent cache at the time of look up.
     */
    NSError *readError = nil;
    MSIDMacCredentialStorageItem *savedStorageItem = [self queryStorageItem:isShared serializer:serializer context:context forMutation:forMutation error:&readError];
    if (!savedStorageItem && readError)
    {
        if (error)
        {
            *error = readError;
        }
        return nil;
    }
    if (self.usesDPoPNamespace)
    {
        // Keep mutations detached from the published in-memory snapshot until saved.
        MSIDMacCredentialStorageItem *snapshot = savedStorageItem ?: [MSIDMacCredentialStorageItem new];
        if (!forMutation)
        {
            [self setStorageItem:snapshot isShared:isShared];
        }
        return snapshot;
    }
    MSIDMacCredentialStorageItem *storageItem = isShared ? self.sharedStorageItem : self.appStorageItem;
    
    if (savedStorageItem)
    {
        [storageItem mergeStorageItem:savedStorageItem];
    }
    
    return storageItem;
}

- (void)setStorageItem:(MSIDMacCredentialStorageItem *)storageItem isShared:(BOOL)isShared
{
    if (isShared)
    {
        self.sharedStorageItem = storageItem;
    }
    else
    {
        self.appStorageItem = storageItem;
    }
}

- (BOOL)saveStorageItem:(MSIDMacCredentialStorageItem *)storageItem
               isShared:(BOOL)isShared
             serializer:(id<MSIDCacheItemSerializing>)serializer
                context:(id<MSIDRequestContext>)context
                  error:(NSError *__autoreleasing*)error
{
    assert(storageItem);
    NSData *itemData = [serializer serializeCredentialStorageItem:storageItem];
    
    if (!itemData)
    {
        if (error)
        {
            *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Failed to serialize stored item.", nil, nil, nil, context.correlationId, nil, NO);
            MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to serialize stored item.");
        }
        
        return NO;
    }
    
    MSID_LOG_WITH_CTX_PII(MSIDLogLevelInfo, context, @"Saving keychain item, item info %@.", MSID_PII_LOG_MASKABLE(storageItem));
    
    NSMutableDictionary *query = [self.defaultCacheQuery mutableCopy];
    [query addEntriesFromDictionary:[self primaryAttributesForItem:isShared context:context error:error]];
    query[(id)kSecAttrService] = s_defaultKeychainLabel;
    
    BOOL saved = [self saveData:itemData
                    attributes:query
                       context:context
                         error:error];
    if (saved && self.usesDPoPNamespace)
    {
        [self setStorageItem:storageItem isShared:isShared];
    }
    if (saved && !self.usesDPoPNamespace && storageItem.count)
    {
        [self.userDefaults setBool:NO forKey:kLoginKeychainEmptyKey];
    }
    return saved;
}

- (BOOL)removeStorageItem:(BOOL)isShared
                  context:(id<MSIDRequestContext>)context
                    error:(NSError *__autoreleasing*)error
{
    NSMutableDictionary *query = [self.defaultCacheQuery mutableCopy];
    [query addEntriesFromDictionary:[self primaryAttributesForItem:isShared context:context error:error]];
    query[(id)kSecAttrService] = s_defaultKeychainLabel;
    
    BOOL removed = [self removeItemWithAttributes:query context:context error:error];
    if (removed && self.usesDPoPNamespace)
    {
        [self setStorageItem:[MSIDMacCredentialStorageItem new] isShared:isShared];
    }
    return removed;
}

- (MSIDMacCredentialStorageItem *)queryStorageItem:(BOOL)isShared
                                        serializer:(id<MSIDCacheItemSerializing>)serializer
                                           context:(id<MSIDRequestContext>)context
                                             error:(NSError *__autoreleasing*)error
{
    return [self queryStorageItem:isShared serializer:serializer context:context forMutation:NO error:error];
}

- (MSIDMacCredentialStorageItem *)queryStorageItem:(BOOL)isShared
                                        serializer:(id<MSIDCacheItemSerializing>)serializer
                                           context:(id<MSIDRequestContext>)context
                                       forMutation:(BOOL)forMutation
                                             error:(NSError *__autoreleasing*)error
{
    MSID_TRACE;

    // Ordinary writes are guarded by storageItemForMutation; cleanup forces a read.
    if (![self shouldUseLoginKeychain] && !forMutation)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, context, @"Skipping login keychain read because it has been previously marked as empty on 10.15");
        return nil;
    }
    
    MSIDMacCredentialStorageItem *storageItem = nil;
    NSMutableDictionary *query = [self.defaultCacheQuery mutableCopy];
    [query addEntriesFromDictionary:[self primaryAttributesForItem:isShared context:context error:error]];
    query[(id)kSecAttrService] = s_defaultKeychainLabel;
    
    BOOL storageItemIsEmpty = NO;
    
    NSError *readError = nil;
    NSData *data = [self getDataWithAttributes:query context:context error:&readError];
    
    if (data)
    {
        storageItem = (MSIDMacCredentialStorageItem *)[serializer deserializeCredentialStorageItem:data];
        
        if (!storageItem)
        {
            if (error)
            {
                *error = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, @"Failed to deserialize stored item.", nil, nil, nil, context.correlationId, nil, NO);
                MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to deserialize stored item.");
            }
            
            return nil;
        }
        
        storageItemIsEmpty = !storageItem.count;
    }
    else if (readError)
    {
        if (error) *error = readError;
        return nil;
    }
    else
    {
        storageItemIsEmpty = YES;
    }

    if (!self.usesDPoPNamespace)
    {
        // An empty shared blob is authoritative, not a skipped read. Keep this
        // warmed instance synchronizing before writes and app-local cleanup.
        self.hasReadLegacyStorage = YES;
    }

    if (isShared && storageItemIsEmpty)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, context, @"Saving a flag to stop looking into login keychain, as it doesn't contain any items");
        [self.userDefaults setBool:YES forKey:kLoginKeychainEmptyKey];
    }
    
    return storageItem;
}

- (BOOL)removeItemsWithKey:(MSIDCacheKey *)key
                   context:(id<MSIDRequestContext>)context
                  inBucket:(__unused NSString *)bucket
                     error:(NSError *__autoreleasing*)error
{
    MSID_TRACE;
    
    if (!key || !(key.account || key.service))
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Key is nil or one of the key attributes account or service is nil.");
        [self createError:@"Key is nil or one of the key attributes account or service is nil."
                   domain:MSIDErrorDomain errorCode:MSIDErrorInvalidDeveloperParameter error:error context:context];
        return NO;
    }
    
    MSIDMacCredentialStorageItem *storageItem = [self storageItemForMutation:key.isShared serializer:self.serializer context:context error:error];
    if (!storageItem)
    {
        return NO;
    }
    [storageItem removeStoredItemForKey:key];
    
    if ([storageItem count])
    {
        return [self saveStorageItem:storageItem isShared:key.isShared serializer:self.serializer context:context error:error];
    }

    return [self removeStorageItem:key.isShared context:context error:error];
}

- (NSDictionary *)primaryAttributesForItem:(BOOL)isShared context:(__unused id<MSIDRequestContext>)context error:(__unused NSError *__autoreleasing*)error
{
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    
    if (isShared)
    {
        // Shareable item attributes: <keychainGroup>
        [attributes setObject:self.keychainGroup forKey:(id)kSecAttrAccount];
        [attributes setObject:self.accessControlForSharedItems forKey:(id)kSecAttrAccess];
    }
    else
    {
        // Non-Shareable item attributes: <keychainGroup>-<app_bundle_id>
        [attributes setObject:[NSString stringWithFormat:@"%@-%@", self.keychainGroup, self.applicationKeychainUtil.applicationBundleIdentifier] forKey:(id)kSecAttrAccount];
        [attributes setObject:self.accessControlForNonSharedItems forKey:(id)kSecAttrAccess];
    }
    
    return attributes;
}

#pragma mark - App Metadata

// Save MSIDAppMetadataCacheItem (clientId/environment/familyId) in the macOS keychain cache.
- (BOOL)saveAppMetadata:(__unused MSIDAppMetadataCacheItem *)metadata
                    key:(__unused MSIDCacheKey *)key
             serializer:(__unused id<MSIDExtendedCacheItemSerializing>)serializer
                context:(__unused id<MSIDRequestContext>)context
                  error:(__unused NSError *__autoreleasing*)error
{
    assert(metadata);
    assert(serializer);
    
    MSIDMacCredentialStorageItem *storageItem = [self storageItemForMutation:key.isShared serializer:serializer context:context error:error];
    if (!storageItem)
    {
        return NO;
    }
    [storageItem storeItem:metadata forKey:key];
    return [self saveStorageItem:storageItem isShared:key.isShared serializer:serializer context:context error:error];
}

// Read MSIDAppMetadataCacheItem (clientId/environment/familyId) items from the macOS keychain cache.
- (NSArray<MSIDAppMetadataCacheItem *> *)appMetadataEntriesWithKey:(MSIDCacheKey *)key
                                                        serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                                                           context:(id<MSIDRequestContext>)context
                                                             error:(NSError *__autoreleasing*)error
{
    MSIDMacCredentialStorageItem *storageItem = key.isShared ? self.sharedStorageItem : self.appStorageItem;
    NSArray *itemList = [storageItem storedItemsForKey:key];
    
    /*
     Merge in memory with persistence only if not found in memory to cover the case when 2 apps sharing the same clientId can modify the same entry in the keychain.
     */
    if (![itemList count])
    {
        storageItem = [self syncStorageItem:key.isShared serializer:serializer context:context error:error];
        itemList = [storageItem storedItemsForKey:key];
    }
    
    return itemList;
}

// Remove items with the given Metadata key from the macOS keychain cache.
- (BOOL)removeMetadataItemsWithKey:(__unused MSIDCacheKey *)key
                           context:(__unused id<MSIDRequestContext>)context
                             error:(NSError *__autoreleasing*)error
{
    return [self removeItemsWithKey:key context:context inBucket:MSID_APPLICATION_METADATA_CACHE_TYPE error:error];
}

#pragma mark - Account metadata

// TODO: To improve the saving logic here (to not pollute keychain)
- (BOOL)saveAccountMetadata:(MSIDAccountMetadataCacheItem *)item
                        key:(MSIDAccountMetadataCacheKey *)key
                 serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                    context:(id<MSIDRequestContext>)context
                      error:(NSError *__autoreleasing *)error
{
    MSIDMacCredentialStorageItem *storageItem = [self storageItemForMutation:key.isShared serializer:serializer context:context error:error];
    if (!storageItem)
    {
        return NO;
    }
    [storageItem storeItem:item forKey:key];
    return [self saveStorageItem:storageItem isShared:key.isShared serializer:serializer context:context error:error];
}

- (MSIDAccountMetadataCacheItem *)accountMetadataWithKey:(MSIDAccountMetadataCacheKey *)key
                                              serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                                                 context:(id<MSIDRequestContext>)context
                                                   error:(NSError *__autoreleasing *)error
{
    NSError *localError;
    NSArray *itemList = [self accountsMetadataWithKey:key serializer:serializer context:context error:&localError];
    if (localError)
    {
        if (error) *error = localError;
        return nil;
    }
    
    if (itemList.count > 1)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Multiple account metadata entries found in the cache.");
        [self createError:@"Multiple account metadata entries found in the cache."
                   domain:MSIDErrorDomain errorCode:MSIDErrorCacheMultipleUsers error:error context:context];
        return nil;
    }
    
    return itemList.firstObject;
    
}

- (NSArray<MSIDAccountMetadataCacheItem *> *)accountsMetadataWithKey:(MSIDCacheKey *)key
                                                          serializer:(id<MSIDExtendedCacheItemSerializing>)serializer
                                                             context:(id<MSIDRequestContext>)context
                                                               error:(NSError *__autoreleasing*)error
{
    MSIDMacCredentialStorageItem *storageItem = key.isShared ? self.sharedStorageItem : self.appStorageItem;
    NSArray *itemList = [storageItem storedItemsForKey:key];
    
    /*
     Merge in memory with persistence only if not found in memory to cover the case when 2 apps sharing the same clientId can modify the same entry in the keychain.
     */
    if (![itemList count])
    {
        storageItem = [self syncStorageItem:key.isShared serializer:serializer context:context error:error];
        itemList = [storageItem storedItemsForKey:key];
    }
    
    return itemList;
}

- (BOOL)removeAccountMetadataForKey:(MSIDCacheKey *)key context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    return [self removeItemsWithKey:key context:context inBucket:MSID_ACCOUNT_METADATA_CACHE_TYPE error:error];
}

#pragma mark - Wipe Info

// Saves information about the app which most-recently removed a token.
- (BOOL)saveWipeInfoWithContext:(id<MSIDRequestContext>)context
                          error:(NSError *__autoreleasing*)error
{
    [self createUnimplementedError:error context:context];
    return NO;
}

// Read information about the app which most-recently removed a token.
- (NSDictionary *)wipeInfo:(id<MSIDRequestContext>)context
                     error:(NSError *__autoreleasing*)error
{
    [self createUnimplementedError:error context:context];
    return nil;
}

#pragma mark - clear

// A test-only method that deletes all items from the cache for the given context.
- (BOOL)clearWithContext:(id<MSIDRequestContext>)context
                   error:(NSError *__autoreleasing*)error

{
    // Clear in-memory cache
    self.appStorageItem = [MSIDMacCredentialStorageItem new];
    self.sharedStorageItem = [MSIDMacCredentialStorageItem new];

    // Clear disk cache
    NSError *legacyError = nil;
    BOOL result = [self clearWithAttributes:self.defaultCacheQuery context:context error:&legacyError];
    NSError *firstError = result ? nil : legacyError;
    if (!self.usesDPoPNamespace)
    {
        NSError *namespaceError = nil;
        MSIDMacKeychainTokenCache *cache = [self dpopCacheWithError:&namespaceError];
        if (!cache || ![cache clearWithContext:context error:&namespaceError])
        {
            result = NO;
            if (!firstError)
            {
                firstError = namespaceError;
            }
        }
    }
    if (!result && error)
    {
        *error = firstError;
    }
    if (result)
    {
        self.requiresLegacySupportingData = NO;
    }
    return result;
}

#pragma mark - Utilities

// Allocate a "Not Implemented" NSError object.
- (BOOL)createUnimplementedError:(NSError *_Nullable __autoreleasing *_Nullable)error
                         context:(id<MSIDRequestContext>)context
{
    return [self createError:@"Not Implemented."
                      domain:MSIDErrorDomain
                   errorCode:MSIDErrorUnsupportedFunctionality
                       error:error
                     context:context];
}

- (NSString *)keychainGroupLoggingName
{
    if ([self.keychainGroup containsString:s_defaultKeychainGroup])
    {
        return s_defaultKeychainLabel;
    }
    
    return _PII_NULLIFY(self.keychainGroup);
}

// Update the lastModification properties for an account object
- (void)updateLastModifiedForAccount:(MSIDAccountCacheItem *)account
                             context:(nullable id<MSIDRequestContext>)context
{
    [self checkIfRecentlyModifiedItem:context
                                 time:account.lastModificationTime
                                  app:account.lastModificationApp];
    account.lastModificationApp = _appIdentifier;
    account.lastModificationTime = [NSDate date];
}

// Update the lastModification properties for a credential object
- (void)updateLastModifiedForCredential:(MSIDCredentialCacheItem *)credential
                                context:(nullable id<MSIDRequestContext>)context
{
    [self checkIfRecentlyModifiedItem:context
                                 time:credential.lastModificationTime
                                  app:credential.lastModificationApp];
    credential.lastModificationApp = _appIdentifier;
    credential.lastModificationTime = [NSDate date];
}

// If this item was modified a moment ago by another process, report a *potential* collision
- (BOOL)checkIfRecentlyModifiedItem:(nullable id<MSIDRequestContext>)context
                               time:(NSDate *)lastModificationTime
                                app:(NSString *)lastModificationApp
{
    if (lastModificationTime && lastModificationApp)
    {
        // Only check if the previous modification was by another process
        if ([_appIdentifier isEqualToString:lastModificationApp] == NO)
        {
            NSTimeInterval timeDifference = [lastModificationTime timeIntervalSinceNow];
            if (fabs(timeDifference) < 0.1) // less than 1/10th of a second ago
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelWarning,context, @"Set keychain item for recently-modified item (delta %0.3f) app:%@.",
                              timeDifference, lastModificationApp);
                return YES;
            }
        }
    }
    return NO;
}

@end
