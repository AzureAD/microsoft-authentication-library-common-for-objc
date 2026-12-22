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

// All automation certificate imports go through this boundary, independently of the caller's signing mode.
static inline OSStatus MSIDAutomationPKCS12Import(NSData *data, NSString *password, CFArrayRef *items)
{
#if TARGET_OS_OSX
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 150000
    if (@available(macOS 15.0, *))
    {
        NSDictionary *options = @{(__bridge NSString *)kSecImportExportPassphrase: password ?: @"",
                                  (__bridge NSString *)kSecImportToMemoryOnly: @YES};
        return SecPKCS12Import((__bridge CFDataRef)data, (__bridge CFDictionaryRef)options, items);
    }
#endif
    return errSecUnimplemented;
#else
    NSDictionary *options = @{(__bridge NSString *)kSecImportExportPassphrase: password ?: @""};
    return SecPKCS12Import((__bridge CFDataRef)data, (__bridge CFDictionaryRef)options, items);
#endif
}
