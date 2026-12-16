// SPDX-License-Identifier: BSD-2-Clause-Patent
// powerd owns the per-source preferences. Only a privileged service may
// translate the active one to the board governor. No writable request files.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOReturn.h>
#include <IOKit/ps/IOPowerSources.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <notify.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

extern IOReturn IOPMCopyPMSetting(CFStringRef, CFStringRef, CFTypeRef *)
    __attribute__((weak_import));
static const char oid[] = "kern.tb710fu_power_mode";

static int activeMode(void) {
    if (!IOPMCopyPMSetting) return -1;
    CFTypeRef value = NULL;
    IOReturn rc = IOPMCopyPMSetting(CFSTR("LowPowerMode"), NULL, &value);
    if (rc == kIOReturnNotFound) return 0; // untouched preference is automatic
    if (rc != kIOReturnSuccess || !value) return -1;
    int mode = -1;
    bool ok = CFGetTypeID(value) == CFNumberGetTypeID() &&
              CFNumberGetValue(value, kCFNumberIntType, &mode);
    CFRelease(value);
    return ok && mode >= 0 && mode <= 2 ? mode : -1;
}

static int syncMode(bool statusOnly) {
    int current = -1;
    size_t size = sizeof(current);
    int mode = activeMode();
    if (sysctlbyname(oid, &current, &size, NULL, 0) || size != sizeof(current)) {
        perror(oid);
        return 1;
    }
    if (statusOnly) printf("macOS=%d governor=%d\n", mode, current);
    if (mode < 0) {
        fprintf(stderr, "Cannot read active macOS energy mode\n");
        return 1;
    }
    if (current == mode) return 0;
    if (statusOnly) return 2;
    if (sysctlbyname(oid, NULL, NULL, &mode, sizeof(mode))) {
        perror(oid);
        return 1;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--status")) return syncMode(true);
    if (argc != 1) return 64;
    // Older fallback kernels have no governor interface. Stay dormant until
    // the next boot instead of asking launchd to retry on them.
    size_t size = 0;
    if (sysctlbyname(oid, NULL, &size, NULL, 0) && errno == ENOENT) return 0;
    const char *events[] = {
        "com.apple.system.powermanagement.prefschange",
        kIOPSNotifyPowerSource, kIOPSNotifyAttach,
        "com.apple.system.lowpowermode", "com.apple.system.highpowermode",
    };
    for (unsigned i = 0; i < sizeof(events) / sizeof(*events); ++i) {
        int token;
        if (notify_register_dispatch(events[i], &token, dispatch_get_main_queue(),
                                     ^(int unused) {
            (void)unused;
            if (syncMode(false)) exit(1); // launchd retries after transient errors
        }) != NOTIFY_STATUS_OK) return 1;
    }
    if (syncMode(false)) return 1;
    dispatch_main();
}
