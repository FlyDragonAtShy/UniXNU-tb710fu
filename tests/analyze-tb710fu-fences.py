#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Summarize single-ring software fence transitions from tb710fu-fence-status.cpp."""
import argparse
import csv
import json
from pathlib import Path
from statistics import mean, median


def distribution(values):
    if not values:
        return {"count": 0}
    return {"count": len(values), "mean_ms": round(mean(values), 3),
            "median_ms": round(median(values), 3),
            "p95_ms": round(sorted(values)[(95 * len(values) - 1) // 100], 3)}


def summarize(lines):
    rows = []
    epoch = None
    skipped = 0
    mask = (1 << 32) - 1
    for row in csv.DictReader(lines):
        sub, done, ring, flags, lo, hi = (int(row[k]) for k in
            ("submitted", "retired", "ring0", "flags", "previous_us", "now_us"))
        current = tuple(int(row[k]) for k in ("faults", "suspends", "recovery", "flags"))
        if flags & 6 or (epoch is not None and current != epoch):
            raise ValueError("Poisoned, multi-ring or discontinuous capture")
        epoch = current
        if not all(0 <= x <= mask for x in (sub, done, ring)) or done != ring or (sub - done) & (1 << 31):
            raise ValueError("Invalid single-ring completion prefix")
        if not 0 <= lo <= hi or (rows and lo < rows[-1][3]):
            raise ValueError("Invalid sample interval")
        if rows:
            ds = (sub - rows[-1][0]) & mask
            dr = (done - rows[-1][1]) & mask
            if max(ds, dr) >= 1 << 31:
                raise ValueError("Fence counter went backwards")
            skipped += ds + dr != 1
        rows.append((sub, done, lo, hi))
    if len(rows) < 2:
        raise ValueError("No fence transitions captured")

    # An event is bracketed by its last stable read and first changed read.
    # The midpoint estimate is useful only for separately observed transitions.
    def elapsed(a, b):
        return (b[2] + b[3] - a[2] - a[3]) / 2000

    active, empty = [], []
    for a, b, c in zip(rows, rows[1:], rows[2:]):
        f = a[0]
        following = (f + 1) & mask
        if a[1] == f and b[:2] == (following, f) and c[:2] == (following, following):
            active.append(elapsed(b, c))
        if a[1] == ((f - 1) & mask) and b[:2] == (f, f) and c[:2] == (following, f):
            empty.append(elapsed(b, c))
    return {
        "submissions": (rows[-1][0] - rows[0][0]) & mask,
        "completions": (rows[-1][1] - rows[0][1]) & mask,
        "max_observed_pending": max((s - r) & mask for s, r, _, _ in rows),
        "combined_or_skipped": skipped,
        "sample_interval": distribution([(hi - lo) / 1000 for _, _, lo, hi in rows[1:]]),
        "submit_to_software_retire": distribution(active),
        "empty_to_next_submit": distribution(empty),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    with parser.parse_args().capture.open(encoding="utf-8", newline="") as stream:
        print(json.dumps(summarize(stream), indent=2))
