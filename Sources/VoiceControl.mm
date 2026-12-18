#import "VoiceControl.h"
#import <ApplicationServices/ApplicationServices.h>

static NSString *const bundleID = @"com.openai.sky.dive";
static double uptime() { return NSProcessInfo.processInfo.systemUptime; }

static NSRunningApplication *skydive() {
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID])
        if (!app.terminated && app.finishedLaunching) return app;
    return nil;
}

static id attribute(id element, CFStringRef name) {
    if (!element) return nil;
    CFTypeRef value = nullptr;
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, name, &value);
    return CFBridgingRelease(value);
}

static NSArray *children(id element) {
    id list = attribute(element, kAXChildrenAttribute);
    return [list isKindOfClass:NSArray.class] ? list : @[];
}

static NSString *controlLabel(id element) {
    for (NSString *key in @[@"AXTitle", @"AXDescription"]) {
        id text = attribute(element, (__bridge CFStringRef)key);
        if ([text isKindOfClass:NSString.class] && [text length]) return text;
    }
    return nil;
}

static VoiceAction classify(id element) {
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXHelp"]) {
        id label = attribute(element, (__bridge CFStringRef)key);
        if (![label isKindOfClass:NSString.class]) continue;
        VoiceAction action = voiceAction(label);
        if (action != VoiceAction::unavailable) return action;
    }
    return VoiceAction::unavailable;
}

// No screen capture or text field access. Inspect only the Session menu
// and, if needed, named buttons inside Skydive's own window hierarchy.
@interface VoiceTarget : NSObject
@property(nonatomic, strong) id element;
@property(nonatomic) VoiceAction action;
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL menu;
@property(nonatomic) BOOL visible;
@property(nonatomic) pid_t pid;
@end
@implementation VoiceTarget
@end

static void consider(VoiceTarget *target, id element, BOOL menu, bool stopOnly) {
    VoiceAction action = stopOnly ? voiceAction(controlLabel(element)) : classify(element);
    if (stopOnly && action != VoiceAction::stop) return;
    if (action == VoiceAction::unavailable) return;
    BOOL enabled = [attribute(element,kAXEnabledAttribute) boolValue];
    if (target.element && (!enabled || (target.enabled && target.action == VoiceAction::start))) return;
    target.element = element;
    target.action = action;
    target.enabled = enabled;
    target.menu = menu;
}

static VoiceTarget *findTarget(NSRunningApplication *app, bool stopOnly = false) {
    VoiceTarget *target = [VoiceTarget new];
    if (!app || !AXIsProcessTrusted()) return target;
    target.pid = app.processIdentifier;
    id root = CFBridgingRelease(AXUIElementCreateApplication(target.pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)root, .18);
    double until = uptime() + .35;
    for (id heading in children(attribute(root,kAXMenuBarAttribute))) {
        if (uptime() > until) break;
        if (![attribute(heading,kAXTitleAttribute) isEqual:@"Session"]) continue;
        for (id menu in children(heading))
            for (id item in children(menu)) consider(target,item,YES,stopOnly);
        break;
    }
    // The native Session menu is available even when the panel has no
    // accessible window. Use its explicit command before examining buttons.
    if (target.enabled) {
        target.visible = !app.hidden;
        return target;
    }
    NSArray *windows = attribute(root,kAXWindowsAttribute);
    NSMutableArray *pending = [NSMutableArray new];
    for (id window in windows) {
        if ([attribute(window,kAXMinimizedAttribute) boolValue]) continue;
        if (!app.hidden) target.visible = YES;
        [pending addObject:window];
    }
    for (NSUInteger i=0; i<pending.count && i<100 && uptime()<until; ++i) {
        id item = pending[i];
        NSString *role = attribute(item,kAXRoleAttribute);
        if ([role isEqual:@"AXButton"] || [role isEqual:@"AXCheckBox"]) {
            consider(target,item,NO,stopOnly);
        } else if ([role isEqual:@"AXWindow"] || [role isEqual:@"AXGroup"] ||
                   [role isEqual:@"AXToolbar"] || [role isEqual:@"AXSplitGroup"] ||
                   [role isEqual:@"AXScrollArea"] || [role isEqual:@"AXSheet"]) {
            [pending addObjectsFromArray:children(item)];
        }
        if (target.enabled && (stopOnly || target.action == VoiceAction::start)) break;
    }
    return target;
}

static NSString *describe(VoiceTarget *target) {
    NSString *action = target.action == VoiceAction::start ? @"start" :
                       target.action == VoiceAction::stop ? @"stop" :
                       target.action == VoiceAction::mute ? @"mute" : @"unknown";
    return [NSString stringWithFormat:@"%@ %@ %@ %@",target.visible?@"visible":@"hidden",
            target.menu?@"menu":@"control",action,target.enabled?@"enabled":@"disabled"];
}

@implementation VoiceControl {
    WakeRequest _request;
    double _deadline, _settleUntil;
    NSUInteger _generation;
    BOOL (^_valid)(void);
    void (^_completion)(void), (^_submitted)(void);
}

- (MicState)readState {
    NSRunningApplication *app = skydive();
    VoiceTarget *target = findTarget(app);
    _diagnostic = app ? describe(target) : @"Skydive unavailable";
    VoiceAction action = target.enabled ? target.action : VoiceAction::unavailable;
    MicState audio = skydiveMic();
    _voiceStopped = stopConfirmed(audio, app != nil,
        target.enabled && action == VoiceAction::start && explicitVoiceStart(controlLabel(target.element)));
    MicState state = effectiveMic(audio, action);
    _indicator = indicatorState(state, app != nil, action, _pending);
    return state;
}

// Never reveal a window, send a shortcut, or fall back to Mute or task Stop.
// A successful submission is not confirmation. The regular poll verifies it.
- (BOOL)stopListeningWhile:(BOOL (^)(void))valid {
    if (_pending || !valid()) return NO;
    VoiceTarget *target = findTarget(skydive(), true);
    if (!target.enabled || target.action != VoiceAction::stop) return NO;
    AXUIElementRef item = (__bridge AXUIElementRef)target.element;
    pid_t owner = 0;
    if (!item || AXUIElementGetPid(item,&owner) != kAXErrorSuccess ||
        owner != target.pid || skydive().processIdentifier != owner ||
        ![attribute(target.element,kAXEnabledAttribute) boolValue] ||
        voiceAction(controlLabel(target.element)) != VoiceAction::stop ||
        skydiveMic() == MicState::unknown || _pending || !valid()) return NO;
    // Only one press attempt. The observed microphone state determines success.
    AXUIElementPerformAction(item,kAXPressAction);
    return YES;
}

- (void)cancel {
    _generation++;
    _pending = NO;
    _valid = nil;
    _completion = nil;
    _submitted = nil;
}

- (void)finish:(NSString *)message {
    _result = message;
    void (^completion)(void) = _completion;
    [self cancel];
    if (completion) completion();
}

- (void)beginWhile:(BOOL (^)(void))valid submitted:(void (^)(void))submitted completion:(void (^)(void))completion {
    if (_pending) return;
    _generation++;
    _pending = YES;
    _request = {};
    _result = nil;
    _valid = [valid copy];
    _completion = [completion copy];
    _submitted = [submitted copy];
    _deadline = uptime()+4;
    _settleUntil = 0;
    [self advance];
}

- (void)advance {
    if (!_pending) return;
    if (!_valid()) return [self finish:@"Cancelled"];
    MicState mic = skydiveMic();
    if (mic == MicState::active) return [self finish:@"Voice is on"];
    NSRunningApplication *app = skydive();
    VoiceTarget *target = nil;
    if (uptime() >= _settleUntil)
        target = findTarget(app);
    if (!_pending) return;
    if (!_valid()) return [self finish:@"Cancelled"];
    WakeStep step = _request.next(skydiveMic(), target.enabled ? target.action : VoiceAction::unavailable,
                                  !target.visible || app.hidden, uptime() >= _deadline);
    switch (step) {
        case WakeStep::success: return [self finish:@"Voice is on"];
        case WakeStep::failed:
            if (_request.submitted) return [self finish:@"Voice activation unconfirmed"];
            return [self finish:@"No available Start Voice control"];
        case WakeStep::reveal: {
            NSURL *url = app.bundleURL ?: [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleID];
            if (!url || ![[NSBundle bundleWithURL:url].bundleIdentifier isEqual:bundleID])
                return [self finish:@"Open Skydive in ChatGPT once"];
            _request.revealed = true;
            _settleUntil = uptime()+.35;
            NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
            config.activates = YES;
            config.createsNewApplicationInstance = NO;
            [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config completionHandler:nil];
            break;
        }
        case WakeStep::start: {
            // A stale AX reference must never turn into a blind toggle.
            pid_t owner = 0;
            AXUIElementRef item = (__bridge AXUIElementRef)target.element;
            if (!item || AXUIElementGetPid(item,&owner) != kAXErrorSuccess ||
                owner != target.pid || skydive().processIdentifier != owner ||
                classify(target.element) != VoiceAction::start ||
                ![attribute(target.element,kAXEnabledAttribute) boolValue] ||
                !_valid() || uptime() >= _deadline || skydiveMic() != MicState::idle) break;
            _request.submitted = true;
            AXError error = AXUIElementPerformAction(item,kAXPressAction);
            if (error != kAXErrorSuccess && error != kAXErrorCannotComplete)
                return [self finish:@"Skydive declined Start Voice"];
            if (_submitted) _submitted();
            break;
        }
        case WakeStep::wait: break;
    }
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 140*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (generation == self->_generation) [self advance];
    });
}
@end
