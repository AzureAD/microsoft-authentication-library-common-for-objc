#!/usr/bin/env python3
# Copyright (c) Microsoft Corporation.
# All rights reserved.
#
# This code is licensed under the MIT License.
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and / or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
# THE SOFTWARE.

"""Run only the discovery fixtures, without the regular test target's NSURLSession override."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[3]


def verify_catalog(work):
    base = Path(__file__).resolve().parent
    lib = base / "ui_tests_lib"
    sources = [lib / "keyvault" / (name + ".swift") for name in
               ("Result", "AuthHeader", "KeyVaultError", "Authentication", "Secret", "Network")]
    catalog = lib / "MSIDAutomationCatalogDiscovery.swift"
    env = dict(PATH="/usr/bin:/bin", HOME=str(work), TMPDIR=str(work))
    offline = ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)"]
    options = ["-swift-version", "5", "-import-objc-header", lib / "MSIDAutomation-Bridging-Header.h"]
    subprocess.run([*offline, "/usr/bin/swiftc", "-typecheck", *options, *sources, catalog, lib / "KeyvaultAuthentication.swift"],
                   env=env, cwd=work, stdin=subprocess.DEVNULL, check=True, timeout=120)
    # Compile the fixture so bridged Objective-C inline functions use native selector dispatch.
    main = work / "main.swift"
    main.write_bytes((base / "MSIDCatalogDiscoveryFixtures.swift").read_bytes())
    binary = work / "catalog-fixture"
    subprocess.run([*offline, "/usr/bin/swiftc", *options, *sources, catalog, main, "-o", binary],
                   env=env, cwd=work, check=True, timeout=120)
    result = subprocess.run([*offline, binary], stdin=subprocess.DEVNULL, env=env, cwd=work,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    expected = [b"Getting Key Vault authentication configuration", b"Getting Key Vault secret"] * 2
    expected += [b"Getting secret list", b"Parsing secrets"] * 2
    if result.returncode or result.stdout.splitlines() != [
        *expected, b"Failed to parse Key Vault secret list", b"catalog_fixture_scenarios=36"
    ]:
        raise SystemExit("fixture=failed stage=catalog")
    # Catalyst executes the actual os(iOS) networking branch without booting an iOS simulator.
    binary = work / "ios-session-fixture"
    subprocess.run([*offline, "/usr/bin/swiftc", "-target", os.uname().machine + "-apple-ios16.0-macabi",
                    *options, *sources, main, "-o", binary], env=env, cwd=work, check=True, timeout=120)
    result = subprocess.run([*offline, binary], stdin=subprocess.DEVNULL, env=env, cwd=work,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
    if result.returncode or result.stdout.splitlines() != [
        b"Getting Key Vault authentication configuration", b"Getting Key Vault secret",
        b"Getting secret list", b"Parsing secrets", b"ios_shared_requests=3"
    ]:
        raise SystemExit("fixture=failed stage=ios_sessions")
    for mode in ("MSID_FIXTURE_NATIVE", "MSID_FIXTURE_OLD_MAC_SDK", "MSID_FIXTURE_IOS_POLICY"):
        binary = work / "import-policy"
        subprocess.run([*offline, "/usr/bin/clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "Security",
                        "-mmacosx-version-min=12.0", "-D" + mode, base / "MSIDAutomationCertificateImportFixture.m",
                        "-o", binary], env=env, cwd=work, check=True, timeout=120)
        subprocess.run([*offline, binary], env=env, cwd=work, check=True, timeout=30)
    print("catalog_fixture_scenarios=36 diagnostic_canaries=not_emitted import_policy_fixtures=3 "
          "owned_requests=6 borrowed_requests=3 ios_shared_requests=3")


def verify(work, unsigned):
    env = dict(PATH="/usr/bin:/bin", HOME=str(work), TMPDIR=str(work), LLVM_PROFILE_FILE="/dev/null")

    def run(stage, args):
        try:
            p = subprocess.run(args, cwd=work, env=env, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=600, check=True)
        except subprocess.CalledProcessError as e:
            if stage == "tests":
                for location in sorted(set(re.findall(rb"(MSIDIsolatedDiscoveryTests\.m:\d+)", e.stdout))):
                    print("failed:", location.decode("ascii"))
            elif stage in ("build", "link"):
                for line in e.stdout.decode(errors="replace").splitlines():
                    if "error:" in line or "Undefined symbols" in line:
                        print(line[:500])
            raise SystemExit("fixture=failed stage=" + stage) from None
        except (OSError, subprocess.SubprocessError):
            raise SystemExit("fixture=failed stage=" + stage) from None
        return p.stdout

    dev = Path(run("developer_directory", ["/usr/bin/xcode-select", "-p"]).decode().strip())
    derived = work / "products"
    for scheme in ("IdentityCore Mac", "IdentityAutomationTestLib Mac"):
        run("build", ["/usr/bin/xcodebuild", "build", "-quiet", "-workspace", ROOT / "IdentityCore.xcworkspace",
                      "-scheme", scheme, "-configuration", "Debug", "-derivedDataPath", derived,
                      "-destination", "platform=macOS,arch=" + os.uname().machine, "-disableAutomaticPackageResolution",
                      "-skipPackageUpdates", "CODE_SIGN_IDENTITY=", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGNING_ALLOWED=NO"])
    bundle = work / "CommonDiscovery.xctest"
    contents = bundle / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    if unsigned:
        env["MSID_DISCOVERY_UNSIGNED_FIXTURE"] = "1"
    else:
        resources = contents / "Resources"
        resources.mkdir()
        # Disposable fixture identity; native passwordless import expects NULL,
        # not the two-byte empty password encoded by `openssl pkcs12 -passout pass:`.
        run("fixture_p12", ["/usr/bin/ruby", "-ropenssl", "-e", """
            key = OpenSSL::PKey::RSA.new(2048)
            cert = OpenSSL::X509::Certificate.new
            cert.version = 2
            cert.serial = 1
            cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=offline-fixture")
            cert.public_key = key.public_key
            cert.not_before, cert.not_after = Time.now - 60, Time.now + 3600
            cert.sign(key, OpenSSL::Digest::SHA256.new)
            File.binwrite(ARGV.fetch(0), OpenSSL::PKCS12.create(nil, "fixture", key, cert).to_der)
        """, resources / "fixture.p12"])
    binary = contents / "MacOS/CommonDiscovery"
    (contents / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundleExecutable=binary.name,
        CFBundleIdentifier="com.microsoft.fixture.common-discovery", CFBundlePackageType="BNDL",
        CFBundleInfoDictionaryVersion="6.0", CFBundleVersion="1")))
    lib = derived / "Build/Products/Debug"
    frameworks = dev / "Platforms/MacOSX.platform/Developer/Library/Frameworks"
    deps = [a for name in ("XCTest", "Foundation", "Security", "AppKit", "WebKit", "AuthenticationServices",
                            "GSS", "IOKit", "SecurityInterface") for a in ("-framework", name)]
    run("link", ["/usr/bin/xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-fmodules", "-bundle",
                 "-fprofile-instr-generate", "-mmacosx-version-min=14.0", "-I", ROOT / "IdentityCore/src",
                 ROOT / "IdentityCore/tests/MSIDVersion.m", Path(__file__).with_name("MSIDIsolatedDiscoveryTests.m").resolve(),
                 lib / "libIdentityAutomationTestLib Mac.a", lib / "libIdentityCore.a", "-ObjC", "-F", frameworks,
                 *deps, "-lresolv", "-lsqlite3", "-lc++", "-L", dev / "Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx",
                 "-Wl,-rpath," + str(frameworks), "-o", binary])
    output = run("tests", ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", dev / "usr/bin/xctest", bundle])
    if b"Executed 11 tests, with 0 failures" not in output or b"fixture-response-detail" in output:
        raise SystemExit("fixture=failed stage=evidence")
    print("isolated_transport_tests=10 ordinary_token_session_tests=1 diagnostic_canary=not_emitted signer=" + ("unsigned" if unsigned else "fixture_p12"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--unsigned", action="store_true", help="use a test-only assertion; do not generate or sign with a key")
    mode.add_argument("--catalog-only", action="store_true", help="run offline Key Vault fixtures; no Xcode product build or signing identity")
    args = parser.parse_args()
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="msid-discovery.") as private:
        if args.catalog_only:
            verify_catalog(Path(private).resolve())
        else:
            verify(Path(private).resolve(), args.unsigned)
