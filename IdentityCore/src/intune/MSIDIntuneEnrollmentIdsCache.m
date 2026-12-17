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

#import "MSIDIntuneEnrollmentIdsCache.h"
#import "MSIDIntuneInMemoryCacheDataSource.h"
#import "MSIDRequestParameters.h"
#import "MSIDConfiguration.h"

NSString *const MSID_INTUNE_ENROLLMENT_ID_ARRAY = @"enrollment_ids";
NSString *const MSID_INTUNE_USER_ID = @"user_id";
NSString *const MSID_INTUNE_ENROLL_ID = @"enrollment_id";
NSString *const MSID_INTUNE_TID = @"tid";
NSString *const MSID_INTUNE_OID = @"oid";
NSString *const MSID_INTUNE_HOME_ACCOUNT_ID = @"home_account_id";

static MSIDIntuneEnrollmentIdsCache *s_sharedCache;
// This slot holds one {normalized client ID: enrollment map} pair, replaced as a unit.
static NSString * const MSIDClientEnrollmentEntryKey = @"intune_client_enrollment_entry";

@interface MSIDIntuneEnrollmentIdsCache()

@property (nonatomic) id<MSIDIntuneCacheDataSource> dataSource;

@end

@implementation MSIDIntuneEnrollmentIdsCache

+ (MSIDIntuneInMemoryCacheDataSource *)defaultMemorySource
{
    static MSIDIntuneInMemoryCacheDataSource *source;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        source = [MSIDIntuneInMemoryCacheDataSource new];
    });
    return source;
}

- (id<MSIDIntuneCacheDataSource>)memorySource
{
    // Explicit Broker operations must stay in memory even when MSAL uses app defaults.
    return [self.dataSource isKindOfClass:MSIDIntuneInMemoryCacheDataSource.class] ? self.dataSource : MSIDIntuneEnrollmentIdsCache.defaultMemorySource;
}

+ (BOOL)setEnrollmentIdsJsonDictionary:(NSDictionary *)jsonDictionary
                           forClientId:(NSString *)clientId
                               context:(id<MSIDRequestContext>)context
                                 error:(NSError *__autoreleasing *)error
{
    return [self.sharedCache setMap:jsonDictionary memoryClientId:clientId ?: @"" context:context error:error];
}

+ (NSDictionary *)enrollmentIdsJsonDictionaryForClientId:(NSString *)clientId
                                                 context:(id<MSIDRequestContext>)context
                                                   error:(NSError *__autoreleasing *)error
{
    return [self.sharedCache mapForMemoryClientId:clientId ?: @"" context:context error:error];
}

+ (NSString *)enrollmentIdForHomeAccountId:(NSString *)homeAccountId
                              legacyUserId:(NSString *)legacyUserId
                               forClientId:(NSString *)clientId
                                   context:(id<MSIDRequestContext>)context
                                     error:(NSError *__autoreleasing *)error
{
    NSDictionary *map = [self enrollmentIdsJsonDictionaryForClientId:clientId context:context error:error];
    return [self enrollmentIdInMap:map homeAccountId:homeAccountId legacyUserId:legacyUserId context:context];
}

- (NSString *)enrollmentIdForHomeAccountId:(NSString *)homeAccountId
                              legacyUserId:(NSString *)legacyUserId
                             configuration:(MSIDConfiguration *)configuration
{
    NSString *key = [self memoryClientId:configuration.clientId brokerClientId:configuration.brokerEnrollmentClientId];
    NSDictionary *map = [self mapForMemoryClientId:key context:nil error:nil];
    return [MSIDIntuneEnrollmentIdsCache enrollmentIdInMap:map homeAccountId:homeAccountId legacyUserId:legacyUserId context:nil];
}

- (instancetype)initWithDataSource:(id<MSIDIntuneCacheDataSource>)dataSource
{
    self = [super init];
    if (self)
    {
        _dataSource = dataSource;
    }
    return self;
}

+ (void)setSharedCache:(MSIDIntuneEnrollmentIdsCache *)cache
{
    @synchronized(self)
    {
        if (cache == nil) return;
        
        s_sharedCache = cache;
    }
}

+ (MSIDIntuneEnrollmentIdsCache *)sharedCache
{
    @synchronized(self)
    {
        if (!s_sharedCache)
        {
            s_sharedCache = [[MSIDIntuneEnrollmentIdsCache alloc] initWithDataSource:self.defaultMemorySource];
        }
        
        return s_sharedCache;
    }
}

- (NSString *)enrollmentIdForUserObjectId:(NSString *)userObjectId
                                 tenantId:(NSString *)tenantId
                                  context:(id<MSIDRequestContext>)context
                                    error:(NSError *__autoreleasing*)error
{
    if (!userObjectId || !tenantId) return nil;
    
    NSDictionary *jsonDictionary = [self enrollmentIdsJsonDictionaryWithContext:context error:error];
    
    NSArray *enrollIds = [jsonDictionary objectForKey:MSID_INTUNE_ENROLLMENT_ID_ARRAY];
    for (NSDictionary *enrollIdDic in enrollIds)
    {
        if ([enrollIdDic[MSID_INTUNE_OID] isEqualToString:userObjectId] &&
            [enrollIdDic[MSID_INTUNE_TID] isEqualToString:tenantId])
        {
            return enrollIdDic[MSID_INTUNE_ENROLL_ID];
        }
    }
    
    return nil;
}

- (NSString *)enrollmentIdForHomeAccountId:(NSString *)homeAccountId
                              legacyUserId:(NSString *)legacyUserId
                                   context:(id<MSIDRequestContext>)context
                                     error:(NSError *__autoreleasing*)error
{
    NSDictionary *map = [self enrollmentIdsJsonDictionaryWithContext:context error:error];
    return [MSIDIntuneEnrollmentIdsCache enrollmentIdInMap:map homeAccountId:homeAccountId legacyUserId:legacyUserId context:context];
}

+ (NSString *)enrollmentIdInMap:(NSDictionary *)map homeAccountId:(NSString *)homeAccountId
                   legacyUserId:(NSString *)legacyUserId context:(id<MSIDRequestContext>)context
{
    NSArray *rows = map[MSID_INTUNE_ENROLLMENT_ID_ARRAY];
    
    // If homeAccountID is provided, try to match by it first.
    if (homeAccountId)
    {
        NSString *match = [self queryEnrollmentIdWithKey:MSID_INTUNE_HOME_ACCOUNT_ID validationId:homeAccountId rows:rows context:context];
        if (match)
        {
            return match;
        }
    }
    
    // If legacy userID is provided, try to match by userID.
    if (legacyUserId)
    {
        NSString *match = [self queryEnrollmentIdWithKey:MSID_INTUNE_USER_ID validationId:legacyUserId rows:rows context:context];
        if (match)
        {
            return match;
        }
    }
    
    // If we haven't found an exact match yet, fallback to any enrollment ID to support no userID or single userID scenarios
    // only if homeAccountId and legacyId are both empty
    if ([NSString msidIsStringNilOrBlank:homeAccountId] && [NSString msidIsStringNilOrBlank:legacyUserId])
    {
        return rows.firstObject[MSID_INTUNE_ENROLL_ID];
    }
    
    return nil;
}

- (NSString *)enrollmentIdForHomeAccountId:(NSString *)homeAccountId
                                   context:(id<MSIDRequestContext>)context
                                     error:(NSError *__autoreleasing*)error
{
    NSArray *rows = [self fetchAllEnrollmentIdsWithContext:context error:error];
    return [MSIDIntuneEnrollmentIdsCache queryEnrollmentIdWithKey:MSID_INTUNE_HOME_ACCOUNT_ID validationId:homeAccountId rows:rows context:context];
}

- (NSString *)enrollmentIdForUserId:(NSString *)userId
                            context:(id<MSIDRequestContext>)context
                              error:(NSError *__autoreleasing*)error
{
    NSArray *rows = [self fetchAllEnrollmentIdsWithContext:context error:error];
    return [MSIDIntuneEnrollmentIdsCache queryEnrollmentIdWithKey:MSID_INTUNE_USER_ID validationId:userId rows:rows context:context];
}

+ (NSString *)queryEnrollmentIdWithKey:(NSString *)key validationId:(NSString *)validationId
                                 rows:(NSArray *)enrollIds context:(id<MSIDRequestContext>)context
{
    validationId = validationId.msidNormalizedString;
    for (NSDictionary *enrollIdDic in enrollIds)
    {
        if ([[enrollIdDic[key] msidNormalizedString] isEqualToString:validationId])
        {
            NSString *enrollmentId = enrollIdDic[MSID_INTUNE_ENROLL_ID];
            MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Queried by %@, enrollment id read from intune cache : %@.", key, enrollmentId ? MSID_PII_LOG_MASKABLE(enrollmentId) : enrollmentId);
            return enrollIdDic[MSID_INTUNE_ENROLL_ID];
        }
    }
    
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"%@ is passed in, but cannot find matching enrollment id.", key);
    return nil;
}


- (NSString *)enrollmentIdIfAvailableWithContext:(id<MSIDRequestContext>)context
                                           error:(NSError *__autoreleasing*)error
{
    NSArray *enrollIds = [self fetchAllEnrollmentIdsWithContext:context error:error];
    if (enrollIds)
    {
        NSDictionary *enrollIdDic = enrollIds.firstObject;
        NSString *enrollmentId = enrollIdDic[MSID_INTUNE_ENROLL_ID];
        MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"Enrollment id read from intune cache : %@ by using the first object in cache", enrollmentId ? MSID_PII_LOG_MASKABLE(enrollmentId) : enrollmentId);
        return enrollmentId;
    }
    
    return nil;
}

- (NSArray *)fetchAllEnrollmentIdsWithContext:(id<MSIDRequestContext>)context
                                         error:(NSError *__autoreleasing*)error
{
    NSDictionary *jsonDictionary = [self enrollmentIdsJsonDictionaryWithContext:context error:error];
    if (!jsonDictionary)
    {
        return nil;
    }
    
    NSArray *enrollIds = [jsonDictionary objectForKey:MSID_INTUNE_ENROLLMENT_ID_ARRAY];
    MSID_LOG_WITH_CTX(MSIDLogLevelInfo, context, @"%d enrollmentId(s) found in cache", (int)enrollIds.count);
    return enrollIds;
}

- (BOOL)setEnrollmentIdsJsonDictionary:(NSDictionary *)jsonDictionary
                               context:(id<MSIDRequestContext>)context
                                 error:(NSError *__autoreleasing*)error
{
    return [self setMap:jsonDictionary memoryClientId:[self memoryClientIdForContext:context] context:context error:error];
}

- (BOOL)setMap:(NSDictionary *)jsonDictionary memoryClientId:(NSString *)clientId
       context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    if (![self isValid:jsonDictionary context:context error:error]) return NO;
    if (clientId)
    {
        clientId = clientId.msidNormalizedString;
        if (!clientId.length)
        {
            MSIDFillAndLogError(error, MSIDErrorInvalidInternalParameter, @"Cannot update in-memory enrollment IDs without a client ID.", context.correlationId);
            return NO;
        }
        id<MSIDIntuneCacheDataSource> source = self.memorySource;
        @synchronized (source)
        {
            if (jsonDictionary)
            {
                [source setJsonDictionary:@{clientId: jsonDictionary} forKey:MSIDClientEnrollmentEntryKey];
            }
            else if ([source jsonDictionaryForKey:MSIDClientEnrollmentEntryKey][clientId])
            {
                [source removeObjectForKey:MSIDClientEnrollmentEntryKey];
            }
        }
    }
    else
    {
        [self.dataSource setJsonDictionary:jsonDictionary forKey:MSID_INTUNE_ENROLLMENT_ID_KEY];
    }
    return YES;
}

- (NSDictionary *)enrollmentIdsJsonDictionaryWithContext:(id<MSIDRequestContext>)context
                                                   error:(NSError *__autoreleasing*)error
{
    return [self mapForMemoryClientId:[self memoryClientIdForContext:context] context:context error:error];
}

- (NSDictionary *)mapForMemoryClientId:(NSString *)clientId context:(id<MSIDRequestContext>)context error:(NSError *__autoreleasing *)error
{
    NSDictionary *jsonDictionary;
    if (clientId)
    {
        NSString *owner = clientId.msidNormalizedString;
        jsonDictionary = owner.length ? [self.memorySource jsonDictionaryForKey:MSIDClientEnrollmentEntryKey][owner] : nil;
    }
    else
    {
        jsonDictionary = [self.dataSource jsonDictionaryForKey:MSID_INTUNE_ENROLLMENT_ID_KEY];
    }
    if (![self isValid:jsonDictionary context:context error:error]) return nil;
    
    return jsonDictionary;
}

- (void)clear
{
    [self.dataSource removeObjectForKey:MSID_INTUNE_ENROLLMENT_ID_KEY];
    if ([self.dataSource isKindOfClass:MSIDIntuneInMemoryCacheDataSource.class])
    {
        @synchronized (self.dataSource)
        {
            [self.dataSource removeObjectForKey:MSIDClientEnrollmentEntryKey];
        }
    }
}

#pragma mark - Private

- (NSString *)memoryClientIdForContext:(id<MSIDRequestContext>)context
{
    if (![(NSObject *)context isKindOfClass:MSIDRequestParameters.class])
    {
        return nil;
    }
    MSIDRequestParameters *parameters = (MSIDRequestParameters *)context;
    return [self memoryClientId:parameters.clientId brokerClientId:parameters.brokerEnrollmentClientId];
}

- (NSString *)memoryClientId:(NSString *)clientId brokerClientId:(NSString *)brokerClientId
{
    // nil selects legacy storage. An unidentified memory request must miss rather than use it.
    if (brokerClientId || [self.dataSource isKindOfClass:MSIDIntuneInMemoryCacheDataSource.class])
    {
        return brokerClientId ?: clientId ?: @"";
    }
    return nil;
}

- (BOOL)isValid:(NSDictionary *)json
        context:(id<MSIDRequestContext>)context
          error:(NSError *__autoreleasing*)error
{
    if (!json) return YES;
    
    NSString *errorDescription = @"Intune Enrollment ID JSON structure is incorrect.";
    __auto_type validationError = MSIDCreateError(MSIDErrorDomain, MSIDErrorInternal, errorDescription, nil, nil, nil, context.correlationId, nil, NO);
    
    if (![json isKindOfClass:NSDictionary.class])
    {
        if (error) *error = validationError;
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Intune Enrollment ID JSON structure is incorrect (json not a dictionary).");
        
        return NO;
    }
    
    NSArray *enrollIds = json[MSID_INTUNE_ENROLLMENT_ID_ARRAY];
    
    if (![enrollIds isKindOfClass:NSArray.class])
    {
        if (error) *error = validationError;
        MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Intune Enrollment ID JSON structure is incorrect (enrollIds not an array).");
        
        return NO;
    }
    
    for (NSDictionary *enrollIdDic in enrollIds)
    {
        if (![enrollIdDic isKindOfClass:NSDictionary.class])
        {
            if (error) *error = validationError;
            MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Intune Enrollment ID JSON structure is incorrect (enrollIdDic not an array).");
            
            return NO;
        }
        
        NSString *enrollId = enrollIdDic[MSID_INTUNE_ENROLL_ID];
        if (enrollId)
        {
            if (![enrollId isKindOfClass:NSString.class])
            {
                if (error) *error = validationError;
                MSID_LOG_WITH_CTX(MSIDLogLevelError, context, @"Intune Enrollment ID JSON structure is incorrect (enrollId not a string).");
                
                return NO;
            }
        }
    }
    
    return YES;
}

@end
