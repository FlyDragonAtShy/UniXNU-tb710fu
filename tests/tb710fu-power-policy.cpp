// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "../package/Tb710fuPowerPolicy.h"
#include <cassert>

int main() {
    using namespace TbPower;
    assert(!valid(-1) && valid(0) && valid(1) && valid(2) && !valid(3));
    const auto &low = policies[Saver], &normal = policies[Balanced], &high = policies[Performance];
    for (unsigned i = 0; i < 4; ++i) {
        assert(low.cpuFloorKHz[i] <= saverCapKHz[i]);
        assert(low.cpuFloorKHz[i] < normal.cpuFloorKHz[i]);
        assert(normal.cpuFloorKHz[i] <= high.cpuFloorKHz[i]);
    }
    assert(low.interactionMs < normal.interactionMs && normal.interactionMs < high.interactionMs);
    assert(low.idleGpuMs > normal.idleGpuMs && normal.idleGpuMs > high.idleGpuMs);
    assert(low.gpuFloor < normal.gpuFloor && normal.gpuFloor < high.gpuFloor);
    assert(low.l3FloorKHz < normal.l3FloorKHz && normal.l3FloorKHz < high.l3FloorKHz);
    SustainedLoad load = {};
    uint64_t busy[4] = {1000, 0, 0, 0};
    for (unsigned i = 0; i < 36; ++i) {
        busy[1 + i % 3] = 1000;
        assert(!load.update(busy));
        busy[1 + i % 3] = 0;
    }
    busy[2] = 800;
    for (unsigned i = 1; i <= 12; ++i) assert(load.update(busy) == (i >= 6));
    busy[2] = 799;
    assert(!load.update(busy));
}
