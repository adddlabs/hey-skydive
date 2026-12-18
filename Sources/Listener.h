#include "WakeFilter.hpp"
#import <AVFoundation/AVFoundation.h>

@interface Listener : NSObject <AVCaptureAudioDataOutputSampleBufferDelegate>
@property (readonly) BOOL monitoringSpeech;
- (instancetype)initForSpeechWithDevice:(AVCaptureDevice *)device;
- (double)quietSeconds;
@property (readonly) AVCaptureDevice *device;
@property (readonly) double lastBuffer;
@property (readonly) NSString *error;
- (instancetype)initWithDevice:(AVCaptureDevice *)device
                          wake:(void (^)(Listener *source, double detectedAt, WakeMetrics metrics))wake;
- (void)start;
// Invalidate immediately on the main queue before scheduling teardown.
- (void)invalidate;
- (void)stop;
@end
