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
#import "MSIDLogger.h"

NS_ASSUME_NONNULL_BEGIN

@interface MSIDCertAuthHandler : NSObject<MSIDChallengeHandling>

@end

#if TARGET_OS_OSX
#define MSID_CBA_DIAGNOSTIC_LOG(correlationId, ...) \
    [MSIDCertAuthDiagnostics logWithCorrelationId:correlationId format:__VA_ARGS__]

@interface MSIDCertAuthDiagnostics : NSObject

+ (BOOL)isEnabled;
+ (MSIDLogLevel)logLevel;
+ (void)setLogLevel:(MSIDLogLevel)logLevel;
+ (void)logWithCorrelationId:(nullable NSUUID *)correlationId
                      format:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3);
+ (nullable NSString *)sha256HashForData:(nullable NSData *)data;
+ (NSArray<NSString *> *)hashesForDistinguishedNames:(nullable NSArray<NSData *> *)names;
+ (BOOL)matchesAcceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames identityDistinguishedNames:(NSArray<NSData *> *)identityNames;
+ (NSDictionary<NSString *, NSString *> *)distinguishedNameMatchSummaryWithAcceptableNames:(NSArray<NSData *> *)acceptableNames
                                                                 directIssuerNames:(NSArray<NSData *> *)directIssuerNames
                                                                      chainNames:(NSArray<NSData *> *)chainNames;
+ (nullable NSString *)readableDistinguishedNameForDER:(nullable NSData *)data;
+ (NSArray<NSString *> *)acceptableDistinguishedNameLogs:(nullable NSArray<NSData *> *)names;
+ (NSDictionary *)productionIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers;
+ (NSDictionary *)diagnosticIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers validityFilter:(BOOL)validityFilter;
+ (NSDictionary *)tokenIdentityQueryForClass:(CFStringRef)itemClass;
+ (NSArray<NSString *> *)queryKeyNamesForQuery:(NSDictionary *)query;
+ (NSString *)stageSummaryForStage:(NSString *)stage status:(int32_t)status identityCount:(NSUInteger)identityCount pivCount:(NSUInteger)pivCount;
+ (NSString *)productionQuerySummaryForStatus:(int32_t)status
                                 resultCount:(NSUInteger)resultCount
                                    pivCount:(NSUInteger)pivCount
                        candidateFingerprints:(NSArray<NSString *> *)candidateFingerprints
                    candidateTokenIDHashes:(NSArray<NSString *> *)candidateTokenIDHashes
                                  queryKeys:(NSArray<NSString *> *)queryKeys
                                 issuerCount:(NSUInteger)issuerCount;
+ (NSString *)stageClassificationForUnfilteredStatus:(int32_t)unfilteredStatus unfilteredPIVCount:(NSUInteger)unfilteredPIVCount currentValidStatus:(int32_t)currentValidStatus currentValidPIVCount:(NSUInteger)currentValidPIVCount issuerFilterStatus:(int32_t)issuerFilterStatus issuerFilteredPIVCount:(NSUInteger)issuerFilteredPIVCount;
+ (NSString *)stageClassificationForTokenGroupStatus:(int32_t)tokenGroupStatus
                                  tokenGroupPIVCount:(NSUInteger)tokenGroupPIVCount
                                     tokenCertStatus:(int32_t)tokenCertStatus
                                      tokenCertPIVCount:(NSUInteger)tokenCertPIVCount
                                   unfilteredStatus:(int32_t)unfilteredStatus
                                unfilteredPIVCount:(NSUInteger)unfilteredPIVCount
                                 currentValidStatus:(int32_t)currentValidStatus
                              currentValidPIVCount:(NSUInteger)currentValidPIVCount
                                 issuerFilterStatus:(int32_t)issuerFilterStatus
                            issuerFilteredPIVCount:(NSUInteger)issuerFilteredPIVCount;
+ (NSString *)pickerOutcomeSummaryForFilteredResultCount:(NSUInteger)filteredResultCount pivCount:(NSUInteger)pivCount passedFingerprints:(NSArray<NSString *> *)fingerprints passedTokenIDHashes:(NSArray<NSString *> *)tokenHashes outcome:(NSString *)outcome selectedFingerprint:(nullable NSString *)selectedFingerprint;
+ (NSString *)preferredIdentityDecisionSummaryWithPersistenceEnabled:(BOOL)persistenceEnabled
                                                   exactHostResult:(NSString *)exactHostResult
                                                  fallbackAttempted:(BOOL)fallbackAttempted
                                                     fallbackResult:(NSString *)fallbackResult
                                                fallbackBlockReason:(NSString *)fallbackBlockReason
                                                     validityResult:(NSString *)validityResult
                                                    fingerprintHash:(nullable NSString *)fingerprintHash
                                                   preferredUsed:(BOOL)preferredUsed;
+ (NSString *)challengeSummaryForValues:(NSDictionary<NSString *, id> *)values;

+ (void)recordChallengeForCorrelationId:(nullable NSUUID *)correlationId path:(NSString *)path;
+ (void)recordPreferredIdentityForCorrelationId:(nullable NSUUID *)correlationId
                                        used:(BOOL)used;
+ (void)recordProductionQueryForCorrelationId:(nullable NSUUID *)correlationId
                                       status:(OSStatus)status
                                  resultCount:(NSUInteger)resultCount
                                      pivCount:(NSUInteger)pivCount;
+ (void)recordPickerShownForCorrelationId:(nullable NSUUID *)correlationId
                                    shown:(BOOL)shown;
+ (void)recordOutcomeForCorrelationId:(nullable NSUUID *)correlationId
                              outcome:(NSString *)outcome;

// Challenge-key variants. Async callbacks capture the key of the challenge they belong to
// (currentChallengeKeyForCorrelationId: while that challenge is being handled) so a late
// callback can't write into a newer challenge for the same correlation id. A nil key falls
// back to the current challenge.
+ (nullable NSString *)currentChallengeKeyForCorrelationId:(nullable NSUUID *)correlationId;
+ (void)recordProductionQueryForChallengeKey:(nullable NSString *)challengeKey
                               correlationId:(nullable NSUUID *)correlationId
                                      status:(OSStatus)status
                                 resultCount:(NSUInteger)resultCount
                                    pivCount:(NSUInteger)pivCount;
+ (void)recordPickerShownForChallengeKey:(nullable NSString *)challengeKey
                           correlationId:(nullable NSUUID *)correlationId
                                   shown:(BOOL)shown;
+ (void)recordOutcomeForChallengeKey:(nullable NSString *)challengeKey
                       correlationId:(nullable NSUUID *)correlationId
                             outcome:(NSString *)outcome;

@end
#endif

NS_ASSUME_NONNULL_END

#endif /* MSIDCertAuthHandler_h */
