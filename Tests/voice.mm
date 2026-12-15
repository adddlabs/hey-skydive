#import "VoiceControl.h"
#include <initializer_list>
#include <cassert>
#include <cstdio>

// Compile-time checks. No microphone, app, or Accessibility session required.
namespace {
constexpr auto active = MicState::active, idle = MicState::idle, unknown = MicState::unknown;
constexpr auto start = VoiceAction::start, stop = VoiceAction::stop, missing = VoiceAction::unavailable;
constexpr MicState dot(MicState audio, VoiceAction action, bool running = true, bool pending = false) {
    return indicatorState(effectiveMic(audio, action), running, action, pending);
}
static_assert(dot(active, start) == active);
static_assert(dot(active, missing, false) == active);
static_assert(dot(idle, stop) == active);
static_assert(dot(unknown, stop) == active);
static_assert(dot(idle, start) == idle);
static_assert(dot(idle, missing, false) == idle);
static_assert(dot(idle, missing) == unknown);
static_assert(dot(unknown, start) == unknown);
static_assert(dot(idle, start, true, true) == unknown);
static_assert(dot(active, start, true, true) == active);
}

int main() {
    @autoreleasepool {
        const Activation wake{100};
        assert(wake.eligible(100.4,100.3,true,false,true,true,true,MicState::idle));
        assert(!wake.eligible(102,102,true,false,true,true,true,MicState::idle));
        assert(!wake.eligible(100.4,98,true,false,true,true,true,MicState::idle));
        assert(!wake.eligible(100.4,100,false,false,true,true,true,MicState::idle));
        assert(!wake.eligible(100.4,100,true,true,true,true,true,MicState::idle));
        assert(!wake.eligible(100.4,100,true,false,false,true,true,MicState::idle));
        assert(!wake.eligible(100.4,100,true,false,true,false,true,MicState::idle));
        assert(!wake.eligible(100.4,100,true,false,true,true,false,MicState::idle));
        for (auto state : {MicState::active,MicState::unknown})
            assert(!wake.eligible(100.4,100,true,false,true,true,true,state));

        assert(voiceAction(@"Start Voice") == VoiceAction::start);
        assert(voiceAction(@"Unmute microphone") == VoiceAction::start);
        assert(voiceAction(@"Stop Voice") == VoiceAction::stop);
        for (NSString *label in @[@"Stop Voice", @"Stop Listening", @" Stop Voice Mode "])
            assert(voiceAction(label) == VoiceAction::stop);
        for (NSString *label in @[@"Mute", @"Mute microphone", @"Mute mic", @"Turn off microphone", @"Switch to typing"]) {
            assert(voiceAction(label) == VoiceAction::mute);
            assert(effectiveMic(MicState::idle,voiceAction(label)) == MicState::active);
        }
        for (NSString *label in @[@"Stop", @"Stop Skydive", @"Stop task", @"Quit", @"Unmute", @"Pause"])
            assert(voiceAction(label) != VoiceAction::stop);
        assert(stopConfirmed(MicState::idle,true,explicitVoiceStart(@"Start Voice")));
        assert(stopConfirmed(MicState::idle,true,explicitVoiceStart(@"Start Listening")));
        assert(stopConfirmed(MicState::idle,false,false));
        assert(!stopConfirmed(MicState::idle,true,explicitVoiceStart(@"Unmute microphone")));
        assert(!stopConfirmed(MicState::idle,true,explicitVoiceStart(nil)));
        assert(!stopConfirmed(MicState::active,true,true));
        assert(!stopConfirmed(MicState::unknown,true,true));
        assert(voiceAction(@"Toggle Voice") == VoiceAction::unavailable);
        assert(voiceAction(@"Stop Skydive") == VoiceAction::unavailable);
        assert(voiceAction(nil) == VoiceAction::unavailable);
        WakeRequest r;
        auto idle = MicState::idle;
        assert(r.next(idle,VoiceAction::unavailable,true,false) == WakeStep::reveal);
        assert(r.next(idle,VoiceAction::start,false,false) == WakeStep::start);
        r.revealed = true;
        assert(r.next(idle,VoiceAction::stop,false,false) == WakeStep::success);
        // macOS may attribute an active stream to replayd instead of Skydive.
        assert(effectiveMic(idle,VoiceAction::stop) == MicState::active);
        assert(effectiveMic(idle,VoiceAction::start) == MicState::idle);
        assert(effectiveMic(MicState::active,VoiceAction::start) == MicState::active);
        assert(WakeRequest().next(idle,VoiceAction::stop,true,false) == WakeStep::success);
        assert(r.next(idle,VoiceAction::unavailable,true,false) == WakeStep::wait);
        assert(r.next(idle,VoiceAction::start,false,false) == WakeStep::start);
        r.submitted = true;
        assert(r.next(idle,VoiceAction::stop,false,false) == WakeStep::success);
        assert(r.next(idle,VoiceAction::start,false,false) == WakeStep::wait);
        assert(r.next(idle,VoiceAction::start,false,true) == WakeStep::failed);
        for (auto a : {VoiceAction::start,VoiceAction::stop,VoiceAction::unavailable}) {
            assert(r.next(MicState::active,a,false,false) == WakeStep::success);
            assert(WakeRequest().next(MicState::active,a,false,false) == WakeStep::success);
            if (a == VoiceAction::stop) continue;
            assert(WakeRequest().next(MicState::unknown,a,false,false) == WakeStep::wait);
            assert(WakeRequest().next(MicState::unknown,a,false,true) == WakeStep::failed);
        }
        puts("Wake guards, explicit voice controls, verification and duplicate prevention passed.");
    }
}
