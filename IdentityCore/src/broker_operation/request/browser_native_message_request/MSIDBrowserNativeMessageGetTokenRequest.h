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


#import "MSIDBrowserNativeMessageRequest.h"
#import "MSIDConstants.h"

@class MSIDAADAuthority;
@class MSIDAccountIdentifier;
@class MSIDAuthenticationScheme;
@class MSIDClaimsRequest;

NS_ASSUME_NONNULL_BEGIN

@interface MSIDBrowserNativeMessageGetTokenRequest : MSIDBrowserNativeMessageRequest

/// uid.utid
@property (nonatomic, nullable) MSIDAccountIdentifier *accountId;

/// Identifies an application that requests a token.
@property (nonatomic) NSString *clientId;

///If it is passed, broker will respect authority, otherwise broker will use default authority.
@property (nonatomic, nullable) MSIDAADAuthority *authority;

/// List of scopes.
@property (nonatomic) NSString *scopes;

/// The redirect uri.
@property (nonatomic) NSString *redirectUri;

/// Indicates the type of user interaction that is required. Valid values are login, none, consent, and select_account.
@property (nonatomic) MSIDPromptType prompt;

/// When this flag is true, broker must take "sender" property and do the authority validation. If it is valid, this call comes from ESTS.
@property (nonatomic) BOOL isSts;

/// Nonce to be embedded in idToken to prevent replay attacks.
@property (nonatomic, nullable) NSString *nonce;

/// OAuth protocol "state" param. It will be returned without changes in the response.
@property (nonatomic, nullable) NSString *state;

/// Upn of the user.
@property (nonatomic, nullable) NSString *loginHint;

/// Clients that support multiple national clouds should set it to true.
@property (nonatomic) BOOL instanceAware;

/// All parameters in this dictionary will be passed on the server-side against both token and authorization endpoints.
@property (nonatomic, nullable) NSDictionary *extraParameters;

/// Contains info about componenets involved into the flow. Used for telemetry.
@property (nonatomic) NSString *platformSequence;

/// When this flag is 'false', ui is not allowed. If we cannot acquire tokens silently, UI_NOT_ALLOWED status should be returned to the browser. This param is optional and by defrault it is 'true'.
@property (nonatomic) BOOL canShowUI;

/// Authentication scheme to be used for the token request.
/// DPoP accepts tokenType and reqCnf in the request or extraParameters; duplicates must agree.
/// dpop+proof requires preferBinding=attested and a valid caller confirmation to select L1.
/// Requests requiring a broker key or broker-generated proof are unsupported.
/// Admission requires enable_browser_dpop and an enabled browser PoP path. Native receiver trust checks still apply.
@property (nonatomic) MSIDAuthenticationScheme *authScheme;

/// Validated caller-key selection, retained independently of mutable acquisition parameters.
@property (nonatomic, readonly, nullable) MSIDAuthenticationScheme *dpopL1AuthScheme;

/// The validated attested preference permits this receiver's caller-key L1 selection, not an attestation claim.
@property (nonatomic, readonly) BOOL prefersAttestedDPoPBinding;

/// Optional claims to be included in the token request.
@property (nonatomic, nullable) MSIDClaimsRequest *claimsRequest;

@end

NS_ASSUME_NONNULL_END
