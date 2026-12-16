// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "../package/Tb710fuPowerPolicy.h"
#include <cassert>
#include <cstdio>
#include <deque>
#include <random>

int main() {
    constexpr uint64_t ms = 1000000;
    TbPower::SubmitWindow w = {};
    for (int offset = -1; offset <= 1; ++offset) {
        w.reset();
        assert(!w.update(0, 1));
        assert(!w.update(100 * ms, 1));
        assert(w.update(24 * ms + offset, 1) == (offset <= 0));
        w.reset();
        assert(!w.update(0, 1));
        assert(!w.update(80 * ms, 1));
        assert(!w.update(80 * ms, 1));
        assert(w.update(90 * ms + offset, 1) == (offset < 0));
    }
    w.reset();
    for (unsigned gap : {0, 100, 80, 71}) assert(!w.update(gap * ms, 1));
    assert(w.update(59 * ms, 1));
    assert(!w.update(6 * ms, 1)); // previous trigger consumed its samples
    assert(!w.update(20 * ms, 0));
    assert(!w.update(5 * ms, 1));
    assert(w.update(100 * ms, 2));
    assert(!w.update(0, 1));
    w.reset();
    assert(!w.update(1, 1));
    assert(!w.update(UINT64_MAX, 1));
    assert(w.update(1, UINT32_MAX));

    // Independent reference using absolute timestamps and individual submits.
    std::mt19937 rng(184);
    std::deque<uint64_t> events;
    uint64_t now = 0;
    for (unsigned i = 0; i < 100000; ++i) {
        const uint64_t elapsed = rng() % (80 * ms);
        now += elapsed;
        const unsigned delta = rng() % 10 < 9 ? rng() % 2 : 2 + rng() % 4;
        while (!events.empty() && now - events.front() >= 250 * ms) events.pop_front();
        for (unsigned j = 0; j < delta; ++j) events.push_back(now);
        const bool trigger = events.size() >= 4 ||
            (events.size() >= 2 && now - events[events.size() - 2] <= 24 * ms);
        assert(w.update(elapsed, delta) == trigger);
        if (trigger) events.clear();
    }
    puts("Submit window boundaries and 100000 reference samples passed");

    // Compare first activation against PL183 for six single-submit polls.
    const unsigned gaps[] = {6, 12, 18, 24, 30, 60, 90, 120, 180, 250};
    unsigned earlier = 0, same = 0, later = 0;
    for (unsigned id = 0; id < 100000; ++id) {
        unsigned digits = id, age = 0, count = 0, oldFirst = 6, newFirst = 6;
        w.reset();
        for (unsigned i = 0; i < 6; ++i) {
            const unsigned gap = i ? gaps[digits % 10] : 0;
            if (i) digits /= 10;
            age += gap;
            if (age >= 250) age = count = 0;
            ++count;
            if (oldFirst == 6 && (count >= 4 || (count >= 2 && age <= 24))) oldFirst = i;
            if (w.update(gap * ms, 1) && newFirst == 6) newFirst = i;
        }
        if (newFirst < oldFirst) ++earlier;
        else if (newFirst > oldFirst) ++later;
        else ++same;
    }
    printf("First trigger vs PL183: earlier=%u same=%u later=%u\n", earlier, same, later);
    assert(earlier == 27955 && same == 72045 && later == 0);
}
