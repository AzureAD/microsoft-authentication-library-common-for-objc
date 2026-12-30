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


#import "MSIDBrokerNativeAppOperationResponse.h"

@class MSIDBrokerOperationBrowserNativeMessageMATSReport;
@class MSIDBrokerOperationTokenResponse;
@class MSIDTokenResult;
@class MSIDBrowserNativeMessageGetTokenRequest;

NS_ASSUME_NONNULL_BEGIN

@interface MSIDBrowserNativeMessageGetTokenResponse : MSIDBrokerNativeAppOperationResponse

- (instancetype)initWithDeviceInfo:(nullable MSIDDeviceInfo *)deviceInfo NS_UNAVAILABLE;

/// Compatibility initializer for callers that still shape the response from the broker operation response.
- (instancetype _Nullable)initWithTokenResponse:(nonnull MSIDBrokerOperationTokenResponse *)tokenResponse NS_DESIGNATED_INITIALIZER;

/// Shapes a browser-native-message GetToken response from the canonical token result. Works for both
/// a freshly redeemed result (its `tokenResponse` is present, so base fields come from the server
/// response) and an access-token cache hit (no `tokenResponse`, base fields derived from
/// `accessToken`). Returns nil when the result has neither an access token nor a token response.
/// Also carries the browser-native-message `state` echo and the fallback account UPN so a caller does
/// not have to set those properties individually after construction. Keeps response parsing/shaping
/// owned by this response class, depending on a single response type (`MSIDTokenResult`).
/// DPoP retains its actual token type and raw access token, including when sanitization is enabled.
/// Native callers validate binding against their trusted request before constructing this response;
/// an optional response confirmation is not an independent issuer-binding certificate.
- (instancetype _Nullable)initWithTokenResult:(nonnull MSIDTokenResult *)result
                                        state:(nullable NSString *)state
                    fallbackRequestAccountUpn:(nullable NSString *)fallbackRequestAccountUpn NS_DESIGNATED_INITIALIZER;

/// Uses the parsed request's saved caller-key selection and actual typed access token to report L1.
/// Canonical properties contain token_type=DPoP and binding_attested="False" only when requested.
- (instancetype _Nullable)initWithTokenResult:(nonnull MSIDTokenResult *)result
                                      request:(nonnull MSIDBrowserNativeMessageGetTokenRequest *)request
                    fallbackRequestAccountUpn:(nullable NSString *)fallbackRequestAccountUpn
                                        error:(NSError * _Nullable __autoreleasing * _Nullable)error;

/// Requires the trusted inner operation's actual token type and key association in tokenResponse.requestConf.
/// A request confirmation or diagnostic key ID cannot supply missing returned-key evidence.
/// Unlike the typed-token initializer, an operation-only L1 result must carry that actual returned key.
/// Copies request state and account UPN fallback; rejects an absent or non-JSON response payload before success.
- (instancetype _Nullable)initWithTokenResponse:(nonnull MSIDBrokerOperationTokenResponse *)tokenResponse
                                        request:(nonnull MSIDBrowserNativeMessageGetTokenRequest *)request
                                          error:(NSError * _Nullable __autoreleasing * _Nullable)error;

@property (nonatomic, nullable) NSString *state;
@property (nonatomic, nullable) NSString *requestAccountUpn;
@property (nonatomic, nullable) MSIDBrokerOperationBrowserNativeMessageMATSReport *matsReport;


@end

NS_ASSUME_NONNULL_END
