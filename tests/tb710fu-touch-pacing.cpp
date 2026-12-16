// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "../package/Tb710fuInput/Tb710fuTouchPacing.h"
#include <cassert>
#include <cstdio>

int main() {
    const unsigned rates[] = {60,120,144};
    for (unsigned hz : rates) {
        TbTouchPacing p = {};
        const uint64_t step = 1000000000ull / hz;
        unsigned count = 0;
        for (uint64_t t = 1; t <= 10000000001ull; t += 2000000) {
            if (!p.due(t, step)) continue;
            if (p.last) assert(t - p.last >= step / 2);
            p.sent(t, step, false);
            ++count;
        }
        assert(count >= 10*hz && count <= 10*hz+1);
        printf("%u Hz, 10 s, %u paced samples\n", hz, count);
        uint64_t now = p.last + 5*step;
        assert(p.due(now, step));
        p.sent(now, step, false);
        assert(!p.due(now+step-1, step));
        assert(p.due(now+step, step));
        p.sent(now+1, step, true);
        assert(!p.due(now+step, step));
        assert(p.due(now+2, step+1));
        assert(p.due(now-1, step));
    }
}
