#pragma once
#import <AppKit/AppKit.h>
#import "SkydiveState.h"

enum class VoiceAction { unavailable, start, stop, mute };
enum class WakeStep { wait, reveal, start, success, failed };

static inline VoiceAction voiceAction(NSString *label) {
    NSString *s = [[label lowercaseString] stringByTrimmingCharactersInSet:
                   NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length) return VoiceAction::unavailable;
    if ([@[@"start voice", @"start voice mode", @"start listening", @"enable voice",
           @"switch to voice", @"switch to voice mode", @"turn on microphone",
           @"unmute microphone", @"unmute", @"unmute mic", @"enable microphone",
           @"start microphone", @"start mic"] containsObject:s]) return VoiceAction::start;
    if ([@[@"stop voice", @"stop listening", @"stop voice mode"] containsObject:s])
        return VoiceAction::stop;
    if ([@[@"mute", @"mute microphone", @"mute mic", @"turn off microphone", @"switch to typing"]
         containsObject:s]) return VoiceAction::mute;
    return VoiceAction::unavailable;
}

// Timeout actions require the primary control label, never a help hint.
// An Unmute button is insufficient evidence that voice mode ended.
static inline bool explicitVoiceStart(NSString *label) {
    NSString *s = [[label lowercaseString] stringByTrimmingCharactersInSet:
                   NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return s.length && [@[@"start voice", @"start voice mode", @"start listening"] containsObject:s];
}

static constexpr bool stopConfirmed(MicState audio, bool running, bool startAvailable) {
    return audio == MicState::idle && (!running || startAvailable);
}

// Skydive can capture through a macOS audio service. A per-process idle
// reading alone cannot override an explicit Stop Voice or Mute action.
// Never attribute a shared system service's input to Skydive.
static constexpr MicState effectiveMic(MicState audio, VoiceAction action) {
    if (action == VoiceAction::stop || action == VoiceAction::mute || audio == MicState::active) return MicState::active;
    return audio;
}

// A shared audio service may hide an active stream. If Skydive is open
// without a readable control, do not promise that the microphone is off.
static constexpr MicState indicatorState(MicState state, bool running, VoiceAction action, bool pending) {
    if (state == MicState::active) return MicState::active;
    if (pending || (running && action == VoiceAction::unavailable)) return MicState::unknown;
    return state;
}

// Only a positive state change confirms a start. A successful AXPress is
// just a submitted request, and cannot authorize another button press.
struct WakeRequest {
    bool revealed = false;
    bool submitted = false;
    WakeStep next(MicState mic, VoiceAction action, bool hidden, bool expired) const {
        mic = effectiveMic(mic, action);
        if (mic == MicState::active) return WakeStep::success;
        if (expired) return WakeStep::failed;
        if (mic == MicState::unknown || submitted) return WakeStep::wait;
        if (!revealed && (hidden || action == VoiceAction::unavailable)) return WakeStep::reveal;
        if (action == VoiceAction::start && (!hidden || revealed)) return WakeStep::start;
        return WakeStep::wait;
    }
};

@interface VoiceControl : NSObject
@property (nonatomic, readonly) BOOL pending;
@property (nonatomic, readonly) NSString *result;
- (void)beginWhile:(BOOL (^)(void))valid submitted:(void (^)(void))submitted completion:(void (^)(void))completion;
- (BOOL)stopListeningWhile:(BOOL (^)(void))valid;
- (void)cancel;
- (MicState)readState;
@property (nonatomic, readonly) MicState indicator;
@property (nonatomic, readonly) BOOL voiceStopped;
@property (nonatomic, readonly) NSString *diagnostic;
@end
