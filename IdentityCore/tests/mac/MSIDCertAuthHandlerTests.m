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

#import <XCTest/XCTest.h>
#import <WebKit/WebKit.h>
#import <Security/Security.h>
#import "MSIDCertAuthHandler.h"
#import "MSIDCertAuthIdentityProviding.h"
#import "MSIDDIContainer.h"
#import "MSIDFlightManager.h"
#import "MSIDFlightManagerMockProvider.h"
#import "MSIDConstants.h"
#import "MSIDBasicContext.h"
#import "MSIDCertificateChooser.h"
#import <dlfcn.h>

// A throwaway, self-signed DER certificate (base64) used only to obtain a real,
// CFRelease-safe Security object for tests that need a non-NULL identity to flow
// through the handler. Identity validity is controlled via the fake provider
// (see MSIDFakeCertAuthIdentityProvider.validityResult), so this certificate's
// expiry is irrelevant and the tests never become time-dependent.
static NSString *const kMSIDTestCertBase64 =
    @"MIIDQzCCAiugAwIBAgIUB2VNuPzb/F6+tbWxz22smxWggzUwDQYJKoZIhvcNAQELBQAwMTEvMC0GA1UE"
    @"AwwmTVNJRENlcnRBdXRoSGFuZGxlclRlc3RzIFRlc3QgSWRlbnRpdHkwHhcNMjYwNjIyMjEyNzA0WhcN"
    @"MzYwNjE5MjEyNzA0WjAxMS8wLQYDVQQDDCZNU0lEQ2VydEF1dGhIYW5kbGVyVGVzdHMgVGVzdCBJZGVu"
    @"dGl0eTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALMeoGpTbJs3uW09nvm029IIyK/R5f4a"
    @"3w6FwkYerxDOGwp3VJu8fVTqRefxJRpX/8sjbUTv/u3Nc/rdp9Wa/maM5Ue/gWsPnwUP3FsTj7cd1M7"
    @"wNXVw7/neCwB5LIv4mQ+7pbQaxX0F3GC7t53hcxv6KI7rtnOsGiyrT5aN22XkHR+LzdWFA5AxWTT3+t"
    @"FT9JX+CHXtD/aW9o8I2000ecBIjEceD2HnTQX1VHrOeVPeiv3mrFQs5X42zloKiiEiG1KomfsTt0e/F"
    @"KFKM/4g5k+lC9iuxAWMjMEX4YzVZts3N6Ux3psPCMzp6/j3I8oIeh4m4BDo+qpOqcMrvDFqvTMCAwEA"
    @"AaNTMFEwHQYDVR0OBBYEFG9Z6HudYdSBYk8IoE4ItxemqTFkMB8GA1UdIwQYMBaAFG9Z6HudYdSBYk8I"
    @"oE4ItxemqTFkMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggEBAHeRQKRmcTkeEbb5KBfj"
    @"Y6hRQPB/4jkrkrmaqhg9NoTRhDDeM8ZQX130uMCeypcOdn0v5jcEY8vpJAgHGcCnNrrmO3wucJnvx+T"
    @"HTi3nh2kUDQjgjrwlSqfWOC4hUVo+nbPZLxcKkYueT8B9Sh0EBnhE2PvEQGIVZXtVAoVX4cVrsBvDqX"
    @"/G2pOXW/GEFTjilKa6HmKEDTDxhflUsMUgEfhY4mo5LWE5JKSwFdyZNpj4aE8Er4c8ccmDiLAGioVSS"
    @"ReobD0wjGBHjxF7AW2FZGf+x4USpsHfZCph8+n8R+TgxbDdtvIcQ8jfV1XKaIDszed6SdnzIVR1HOY7"
    @"cnnIAks=";

#pragma mark - Mock Protection Space

@interface MSIDMockProtectionSpace : NSURLProtectionSpace
@property (nonatomic, copy) NSString *mockHost;
@property (nonatomic, strong) NSArray<NSData *> *mockDistinguishedNames;
@end

@implementation MSIDMockProtectionSpace

- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                    protocol:(NSString *)protocol
                       realm:(NSString *)realm
        authenticationMethod:(NSString *)authenticationMethod
{
    self = [super initWithHost:host
                          port:port
                      protocol:protocol
                         realm:realm
          authenticationMethod:authenticationMethod];
    if (self)
    {
        _mockHost = [host copy];
    }
    return self;
}

- (NSString *)host
{
    return self.mockHost;
}

- (NSArray<NSData *> *)distinguishedNames
{
    return self.mockDistinguishedNames;
}

@end

#pragma mark - Mock Authentication Challenge

@interface MSIDMockAuthenticationChallenge : NSURLAuthenticationChallenge
@property (nonatomic, strong) NSURLProtectionSpace *mockProtectionSpace;
@end

@implementation MSIDMockAuthenticationChallenge

- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space
{
    self = [super initWithProtectionSpace:space
                       proposedCredential:nil
                     previousFailureCount:0
                          failureResponse:nil
                                    error:nil
                                   sender:(id<NSURLAuthenticationChallengeSender>)[[NSObject alloc] init]];
    if (self)
    {
        _mockProtectionSpace = space;
    }
    return self;
}

- (NSURLProtectionSpace *)protectionSpace
{
    return self.mockProtectionSpace;
}

@end

#pragma mark - Mock WebView

@interface MSIDMockWebView : WKWebView
@property (nonatomic, strong) NSURL *mockURL;
@end

@implementation MSIDMockWebView

- (NSURL *)URL
{
    return self.mockURL;
}

@end

#pragma mark - Fake Identity Provider (DI seam)

// Conforms to the production seam protocol so tests can drive every branch of
// handleChallenge: without touching the Keychain or presenting UI. Installed via
// -[MSIDDIContainer registerProtocol:lifetime:factory:] in -setUp.
@interface MSIDFakeCertAuthIdentityProvider : NSObject <MSIDCertAuthIdentityProviding>

// When non-nil, copyPreferredIdentityForHost: returns preferredIdentity only for
// this exact host (NULL for any other host). nil means "no preferred identity".
@property (class, nonatomic, copy, nullable) NSString *preferredIdentityHost;
// When YES, the legacy URL-string fallback seam returns the shared preferred
// identity (regardless of the URL string). Decoupled from the webview's actual
// URL so the fallback branch is deterministically testable.
@property (class, nonatomic, assign) BOOL urlStringLookupSucceeds;
// Result of isIdentityValid:.
@property (class, nonatomic, assign) BOOL validityResult;
// Identity handed back from the simulated cert picker (NULL == user cancelled).
@property (class, nonatomic, assign) SecIdentityRef promptIdentity;

// Recording.
@property (class, nonatomic, readonly) NSArray<NSString *> *queriedHosts;      // hosts passed to copyPreferredIdentityForHost:
@property (class, nonatomic, readonly) NSArray<NSString *> *queriedURLStrings; // url strings passed to copyPreferredIdentityForURLString:
@property (class, nonatomic, readonly) NSArray<NSString *> *setPreferredHosts; // hosts passed to setPreferredIdentity:
@property (class, nonatomic, readonly) BOOL promptInvoked;

+ (void)reset;

@end

@implementation MSIDFakeCertAuthIdentityProvider

static NSString *gPreferredIdentityHost = nil;
static BOOL gUrlStringLookupSucceeds = NO;
static BOOL gValidityResult = NO;
static SecIdentityRef gPromptIdentity = NULL;
static SecIdentityRef gPreferredIdentity = NULL; // owned by the test, shared backing object
static NSMutableArray<NSString *> *gQueriedHosts = nil;
static NSMutableArray<NSString *> *gQueriedURLStrings = nil;
static NSMutableArray<NSString *> *gSetPreferredHosts = nil;
static BOOL gPromptInvoked = NO;

+ (NSString *)preferredIdentityHost { return gPreferredIdentityHost; }
+ (void)setPreferredIdentityHost:(NSString *)v { gPreferredIdentityHost = [v copy]; }

+ (BOOL)urlStringLookupSucceeds { return gUrlStringLookupSucceeds; }
+ (void)setUrlStringLookupSucceeds:(BOOL)v { gUrlStringLookupSucceeds = v; }

+ (BOOL)validityResult { return gValidityResult; }
+ (void)setValidityResult:(BOOL)v { gValidityResult = v; }

+ (SecIdentityRef)promptIdentity { return gPromptIdentity; }
+ (void)setPromptIdentity:(SecIdentityRef)v { gPromptIdentity = v; }

+ (NSArray<NSString *> *)queriedHosts { return [gQueriedHosts copy]; }
+ (NSArray<NSString *> *)queriedURLStrings { return [gQueriedURLStrings copy]; }
+ (NSArray<NSString *> *)setPreferredHosts { return [gSetPreferredHosts copy]; }
+ (BOOL)promptInvoked { return gPromptInvoked; }

// Test-only backing identity used by tests that need a non-NULL preferred identity.
+ (void)setSharedPreferredIdentity:(SecIdentityRef)identity { gPreferredIdentity = identity; }

+ (void)reset
{
    gPreferredIdentityHost = nil;
    gUrlStringLookupSucceeds = NO;
    gValidityResult = NO;
    gPromptIdentity = NULL;
    gPreferredIdentity = NULL;
    gQueriedHosts = [NSMutableArray new];
    gQueriedURLStrings = [NSMutableArray new];
    gSetPreferredHosts = [NSMutableArray new];
    gPromptInvoked = NO;
}

#pragma mark MSIDCertAuthIdentityProviding

+ (SecIdentityRef)copyPreferredIdentityForHost:(NSString *)host
                            distinguishedNames:(__unused NSArray<NSData *> *)distinguishedNames
{
    [gQueriedHosts addObject:(host ?: @"")];

    if (gPreferredIdentityHost && [gPreferredIdentityHost isEqualToString:host] && gPreferredIdentity)
    {
        // Honour the +1 contract (CF_RETURNS_RETAINED) declared on the protocol.
        CFRetain(gPreferredIdentity);
        return gPreferredIdentity;
    }

    return NULL;
}

+ (SecIdentityRef)copyPreferredIdentityForURLString:(NSString *)urlString
                                 distinguishedNames:(__unused NSArray<NSData *> *)distinguishedNames
{
    [gQueriedURLStrings addObject:(urlString ?: @"")];

    if (gUrlStringLookupSucceeds && gPreferredIdentity)
    {
        // Honour the +1 contract (CF_RETURNS_RETAINED) declared on the protocol.
        CFRetain(gPreferredIdentity);
        return gPreferredIdentity;
    }

    return NULL;
}

+ (BOOL)isIdentityValid:(SecIdentityRef)identity
                context:(__unused id<MSIDRequestContext>)context
{
    // A NULL identity is never valid; mirror the production semantics so a missing
    // preferred identity falls through to the picker instead of being treated as usable.
    if (identity == NULL)
    {
        return NO;
    }

    return gValidityResult;
}

+ (OSStatus)setPreferredIdentity:(__unused SecIdentityRef)identity
                         forHost:(NSString *)host
                     keyUsageRef:(__unused CFArrayRef)keyUsage
{
    [gSetPreferredHosts addObject:(host ?: @"")];
    return errSecSuccess;
}

+ (void)promptUserForIdentity:(__unused NSArray *)issuers
                         host:(__unused NSString *)host
                      webview:(__unused WKWebView *)webview
                correlationId:(__unused NSUUID *)correlationId
            completionHandler:(void (^)(SecIdentityRef identity))completionHandler
{
    gPromptInvoked = YES;
    // The production prompt callback is invoked on the main queue; mirror that.
    dispatch_async(dispatch_get_main_queue(), ^{
        completionHandler(gPromptIdentity);
    });
}

@end

#pragma mark - Diagnostic Test Double

@interface MSIDCertAuthDiagnostics (Testing)

+ (void)captureIdentityInventoryWithDistinguishedNames:(NSArray<NSData *> *)names
                                          correlationId:(NSUUID *)correlationId
                                             completion:(void (^)(BOOL captureStarted))completion;
+ (NSDictionary *)distinguishedNameHashSummaryForCertificate:(SecCertificateRef)certificate;
+ (NSArray *)certificatesFromTrust:(SecTrustRef)trust useModernAPI:(BOOL)useModernAPI;
+ (void)resetDiagnosticState;
+ (BOOL)beginIdentityInventoryCaptureForCorrelationId:(NSUUID *)correlationId;
+ (void)recordInventoryValues:(NSDictionary *)values correlationId:(NSUUID *)correlationId;
+ (nullable NSDictionary *)challengeStateForCorrelationId:(NSUUID *)correlationId challengeIndex:(NSUInteger)challengeIndex;
+ (NSArray<NSDictionary *> *)stageEntriesFromQueryResult:(nullable id)queryResult;
+ (NSDictionary *)details:(NSDictionary *)details byApplyingStageAttributes:(nullable NSDictionary *)attributes;

@end

@interface MSIDTestCertAuthDiagnostics : MSIDCertAuthDiagnostics

+ (void)reset;
+ (void)setTokenState:(NSUInteger)tokenState;
+ (NSArray<NSNumber *> *)capturedTokenStates;

@end

@implementation MSIDTestCertAuthDiagnostics

static NSUInteger MSIDTestDiagnosticTokenState = 0;
static NSMutableArray<NSNumber *> *MSIDTestDiagnosticCapturedTokenStates = nil;

+ (void)reset
{
    @synchronized(self)
    {
        MSIDTestDiagnosticTokenState = 0;
        MSIDTestDiagnosticCapturedTokenStates = [NSMutableArray new];
    }
}

+ (void)setTokenState:(NSUInteger)tokenState
{
    @synchronized(self)
    {
        MSIDTestDiagnosticTokenState = tokenState;
    }
}

+ (NSArray<NSNumber *> *)capturedTokenStates
{
    @synchronized(self)
    {
        return [MSIDTestDiagnosticCapturedTokenStates copy];
    }
}

+ (void)captureIdentityInventoryWithDistinguishedNames:(__unused NSArray<NSData *> *)names
                                           correlationId:(__unused NSUUID *)correlationId
{
    @synchronized(self)
    {
        [MSIDTestDiagnosticCapturedTokenStates addObject:@(MSIDTestDiagnosticTokenState)];
    }
}

@end

#pragma mark - Test Class

@interface MSIDCertAuthHandlerTests : XCTestCase

@property (nonatomic, strong) MSIDFlightManagerMockProvider *flightProvider;
@property (nonatomic, assign) SecIdentityRef testIdentity; // SecCertificateRef cast as SecIdentityRef

- (void)runChallengeWithHost:(NSString *)host
                  webviewURL:(NSURL *)webviewURL
                 disposition:(NSURLSessionAuthChallengeDisposition *)outDisposition
                  credential:(NSURLCredential * __autoreleasing *)outCredential;

@end

@implementation MSIDCertAuthHandlerTests

#pragma mark - Setup / Teardown

- (void)setUp
{
    [super setUp];

    // Enable identity persistence by default (flight = NO means NOT disabled).
    // Enable the origin-confusion fix by default (flight = YES) so the existing
    // secure-behavior tests below block cross-host fallback; the flag-OFF legacy
    // behavior is covered explicitly in its own tests.
    self.flightProvider = [MSIDFlightManagerMockProvider new];
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_DIAGNOSTICS: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFlightManager.sharedInstance.flightProvider = self.flightProvider;

    // A real, CFRelease-safe Security object used wherever a non-NULL identity is
    // required to flow through the handler. Validity is controlled by the fake, so
    // a certificate (rather than a full identity) is sufficient and keeps the test
    // free of any Keychain dependency.
    NSData *certData = [[NSData alloc] initWithBase64EncodedString:kMSIDTestCertBase64 options:0];
    self.testIdentity = (SecIdentityRef)SecCertificateCreateWithData(NULL, (__bridge CFDataRef)certData);

    [MSIDFakeCertAuthIdentityProvider reset];
    [MSIDTestCertAuthDiagnostics reset];
    [MSIDCertAuthDiagnostics resetDiagnosticState];
    [MSIDCertAuthDiagnostics setLogLevel:MSIDLogLevelWarning];
    [MSIDFakeCertAuthIdentityProvider setSharedPreferredIdentity:self.testIdentity];

    [[MSIDDIContainer sharedInstance] registerProtocol:@protocol(MSIDCertAuthIdentityProviding)
                                              lifetime:MSIDDIContainerLifetimeTransient
                                               factory:^id { return (id)[MSIDFakeCertAuthIdentityProvider class]; }];
}

- (void)tearDown
{
    [MSIDFakeCertAuthIdentityProvider reset];
    [MSIDTestCertAuthDiagnostics reset];
    [MSIDCertAuthDiagnostics resetDiagnosticState];
    [MSIDCertAuthDiagnostics setLogLevel:MSIDLogLevelWarning];
    [[MSIDDIContainer sharedInstance] reset];
    MSIDFlightManager.sharedInstance.flightProvider = nil;

    if (self.testIdentity)
    {
        CFRelease(self.testIdentity);
        self.testIdentity = NULL;
    }

    [super tearDown];
}

#pragma mark - Helpers

- (NSURLAuthenticationChallenge *)challengeWithHost:(NSString *)host
{
    MSIDMockProtectionSpace *space =
        [[MSIDMockProtectionSpace alloc] initWithHost:host
                                                 port:443
                                             protocol:NSURLProtectionSpaceHTTPS
                                                realm:nil
                                 authenticationMethod:NSURLAuthenticationMethodClientCertificate];
    space.mockDistinguishedNames = @[];
    return [[MSIDMockAuthenticationChallenge alloc] initWithProtectionSpace:space];
}

// Drives handleChallenge: and returns the disposition / credential passed to the
// completion handler. Returns the disposition through the out-params.
- (void)runChallengeWithHost:(NSString *)host
                  disposition:(NSURLSessionAuthChallengeDisposition *)outDisposition
                   credential:(NSURLCredential * __autoreleasing *)outCredential
{
    NSURL *webviewURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/authorize", host]];
    [self runChallengeWithHost:host
                    webviewURL:webviewURL
                   disposition:outDisposition
                    credential:outCredential];
}

- (void)runChallengeWithHost:(NSString *)host
                  webviewURL:(NSURL *)webviewURL
                 disposition:(NSURLSessionAuthChallengeDisposition *)outDisposition
                  credential:(NSURLCredential * __autoreleasing *)outCredential
{
    NSURLAuthenticationChallenge *challenge = [self challengeWithHost:host];
    MSIDMockWebView *webview = [[MSIDMockWebView alloc] initWithFrame:NSZeroRect];
    webview.mockURL = webviewURL;
    MSIDBasicContext *context = [MSIDBasicContext new];

    XCTestExpectation *expectation = [self expectationWithDescription:@"completion called once"];

    __block NSURLSessionAuthChallengeDisposition disposition = NSURLSessionAuthChallengePerformDefaultHandling;
    __block NSURLCredential *credential = nil;
    __block NSInteger completionCount = 0;

    BOOL handled = [MSIDCertAuthHandler handleChallenge:challenge
                                                webview:webview
                                                context:context
                                      completionHandler:^(NSURLSessionAuthChallengeDisposition d,
                                                          NSURLCredential *c)
    {
        completionCount++;
        disposition = d;
        credential = c;
        [expectation fulfill];
    }];

    XCTAssertTrue(handled, @"handleChallenge: must return YES (challenge handled)");
    [self waitForExpectationsWithTimeout:5.0 handler:nil];
    XCTAssertEqual(completionCount, 1, @"Completion handler must be invoked exactly once");

    if (outDisposition) *outDisposition = disposition;
    if (outCredential) *outCredential = credential;
}

#pragma mark - Tests

// A trusted host with a stored preferred identity responds silently with a
// credential and never shows the picker. Verifies the legitimate CBA flow is
// preserved after the FR-1 fix.
- (void)testHandleChallenge_whenPreferredIdentityExistsForHost_shouldUseCredentialWithoutPrompting
{
    NSString *host = @"login.microsoftonline.com";
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = host;
    MSIDFakeCertAuthIdentityProvider.validityResult = YES;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:host disposition:&disposition credential:nil];

    XCTAssertEqual(disposition, NSURLSessionAuthChallengeUseCredential);
    XCTAssertFalse(MSIDFakeCertAuthIdentityProvider.promptInvoked, @"A stored preferred identity must not trigger the picker");
}

// No preferred identity for the host and the user cancels the picker: the handler
// must reject the protection space and must NOT send a credential.
- (void)testHandleChallenge_whenNoPreferredIdentityAndUserCancelsPrompt_shouldRejectProtectionSpace
{
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil; // lookup returns NULL
    MSIDFakeCertAuthIdentityProvider.validityResult = NO;
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;       // user cancels

    NSURLSessionAuthChallengeDisposition disposition;
    NSURLCredential *credential = nil;
    [self runChallengeWithHost:@"login.microsoftonline.com" disposition:&disposition credential:&credential];

    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
    XCTAssertNil(credential);
    XCTAssertNotEqual(disposition, NSURLSessionAuthChallengeUseCredential);
}

// FR-1 regression: the preferred-identity lookup must be keyed ONLY by the
// challenge host, never by the webview's top-level URL. The old, vulnerable code
// performed a second SecIdentityCopyPreferred(webview.URL.absoluteString) lookup.
- (void)testHandleChallenge_whenChallengeHostDiffersFromWebviewURL_shouldQueryPreferredIdentityWithChallengeHostOnly
{
    NSString *challengeHost = @"attacker.example.com";
    NSURL *webviewURL = [NSURL URLWithString:@"https://login.microsoftonline.com/authorize"];
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil; // no stored preference -> NULL
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;       // user cancels

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:challengeHost
                    webviewURL:webviewURL
                   disposition:&disposition
                    credential:nil];

    XCTAssertEqualObjects(MSIDFakeCertAuthIdentityProvider.queriedHosts, @[challengeHost],
                          @"Lookup must be performed exactly once, with the challenge host only");
    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedURLStrings.count, 0u,
                   @"Cross-host challenges must not use the top-level webview URL fallback");
}

// Security contract: an attacker-controlled host that issues a CBA challenge while
// the trusted page is loaded must NEVER receive the enterprise credential.
- (void)testHandleChallenge_whenAttackerHostHasNoPreferredIdentity_shouldNotUseCredential
{
    NSURL *webviewURL = [NSURL URLWithString:@"https://login.microsoftonline.com/authorize"];
    // A preferred identity exists for the trusted host, but the challenge comes
    // from the attacker host -> lookup for the attacker host returns NULL.
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = @"login.microsoftonline.com";
    MSIDFakeCertAuthIdentityProvider.validityResult = YES;
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL; // user cancels the picker

    NSURLSessionAuthChallengeDisposition disposition;
    NSURLCredential *credential = nil;
    [self runChallengeWithHost:@"attacker.example.com"
                    webviewURL:webviewURL
                   disposition:&disposition
                    credential:&credential];

    XCTAssertNotEqual(disposition, NSURLSessionAuthChallengeUseCredential,
                      @"The enterprise certificate must never be sent to an untrusted host");
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
    XCTAssertNil(credential);
}

// When the user picks a certificate in the prompt, the handler responds with a
// credential and persists the preference for the challenge host.
- (void)testHandleChallenge_whenUserSelectsIdentityInPrompt_shouldUseCredentialAndPersistPreferenceForHost
{
    NSString *host = @"login.microsoftonline.com";
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;          // no stored preference
    MSIDFakeCertAuthIdentityProvider.validityResult = NO;
    MSIDFakeCertAuthIdentityProvider.promptIdentity = self.testIdentity;   // user selects a cert

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:host disposition:&disposition credential:nil];

    XCTAssertEqual(disposition, NSURLSessionAuthChallengeUseCredential);
    XCTAssertEqualObjects(MSIDFakeCertAuthIdentityProvider.setPreferredHosts, @[host],
                          @"The selected identity must be persisted for the challenge host");
}

// When identity persistence is disabled by flight, the handler must skip the
// preferred-identity lookup entirely and go straight to the picker.
- (void)testHandleChallenge_whenIdentityPersistenceDisabled_shouldNotQueryPreferredIdentity
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @YES};
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL; // user cancels

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"login.microsoftonline.com" disposition:&disposition credential:nil];

    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedHosts.count, 0u,
                   @"Preferred-identity lookup must be skipped when persistence is disabled");
    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
}

#pragma mark - CBA diagnostics

- (void)testDiagnostics_whenFlightDisabled_shouldRemainEnabled
{
    XCTAssertFalse([MSIDFlightManager.sharedInstance boolForKey:MSID_FLIGHT_ENABLE_CBA_DIAGNOSTICS]);
    XCTAssertTrue([MSIDCertAuthDiagnostics isEnabled]);
    XCTAssertEqual([MSIDCertAuthDiagnostics logLevel], MSIDLogLevelWarning);
}

- (void)testDiagnosticInventory_whenSameCorrelation_shouldRunOnceAndNewCorrelationShouldRunAgain
{
    NSUUID *correlationId = [NSUUID UUID];
    XCTestExpectation *firstCaptureCompleted = [self expectationWithDescription:@"first capture completed"];
    [MSIDTestCertAuthDiagnostics setTokenState:1];

    [MSIDTestCertAuthDiagnostics
        captureIdentityInventoryWithDistinguishedNames:@[]
                                          correlationId:correlationId
                                             completion:^(BOOL captureStarted) {
        XCTAssertTrue(captureStarted);
        [firstCaptureCompleted fulfill];
    }];
    [self waitForExpectations:@[firstCaptureCompleted] timeout:5.0];

    __block BOOL duplicateCompletionCalled = NO;
    [MSIDTestCertAuthDiagnostics
        captureIdentityInventoryWithDistinguishedNames:@[]
                                          correlationId:correlationId
                                             completion:^(BOOL captureStarted) {
        XCTAssertFalse(captureStarted);
        duplicateCompletionCalled = YES;
    }];
    XCTAssertTrue(duplicateCompletionCalled);
    XCTAssertEqualObjects([MSIDTestCertAuthDiagnostics capturedTokenStates], (@[@1]));

    XCTestExpectation *newCorrelationCompleted = [self expectationWithDescription:@"new correlation completed"];
    [MSIDTestCertAuthDiagnostics setTokenState:2];
    [MSIDTestCertAuthDiagnostics
        captureIdentityInventoryWithDistinguishedNames:@[]
                                          correlationId:[NSUUID UUID]
                                             completion:^(BOOL captureStarted) {
        XCTAssertTrue(captureStarted);
        [newCorrelationCompleted fulfill];
    }];
    [self waitForExpectations:@[newCorrelationCompleted] timeout:5.0];

    XCTAssertEqualObjects([MSIDTestCertAuthDiagnostics capturedTokenStates], (@[@1, @2]));
}

- (void)testDiagnosticChallengeState_whenRetryFollowsFailedQueryBeforeInventory_shouldKeepFirstSummary
{
    NSUUID *correlationId = [NSUUID UUID];
    NSDictionary *inventory = @{@"classification": @"piv_filtered_by_issuer", @"unfiltered_piv": @1};

    XCTAssertTrue([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    [MSIDCertAuthDiagnostics recordProductionQueryForCorrelationId:correlationId
                                                            status:errSecItemNotFound
                                                       resultCount:0
                                                          pivCount:0];

    // Retry arrives while the first challenge's inventory is still running.
    XCTAssertFalse([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    NSDictionary *first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    XCTAssertEqualObjects(first[@"outcome"], @"production_query_not_found");
    XCTAssertEqualObjects(first[@"terminal_complete"], @YES);
    XCTAssertEqualObjects(first[@"summary_logged"], @NO);

    [MSIDCertAuthDiagnostics recordInventoryValues:inventory correlationId:correlationId];
    first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    NSDictionary *second = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:2];
    XCTAssertEqualObjects(first[@"summary_logged"], @YES);
    XCTAssertEqualObjects(first[@"outcome"], @"production_query_not_found");
    XCTAssertEqualObjects(first[@"classification"], @"piv_filtered_by_issuer");
    XCTAssertEqualObjects(second[@"challenge_index"], @2);
    XCTAssertEqualObjects(second[@"classification"], @"piv_filtered_by_issuer");
    XCTAssertEqualObjects(second[@"outcome"], @"pending");
    XCTAssertEqualObjects(second[@"summary_logged"], @NO);

    [MSIDCertAuthDiagnostics recordProductionQueryForCorrelationId:correlationId
                                                            status:errSecSuccess
                                                       resultCount:2
                                                          pivCount:1];
    [MSIDCertAuthDiagnostics recordOutcomeForCorrelationId:correlationId outcome:@"selected"];
    first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    second = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:2];
    XCTAssertEqualObjects(first[@"outcome"], @"production_query_not_found");
    XCTAssertEqualObjects(first[@"prod_status"], @(errSecItemNotFound));
    XCTAssertEqualObjects(second[@"outcome"], @"selected");
    XCTAssertEqualObjects(second[@"prod_status"], @(errSecSuccess));
    XCTAssertEqualObjects(second[@"summary_logged"], @YES);
}

- (void)testDiagnosticChallengeState_whenNextChallengeArrivesBeforeOutcome_shouldSupersedePrevious
{
    NSUUID *correlationId = [NSUUID UUID];

    XCTAssertTrue([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    [MSIDCertAuthDiagnostics recordInventoryValues:@{@"classification": @"piv_passed_to_picker"}
                                     correlationId:correlationId];
    XCTAssertFalse([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);

    NSDictionary *first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    NSDictionary *second = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:2];
    XCTAssertEqualObjects(first[@"outcome"], @"superseded_by_next_challenge");
    XCTAssertEqualObjects(first[@"summary_logged"], @YES);
    XCTAssertEqualObjects(second[@"inventory_complete"], @YES);
    XCTAssertEqualObjects(second[@"classification"], @"piv_passed_to_picker");
    XCTAssertEqualObjects(second[@"outcome"], @"pending");
}

- (void)testDiagnosticChallengeState_whenLateCallbackUsesEarlierChallengeKey_shouldNotUpdateNewerChallenge
{
    NSUUID *correlationId = [NSUUID UUID];

    XCTAssertTrue([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    NSString *firstKey = [MSIDCertAuthDiagnostics currentChallengeKeyForCorrelationId:correlationId];
    XCTAssertFalse([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    NSString *secondKey = [MSIDCertAuthDiagnostics currentChallengeKeyForCorrelationId:correlationId];
    XCTAssertNotNil(firstKey);
    XCTAssertNotEqualObjects(firstKey, secondKey);

    // Late callbacks from challenge 1 arrive after challenge 2 began.
    [MSIDCertAuthDiagnostics recordProductionQueryForChallengeKey:firstKey
                                                    correlationId:correlationId
                                                           status:errSecItemNotFound
                                                      resultCount:0
                                                         pivCount:0];
    [MSIDCertAuthDiagnostics recordPickerShownForChallengeKey:firstKey
                                                correlationId:correlationId
                                                        shown:YES];
    [MSIDCertAuthDiagnostics recordOutcomeForChallengeKey:firstKey
                                            correlationId:correlationId
                                                  outcome:@"cancelled"];

    NSDictionary *first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    NSDictionary *second = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:2];
    XCTAssertEqualObjects(first[@"outcome"], @"superseded_by_next_challenge");
    XCTAssertEqualObjects(first[@"prod_status"], @(errSecItemNotFound));
    XCTAssertEqualObjects(second[@"prod_status"], @"not_run");
    XCTAssertEqualObjects(second[@"picker_shown"], @"NO");
    XCTAssertEqualObjects(second[@"outcome"], @"pending");
    XCTAssertEqualObjects(second[@"terminal_complete"], @NO);

    [MSIDCertAuthDiagnostics recordOutcomeForChallengeKey:secondKey
                                            correlationId:correlationId
                                                  outcome:@"selected"];
    second = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:2];
    XCTAssertEqualObjects(second[@"outcome"], @"selected");
}

- (void)testDiagnosticChallengeState_whenChallengeKeyIsNil_shouldFallBackToCurrentChallenge
{
    NSUUID *correlationId = [NSUUID UUID];

    XCTAssertTrue([MSIDCertAuthDiagnostics beginIdentityInventoryCaptureForCorrelationId:correlationId]);
    [MSIDCertAuthDiagnostics recordOutcomeForChallengeKey:nil
                                            correlationId:correlationId
                                                  outcome:@"cancelled"];

    NSDictionary *first = [MSIDCertAuthDiagnostics challengeStateForCorrelationId:correlationId challengeIndex:1];
    XCTAssertEqualObjects(first[@"outcome"], @"cancelled");
    XCTAssertEqualObjects(first[@"terminal_complete"], @YES);
}

- (void)testDiagnosticStageEntries_whenResultShapesVary_shouldReturnRefEntries
{
    id certificate = (__bridge id)self.testIdentity;
    NSDictionary *entry = @{(id)kSecValueRef: certificate,
                            (id)kSecAttrTokenID: @"com.apple.pivtoken:ABC"};

    NSArray<NSDictionary *> *bareRef = [MSIDCertAuthDiagnostics stageEntriesFromQueryResult:certificate];
    XCTAssertEqual(bareRef.count, 1u);
    XCTAssertEqualObjects(bareRef.firstObject[(id)kSecValueRef], certificate);
    XCTAssertNil(bareRef.firstObject[(id)kSecAttrTokenID]);

    NSArray<NSDictionary *> *singleDictionary = [MSIDCertAuthDiagnostics stageEntriesFromQueryResult:entry];
    XCTAssertEqualObjects(singleDictionary, (@[entry]));

    NSArray *mixed = @[entry, certificate, @{(id)kSecAttrTokenID: @"no-ref"}, @"unexpected"];
    NSArray<NSDictionary *> *arrayEntries = [MSIDCertAuthDiagnostics stageEntriesFromQueryResult:mixed];
    XCTAssertEqual(arrayEntries.count, 2u);
    XCTAssertEqualObjects(arrayEntries[0], entry);
    XCTAssertEqualObjects(arrayEntries[1][(id)kSecValueRef], certificate);

    XCTAssertEqual([MSIDCertAuthDiagnostics stageEntriesFromQueryResult:nil].count, 0u);
}

- (void)testDiagnosticStageAttributes_whenPIVTokenIDPresent_shouldMarkIdentityAsPIV
{
    NSDictionary *details = @{@"is_piv": @NO, @"token_hash": @"unavailable", @"token_status": @(errSecItemNotFound)};
    NSString *tokenID = @"com.apple.pivtoken:ABC";

    NSDictionary *merged = [MSIDCertAuthDiagnostics details:details
                                  byApplyingStageAttributes:@{(id)kSecAttrTokenID: tokenID}];

    XCTAssertEqualObjects(merged[@"is_piv"], @YES);
    XCTAssertEqualObjects(merged[@"token_status"], @"stage_attributes");
    XCTAssertEqualObjects(merged[@"token_hash"],
                          [MSIDCertAuthDiagnostics sha256HashForData:[tokenID dataUsingEncoding:NSUTF8StringEncoding]]);
}

- (void)testDiagnosticStageAttributes_whenTokenIDIsNotPIVOrMissing_shouldNotMarkPIV
{
    NSDictionary *details = @{@"is_piv": @NO, @"token_hash": @"unavailable", @"token_status": @(errSecItemNotFound)};

    NSDictionary *otherToken = [MSIDCertAuthDiagnostics details:details
                                      byApplyingStageAttributes:@{(id)kSecAttrTokenID: @"com.apple.setoken"}];
    XCTAssertEqualObjects(otherToken[@"is_piv"], @NO);
    XCTAssertEqualObjects(otherToken[@"token_status"], @"stage_attributes");

    XCTAssertEqualObjects([MSIDCertAuthDiagnostics details:details byApplyingStageAttributes:@{}], details);
    XCTAssertEqualObjects([MSIDCertAuthDiagnostics details:details byApplyingStageAttributes:nil], details);
}

- (void)testDiagnosticIdentityQuery_whenIssuerFiltered_shouldMatchProductionQuery
{
    NSArray<NSData *> *issuers = @[[@"issuer-a" dataUsingEncoding:NSUTF8StringEncoding]];

    NSDictionary *productionQuery =
        [MSIDCertAuthDiagnostics productionIdentityQueryWithIssuers:issuers];
    NSDictionary *diagnosticQuery =
        [MSIDCertAuthDiagnostics diagnosticIdentityQueryWithIssuers:issuers
                                                      validityFilter:YES];

    XCTAssertEqualObjects(productionQuery, diagnosticQuery);
    XCTAssertEqualObjects(productionQuery[(id)kSecClass], (id)kSecClassIdentity);
    XCTAssertEqualObjects(productionQuery[(id)kSecReturnRef], @YES);
    XCTAssertEqualObjects(productionQuery[(id)kSecMatchLimit], (id)kSecMatchLimitAll);
    XCTAssertEqualObjects(productionQuery[(id)kSecMatchValidOnDate], (id)kCFNull);
    XCTAssertEqualObjects(productionQuery[(id)kSecMatchIssuers], issuers);
}

- (void)testDiagnosticHash_whenDataIsProvided_shouldReturnFullSHA256
{
    NSData *data = [@"issuer-a" dataUsingEncoding:NSUTF8StringEncoding];

    NSString *hash = [MSIDCertAuthDiagnostics sha256HashForData:data];

    XCTAssertEqualObjects(hash,
                          @"2ffef2582d74f7a2edf17ef8319ac849469c8943772c906cce7b78276b7a8dcf");
}

- (void)testDiagnosticDistinguishedNames_shouldHashEveryValueAndMatchOnlyEquivalentData
{
    NSData *issuerA = [@"issuer-a" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *issuerB = [@"issuer-b" dataUsingEncoding:NSUTF8StringEncoding];

    NSArray<NSString *> *hashes =
        [MSIDCertAuthDiagnostics hashesForDistinguishedNames:@[issuerA, issuerB]];

    XCTAssertEqualObjects(hashes, (@[
                                    @"2ffef2582d74f7a2edf17ef8319ac849469c8943772c906cce7b78276b7a8dcf",
                                    @"7cf2dd7318cfd1769dd957b614df205649d7acd307550cc8dc6372934c99d284"
                                    ]));
    BOOL matchingName =
        [MSIDCertAuthDiagnostics matchesAcceptableDistinguishedNames:@[issuerA]
                                           identityDistinguishedNames:@[issuerB, issuerA]];
    BOOL mismatchingName =
        [MSIDCertAuthDiagnostics matchesAcceptableDistinguishedNames:@[issuerA]
                                           identityDistinguishedNames:@[issuerB]];
    XCTAssertTrue(matchingName);
    XCTAssertFalse(mismatchingName);
}

- (void)testDiagnosticDistinguishedNames_whenAcceptableMatchesDirectIssuer_shouldMatchRawDER
{
    NSData *acceptable = [@"acceptable-raw" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *otherRaw = [@"different-raw" dataUsingEncoding:NSUTF8StringEncoding];

    NSDictionary *matchingSummary =
        [MSIDCertAuthDiagnostics
            distinguishedNameMatchSummaryWithAcceptableNames:@[acceptable]
                                             directIssuerNames:@[acceptable]
                                                   chainNames:@[otherRaw]];
    NSDictionary *mismatchingSummary =
        [MSIDCertAuthDiagnostics
            distinguishedNameMatchSummaryWithAcceptableNames:@[acceptable]
                                             directIssuerNames:@[otherRaw]
                                                   chainNames:@[otherRaw]];

    XCTAssertEqualObjects(matchingSummary[@"acceptable_dn_match"], @"YES");
    XCTAssertEqualObjects(matchingSummary[@"acceptable_dn_match_chain"], @"NO");
    XCTAssertEqualObjects(mismatchingSummary[@"acceptable_dn_match"], @"NO");
    XCTAssertEqualObjects(mismatchingSummary[@"acceptable_dn_match_chain"], @"NO");
}

- (void)testDiagnosticDistinguishedNameHashes_whenCertificateAvailable_shouldHashRawIssuer
{
    NSDictionary *summary =
        [MSIDCertAuthDiagnostics
            distinguishedNameHashSummaryForCertificate:(SecCertificateRef)self.testIdentity];

    BOOL rawSequenceAvailable = dlsym(RTLD_DEFAULT, "SecCertificateCopyIssuerSequence") != NULL;
    NSString *rawIssuer = summary[@"issuer_raw"];
    if (rawSequenceAvailable)
    {
        XCTAssertEqual(rawIssuer.length, 64u);
    }
    else
    {
        XCTAssertEqualObjects(rawIssuer, @"unavailable");
    }
}

- (void)testDiagnosticProductionQuerySummary_whenQueryFails_shouldReportErrorAndEmptyCandidates
{
    NSString *summary =
        [MSIDCertAuthDiagnostics productionQuerySummaryForStatus:errSecItemNotFound
                                                     resultCount:0
                                                        pivCount:0
                                            candidateFingerprints:@[]
                                          candidateTokenIDHashes:@[]
                                                       queryKeys:@[@"class", @"issuers", @"matchlimit"]
                                                      issuerCount:1];

    XCTAssertTrue([summary containsString:@"status=-25300"]);
    XCTAssertTrue([summary containsString:@"result_count=0"]);
    XCTAssertTrue([summary containsString:@"piv_count=0"]);
    XCTAssertTrue([summary containsString:@"query_keys="]);
    XCTAssertTrue([summary containsString:@"issuer_count=1"]);
    XCTAssertTrue([summary containsString:@"candidate_fingerprints=("]);
    XCTAssertTrue([summary containsString:@"candidate_token_id_hashes=("]);
}

- (void)testDiagnosticChallengeSummary_shouldContainEveryRequiredField
{
    NSString *summary = [MSIDCertAuthDiagnostics challengeSummaryForValues:
                         @{@"path": @"embedded",
                           @"smartcard_ent": @"YES",
                           @"sandboxed": @"YES",
                           @"prod_status": @0,
                           @"prod_count": @2,
                           @"prod_piv": @1,
                           @"token_group_piv": @1,
                           @"token_certs_piv": @2,
                           @"unfiltered_piv": @1,
                           @"valid_piv": @1,
                           @"issuer_piv": @1,
                           @"classification": @"piv_passed_to_picker",
                           @"preferred_used": @"NO",
                           @"picker_shown": @"YES",
                           @"outcome": @"selected",
                           @"correlation_id": @"correlation"}];

    NSArray<NSString *> *fields = @[@"path=", @"smartcard_ent=", @"sandboxed=",
                                    @"prod_status=", @"prod_count=", @"prod_piv=",
                                    @"token_group_piv=", @"token_certs_piv=",
                                    @"unfiltered_piv=", @"valid_piv=", @"issuer_piv=",
                                    @"classification=", @"preferred_used=",
                                    @"picker_shown=", @"outcome=", @"challenge_index=",
                                    @"correlation_id="];
    for (NSString *field in fields)
    {
        XCTAssertTrue([summary containsString:field], @"Missing summary field %@", field);
    }
}

- (void)testDiagnosticPreferredIdentitySummary_whenFallbackBlocked_shouldDescribeDecision
{
    NSString *summary =
        [MSIDCertAuthDiagnostics
            preferredIdentityDecisionSummaryWithPersistenceEnabled:YES
                                                   exactHostResult:@"missed"
                                                  fallbackAttempted:NO
                                                     fallbackResult:@"not_attempted"
                                                fallbackBlockReason:@"cross_host_origin_policy"
                                                     validityResult:@"not_attempted"
                                                    fingerprintHash:nil
                                                      preferredUsed:NO];

    XCTAssertTrue([summary containsString:@"persistence_enabled=YES"]);
    XCTAssertTrue([summary containsString:@"exact_host_preference=missed"]);
    XCTAssertTrue([summary containsString:@"url_fallback_attempted=NO"]);
    XCTAssertTrue([summary containsString:@"url_fallback_block_reason=cross_host_origin_policy"]);
    XCTAssertTrue([summary containsString:@"preferred_fingerprint=unavailable"]);
    XCTAssertTrue([summary containsString:@"preferred_identity_used=NO"]);
}

- (void)testDiagnosticPanelOutcome_whenWebAuthFailsOrUserCancels_shouldClassifySeparately
{
    XCTAssertEqualObjects([MSIDCertificateChooserHelper panelOutcomeForReturnCode:NSModalResponseCancel
                                                                  webAuthFailure:NO
                                                                      hasIdentity:NO],
                          @"cancelled");
    XCTAssertEqualObjects([MSIDCertificateChooserHelper panelOutcomeForReturnCode:NSModalResponseCancel
                                                                  webAuthFailure:YES
                                                                      hasIdentity:NO],
                          @"web_auth_failure");
    XCTAssertEqualObjects([MSIDCertificateChooserHelper panelOutcomeForReturnCode:NSModalResponseOK
                                                                  webAuthFailure:NO
                                                                      hasIdentity:NO],
                          @"no_identity");
    XCTAssertEqualObjects([MSIDCertificateChooserHelper panelOutcomeForReturnCode:NSModalResponseOK
                                                                  webAuthFailure:NO
                                                                      hasIdentity:YES],
                          @"selected");
}

- (void)testDiagnosticTrustChain_whenLegacyEnumerationForced_shouldReturnCertificate
{
    SecCertificateRef certificate = (SecCertificateRef)self.testIdentity;
    SecPolicyRef policy = SecPolicyCreateBasicX509();
    SecTrustRef trust = NULL;
    OSStatus status = SecTrustCreateWithCertificates(certificate, policy, &trust);
    CFRelease(policy);
    XCTAssertEqual(status, errSecSuccess);
    XCTAssertNotNil((__bridge id)trust);
    XCTAssertEqual(SecTrustSetNetworkFetchAllowed(trust, false), errSecSuccess);

    NSArray *certificates = [MSIDCertAuthDiagnostics certificatesFromTrust:trust
                                                           useModernAPI:NO];
    XCTAssertGreaterThanOrEqual(certificates.count, 1u);
    if (certificates.count > 0)
    {
        XCTAssertEqual(CFGetTypeID((__bridge CFTypeRef)certificates[0]), SecCertificateGetTypeID());
    }
    if (trust)
    {
        CFRelease(trust);
    }
}

- (void)testDiagnosticStageSummary_shouldIncludeStatusCountsAndNoInputValues
{
    NSString *summary = [MSIDCertAuthDiagnostics stageSummaryForStage:@"unfiltered"
                                                                status:errSecItemNotFound
                                                         identityCount:3
                                                              pivCount:1];

    XCTAssertEqualObjects(summary,
                          @"stage=unfiltered status=-25300 identity_count=3 piv_count=1");
}

- (void)testDiagnosticStageClassification_whenTokenGroupHasNoPIV_shouldReportNoTokenAccess
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForTokenGroupStatus:errSecItemNotFound
                                                     tokenGroupPIVCount:0
                                                        tokenCertStatus:errSecItemNotFound
                                                     tokenCertPIVCount:0
                                                      unfilteredStatus:errSecItemNotFound
                                                   unfilteredPIVCount:0
                                                    currentValidStatus:errSecItemNotFound
                                                 currentValidPIVCount:0
                                                    issuerFilterStatus:errSecItemNotFound
                                               issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"no_token_access");
}

- (void)testDiagnosticStageClassification_whenTokenCertificateExistsWithoutIdentity_shouldReportCertWithoutIdentity
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForTokenGroupStatus:errSecItemNotFound
                                                     tokenGroupPIVCount:0
                                                        tokenCertStatus:errSecSuccess
                                                     tokenCertPIVCount:1
                                                      unfilteredStatus:errSecItemNotFound
                                                   unfilteredPIVCount:0
                                                    currentValidStatus:errSecItemNotFound
                                                 currentValidPIVCount:0
                                                    issuerFilterStatus:errSecItemNotFound
                                               issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"cert_without_identity");
}

- (void)testDiagnosticStageClassification_whenUnfilteredHasPIVButTokenGroupDoesNot_shouldUseProductionStages
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForTokenGroupStatus:errSecItemNotFound
                                                     tokenGroupPIVCount:0
                                                        tokenCertStatus:errSecItemNotFound
                                                     tokenCertPIVCount:0
                                                      unfilteredStatus:errSecSuccess
                                                   unfilteredPIVCount:1
                                                    currentValidStatus:errSecSuccess
                                                 currentValidPIVCount:1
                                                    issuerFilterStatus:errSecItemNotFound
                                               issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"piv_filtered_by_issuer");
}

- (void)testDiagnosticStageClassification_whenOnlyTokenGroupHasPIV_shouldReportPIVOnlyViaTokenGroup
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForTokenGroupStatus:errSecSuccess
                                                     tokenGroupPIVCount:1
                                                        tokenCertStatus:errSecSuccess
                                                     tokenCertPIVCount:1
                                                      unfilteredStatus:errSecItemNotFound
                                                   unfilteredPIVCount:0
                                                    currentValidStatus:errSecItemNotFound
                                                 currentValidPIVCount:0
                                                    issuerFilterStatus:errSecItemNotFound
                                               issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"piv_only_via_token_group");
}

- (void)testDiagnosticStageClassification_whenPIVAbsentFromUnfiltered_shouldReportAbsent
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForUnfilteredStatus:errSecItemNotFound
                                                       unfilteredPIVCount:0
                                                      currentValidStatus:errSecItemNotFound
                                                   currentValidPIVCount:0
                                                     issuerFilterStatus:errSecItemNotFound
                                                 issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"piv_absent_unfiltered");
}

- (void)testDiagnosticStageClassification_whenPIVRemovedByValidity_shouldReportValidity
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForUnfilteredStatus:errSecSuccess
                                                       unfilteredPIVCount:1
                                                      currentValidStatus:errSecItemNotFound
                                                   currentValidPIVCount:0
                                                     issuerFilterStatus:errSecItemNotFound
                                                 issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"piv_filtered_by_validity");
}

- (void)testDiagnosticStageClassification_whenPIVRemovedByIssuers_shouldReportIssuerFilter
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForUnfilteredStatus:errSecSuccess
                                                       unfilteredPIVCount:1
                                                      currentValidStatus:errSecSuccess
                                                   currentValidPIVCount:1
                                                     issuerFilterStatus:errSecItemNotFound
                                                 issuerFilteredPIVCount:0];

    XCTAssertEqualObjects(classification, @"piv_filtered_by_issuer");
}

- (void)testDiagnosticStageClassification_whenPIVPassedIssuerFilter_shouldReportPickerInput
{
    NSString *classification =
        [MSIDCertAuthDiagnostics stageClassificationForUnfilteredStatus:errSecSuccess
                                                       unfilteredPIVCount:1
                                                      currentValidStatus:errSecSuccess
                                                   currentValidPIVCount:1
                                                     issuerFilterStatus:errSecSuccess
                                                 issuerFilteredPIVCount:1];

    XCTAssertEqualObjects(classification, @"piv_passed_to_picker");
}

- (void)testDiagnosticPickerSummary_whenSelectionOccurs_shouldUseHashesAndOutcomeOnly
{
    NSString *summary =
        [MSIDCertAuthDiagnostics pickerOutcomeSummaryForFilteredResultCount:2
                                                                   pivCount:1
                                                        passedFingerprints:@[@"certificate-hash"]
                                                       passedTokenIDHashes:@[@"token-hash"]
                                                                   outcome:@"selected"
                                                        selectedFingerprint:@"selected-hash"];

    XCTAssertTrue([summary containsString:@"filtered_result_count=2"]);
    XCTAssertTrue([summary containsString:@"piv_count=1"]);
    XCTAssertTrue([summary containsString:@"certificate-hash"]);
    XCTAssertTrue([summary containsString:@"token-hash"]);
    XCTAssertTrue([summary containsString:@"outcome=selected"]);
    XCTAssertTrue([summary containsString:@"selected_fingerprint=selected-hash"]);
}

- (void)testHandleChallenge_whenDiagnosticsAlwaysEnabledAndUserCancels_shouldPreserveCancellation
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_DIAGNOSTICS: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;

    NSURLSessionAuthChallengeDisposition disposition;
    NSURLCredential *credential = nil;
    [self runChallengeWithHost:@"login.microsoftonline.com"
                    disposition:&disposition
                     credential:&credential];

    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
    XCTAssertNil(credential);
    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.setPreferredHosts.count, 0u);
}

#pragma mark - MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX

// Flight ENABLED: preserve the URL-string fallback when the challenge and
// top-level webview hosts match.
- (void)testHandleChallenge_whenOriginFixEnabledAndSameHostFallbackMatches_shouldUseCredential
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = YES;
    MSIDFakeCertAuthIdentityProvider.validityResult = YES;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"login.microsoftonline.com" disposition:&disposition credential:nil];

    XCTAssertEqualObjects(MSIDFakeCertAuthIdentityProvider.queriedURLStrings,
                          @[@"https://login.microsoftonline.com/authorize"]);
    XCTAssertFalse(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeUseCredential);
}

// Flight ENABLED: a challenge from a child of the top-level webview host remains
// eligible for the URL-string fallback.
- (void)testHandleChallenge_whenOriginFixEnabledAndChallengeHostIsSubdomain_shouldUseCredential
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = YES;
    MSIDFakeCertAuthIdentityProvider.validityResult = YES;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"device.login.microsoftonline.com"
                    webviewURL:[NSURL URLWithString:@"https://login.microsoftonline.com/authorize"]
                   disposition:&disposition
                    credential:nil];

    XCTAssertEqualObjects(MSIDFakeCertAuthIdentityProvider.queriedURLStrings,
                          @[@"https://login.microsoftonline.com/authorize"]);
    XCTAssertFalse(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeUseCredential);
}

// Flight ENABLED: sharing a registrable domain does not make sibling hosts
// equivalent.
- (void)testHandleChallenge_whenOriginFixEnabledAndChallengeHostIsSibling_shouldNotQueryURLStringFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = YES;
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"evil.microsoftonline.com"
                    webviewURL:[NSURL URLWithString:@"https://login.microsoftonline.com/authorize"]
                   disposition:&disposition
                    credential:nil];

    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedURLStrings.count, 0u);
    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
}

// Flight ENABLED: after a host miss, a cross-host challenge must not query the
// top-level webview URL and must fall through to the picker.
- (void)testHandleChallenge_whenOriginFixEnabledAndHostsDiffer_shouldNotQueryURLStringFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @YES};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = YES;
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"attacker.example.com"
                    webviewURL:[NSURL URLWithString:@"https://login.microsoftonline.com/authorize"]
                   disposition:&disposition
                    credential:nil];

    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedURLStrings.count, 0u,
                   @"The URL-string fallback must not be consulted for a cross-host challenge");
    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
}

// Flight DISABLED (legacy): after a host miss the handler falls back to the
// wildcard URL-string lookup even when the challenge and webview hosts differ.
- (void)testHandleChallenge_whenOriginFixDisabledAndHostsDiffer_shouldUseCredentialViaFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @NO};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;   // host lookup returns NULL
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = YES; // URL-string fallback matches
    MSIDFakeCertAuthIdentityProvider.validityResult = YES;

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"attacker.example.com"
                    webviewURL:[NSURL URLWithString:@"https://login.microsoftonline.com/authorize"]
                   disposition:&disposition
                    credential:nil];

    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedURLStrings.count, 1u,
                   @"Legacy behavior must consult the URL-string fallback when the fix is disabled");
    XCTAssertFalse(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeUseCredential);
}

// Flight DISABLED (legacy): after a host miss the fallback is consulted; when it
// also misses, the handler falls through to the picker.
- (void)testHandleChallenge_whenOriginFixDisabledAndBothLookupsMiss_shouldPromptAfterQueryingFallback
{
    self.flightProvider.boolForKeyContainer = @{MSID_FLIGHT_DISABLE_PREFERRED_IDENTITY_CBA: @NO,
                                                MSID_FLIGHT_ENABLE_CBA_ORIGIN_FIX: @NO};
    MSIDFakeCertAuthIdentityProvider.preferredIdentityHost = nil;  // host lookup returns NULL
    MSIDFakeCertAuthIdentityProvider.urlStringLookupSucceeds = NO; // URL-string fallback also misses
    MSIDFakeCertAuthIdentityProvider.promptIdentity = NULL;        // user cancels

    NSURLSessionAuthChallengeDisposition disposition;
    [self runChallengeWithHost:@"login.microsoftonline.com" disposition:&disposition credential:nil];

    XCTAssertEqual(MSIDFakeCertAuthIdentityProvider.queriedURLStrings.count, 1u,
                   @"The URL-string fallback must be consulted once after a host miss when the fix is disabled");
    XCTAssertTrue(MSIDFakeCertAuthIdentityProvider.promptInvoked);
    XCTAssertEqual(disposition, NSURLSessionAuthChallengeRejectProtectionSpace);
}

@end
