#import "Listener.h"
#import "SpeechMonitor.h"
#include "Detector.hpp"
#include <memory>
#include <vector>

@interface Listener ()
@property (atomic, strong) SpeechMonitor *monitor;
@property (readwrite) double lastBuffer;
@property (atomic) BOOL invalidated;
@property (readwrite, copy) NSString *error;
@end

@implementation Listener {
    AVCaptureSession *_session;
    std::unique_ptr<Detector> _detector;
    std::vector<float> _samples;
    void (^_wake)(Listener *, double, WakeMetrics);
}

- (instancetype)initWithDevice:(AVCaptureDevice *)device wake:(void (^)(Listener *, double, WakeMetrics))wake {
    if ((self = [super init])) {
        _device = device;
        _wake = [wake copy];
    }
    return self;
}

- (instancetype)initForSpeechWithDevice:(AVCaptureDevice *)device {
    if ((self = [self initWithDevice:device wake:nil])) _monitoringSpeech = YES;
    return self;
}

- (double)quietSeconds {
    if (!_monitoringSpeech || self.invalidated || self.error || !_device.connected ||
        NSProcessInfo.processInfo.systemUptime - self.lastBuffer > 1) return -1;
    SpeechMonitor *monitor = self.monitor;
    return monitor ? monitor.quietSeconds : -1;
}

// The controller serializes session setup and teardown off the UI thread.
- (void)start {
    if (self.invalidated) return;
    if (_monitoringSpeech) {
        self.monitor = [SpeechMonitor new];
        if (!self.monitor) { self.error = @"Speech detection unavailable"; return; }
    } else if (![self prepareDetector]) return;
    if (self.invalidated) return;
    [self startCapture];
}

- (BOOL)prepareDetector {
    try {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        auto word = words[0];
        auto tuning = levels[0];
        for (auto option : words)
            if ([[defaults stringForKey:@"WakeWord"] isEqualToString:@(option.name)]) word = option;
        for (auto option : levels)
            if ([[defaults stringForKey:@"Sensitivity"] isEqualToString:@(option.name)]) tuning = option;
        _detector = std::make_unique<Detector>(NSBundle.mainBundle.resourcePath.fileSystemRepresentation,
                                               word, tuning, [defaults boolForKey:@"IsolateComputer"]);
    } catch (const std::exception &e) {
        self.error = @(e.what());
        return NO;
    }
    return YES;
}

- (void)startCapture {
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:_device error:&error];
    AVCaptureAudioDataOutput *output = [AVCaptureAudioDataOutput new];
    _session = [AVCaptureSession new];
    if (!input || ![_session canAddInput:input]) {
        self.error = error.localizedDescription ?: @"Microphone unavailable";
        return;
    }
    [_session addInput:input];
    if (![_session canAddOutput:output]) {
        self.error = @"Audio output unavailable";
        return;
    }
    [_session addOutput:output];
    output.audioSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @16000,
        AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32,
        AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsNonInterleaved: @NO
    };
    [output setSampleBufferDelegate:self queue:dispatch_queue_create("skydive.audio", DISPATCH_QUEUE_SERIAL)];
    if (self.invalidated) return;
    [_session startRunning];
    if (!_session.running) self.error = @"Couldn’t start microphone";
}

- (void)invalidate { self.invalidated = YES; }

- (void)stop {
    for (AVCaptureAudioDataOutput *output in _session.outputs)
        [output setSampleBufferDelegate:nil queue:NULL];
    [_session stopRunning];
    _session = nil;
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)buffer
       fromConnection:(AVCaptureConnection *)connection {
    if (self.invalidated || self.error || !CMSampleBufferDataIsReady(buffer)) return;
    auto description = CMSampleBufferGetFormatDescription(buffer);
    if (!description) return;
    auto format = CMAudioFormatDescriptionGetStreamBasicDescription(description);
    if (!format || format->mFormatID != kAudioFormatLinearPCM || format->mSampleRate != 16000 ||
        format->mChannelsPerFrame != 1 || format->mBitsPerChannel != 32 ||
        !(format->mFormatFlags & kAudioFormatFlagIsFloat)) {
        self.error = @"Unsupported microphone format";
        return;
    }
    auto data = CMSampleBufferGetDataBuffer(buffer);
    if (!data) return;
    auto bytes = CMBlockBufferGetDataLength(data);
    if (!bytes || bytes % sizeof(float)) return;
    _samples.resize(bytes / sizeof(float));
    if (CMBlockBufferCopyDataBytes(data, 0, bytes, _samples.data()) != noErr) return;
    const double timestamp = NSProcessInfo.processInfo.systemUptime;
    if (_monitoringSpeech) {
        if (self.lastBuffer && timestamp - self.lastBuffer > 1) {
            self.error = @"Audio interrupted";
            return;
        }
        self.lastBuffer = timestamp;
        SpeechMonitor *monitor = self.monitor;
        [monitor feed:_samples.data() count:(unsigned)_samples.size()];
        if (monitor.failed) self.error = @"Speech detection failed";
        return;
    }
    self.lastBuffer = timestamp;
    _detector->feed(_samples.data(), (int)_samples.size(), (int)format->mSampleRate);
    WakeMetrics metrics = _detector->metrics;
    if (metrics.decision != WakeDecision::none) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.invalidated) self->_wake(self, timestamp, metrics);
        });
    }
}
@end
