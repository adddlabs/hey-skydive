#pragma once
#import "Usage.h"
#include <sqlite3.h>
#include <vector>
#include "WakeFilter.hpp"

enum class SessionState { interrupted, partial, complete, live, finishing };
struct WakeEvent {
    sqlite3_int64 id = 0, session = 0;
    double detected = 0;
    NSString *source = nil, *phrase = nil, *mic = nil, *sensitivity = nil, *outcome = nil;
    WakeMetrics metrics;
};
struct SessionRecord {
    sqlite3_int64 id = 0;
    double start = 0, end = 0, seconds = 0;
    int used = -1;
    SessionState state = SessionState::interrupted;
    bool flagged = false;
    WakeEvent event;
};

// Main-thread only. Persist a live checkpoint as interrupted until a stop
// is observed. A crash must never count time while the helper was absent.
class History {
    sqlite3 *db = nullptr;
    double began = 0, saved = 0;
    unsigned generation = 0;
    UsageWindow first;
    int carried = 0;
    bool partial = false;
    sqlite3_int64 awaiting = 0;
    double deadline = 0;
    void save();
    void measure(UsageWindow week, double wall);
public:
    History() = default;
    History(const History &) = delete;
    History &operator=(const History &) = delete;
    ~History() { sqlite3_close(db); }
    SessionRecord current, last;
    bool failed = false;
    unsigned revision = 0;
    void open(NSURL *file);
    void observe(const UsageTracker &tracker, MicState state, double wall, double uptime);
    void reading(unsigned request, UsageWindow week, double wall, double uptime);
    std::vector<SessionRecord> records();
    sqlite3_int64 recordEvent(const WakeEvent &event);
    void submitted(sqlite3_int64 id, double uptime);
    void outcome(sqlite3_int64 id, NSString *result, bool cancel = false);
    bool flag(sqlite3_int64 session, bool value);
    std::vector<WakeEvent> events();
};
NSString *durationLabel(double seconds);
NSString *lastSessionLabel(const History &history);
