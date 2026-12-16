#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -f "$work/tb710fu-power-mode"; rmdir "$work"' EXIT
label=com.tb710fu.power-mode
plist=/Library/LaunchDaemons/$label.plist
clang -Wall -Wextra -Werror -O2 -fblocks -framework IOKit -framework CoreFoundation \
    power-mode.c -o "$work/tb710fu-power-mode"
codesign -s - -f "$work/tb710fu-power-mode"
plutil -lint "$label.plist"
sudo mkdir -p /usr/local/bin
sudo install -o root -g wheel -m 755 "$work/tb710fu-power-mode" /usr/local/bin/
sudo install -o root -g wheel -m 644 "$label.plist" "$plist"
if sysctl -n kern.tb710fu_power_mode >/dev/null 2>&1; then
    sudo launchctl bootout "system/$label" 2>/dev/null || true
    sudo launchctl bootstrap system "$plist"
else
    echo "Staged for next boot. Running kernel has no TB710FU energy mode control."
fi
