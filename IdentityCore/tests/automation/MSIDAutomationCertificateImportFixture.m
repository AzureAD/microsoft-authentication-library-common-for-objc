// Copyright (c) Microsoft Corporation.
// All rights reserved.
//
// This code is licensed under the MIT License.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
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

#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSUInteger importCount;
static NSDictionary *importOptions;

static OSStatus MSIDRecordImport(__unused CFDataRef data, CFDictionaryRef options, __unused CFArrayRef *items)
{
    importCount++;
    importOptions = [(__bridge NSDictionary *)options copy];
    return errSecDecode;
}

// Exercise the SDK branches without importing an identity or opening a keychain.
#if defined(MSID_FIXTURE_OLD_MAC_SDK)
#undef __MAC_OS_X_VERSION_MAX_ALLOWED
#define __MAC_OS_X_VERSION_MAX_ALLOWED 140000
#elif defined(MSID_FIXTURE_IOS_POLICY)
#undef TARGET_OS_OSX
#define TARGET_OS_OSX 0
#endif
#define SecPKCS12Import MSIDRecordImport
#import "ui_tests_lib/MSIDAutomationPKCS12Import.h"
#undef SecPKCS12Import

int main(void)
{
    @autoreleasepool
    {
        CFArrayRef items = NULL;
        OSStatus status = MSIDAutomationPKCS12Import([NSData data], @"synthetic-passphrase", &items);
        NSDictionary *expected = @{(__bridge NSString *)kSecImportExportPassphrase: @"synthetic-passphrase"};
#if TARGET_OS_OSX
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 150000
        if (@available(macOS 15.0, *))
        {
            NSMutableDictionary *memoryOnly = [expected mutableCopy];
            memoryOnly[(__bridge NSString *)kSecImportToMemoryOnly] = @YES;
            return !(status == errSecDecode && importCount == 1 && [importOptions isEqual:memoryOnly]);
        }
#endif
        return !(status == errSecUnimplemented && importCount == 0);
#else
        return !(status == errSecDecode && importCount == 1 && [importOptions isEqual:expected]);
#endif
    }
}
