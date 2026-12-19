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

#import "MSIDBrokerResponseHandler.h"
#import "MSIDOauth2Factory.h"
#import "MSIDTokenResult.h"
#import "MSIDConstants.h"
#import "MSIDBrokerResponse.h"
#import "MSIDAADV2BrokerResponse.h"
#import "MSIDBrokerCryptoProvider.h"
#import "MSIDBrokerKeyProvider.h"
#import "MSIDCacheAccessor.h"
#if TARGET_OS_IPHONE
#import "MSIDKeychainTokenCache.h"
#endif
#import "MSIDTokenResponseValidator.h"
#import "MSIDTelemetryEventStrings.h"
#import "MSIDBrokerResponseHandler+Internal.h"
#import "MSIDDeviceInfo.h"
#import "NSMutableDictionary+MSIDExtensions.h"
#import "MSIDAuthenticationSchemePop.h"
#import "MSIDAuthenticationSchemeDPoP.h"
#import "MSIDAuthenticationScheme.h"
#import "MSIDAuthScheme.h"
#import "MSIDFlightManager.h"
#import "MSIDClaimsRequest.h"
#import "MSIDTokenResponse.h"

@interface MSIDBrokerResponseHandler()

@property (nonatomic, readwrite) MSIDOauth2Factory *oauthFactory;
@property (nonatomic, readwrite) MSIDBrokerCryptoProvider *brokerCryptoProvider;
@property (nonatomic, readwrite) MSIDTokenResponseValidator *tokenResponseValidator;
@property (nonatomic, readwrite) id<MSIDCacheAccessor> tokenCache;
@property (nonatomic, readwrite) MSIDAccountMetadataCacheAccessor *accountMetadataCacheAccessor;

@property (nonatomic, readwrite) BOOL sourceApplicationAvailable;
@property (nonatomic, readwrite) NSString *brokerNonce;
@property (nonatomic, readwrite) NSURL *providedAuthority;
@property (nonatomic, readwrite) BOOL instanceAware;
@property (nonatomic, copy, readwrite) NSSet<NSString *> *ageAssuranceTargetIdentifiers;

@end

@implementation MSIDBrokerResponseHandler

#pragma mark - Init

- (instancetype)initWithOauthFactory:(MSIDOauth2Factory *)factory
              tokenResponseValidator:(MSIDTokenResponseValidator *)responseValidator
{
    self = [super init];

    if (self)
    {
        _oauthFactory = factory;
        _tokenResponseValidator = responseValidator;
    }

    return self;
}

#pragma mark - Broker response

- (MSIDTokenResult *)handleBrokerResponseWithURL:(NSURL *)response sourceApplication:(NSString *)sourceApplication error:(NSError *__autoreleasing*)error
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, nil, @"Handling broker response.");
    
    // Verify resume dictionary
    NSDictionary *resumeState = [self verifyResumeStateDictionary:response error:error];

    if (!resumeState)
    {
        return nil;
    }

    NSUUID *correlationId = [[NSUUID alloc] initWithUUIDString:[resumeState objectForKey:@"correlation_id"]];
    NSArray<NSString *> *targets = [resumeState msidObjectForKey:MSID_BROKER_AGE_ASSURANCE_TARGETS_KEY ofClass:NSArray.class];
    if (resumeState[MSID_BROKER_AGE_ASSURANCE_TARGETS_KEY] && !targets)
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerBadResumeStateFound, @"Invalid age-assurance resume state.", correlationId);
        return nil;
    }
    self.ageAssuranceTargetIdentifiers = targets ? [NSSet setWithArray:targets] : nil;
    NSString *keychainGroup = resumeState[@"keychain_group"];
    NSString *oidcScope = resumeState[@"oidc_scope"];
    NSString *providedAuthorityStr = [resumeState msidStringObjectForKey:@"provided_authority_url"] ?: [resumeState msidStringObjectForKey:@"authority"];
    self.providedAuthority = providedAuthorityStr ? [NSURL URLWithString:providedAuthorityStr] : nil;
    self.instanceAware = [resumeState msidBoolObjectForKey:@"instance_aware"];
    self.brokerNonce = resumeState[@"broker_nonce"];
    self.sourceApplicationAvailable = sourceApplication != nil;

    // Initialize broker key and cache datasource
    NSError *brokerKeyError = nil;
    NSData *brokerKey = [self brokerKeyWithKeychainGroup:keychainGroup error:&brokerKeyError];

    if (!brokerKey)
    {
        NSString *descr = [NSString stringWithFormat:@"Couldn't find broker key with error %@", brokerKeyError];
        MSIDFillAndLogError(error, MSIDErrorBrokerKeyNotFound, descr, correlationId);
        return nil;
    }

    self.brokerCryptoProvider = [[MSIDBrokerCryptoProvider alloc] initWithEncryptionKey:brokerKey];

    // NSURLComponents resolves some URLs which can't get resolved by NSURL
    NSURLComponents *components = [NSURLComponents componentsWithURL:response resolvingAgainstBaseURL:NO];
    NSString *qpString = [components percentEncodedQuery];
    //expect to either response or error and description, AND correlation_id AND hash.
    NSDictionary *queryParamsMap =  [NSDictionary msidDictionaryFromWWWFormURLEncodedString:qpString];

    NSError *cacheError = nil;
    self.tokenCache = [self cacheAccessorWithKeychainGroup:keychainGroup error:&cacheError];

    if (!self.tokenCache)
    {
        if (error) *error = cacheError;
        return nil;
    }
    
    NSError *accountMetadataError;
    self.accountMetadataCacheAccessor = [self accountMetadataCacheWithKeychainGroup:keychainGroup error:&accountMetadataError];
    
    if (accountMetadataError)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to create account metadata cache with error %@", MSID_PII_LOG_MASKABLE(accountMetadataError));
    }
    
    MSIDAuthenticationScheme *authScheme = [self authSchemeFromResumeState:resumeState];
    if (!authScheme)
    {
        MSIDFillAndLogError(error, MSIDErrorInvalidInternalParameter, @"Invalid saved authentication scheme.", correlationId);
        return nil;
    }
    
    // Get redirect uri from resume state
    NSString *redirectUri = resumeState[MSID_OAUTH2_REDIRECT_URI];

    NSError *brokerError = nil;
    MSIDBrokerResponse *brokerResponse = [self brokerResponseFromEncryptedQueryParams:queryParamsMap
                                                                            oidcScope:oidcScope
                                                                        correlationId:correlationId
                                                                           authScheme:authScheme
                                                                          redirectUri:redirectUri
                                                                                error:&brokerError];

    if (!brokerResponse)
    {
        if (error) *error = brokerError;
        return nil;
    }
    
    if (![MSIDClaimsRequest validateAgeAssuranceIdToken:brokerResponse.tokenResponse.idToken
                                       expectedTargets:self.ageAssuranceTargetIdentifiers
                                         correlationId:correlationId
                                                 error:error])
    {
        return nil;
    }

    NSString *applicationToken = brokerResponse.applicationToken;
    
    if (![NSString msidIsStringNilOrBlank:applicationToken])
    {
        MSIDBrokerKeyProvider *brokerKeyProvider = [[MSIDBrokerKeyProvider alloc] initWithGroup:keychainGroup];
        NSError *appTokenError = nil;
        BOOL saveAppToken = [brokerKeyProvider saveApplicationToken:applicationToken forClientId:brokerResponse.clientId error:&appTokenError];
        
        if (!saveAppToken)
        {
            //This particular error is best case effort so we do not need to surface the error to the developer.
            MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Failed to save broker application token, error: %@", appTokenError);
        }
    }
    
    MSIDTokenResult *tokenResult = [self.tokenResponseValidator validateAndSaveBrokerResponse:brokerResponse
                                                                                    oidcScope:oidcScope
                                                                             requestAuthority:self.providedAuthority
                                                                                instanceAware:self.instanceAware
                                                                                 oauthFactory:self.oauthFactory
                                                                                   tokenCache:self.tokenCache
                                                                         accountMetadataCache:self.accountMetadataCacheAccessor
                                                                                correlationID:correlationId
                                                                             saveSSOStateOnly:brokerResponse.ignoreAccessTokenCache
                                                                                   authScheme:authScheme
                                                                                        error:error];
    
    // Round-trip the onboarding telemetry blob (URL-scheme broker contract) onto
    // the result's onboardingBlob property so consumers can forward it.
    if ([brokerResponse isKindOfClass:[MSIDAADV2BrokerResponse class]])
    {
        NSString *onboardingBlob = ((MSIDAADV2BrokerResponse *)brokerResponse).onboardingBlob;
        if (![NSString msidIsStringNilOrBlank:onboardingBlob])
        {
            tokenResult.onboardingBlob = onboardingBlob;
        }
    }

    return tokenResult;

}

- (MSIDAuthenticationScheme *)authSchemeFromResumeState:(NSDictionary *)resumeState
{
    NSMutableDictionary *schemeParams = [NSMutableDictionary new];
    NSString *tokenType = [resumeState msidStringObjectForKey:MSID_OAUTH2_TOKEN_TYPE];
    if (resumeState[MSID_OAUTH2_TOKEN_TYPE] && !tokenType)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Invalid saved token_type: expected a string.");
        return nil;
    }
    NSString *requestConf = resumeState[MSID_OAUTH2_REQUEST_CONFIRMATION];
    NSString *externalKeyPop = resumeState[MSID_OAUTH2_EXTERNAL_KEY_POP];
    [schemeParams msidSetNonEmptyString:tokenType forKey:MSID_OAUTH2_TOKEN_TYPE];
    [schemeParams msidSetNonEmptyString:requestConf forKey:MSID_OAUTH2_REQUEST_CONFIRMATION];
    [schemeParams msidSetNonEmptyString:externalKeyPop forKey:MSID_OAUTH2_EXTERNAL_KEY_POP];
    if (MSIDAuthSchemeTypeFromString(tokenType) == MSIDAuthSchemeDPoP)
    {
        return [[MSIDAuthenticationSchemeDPoP alloc] initWithSchemeParameters:schemeParams];
    }
    if (![NSString msidIsStringNilOrBlank:tokenType] && MSIDAuthSchemeTypeFromString(tokenType) == MSIDAuthSchemePop)
    {
        return [[MSIDAuthenticationSchemePop alloc] initWithSchemeParameters:schemeParams];
    }
    else
    {
        return [[MSIDAuthenticationScheme alloc] initWithSchemeParameters:schemeParams];
    }
}

- (BOOL)canHandleBrokerResponse:(NSURL *)response
             hasCompletionBlock:(BOOL)hasCompletionBlock
                protocolVersion:(NSString *)expectedProtocolVersion
                        sdkName:(NSString *)sdkName
{
    if (!response) { return NO; }
    
    NSURLComponents *components = [NSURLComponents componentsWithURL:response resolvingAgainstBaseURL:NO];
    NSString *qpString = [components percentEncodedQuery];
    NSDictionary *queryParamsMap = [NSDictionary msidDictionaryFromWWWFormURLEncodedString:qpString];
    
    NSString *protocolVersion = queryParamsMap[MSID_BROKER_PROTOCOL_VERSION_KEY];
    BOOL isValidVersion = [protocolVersion isEqualToString:expectedProtocolVersion];
    
    NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];
    BOOL isRequestInitiatedBySdk = [resumeDictionary[MSID_SDK_NAME_KEY] isEqualToString:sdkName] || (resumeDictionary == nil && hasCompletionBlock);
    
    return isValidVersion && isRequestInitiatedBySdk;
}

#pragma mark - Helpers

- (NSDictionary *)verifyResumeStateDictionary:(NSURL *)response error:(NSError *__autoreleasing*)error
{
    if (!response)
    {
        MSIDFillAndLogError(error, MSIDErrorInternal, @"Provided broker response is nil", nil);
        return nil;
    }

    NSDictionary *resumeDictionary = [[NSUserDefaults standardUserDefaults] objectForKey:MSID_BROKER_RESUME_DICTIONARY_KEY];

    if (!resumeDictionary)
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerNoResumeStateFound, @"No broker resume state found in NSUserDefaults", nil);
        return nil;
    }

    NSUUID *correlationId = [[NSUUID alloc] initWithUUIDString:[resumeDictionary objectForKey:@"correlation_id"]];
    NSString *redirectUri = [resumeDictionary objectForKey:@"redirect_uri"];
    
    if ([[resumeDictionary allKeys] containsObject:MSID_NESTED_AUTH_BROKER_REDIRECT_URI]) {
        redirectUri = [resumeDictionary objectForKey:MSID_NESTED_AUTH_BROKER_REDIRECT_URI];
    }

    if (!redirectUri)
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerBadResumeStateFound, @"Resume state is missing the redirect uri!", correlationId);
        return nil;
    }
    
    NSString *brokerNonce = [resumeDictionary objectForKey:@"broker_nonce"];
    if (!brokerNonce)
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerBadResumeStateFound, @"Resume state is missing the broker nonce!", correlationId);
        return nil;
    }

    NSString *keychainGroup = resumeDictionary[@"keychain_group"];

    if (!keychainGroup)
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerBadResumeStateFound, @"Resume state is missing the keychain group!", correlationId);
        return nil;
    }

    // Check to make sure this response is coming from the redirect URI we're expecting.
    if (![[[response absoluteString] lowercaseString] hasPrefix:[redirectUri lowercaseString]])
    {
        MSIDFillAndLogError(error, MSIDErrorBrokerMismatchedResumeState, @"URL not coming from the expected redirect URI!", correlationId);
        return nil;
    }

    return resumeDictionary;
}

- (BOOL)checkBrokerNonce:(NSDictionary *)responseDict
{
    if ([self.brokerNonce isEqualToString:responseDict[@"broker_nonce"]])
    {
        return YES;
    }

    // Historically the nonce was verified only when sourceApplication was nil, on the basis that a
    // non-nil sourceApplication is asserted by the OS and is validated against the broker bundle id
    // before this handler is reached. sourceApplication establishes the origin of a response, not its
    // freshness, so it does not protect against replay of a previously captured response. Enforcement
    // on that path is flighted so that impact on brokers which do not echo the nonce back can be
    // measured before it is turned on.
    if (!self.sourceApplicationAvailable)
    {
        return NO;
    }

    // A response carrying "broker_nonce=" decodes to a present-but-empty string, so presence alone
    // would report such a broker as having echoed a nonce. Treat nil and blank alike.
    NSString *nonceMissing = [NSString msidIsStringNilOrBlank:responseDict[@"broker_nonce"]] ? @"YES" : @"NO";

    if (![[MSIDFlightManager sharedInstance] boolForKey:MSID_FLIGHT_ENFORCE_BROKER_NONCE])
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelWarning, nil, @"Broker nonce mismatch on the sourceApplication code path, allowed because enforcement is disabled. Nonce missing from response: %@", nonceMissing);
        return YES;
    }

    MSID_LOG_WITH_CTX(MSIDLogLevelError, nil, @"Broker nonce mismatch on the sourceApplication code path, rejecting response. Nonce missing from response: %@", nonceMissing);
    return NO;
}

#pragma mark - Abstract

- (MSIDBrokerResponse *)brokerResponseFromEncryptedQueryParams:(__unused NSDictionary *)encryptedParams
                                                     oidcScope:(__unused NSString *)oidcScope
                                                 correlationId:(__unused NSUUID *)correlationID
                                                    authScheme:(__unused MSIDAuthenticationScheme *)authScheme
                                                   redirectUri:(__unused NSString *)redirectUri
                                                         error:(__unused NSError *__autoreleasing*)error
{
    NSAssert(NO, @"Abstract method, implemented in subclasses");
    return nil;
}

- (NSData *)brokerKeyWithKeychainGroup:(NSString *)keychainGroup error:(NSError *__autoreleasing*)error
{
    MSIDBrokerKeyProvider *brokerKeyProvider = [[MSIDBrokerKeyProvider alloc] initWithGroup:keychainGroup];
    return [brokerKeyProvider brokerKeyWithError:error];
}

- (id<MSIDCacheAccessor>)cacheAccessorWithKeychainGroup:(__unused NSString *)keychainGroup
                                                  error:(__unused NSError *__autoreleasing*)error
{
    NSAssert(NO, @"Abstract method, implemented in subclasses");
    return nil;
}

- (MSIDAccountMetadataCacheAccessor *)accountMetadataCacheWithKeychainGroup:(__unused NSString *)keychainGroup
                                                                      error:(__unused NSError *__autoreleasing*)error
{
    NSAssert(NO, @"Abstract method, implemented in subclasses");
    return nil;
}

- (BOOL)canHandleBrokerResponse:(__unused NSURL *)response
             hasCompletionBlock:(__unused BOOL)hasCompletionBlock
{
    return YES;
}

@end
