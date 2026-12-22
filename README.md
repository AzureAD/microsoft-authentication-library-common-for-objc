> [!IMPORTANT]
> Do not consume this repository directly. IdentityCore is being migrated to the MSAL monorepo.

This library contains code shared between the [Active Directory Authentication Library (ADAL) for Objective-C](https://github.com/AzureAD/azure-activedirectory-library-for-objc) and the [Microsoft Authentication Library (MSAL) for iOS and macOS](https://github.com/AzureAD/microsoft-authentication-library-for-objc). This library includes only internal classes and is NOT part of the public API. The contents of this library are subject to change without notice. 

## Master branch deprercation
The master branch has been copied over to main branch. The master branch will contain updates only until version 1.7.24, for further releases please refer to 'main' branch instead of 'master'.

## Issues

We encourage users of ADAL and MSAL to file issues against the library that they are using rather than against common. This helps us understand the version of the common library in use based on the version of ADAL or MSAL against which you report the issue. With that said, if you determine that the issue is indeed with common please go ahead and create it within this repo. Likewise if you have a suggestion, request and/or other feedback relative to common please file it here.

## Test automation

The shared macOS automation certificate helper imports PKCS#12 identities only into memory. Certificate-based requests that need a new assertion require a macOS 15+ SDK and runtime; older configurations fail instead of importing into the default keychain. The iOS import options and client-secret flow are unchanged. Key Vault diagnostics omit destinations, secret names and underlying error descriptions.

On macOS, ordinary automation token requests and Key Vault challenge, secret, and list requests use a fresh ephemeral URL session per request, with URL cache, cookie storage, and credential storage disabled. Each session finishes its task and invalidates; an explicitly supplied discovery session remains its caller's responsibility. This does not clear process-wide token or authentication state or change iOS networking defaults.

**Isolated Operation discovery (macOS test automation only).** `IdentityAutomationTestLib Mac` can query the standard cloud account configuration without acquiring an account or resolving a password. Use the `MSIDAutomationOperationAPIRequestHandler` isolated-discovery API only with the four Operation fields from an owner-controlled, integrity-protected configuration. The caller must establish provenance before releasing the certificate: `permitsIsolatedDiscoveryConfiguration:` checks URL and field shape, not who supplied them. Neither a branch-controlled override nor an endpoint from a server response is a trust source.

The certificate assertion goes to the configured authority's `/oauth2/token`; only the resulting bearer goes to the configured Operation `/User` query. Both use a redirect-denying ephemeral session. Memory-only PKCS#12 import requires a macOS 15+ SDK and runtime. Start and cancel on the main thread. Run `python3 IdentityCore/tests/automation/verify_isolated_discovery.py` for the network-denied transport tests with a generated passwordless fixture identity.

For offline diagnostics without signing, pass `--unsigned`. On failure the isolated API returns only `MSIDAutomationDiscoveryErrorDomain` and a numeric code: an `MSIDAutomationDiscoveryErrorCode` or the exact non-200 HTTP status (100–599). The same codes apply at either request stage. Treat an unknown code or domain as unverified; do not log error descriptions or response data.

**Key Vault catalog discovery (macOS 15+ test automation only).** `MSIDKeyVaultAccountProvider` can probe the fixed `cloud` bucket without selecting an account or resolving a password. Before releasing the certificate, the caller must verify that `keyvault_accounts_url` came from the owner-controlled catalog projection; `permitsCloudCatalogDiscoveryURL:` does not verify provenance. The probe parses the string with `NSURL` and passes its `absoluteString` to the same API-version helper as iOS, without rewriting the path or merging query items. Unlike the iOS parser, preflight also requires a public Key Vault HTTPS origin (a host under `vault.azure.net`, default or explicit port 443) with no URL credentials or fragment. Use a dedicated process with an enforced deadline. The whole catalog is protected and can contain inline passwords.

The probe makes up to three requests: an unauthenticated catalog GET, a certificate assertion POST to the validated public Entra tenant token endpoint for `https://vault.azure.net`, and one bearer GET to the same catalog URL. It has no application retry, redirect, password lookup, or Operation fallback. Completion on main returns `@YES` for a home-member candidate, `@NO` for a valid bucket without one, or a fixed `MSIDAutomationCatalogDiscoveryErrorCode` with no error details. A marker does not approve an identity for PSSO. The session is invalidated on completion; a caller timeout is not cancellation. Run `python3 IdentityCore/tests/automation/verify_isolated_discovery.py --catalog-only` for network-denied Swift fixtures without an Xcode product build or signing.

## Contributing

This project welcomes contributions and suggestions.  Most contributions require you to agree to a
Contributor License Agreement (CLA) declaring that you have the right to, and actually do, grant us
the rights to use your contribution. For details, visit https://cla.microsoft.com.

When you submit a pull request, a CLA-bot will automatically determine whether you need to provide
a CLA and decorate the PR appropriately (e.g., label, comment). Simply follow the instructions
provided by the bot. You will only need to do this once across all repos using our CLA.

This project has adopted the [Microsoft Open Source Code of Conduct](https://opensource.microsoft.com/codeofconduct/).
For more information see the [Code of Conduct FAQ](https://opensource.microsoft.com/codeofconduct/faq/) or
contact [opencode@microsoft.com](mailto:opencode@microsoft.com) with any additional questions or comments.

## Security Library

This library controls how users sign-in and access services. We recommend you always take the latest version of our library in your app when possible. We use [semantic versioning](http://semver.org) so you can control the risk associated with updating your app. As an example, always downloading the latest minor version number (e.g. x.*y*.x) ensures you get the latest security and feature enhanements but our API surface remains the same. You can always see the latest version and release notes under the Releases tab of GitHub.

### Security Reporting

If you find a security issue with our libraries or services please report it to [secure@microsoft.com](mailto:secure@microsoft.com) with as much detail as possible. Your submission may be eligible for a bounty through the [Microsoft Bounty](http://aka.ms/bugbounty) program. Please do not post security issues to GitHub Issues or any other public site. We will contact you shortly upon receiving the information. We encourage you to get notifications of when security incidents occur by visiting [this page](https://technet.microsoft.com/en-us/security/dd252948) and subscribing to Security Advisory Alerts.


## License

Copyright (c) Microsoft Corporation.  All rights reserved. Licensed under the MIT License (the "License").
