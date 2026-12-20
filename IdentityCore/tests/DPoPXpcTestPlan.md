# macOS DPoP / XPC controller test plan

Scope: [Common PR #2036](https://github.com/AzureAD/microsoft-authentication-library-common-for-objc/pull/2036).
This plan covers controller selection, native XPC transport, terminal errors and
the supporting Mac token cache. Shared local DPoP acquisition and the browser
bridge in #2037 are separate.

## Evidence and sign-off

Record the exact Common, MSAL and installed broker revisions, macOS version,
effective flights, test-app mode and correlation IDs for each run. A selected
XPC button or a successful sign-in alone does not prove that XPC executed:
retain redacted routing/dispatcher evidence for the same request.

Automated results belong to the exact final source revision reported on the PR.
Historical passes do not qualify a later merge. Manual cases below are
**planned, not claimed executed**; record PASS, FAIL or BLOCKED and evidence
before manual sign-off. A blocked prerequisite is not a pass.

## Environments and prerequisites

| Environment | Purpose | Prerequisites |
|---|---|---|
| Owning Common workspace, iOS simulator | Controller, error, cache and URL regression tests | Existing `IdentityCore iOS` scheme and available simulator; scoped in-memory fixtures; no broker installation claimed |
| Owning Common workspace, arm64 Mac | Native controller, dispatcher and namespace regression tests | Existing `IdentityCore Mac` scheme; existing injected storage and XPC collaborators |
| Signed MSAL Mac Test App and compatible installed broker | Manual XPC selection, interactive/silent acquisition and pressure testing | Explicitly approved test build containing the final Common revision; compatible trusted dispatcher advertising `caller_key_dpop_req_cnf_v1 == xpc`; permitted test account/resource; caller-provided DPoP binding |
| Managed Mac with working SSO Extension, where required | SSO-first, backup and companion routing | Verify the effective deployed profile/extension, not enrollment alone; use an approved existing setup, not an MDM or signing bypass |

Use the normal `enable_dpop` provider: absent/OFF denies new DPoP operations,
ON admits them without disabling any type, key, nonce or caller checks.
Configure ON only in an authorized test setup and record where it is evaluated.
Do not change remote rollout, production defaults, signing, installed apps or
management profiles to obtain a pass.

The delivered manual kit, its archive and consumer pins remain frozen. An older
kit can supply setup guidance but cannot qualify a newer Common revision.
Do not log tokens, encoded confirmations, account identifiers or private keys.

## Automated coverage

Run the focused classes below, then both full owning schemes. Keep the final
`xcresult` bundles and compare actual test identities/outcomes with the previous
qualified source plus the incoming `dev` tests. Preserve the existing documented
WPJ protection skips; no new skips or dropped cases are acceptable.

| Risk | Existing automation and required assertions |
|---|---|
| Master admission before controller/cache selection | `MSIDAuthenticationSchemeDPoPTests`: `testFlight_whenProviderOrKeyIsMissingOrFalse_shouldRejectOperationsWithoutChangingType`, `testSilentAdmission_whenCachedDPoPExistsButFlightIsOff_shouldRejectWithoutRequest`, `testAdmission_whenMasterIsAbsentOrOffAndNativeRoutesAreEligible_shouldPreserveCachedCredentials`. Exercise absent/OFF/ON, automatic UI, forced local RT and eligible native routes; OFF preserves DPoP identity, cached records and the captured error without dispatch. |
| Legacy controller ordering and RT overrides | `MSIDRequestControllerFactoryTests`: interactive and silent XPC companion/backup enabled/unavailable cases, forced-use/forced-skip/default local-RT cases and nested-auth cases. Preserve the existing SSO/XPC/local chain and fallback eligibility for legacy requests while the DPoP-specific cases assert broker-only behavior. |
| Supported route and local-RT policy | `MSIDAuthenticationSchemeDPoPTests`: `testInteractiveController_whenDPoPXpcIsSelected_shouldUseXpcWithoutFallback`, `testInteractiveController_whenBrokerAvailable_shouldUseSupportedPlatformRouteWithoutDirectFallback`, `testSilentController_whenDPoPForcesLocalRefreshWithoutBroker_shouldRetainBrokerOnlyPolicy`, `testInteractiveAuto_whenDPoPBrokerIsSelected_shouldSkipLocalRefreshAndCompleteOnce`. DPoP remains broker-only in this layer; unavailable/unsupported routes cannot silently become direct or Bearer acquisition. |
| Payload classification and dispatcher capability | `MSIDXpcSingleSignOnProviderTest`: `testHandleRequest_whenMasterIsAbsentOrOff_shouldRejectDPoPBeforeTransport`, `testHandleRequest_whenDispatcherDoesNotAdvertiseDPoPXpc_shouldRejectBeforeSending`, `testHandleRequest_whenDispatcherAdvertisesDPoPXpc_shouldForwardTheCallerBinding`. Classify the native payload at entry, bypass unverified cached endpoints, require the exact trusted capability and preserve the original envelope. |
| Cached endpoints, timeout and completion races | `MSIDXpcSingleSignOnProviderTest`: cold/warm/stale endpoint cases, `testDispatcherEndpointTimeout_completesOnceWithError_lateEndpointReplyIsIgnored`, `testDirectInterruptionInvalidationProxyErrorAndReplyRace_completesExactlyOnce`. A stale legacy endpoint gets at most one dispatcher retry; late callbacks cannot dispatch or complete twice. |
| Captured terminal error and legacy recovery | `MSIDAuthenticationSchemeDPoPTests`: both `testErrorClassification_...` cases and `testSilentFallback_whenDisabledErrorOutlivesFlight_shouldRemainTerminalWithoutBrokerRequirement`; `MSIDSilentControllerIntegrationTests`: binding/proof, fallback and BART recovery cases. Preserve original errors; disabled/proof/nonce/binding failures do not recover through another token or UI. Unrelated legacy recovery stays available. |
| Rollout changes during an admitted request | `MSIDXpcSingleSignOnProviderTest.testHandleRequest_whenMasterTurnsOffAfterAdmission_shouldFinishOnlyTheAdmittedDPoPRequest`; the admitted-response and invalid-binding OFF cases in `MSIDBrokerDPoPURLTests`. An admitted operation finishes through normal validation; the next new operation is denied. |
| Namespace persistence and account cleanup | `MSIDMacKeychainTokenCacheTests`: first-account write, empty-hint/reopen, parent-rewrite survival, sibling-key/account preservation, full enumeration and first-error-preserving cleanup cases. Preserve account/ID-token supporting data and original read/init errors. |
| iOS and non-XPC regressions | `MSIDBrokerDPoPURLTests`, `MSIDRequestParametersTests`, `MSIDDefaultCacheKeyTests`, `MSIDDefaultSilentTokenRequestBoundRefreshTokenTests`, `MSIDErrorExtensionsTests`, and the full suites. Retain the non-Mac XPC rejection, typed request copy, URL auxiliary binding and legacy token behavior. |

## Manual MSALTestApp cases

Priority: P0 for M1-M5 and M7; P1 for M6 and M8. These are manual integration
cases, not XCTest/XCUITest automation. Kai's guidance is to use **XPC Mode** and
**XPC Pressure Test**, selecting **Override** to exercise XPC as the primary route.
Verify that Override actually resolves to `MSIDXpcModePrimary` in the test build;
it is a development-only mode, not a production routing promise.

The current test-app helper uses an ephemeral caller key. Same-key cache reuse
can be checked within that key's lifetime; an ordinary app restart creates a new
key and must not reuse an access token associated with the old key. Same-key
reopen is already automated and is a manual case only when an approved stable
caller-key fixture exists. Do not add key persistence for this plan.

The Debug DPoP preset can automatically opt in to `enable_dpop`, overriding a
simple OFF setting. For manual absent/OFF cases, verify a supported control and
the effective value in each process evaluating the gate. If the preset prevents
that control, mark the manual arm BLOCKED and reference the automated admission
coverage; do not bypass the preset or change shipping defaults.

| ID | Actions | Expected result and evidence |
|---|---|---|
| M1: XPC primary interactive | Enable DPoP in the approved test configuration. Select DPoP, XPC Mode **Override**, Pressure Test **Disable**. Acquire a token with a permitted test account and complete any required consent/MFA. | Route evidence shows primary XPC, the trusted dispatcher capability and one instance dispatch. Return a DPoP result associated with the selected caller key, not Bearer. Complete once with no unsolicited direct-acquisition fallback. |
| M2: Silent and cached acquisition | After M1, acquire silently with the same account, scopes and key; repeat. If the existing UI supports force refresh, repeat with it and record the selected setting. | Ordinary cache hits preserve DPoP type/key and do not require UI. A refresh takes the supported broker route; it does not redeem a local RT simply because local RT use was requested. Capture separate correlation IDs for cache-hit and refresh paths. |
| M3: XPC pressure | Prime interactive sign-in, keep Override selected and enable the existing **XPC Pressure Test** control. Record the app's actual batch size/concurrency and operation type. Run its existing batch, then perform one ordinary silent acquisition. | Every submitted operation completes exactly once with its expected result or documented per-request error. No hang, crash, duplicate callback or type/key crossover. Valid DPoP requests retain their binding; the post-batch silent request succeeds. Compare submitted/completed totals and retain redacted per-request correlation/error records. Do not equate an expected interactive-in-progress rejection with a successful token request. |
| M4: Master absent/OFF and legacy controls | Verify the test build has supported absent/OFF controls that the Debug DPoP preset does not override, and record the effective value in each evaluating process. Make `enable_dpop` absent, then explicitly OFF. Within the same caller-key lifetime, repeat interactive and silent DPoP acquisition with a warm cache and Override selected. Under OFF, repeat the supported Bearer and PoP controls. | New DPoP requests fail with the captured `dpop_disabled` admission error before broker dispatch or cached-token delivery, without changing type or deleting credentials. Bearer/PoP retain their existing behavior. Restore ON with the same key and confirm the original DPoP cached credential is still usable. If effective absent/OFF cannot be established through supported controls, mark that manual arm BLOCKED; use the automated gate cases as separate evidence, not a manual pass. |
| M5: Route selection and unavailable broker | With Pressure Test disabled, repeat interactive and silent acquisition for **Disable**, **Backup**, **Full** and **Override** where supported. Record the resolved enum and selected controller. Repeat the unavailable/unsupported transport scenario only on an already-approved alternate setup. | Disabled mode makes no XPC call. Override uses primary XPC. For backup/companion modes, compare actual SSO-first/XPC eligibility with `MSIDXpcMode` and the broker-only DPoP policy; no unsafe local fallback. Missing DPoP capability fails explicitly, never downgrades token type, and completes once. Preserve legacy ordering as the control. |
| M6: Cancellation and retry | Start an interactive Override request, cancel normally, then submit a new request. | Cancellation is reported once, the interactive slot is released, and the next request can finish. No late completion from the cancelled request. |
| M7: Restart, key isolation and scoped removal | Acquire using test account A/key X, then another supported test binding/account. Quit/reopen only the test app, record the newly generated caller key, and try silent acquisition. Separately, verify same-key cache reopen only with an already-approved stable caller-key fixture; otherwise mark that manual arm BLOCKED and reference the automated namespace-reopen cases. Remove only the selected test account through its existing control. | An ordinary restart with a new key must not return an access token bound to old key X; follow the existing broker recovery policy rather than expecting an old-key cache hit. With an approved stable-key fixture, the same-key credential survives cache reopen. Removing the selected account removes its DPoP records and associated account state while preserving the other account and unrelated legacy records. No new key persistence is introduced. |
| M8: Terminal failure and admitted rollback | If the approved test environment can produce an issuer proof/nonce/binding failure, record it; otherwise mark this manual arm BLOCKED and reference the automated cases. For an admitted request, turn the local rollout setting OFF before its response using an existing supported control. | Original terminal failures are returned once without another-token retry, UI fallback or Bearer downgrade. A valid already-admitted response still finishes normally; invalid binding still fails. A subsequent new DPoP request is denied. Do not fabricate an issuer response or disable validation to exercise this case. |

For M5, the enum contract is in `src/MSIDConstants.h` and selection is in
`src/controllers/MSIDRequestControllerFactory.m`. UI labels alone are insufficient:
record the actual enum because the test app and shipping client can map development
settings differently. The public lower-layer default is broker-only, not the
local-acquisition parity behavior introduced by #2037.

## Cleanup and completion record

Disable Pressure Test; restore the original mode and local flight provider.
Remove only disposable test accounts/credentials created for this run with the
existing app controls. Do not use global keychain, cookie or account wipes.
Leave management, installed brokers, signing and the frozen manual kit unchanged.

Attach a result table to the PR using:

`Case | Common/MSAL/broker revisions | OS/mode/effective flights | PASS/FAIL/BLOCKED | correlation IDs and redacted evidence | tester/date`

Final sign-off requires passing final-source automated suites and the applicable
manual results above, or an explicit reviewer-approved disposition for each gap.
This plan and unit results do not establish live issuer acceptance, a signed
dispatcher/instance handshake or OS-managed SSO configuration.
