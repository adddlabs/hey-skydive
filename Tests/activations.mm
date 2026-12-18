#import "History.h"
#include <cassert>
#include <cstdio>

static void filterTests() {
    auto sample = [](WakeFilter &filter, int frames, int period) {
        float data[160];
        for (int i=0; i<160; ++i) data[i] = !period ? 0.f : (i/period%2 ? .12f : -.12f);
        for (int i=0; i<frames; ++i) { filter.add(data,37); filter.add(data+37,123); }
    };
    WakeFilter f;
    sample(f,300,0);
    assert(!f.evaluate().accepted());
    sample(f,60,40);
    sample(f,14,0);
    assert(f.evaluate().decision==WakeDecision::ongoing);
    sample(f,1,0);
    assert(f.evaluate().accepted() && f.evaluate().afterMs==150);
    sample(f,130,40);
    sample(f,25,0);
    assert(f.evaluate().decision==WakeDecision::noBreak);
    sample(f,65,40);
    sample(f,8,1);
    sample(f,30,0);
    assert(f.evaluate().decision==WakeDecision::sibilant);
    sample(f,240,0);
    sample(f,18,40);
    sample(f,8,0);
    sample(f,21,40);
    sample(f,19,0);
    assert(f.evaluate().accepted());
}

int main(int argc, char **argv) {
    @autoreleasepool {
        filterTests();
        NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
            URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        assert([NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO
            attributes:@{NSFilePosixPermissions:@0700} error:nil]);
        NSURL *file = [dir URLByAppendingPathComponent:@"sessions.sqlite"];
        if (argc==2) {
            // Test upgrade on a private, disposable copy only.
            assert([NSFileManager.defaultManager copyItemAtURL:[NSURL fileURLWithPath:@(argv[1])]
                                                         toURL:file error:nil]);
        } else {
            sqlite3 *db = nullptr;
            assert(sqlite3_open(file.fileSystemRepresentation,&db)==SQLITE_OK);
            assert(sqlite3_exec(db,"CREATE TABLE sessions(id INTEGER PRIMARY KEY, start REAL,end REAL,"
                "seconds REAL,used INTEGER,state INTEGER);INSERT INTO sessions VALUES(1,100,130,30,1,2)",
                nullptr,nullptr,nullptr)==SQLITE_OK);
            sqlite3_close(db);
        }
        sqlite3_int64 linked = 0;
        size_t existing = 0;
        {
            History h;
            h.open(file);
            assert(!h.failed && h.events().empty());
            existing = h.records().size();
            assert(existing && !h.records().front().event.id);
            printf("Preserved %zu previous sessions.\n",existing);
            WakeEvent e;
            e.source=@"Wake word"; e.phrase=@"Computer"; e.sensitivity=@"Balanced";
            e.detected=411.125; e.mic=@"Desk's USB Mic";
            e.metrics={WakeDecision::ongoing,150,50,220};
            e.outcome=@"Blocked";
            assert(h.recordEvent(e) && h.records().size()==existing);
            UsageTracker t;
            auto observe = [&](MicState state,double at) {
                t.transition(state,false,at);
                h.observe(t,state,at,at);
            };
            observe(MicState::active,412);
            assert(!h.records().front().event.id);
            observe(MicState::idle,417);
            e.metrics={WakeDecision::pass,170,230,240};
            e.detected=420.625; e.outcome=@"Checking voice";
            auto id=h.recordEvent(e);
            h.submitted(id,421);
            observe(MicState::active,422);
            h.outcome(id,@"Voice is on");
            linked=h.current.id;
            assert(h.flag(linked,true));
            observe(MicState::active,455);
            observe(MicState::idle,456);
            auto r=h.records().front();
            assert(r.flagged && r.event.id==id && r.event.session==r.id);
            assert(r.event.detected==420.625 && [r.event.mic isEqual:e.mic] && r.event.metrics.afterMs==230);
            assert([r.event.outcome isEqual:@"Voice is on"]);
            observe(MicState::active,460);
            assert(!h.records().front().event.id);
            observe(MicState::idle,461);
            auto late=h.recordEvent(e);
            h.submitted(late,470);
            observe(MicState::active,475);
            assert(!h.records().front().event.id);
            observe(MicState::idle,476);
            auto cancelled=h.recordEvent(e);
            h.submitted(cancelled,480);
            h.outcome(cancelled,@"Cancelled",true);
            observe(MicState::active,481);
            assert(!h.records().front().event.id);
            assert(!h.failed);
        }
        {
            History h;
            h.open(file);
            assert(h.events().size()==4 && h.records().size()==existing+5);
            assert(h.records()[3].flagged && h.records()[3].event.session==linked);
            assert(h.flag(linked,false) && !h.records()[3].flagged);
            assert(!h.flag(0,true) && !h.failed);
        }
        assert([NSFileManager.defaultManager removeItemAtURL:dir error:nil]);
        puts("Pause checks, event records, attribution, expiration, cancellation and undo passed.");
    }
}
