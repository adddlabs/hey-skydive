#pragma once
#import <Foundation/Foundation.h>
#include <algorithm>
#include <cmath>

// Count audio actually analyzed. Wall time alone cannot establish silence.
struct SpeechClock {
    static constexpr double timeout = 300;
    double lastEnd = -1, start = 0, lastReport = -1;
    void report(double begin, double end, bool speech, double now) {
        if (!std::isfinite(begin) || !std::isfinite(end) || end <= begin || end <= lastEnd) return;
        if (lastEnd < 0 || begin > lastEnd + .05 || now - lastReport > 3) start = begin;
        if (speech) start = end;
        lastEnd = end;
        lastReport = now;
    }
    double quiet(double now) const {
        if (lastReport < 0 || now < lastReport || now - lastReport > 3) return -1;
        return std::max(0., lastEnd - start);
    }
};

@interface SpeechMonitor : NSObject
@property (atomic, readonly) BOOL failed;
- (void)feed:(const float *)samples count:(unsigned)count;
- (double)quietSeconds;
@end
