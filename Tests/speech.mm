#import "SpeechMonitor.h"
#import <AVFoundation/AVFoundation.h>
#include <cassert>
#include <cstdio>
#include <unistd.h>

static void silence(SpeechMonitor *monitor, int seconds) {
    float zeros[1600] = {};
    for (int i = 0; i < seconds*10; i++) {
        @autoreleasepool { [monitor feed:zeros count:1600]; }
    }
    usleep(250000);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        SpeechClock clock;
        assert(clock.quiet(0) < 0);
        for (int i=0; i<300; ++i) clock.report(i,i+1,false,i+1);
        assert(clock.quiet(300) == SpeechClock::timeout);
        clock.report(300,301,true,301);
        assert(clock.quiet(301) == 0);
        for (int i=301; i<600; ++i) clock.report(i,i+1,false,i+1);
        assert(clock.quiet(600) == 299);
        assert(clock.quiet(604) < 0);
        clock.report(608,609,false,609);
        assert(clock.quiet(609) == 1);
        clock.report(609,610,false,620);
        assert(clock.quiet(620) == 1);
        puts("Five-minute clock, speech reset and interruptions passed.");
        if (argc < 2) return 0;
        SpeechMonitor *monitor = [SpeechMonitor new];
        assert(monitor);
        silence(monitor, 305);
        printf("Silence detected for %.2f seconds\n", monitor.quietSeconds);
        assert(monitor.quietSeconds >= SpeechClock::timeout);
        AVAudioFile *file = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:@(argv[1])] error:nil];
        assert(file.length > 0 && file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1);
        AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:1600];
        while ([file readIntoBuffer:pcm error:nil] && pcm.frameLength)
            [monitor feed:pcm.floatChannelData[0] count:pcm.frameLength];
        silence(monitor, 3);
        printf("Quiet time after speech sample: %.2f seconds\n", monitor.quietSeconds);
        assert(monitor.quietSeconds >= 0 && monitor.quietSeconds < file.length / 16000. + 4);
    }
}
