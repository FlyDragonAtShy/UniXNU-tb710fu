#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Run on an arm64 Mac with the board's generated submit source and pinned kits.
set -euo pipefail
if (( $# != 3 )); then
    echo "Usage: $0 ADRENO740_DIR UNIXNU_KITS_DIR GENERATED_NATIVE_ADRENO_SUBMIT_CPP" >&2
    exit 64
fi
here=$(cd "$(dirname "$0")" && pwd)
driver=$(cd "$1" && pwd)
kits=$(cd "$2" && pwd)
source_dir=$(cd "$(dirname "$3")" && pwd)
source_file="$source_dir/$(basename "$3")"
test "$(git -C "$driver" rev-parse HEAD)" = fabdf173f4de125f4e5d09c961539658694e95f6
test -f "$source_file"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir -p tests IOKit kern
cp "$driver/tests/test_submit.cpp" tests/
patch -p1 -F 0 < "$here/tb710fu-single-ring-status.patch"
for h in IOKit/{IOTypes,IOReturn,IOBufferMemoryDescriptor,IOLib}.h kern/task.h; do
    printf '#include "XnuMemoryFixture.h"\n' > "$h"
done
clang -std=c11 -O1 -c "$kits"/ArmSmmu4K/ArmSmmu4K{Context,Program,Live,Streams,Mmio}.c \
    "$kits/AdrenoPM4/AdrenoPM4.c"
clang++ -std=c++20 -O1 -I. -I"$driver/tests" -I"$driver" \
    -I"$kits/ArmSmmu4K" -I"$kits/AdrenoPM4" -c \
    "$driver"/NativeAdreno{Memory,SmmuMemory,Vm,Ring,Preempt,Pool,Timer}.cpp \
    "$driver/tests/HostKernelHooks.cpp" tests/test_submit.cpp "$source_file"
clang++ -Wl,-dead_strip -o test_submit ./*.o
./test_submit
