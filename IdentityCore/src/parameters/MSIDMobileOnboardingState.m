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

#import "MSIDMobileOnboardingState.h"
#import "NSString+MSIDExtensions.h"

@interface MSIDMobileOnboardingState ()

@property (nonatomic, readwrite) BOOL isEwvOwnerProtocolEnabled;
@property (nonatomic, readwrite) BOOL hasRecordedInitialAuthorizeOwnerDecision;
@property (nonatomic, readwrite) BOOL isNestedIntuneDunaArmed;
@property (nonatomic, copy, readwrite, nullable) NSString *activeNestedSwitchBrowserState;

@end

@implementation MSIDMobileOnboardingState

@synthesize isNewMobileOnboardingFlow = _isNewMobileOnboardingFlow;
@synthesize isEwvOwnerProtocolEnabled = _isEwvOwnerProtocolEnabled;
@synthesize hasRecordedInitialAuthorizeOwnerDecision = _hasRecordedInitialAuthorizeOwnerDecision;
@synthesize isNestedIntuneDunaArmed = _isNestedIntuneDunaArmed;
@synthesize activeNestedSwitchBrowserState = _activeNestedSwitchBrowserState;
@synthesize didSendEwvOwnerHeaderInWebView = _didSendEwvOwnerHeaderInWebView;

- (BOOL)isNewMobileOnboardingFlow
{
    @synchronized (self)
    {
        return _isNewMobileOnboardingFlow;
    }
}

- (void)setIsNewMobileOnboardingFlow:(BOOL)isNewMobileOnboardingFlow
{
    @synchronized (self)
    {
        _isNewMobileOnboardingFlow = isNewMobileOnboardingFlow;
    }
}

- (BOOL)isEwvOwnerProtocolEnabled
{
    @synchronized (self)
    {
        return _isEwvOwnerProtocolEnabled;
    }
}

- (BOOL)hasRecordedInitialAuthorizeOwnerDecision
{
    @synchronized (self)
    {
        return _hasRecordedInitialAuthorizeOwnerDecision;
    }
}

- (BOOL)isNestedIntuneDunaArmed
{
    @synchronized (self)
    {
        return _isNestedIntuneDunaArmed;
    }
}

- (NSString *)activeNestedSwitchBrowserState
{
    @synchronized (self)
    {
        return [_activeNestedSwitchBrowserState copy];
    }
}

- (BOOL)didSendEwvOwnerHeaderInWebView
{
    @synchronized (self)
    {
        return _didSendEwvOwnerHeaderInWebView;
    }
}

- (void)setDidSendEwvOwnerHeaderInWebView:(BOOL)didSendEwvOwnerHeaderInWebView
{
    @synchronized (self)
    {
        _didSendEwvOwnerHeaderInWebView = didSendEwvOwnerHeaderInWebView;
    }
}

- (BOOL)tryConsumeInitialAuthorizeOwnerHeaderSlotWithDecision:(BOOL)enabled
{
    @synchronized (self)
    {
        if (!_hasRecordedInitialAuthorizeOwnerDecision)
        {
            _hasRecordedInitialAuthorizeOwnerDecision = YES;
            _isEwvOwnerProtocolEnabled = enabled;
            if (!enabled)
            {
                _isNestedIntuneDunaArmed = NO;
                _activeNestedSwitchBrowserState = nil;
            }
            return enabled;
        }

        if (!enabled)
        {
            _isEwvOwnerProtocolEnabled = NO;
            _isNestedIntuneDunaArmed = NO;
            _activeNestedSwitchBrowserState = nil;
        }

        return NO;
    }
}

- (void)resetInitialAuthorizeOwnerHeaderSlot
{
    @synchronized (self)
    {
        _hasRecordedInitialAuthorizeOwnerDecision = NO;
        _isEwvOwnerProtocolEnabled = NO;
        _isNestedIntuneDunaArmed = NO;
        _activeNestedSwitchBrowserState = nil;
    }
}

- (BOOL)armNestedIntuneDunaIfEligible
{
    @synchronized (self)
    {
        if (!_isEwvOwnerProtocolEnabled)
        {
            return NO;
        }

        _isNestedIntuneDunaArmed = YES;
        return YES;
    }
}

- (void)clearNestedIntuneDuna
{
    @synchronized (self)
    {
        _isNestedIntuneDunaArmed = NO;
        _activeNestedSwitchBrowserState = nil;
    }
}

- (BOOL)beginNestedSwitchBrowserWithState:(NSString *)state
{
    @synchronized (self)
    {
        if (!_isEwvOwnerProtocolEnabled || !_isNestedIntuneDunaArmed || [NSString msidIsStringNilOrBlank:state])
        {
            return NO;
        }

        _activeNestedSwitchBrowserState = [state copy];
        return YES;
    }
}

- (void)clearActiveNestedSwitchBrowserState
{
    @synchronized (self)
    {
        _activeNestedSwitchBrowserState = nil;
    }
}

#pragma mark - NSCopying

- (id)copyWithZone:(NSZone *)zone
{
    MSIDMobileOnboardingState *copy = [[[self class] allocWithZone:zone] init];
    if (copy)
    {
        @synchronized (self)
        {
            copy->_isNewMobileOnboardingFlow = _isNewMobileOnboardingFlow;
            copy->_isEwvOwnerProtocolEnabled = _isEwvOwnerProtocolEnabled;
            copy->_hasRecordedInitialAuthorizeOwnerDecision = _hasRecordedInitialAuthorizeOwnerDecision;
            copy->_isNestedIntuneDunaArmed = _isNestedIntuneDunaArmed;
            copy->_activeNestedSwitchBrowserState = [_activeNestedSwitchBrowserState copyWithZone:zone];
            copy->_didSendEwvOwnerHeaderInWebView = _didSendEwvOwnerHeaderInWebView;
        }
    }

    return copy;
}

@end
