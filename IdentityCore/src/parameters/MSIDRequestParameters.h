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
#import "MSIDRequestContext.h"
#import "MSIDCacheAccessor.h"
#import "MSIDConstants.h"

@class MSIDAuthority;
@class MSIDAccountIdentifier;
@class MSIDOauth2Factory;
@class MSIDTokenResponseValidator;
@class MSIDConfiguration;
@class MSIDClaimsRequest;
@class MSIDAuthenticationScheme;
#if !EXCLUDE_FROM_MSALCPP
@class MSIDCurrentRequestTelemetry;
#endif
@class MSIDExternalSSOContext;

@interface MSIDRequestParameters : NSObject <NSCopying, MSIDRequestContext>

@property (nonatomic) MSIDAuthority *authority;
@property (nonatomic) MSIDAuthenticationScheme *authScheme;
/*
 Authority provided by the developer. It could be different from the `authority` property.
 */
@property (nonatomic) MSIDAuthority *providedAuthority;
@property (nonatomic) MSIDAuthority *cloudAuthority;
@property (nonatomic) NSString *redirectUri;
@property (nonatomic) NSString *webPageUri;
@property (nonatomic) NSString *clientId;
/// Broker sets the validated caller ID, or an empty string if unavailable. Native clients leave this nil.
@property (nonatomic, copy) NSString *brokerEnrollmentClientId;
@property (nonatomic) NSString *target;
@property (nonatomic) NSString *oidcScope;
@property (nonatomic) MSIDAccountIdentifier *accountIdentifier;
@property (nonatomic) BOOL validateAuthority;
@property (nonatomic) BOOL ignoreScopeValidation;
/*
 forceUI is used in broker to skip cache.
 */
@property (nonatomic) BOOL forceUI;
@property (nonatomic) NSString *nonce;
@property (nonatomic) NSString *clientSku;
@property (nonatomic) BOOL skipValidateResultAccount;
@property (nonatomic) BOOL forceRefresh;
// If YES — redirect URI validation is bypassed.
// This flag may be set by either the MSAL app or the broker process.
// - When set by the MSAL app: brokered flows are disabled, and MSAL falls back to local auth flows.
@property (nonatomic) BOOL bypassRedirectURIValidation;

@property (nonatomic) BOOL showHeadsUp;

// Telemetry metadata
@property (nonatomic) NSString *platformSequence;

// Additional body parameters that will be appended to all token requests
@property (nonatomic) NSDictionary *extraTokenRequestParameters;
// Additional URL query parameters that will be added to both token and authorize requests
@property (nonatomic) NSDictionary *extraURLQueryParameters;
// Currently used only in broker to enable/disable EQP filtering.
@property (nonatomic) BOOL allowAnyExtraURLQueryParameters;
@property (nonatomic) NSUInteger tokenExpirationBuffer;
@property (nonatomic) BOOL extendedLifetimeEnabled;
@property (nonatomic) BOOL instanceAware;
@property (nonatomic) BOOL allowUsingLocalCachedRtWhenSsoExtFailed;
@property (nonatomic) BOOL clientBrokerKeyCapabilityNotSupported;
@property (nonatomic) NSString *intuneApplicationIdentifier;
@property (nonatomic) MSIDRequestType requestType;
#if !EXCLUDE_FROM_MSALCPP
@property (nonatomic) MSIDCurrentRequestTelemetry *currentRequestTelemetry;
#endif

#pragma mark Nested auth protocol properties
@property (nonatomic) NSString *nestedAuthBrokerClientId;
@property (nonatomic) NSString *nestedAuthBrokerRedirectUri;

#pragma mark MSIDRequestContext properties
@property (nonatomic) NSUUID *correlationId;
@property (nonatomic) NSString *logComponent;
@property (nonatomic) NSString *telemetryRequestId;
@property (nonatomic) NSDictionary *appRequestMetadata;
@property (nonatomic) NSString *telemetryApiId;

#pragma mark Conditional access
@property (nonatomic) MSIDClaimsRequest *claimsRequest;
/** Snapshot captured when claims are assigned; never derived from returned tokens. */
@property (nonatomic, copy, readonly) NSSet<NSString *> *ageAssuranceTargetIdentifiers;
@property (nonatomic) NSArray *clientCapabilities;

#pragma mark Configuration
// TODO: today we have both configuration and request params
// In future we should think about either combining them or reconsiling configuration pieces in configuration to stop duplicating
// This will be done separately
@property (nonatomic) MSIDConfiguration *msidConfiguration;

#pragma mark - Cache
@property (nonatomic) NSString *keychainAccessGroup;

#pragma mark - SSO context
@property (nonatomic) MSIDExternalSSOContext *ssoContext;

#pragma mark - Xpc Mode
@property (nonatomic) MSIDXpcMode xpcMode;

#pragma mark - monitor gcd thread starvation
@property (nonatomic) BOOL allowThreadStarvationMonitoring;

#pragma mark - skip cache SsoExtension response in CommonCore code logic. Default is No - not skip
@property (nonatomic) BOOL skipTokenCacheFromSsoExtensionResponse;

- (NSURL *)tokenEndpoint;

// property that indicates if calling app requested broker for a Bound App Refresh token
@property (nonatomic) BOOL isBoundAppRefreshTokenRequested;

#pragma mark Methods
- (void)setCloudAuthorityWithCloudHostName:(NSString *)cloudHostName;
- (NSString *)allTokenRequestScopes;

- (BOOL)validateParametersWithError:(NSError *__autoreleasing*)error;

- (void)updateAppRequestMetadata:(NSString *)homeAccountId;

- (BOOL)isNestedAuthProtocol;

- (void)reverseNestedAuthParametersIfNeeded;

#pragma mark - Init
- (instancetype)initWithAuthority:(MSIDAuthority *)authority
                       authScheme:(MSIDAuthenticationScheme *)authScheme
                      redirectUri:(NSString *)redirectUri
                         clientId:(NSString *)clientId
                           scopes:(NSOrderedSet<NSString *> *)scopes
                       oidcScopes:(NSOrderedSet<NSString *> *)oidScopes
                    correlationId:(NSUUID *)correlationId
                   telemetryApiId:(NSString *)telemetryApiId
              intuneAppIdentifier:(NSString *)intuneApplicationIdentifier
                      requestType:(MSIDRequestType)requestType
                            error:(NSError *__autoreleasing*)error;

- (BOOL)validateAgeAssuranceIdToken:(NSString *)idToken error:(NSError *__autoreleasing *)error;

@end
