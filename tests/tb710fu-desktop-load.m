// SPDX-License-Identifier: BSD-2-Clause-Patent
// Standalone macOS desktop workload. See docs/POWER_BATTERY.md for measurement limits.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <stdatomic.h>
#include <pthread.h>
#include <unistd.h>

static NSWindow *window;
static NSRunningApplication *peer;
static CALayer *pages[8];
static double start, last, duration, intervals[60000], activation[48];
static int n, phase, active, switches, attempts;
static double requested;
static pid_t target;
static BOOL scrollOnly, halfRate;
static float targetHz;
// Record in delivery order. Sorting the phase destroys the position of a stall.
// Pair each gap with the preceding callback body, including its CA transaction.
static double previousEnd, scrollBody[60000];
static void reportScroll(void) {
    double elapsed = 0;
    int first = 0, stalls[2] = {0};
    double maxBody[2] = {0}, maxGap[2] = {0};
    for (int i = 0; i < n; ++i) {
        double gap = intervals[i];
        int region = elapsed < 2000 ? 0 : 1;
        if (!region) ++first;
        maxBody[region] = fmax(maxBody[region], scrollBody[i]);
        maxGap[region] = fmax(maxGap[region], gap);
        if (gap > 25 && ++stalls[region] <= 16) {
            printf("STALL start_ms=%.3f gap_ms=%.3f body_ms=%.3f outside_ms=%.3f\n",
                   elapsed, gap, scrollBody[i], gap - scrollBody[i]);
        }
        elapsed += gap;
    }
    for (int i = 0; i < 2; ++i)
        printf("SCROLL region=%s n=%d over25=%d max_gap_ms=%.3f max_body_ms=%.3f\n",
               i ? "steady" : "onset", i ? n-first : first, stalls[i], maxGap[i], maxBody[i]);
}
static atomic_bool running = true;
static void *compute(void *arg) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    uint64_t x = (uintptr_t)arg + 1;
    while (atomic_load_explicit(&running, memory_order_relaxed)) {
        for (int j = 0; j < 65536; j++) x = (x ^ (x >> 17)) * 0x9e3779b97f4a7c15ull;
        __asm__ volatile("" : "+r"(x));
    }
    return NULL;
}
static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static void report(double dt) {
    if (!n) exit(3);
    double wall = NSDate.date.timeIntervalSince1970;
    if (phase == 0) reportScroll();
    qsort(intervals, n, sizeof(double), compare);
    qsort(activation, switches, sizeof(double), compare);
    int late = 0, stalls = 0;
    for (int i = 0; i < n; i++) {
        late += intervals[i] > 1500.0 / targetHz;
        stalls += intervals[i] > 25;
    }
    printf("END phase=%d wall=%.3f sec=%.3f hz=%.2f n=%d p50=%.3f p95=%.3f p99=%.3f max=%.3f late=%d over25=%d switches=%d/%d activation_p50=%.2f activation_max=%.2f target_hz=%.2f\n",
           phase, wall, dt, n/dt, n, intervals[n/2], intervals[n*95/100],
           intervals[n*99/100], intervals[n-1], late, stalls, switches, attempts,
           switches ? activation[switches/2] : 0, switches ? activation[switches-1] : 0, targetHz);
}
@interface Runner : NSObject
@end
@implementation Runner
- (void)tick:(CADisplayLink *)link {
    double now = CACurrentMediaTime();
    if (!start) {
        start = last = now;
        printf("BEGIN phase=%d wall=%.3f\n", phase, NSDate.date.timeIntervalSince1970);
    } else if (n < 60000) {
        if (phase == 0) scrollBody[n] = (previousEnd-last)*1000;
        intervals[n++] = (now-last)*1000;
    }
    last = now;
    double dt = now - start;
    if (dt >= (phase == 2 ? duration : 12.0)) {
        report(dt);
        if (scrollOnly || ++phase > 2) {
            atomic_store(&running, false);
            [link invalidate];
            [NSApp terminate:nil];
            return;
        }
        start = 0; n = 0; switches = attempts = 0; target = 0;
        if (phase == 2) {
            if (halfRate) {
                targetHz /= 2;
                link.preferredFrameRateRange = CAFrameRateRangeMake(targetHz, targetHz, targetHz);
            }
            [NSApp activateIgnoringOtherApps:YES];
            [window makeKeyAndOrderFront:nil];
            active = 8;
            for (int i = 1; i < active; i++) pages[i].hidden = NO;
            for (uintptr_t i = 0; i < 3; i++) {
                pthread_t worker;
                if (pthread_create(&worker, NULL, compute, (void *)i)) exit(4);
                pthread_detach(worker);
            }
        }
        return;
    }
    if (phase == 1) {
        if (target && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == target) {
            activation[switches++] = (now-requested)*1000;
            target = 0;
        }
        if (attempts < 20 && dt >= 0.25 + attempts*0.56) {
            NSRunningApplication *app = (attempts % 2) ? NSRunningApplication.currentApplication : peer;
            target = app.processIdentifier;
            requested = now;
            [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            attempts++;
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i = 0; i < active; i++) {
        CGFloat width = window.contentView.bounds.size.width;
        pages[i].position = CGPointMake(-width*(1 + .99*sin(dt*3.4+i*.57)), 0);
    }
    [CATransaction commit];
    if (phase == 0) previousEnd = CACurrentMediaTime();
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        scrollOnly = argc == 4 && !strcmp(argv[3], "--scroll-only");
        halfRate = argc == 4 && !strcmp(argv[3], "--half-rate");
        if (argc != 3 && !scrollOnly && !halfRate) return 64;
        setbuf(stdout, NULL);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        BOOL helper = !strcmp(argv[1], "peer");
        duration = atof(argv[2]);
        if (duration < 5 || duration > 300) return 64;
        NSScreen *screen = NSScreen.mainScreen;
        NSRect frame = NSInsetRect(screen.visibleFrame, 38, 35);
        if (helper) frame = NSInsetRect(frame, 80, 55);
        window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:NO];
        window.title = helper ? @"TB710FU • B" : @"TB710FU • A";
        window.contentView.wantsLayer = YES;
        CALayer *root = window.contentView.layer;
        root.masksToBounds = YES;
        root.backgroundColor = (helper ? NSColor.systemTealColor : NSColor.darkGrayColor).CGColor;
        CGFloat w = root.bounds.size.width, h = root.bounds.size.height;
        printf("screen=%.0fx%.0f scale=%.1f max=%ld\n", w,h,screen.backingScaleFactor,(long)screen.maximumFramesPerSecond);
        if (!helper) {
            peer = [NSRunningApplication runningApplicationWithProcessIdentifier:atoi(argv[1])];
            if (!peer) return 2;
            active = 1;
            for (int i = 0; i < 8; i++) {
                CALayer *strip = [CALayer layer];
                strip.anchorPoint = CGPointZero;
                strip.bounds = CGRectMake(0,0,3*w,h);
                strip.hidden = i > 0;
                for (int k = 0; k < 72; k++) {
                    CALayer *card = [CALayer layer];
                    card.frame = CGRectInset(CGRectMake(k%12*w/4,k/12*h/6,w/4,h/6),5,5);
                    card.cornerRadius = 18;
                    card.backgroundColor = [NSColor colorWithHue:fmod(k*.047+i*.27,1)
                                                      saturation:.52 brightness:.84 alpha:i ? .20 : 1].CGColor;
                    [strip addSublayer:card];
                }
                pages[i] = strip;
                [root addSublayer:strip];
            }
        }
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        if (!helper) {
            Runner *runner = [Runner new];
            CADisplayLink *link = [screen displayLinkWithTarget:runner selector:@selector(tick:)];
            targetHz = screen.maximumFramesPerSecond;
            if (targetHz <= 0) return 64;
            link.preferredFrameRateRange = CAFrameRateRangeMake(targetHz, targetHz, targetHz);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            });
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((duration + 50)*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ exit(5); });
        [NSApp run];
    }
    return 0;
}
