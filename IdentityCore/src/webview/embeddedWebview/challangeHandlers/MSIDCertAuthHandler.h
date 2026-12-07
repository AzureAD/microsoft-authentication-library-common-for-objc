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

#ifndef MSIDCertAuthHandler_h
#define MSIDCertAuthHandler_h

#import <Foundation/Foundation.h>
#import "MSIDChallengeHandling.h"

NS_ASSUME_NONNULL_BEGIN

@interface MSIDCertAuthHandler : NSObject<MSIDChallengeHandling>

@end

#if TARGET_OS_OSX
@interface MSIDCertAuthDiagnostics : NSObject

+ (BOOL)isEnabled;
+ (nullable NSString *)sha256HashForData:(nullable NSData *)data;
+ (NSArray<NSString *> *)hashesForDistinguishedNames:(nullable NSArray<NSData *> *)names;
+ (BOOL)matchesAcceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames identityDistinguishedNames:(NSArray<NSData *> *)identityNames;
+ (NSDictionary<NSString *, NSString *> *)distinguishedNameMatchSummaryWithAcceptableNames:(NSArray<NSData *> *)acceptableNames
                                                                  rawIdentityNames:(NSArray<NSData *> *)rawIdentityNames
                                                           normalizedIdentityNames:(NSArray<NSData *> *)normalizedIdentityNames;
+ (NSDictionary *)productionIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers;
+ (NSDictionary *)diagnosticIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers validityFilter:(BOOL)validityFilter;
+ (NSString *)stageSummaryForStage:(NSString *)stage status:(int32_t)status identityCount:(NSUInteger)identityCount pivCount:(NSUInteger)pivCount;
+ (NSString *)productionQuerySummaryForStatus:(int32_t)status
+                                 resultCount:(NSUInteger)resultCount
+                                    pivCount:(NSUInteger)pivCount
+                        candidateFingerprints:(NSArray<NSString *> *)candidateFingerprints
+                    candidateTokenIDHashes:(NSArray<NSString *> *)candidateTokenIDHashes;
+ (NSString *)stageClassificationForUnfilteredStatus:(int32_t)unfilteredStatus unfilteredPIVCount:(NSUInteger)unfilteredPIVCount currentValidStatus:(int32_t)currentValidStatus currentValidPIVCount:(NSUInteger)currentValidPIVCount issuerFilterStatus:(int32_t)issuerFilterStatus issuerFilteredPIVCount:(NSUInteger)issuerFilteredPIVCount;
+ (NSString *)pickerOutcomeSummaryForFilteredResultCount:(NSUInteger)filteredResultCount pivCount:(NSUInteger)pivCount passedFingerprints:(NSArray<NSString *> *)fingerprints passedTokenIDHashes:(NSArray<NSString *> *)tokenHashes outcome:(NSString *)outcome selectedFingerprint:(nullable NSString *)selectedFingerprint;
+ (NSString *)preferredIdentityDecisionSummaryWithPersistenceEnabled:(BOOL)persistenceEnabled
+                                                   exactHostResult:(NSString *)exactHostResult
+                                                  fallbackAttempted:(BOOL)fallbackAttempted
+                                                     fallbackResult:(NSString *)fallbackResult
+                                                fallbackBlockReason:(NSString *)fallbackBlockReason
+                                                     validityResult:(NSString *)validityResult
+                                                    fingerprintHash:(nullable NSString *)fingerprintHash
+                                                   preferredUsed:(BOOL)preferredUsed;

@end
#endif

NS_ASSUME_NONNULL_END

#endif /* MSIDCertAuthHandler_h */
