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
static NSMutableSet<NSString *> *MSIDCBADiagnosticActiveInventoryKeys = nil;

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

@interface MSIDCertAuthDiagnostics ()

+ (void)captureIdentityInventoryForAttemptWithDistinguishedNames:(NSArray<NSData *> *)names
                                                   correlationId:(NSUUID *)correlationId
                                                       attemptId:(NSUUID *)attemptId
                                                      completion:(void (^)(BOOL captureStarted))completion;
+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names correlationId:(NSUUID *)correlationId;
+ (BOOL)beginIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId attemptId:(NSUUID *)attemptId;
+ (void)finishIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId attemptId:(NSUUID *)attemptId;
+ (nullable NSDictionary *)pickerSummaryForQueryResult:(nullable id)queryResult;
+ (void)logPickerOutcomeForSummary:(NSDictionary *)summary selectedIdentity:(nullable SecIdentityRef)identity correlationId:(NSUUID *)correlationId;
+ (void)logProductionQueryForStatus:(OSStatus)status summary:(NSDictionary *)summary correlationId:(NSUUID *)correlationId;
+ (NSArray *)identitiesFromQueryResult:(nullable id)queryResult;
+ (NSDictionary *)identityQueryWithIssuers:(nullable NSArray<NSData *> *)issuers validityFilter:(BOOL)validityFilter;
+ (NSDictionary *)stageResultForName:(NSString *)name validityFilter:(BOOL)validityFilter issuers:(nullable NSArray<NSData *> *)issuers acceptableNames:(NSArray<NSData *> *)acceptableNames correlationId:(NSUUID *)correlationId;
+ (NSDictionary *)identityHashSummary:(SecIdentityRef)identity;
+ (nullable NSString *)fingerprintForIdentity:(SecIdentityRef)identity;
+ (NSDictionary *)distinguishedNameSequencesForCertificate:(SecCertificateRef)certificate;
+ (NSDictionary *)distinguishedNameHashSummaryForSequences:(NSDictionary *)sequences;
+ (NSDictionary *)distinguishedNameHashSummaryForCertificate:(SecCertificateRef)certificate;
+ (void)appendDistinguishedNameDiagnosticsForCertificate:(SecCertificateRef)certificate
                                               rawNames:(NSMutableArray<NSData *> *)rawNames
                                        normalizedNames:(NSMutableArray<NSData *> *)normalizedNames
                                              hashSummaries:(NSMutableArray<NSDictionary *> *)hashSummaries;
+ (NSDictionary *)identityDiagnostics:(SecIdentityRef)identity acceptableDistinguishedNames:(NSArray<NSData *> *)names;
+ (NSArray *)certificatesFromTrust:(SecTrustRef)trust useModernAPI:(BOOL)useModernAPI;
+ (NSDictionary *)trustFailureSummaryWithStatus:(OSStatus)status;
+ (BOOL)isCompletedStageStatus:(OSStatus)status;
@end
@implementation MSIDCertAuthDiagnostics

+ (BOOL)isEnabled
{
    return YES;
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

+ (BOOL)matchesAcceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames
                    identityDistinguishedNames:(NSArray<NSData *> *)identityNames
{
    return [[NSSet setWithArray:acceptableNames] intersectsSet:[NSSet setWithArray:identityNames]];
}

+ (NSDictionary<NSString *, NSString *> *)distinguishedNameMatchSummaryWithAcceptableNames:(NSArray<NSData *> *)acceptableNames
                                                                    rawIdentityNames:(NSArray<NSData *> *)rawIdentityNames
                                                             normalizedIdentityNames:(NSArray<NSData *> *)normalizedIdentityNames
{
    NSString *rawMatch = @"unavailable";
    NSString *normalizedMatch = @"unavailable";
    if (acceptableNames.count == 0)
    {
        rawMatch = @"not_applicable";
        normalizedMatch = @"not_applicable";
    }
    else
    {
        if (rawIdentityNames.count > 0)
        {
            rawMatch = [self matchesAcceptableDistinguishedNames:acceptableNames
                                        identityDistinguishedNames:rawIdentityNames] ? @"YES" : @"NO";
        }
        if (normalizedIdentityNames.count > 0)
        {
            normalizedMatch = [self matchesAcceptableDistinguishedNames:acceptableNames
                                               identityDistinguishedNames:normalizedIdentityNames] ? @"YES" : @"NO";
        }
    }

    return @{@"acceptable_dn_match": rawMatch,
             @"acceptable_dn_match_normalized": normalizedMatch};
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
{
    return [NSString stringWithFormat:@"status=%d result_count=%lu piv_count=%lu candidate_fingerprints=%@ candidate_token_id_hashes=%@",
            (int)status, (unsigned long)resultCount, (unsigned long)pivCount,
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

+ (BOOL)beginIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId
                                            attemptId:(NSUUID *)attemptId
{
    NSString *correlationIdString = correlationId.UUIDString;
    if (correlationIdString.length == 0)
    {
        return YES;
    }
    NSString *attemptIdString = attemptId.UUIDString;
    NSString *inventoryKey = attemptIdString.length > 0
        ? [NSString stringWithFormat:@"%@:%@", correlationIdString, attemptIdString]
        : correlationIdString;

    @synchronized(MSIDCertAuthDiagnostics.class)
    {
        if (!MSIDCBADiagnosticActiveInventoryKeys)
        {
            MSIDCBADiagnosticActiveInventoryKeys = [NSMutableSet new];
        }
        if ([MSIDCBADiagnosticActiveInventoryKeys containsObject:inventoryKey])
        {
            return NO;
        }
        [MSIDCBADiagnosticActiveInventoryKeys addObject:inventoryKey];
    }
    return YES;
}

+ (void)finishIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId
                                           attemptId:(NSUUID *)attemptId
{
    NSString *correlationIdString = correlationId.UUIDString;
    if (correlationIdString.length == 0)
    {
        return;
    }
    NSString *attemptIdString = attemptId.UUIDString;
    NSString *inventoryKey = attemptIdString.length > 0
        ? [NSString stringWithFormat:@"%@:%@", correlationIdString, attemptIdString]
        : correlationIdString;

    @synchronized(MSIDCertAuthDiagnostics.class)
    {
        [MSIDCBADiagnosticActiveInventoryKeys removeObject:inventoryKey];
    }
}

+ (void)captureIdentityInventoryForAttemptWithDistinguishedNames:(NSArray<NSData *> *)names
                                                   correlationId:(NSUUID *)correlationId
                                                       attemptId:(NSUUID *)attemptId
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
    if (![self beginIdentityInventoryCaptureForCorrelationId:correlationId
                                                   attemptId:attemptId])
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
        [self finishIdentityInventoryCaptureForCorrelationId:correlationCopy attemptId:attemptId];
        if (completion)
        {
            completion(YES);
        }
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
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                       @"CBA diagnostics token_inventory status=0 token_count=%lu piv_token_present=%@ piv_token_count=%lu token_id_hashes=%@",
                       (unsigned long)tokenIDs.count, pivTokenCount > 0 ? @"YES" : @"NO",
                       (unsigned long)pivTokenCount, tokenHashes);
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                       @"CBA diagnostics acceptable_dn_hashes=%@",
                       [self hashesForDistinguishedNames:names]);

    NSDictionary *unfiltered = [self stageResultForName:@"unfiltered" validityFilter:NO issuers:nil acceptableNames:names correlationId:correlationId];
    NSDictionary *currentValid = [self stageResultForName:@"current_valid" validityFilter:YES issuers:nil acceptableNames:names correlationId:correlationId];
    NSDictionary *issuerFiltered = [self stageResultForName:@"issuer_filtered" validityFilter:YES issuers:names acceptableNames:names correlationId:correlationId];
    NSString *classification =
        [self stageClassificationForUnfilteredStatus:[unfiltered[@"status"] intValue]
                                 unfilteredPIVCount:[unfiltered[@"piv_count"] unsignedIntegerValue]
                                  currentValidStatus:[currentValid[@"status"] intValue]
                               currentValidPIVCount:[currentValid[@"piv_count"] unsignedIntegerValue]
                                    issuerFilterStatus:[issuerFiltered[@"status"] intValue]
                                issuerFilteredPIVCount:[issuerFiltered[@"piv_count"] unsignedIntegerValue]];
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                       @"CBA diagnostics stage_classification classification=%@", classification);
}

+ (NSArray *)identitiesFromQueryResult:(nullable id)result
{
    if ([result isKindOfClass:NSArray.class])
    {
        return result;
    }
    if (result && CFGetTypeID((__bridge CFTypeRef)result) == SecIdentityGetTypeID())
    {
        return @[result];
    }
    return @[];
}

+ (NSDictionary *)stageResultForName:(NSString *)name
                       validityFilter:(BOOL)validityFilter
                              issuers:(nullable NSArray<NSData *> *)issuers
                       acceptableNames:(NSArray<NSData *> *)acceptableNames
                        correlationId:(NSUUID *)correlationId
{
    NSDictionary *query = [self diagnosticIdentityQueryWithIssuers:issuers
                                                    validityFilter:validityFilter];
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id retainedResult = result ? CFBridgingRelease(result) : nil;
    NSArray *identities = [self identitiesFromQueryResult:retainedResult];
    NSUInteger pivCount = 0;
    for (id identity in identities)
    {
        if (CFGetTypeID((__bridge CFTypeRef)identity) != SecIdentityGetTypeID())
        {
            continue;
        }
        NSDictionary *details = [self identityDiagnostics:(__bridge SecIdentityRef)identity
                              acceptableDistinguishedNames:acceptableNames];
        pivCount += [details[@"is_piv"] boolValue] ? 1 : 0;
        MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                           @"CBA diagnostics identity_stage stage=%@ fingerprint=%@ token_id_hash=%@ is_piv=%@ token_status=%@ current_valid=%@ signing=%@ client_auth_trust=%@ trust_error_domain=%@ trust_error_code=%@ network_fetch=%@ chain_count=%lu chain_fingerprints=%@ certificate_dn_hashes=%@ acceptable_dn_match=%@ acceptable_dn_match_normalized=%@ trust_interpretation=%@",
                           name, details[@"fingerprint"], details[@"token_hash"],
                           [details[@"is_piv"] boolValue] ? @"YES" : @"NO", details[@"token_status"],
                           details[@"current_valid"], details[@"signing"],
                           details[@"trust_success"], details[@"trust_domain"], details[@"trust_code"],
                           details[@"network_fetch"],
                           (unsigned long)[details[@"chain_count"] unsignedIntegerValue],
                           details[@"chain_fingerprints"], details[@"certificate_dn_hashes"],
                           details[@"acceptable_dn_match"], details[@"acceptable_dn_match_normalized"],
                           details[@"trust_interpretation"]);
        if (![details[@"trust_success"] isEqualToString:@"YES"])
        {
            MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                               @"CBA diagnostics trust_failure network_fetch=NO trust_status=%@ trust_error_domain=%@ trust_error_code=%@ interpretation=%@",
                               details[@"trust_success"], details[@"trust_domain"], details[@"trust_code"],
                               details[@"trust_interpretation"]);
        }
    }
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId, @"CBA diagnostics stage_summary %@",
                       [self stageSummaryForStage:name status:status identityCount:identities.count pivCount:pivCount]);
    return @{@"status": @(status), @"result_count": @(identities.count), @"piv_count": @(pivCount)};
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

+ (NSDictionary *)distinguishedNameSequencesForCertificate:(SecCertificateRef)certificate
{
    NSMutableDictionary *sequences = [NSMutableDictionary new];
    CFDataRef rawIssuer = MSIDCopyCertificateSequence(certificate, "SecCertificateCopyIssuerSequence");
    if (rawIssuer)
    {
        sequences[@"issuer_raw"] = CFBridgingRelease(rawIssuer);
    }
    CFDataRef rawSubject = MSIDCopyCertificateSequence(certificate, "SecCertificateCopySubjectSequence");
    if (rawSubject)
    {
        sequences[@"subject_raw"] = CFBridgingRelease(rawSubject);
    }
    CFDataRef normalizedIssuer = SecCertificateCopyNormalizedIssuerSequence(certificate);
    if (normalizedIssuer)
    {
        sequences[@"issuer_normalized"] = CFBridgingRelease(normalizedIssuer);
    }
    CFDataRef normalizedSubject = SecCertificateCopyNormalizedSubjectSequence(certificate);
    if (normalizedSubject)
    {
        sequences[@"subject_normalized"] = CFBridgingRelease(normalizedSubject);
    }
    return [sequences copy];
}

+ (NSDictionary *)distinguishedNameHashSummaryForSequences:(NSDictionary *)sequences
{
    return @{@"issuer_raw": [self sha256HashForData:sequences[@"issuer_raw"]] ?: MSIDCBADiagnosticUnavailable,
             @"subject_raw": [self sha256HashForData:sequences[@"subject_raw"]] ?: MSIDCBADiagnosticUnavailable,
             @"issuer_normalized": [self sha256HashForData:sequences[@"issuer_normalized"]] ?: MSIDCBADiagnosticUnavailable,
             @"subject_normalized": [self sha256HashForData:sequences[@"subject_normalized"]] ?: MSIDCBADiagnosticUnavailable};
}

+ (NSDictionary *)distinguishedNameHashSummaryForCertificate:(SecCertificateRef)certificate
{
    return [self distinguishedNameHashSummaryForSequences:
            [self distinguishedNameSequencesForCertificate:certificate]];
}

+ (void)appendDistinguishedNameDiagnosticsForCertificate:(SecCertificateRef)certificate
                                               rawNames:(NSMutableArray<NSData *> *)rawNames
                                        normalizedNames:(NSMutableArray<NSData *> *)normalizedNames
                                              hashSummaries:(NSMutableArray<NSDictionary *> *)hashSummaries
{
    NSDictionary *sequences = [self distinguishedNameSequencesForCertificate:certificate];
    NSData *rawIssuer = sequences[@"issuer_raw"];
    NSData *rawSubject = sequences[@"subject_raw"];
    NSData *normalizedIssuer = sequences[@"issuer_normalized"];
    NSData *normalizedSubject = sequences[@"subject_normalized"];
    if (rawIssuer)
    {
        [rawNames addObject:rawIssuer];
    }
    if (rawSubject)
    {
        [rawNames addObject:rawSubject];
    }
    if (normalizedIssuer)
    {
        [normalizedNames addObject:normalizedIssuer];
    }
    if (normalizedSubject)
    {
        [normalizedNames addObject:normalizedSubject];
    }
    [hashSummaries addObject:[self distinguishedNameHashSummaryForSequences:sequences]];
}

+ (NSDictionary *)identityDiagnostics:(SecIdentityRef)identity
          acceptableDistinguishedNames:(NSArray<NSData *> *)acceptableNames
{
    NSMutableDictionary *details = [[self identityHashSummary:identity] mutableCopy];
    NSString *currentValid = MSIDCBADiagnosticUnavailable;
    NSString *signing = MSIDCBADiagnosticUnavailable;
    NSDictionary *trust = nil;
    NSMutableArray<NSData *> *rawNames = [NSMutableArray new];
    NSMutableArray<NSData *> *normalizedNames = [NSMutableArray new];
    NSMutableArray<NSDictionary *> *certificateDNHashSummaries = [NSMutableArray new];
    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status == errSecSuccess && certificate)
    {
        [self appendDistinguishedNameDiagnosticsForCertificate:certificate
                                                      rawNames:rawNames
                                               normalizedNames:normalizedNames
                                                  hashSummaries:certificateDNHashSummaries];
        NSArray *keys = @[(id)kSecOIDX509V1ValidityNotBefore,
                          (id)kSecOIDX509V1ValidityNotAfter, (id)kSecOIDKeyUsage];
        CFErrorRef valuesError = NULL;
        CFDictionaryRef valuesRef = SecCertificateCopyValues(certificate, (__bridge CFArrayRef)keys, &valuesError);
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
        NSDictionary *usageEntry = values[(id)kSecOIDKeyUsage];
        NSNumber *usage = usageEntry[(id)kSecPropertyKeyValue];
        if (!usageEntry)
        {
            signing = @"allowed_unrestricted";
        }
        else if ([usage isKindOfClass:NSNumber.class])
        {
            signing = ((SecKeyUsage)usage.unsignedLongLongValue & kSecKeyUsageDigitalSignature)
                ? @"allowed" : @"not_allowed";
        }
        SecPolicyRef policy = SecPolicyCreateSSL(false, NULL);
        SecTrustRef trustRef = NULL;
        status = SecTrustCreateWithCertificates(certificate, policy, &trustRef);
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
                    NSString *hash = [self sha256HashForData:CFBridgingRelease(SecCertificateCopyData(chainCertificate))];
                    if (hash)
                    {
                        [chainFingerprints addObject:hash];
                    }
                    if (!CFEqual(chainCertificate, certificate))
                    {
                        [self appendDistinguishedNameDiagnosticsForCertificate:chainCertificate
                                                                       rawNames:rawNames
                                                                normalizedNames:normalizedNames
                                                                   hashSummaries:certificateDNHashSummaries];
                    }
                }
                trust = @{@"trust_success": success ? @"YES" : @"NO",
                          @"trust_domain": error.domain ?: @"none", @"trust_code": @(error.code),
                          @"chain_count": @(chain.count), @"chain_fingerprints": [chainFingerprints copy],
                          @"network_fetch": @"NO",
                          @"trust_interpretation": success ? @"trust_validated"
                              : @"missing_intermediate_is_local_chain_build_diagnostic_not_bad_card_evidence"};
            }
        }
        if (trustRef)
        {
            CFRelease(trustRef);
        }
        CFRelease(certificate);
    }
    if (![trust objectForKey:@"trust_success"])
    {
        trust = [self trustFailureSummaryWithStatus:status];
    }
    NSDictionary *distinguishedNameMatch =
        [self distinguishedNameMatchSummaryWithAcceptableNames:acceptableNames
                                                rawIdentityNames:rawNames
                                         normalizedIdentityNames:normalizedNames];
    details[@"current_valid"] = currentValid;
    details[@"signing"] = signing;
    details[@"certificate_dn_hashes"] = [certificateDNHashSummaries copy];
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
    NSArray *identities = [self identitiesFromQueryResult:queryResult];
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
                           summary:(NSDictionary *)summary
                     correlationId:(NSUUID *)correlationId
{
    NSString *result = [self productionQuerySummaryForStatus:status
                                                resultCount:[summary[@"result_count"] unsignedIntegerValue]
                                                   pivCount:[summary[@"piv_count"] unsignedIntegerValue]
                                       candidateFingerprints:summary[@"passed_fingerprints"]
                                         candidateTokenIDHashes:summary[@"passed_token_id_hashes"]];
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId,
                       @"CBA diagnostics production_query_summary %@", result);
}

+ (void)logPickerOutcomeForSummary:(NSDictionary *)summary
                  selectedIdentity:(nullable SecIdentityRef)selectedIdentity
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
    MSID_LOG_WITH_CORR(MSIDLogLevelInfo, correlationId, @"CBA diagnostics picker_summary %@", result);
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
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context,
                          @"CBA diagnostics preferred_identity %@",
                          [MSIDCertAuthDiagnostics preferredIdentityDecisionSummaryWithPersistenceEnabled:persistenceEnabled
                                                                                               exactHostResult:exactHostResult
                                                                                              fallbackAttempted:fallbackAttempted
                                                                                                 fallbackResult:fallbackResult
                                                                                            fallbackBlockReason:fallbackBlockReason
                                                                                                 validityResult:validityResult
                                                                                                fingerprintHash:fingerprintHash
                                                                                                   preferredUsed:isIdentityValid]);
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
                      correlationId:context.correlationId
                  completionHandler:^(SecIdentityRef selectedIdentity)
         {
             if (selectedIdentity == NULL)
             {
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
    if (diagnosticsEnabled)
    {
        [MSIDCertAuthDiagnostics captureIdentityInventoryForAttemptWithDistinguishedNames:issuers
                                                                           correlationId:correlationId
                                                                              attemptId:[NSUUID UUID]
                                                                              completion:nil];
    }
    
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
                                                         summary:pickerSummary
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
                                                          correlationId:correlationId];
                    completionHandler(selectedIdentity);
                };
            }

            NSArray *identities = [MSIDCertAuthDiagnostics identitiesFromQueryResult:retainedResult];
            [MSIDCertificateChooserHelper showCertSelectionSheet:identities
                                                             host:host
                                                          webview:webview
                                                    correlationId:correlationId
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
