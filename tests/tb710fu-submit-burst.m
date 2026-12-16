// SPDX-License-Identifier: BSD-2-Clause-Patent
// PL184 on-device GPU submission test. See docs/POWER_BATTERY.md.
// Output: trial, pattern, Unix start (s), then three (start offset, duration) pairs in ms.
// Trial -1 warms up the queue. Leave more than one governor hold between trials.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mach/mach_time.h>
#include <unistd.h>
#include <sys/time.h>
static double wall(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return t.tv_sec + t.tv_usec / 1e6;
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 2) return 1;
    char *endptr = NULL;
    long runs = strtol(argv[1], &endptr, 10);
    if (*endptr || runs < 3 || runs > 300 || runs % 3) return 1;
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> q = [device newCommandQueue];
    id<MTLBuffer> b = [device newBufferWithLength:1024 * 1024 options:MTLResourceStorageModeShared];
    if (!q || !b) return 2;
    fprintf(stderr, "GPU %s\n", device.name.UTF8String);
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    const double ms = 1000000.0 * tb.denom / tb.numer;
    for (int i = -1; i < runs; ++i) { @autoreleasepool {
        usleep(650000);
        const unsigned offsets[3][3] = {{0, 100, 112}, {0, 56, 112}, {0, 12, 112}};
        const int pattern = i < 0 ? 0 : i % 3;
        uint64_t t0 = mach_absolute_time();
        printf("%d %d %.6f",i,pattern,wall());
        for (int j = 0; j < 3; ++j) {
            mach_wait_until(t0 + (uint64_t)(offsets[pattern][j] * ms));
            uint64_t start = mach_absolute_time();
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            [blit fillBuffer:b range:NSMakeRange(0,b.length) value:(uint8_t)(3 * i + j)];
            [blit endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            uint64_t end = mach_absolute_time();
            if (cb.status != MTLCommandBufferStatusCompleted || ((uint8_t *)b.contents)[0] != (uint8_t)(3 * i + j)) return 3;
            printf(" %.3f %.3f", (start-t0) / ms, (end-start) / ms);
        }
        puts(""); fflush(stdout);
    }}
    return 0;
}}
