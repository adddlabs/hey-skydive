#pragma once
#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>

#include "Activation.hpp"

// Query the input streams of this process alone. Other apps can use the
// same microphone and the Skydive process remains alive between sessions.
static inline MicState inputState(pid_t pid) {
    AudioObjectPropertyAddress lookup = {kAudioHardwarePropertyTranslatePIDToProcessObject,
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioObjectID object = kAudioObjectUnknown;
    UInt32 size = sizeof(object);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &lookup, sizeof(pid), &pid,
                                   &size, &object) != noErr) return MicState::unknown;
    if (object == kAudioObjectUnknown) return MicState::idle;
    AudioObjectPropertyAddress input = {kAudioProcessPropertyIsRunningInput,
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 active = 0;
    size = sizeof(active);
    if (AudioObjectGetPropertyData(object, &input, 0, nullptr, &size, &active) != noErr)
        return MicState::unknown;
    return active ? MicState::active : MicState::idle;
}

static inline MicState skydiveMic() {
    MicState state = MicState::idle;
    for (NSString *identifier in @[@"com.openai.sky.dive", @"com.openai.sky.dive.agent"]) {
        for (NSRunningApplication *client in [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier]) {
            if (client.terminated) continue;
            auto current = inputState(client.processIdentifier);
            if (current == MicState::active) return current;
            if (current == MicState::unknown) state = current;
        }
    }
    return state;
}
