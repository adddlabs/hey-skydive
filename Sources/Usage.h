#pragma once
#import <Foundation/Foundation.h>
#include "Activation.hpp"

struct UsageWindow {
    int left = -1;
    double reset = 0;
    bool valid(double now) const { return left >= 0 && (!reset || now < reset); }
};
struct UsageSample {
    UsageWindow week, fiveHours;
};

UsageSample parseLimits(NSDictionary *result);
UsageSample readLimits();

// Only compare successful reads within the same confirmed listening session.
// A late response cannot establish the baseline of a subsequent session.
struct UsageTracker {
    UsageSample sample;
    UsageWindow baseline;
    bool active = false, busy = false, suspended = false;
    double due = 0, lastSuccess = 0, unknownSince = -1;
    unsigned generation = 0;
    int drop = -1;

    void transition(MicState state, bool asleep, double now) {
        if (state != MicState::unknown) unknownSince = -1;
        else if (unknownSince < 0) unknownSince = now;
        // A single missed Accessibility read shouldn't split the session.
        bool listening = !asleep && (state == MicState::active ||
            (active && state == MicState::unknown && now - unknownSince < 5));
        if (active == listening && suspended == asleep) return;
        suspended = asleep;
        active = listening;
        ++generation;
        baseline = {};
        drop = -1;
        due = 0;
    }

    bool start(double now) {
        if (busy || suspended || now < due) return false;
        busy = true;
        due = now + (active ? 60 : 300);
        return true;
    }

    void finish(unsigned request, UsageSample response, double now) {
        busy = false;
        if (request != generation) return;
        sample = response;
        if (!sample.week.valid(now)) sample.week = {};
        if (!sample.fiveHours.valid(now)) sample.fiveHours = {};
        if (sample.week.left >= 0 || sample.fiveHours.left >= 0) lastSuccess = now;
        drop = -1;
        if (!active || sample.week.left < 0) return;
        auto week = sample.week;
        if (!baseline.valid(now) || baseline.reset != week.reset || week.left > baseline.left) {
            baseline = week;
            return;
        }
        drop = baseline.left - week.left;
    }
};
