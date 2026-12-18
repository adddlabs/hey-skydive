#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>
#import <IOKit/IOKitLib.h>
#import <CoreAudio/CoreAudio.h>
#import "Listener.h"
#import "HistoryWindow.h"
#import "SpeechMonitor.h"
#import "VoiceControl.h"
#import <ApplicationServices/ApplicationServices.h>
#include "Detector.hpp"
#include "Activation.hpp"
#import "SkydiveState.h"

static NSUserDefaults *prefs() { return NSUserDefaults.standardUserDefaults; }
static double now() { return NSProcessInfo.processInfo.systemUptime; }

static bool unlockedConsole() {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return [session[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue] &&
           ![session[@"CGSSessionScreenIsLocked"] boolValue];
}

static bool chatOpen() {
    for (NSString *identifier in @[@"com.openai.codex", @"com.openai.chat"]) {
        for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier]) {
            if (!app.terminated && app.finishedLaunching &&
                [app.bundleURL.lastPathComponent isEqualToString:@"ChatGPT.app"]) return true;
        }
    }
    return false;
}

static bool lidClosed() {
    io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return false;
    NSNumber *closed = CFBridgingRelease(IORegistryEntryCreateCFProperty(root,
        CFSTR("AppleClamshellState"), kCFAllocatorDefault, 0));
    IOObjectRelease(root);
    return closed.boolValue;
}

static NSArray<AVCaptureDevice *> *microphones() {
    return [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeMicrophone]
        mediaType:AVMediaTypeAudio position:AVCaptureDevicePositionUnspecified].devices;
}

static BOOL internalMic(AVCaptureDevice *d) {
    return d.transportType == kAudioDeviceTransportTypeBuiltIn;
}

static AVCaptureDevice *selectedMic(bool closed) {
    NSString *choice = [prefs() stringForKey:@"Input"];
    AVCaptureDevice *builtin = nil;
    for (AVCaptureDevice *d in microphones()) {
        if (choice && [choice isEqualToString:d.uniqueID]) return closed && internalMic(d) ? nil : d;
        if (internalMic(d)) builtin = d;
    }
    if (choice) return nil;  // Don't silently switch a pinned microphone.
    if (!closed && builtin) return builtin;
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
    return closed && internalMic(device) ? nil : device;
}

static void askForAccessibility() {
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation App {
    NSStatusItem *_icon;
    Listener *_listener;
    dispatch_queue_t _sessions;
    NSString *_status, *_voiceStatus;
    NSMenuItem *_voiceLine, *_helperLine;
    MicState _displayed;
    UsageTracker _usage;
    History _history;
    sqlite3_int64 _activeEvent;
    HistoryWindow *_historyWindow;
    NSMenuItem *_lastLine, *_historyLine;
    NSMenuItem *_weekLine, *_shortLine, *_sessionLine, *_updatedLine, *_refreshLine;
    VoiceControl *_voice;
    BOOL _diagnostics, _testOnce;
    double _testDeadline;
    double _lastTrigger, _started;
    double _stopSent, _retrySpeechAt;
    BOOL _locked, _asleep, _inactive, _askedMic, _askedAccessibility;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [prefs() registerDefaults:@{@"IsolateComputer": @YES, @"WakeWord": @(words[0].name), @"Sensitivity": @(levels[0].name)}];
    NSURL *support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory
        inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
    NSURL *folder = [support URLByAppendingPathComponent:@"Hey Skydive" isDirectory:YES];
    if (folder && [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:nil])
        _history.open([folder URLByAppendingPathComponent:@"Sessions.sqlite"]);
    else _history.failed = true;
    _voice = [VoiceControl new];
    NSArray *args = NSProcessInfo.processInfo.arguments;
    _diagnostics = [args containsObject:@"--diagnostics"];
    _testOnce = [args containsObject:@"--test-voice"];
    _testDeadline = now() + 8;
    [prefs() removeObjectForKey:@"Status"];
    [prefs() removeObjectForKey:@"VoiceCheck"];
    [prefs() removeObjectForKey:@"VoiceResult"];
    _sessions = dispatch_queue_create("skydive.sessions", DISPATCH_QUEUE_SERIAL);
    _icon = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _icon.button.imagePosition = NSImageLeft;
    _icon.menu = [NSMenu new];
    _icon.menu.delegate = self;
    [self indicate:MicState::unknown];
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *event in @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
            NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification,
            NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification]) {
        [workspace addObserver:self selector:@selector(change:) name:event object:nil];
    }
    for (NSString *event in @[@"com.apple.screenIsLocked", @"com.apple.screenIsUnlocked"]) {
        [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(change:)
            name:event object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    }
    if (![prefs() boolForKey:@"ReviewedSetup"] && ![prefs() boolForKey:@"ConfiguredLogin"]) {
        [prefs() setBool:YES forKey:@"Paused"];
        NSAlert *setup = [NSAlert new];
        setup.messageText = @"Enable the wake word for Skydive?";
        setup.informativeText = @"While ChatGPT is open, this helper uses the microphone locally, even after you tell Skydive to stop listening. Anyone nearby can trigger it.\n\nAccessibility lets the helper select Start Voice in Skydive. It checks audio input before acting. You can pause from the menu bar dot or turn on Open at Login there.";
        [setup addButtonWithTitle:@"Enable Listening"];
        [setup addButtonWithTitle:@"Keep Paused"];
        [NSApp activate];
        BOOL enable = [setup runModal] == NSAlertFirstButtonReturn;
        [prefs() setBool:!enable forKey:@"Paused"];
        [prefs() setBool:YES forKey:@"ReviewedSetup"];
    }
    [self refresh];
    NSTimer *timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *){ [self refresh]; }];
    timer.tolerance = .1;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)change:(NSNotification *)note {
    NSString *n = note.name;
    if ([n isEqualToString:@"com.apple.screenIsLocked"]) _locked = YES;
    if ([n isEqualToString:@"com.apple.screenIsUnlocked"]) _locked = NO;
    if ([n isEqualToString:NSWorkspaceWillSleepNotification]) _asleep = YES;
    if ([n isEqualToString:NSWorkspaceDidWakeNotification]) _asleep = NO;
    if ([n isEqualToString:NSWorkspaceSessionDidResignActiveNotification]) _inactive = YES;
    if ([n isEqualToString:NSWorkspaceSessionDidBecomeActiveNotification]) _inactive = NO;
    [self refresh];
}

- (void)stop {
    if (_activeEvent) {
        _history.outcome(_activeEvent, @"Cancelled", true);
        _activeEvent = 0;
    }
    [_voice cancel];
    Listener *old = _listener;
    [old invalidate];
    _listener = nil;
    if (old) dispatch_async(_sessions, ^{ [old stop]; });
}

static NSString *timeLabel(double timestamp) {
    if (!timestamp) return @"—";
    return [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:timestamp]
                                         dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
}

static NSString *windowLabel(NSString *name, UsageWindow window) {
    if (window.left < 0) return [name stringByAppendingString:@"  —"];
    NSString *reset = window.reset ? [@"  ·  Resets " stringByAppendingString:timeLabel(window.reset)] : @"";
    return [NSString stringWithFormat:@"%@  %d%% left%@", name, window.left, reset];
}

- (void)renderUsage {
    auto week = _usage.sample.week;
    NSString *remaining = week.left >= 0 ? [NSString stringWithFormat:@"%d%%",week.left] : @"—";
    NSString *session = @"";
    BOOL listening = _displayed == MicState::active && _usage.active;
    if (listening) {
        if (_usage.drop < 0) session = @"  ·  —";
        else if (!_usage.drop) session = @"  ·  0%";
        else session = [NSString stringWithFormat:@"  ·  −%d%%",_usage.drop];
    }
    NSString *title = [remaining stringByAppendingString:session];
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    NSMutableAttributedString *label = [[NSMutableAttributedString alloc] initWithString:title
        attributes:@{NSFontAttributeName:font}];
    if (week.left >= 0 && week.left < 25) {
        [label addAttribute:NSForegroundColorAttributeName
                      value:week.left < 10 ? NSColor.systemRedColor : NSColor.systemOrangeColor
                      range:NSMakeRange(0, remaining.length)];
    }
    _icon.button.attributedTitle = label;
    _weekLine.title = windowLabel(@"Weekly",week);
    _shortLine.hidden = _usage.sample.fiveHours.left < 0;
    _shortLine.title = windowLabel(@"5 hours",_usage.sample.fiveHours);
    _sessionLine.hidden = !listening;
    _sessionLine.title = _usage.drop < 0 ? @"This session  ·  Waiting for readings" :
        [NSString stringWithFormat:@"This session  ·  %d%% of weekly allowance used across account",_usage.drop];
    _lastLine.title = lastSessionLabel(_history);
    _historyLine.title = _history.failed ? @"Usage History… (storage error)" : @"Usage History…";
    if (_historyWindow.window.visible) [_historyWindow update:_history];
    _updatedLine.title = [@"Last successful refresh  ·  " stringByAppendingString:timeLabel(_usage.lastSuccess)];
    _refreshLine.title = _usage.busy ? @"Refreshing…" : @"Refresh Usage";
    _refreshLine.enabled = !_usage.busy && !_usage.suspended;
    [self updateDescription];
}

- (void)pollUsage:(BOOL)suspended {
    double timestamp = NSDate.date.timeIntervalSince1970;
    unsigned previous = _usage.generation;
    _usage.transition(_displayed, suspended, timestamp);
    _history.observe(_usage, _displayed, timestamp, now());
    if (_historyWindow.window.visible && _usage.active) [_historyWindow update:_history];
    auto &sample = _usage.sample;
    bool expired = (sample.week.left >= 0 && !sample.week.valid(timestamp)) ||
                   (sample.fiveHours.left >= 0 && !sample.fiveHours.valid(timestamp));
    if (expired) {
        if (!sample.week.valid(timestamp)) {
            sample.week = {};
            _usage.drop = -1;
        }
        if (!sample.fiveHours.valid(timestamp)) sample.fiveHours = {};
        _usage.due = 0;
    }
    if (!_usage.start(timestamp)) {
        if (previous != _usage.generation || expired) [self renderUsage];
        return;
    }
    [self renderUsage];
    unsigned request = _usage.generation;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            UsageSample result = readLimits();
            dispatch_async(dispatch_get_main_queue(), ^{
                double wall = NSDate.date.timeIntervalSince1970;
                self->_usage.finish(request, result, wall);
                self->_history.reading(request, result.week, wall, now());
                [self renderUsage];
            });
        }
    });
}

- (void)openHistory:(id)sender {
    if (!_historyWindow) _historyWindow = [HistoryWindow new];
    [_historyWindow update:_history];
    [NSApp activate];
    [_historyWindow showWindow:sender];
    [_historyWindow.window makeKeyAndOrderFront:nil];
}

- (void)refreshUsage:(id)sender {
    if (_usage.busy || _usage.suspended) return;
    _usage.due = 0;
    [self refresh];
}

- (void)updateDescription {
    NSString *description = [NSString stringWithFormat:@"%@ • %@", _voiceStatus, _status ?: @"Starting…"];
    description = [description stringByAppendingFormat:@" • %@",windowLabel(@"Weekly",_usage.sample.week)];
    if (_displayed == MicState::active && _usage.active && _usage.drop >= 0)
        description = [description stringByAppendingFormat:@" • Session usage across account: %d%%",_usage.drop];
    _voiceLine.title = _voiceStatus;
    _helperLine.title = _status ?: @"Starting…";
    _icon.button.toolTip = description;
    [_icon.button setAccessibilityLabel:description];
}

- (void)indicate:(MicState)state {
    if (_voiceStatus && _displayed == state) return;
    _displayed = state;
    NSColor *color;
    switch (state) {
        case MicState::active:
            _voiceStatus = @"Skydive is listening";
            color = [NSColor colorWithSRGBRed:0.08 green:1.0 blue:0.32 alpha:1];
            break;
        case MicState::idle:
            _voiceStatus = @"Skydive mic idle";
            color = [NSColor colorWithWhite:0.61 alpha:1];
            break;
        case MicState::unknown:
            _voiceStatus = @"Skydive mic unconfirmed";
            color = [NSColor colorWithSRGBRed:1.0 green:0.68 blue:0.05 alpha:1];
            break;
    }
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        CGFloat inset = state == MicState::idle ? 3 : 1;
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, inset, inset)];
        [color setFill];
        [dot fill];
        [[NSColor colorWithWhite:0 alpha:0.45] setStroke];
        dot.lineWidth = 1;
        [dot stroke];
        if (state == MicState::unknown) {
            [[NSColor colorWithWhite:0.18 alpha:1] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, 5, 5)] fill];
        }
        return YES;
    }];
    [image setTemplate:NO];
    _icon.button.image = image;
    [self renderUsage];
}

- (void)show:(NSString *)text listening:(BOOL)live {
    if ([_status isEqualToString:text]) return;
    _status = text;
    if (_diagnostics) [prefs() setObject:live ? @"Wake listener active" : text forKey:@"Status"];
    [self updateDescription];
}

- (void)idle:(NSString *)message {
    [self stop];
    [self show:message listening:NO];
}

- (void)monitorSilence {
    AVCaptureDevice *device = selectedMic(lidClosed());
    if (!device) return [self idle:@"Auto-stop unavailable • Check microphone"];
    if (_listener && (!_listener.monitoringSpeech || ![_listener.device.uniqueID isEqual:device.uniqueID]))
        [self stop];
    if (!_listener) {
        if (now() < _retrySpeechAt) return [self show:@"Speech monitor unavailable • Retrying…" listening:NO];
        _started = now();
        Listener *monitor = [[Listener alloc] initForSpeechWithDevice:device];
        _listener = monitor;
        dispatch_async(_sessions, ^{ [monitor start]; });
    }
    Listener *source = _listener;
    double quiet = source.quietSeconds;
    if (source.error || (quiet < 0 && now() - _started > 8)) {
        _retrySpeechAt = now() + 5;
        return [self idle:@"Speech monitor unavailable • Retrying…"];
    }
    if (quiet < 0) return [self show:@"Starting speech monitor…" listening:NO];
    int remaining = (int)ceil(SpeechClock::timeout - quiet);
    if (remaining > 0) {
        return [self show:[NSString stringWithFormat:@"Wake word paused • Stop listening in %d:%02d",
                           remaining / 60, remaining % 60] listening:NO];
    }
    BOOL submitted = [_voice stopListeningWhile:^BOOL{
        return self->_listener == source && !self->_asleep && !self->_locked && !self->_inactive &&
            [prefs() boolForKey:@"AutoStopVoice"] && ![prefs() boolForKey:@"Paused"] &&
            unlockedConsole() && chatOpen() && AXIsProcessTrusted() &&
            [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized &&
            source.quietSeconds >= SpeechClock::timeout;
    }];
    if (submitted) {
        _stopSent = now();
        [self idle:@"Checking that voice stopped…"];
    } else {
        [self show:@"No Stop Voice control • Check Skydive" listening:NO];
    }
}

- (void)refresh {
    if (_locked || _asleep || _inactive || !unlockedConsole()) {
        [self indicate:MicState::unknown];
        [self pollUsage:YES];
        return [self idle:@"Waiting for unlock"];
    }
    // Pausing the local wake word does not mute Skydive. Keep the
    // read-only indicator independent of permission to start capture.
    bool paused = [prefs() boolForKey:@"Paused"];
    if (paused) [self stop];
    MicState state = [_voice readState];
    if (_stopSent && _voice.voiceStopped) _stopSent = 0;
    // Do not display gray or re-arm wake detection on a mere Unmute label.
    [self indicate:(_stopSent && _voice.indicator == MicState::idle) ? MicState::unknown : _voice.indicator];
    [self pollUsage:NO];
    if (paused) return [self show:@"Helper paused" listening:NO];
    if (!chatOpen()) return [self idle:@"Waiting for ChatGPT"];
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (mic != AVAuthorizationStatusAuthorized) {
        [self idle:@"Allow Microphone access"];
        if (mic == AVAuthorizationStatusNotDetermined && !_askedMic) {
            _askedMic = YES;
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL){
                dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
            }];
        }
        return;
    }
    if (!AXIsProcessTrusted()) {
        [self idle:@"Allow Accessibility access"];
        if (!_askedAccessibility) {
            _askedAccessibility = YES;
            askForAccessibility();
        }
        return;
    }
    if (_stopSent) {
        return [self idle:now() - _stopSent < 5 ? @"Checking that voice stopped…" :
            @"Stop Listening unconfirmed • Check Skydive"];
    }
    if (_voice.pending) return [self show:@"Checking Skydive voice…" listening:NO];
    if (_diagnostics && ![_voice.diagnostic isEqualToString:[prefs() stringForKey:@"VoiceCheck"]])
        [prefs() setObject:_voice.diagnostic forKey:@"VoiceCheck"];
    switch (state) {
        case MicState::active:
            if ([prefs() boolForKey:@"AutoStopVoice"]) return [self monitorSilence];
            return [self idle:@"Wake word paused"];
        case MicState::unknown: return [self idle:@"Checking Skydive microphone…"];
        case MicState::idle: break;
    }
    if (_listener.monitoringSpeech) [self stop];
    bool closed = lidClosed();
    AVCaptureDevice *device = selectedMic(closed);
    if (!device) return [self idle:closed ? @"Open lid or choose an external mic" : @"Choose an available microphone"];
    if (_listener && ![_listener.device.uniqueID isEqualToString:device.uniqueID]) [self stop];
    if (_listener && now() - MAX(_started, _listener.lastBuffer) > 8)
        return [self idle:_listener.error ?: @"No audio • Retrying…"];
    if (!_listener) {
        __weak App *weakSelf = self;
        _started = now();
        Listener *listener = [[Listener alloc] initWithDevice:device wake:^(Listener *source, double timestamp, WakeMetrics metrics){
            [weakSelf trigger:source detectedAt:timestamp metrics:metrics];
        }];
        _listener = listener;
        dispatch_async(_sessions, ^{ [listener start]; });
    }
    if (_listener.error) return [self show:_listener.error listening:NO];
    if (_listener.lastBuffer == 0) return [self show:@"Starting microphone…" listening:NO];
    if (_testOnce) {
        _testOnce = NO;
        if (now() < _testDeadline) [self test:nil];
    }
    [self show:[NSString stringWithFormat:@"Wake word ready • “%@” • %@", [prefs() stringForKey:@"WakeWord"], device.localizedName]
        listening:YES];
}

- (void)trigger:(Listener *)source detectedAt:(double)timestamp metrics:(WakeMetrics)metrics {
    if (!source || source.monitoringSpeech || source != _listener || _asleep || _locked || _inactive || [prefs() boolForKey:@"Paused"]) return;
    bool test = metrics.decision == WakeDecision::none;
    WakeEvent event;
    event.detected = NSDate.date.timeIntervalSince1970 - (now() - timestamp);
    event.metrics = metrics;
    event.source = test ? @"Test button" : @"Wake word";
    event.phrase = test ? nil : [prefs() stringForKey:@"WakeWord"];
    event.mic = source.device.localizedName;
    event.sensitivity = test ? nil : [prefs() stringForKey:@"Sensitivity"];
    switch (metrics.decision) {
        case WakeDecision::ongoing: event.outcome = @"Blocked · no trailing pause"; break;
        case WakeDecision::noBreak: event.outcome = @"Blocked · continuous speech"; break;
        case WakeDecision::sibilant: event.outcome = @"Blocked · possible plural"; break;
        case WakeDecision::missing: event.outcome = @"Blocked · unclear audio"; break;
        default: break;
    }
    const Activation activation{timestamp};
    if (!event.outcome && (_voice.pending || (_lastTrigger && now() - _lastTrigger < 2.0)))
        event.outcome = @"Ignored · repeat";
    if (!event.outcome && !activation.eligible(now(), source.lastBuffer, source == _listener,
                             !unlockedConsole(), !source.error && source.device.connected,
                             AXIsProcessTrusted(), chatOpen(), [_voice readState]))
        event.outcome = @"Ignored · unavailable";
    if (event.outcome) {
        _history.recordEvent(event);
        if (_historyWindow.window.visible) [_historyWindow update:_history];
        return;
    }
    event.outcome = @"Checking voice";
    _activeEvent = _history.recordEvent(event);
    _lastTrigger = now();
    [self indicate:MicState::unknown];
    __weak App *weakSelf = self;
    [_voice beginWhile:^BOOL{
        App *app = weakSelf;
        return app && source == app->_listener && !app->_locked && !app->_asleep &&
               !app->_inactive && ![prefs() boolForKey:@"Paused"] && unlockedConsole() &&
               !source.error && source.device.connected && now()-source.lastBuffer < 1 &&
               [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized &&
               AXIsProcessTrusted() && chatOpen();
    } submitted:^{
        App *app = weakSelf;
        if (app) app->_history.submitted(app->_activeEvent, now());
    } completion:^{
        App *app = weakSelf;
        if (!app) return;
        NSString *result = app->_voice.result;
        app->_history.outcome(app->_activeEvent, result, ![result isEqual:@"Voice is on"]);
        app->_activeEvent = 0;
        if (app->_diagnostics) [prefs() setObject:app->_voice.result forKey:@"VoiceResult"];
        [app refresh];
    }];
}

- (void)selectOption:(NSMenuItem *)item {
    if ([[prefs() stringForKey:item.representedObject] isEqualToString:item.title]) return;
    [prefs() setObject:item.title forKey:item.representedObject];
    [self stop];
    [self refresh];
}

- (void)addOption:(NSString *)name key:(NSString *)key to:(NSMenu *)menu {
    NSMenuItem *item = [self item:name inMenu:menu action:@selector(selectOption:)];
    item.representedObject = key;
    if ([[prefs() stringForKey:key] isEqualToString:name]) item.state = NSControlStateValueOn;
}

- (NSMenuItem *)item:(NSString *)title inMenu:(NSMenu *)menu action:(SEL)action {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = action ? self : nil;
    return item;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    _voiceLine = [self item:_voiceStatus inMenu:menu action:NULL];
    _helperLine = [self item:_status ?: @"Starting…" inMenu:menu action:NULL];
    if (_voice.result) [self item:[@"Last wake • " stringByAppendingString:_voice.result] inMenu:menu action:NULL];
    [menu addItem:NSMenuItem.separatorItem];
    _weekLine = [self item:@"" inMenu:menu action:NULL];
    _shortLine = [self item:@"" inMenu:menu action:NULL];
    _sessionLine = [self item:@"" inMenu:menu action:NULL];
    _lastLine = [self item:@"" inMenu:menu action:NULL];
    _historyLine = [self item:@"Usage History…" inMenu:menu action:@selector(openHistory:)];
    _updatedLine = [self item:@"" inMenu:menu action:NULL];
    _refreshLine = [self item:@"" inMenu:menu action:@selector(refreshUsage:)];
    [self renderUsage];
    [menu addItem:NSMenuItem.separatorItem];
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized)
        [self item:@"Allow Microphone…" inMenu:menu action:@selector(privacy:)].representedObject = @"Microphone";
    if (!AXIsProcessTrusted())
        [self item:@"Allow Accessibility…" inMenu:menu action:@selector(privacy:)].representedObject = @"Accessibility";
    [self item:[prefs() boolForKey:@"Paused"] ? @"Resume Listening" : @"Pause Listening"
         inMenu:menu action:@selector(pause:)];
    NSMenuItem *stopVoice = [self item:@"Stop listening after 5 min without speech"
                            inMenu:menu action:@selector(toggleAutoStopVoice:)];
    stopVoice.state = [prefs() boolForKey:@"AutoStopVoice"] ? NSControlStateValueOn : NSControlStateValueOff;
    stopVoice.toolTip = @"Uses the helper microphone locally during voice sessions. Pause Listening also pauses auto-stop.";
    NSMenu *phrases = [NSMenu new];
    [self item:@"Wake Word" inMenu:menu action:NULL].submenu = phrases;
    for (auto word : words) [self addOption:@(word.name) key:@"WakeWord" to:phrases];
    if ([[prefs() stringForKey:@"WakeWord"] isEqual:@"Computer"]) {
        NSMenuItem *isolate = [self item:@"Require a pause around “Computer”"
                                 inMenu:menu action:@selector(toggleIsolation:)];
        isolate.state = [prefs() boolForKey:@"IsolateComputer"] ? NSControlStateValueOn : NSControlStateValueOff;
        isolate.toolTip = @"Reduces starts during conversation. Say Computer on its own, then wait for green.";
    }
    NSMenu *sensitivity = [NSMenu new];
    [self item:@"Sensitivity" inMenu:menu action:NULL].submenu = sensitivity;
    for (auto level : levels) [self addOption:@(level.name) key:@"Sensitivity" to:sensitivity];
    NSMenu *inputs = [NSMenu new];
    [self item:@"Microphone" inMenu:menu action:NULL].submenu = inputs;
    NSString *choice = [prefs() stringForKey:@"Input"];
    [self item:@"Automatic" inMenu:inputs action:@selector(selectInput:)].state = choice ? NSControlStateValueOff : NSControlStateValueOn;
    [inputs addItem:NSMenuItem.separatorItem];
    for (AVCaptureDevice *device in microphones()) {
        NSMenuItem *option = [self item:device.localizedName inMenu:inputs action:@selector(selectInput:)];
        option.representedObject = device.uniqueID;
        if ([choice isEqualToString:device.uniqueID]) option.state = NSControlStateValueOn;
    }
    if (!_listener.monitoringSpeech && _listener.lastBuffer && !_listener.error && !_voice.pending) [self item:@"Test Start Voice" inMenu:menu action:@selector(test:)];
    [menu addItem:NSMenuItem.separatorItem];
    SMAppServiceStatus login = SMAppService.mainAppService.status;
    NSMenuItem *toggle = [self item:login == SMAppServiceStatusRequiresApproval ? @"Approve Open at Login…" : @"Open at Login"
        inMenu:menu action:@selector(login:)];
    toggle.state = login == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [self item:@"Quit Hey Skydive" inMenu:menu action:@selector(quit:)].keyEquivalent = @"q";
}

- (void)privacy:(NSMenuItem *)item {
    if ([item.representedObject isEqual:@"Accessibility"]) askForAccessibility();
    NSString *url = [@"x-apple.systempreferences:com.apple.preference.security?Privacy_" stringByAppendingString:item.representedObject];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
}

- (void)toggleAutoStopVoice:(id)sender {
    [prefs() setBool:![prefs() boolForKey:@"AutoStopVoice"] forKey:@"AutoStopVoice"];
    _stopSent = _retrySpeechAt = 0;
    [self refresh];
}

- (void)pause:(id)sender {
    [prefs() setBool:![prefs() boolForKey:@"Paused"] forKey:@"Paused"];
    [self refresh];
}

- (void)toggleIsolation:(id)sender {
    [prefs() setBool:![prefs() boolForKey:@"IsolateComputer"] forKey:@"IsolateComputer"];
    if (!_listener.monitoringSpeech) [self stop];
    [self refresh];
}

- (void)selectInput:(NSMenuItem *)sender {
    [prefs() setObject:sender.representedObject forKey:@"Input"];
    [self refresh];
}

- (void)test:(id)sender {
    Listener *source = _listener;
    double timestamp = now();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self trigger:source detectedAt:timestamp metrics:WakeMetrics{}];
    });
}

- (void)login:(id)sender {
    SMAppService *service = SMAppService.mainAppService;
    NSError *error = nil;
    if (service.status == SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    if (service.status == SMAppServiceStatusEnabled) [service unregisterAndReturnError:&error];
    else [service registerAndReturnError:&error];
    if (error) [NSApp presentError:error];
}

- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    double wall = NSDate.date.timeIntervalSince1970;
    _usage.transition(MicState::unknown, true, wall);
    _history.observe(_usage, MicState::unknown, wall, now());
    [self stop];
    for (NSString *key in @[@"Status", @"VoiceCheck", @"VoiceResult"]) [prefs() removeObjectForKey:key];
}
@end

int main() {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        NS_VALID_UNTIL_END_OF_SCOPE App *delegate = [App new];
        app.delegate = delegate;
        [app run];
    }
}
