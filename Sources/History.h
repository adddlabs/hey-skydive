#pragma once
#import "Usage.h"
#include <sqlite3.h>
#include <vector>

enum class SessionState { interrupted, partial, complete, live, finishing };
struct SessionRecord {
    sqlite3_int64 id = 0;
    double start = 0, end = 0, seconds = 0;
    int used = -1;
    SessionState state = SessionState::interrupted;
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
};
NSString *durationLabel(double seconds);
NSString *lastSessionLabel(const History &history);
