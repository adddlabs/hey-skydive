#import "Usage.h"
#import <Security/Security.h>
#include <algorithm>
#include <cmath>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>

static NSDictionary *dict(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static bool number(id value) {
    return [value isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() &&
        std::isfinite([value doubleValue]);
}

UsageSample parseLimits(NSDictionary *result) {
    UsageSample sample;
    NSDictionary *buckets = dict(result[@"rateLimitsByLimitId"]);
    NSDictionary *limits = dict(buckets[@"codex"]) ?: dict(result[@"rateLimits"]);
    id name = limits[@"limitId"];
    if (name && name != NSNull.null && ![name isEqual:@"codex"]) return sample;
    for (NSString *key in @[@"primary", @"secondary"]) {
        NSDictionary *w = dict(limits[key]);
        id used = w[@"usedPercent"], duration = w[@"windowDurationMins"], reset = w[@"resetsAt"];
        if (!number(used) || !number(duration)) continue;
        if (reset && reset != NSNull.null && (!number(reset) || [reset doubleValue] <= 0)) continue;
        int left = (int)std::round(std::clamp(100.0 - [used doubleValue], 0., 100.));
        UsageWindow window{left, number(reset) ? [reset doubleValue] : 0};
        if ([duration doubleValue] == 10080) sample.week = window;
        if ([duration doubleValue] == 300) sample.fiveHours = window;
    }
    return sample;
}

// One request at a time, off the UI thread. Keep credentials and HTTP in the
// signed-in ChatGPT CLI. Only send the fixed initialization and read methods.
static double uptime() { return NSProcessInfo.processInfo.systemUptime; }

static bool sendMessage(int fd, NSDictionary *message) {
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:message options:0 error:nil] mutableCopy];
    [line appendBytes:"\n" length:1];
    return write(fd, line.bytes, line.length) == (ssize_t)line.length;
}

static NSDictionary *reply(int fd, NSMutableData *buffer, NSNumber *expected, double deadline) {
    size_t total = 0;
    while (uptime() < deadline && total < 1024 * 1024) {
        const char *start = (const char *)buffer.bytes;
        const char *end = buffer.length ? (const char *)memchr(start, '\n', buffer.length) : nullptr;
        if (end) {
            NSUInteger n = end - start;
            NSData *line = [NSData dataWithBytes:start length:n];
            [buffer replaceBytesInRange:NSMakeRange(0, n + 1) withBytes:nullptr length:0];
            NSDictionary *msg = dict([NSJSONSerialization JSONObjectWithData:line options:0 error:nil]);
            if ([msg[@"id"] isEqual:expected]) return dict(msg[@"result"]);
            continue; // Notifications can arrive between responses.
        }
        struct pollfd fds = {fd, POLLIN, 0};
        int timeout = (int)((deadline - uptime()) * 1000);
        if (timeout <= 0 || poll(&fds, 1, timeout) <= 0) break;
        char bytes[8192];
        ssize_t n = read(fd, bytes, sizeof(bytes));
        if (n <= 0) break;
        total += n;
        [buffer appendBytes:bytes length:n];
    }
    return nil;
}

static UsageSample query(NSURL *executable, double timeout) {
    NSTask *process = [NSTask new];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    process.executableURL = executable;
    process.currentDirectoryURL = [NSURL fileURLWithPath:@"/"];
    process.arguments = @[@"app-server", @"--stdio"];
    process.standardInput = input;
    process.standardOutput = output;
    process.standardError = NSFileHandle.fileHandleWithNullDevice;
    int writer = input.fileHandleForWriting.fileDescriptor;
    int reader = output.fileHandleForReading.fileDescriptor;
    if (fcntl(writer, F_SETNOSIGPIPE, 1) < 0 || ![process launchAndReturnError:nil]) return {};
    UsageSample sample;
    double deadline = uptime() + timeout;
    NSMutableData *buffer = [NSMutableData data];
    NSDictionary *client = @{@"name":@"hey_skydive", @"version":@"1.5.1"};
    if (sendMessage(writer, @{@"id":@1, @"method":@"initialize", @"params":@{@"clientInfo":client}}) &&
        reply(reader, buffer, @1, deadline) &&
        sendMessage(writer, @{@"method":@"initialized"}) &&
        sendMessage(writer, @{@"id":@2, @"method":@"account/rateLimits/read"})) {
        sample = parseLimits(reply(reader, buffer, @2, deadline));
    }
    [input.fileHandleForWriting closeFile];
    [output.fileHandleForReading closeFile];
    for (int i = 0; i < 20 && process.running; ++i) usleep(25000);
    if (process.running) [process terminate];
    return sample;
}

// Use the bundled OpenAI executable only, never an arbitrary PATH entry.
static bool trustedCLI(NSURL *url) {
    SecStaticCodeRef code = nullptr;
    SecRequirementRef requirement = nullptr;
    CFStringRef rule = CFSTR("anchor apple generic and identifier \"codex\" and certificate leaf[subject.OU] = \"2DC432GLL2\"");
    bool trusted = SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code) == errSecSuccess &&
        SecRequirementCreateWithString(rule, kSecCSDefaultFlags, &requirement) == errSecSuccess &&
        SecStaticCodeCheckValidity(code, kSecCSDefaultFlags, requirement) == errSecSuccess;
    if (requirement) CFRelease(requirement);
    if (code) CFRelease(code);
    return trusted;
}

UsageSample readLimits() {
    NSString *path = @"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex";
    NSURL *cli = [NSURL fileURLWithPath:path];
    if (!trustedCLI(cli)) return {};
    return query(cli, 20);
}
