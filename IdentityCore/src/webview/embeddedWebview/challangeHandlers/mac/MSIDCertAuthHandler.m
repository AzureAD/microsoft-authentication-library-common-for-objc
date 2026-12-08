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

#import <CryptoTokenKit/TKTokenWatcher.h>
#import <dlfcn.h>
#import <Security/SecTask.h>
#import "MSIDCertAuthHandler.h"
#import "MSIDCertificateChooser.h"
#import "NSDate+MSIDExtensions.h"
#import "MSIDKeychainUtil.h"
#import "MSIDFlightManager.h"
#import "MSIDConstants.h"
#import "MSIDCertAuthIdentityProviding.h"
#import "MSIDDIContainer.h"
#import "NSData+MSIDExtensions.h"
static NSString *const MSIDCBADiagnosticPIVTokenIDPrefix = @"com.apple.pivtoken:";
static NSString *const MSIDCBADiagnosticUnavailable = @"unavailable";
static MSIDLogLevel MSIDCBADiagnosticDefaultLogLevel = MSIDLogLevelWarning;
static dispatch_queue_t MSIDCBADiagnosticStateQueue = nil;
static NSMutableSet<NSString *> *MSIDCBADiagnosticSeenCorrelationIds = nil;
// Per-challenge state, keyed by "<correlation id>#<challenge index>". The inventory is
// deduplicated per correlation id, but every challenge keeps its own state so a retry can
// never overwrite the summary of an earlier challenge.
static NSMutableDictionary<NSString *, NSMutableDictionary *> *MSIDCBADiagnosticChallengeStates = nil;
static NSMutableDictionary<NSString *, NSNumber *> *MSIDCBADiagnosticCurrentChallengeIndexes = nil;
static NSMutableDictionary<NSString *, NSDictionary *> *MSIDCBADiagnosticInventoryValues = nil;

static dispatch_queue_t MSIDGetCBADiagnosticStateQueue(void)
{
    @synchronized(MSIDCertAuthDiagnostics.class)
    {
        if (!MSIDCBADiagnosticStateQueue)
        {
            MSIDCBADiagnosticStateQueue =
                dispatch_queue_create("com.microsoft.identity.msal.cba-diagnostics-state",
                                      DISPATCH_QUEUE_SERIAL);
        }
    }
    return MSIDCBADiagnosticStateQueue;
}

static NSString *MSIDCBACorrelationKey(NSUUID *correlationId)
{
    return correlationId.UUIDString;
}

// The functions below must only be called on MSIDGetCBADiagnosticStateQueue().
static void MSIDCBAEnsureDiagnosticStateContainers(void)
{
    if (!MSIDCBADiagnosticSeenCorrelationIds)
    {
        MSIDCBADiagnosticSeenCorrelationIds = [NSMutableSet new];
    }
    if (!MSIDCBADiagnosticChallengeStates)
    {
        MSIDCBADiagnosticChallengeStates = [NSMutableDictionary new];
    }
    if (!MSIDCBADiagnosticCurrentChallengeIndexes)
    {
        MSIDCBADiagnosticCurrentChallengeIndexes = [NSMutableDictionary new];
    }
    if (!MSIDCBADiagnosticInventoryValues)
    {
        MSIDCBADiagnosticInventoryValues = [NSMutableDictionary new];
    }
}

static NSString *MSIDCBAChallengeStateKey(NSString *correlationKey, NSUInteger challengeIndex)
{
    return [NSString stringWithFormat:@"%@#%lu", correlationKey, (unsigned long)challengeIndex];
}

static NSString *MSIDCBACurrentChallengeStateKey(NSString *correlationKey)
{
    NSUInteger challengeIndex = [MSIDCBADiagnosticCurrentChallengeIndexes[correlationKey] unsignedIntegerValue];
    return challengeIndex > 0 ? MSIDCBAChallengeStateKey(correlationKey, challengeIndex) : nil;
}

typedef CFDataRef (*MSIDCertificateCopySequenceFunction)(SecCertificateRef);
typedef CFIndex (*MSIDTrustCertificateCountFunction)(SecTrustRef);
typedef SecCertificateRef (*MSIDTrustCertificateAtIndexFunction)(SecTrustRef, CFIndex);

static CFDataRef MSIDCopyCertificateSequence(SecCertificateRef certificate, const char *symbolName)
{
    if (!certificate || !symbolName)
    {
        return NULL;
    }

    MSIDCertificateCopySequenceFunction copySequence =
        (MSIDCertificateCopySequenceFunction)dlsym(RTLD_DEFAULT, symbolName);
    return copySequence ? copySequence(certificate) : NULL;
}

static NSArray *MSIDLegacyTrustCertificateChain(SecTrustRef trust)
{
    if (!trust)
    {
        return @[];
    }

    MSIDTrustCertificateCountFunction getCount =
        (MSIDTrustCertificateCountFunction)dlsym(RTLD_DEFAULT, "SecTrustGetCertificateCount");
    MSIDTrustCertificateAtIndexFunction getCertificateAtIndex =
        (MSIDTrustCertificateAtIndexFunction)dlsym(RTLD_DEFAULT, "SecTrustGetCertificateAtIndex");
    if (!getCount || !getCertificateAtIndex)
    {
        return @[];
    }

    CFIndex count = getCount(trust);
    NSMutableArray *certificates = [NSMutableArray arrayWithCapacity:count];
    for (CFIndex index = 0; index < count; index++)
    {
        SecCertificateRef certificate = getCertificateAtIndex(trust, index);
        if (certificate)
        {
            [certificates addObject:(__bridge id)certificate];
        }
    }
    return [certificates copy];
}

static BOOL MSIDReadDERElement(NSData *data,
                               NSUInteger start,
                               uint8_t *tag,
                               NSUInteger *contentOffset,
                               NSUInteger *contentLength,
                               NSUInteger *nextOffset)
{
    const uint8_t *bytes = data.bytes;
    if (start >= data.length)
    {
        return NO;
    }

    uint8_t valueTag = bytes[start++];
    if (start >= data.length)
    {
        return NO;
    }

    uint8_t firstLengthByte = bytes[start++];
    NSUInteger length = 0;
    if ((firstLengthByte & 0x80) == 0)
    {
        length = firstLengthByte;
    }
    else
    {
        NSUInteger lengthByteCount = firstLengthByte & 0x7F;
        if (lengthByteCount == 0 || lengthByteCount > sizeof(NSUInteger) || start + lengthByteCount > data.length)
        {
            return NO;
        }
        for (NSUInteger index = 0; index < lengthByteCount; index++)
        {
            if (length > (NSUIntegerMax >> 8))
            {
                return NO;
            }
            length = (length << 8) | bytes[start++];
        }
    }

    if (length > data.length - start)
    {
        return NO;
    }
    if (tag)
    {
        *tag = valueTag;
    }
    if (contentOffset)
    {
        *contentOffset = start;
    }
    if (contentLength)
    {
        *contentLength = length;
    }
    if (nextOffset)
    {
        *nextOffset = start + length;
    }
    return YES;
}

static void MSIDCollectReadableDERValues(NSData *data,
                                         NSUInteger rangeOffset,
                                         NSUInteger rangeLength,
                                         NSUInteger depth,
                                         NSMutableArray<NSString *> *values)
{
    if (depth > 16)
    {
        return;
    }

    NSUInteger offset = rangeOffset;
    NSUInteger end = rangeOffset + rangeLength;
    while (offset < end)
    {
        uint8_t tag = 0;
        NSUInteger contentOffset = 0;
        NSUInteger contentLength = 0;
        NSUInteger nextOffset = 0;
        if (!MSIDReadDERElement(data, offset, &tag, &contentOffset, &contentLength, &nextOffset)
            || nextOffset > end)
        {
            return;
        }

        if ((tag & 0x20) != 0)
        {
            MSIDCollectReadableDERValues(data, contentOffset, contentLength, depth + 1, values);
        }
        else
        {
            NSData *valueData = [data subdataWithRange:NSMakeRange(contentOffset, contentLength)];
            NSStringEncoding encoding = 0;
            switch (tag)
            {
                case 0x0C:
                    encoding = NSUTF8StringEncoding;
                    break;
                case 0x13:
                case 0x16:
                case 0x1A:
                    encoding = NSASCIIStringEncoding;
                    break;
                case 0x14:
                    encoding = NSISOLatin1StringEncoding;
                    break;
                case 0x1E:
                    encoding = NSUTF16BigEndianStringEncoding;
                    break;
                default:
                    break;
            }
            if (encoding != 0)
            {
                NSString *value = [[NSString alloc] initWithData:valueData encoding:encoding];
                if (value.length > 0)
                {
                    [values addObject:value];
                }
            }
        }
        offset = nextOffset;
    }
}

@interface MSIDCertAuthDiagnostics ()

+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names
                                           correlationId:(NSUUID *)correlationId
                                              completion:(void (^)(BOOL captureStarted))completion;
+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names correlationId:(NSUUID *)correlationId;
+ (BOOL)beginIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId;
+ (nullable NSDictionary *)pickerSummaryForQueryResult:(nullable id)queryResult;
+ (void)logPickerOutcomeForSummary:(NSDictionary *)summary selectedIdentity:(nullable SecIdentityRef)identity challengeKey:(nullable NSString *)challengeKey correlationId:(NSUUID *)correlationId;
+ (void)logProductionQueryForStatus:(OSStatus)status query:(NSDictionary *)query summary:(NSDictionary *)summary challengeKey:(nullable NSString *)challengeKey correlationId:(NSUUID *)correlationId;
+ (void)recordChallengeValues:(NSDictionary *)values forChallengeKey:(nullable NSString *)challengeKey;
+ (void)completeChallengeForChallengeKey:(nullable NSString *)challengeKey correlationId:(nullable NSUUID *)correlationId outcome:(NSString *)outcome;
+ (NSArray *)referencesFromQueryResult:(nullable id)queryResult;
+ (NSArray<NSDictionary *> *)stageEntriesFromQueryResult:(nullable id)queryResult;
+ (NSDictionary *)identityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers validityFilter:(BOOL)validityFilter;
+ (NSDictionary *)stageResultForName:(NSString *)name
                               query:(NSDictionary *)query
                           itemType:(CFTypeID)itemType
                     acceptableNames:(NSArray<NSData *> *)acceptableNames
                       correlationId:(NSUUID *)correlationId;
+ (NSDictionary *)identityHashSummary:(SecIdentityRef)identity;
+ (NSDictionary *)certificateHashSummary:(SecCertificateRef)certificate;
+ (NSDictionary *)certificateDiagnostics:(SecCertificateRef)certificate
                        acceptableNames:(NSArray<NSData *> *)acceptableNames
                            hashSummary:(NSDictionary *)hashSummary;
+ (nullable NSString *)fingerprintForIdentity:(SecIdentityRef)identity;
+ (NSDictionary *)distinguishedNameSequencesForCertificate:(SecCertificateRef)certificate;
+ (nullable NSData *)rawIssuerForCertificate:(SecCertificateRef)certificate;
+ (nullable NSData *)rawSubjectForCertificate:(SecCertificateRef)certificate;
+ (NSDictionary *)distinguishedNameHashSummaryForSequences:(NSDictionary *)sequences;
+ (NSDictionary *)distinguishedNameHashSummaryForCertificate:(SecCertificateRef)certificate;
+ (void)appendDistinguishedNameDiagnosticsForCertificate:(SecCertificateRef)certificate
                                              rawNames:(NSMutableArray<NSData *> *)rawNames
                                            directNames:(NSMutableArray<NSData *> *)directNames
                                              hashSummaries:(NSMutableArray<NSDictionary *> *)hashSummaries;
+ (NSDictionary *)identityDiagnostics:(SecIdentityRef)identity acceptableDistinguishedNames:(NSArray<NSData *> *)names;
+ (NSDictionary *)entitlementSummary;
+ (BOOL)propertyValue:(id)value containsString:(NSString *)expected;
+ (nullable NSString *)extendedKeyUsageSummaryForCertificate:(SecCertificateRef)certificate;
+ (nullable NSString *)keyUsageSummaryForCertificate:(SecCertificateRef)certificate;
+ (NSArray *)certificatesFromTrust:(SecTrustRef)trust useModernAPI:(BOOL)useModernAPI;
+ (NSDictionary *)trustFailureSummaryWithStatus:(OSStatus)status;
+ (BOOL)isCompletedStageStatus:(OSStatus)status;
+ (void)recordChallengeValues:(NSDictionary *)values correlationId:(NSUUID *)correlationId;
+ (void)recordInventoryValues:(NSDictionary *)values correlationId:(NSUUID *)correlationId;
+ (void)completeChallengeWithCorrelationId:(NSUUID *)correlationId outcome:(NSString *)outcome;
+ (void)logSummaryIfReadyForCorrelationId:(NSUUID *)correlationId;
+ (void)logSummaryIfReadyForStateKey:(NSString *)stateKey correlationId:(NSUUID *)correlationId;
+ (nullable NSDictionary *)challengeStateForCorrelationId:(NSUUID *)correlationId challengeIndex:(NSUInteger)challengeIndex;
+ (NSDictionary *)details:(NSDictionary *)details byApplyingStageAttributes:(nullable NSDictionary *)attributes;
+ (void)resetDiagnosticState;
@end
@implementation MSIDCertAuthDiagnostics

+ (BOOL)isEnabled
{
    return YES;
}

+ (MSIDLogLevel)logLevel
{
    @synchronized(MSIDCertAuthDiagnostics.class)
    {
        return MSIDCBADiagnosticDefaultLogLevel;
    }
}

+ (void)setLogLevel:(MSIDLogLevel)logLevel
{
    @synchronized(MSIDCertAuthDiagnostics.class)
    {
        MSIDCBADiagnosticDefaultLogLevel = logLevel;
    }
}

+ (void)logWithCorrelationId:(nullable NSUUID *)correlationId
                      format:(NSString *)format, ...
{
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    MSID_LOG_WITH_CORR([self logLevel], correlationId, @"%@", message);
}

+ (nullable NSString *)sha256HashForData:(nullable NSData *)data
{
    return data ? data.msidSHA256.msidHexString : nil;
}

+ (NSArray<NSString *> *)hashesForDistinguishedNames:(nullable NSArray<NSData *> *)names
{
    NSMutableArray<NSString *> *hashes = [NSMutableArray arrayWithCapacity:names.count];
    for (NSData *name in names ?: @[])
    {
        NSString *hash = [self sha256HashForData:name];
        if (hash)
        {
            [hashes addObject:hash];
        }
    }
    return [hashes copy];
}

+ (nullable NSString *)readableDistinguishedNameForDER:(nullable NSData *)data
{
    if (!data || data.length > 16 * 1024)
    {
        return nil;
    }

    NSMutableArray<NSString *> *values = [NSMutableArray new];
    uint8_t tag = 0;
    NSUInteger contentOffset = 0;
    NSUInteger contentLength = 0;
    NSUInteger nextOffset = 0;
    if (!MSIDReadDERElement(data, 0, &tag, &contentOffset, &contentLength, &nextOffset)
        || nextOffset != data.length
        || (tag & 0x20) == 0)
    {
        return nil;
    }
    MSIDCollectReadableDERValues(data, contentOffset, contentLength, 0, values);
    return values.count > 0 ? [values componentsJoinedByString:@"; "] : nil;
}

+ (NSArray<NSString *> *)acceptableDistinguishedNameLogs:(nullable NSArray<NSData *> *)names
{
    NSMutableArray<NSString *> *logs = [NSMutableArray arrayWithCapacity:names.count];
    for (NSData *name in names ?: @[])
    {
        NSString *readable = [self readableDistinguishedNameForDER:name] ?: MSIDCBADiagnosticUnavailable;
        [logs addObject:[NSString stringWithFormat:@"der_base64=%@ readable=%@",
                         [name base64EncodedStringWithOptions:0], readable]];
    }
    return [logs copy];
}

+ (BOOL)matchesAcceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames
                    identityDistinguishedNames:(NSArray<NSData *> *)identityNames
{
    return [[NSSet setWithArray:acceptableNames] intersectsSet:[NSSet setWithArray:identityNames]];
}

+ (NSDictionary<NSString *, NSString *> *)distinguishedNameMatchSummaryWithAcceptableNames:(NSArray<NSData *> *)acceptableNames
                                                                 directIssuerNames:(NSArray<NSData *> *)directIssuerNames
                                                                      chainNames:(NSArray<NSData *> *)chainNames
{
    NSString *directMatch = @"unavailable";
    NSString *chainMatch = @"unavailable";
    if (acceptableNames.count == 0)
    {
        directMatch = @"not_applicable";
        chainMatch = @"not_applicable";
    }
    else
    {
        if (directIssuerNames.count > 0)
        {
            directMatch = [self matchesAcceptableDistinguishedNames:acceptableNames
                                            identityDistinguishedNames:directIssuerNames] ? @"YES" : @"NO";
        }
        if (chainNames.count > 0)
        {
            chainMatch = [self matchesAcceptableDistinguishedNames:acceptableNames
                                           identityDistinguishedNames:chainNames] ? @"YES" : @"NO";
        }
    }

    return @{@"acceptable_dn_match": directMatch,
             @"acceptable_dn_match_chain": chainMatch};
}

+ (NSDictionary *)identityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers
                         validityFilter:(BOOL)validityFilter
{
    NSMutableDictionary *query =
    [@{(id)kSecClass: (id)kSecClassIdentity,
       (id)kSecReturnRef: @YES,
       (id)kSecMatchLimit: (id)kSecMatchLimitAll} mutableCopy];
    if (validityFilter)
    {
        query[(id)kSecMatchValidOnDate] = (id)kCFNull;
    }
    if (issuers.count > 0)
    {
        query[(id)kSecMatchIssuers] = issuers;
    }
    return [query copy];
}

+ (NSDictionary *)productionIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers
{
    return [self identityQueryWithIssuers:issuers validityFilter:YES];
}

+ (NSDictionary *)diagnosticIdentityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers
                                   validityFilter:(BOOL)validityFilter
{
    return [self identityQueryWithIssuers:issuers validityFilter:validityFilter];
}

+ (NSDictionary *)tokenIdentityQueryForClass:(CFStringRef)itemClass
{
    return @{(id)kSecClass: (__bridge id)itemClass,
             (id)kSecAttrAccessGroup: (id)kSecAttrAccessGroupToken,
             (id)kSecUseDataProtectionKeychain: @YES,
             (id)kSecMatchLimit: (id)kSecMatchLimitAll,
             (id)kSecReturnRef: @YES};
}

+ (NSArray<NSString *> *)queryKeyNamesForQuery:(NSDictionary *)query
{
    NSMutableArray<NSString *> *keyNames = [NSMutableArray arrayWithCapacity:query.count];
    for (id key in query)
    {
        [keyNames addObject:[key description]];
    }
    [keyNames sortUsingSelector:@selector(compare:)];
    return [keyNames copy];
}

+ (NSString *)stageSummaryForStage:(NSString *)stage status:(int32_t)status identityCount:(NSUInteger)identityCount pivCount:(NSUInteger)pivCount
{
    return [NSString stringWithFormat:@"stage=%@ status=%d identity_count=%lu piv_count=%lu",
            stage, (int)status, (unsigned long)identityCount, (unsigned long)pivCount];
}

+ (NSString *)productionQuerySummaryForStatus:(int32_t)status
                                 resultCount:(NSUInteger)resultCount
                                    pivCount:(NSUInteger)pivCount
                        candidateFingerprints:(NSArray<NSString *> *)candidateFingerprints
                    candidateTokenIDHashes:(NSArray<NSString *> *)candidateTokenIDHashes
                                  queryKeys:(NSArray<NSString *> *)queryKeys
                                 issuerCount:(NSUInteger)issuerCount
{
    return [NSString stringWithFormat:@"status=%d result_count=%lu piv_count=%lu query_keys=%@ issuer_count=%lu candidate_fingerprints=%@ candidate_token_id_hashes=%@",
            (int)status, (unsigned long)resultCount, (unsigned long)pivCount,
            queryKeys ?: @[], (unsigned long)issuerCount,
            candidateFingerprints ?: @[], candidateTokenIDHashes ?: @[]];
}

+ (NSString *)stageClassificationForUnfilteredStatus:(int32_t)unfilteredStatus unfilteredPIVCount:(NSUInteger)unfilteredPIVCount
                                 currentValidStatus:(int32_t)currentValidStatus currentValidPIVCount:(NSUInteger)currentValidPIVCount
                                 issuerFilterStatus:(int32_t)issuerFilterStatus issuerFilteredPIVCount:(NSUInteger)issuerFilteredPIVCount
{
    if (![self isCompletedStageStatus:unfilteredStatus])
    {
        return @"unfiltered_query_unavailable";
    }
    if (unfilteredPIVCount == 0)
    {
        return @"piv_absent_unfiltered";
    }
    if (![self isCompletedStageStatus:currentValidStatus])
    {
        return @"current_valid_query_unavailable";
    }
    if (currentValidPIVCount == 0)
    {
        return @"piv_filtered_by_validity";
    }
    if (![self isCompletedStageStatus:issuerFilterStatus])
    {
        return @"issuer_filter_query_unavailable";
    }
    return issuerFilteredPIVCount > 0 ? @"piv_passed_to_picker" : @"piv_filtered_by_issuer";
}

+ (NSString *)stageClassificationForTokenGroupStatus:(int32_t)tokenGroupStatus
                                  tokenGroupPIVCount:(NSUInteger)tokenGroupPIVCount
                                     tokenCertStatus:(int32_t)tokenCertStatus
                                  tokenCertPIVCount:(NSUInteger)tokenCertPIVCount
                                   unfilteredStatus:(int32_t)unfilteredStatus
                                unfilteredPIVCount:(NSUInteger)unfilteredPIVCount
                                 currentValidStatus:(int32_t)currentValidStatus
                              currentValidPIVCount:(NSUInteger)currentValidPIVCount
                                 issuerFilterStatus:(int32_t)issuerFilterStatus
                            issuerFilteredPIVCount:(NSUInteger)issuerFilteredPIVCount
{
    // Classify from the production-style stages first. The token stages only explain
    // why a PIV identity is missing from the unfiltered query, so they must never hide
    // a PIV identity that the production-style query can already see.
    if ([self isCompletedStageStatus:unfilteredStatus] && unfilteredPIVCount > 0)
    {
        return [self stageClassificationForUnfilteredStatus:unfilteredStatus
                                         unfilteredPIVCount:unfilteredPIVCount
                                        currentValidStatus:currentValidStatus
                                     currentValidPIVCount:currentValidPIVCount
                                       issuerFilterStatus:issuerFilterStatus
                               issuerFilteredPIVCount:issuerFilteredPIVCount];
    }
    if (![self isCompletedStageStatus:tokenGroupStatus])
    {
        return @"token_group_query_unavailable";
    }
    if (tokenGroupPIVCount > 0)
    {
        return @"piv_only_via_token_group";
    }
    if (![self isCompletedStageStatus:tokenCertStatus])
    {
        return @"token_certs_query_unavailable";
    }
    if (tokenCertPIVCount > 0)
    {
        return @"cert_without_identity";
    }
    if ([self isCompletedStageStatus:unfilteredStatus])
    {
        return @"no_token_access";
    }
    return [self stageClassificationForUnfilteredStatus:unfilteredStatus
                                       unfilteredPIVCount:unfilteredPIVCount
                                      currentValidStatus:currentValidStatus
                                   currentValidPIVCount:currentValidPIVCount
                                     issuerFilterStatus:issuerFilterStatus
                             issuerFilteredPIVCount:issuerFilteredPIVCount];
}

+ (NSString *)pickerOutcomeSummaryForFilteredResultCount:(NSUInteger)filteredResultCount pivCount:(NSUInteger)pivCount
                                      passedFingerprints:(NSArray<NSString *> *)fingerprints passedTokenIDHashes:(NSArray<NSString *> *)tokenHashes
                                      outcome:(NSString *)outcome selectedFingerprint:(nullable NSString *)selectedFingerprint
{
    return [NSString stringWithFormat:@"filtered_result_count=%lu piv_count=%lu passed_fingerprints=%@ passed_token_id_hashes=%@ outcome=%@ selected_fingerprint=%@",
            (unsigned long)filteredResultCount, (unsigned long)pivCount, fingerprints ?: @[],
            tokenHashes ?: @[], outcome, selectedFingerprint ?: @"none"];
}

+ (NSString *)preferredIdentityDecisionSummaryWithPersistenceEnabled:(BOOL)persistenceEnabled
                                                   exactHostResult:(NSString *)exactHostResult
                                                  fallbackAttempted:(BOOL)fallbackAttempted
                                                     fallbackResult:(NSString *)fallbackResult
                                                fallbackBlockReason:(NSString *)fallbackBlockReason
                                                     validityResult:(NSString *)validityResult
                                                    fingerprintHash:(nullable NSString *)fingerprintHash
                                                   preferredUsed:(BOOL)preferredUsed
{
    return [NSString stringWithFormat:@"persistence_enabled=%@ exact_host_preference=%@ url_fallback_attempted=%@ url_fallback_result=%@ url_fallback_block_reason=%@ validity_result=%@ preferred_fingerprint=%@ preferred_identity_used=%@",
            persistenceEnabled ? @"YES" : @"NO",
            exactHostResult ?: @"unavailable",
            fallbackAttempted ? @"YES" : @"NO",
            fallbackResult ?: @"unavailable",
            fallbackBlockReason ?: @"unavailable",
            validityResult ?: @"unavailable",
            fingerprintHash ?: MSIDCBADiagnosticUnavailable,
            preferredUsed ? @"YES" : @"NO"];
}

+ (NSString *)challengeSummaryForValues:(NSDictionary<NSString *, id> *)values
{
    return [NSString stringWithFormat:@"CBA summary path=%@ smartcard_ent=%@ sandboxed=%@ prod_status=%@ prod_count=%@ prod_piv=%@ token_group_piv=%@ token_certs_piv=%@ unfiltered_piv=%@ valid_piv=%@ issuer_piv=%@ classification=%@ preferred_used=%@ picker_shown=%@ outcome=%@ challenge_index=%@ correlation_id=%@",
            values[@"path"] ?: @"unknown",
            values[@"smartcard_ent"] ?: MSIDCBADiagnosticUnavailable,
            values[@"sandboxed"] ?: MSIDCBADiagnosticUnavailable,
            values[@"prod_status"] ?: @"not_run",
            values[@"prod_count"] ?: @0,
            values[@"prod_piv"] ?: @0,
            values[@"token_group_piv"] ?: @0,
            values[@"token_certs_piv"] ?: @0,
            values[@"unfiltered_piv"] ?: @0,
            values[@"valid_piv"] ?: @0,
            values[@"issuer_piv"] ?: @0,
            values[@"classification"] ?: MSIDCBADiagnosticUnavailable,
            values[@"preferred_used"] ?: @"NO",
            values[@"picker_shown"] ?: @"NO",
            values[@"outcome"] ?: @"pending",
            values[@"challenge_index"] ?: @1,
            values[@"correlation_id"] ?: MSIDCBADiagnosticUnavailable];
}

+ (BOOL)beginIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId
{
    NSString *correlationKey = MSIDCBACorrelationKey(correlationId);
    if (correlationKey.length == 0)
    {
        return YES;
    }

    __block BOOL shouldCapture = NO;
    __block NSString *supersededStateKey = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        MSIDCBAEnsureDiagnosticStateContainers();

        NSUInteger previousIndex = [MSIDCBADiagnosticCurrentChallengeIndexes[correlationKey] unsignedIntegerValue];
        if (previousIndex > 0)
        {
            // A previous challenge that never reached an outcome is closed here, so it still
            // gets its own summary instead of being merged into this one.
            NSString *previousStateKey = MSIDCBAChallengeStateKey(correlationKey, previousIndex);
            NSMutableDictionary *previousState = MSIDCBADiagnosticChallengeStates[previousStateKey];
            if (previousState && ![previousState[@"terminal_complete"] boolValue])
            {
                previousState[@"outcome"] = @"superseded_by_next_challenge";
                previousState[@"terminal_complete"] = @YES;
                supersededStateKey = previousStateKey;
            }
        }

        NSUInteger challengeIndex = previousIndex + 1;
        NSMutableDictionary *state =
            [@{@"correlation_id": correlationKey,
               @"path": @"embedded",
               @"smartcard_ent": MSIDCBADiagnosticUnavailable,
               @"sandboxed": MSIDCBADiagnosticUnavailable,
               @"prod_status": @"not_run",
               @"prod_count": @0,
               @"prod_piv": @0,
               @"token_group_piv": @0,
               @"token_certs_piv": @0,
               @"unfiltered_piv": @0,
               @"valid_piv": @0,
               @"issuer_piv": @0,
               @"classification": MSIDCBADiagnosticUnavailable,
               @"preferred_used": @"NO",
               @"picker_shown": @"NO",
               @"outcome": @"pending",
               @"challenge_index": @(challengeIndex),
               @"inventory_complete": @NO,
               @"terminal_complete": @NO,
               @"summary_logged": @NO} mutableCopy];
        NSDictionary *inventoryValues = MSIDCBADiagnosticInventoryValues[correlationKey];
        if (inventoryValues)
        {
            // Reuse the inventory already captured for this request.
            [state addEntriesFromDictionary:inventoryValues];
        }
        MSIDCBADiagnosticChallengeStates[MSIDCBAChallengeStateKey(correlationKey, challengeIndex)] = state;
        MSIDCBADiagnosticCurrentChallengeIndexes[correlationKey] = @(challengeIndex);

        if (![MSIDCBADiagnosticSeenCorrelationIds containsObject:correlationKey])
        {
            [MSIDCBADiagnosticSeenCorrelationIds addObject:correlationKey];
            shouldCapture = YES;
        }
    });

    if (supersededStateKey)
    {
        [self logSummaryIfReadyForStateKey:supersededStateKey correlationId:correlationId];
    }
    return shouldCapture;
}

+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names
                                           correlationId:(NSUUID *)correlationId
                                              completion:(void (^)(BOOL captureStarted))completion
{
    if (![self isEnabled])
    {
        if (completion)
        {
            completion(NO);
        }
        return;
    }
    if (![self beginIdentityInventoryCaptureForCorrelationId:correlationId])
    {
        if (completion)
        {
            completion(NO);
        }
        return;
    }

    NSArray<NSData *> *namesCopy = [names copy] ?: @[];
    NSUUID *correlationCopy = [correlationId copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        [self captureIdentityInventoryWithDistinguishedNames:namesCopy correlationId:correlationCopy];
        if (completion)
        {
            completion(YES);
        }
    });
}

+ (NSDictionary *)entitlementSummary
{
    SecTaskRef task = SecTaskCreateFromSelf(NULL);
    if (!task)
    {
        return @{@"smartcard_ent": @"NO", @"sandboxed": @"NO"};
    }

    NSDictionary *entitlements = @{@"smartcard_ent": @"com.apple.security.smartcard",
                                   @"sandboxed": @"com.apple.security.app-sandbox"};
    NSMutableDictionary *summary = [NSMutableDictionary new];
    for (NSString *key in entitlements)
    {
        CFErrorRef error = NULL;
        CFTypeRef value = SecTaskCopyValueForEntitlement(task,
                                                          (__bridge CFStringRef)entitlements[key],
                                                          &error);
        BOOL enabled = value
            && ((value == kCFBooleanTrue)
                || (CFGetTypeID(value) == CFBooleanGetTypeID()
                    && CFBooleanGetValue((CFBooleanRef)value)));
        summary[key] = enabled ? @"YES" : @"NO";
        if (value)
        {
            CFRelease(value);
        }
        if (error)
        {
            CFRelease(error);
        }
    }
    CFRelease(task);
    return [summary copy];
}

+ (BOOL)propertyValue:(id)value containsString:(NSString *)expected
{
    if ([value isKindOfClass:NSString.class])
    {
        return [value isEqualToString:expected]
            || [value rangeOfString:expected].location != NSNotFound;
    }
    if ([value isKindOfClass:NSArray.class] || [value isKindOfClass:NSSet.class])
    {
        for (id child in value)
        {
            if ([self propertyValue:child containsString:expected])
            {
                return YES;
            }
        }
    }
    if ([value isKindOfClass:NSDictionary.class])
    {
        for (id child in ((NSDictionary *)value).allValues)
        {
            if ([self propertyValue:child containsString:expected])
            {
                return YES;
            }
        }
    }
    return NO;
}

+ (nullable NSString *)extendedKeyUsageSummaryForCertificate:(SecCertificateRef)certificate
{
    if (!certificate)
    {
        return nil;
    }
    CFErrorRef error = NULL;
    CFDictionaryRef valuesRef = SecCertificateCopyValues(certificate,
                                                        (__bridge CFArrayRef)@[(id)kSecOIDExtendedKeyUsage],
                                                        &error);
    NSDictionary *values = CFBridgingRelease(valuesRef);
    if (error)
    {
        CFRelease(error);
    }
    NSDictionary *entry = values[(id)kSecOIDExtendedKeyUsage];
    id propertyValue = entry[(id)kSecPropertyKeyValue];
    if (!propertyValue)
    {
        return nil;
    }
    BOOL clientAuth = [self propertyValue:propertyValue containsString:@"1.3.6.1.5.5.7.3.2"];
    BOOL smartCardLogon = [self propertyValue:propertyValue containsString:@"1.3.6.1.4.1.311.20.2.2"];
    return [NSString stringWithFormat:@"client_auth=%@ smart_card_logon=%@",
            clientAuth ? @"YES" : @"NO",
            smartCardLogon ? @"YES" : @"NO"];
}

+ (nullable NSString *)keyUsageSummaryForCertificate:(SecCertificateRef)certificate
{
    if (!certificate)
    {
        return nil;
    }
    CFErrorRef error = NULL;
    CFDictionaryRef valuesRef = SecCertificateCopyValues(certificate,
                                                        (__bridge CFArrayRef)@[(id)kSecOIDKeyUsage],
                                                        &error);
    NSDictionary *values = CFBridgingRelease(valuesRef);
    if (error)
    {
        CFRelease(error);
    }
    NSDictionary *entry = values[(id)kSecOIDKeyUsage];
    NSNumber *usage = entry[(id)kSecPropertyKeyValue];
    if (!entry)
    {
        return @"unrestricted";
    }
    if (![usage isKindOfClass:NSNumber.class])
    {
        return nil;
    }
    BOOL digitalSignature = (usage.unsignedLongLongValue & kSecKeyUsageDigitalSignature) != 0;
    return [NSString stringWithFormat:@"digital_signature=%@ value=%llu",
            digitalSignature ? @"YES" : @"NO",
            usage.unsignedLongLongValue];
}

+ (nullable NSString *)currentChallengeKeyForCorrelationId:(nullable NSUUID *)correlationId
{
    NSString *correlationKey = MSIDCBACorrelationKey(correlationId);
    if (correlationKey.length == 0)
    {
        return nil;
    }

    __block NSString *stateKey = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        stateKey = MSIDCBACurrentChallengeStateKey(correlationKey);
    });
    return stateKey;
}

+ (void)recordChallengeValues:(NSDictionary *)values
               correlationId:(NSUUID *)correlationId
{
    [self recordChallengeValues:values
                forChallengeKey:[self currentChallengeKeyForCorrelationId:correlationId]];
}

+ (void)recordChallengeValues:(NSDictionary *)values
             forChallengeKey:(nullable NSString *)challengeKey
{
    if (challengeKey.length == 0)
    {
        return;
    }
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        NSMutableDictionary *state = MSIDCBADiagnosticChallengeStates[challengeKey];
        // A late write to a challenge that was already summarized can't change its summary.
        if (state && ![state[@"summary_logged"] boolValue])
        {
            [state addEntriesFromDictionary:values];
        }
    });
}

+ (void)recordChallengeForCorrelationId:(nullable NSUUID *)correlationId
                                  path:(NSString *)path
{
    [self recordChallengeValues:@{@"path": path ?: @"unknown"} correlationId:correlationId];
}

+ (void)recordInventoryValues:(NSDictionary *)values
               correlationId:(NSUUID *)correlationId
{
    NSString *correlationKey = MSIDCBACorrelationKey(correlationId);
    if (correlationKey.length == 0)
    {
        return;
    }

    NSMutableDictionary *inventoryValues = [values mutableCopy];
    inventoryValues[@"inventory_complete"] = @YES;
    NSMutableArray<NSString *> *stateKeys = [NSMutableArray new];
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        MSIDCBAEnsureDiagnosticStateContainers();
        MSIDCBADiagnosticInventoryValues[correlationKey] = [inventoryValues copy];

        // The inventory belongs to the whole request: apply it to every challenge of this
        // correlation id that has not been summarized yet.
        NSUInteger currentIndex = [MSIDCBADiagnosticCurrentChallengeIndexes[correlationKey] unsignedIntegerValue];
        for (NSUInteger challengeIndex = 1; challengeIndex <= currentIndex; challengeIndex++)
        {
            NSString *stateKey = MSIDCBAChallengeStateKey(correlationKey, challengeIndex);
            NSMutableDictionary *state = MSIDCBADiagnosticChallengeStates[stateKey];
            if (state && ![state[@"summary_logged"] boolValue])
            {
                [state addEntriesFromDictionary:inventoryValues];
                [stateKeys addObject:stateKey];
            }
        }
    });

    for (NSString *stateKey in stateKeys)
    {
        [self logSummaryIfReadyForStateKey:stateKey correlationId:correlationId];
    }
}

+ (void)recordPreferredIdentityForCorrelationId:(nullable NSUUID *)correlationId
                                          used:(BOOL)used
{
    [self recordChallengeValues:@{@"preferred_used": used ? @"YES" : @"NO"}
                  correlationId:correlationId];
    if (used)
    {
        [self completeChallengeWithCorrelationId:correlationId outcome:@"preferred_identity"];
    }
}

+ (void)recordProductionQueryForCorrelationId:(nullable NSUUID *)correlationId
                                       status:(OSStatus)status
                                  resultCount:(NSUInteger)resultCount
                                     pivCount:(NSUInteger)pivCount
{
    [self recordProductionQueryForChallengeKey:nil
                                 correlationId:correlationId
                                        status:status
                                   resultCount:resultCount
                                      pivCount:pivCount];
}

+ (void)recordProductionQueryForChallengeKey:(nullable NSString *)challengeKey
                               correlationId:(nullable NSUUID *)correlationId
                                      status:(OSStatus)status
                                 resultCount:(NSUInteger)resultCount
                                    pivCount:(NSUInteger)pivCount
{
    NSString *stateKey = challengeKey ?: [self currentChallengeKeyForCorrelationId:correlationId];
    [self recordChallengeValues:@{@"prod_status": @(status),
                                  @"prod_count": @(resultCount),
                                  @"prod_piv": @(pivCount)}
                forChallengeKey:stateKey];
    if (status != errSecSuccess)
    {
        NSString *outcome = status == errSecItemNotFound
            ? @"production_query_not_found" : @"production_query_error";
        [self completeChallengeForChallengeKey:stateKey correlationId:correlationId outcome:outcome];
    }
}

+ (void)recordPickerShownForCorrelationId:(nullable NSUUID *)correlationId
                                    shown:(BOOL)shown
{
    [self recordPickerShownForChallengeKey:nil correlationId:correlationId shown:shown];
}

+ (void)recordPickerShownForChallengeKey:(nullable NSString *)challengeKey
                           correlationId:(nullable NSUUID *)correlationId
                                   shown:(BOOL)shown
{
    NSString *stateKey = challengeKey ?: [self currentChallengeKeyForCorrelationId:correlationId];
    [self recordChallengeValues:@{@"picker_shown": shown ? @"YES" : @"NO"}
                forChallengeKey:stateKey];
}

+ (void)recordOutcomeForCorrelationId:(nullable NSUUID *)correlationId
                              outcome:(NSString *)outcome
{
    [self recordOutcomeForChallengeKey:nil correlationId:correlationId outcome:outcome];
}

+ (void)recordOutcomeForChallengeKey:(nullable NSString *)challengeKey
                       correlationId:(nullable NSUUID *)correlationId
                             outcome:(NSString *)outcome
{
    NSString *stateKey = challengeKey ?: [self currentChallengeKeyForCorrelationId:correlationId];
    [self completeChallengeForChallengeKey:stateKey correlationId:correlationId outcome:outcome];
}

+ (void)completeChallengeWithCorrelationId:(nullable NSUUID *)correlationId
                                  outcome:(NSString *)outcome
{
    [self completeChallengeForChallengeKey:[self currentChallengeKeyForCorrelationId:correlationId]
                             correlationId:correlationId
                                   outcome:outcome];
}

+ (void)completeChallengeForChallengeKey:(nullable NSString *)challengeKey
                           correlationId:(nullable NSUUID *)correlationId
                                 outcome:(NSString *)outcome
{
    if (challengeKey.length == 0)
    {
        return;
    }
    __block BOOL completed = NO;
    __block NSString *lateOutcomeLog = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        NSMutableDictionary *state = MSIDCBADiagnosticChallengeStates[challengeKey];
        if (!state)
        {
            return;
        }
        if (![state[@"terminal_complete"] boolValue])
        {
            state[@"outcome"] = outcome ?: @"unknown";
            state[@"terminal_complete"] = @YES;
            completed = YES;
        }
        else if ([state[@"outcome"] isEqualToString:@"superseded_by_next_challenge"])
        {
            // The real outcome of a superseded challenge arrived after the next challenge
            // began. Keep its summary as is, but don't lose the outcome.
            lateOutcomeLog = [NSString stringWithFormat:@"CBA diagnostics late_outcome challenge_index=%@ outcome=%@",
                              state[@"challenge_index"], outcome ?: @"unknown"];
        }
    });
    if (lateOutcomeLog)
    {
        MSID_CBA_DIAGNOSTIC_LOG(correlationId, @"%@", lateOutcomeLog);
    }
    if (completed)
    {
        [self logSummaryIfReadyForStateKey:challengeKey correlationId:correlationId];
    }
}

+ (void)logSummaryIfReadyForCorrelationId:(nullable NSUUID *)correlationId
{
    NSString *correlationKey = MSIDCBACorrelationKey(correlationId);
    if (correlationKey.length == 0)
    {
        return;
    }

    __block NSString *stateKey = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        stateKey = MSIDCBACurrentChallengeStateKey(correlationKey);
    });
    if (stateKey)
    {
        [self logSummaryIfReadyForStateKey:stateKey correlationId:correlationId];
    }
}

+ (void)logSummaryIfReadyForStateKey:(NSString *)stateKey
                       correlationId:(nullable NSUUID *)correlationId
{
    if (stateKey.length == 0)
    {
        return;
    }

    __block NSString *summary = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        NSMutableDictionary *state = MSIDCBADiagnosticChallengeStates[stateKey];
        if (state
            && [state[@"inventory_complete"] boolValue]
            && [state[@"terminal_complete"] boolValue]
            && ![state[@"summary_logged"] boolValue])
        {
            state[@"summary_logged"] = @YES;
            summary = [self challengeSummaryForValues:[state copy]];
        }
    });
    if (summary)
    {
        MSID_CBA_DIAGNOSTIC_LOG(correlationId, @"%@", summary);
    }
}

+ (nullable NSDictionary *)challengeStateForCorrelationId:(NSUUID *)correlationId
                                           challengeIndex:(NSUInteger)challengeIndex
{
    NSString *correlationKey = MSIDCBACorrelationKey(correlationId);
    if (correlationKey.length == 0 || challengeIndex == 0)
    {
        return nil;
    }

    __block NSDictionary *snapshot = nil;
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        snapshot = [MSIDCBADiagnosticChallengeStates[MSIDCBAChallengeStateKey(correlationKey, challengeIndex)] copy];
    });
    return snapshot;
}

+ (void)resetDiagnosticState
{
    dispatch_sync(MSIDGetCBADiagnosticStateQueue(), ^{
        MSIDCBADiagnosticSeenCorrelationIds = [NSMutableSet new];
        MSIDCBADiagnosticChallengeStates = [NSMutableDictionary new];
        MSIDCBADiagnosticCurrentChallengeIndexes = [NSMutableDictionary new];
        MSIDCBADiagnosticInventoryValues = [NSMutableDictionary new];
    });
}

+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names
                                           correlationId:(NSUUID *)correlationId
{
    TKTokenWatcher *watcher = [TKTokenWatcher new];
    NSArray<NSString *> *tokenIDs = watcher.tokenIDs ?: @[];
    NSMutableArray<NSString *> *tokenHashes = [NSMutableArray arrayWithCapacity:tokenIDs.count];
    NSUInteger pivTokenCount = 0;
    for (NSString *tokenID in tokenIDs)
    {
        pivTokenCount += [tokenID hasPrefix:MSIDCBADiagnosticPIVTokenIDPrefix] ? 1 : 0;
        NSString *hash = [self sha256HashForData:[tokenID dataUsingEncoding:NSUTF8StringEncoding]];
        if (hash)
        {
            [tokenHashes addObject:hash];
        }
    }
    [tokenHashes sortUsingSelector:@selector(compare:)];
    NSDictionary *entitlements = [self entitlementSummary];
    MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                            @"CBA diagnostics entitlement smartcard=%@ sandboxed=%@",
                            entitlements[@"smartcard_ent"], entitlements[@"sandboxed"]);
    MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                            @"CBA diagnostics token_inventory status=0 token_count=%lu piv_token_present=%@ piv_token_count=%lu token_id_hashes=%@",
                            (unsigned long)tokenIDs.count, pivTokenCount > 0 ? @"YES" : @"NO",
                            (unsigned long)pivTokenCount, tokenHashes);
    MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                            @"CBA diagnostics acceptable_dn_hashes=%@ acceptable_dns=%@",
                            [self hashesForDistinguishedNames:names],
                            [self acceptableDistinguishedNameLogs:names]);

    NSDictionary *tokenGroup = [self stageResultForName:@"token_group"
                                                  query:[self tokenIdentityQueryForClass:kSecClassIdentity]
                                               itemType:SecIdentityGetTypeID()
                                        acceptableNames:names
                                          correlationId:correlationId];
    NSDictionary *tokenCerts = [self stageResultForName:@"token_certs"
                                                 query:[self tokenIdentityQueryForClass:kSecClassCertificate]
                                              itemType:SecCertificateGetTypeID()
                                       acceptableNames:names
                                         correlationId:correlationId];
    NSDictionary *unfiltered = [self stageResultForName:@"unfiltered"
                                                  query:[self diagnosticIdentityQueryWithIssuers:nil
                                                                                   validityFilter:NO]
                                               itemType:SecIdentityGetTypeID()
                                        acceptableNames:names
                                          correlationId:correlationId];
    NSDictionary *currentValid = [self stageResultForName:@"current_valid"
                                                    query:[self diagnosticIdentityQueryWithIssuers:nil
                                                                                     validityFilter:YES]
                                                 itemType:SecIdentityGetTypeID()
                                          acceptableNames:names
                                            correlationId:correlationId];
    NSDictionary *issuerFiltered = [self stageResultForName:@"issuer_filtered"
                                                      query:[self diagnosticIdentityQueryWithIssuers:names
                                                                                       validityFilter:YES]
                                                   itemType:SecIdentityGetTypeID()
                                            acceptableNames:names
                                              correlationId:correlationId];
    NSString *classification =
        [self stageClassificationForTokenGroupStatus:[tokenGroup[@"status"] intValue]
                                  tokenGroupPIVCount:[tokenGroup[@"piv_count"] unsignedIntegerValue]
                                     tokenCertStatus:[tokenCerts[@"status"] intValue]
                                  tokenCertPIVCount:[tokenCerts[@"piv_count"] unsignedIntegerValue]
                                   unfilteredStatus:[unfiltered[@"status"] intValue]
                                unfilteredPIVCount:[unfiltered[@"piv_count"] unsignedIntegerValue]
                                 currentValidStatus:[currentValid[@"status"] intValue]
                              currentValidPIVCount:[currentValid[@"piv_count"] unsignedIntegerValue]
                                 issuerFilterStatus:[issuerFiltered[@"status"] intValue]
                            issuerFilteredPIVCount:[issuerFiltered[@"piv_count"] unsignedIntegerValue]];
    MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                            @"CBA diagnostics stage_classification classification=%@",
                            classification);
    [self recordInventoryValues:@{@"smartcard_ent": entitlements[@"smartcard_ent"],
                                  @"sandboxed": entitlements[@"sandboxed"],
                                  @"token_group_piv": tokenGroup[@"piv_count"],
                                  @"token_certs_piv": tokenCerts[@"piv_count"],
                                  @"unfiltered_piv": unfiltered[@"piv_count"],
                                  @"valid_piv": currentValid[@"piv_count"],
                                  @"issuer_piv": issuerFiltered[@"piv_count"],
                                  @"classification": classification}
                  correlationId:correlationId];
}

+ (NSArray *)referencesFromQueryResult:(nullable id)result
{
    if ([result isKindOfClass:NSArray.class])
    {
        return result;
    }
    if (result
        && (CFGetTypeID((__bridge CFTypeRef)result) == SecIdentityGetTypeID()
            || CFGetTypeID((__bridge CFTypeRef)result) == SecCertificateGetTypeID()))
    {
        return @[result];
    }
    return @[];
}

+ (NSArray<NSDictionary *> *)stageEntriesFromQueryResult:(nullable id)result
{
    // With kSecReturnRef + kSecReturnAttributes the result is a dictionary per item
    // (ref under kSecValueRef). Bare refs are wrapped so callers see one shape.
    NSArray *items = [result isKindOfClass:NSArray.class] ? result : (result ? @[result] : @[]);
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray arrayWithCapacity:items.count];
    for (id item in items)
    {
        if ([item isKindOfClass:NSDictionary.class])
        {
            if (((NSDictionary *)item)[(id)kSecValueRef])
            {
                [entries addObject:item];
            }
            continue;
        }
        CFTypeID typeID = CFGetTypeID((__bridge CFTypeRef)item);
        if (typeID == SecIdentityGetTypeID() || typeID == SecCertificateGetTypeID())
        {
            [entries addObject:@{(id)kSecValueRef: item}];
        }
    }
    return [entries copy];
}

+ (NSDictionary *)details:(NSDictionary *)details byApplyingStageAttributes:(nullable NSDictionary *)attributes
{
    // The token ID returned by the stage query itself is authoritative for is_piv; the
    // per-item lookup used to build details can miss token-group items.
    id tokenIDValue = attributes[(id)kSecAttrTokenID];
    if (![tokenIDValue isKindOfClass:NSString.class])
    {
        return details;
    }

    NSString *tokenID = tokenIDValue;
    NSMutableDictionary *mergedDetails = [details mutableCopy] ?: [NSMutableDictionary new];
    mergedDetails[@"token_hash"] = [self sha256HashForData:[tokenID dataUsingEncoding:NSUTF8StringEncoding]]
        ?: MSIDCBADiagnosticUnavailable;
    mergedDetails[@"is_piv"] = @([tokenID hasPrefix:MSIDCBADiagnosticPIVTokenIDPrefix]);
    mergedDetails[@"token_status"] = @"stage_attributes";
    return [mergedDetails copy];
}

+ (NSDictionary *)stageResultForName:(NSString *)name
                                query:(NSDictionary *)query
                             itemType:(CFTypeID)itemType
                      acceptableNames:(NSArray<NSData *> *)acceptableNames
                        correlationId:(NSUUID *)correlationId
{
    // Ask for attributes together with the ref. Token items found through the token access
    // group may not be found again by a second kSecMatchItemList lookup, so the token ID
    // must come from this stage's own result for is_piv to be reliable.
    NSMutableDictionary *stageQuery = [query mutableCopy];
    stageQuery[(id)kSecReturnAttributes] = @YES;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)stageQuery, &result);
    BOOL attributesReturned = YES;
    if (![self isCompletedStageStatus:status])
    {
        // Some keychains may refuse ref + attributes together; retry with the original
        // query so the stage still reports, and fall back to the per-item lookup.
        if (result)
        {
            CFRelease(result);
            result = NULL;
        }
        MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                @"CBA diagnostics stage_attributes_unavailable stage=%@ status=%d",
                                name, (int)status);
        status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        attributesReturned = NO;
    }
    id retainedResult = result ? CFBridgingRelease(result) : nil;
    NSArray *entries = [self stageEntriesFromQueryResult:retainedResult];
    NSUInteger pivCount = 0;
    for (NSDictionary *entry in entries)
    {
        id reference = entry[(id)kSecValueRef];
        if (!reference || CFGetTypeID((__bridge CFTypeRef)reference) != itemType)
        {
            continue;
        }
        NSDictionary *details = itemType == SecIdentityGetTypeID()
            ? [self identityDiagnostics:(__bridge SecIdentityRef)reference
                  acceptableDistinguishedNames:acceptableNames]
            : [self certificateDiagnostics:(__bridge SecCertificateRef)reference
                           acceptableNames:acceptableNames
                               hashSummary:[self certificateHashSummary:(__bridge SecCertificateRef)reference]];
        if (attributesReturned)
        {
            details = [self details:details byApplyingStageAttributes:entry];
        }
        pivCount += [details[@"is_piv"] boolValue] ? 1 : 0;
        MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                @"CBA diagnostics identity_stage stage=%@ fingerprint=%@ token_id_hash=%@ is_piv=%@ token_status=%@ issuer_dn=%@ client_auth_eku=%@ smart_card_logon_eku=%@ key_usage=%@ current_valid=%@ client_auth_trust=%@ trust_error_domain=%@ trust_error_code=%@ network_fetch=%@ chain_count=%lu chain_fingerprints=%@ issuer_dn_hash=%@ acceptable_dn_match=%@ acceptable_dn_match_chain=%@ trust_interpretation=%@",
                                name, details[@"fingerprint"], details[@"token_hash"],
                                [details[@"is_piv"] boolValue] ? @"YES" : @"NO", details[@"token_status"],
                                details[@"issuer_dn"], details[@"client_auth_eku"],
                                details[@"smart_card_logon_eku"], details[@"key_usage"],
                                details[@"current_valid"], details[@"trust_success"],
                                details[@"trust_domain"], details[@"trust_code"],
                                details[@"network_fetch"],
                                (unsigned long)[details[@"chain_count"] unsignedIntegerValue],
                                details[@"chain_fingerprints"], details[@"issuer_dn_hash"],
                                details[@"acceptable_dn_match"], details[@"acceptable_dn_match_chain"],
                                details[@"trust_interpretation"]);
        if (![details[@"trust_success"] isEqualToString:@"YES"])
        {
            MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                    @"CBA diagnostics trust_failure network_fetch=NO trust_status=%@ trust_error_domain=%@ trust_error_code=%@ interpretation=%@",
                                    details[@"trust_success"], details[@"trust_domain"], details[@"trust_code"],
                                    details[@"trust_interpretation"]);
        }
    }
    MSID_CBA_DIAGNOSTIC_LOG(correlationId, @"CBA diagnostics stage_summary %@",
                            [self stageSummaryForStage:name
                                                status:status
                                          identityCount:entries.count
                                              pivCount:pivCount]);
    return @{@"status": @(status), @"result_count": @(entries.count), @"piv_count": @(pivCount)};
}

+ (nullable NSString *)fingerprintForIdentity:(SecIdentityRef)identity
{
    if (!identity)
    {
        return nil;
    }

    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status != errSecSuccess && certificate)
    {
        CFRelease(certificate);
        certificate = NULL;
    }
    NSString *fingerprint = certificate
        ? [self sha256HashForData:CFBridgingRelease(SecCertificateCopyData(certificate))] : nil;
    if (certificate)
    {
        CFRelease(certificate);
    }
    return fingerprint;
}

+ (NSDictionary *)identityHashSummary:(SecIdentityRef)identity
{
    NSDictionary *query = @{(id)kSecClass: (id)kSecClassIdentity,
                            (id)kSecMatchItemList: @[(__bridge id)identity],
                            (id)kSecReturnAttributes: @YES,
                            (id)kSecMatchLimit: (id)kSecMatchLimitOne};
    CFTypeRef result = NULL;
    OSStatus tokenStatus = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id retainedResult = tokenStatus == errSecSuccess && result ? CFBridgingRelease(result) : nil;
    if (tokenStatus != errSecSuccess && result)
    {
        CFRelease(result);
    }
    NSDictionary *attributes = [retainedResult isKindOfClass:NSDictionary.class] ? retainedResult : nil;
    id tokenIDValue = attributes[(id)kSecAttrTokenID];
    NSString *tokenID = [tokenIDValue isKindOfClass:NSString.class] ? tokenIDValue : nil;
    NSString *tokenHash = [self sha256HashForData:[tokenID dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *fingerprint = [self fingerprintForIdentity:identity];
    return @{@"fingerprint": fingerprint ?: MSIDCBADiagnosticUnavailable,
             @"token_hash": tokenHash ?: MSIDCBADiagnosticUnavailable,
             @"is_piv": @([tokenID hasPrefix:MSIDCBADiagnosticPIVTokenIDPrefix]),
             @"token_status": @(tokenStatus)};
}

+ (NSDictionary *)certificateHashSummary:(SecCertificateRef)certificate
{
    if (!certificate)
    {
        return @{@"fingerprint": MSIDCBADiagnosticUnavailable,
                 @"token_hash": MSIDCBADiagnosticUnavailable,
                 @"is_piv": @NO,
                 @"token_status": @(errSecParam)};
    }

    NSDictionary *query = @{(id)kSecClass: (id)kSecClassCertificate,
                            (id)kSecMatchItemList: @[(__bridge id)certificate],
                            (id)kSecReturnAttributes: @YES,
                            (id)kSecMatchLimit: (id)kSecMatchLimitOne};
    CFTypeRef result = NULL;
    OSStatus tokenStatus = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id retainedResult = tokenStatus == errSecSuccess && result ? CFBridgingRelease(result) : nil;
    if (tokenStatus != errSecSuccess && result)
    {
        CFRelease(result);
    }
    NSDictionary *attributes = [retainedResult isKindOfClass:NSDictionary.class] ? retainedResult : nil;
    id tokenIDValue = attributes[(id)kSecAttrTokenID];
    NSString *tokenID = [tokenIDValue isKindOfClass:NSString.class] ? tokenIDValue : nil;
    NSString *tokenHash = [self sha256HashForData:[tokenID dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *fingerprint =
        [self sha256HashForData:CFBridgingRelease(SecCertificateCopyData(certificate))];
    return @{@"fingerprint": fingerprint ?: MSIDCBADiagnosticUnavailable,
             @"token_hash": tokenHash ?: MSIDCBADiagnosticUnavailable,
             @"is_piv": @([tokenID hasPrefix:MSIDCBADiagnosticPIVTokenIDPrefix]),
             @"token_status": @(tokenStatus)};
}

+ (nullable NSData *)rawIssuerForCertificate:(SecCertificateRef)certificate
{
    CFDataRef issuer = MSIDCopyCertificateSequence(certificate, "SecCertificateCopyIssuerSequence");
    return issuer ? CFBridgingRelease(issuer) : nil;
}

+ (nullable NSData *)rawSubjectForCertificate:(SecCertificateRef)certificate
{
    CFDataRef subject = MSIDCopyCertificateSequence(certificate, "SecCertificateCopySubjectSequence");
    return subject ? CFBridgingRelease(subject) : nil;
}

+ (NSDictionary *)distinguishedNameSequencesForCertificate:(SecCertificateRef)certificate
{
    NSMutableDictionary *sequences = [NSMutableDictionary new];
    NSData *rawIssuer = [self rawIssuerForCertificate:certificate];
    if (rawIssuer)
    {
        sequences[@"issuer_raw"] = rawIssuer;
    }
    NSData *rawSubject = [self rawSubjectForCertificate:certificate];
    if (rawSubject)
    {
        sequences[@"subject_raw"] = rawSubject;
    }
    return [sequences copy];
}

+ (NSDictionary *)distinguishedNameHashSummaryForSequences:(NSDictionary *)sequences
{
    return @{@"issuer_raw": [self sha256HashForData:sequences[@"issuer_raw"]] ?: MSIDCBADiagnosticUnavailable};
}

+ (NSDictionary *)distinguishedNameHashSummaryForCertificate:(SecCertificateRef)certificate
{
    return [self distinguishedNameHashSummaryForSequences:
            [self distinguishedNameSequencesForCertificate:certificate]];
}

+ (void)appendDistinguishedNameDiagnosticsForCertificate:(SecCertificateRef)certificate
                                               rawNames:(NSMutableArray<NSData *> *)rawNames
                                            directNames:(NSMutableArray<NSData *> *)directNames
                                              hashSummaries:(NSMutableArray<NSDictionary *> *)hashSummaries
{
    NSDictionary *sequences = [self distinguishedNameSequencesForCertificate:certificate];
    NSData *rawIssuer = sequences[@"issuer_raw"];
    NSData *rawSubject = sequences[@"subject_raw"];
    if (rawIssuer)
    {
        [rawNames addObject:rawIssuer];
        if (directNames.count == 0)
        {
            [directNames addObject:rawIssuer];
        }
    }
    if (rawSubject)
    {
        [rawNames addObject:rawSubject];
    }
    [hashSummaries addObject:[self distinguishedNameHashSummaryForSequences:sequences]];
}

+ (NSDictionary *)identityDiagnostics:(SecIdentityRef)identity
          acceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames
{
    NSDictionary *hashSummary = [self identityHashSummary:identity];
    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status == errSecSuccess && certificate)
    {
        NSDictionary *details = [self certificateDiagnostics:certificate
                                             acceptableNames:acceptableNames
                                                 hashSummary:hashSummary];
        CFRelease(certificate);
        return details;
    }

    NSMutableDictionary *details = [hashSummary mutableCopy];
    details[@"current_valid"] = MSIDCBADiagnosticUnavailable;
    details[@"key_usage"] = MSIDCBADiagnosticUnavailable;
    details[@"extended_key_usage"] = MSIDCBADiagnosticUnavailable;
    details[@"client_auth_eku"] = MSIDCBADiagnosticUnavailable;
    details[@"smart_card_logon_eku"] = MSIDCBADiagnosticUnavailable;
    details[@"issuer_dn"] = MSIDCBADiagnosticUnavailable;
    details[@"issuer_dn_hash"] = MSIDCBADiagnosticUnavailable;
    details[@"acceptable_dn_match"] = MSIDCBADiagnosticUnavailable;
    details[@"acceptable_dn_match_chain"] = MSIDCBADiagnosticUnavailable;
    [details addEntriesFromDictionary:[self trustFailureSummaryWithStatus:status]];
    return [details copy];
}

+ (NSDictionary *)certificateDiagnostics:(SecCertificateRef)certificate
                        acceptableNames:(NSArray<NSData *> *)acceptableNames
                            hashSummary:(NSDictionary *)hashSummary
{
    NSMutableDictionary *details = [hashSummary mutableCopy];
    NSMutableArray<NSData *> *chainNames = [NSMutableArray new];
    NSMutableArray<NSData *> *directIssuerNames = [NSMutableArray new];
    NSMutableArray<NSDictionary *> *issuerHashSummaries = [NSMutableArray new];
    [self appendDistinguishedNameDiagnosticsForCertificate:certificate
                                                   rawNames:chainNames
                                                directNames:directIssuerNames
                                               hashSummaries:issuerHashSummaries];

    NSString *currentValid = MSIDCBADiagnosticUnavailable;
    NSArray *validityKeys = @[(id)kSecOIDX509V1ValidityNotBefore,
                              (id)kSecOIDX509V1ValidityNotAfter];
    CFErrorRef valuesError = NULL;
    CFDictionaryRef valuesRef = SecCertificateCopyValues(certificate,
                                                        (__bridge CFArrayRef)validityKeys,
                                                        &valuesError);
    NSDictionary *values = CFBridgingRelease(valuesRef);
    if (valuesError)
    {
        CFRelease(valuesError);
    }
    NSDictionary *notBeforeEntry = values[(id)kSecOIDX509V1ValidityNotBefore];
    NSDictionary *notAfterEntry = values[(id)kSecOIDX509V1ValidityNotAfter];
    NSNumber *notBefore = notBeforeEntry[(id)kSecPropertyKeyValue];
    NSNumber *notAfter = notAfterEntry[(id)kSecPropertyKeyValue];
    if ([notBefore isKindOfClass:NSNumber.class] && [notAfter isKindOfClass:NSNumber.class])
    {
        NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
        currentValid = now >= notBefore.doubleValue && now <= notAfter.doubleValue ? @"YES" : @"NO";
    }

    NSString *extendedKeyUsage = [self extendedKeyUsageSummaryForCertificate:certificate]
        ?: MSIDCBADiagnosticUnavailable;
    NSString *keyUsage = [self keyUsageSummaryForCertificate:certificate]
        ?: MSIDCBADiagnosticUnavailable;
    NSData *rawIssuer = [self rawIssuerForCertificate:certificate];
    NSString *issuerDN = [self readableDistinguishedNameForDER:rawIssuer]
        ?: MSIDCBADiagnosticUnavailable;
    NSString *issuerHash = [self sha256HashForData:rawIssuer] ?: MSIDCBADiagnosticUnavailable;

    NSDictionary *trust = nil;
    SecPolicyRef policy = SecPolicyCreateSSL(false, NULL);
    SecTrustRef trustRef = NULL;
    OSStatus status = SecTrustCreateWithCertificates(certificate, policy, &trustRef);
    CFRelease(policy);
    if (status == errSecSuccess && trustRef)
    {
        status = SecTrustSetNetworkFetchAllowed(trustRef, false);
        if (status == errSecSuccess)
        {
            CFErrorRef trustError = NULL;
            BOOL success = SecTrustEvaluateWithError(trustRef, &trustError);
            NSError *error = CFBridgingRelease(trustError);
            BOOL useModernTrustChainAPI = NO;
            if (@available(macOS 12.0, *))
            {
                useModernTrustChainAPI = YES;
            }
            NSArray *chain = [self certificatesFromTrust:trustRef
                                          useModernAPI:useModernTrustChainAPI];
            NSMutableArray<NSString *> *chainFingerprints = [NSMutableArray arrayWithCapacity:chain.count];
            for (id object in chain)
            {
                if (CFGetTypeID((__bridge CFTypeRef)object) != SecCertificateGetTypeID())
                {
                    continue;
                }
                SecCertificateRef chainCertificate = (__bridge SecCertificateRef)object;
                NSString *hash = [self sha256HashForData:
                                  CFBridgingRelease(SecCertificateCopyData(chainCertificate))];
                if (hash)
                {
                    [chainFingerprints addObject:hash];
                }
                if (!CFEqual(chainCertificate, certificate))
                {
                    [self appendDistinguishedNameDiagnosticsForCertificate:chainCertificate
                                                                   rawNames:chainNames
                                                                directNames:directIssuerNames
                                                               hashSummaries:issuerHashSummaries];
                }
            }
            trust = @{@"trust_success": success ? @"YES" : @"NO",
                      @"trust_domain": error.domain ?: @"none",
                      @"trust_code": @(error.code),
                      @"chain_count": @(chain.count),
                      @"chain_fingerprints": [chainFingerprints copy],
                      @"network_fetch": @"NO",
                      @"trust_interpretation": success ? @"trust_validated"
                          : @"missing_intermediate_is_local_chain_build_diagnostic_not_bad_card_evidence"};
        }
    }
    if (trustRef)
    {
        CFRelease(trustRef);
    }
    if (!trust)
    {
        trust = [self trustFailureSummaryWithStatus:status];
    }

    NSDictionary *distinguishedNameMatch =
        [self distinguishedNameMatchSummaryWithAcceptableNames:acceptableNames
                                             directIssuerNames:directIssuerNames
                                                    chainNames:chainNames];
    details[@"current_valid"] = currentValid;
    details[@"key_usage"] = keyUsage;
    details[@"extended_key_usage"] = extendedKeyUsage;
    details[@"client_auth_eku"] = [extendedKeyUsage containsString:@"client_auth=YES"] ? @"YES"
        : ([extendedKeyUsage isEqualToString:MSIDCBADiagnosticUnavailable] ? MSIDCBADiagnosticUnavailable : @"NO");
    details[@"smart_card_logon_eku"] = [extendedKeyUsage containsString:@"smart_card_logon=YES"] ? @"YES"
        : ([extendedKeyUsage isEqualToString:MSIDCBADiagnosticUnavailable] ? MSIDCBADiagnosticUnavailable : @"NO");
    details[@"issuer_dn"] = issuerDN;
    details[@"issuer_dn_hash"] = issuerHash;
    details[@"certificate_dn_hashes"] = [issuerHashSummaries copy];
    [details addEntriesFromDictionary:distinguishedNameMatch];
    [details addEntriesFromDictionary:trust];
    return [details copy];
}

+ (NSArray *)certificatesFromTrust:(SecTrustRef)trust useModernAPI:(BOOL)useModernAPI
{
    if (!trust)
    {
        return @[];
    }

    if (useModernAPI)
    {
        if (@available(macOS 12.0, *))
        {
            CFArrayRef chain = SecTrustCopyCertificateChain(trust);
            return CFBridgingRelease(chain) ?: @[];
        }
    }
    return MSIDLegacyTrustCertificateChain(trust);
}

+ (NSDictionary *)trustFailureSummaryWithStatus:(OSStatus)status
{
    return @{@"trust_success": MSIDCBADiagnosticUnavailable, @"trust_domain": NSOSStatusErrorDomain,
             @"trust_code": @(status), @"chain_count": @0, @"chain_fingerprints": @[],
             @"network_fetch": @"NO",
             @"trust_interpretation": @"missing_intermediate_is_local_chain_build_diagnostic_not_bad_card_evidence"};
}

+ (nullable NSDictionary *)pickerSummaryForQueryResult:(nullable id)queryResult
{
    NSArray *identities = [self referencesFromQueryResult:queryResult];
    NSMutableArray<NSString *> *fingerprints = [NSMutableArray arrayWithCapacity:identities.count];
    NSMutableArray<NSString *> *tokenHashes = [NSMutableArray arrayWithCapacity:identities.count];
    NSUInteger pivCount = 0;
    for (id identity in identities)
    {
        if (CFGetTypeID((__bridge CFTypeRef)identity) != SecIdentityGetTypeID())
        {
            continue;
        }
        NSDictionary *summary = [self identityHashSummary:(__bridge SecIdentityRef)identity];
        [fingerprints addObject:summary[@"fingerprint"]];
        [tokenHashes addObject:summary[@"token_hash"]];
        pivCount += [summary[@"is_piv"] boolValue] ? 1 : 0;
    }
    return @{@"result_count": @(identities.count),
             @"filtered_result_count": @(identities.count), @"piv_count": @(pivCount),
             @"passed_fingerprints": [fingerprints copy],
             @"passed_token_id_hashes": [tokenHashes copy]};
}

+ (void)logProductionQueryForStatus:(OSStatus)status
                            query:(NSDictionary *)query
                           summary:(NSDictionary *)summary
                      challengeKey:(nullable NSString *)challengeKey
                     correlationId:(NSUUID *)correlationId
{
    NSString *result = [self productionQuerySummaryForStatus:status
                                                resultCount:[summary[@"result_count"] unsignedIntegerValue]
                                                   pivCount:[summary[@"piv_count"] unsignedIntegerValue]
                                       candidateFingerprints:summary[@"passed_fingerprints"]
                                         candidateTokenIDHashes:summary[@"passed_token_id_hashes"]
                                                   queryKeys:[self queryKeyNamesForQuery:query]
                                                  issuerCount:[query[(id)kSecMatchIssuers] count]];
    MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                            @"CBA diagnostics production_query_summary %@", result);
    [self recordProductionQueryForChallengeKey:challengeKey
                                 correlationId:correlationId
                                        status:status
                                   resultCount:[summary[@"result_count"] unsignedIntegerValue]
                                      pivCount:[summary[@"piv_count"] unsignedIntegerValue]];
}

+ (void)logPickerOutcomeForSummary:(NSDictionary *)summary
                  selectedIdentity:(nullable SecIdentityRef)selectedIdentity
                      challengeKey:(nullable NSString *)challengeKey
                     correlationId:(NSUUID *)correlationId
{
    NSString *selectedFingerprint = nil;
    if (selectedIdentity)
    {
        selectedFingerprint = [self identityHashSummary:selectedIdentity][@"fingerprint"];
        if ([selectedFingerprint isEqualToString:MSIDCBADiagnosticUnavailable])
        {
            selectedFingerprint = nil;
        }
    }
    NSString *result = [self pickerOutcomeSummaryForFilteredResultCount:
                        [summary[@"filtered_result_count"] unsignedIntegerValue]
                                                              pivCount:[summary[@"piv_count"] unsignedIntegerValue]
                                                    passedFingerprints:summary[@"passed_fingerprints"]
                                                    passedTokenIDHashes:summary[@"passed_token_id_hashes"]
                                                                outcome:selectedIdentity ? @"selected" : @"cancelled"
                                                    selectedFingerprint:selectedFingerprint];
    MSID_CBA_DIAGNOSTIC_LOG(correlationId, @"CBA diagnostics picker_summary %@", result);
    [self recordOutcomeForChallengeKey:challengeKey
                         correlationId:correlationId
                               outcome:selectedIdentity ? @"selected" : @"cancelled"];
}

+ (BOOL)isCompletedStageStatus:(OSStatus)status
{
    return status == errSecSuccess || status == errSecItemNotFound;
}

@end

@interface MSIDCertAuthHandler () <MSIDCertAuthIdentityProviding>
@end

@implementation MSIDCertAuthHandler

+ (Class<MSIDCertAuthIdentityProviding>)resolvedIdentityProvider
{
    return (Class<MSIDCertAuthIdentityProviding>)
        [[MSIDDIContainer sharedInstance]
            resolveImplClassForProtocol:@protocol(MSIDCertAuthIdentityProviding)

                              orDefault:^Class { return self; }];
}

+ (void)resetHandler
{
    
}

+ (BOOL)handleChallenge:(NSURLAuthenticationChallenge *)challenge
                webview:(WKWebView *)webview
                context:(id<MSIDRequestContext>)context
      completionHandler:(ChallengeCompletionHandler)completionHandler
{
    NSString *host = challenge.protectionSpace.host;
    NSArray<NSData*> *distinguishedNames = challenge.protectionSpace.distinguishedNames;
    NSUUID *correlationId = context.correlationId;
    NSString *diagnosticChallengeKey = nil;
    if ([MSIDCertAuthDiagnostics isEnabled] && !correlationId)
    {
        // Without a correlation id the per-challenge state and summary can't be tracked.
        correlationId = [NSUUID UUID];
        MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                @"CBA diagnostics context_correlation_id=missing generated_correlation_id=%@",
                                correlationId.UUIDString);
    }
    if ([MSIDCertAuthDiagnostics isEnabled])
    {
        [MSIDCertAuthDiagnostics captureIdentityInventoryWithDistinguishedNames:distinguishedNames
                                                                  correlationId:correlationId
                                                                     completion:nil];
        [MSIDCertAuthDiagnostics recordChallengeForCorrelationId:correlationId path:@"embedded"];
        diagnosticChallengeKey = [MSIDCertAuthDiagnostics currentChallengeKeyForCorrelationId:correlationId];
        MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                @"CBA diagnostics challenge path=embedded host=%@ authentication_method=%@ acceptable_dn_count=%lu acceptable_dns=%@ duna=%@ disable_preferred_identity=%@ origin_fix=%@ preferred_used=pending",
                                host ?: MSIDCBADiagnosticUnavailable,
                                challenge.protectionSpace.authenticationMethod ?: MSIDCBADiagnosticUnavailable,
                                (unsigned long)distinguishedNames.count,
                                [MSIDCertAuthDiagnostics acceptableDistinguishedNameLogs:distinguishedNames],
                                [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_SUPPORT_DUNA_CBA] ? @"YES" : @"NO",
                                [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA] ? @"YES" : @"NO",
                                [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX] ? @"YES" : @"NO");
    }
    Class<MSIDCertAuthIdentityProviding> identityProvider = [self resolvedIdentityProvider];
    BOOL persistenceEnabled = [self isIdentityPersistenceEnabled];
    BOOL isIdentityValid = NO;
    BOOL fallbackAttempted = NO;
    NSString *exactHostResult = persistenceEnabled ? @"missed" : @"not_attempted";
    NSString *fallbackResult = @"not_attempted";
    NSString *fallbackBlockReason = persistenceEnabled ? @"not_needed" : @"persistence_disabled";
    NSString *validityResult = @"not_attempted";
    NSString *fingerprintHash = nil;
    SecIdentityRef identity = NULL;
    if (persistenceEnabled)
    {
        // Check if a preferred identity is set for this host.
        identity = [identityProvider copyPreferredIdentityForHost:host distinguishedNames:distinguishedNames];
        exactHostResult = identity ? @"found" : @"missed";

        NSString *webviewHost = webview.URL.host;
        NSString *normalizedHost = host.lowercaseString;
        NSString *normalizedWebviewHost = webviewHost.lowercaseString;
        NSString *subdomainSuffix = normalizedWebviewHost.length > 0
            ? [@"." stringByAppendingString:normalizedWebviewHost]
            : @"";
        BOOL isSameHostOrSubdomain = host.length > 0
            && webviewHost.length > 0
            && ([normalizedHost isEqualToString:normalizedWebviewHost]
                || [normalizedHost hasSuffix:subdomainSuffix]);
        BOOL isOriginFixEnabled = [self isCBAOriginFixEnabled];

        if (!identity && (!isOriginFixEnabled || isSameHostOrSubdomain))
        {
            fallbackAttempted = YES;
            fallbackBlockReason = @"none";
            // Preserve wildcard matching within the top-level host's DNS boundary.
            // While the flight is disabled, retain the legacy cross-host fallback.
            if (isSameHostOrSubdomain)
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelInfo,
                                  context,
                                  @"CBA preferred identity URL-string fallback used. scope=same_host_or_subdomain");
            }
            else
            {
                MSID_LOG_WITH_CTX(MSIDLogLevelInfo,
                                  context,
                                  @"CBA preferred identity URL-string fallback used. scope=cross_host");
            }

            identity = [identityProvider copyPreferredIdentityForURLString:webview.URL.absoluteString
                                                       distinguishedNames:distinguishedNames];
            fallbackResult = identity ? @"found" : @"missed";
        }
        else if (!identity)
        {
            fallbackBlockReason = @"cross_host_origin_policy";
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo,
                              context,
                              @"CBA preferred identity URL-string fallback blocked. scope=cross_host");
        }

        if (identity)
        {
            isIdentityValid = [identityProvider isIdentityValid:identity context:context];
            validityResult = isIdentityValid ? @"YES" : @"NO";
        }
        if (isIdentityValid)
        {
            fingerprintHash = [MSIDCertAuthDiagnostics fingerprintForIdentity:identity];
        }
    }

    if ([MSIDCertAuthDiagnostics isEnabled])
    {
        MSID_CBA_DIAGNOSTIC_LOG(correlationId,
                                @"CBA diagnostics preferred_identity %@",
                                [MSIDCertAuthDiagnostics preferredIdentityDecisionSummaryWithPersistenceEnabled:persistenceEnabled
                                                                                                             exactHostResult:exactHostResult
                                                                                                            fallbackAttempted:fallbackAttempted
                                                                                                               fallbackResult:fallbackResult
                                                                                                          fallbackBlockReason:fallbackBlockReason
                                                                                                               validityResult:validityResult
                                                                                                              fingerprintHash:fingerprintHash
                                                                                                                 preferredUsed:isIdentityValid]);
        [MSIDCertAuthDiagnostics recordPreferredIdentityForCorrelationId:correlationId
                                                                      used:isIdentityValid];
    }
      
    if (isIdentityValid)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Using preferred identity");
        
        [self respondCertAuthChallengeWithIdentity:identity context:context completionHandler:completionHandler];
    }
    else
    {
        if (identity)
        {
            CFRelease(identity);
            identity = NULL;
        }

        // If not prompt the user to select an identity
        [identityProvider promptUserForIdentity:distinguishedNames
                               host:host
                            webview:webview
                      correlationId:correlationId
                  completionHandler:^(SecIdentityRef selectedIdentity)
         {
             if (selectedIdentity == NULL)
             {
                 [MSIDCertAuthDiagnostics recordOutcomeForChallengeKey:diagnosticChallengeKey
                                                        correlationId:correlationId
                                                              outcome:@"no_identity"];
                 MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"No identity returned from cert chooser");
                 
                 // If no identity comes back then we can't handle the request
                 completionHandler(NSURLSessionAuthChallengeRejectProtectionSpace, nil);
                 return;
             }
            
            // If there is no preferred identity saved, we must set preferred identity certificate using hostname and key usage parameters: kSecAttrCanSign to create digital signature in Keychain and kSecAttrCanEn/Decrypt to specify certain attributes of identity to be stored in encrypted format
            NSArray *arr = @[(__bridge NSString *)kSecAttrCanSign, (__bridge NSString *)kSecAttrCanEncrypt, (__bridge NSString *)kSecAttrCanDecrypt];
            CFArrayRef arrayRef = (__bridge CFArrayRef)arr;
            if (host && [self isIdentityPersistenceEnabled])
            {
                OSStatus status = [identityProvider setPreferredIdentity:selectedIdentity forHost:host keyUsageRef:arrayRef];
                if (!status)
                {
                    MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Result of setting identity preference is %d", status);
                }
            }
             
             // Adding a retain count to match the retain count from SecIdentityCopyPreferred
             CFRetain(selectedIdentity);
             [MSIDCertAuthDiagnostics recordOutcomeForChallengeKey:diagnosticChallengeKey
                                                    correlationId:correlationId
                                                          outcome:@"selected"];
             MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Using user selected certificate");
             [self respondCertAuthChallengeWithIdentity:selectedIdentity context:context completionHandler:completionHandler];
         }];
    }
    
    return YES;
}

+ (BOOL)isIdentityPersistenceEnabled
{
    return ![MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA];
}

+ (BOOL)isCBAOriginFixEnabled
{
    return [MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX];
}

#pragma mark - MSIDCertAuthIdentityProviding (default implementation)
// inline  Security.framework  calls lifted into named, overridable methods so the DI container has something to substitute
+ (SecIdentityRef)copyPreferredIdentityForHost:(NSString *)host
                            distinguishedNames:(NSArray<NSData *> *)distinguishedNames
{
    return SecIdentityCopyPreferred((CFStringRef)host, NULL, (CFArrayRef)distinguishedNames);
}

+ (SecIdentityRef)copyPreferredIdentityForURLString:(NSString *)urlString
                                 distinguishedNames:(NSArray<NSData *> *)distinguishedNames
{
    return SecIdentityCopyPreferred((CFStringRef)urlString, NULL, (CFArrayRef)distinguishedNames);
}

+ (OSStatus)setPreferredIdentity:(SecIdentityRef)identity
                         forHost:(NSString *)host
                     keyUsageRef:(CFArrayRef)keyUsage
{
    return SecIdentitySetPreferred(identity, (CFStringRef)host, keyUsage);
}

+ (void)respondCertAuthChallengeWithIdentity:(nonnull SecIdentityRef)identity
                                     context:(id<MSIDRequestContext>)context
                           completionHandler:(ChallengeCompletionHandler)completionHandler
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Responding to cert auth challenge with certicate");
    /*
     The `certificates` parameter accepts an array of /intermediate/ certificates leading from the leaf to the root.  It must not include the leaf certificate because the system gets that from the digital identity.  It should not include a root certificate because, when the server does trust evaluation on the leaf, it already has a copy of the relevant root. Therefore, we are sending "nil" to the certificates array.
     */
    NSURLCredential *credential = [[NSURLCredential alloc] initWithIdentity:identity certificates:nil persistence:NSURLCredentialPersistenceNone];
    completionHandler(NSURLSessionAuthChallengeUseCredential, credential);
    CFRelease(identity);
}


+ (void)promptUserForIdentity:(NSArray *)issuers
                         host:(NSString *)host
                      webview:(WKWebView *)webview
                correlationId:(NSUUID *)correlationId
            completionHandler:(void (^)(SecIdentityRef identity))completionHandler
{
    NSDictionary *query = [MSIDCertAuthDiagnostics productionIdentityQueryWithIssuers:issuers];

    BOOL diagnosticsEnabled = [MSIDCertAuthDiagnostics isEnabled];
    // Captured synchronously, while this is still the challenge being handled, so the
    // async query and picker callbacks below always write to this challenge's state.
    NSString *diagnosticChallengeKey = diagnosticsEnabled
        ? [MSIDCertAuthDiagnostics currentChallengeKeyForCorrelationId:correlationId] : nil;
    
    dispatch_async(dispatch_get_global_queue( DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(void){
        CFTypeRef result = NULL;
        // This is heavy operation, call it on the bg thread so we don't block UI.
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        id retainedResult = result ? CFBridgingRelease(result) : nil;
        NSDictionary *pickerSummary = diagnosticsEnabled
            ? [MSIDCertAuthDiagnostics pickerSummaryForQueryResult:retainedResult] : nil;
        if (diagnosticsEnabled)
        {
            [MSIDCertAuthDiagnostics logProductionQueryForStatus:status
                                                           query:query
                                                         summary:pickerSummary
                                                    challengeKey:diagnosticChallengeKey
                                                   correlationId:correlationId];
        }
        
        // Proceed on the main queue: either show the cert picker or return immediately in case of error.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status == errSecItemNotFound)
            {
                MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId, @"No certificate found matching challenge");
                completionHandler(nil);
                return;
            }
            else if (status != errSecSuccess)
            {
                MSID_LOG_WITH_CORR(MSIDLogLevelError, correlationId, @"Failed to find identity matching issuers with %d error.", status);
                completionHandler(nil);
                return;
            }

            void (^pickerCompletionHandler)(SecIdentityRef identity) = completionHandler;
            if (pickerSummary)
            {
                pickerCompletionHandler = ^(SecIdentityRef selectedIdentity)
                {
                    [MSIDCertAuthDiagnostics logPickerOutcomeForSummary:pickerSummary
                                                       selectedIdentity:selectedIdentity
                                                           challengeKey:diagnosticChallengeKey
                                                          correlationId:correlationId];
                    completionHandler(selectedIdentity);
                };
            }

            NSArray *identities = [MSIDCertAuthDiagnostics referencesFromQueryResult:retainedResult];
            [MSIDCertificateChooserHelper showCertSelectionSheet:identities
                                                             host:host
                                                          webview:webview
                                                    correlationId:correlationId
                                           diagnosticChallengeKey:diagnosticChallengeKey
                                                completionHandler:pickerCompletionHandler];
        });
    });
}

#pragma mark - Private

+ (BOOL)isIdentityValid:(SecIdentityRef)identity context:(id<MSIDRequestContext>)context
{
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Validating identity...");
    if (identity == NULL)
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Identity validation finished: identity is NULL.");
        return NO;
    }
    
    BOOL result = NO;
    
    SecCertificateRef certificateRef = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificateRef); // +1
    
    if (certificateRef)
    {
        result = [self isCertificatedValid:certificateRef context:context];
        
        CFReleaseNull(certificateRef);
    }
    else
    {
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to copy certificate from identityref with status %d", (int)status);
    }
    
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Identity validation finished, result: %d", result);
    
    return result;
}

+ (BOOL)isCertificatedValid:(SecCertificateRef)certificate context:(id<MSIDRequestContext>)context
{
    NSDate *notBeforeDate = [self dateFromCertificate:certificate key:kSecOIDX509V1ValidityNotBefore context:context];
    NSDate *notAfterDate = [self dateFromCertificate:certificate key:kSecOIDX509V1ValidityNotAfter context:context];
    
    NSDate *nowDate = [NSDate new];
    return [nowDate msidIsDateBetween:notBeforeDate dateAfter:notAfterDate];
}

+ (NSDate *)dateFromCertificate:(SecCertificateRef)certificate key:(CFTypeRef)dateKey context:(id<MSIDRequestContext>)context
{
    const void *keys[] = {dateKey};
    
    CFErrorRef cfError;
    CFArrayRef keySelection = CFArrayCreate(NULL, keys, sizeof(keys)/sizeof(keys[0]), &kCFTypeArrayCallBacks);
    CFDictionaryRef dict = SecCertificateCopyValues(certificate, keySelection, &cfError);
    CFRelease(keySelection);
    
    if (dict == NULL)
    {
        NSError *error = (__bridge NSError *)cfError;
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Failed to read date form cert with error %@", error);

        return NULL;
    }
    
    CFDictionaryRef metadata = CFDictionaryGetValue(dict, dateKey);
    CFNumberRef value = metadata ? CFDictionaryGetValue(metadata, kSecPropertyKeyValue) : NULL;
    
    NSDate *date;
    if (value != NULL)
    {
        CFAbsoluteTime at;
        if (CFNumberGetValue(value, kCFNumberDoubleType, &at))
        {
            date = [NSDate dateWithTimeIntervalSinceReferenceDate:(NSTimeInterval)at];
        }
    }
    
    CFRelease(dict);
    
    return date;
}

@end
