// Standalone tests. The child emulates the three protocol messages locally.
#import "../Sources/Usage.mm"
#include <cassert>
#include <iostream>
#include <string>

static int mock() {
    std::string line;
    for (auto method : {"initialize", "initialized", "account/rateLimits/read"}) {
        if (!std::getline(std::cin,line)) return 1;
        auto data = [NSData dataWithBytes:line.data() length:line.size()];
        auto msg = dict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
        if (![msg[@"method"] isEqual:@(method)]) return 2;
        if ([msg[@"id"] isEqual:@1]) std::cout << R"({"id":1,"result":{}})" << std::endl;
    }
    std::cout << R"({"method":"notice"})" << std::endl;
    std::cout << R"({"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":24}}}})" << std::endl;
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) return mock();
        if (getenv("CHECK_CLI_SIGNATURE")) {
            assert(trustedCLI([NSURL fileURLWithPath:@"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"]));
            puts("Verified installed CLI signing identity.");
        }
        if (getenv("CHECK_LIVE_USAGE")) {
            auto sample = readLimits();
            printf("Weekly left %d, five-hour left %d (-1 = unavailable)\n",sample.week.left,sample.fiveHours.left);
            return sample.week.left == -1;
        }
        NSDictionary *w = @{@"windowDurationMins":@10080, @"usedPercent":@22, @"resetsAt":@10000};
        NSDictionary *h = @{@"windowDurationMins":@300, @"usedPercent":@77};
        auto both = parseLimits(@{@"rateLimitsByLimitId":@{@"codex":@{@"primary":h,@"secondary":w}},
                                  @"rateLimits":@{@"primary":h}});
        assert(both.week.left == 78 && both.fiveHours.left == 23 && both.week.reset == 10000);
        assert(parseLimits(@{@"rateLimits":@{@"primary":w}}).week.left == 78);
        assert(parseLimits(@{@"rateLimits":@{@"primary":h}}).week.left == -1);
        assert(parseLimits(@{@"rateLimits":@{@"primary":w,@"limitId":@"other"}}).week.left == -1);
        for (id bad in @[NSNull.null, @YES, @"44", @[]]) {
            assert(parseLimits(@{@"rateLimits":@{@"primary":@{@"windowDurationMins":@10080,
                                                            @"usedPercent":bad}}}).week.left == -1);
        }
        UsageTracker t;
        auto active = MicState::active, idle = MicState::idle, unknown = MicState::unknown;
        assert(t.start(10) && !t.start(10));
        t.finish(0,both,11);
        assert(!t.start(309) && t.start(310));
        t.transition(active,false,320);
        t.finish(0,both,321); // old idle request
        assert(t.baseline.left == -1 && t.start(321));
        t.finish(t.generation,both,322);
        assert(t.drop == -1 && !t.start(380) && t.start(381));
        both.week.left = 76;
        t.finish(t.generation,both,382);
        assert(t.drop == 2);
        t.transition(unknown,false,383);
        t.transition(active,false,385);
        assert(t.drop == 2);
        assert(t.start(441));
        t.finish(t.generation,{},442);
        assert(t.sample.week.left == -1 && t.drop == -1);
        assert(t.start(501));
        both.week.left = 75;
        t.finish(t.generation,both,502);
        assert(t.drop == 3);
        assert(t.start(561));
        both.week = {96,20000};
        t.finish(t.generation,both,562);
        assert(t.drop == -1 && t.baseline.left == 96);
        t.transition(idle,false,565);
        assert(!t.active && t.drop == -1 && t.start(565));
        t.transition(active,false,567);
        t.finish(t.generation-1,both,568);
        assert(t.start(568) && t.baseline.left == -1);
        t.finish(t.generation,both,569);
        t.transition(unknown,true,570);
        assert(!t.active && !t.start(571));
        t.transition(active,false,580);
        assert(t.start(580));
        t.finish(t.generation,both,581);
        t.transition(unknown,false,582);
        t.transition(unknown,false,587);
        assert(!t.active && t.baseline.left == -1);
        assert(!both.week.valid(20000));
        NSURL *url = [NSURL fileURLWithPath:@(argv[0])];
        assert(!trustedCLI(url));
        assert(query(url,5).week.left == 76);
        assert(query(url,0).week.left == -1);
        assert(query([NSURL fileURLWithPath:@"/does/not/exist"],1).week.left == -1);
        puts("Usage parsing, transitions, refresh intervals, stale replies, reset and mock RPC passed.");
    }
}
