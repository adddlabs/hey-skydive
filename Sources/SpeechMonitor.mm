#import "SpeechMonitor.h"
#import <SoundAnalysis/SoundAnalysis.h>
#import <AVFAudio/AVFAudio.h>

@interface SpeechMonitor () <SNResultsObserving>
@property (atomic, readwrite) BOOL failed;
@end

@implementation SpeechMonitor {
    SNAudioStreamAnalyzer *_analyzer;
    AVAudioFormat *_format;
    AVAudioFramePosition _position;
    SpeechClock _clock;
}

- (instancetype)init {
    if ((self = [super init])) {
        _format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
        _analyzer = [[SNAudioStreamAnalyzer alloc] initWithFormat:_format];
        SNClassifySoundRequest *request = [[SNClassifySoundRequest alloc]
            initWithClassifierIdentifier:SNClassifierIdentifierVersion1 error:nil];
        if (![request.knownClassifications containsObject:@"speech"]) return nil;
        request.windowDuration = CMTimeMake(1, 1);
        request.overlapFactor = .5;
        if (![_analyzer addRequest:request withObserver:self error:nil]) return nil;
    }
    return self;
}

- (void)feed:(const float *)samples count:(unsigned)count {
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:count];
    if (!pcm) { self.failed = YES; return; }
    pcm.frameLength = count;
    memcpy(pcm.floatChannelData[0], samples, count * sizeof(float));
    [_analyzer analyzeAudioBuffer:pcm atAudioFramePosition:_position];
    _position += count;
}

- (void)request:(id<SNRequest>)request didProduceResult:(id<SNResult>)result {
    if (![result isKindOfClass:SNClassificationResult.class]) { self.failed = YES; return; }
    SNClassificationResult *r = (SNClassificationResult *)result;
    if (!r.classifications.count) { self.failed = YES; return; }
    bool speech = false;
    for (NSString *label in @[@"speech", @"whispering", @"shout", @"yell", @"children_shouting", @"singing"]) {
        if ([r classificationForIdentifier:label].confidence >= .30) { speech = true; break; }
    }
    @synchronized (self) {
        _clock.report(CMTimeGetSeconds(r.timeRange.start), CMTimeGetSeconds(CMTimeRangeGetEnd(r.timeRange)),
                      speech, NSProcessInfo.processInfo.systemUptime);
    }
}

- (void)request:(id<SNRequest>)request didFailWithError:(NSError *)error { self.failed = YES; }

- (double)quietSeconds {
    @synchronized (self) {
        return self.failed ? -1 : _clock.quiet(NSProcessInfo.processInfo.systemUptime);
    }
}
@end
