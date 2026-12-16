// SPDX-License-Identifier: BSD-2-Clause-Patent
// Read the global NativeMetal status page. These are software fence transitions.
// Layout from NativeMetal rust/backend-xnu-adreno/src/abi.rs, status_page v1.
#include <IOKit/IOKitLib.h>
#include <mach/mach_time.h>
#include "NativeAdrenoABI.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

enum { kOpenAG = 0x4147 };
using Status = NativeAdrenoSharedStatus;
static_assert(sizeof(Status) == 64, "STAT v1 layout");

static int read_status(const Status *p, Status *out) {
    uint32_t seq = __atomic_load_n(&p->seq, __ATOMIC_ACQUIRE);
    if (seq & 1) return 0;
    out->seq = seq;
    out->flags = __atomic_load_n(&p->flags, __ATOMIC_RELAXED);
    out->submitted = __atomic_load_n(&p->submitted, __ATOMIC_RELAXED);
    out->global_retired = __atomic_load_n(&p->global_retired, __ATOMIC_RELAXED);
    out->ring_retired[0] = __atomic_load_n(&p->ring_retired[0], __ATOMIC_RELAXED);
    out->fault_epoch = __atomic_load_n(&p->fault_epoch, __ATOMIC_RELAXED);
    out->suspends = __atomic_load_n(&p->suspends, __ATOMIC_RELAXED);
    out->recovery_epoch = __atomic_load_n(&p->recovery_epoch, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    return seq == __atomic_load_n(&p->seq, __ATOMIC_RELAXED);
}

static int sample(const Status *p, unsigned seconds) {
    if (p->magic != NativeAdrenoStatusPageMagic || p->version != NativeAdrenoStatusPageVer) return 4;
    const uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    const uint64_t wall = clock_gettime_nsec_np(CLOCK_REALTIME);
    const uint64_t end = start + seconds * 1000000000ULL;
    uint64_t last = start;
    Status prev{};
    unsigned reads = 0, skipped = 0, inconsistent = 0;
    puts("wall_us,previous_us,now_us,submitted,retired,flags,faults,suspends,recovery,ring0");
    while (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) < end) {
        Status cur{};
        if (read_status(p, &cur)) {
            const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            if (!reads || cur.submitted != prev.submitted || cur.global_retired != prev.global_retired ||
                cur.ring_retired[0] != prev.ring_retired[0] || cur.flags != prev.flags || cur.fault_epoch != prev.fault_epoch ||
                cur.recovery_epoch != prev.recovery_epoch || cur.suspends != prev.suspends) {
                printf("%llu,%llu,%llu,%u,%u,%u,%u,%u,%u,%u\n",
                       (wall + now - start) / 1000, (last - start) / 1000, (now - start) / 1000,
                       cur.submitted, cur.global_retired, cur.flags, cur.fault_epoch, cur.suspends, cur.recovery_epoch, cur.ring_retired[0]);
            }
            if (cur.flags & NativeAdrenoStatusPoisoned) return 5;
            if (!(cur.flags & NativeAdrenoStatusPreemption) &&
                (cur.global_retired != cur.ring_retired[0] ||
                 (int32_t)(cur.submitted - cur.global_retired) < 0))
                ++inconsistent;
            last = now;
            prev = cur;
            ++reads;
        } else ++skipped;
        usleep(400);
    }
    fprintf(stderr, "reads=%u retries=%u seq=%u final=%u:%u\n", reads, skipped, prev.seq, prev.submitted, prev.global_retired);
    if (inconsistent) {
        fprintf(stderr, "inconsistent single-ring samples=%u\n", inconsistent);
        return 7;
    }
    return reads ? 0 : 6;
}

int main(int argc, char **argv) {
    char *stop = NULL;
    long seconds = argc == 2 ? strtol(argv[1], &stop, 10) : 0;
    if (!stop || seconds < 1 || seconds > 360 || *stop) return 64;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"));
    if (!service) return 1;
    io_connect_t client = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), kOpenAG, &client);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) { fprintf(stderr, "open %x\n", kr); return 2; }
    mach_vm_address_t addr = 0;
    mach_vm_size_t size = 0;
    kr = IOConnectMapMemory64(client, NativeAdrenoStatusPageType, mach_task_self(), &addr, &size, kIOMapAnywhere | kIOMapReadOnly);
    int result = 3;
    if (kr == KERN_SUCCESS) {
        if (addr && size >= sizeof(Status)) result = sample((const Status *)addr, (unsigned)seconds);
        IOConnectUnmapMemory64(client, NativeAdrenoStatusPageType, mach_task_self(), addr);
    } else fprintf(stderr, "map %x\n", kr);
    IOServiceClose(client);
    return result;
}
