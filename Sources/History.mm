#import "History.h"
#include <algorithm>
#include <cmath>

static SessionRecord row(sqlite3_stmt *s) {
    return {sqlite3_column_int64(s,0), sqlite3_column_double(s,1), sqlite3_column_double(s,2),
            sqlite3_column_double(s,3), sqlite3_column_int(s,4), (SessionState)sqlite3_column_int(s,5)};
}

void History::open(NSURL *file) {
    failed = true;
    // macOS can use symlinked parent directories. Refuse a symlink at the database itself.
    char parent[PATH_MAX];
    if (!file.isFileURL || !realpath(file.URLByDeletingLastPathComponent.fileSystemRepresentation, parent)) return;
    NSString *path = [@(parent) stringByAppendingPathComponent:file.lastPathComponent];
    if (sqlite3_open_v2(path.fileSystemRepresentation, &db,
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nullptr) != SQLITE_OK) return;
    if (sqlite3_exec(db,"CREATE TABLE IF NOT EXISTS sessions (id INTEGER PRIMARY KEY, start REAL,"
        "end REAL, seconds REAL, used INTEGER, state INTEGER)",nullptr,nullptr,nullptr) != SQLITE_OK) return;
    sqlite3_stmt *s = nullptr;
    if (sqlite3_prepare_v2(db,"SELECT * FROM sessions ORDER BY id DESC LIMIT 1",-1,&s,nullptr) != SQLITE_OK) return;
    int rc = sqlite3_step(s);
    if (rc == SQLITE_ROW) last = row(s);
    failed = rc != SQLITE_ROW && rc != SQLITE_DONE;
    sqlite3_finalize(s);
}

void History::save() {
    ++revision;
    if (!db) { failed = true; return; }
    // A pending final read can be lost on quit. Persist the known portion.
    SessionState state = current.state;
    if (state == SessionState::live) state = SessionState::interrupted;
    if (state == SessionState::finishing) state = SessionState::partial;
    sqlite3_stmt *s = nullptr;
    failed = true;
    if (sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO sessions(id,start,end,seconds,used,state)"
        " VALUES(?,?,?,?,?,?)",-1,&s,nullptr) != SQLITE_OK) return;
    if (current.id) sqlite3_bind_int64(s,1,current.id);
    sqlite3_bind_double(s,2,current.start);
    sqlite3_bind_double(s,3,current.end);
    sqlite3_bind_double(s,4,current.seconds);
    sqlite3_bind_int(s,5,current.used);
    sqlite3_bind_int(s,6,(int)state);
    failed = sqlite3_step(s) != SQLITE_DONE;
    if (!failed && !current.id) current.id = sqlite3_last_insert_rowid(db);
    sqlite3_finalize(s);
    saved = current.seconds;
}

std::vector<SessionRecord> History::records() {
    std::vector<SessionRecord> rows;
    sqlite3_stmt *s = nullptr;
    if (!db || sqlite3_prepare_v2(db,"SELECT * FROM sessions ORDER BY id DESC",-1,&s,nullptr) != SQLITE_OK) {
        failed = true;
        return rows;
    }
    int rc;
    while ((rc = sqlite3_step(s)) == SQLITE_ROW) {
        auto record = row(s);
        rows.push_back(record.id == current.id ? current : record);
    }
    if (rc != SQLITE_DONE) failed = true;
    sqlite3_finalize(s);
    return rows;
}

void History::observe(const UsageTracker &t, MicState state, double wall, double uptime) {
    if (current.state == SessionState::finishing && generation != t.generation) {
        // A new session or suspension invalidates the previous stop request.
        current.state = SessionState::partial;
        last = current;
        ++revision;
    }
    generation = t.generation;
    if (t.active && current.state != SessionState::live) {
        current = {};
        current.start = wall;
        current.state = SessionState::live;
        began = uptime;
        first = {};
        carried = 0;
        partial = false;
        save();
    }
    if (current.state != SessionState::live) return;
    current.seconds = std::max(0., uptime - began);
    current.end = wall;
    if (t.active) {
        if (current.seconds - saved >= 30) save();
        return;
    }
    bool stopped = !t.suspended && state == MicState::idle;
    current.state = !stopped ? SessionState::interrupted :
        first.left >= 0 ? SessionState::finishing : SessionState::partial;
    save();
    last = current;
}

// Keep the measured portions on both sides of a reset. Never subtract
// percentages from different allowance windows or treat missing data as zero.
void History::measure(UsageWindow week, double wall) {
    if (!week.valid(wall)) {
        if (first.left < 0 || current.state == SessionState::finishing) partial = true;
        return;
    }
    if (first.left < 0) {
        first = week;
    } else if (!first.valid(wall) || first.reset != week.reset || week.left > first.left) {
        carried = std::max(0, current.used);
        partial = true;
        first = week;
    } else {
        current.used = carried + first.left - week.left;
    }
}

void History::reading(unsigned request, UsageWindow week, double wall, double uptime) {
    if (request != generation) return;
    if (current.state == SessionState::live) {
        current.seconds = std::max(0., uptime - began);
        current.end = wall;
        measure(week, wall);
        save();
    } else if (current.state == SessionState::finishing) {
        measure(week, wall);
        current.state = partial ? SessionState::partial : SessionState::complete;
        save();
        last = current;
    }
}

NSString *durationLabel(double seconds) {
    long n = std::max(0L, std::lround(seconds));
    if (n >= 3600) return [NSString stringWithFormat:@"%ldh %02ldm %02lds",n/3600,(n/60)%60,n%60];
    if (n >= 60) return [NSString stringWithFormat:@"%ldm %02lds",n/60,n%60];
    return n ? [NSString stringWithFormat:@"%lds",n] : @"<1s";
}

NSString *lastSessionLabel(const History &history) {
    const auto &r = history.last;
    if (!r.start) return @"Last session  ·  No sessions recorded";
    NSString *amount = r.used < 0 ? @"Usage unavailable" :
        [NSString stringWithFormat:@"%d%% of weekly allowance used", r.used];
    if (r.state == SessionState::finishing) amount = @"Updating…";
    else if (r.state == SessionState::interrupted) amount = [amount stringByAppendingString:@" (interrupted)"];
    else if (r.state == SessionState::partial && r.used >= 0) amount = [amount stringByAppendingString:@" (partial)"];
    return [NSString stringWithFormat:@"Last session  ·  %@  ·  %@",durationLabel(r.seconds), amount];
}
