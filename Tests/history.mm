#import "History.h"
#include <cassert>
#include <cstdio>

int main() {
    @autoreleasepool {
        NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES].URLByResolvingSymlinksInPath
            URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        assert([NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nil]);
        NSURL *file = [dir URLByAppendingPathComponent:@"sessions.sqlite"];
        using M = MicState;
        using S = SessionState;
        {
            History h;
            h.open(file);
            assert(!h.failed && h.records().empty());
            UsageTracker t;
            auto observe = [&](double time, M state, bool sleep = false) {
                t.transition(state,sleep,time);
                h.observe(t,state,time,time);
            };
            auto read = [&](double time,int left,double reset=10000) {
                t.finish(t.generation,{{left,reset},{}},time);
                h.reading(t.generation,t.sample.week,time,time);
            };
            observe(90,M::idle);
            read(91,99);
            observe(100,M::active);
            assert(h.records().size()==1 && h.current.used==-1);
            read(101,82);
            observe(161,M::active);
            read(162,81);
            observe(188,M::unknown);
            observe(190,M::active);
            assert(h.current.used==1 && h.last.start==0);
            observe(280,M::idle);
            assert(h.last.state==S::finishing && h.last.seconds==180);
            read(281,80);
            assert(h.last.state==S::complete && h.last.used==2);
            assert([lastSessionLabel(h) containsString:@"3m 00s"] && [lastSessionLabel(h) containsString:@"2%"]);
            read(500,70);
            assert(h.last.used==2 && h.records().size()==1);
            observe(501,M::active);
            assert(h.last.used==2);
            read(502,70);
            observe(507,M::idle);
            read(508,70);
            assert(h.last.used==0 && h.last.seconds==6 && h.last.state==S::complete);
            observe(510,M::active);
            unsigned old = t.generation;
            observe(511,M::idle);
            h.reading(old,{69,10000},512,512);
            read(513,69);
            assert(h.last.state==S::partial && h.last.used==-1);
            observe(520,M::active);
            read(521,69);
            read(549,66);
            observe(550,M::idle);
            old=t.generation;
            observe(551,M::active);
            h.reading(old,{63,10000},552,552);
            assert(h.last.state==S::partial && h.last.used==3 && h.current.used==-1);
            read(553,62);
            read(556,61);
            observe(557,M::idle);
            read(559,-1);
            assert(h.last.used==1 && h.last.state==S::partial);
            observe(560,M::active);
            read(561,20,600);
            read(590,18,600);
            read(601,100,20000);
            observe(630,M::idle);
            read(631,99,20000);
            assert(h.last.used==3 && h.last.state==S::partial);
            observe(700,M::active);
            observe(705,M::unknown);
            observe(710,M::unknown);
            assert(h.last.state==S::interrupted);
            observe(730,M::active);
            observe(760,M::unknown,true);
            assert(h.last.state==S::interrupted && h.last.seconds==30);
            observe(800,M::active);
            read(801,58);
            observe(835,M::active);
            assert(h.records().size()==9 && h.current.state==S::live);
        }
        {
            History h;
            h.open(file);
            auto list=h.records();
            assert(list.size()==9 && list.front().state==S::interrupted);
            assert(h.last.seconds==35 && h.last.start==800 && list.back().used==2);
            assert(list[5].state==S::partial && list[5].used==3);
            assert([durationLabel(3721) isEqual:@"1h 02m 01s"]);
        }
        History bad;
        bad.open(dir);
        assert(bad.failed);
        assert([NSFileManager.defaultManager removeItemAtURL:dir error:nil]);
        puts("Session timing, final reads, resets, stale replies, interruptions, recovery and persistence passed.");
    }
}
