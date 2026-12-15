#pragma once

enum class MicState { idle, active, unknown };

// Reject delayed callbacks after a stall or device change. A queued event
// belongs only to the capture session that actually heard the wake word.
struct Activation {
    double detectedAt;
    bool eligible(double now, double lastBuffer, bool sameSession, bool suspended,
                  bool healthy, bool authorized, bool chatRunning, MicState skydive) const {
        return skydive == MicState::idle && sameSession && !suspended && healthy && authorized && chatRunning &&
               now >= detectedAt && now - detectedAt < 1.5 &&
               lastBuffer > 0 && now - lastBuffer < 1.0;
    }
};
