#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Exercise the current mode only. Launch two private processes in the active GUI session.
set -euo pipefail
cd "$(dirname "$0")"
seconds=${1:-75}
if (( $# == 1 )) && [[ "$seconds" == --scroll-only ]]; then
    seconds=5
    set -- "$seconds" --scroll-only
elif (( $# > 2 )) || { (( $# == 2 )) && [[ "$2" != --half-rate ]]; } ||
     [[ ! "$seconds" =~ ^[1-9][0-9]{0,2}$ ]] || (( seconds < 5 || seconds > 300 )); then
    echo "Usage: bash $0 [5..300 [--half-rate] | --scroll-only]" >&2
    exit 64
elif (( $# < 2 )); then
    set -- "$seconds"
fi
work=$(mktemp -d)
peer=
cleanup() {
    if [[ -n "$peer" ]]; then
        kill "$peer" 2>/dev/null || true
        wait "$peer" 2>/dev/null || true
    fi
    rm -f "$work/desktop" "$work/companion"
    rmdir "$work"
}
trap cleanup EXIT
clang -Wall -Wextra -Werror -Wno-deprecated-declarations -fobjc-arc -O2 \
    -framework AppKit -framework QuartzCore tb710fu-desktop-load.m -o "$work/desktop"
cp "$work/desktop" "$work/companion"
pmset -g batt
/usr/local/bin/tb710fu-power-mode --status
"$work/companion" peer "$seconds" &
peer=$!
sleep 1.5
kill -0 "$peer"
caffeinate -di "$work/desktop" "$peer" "$@"
