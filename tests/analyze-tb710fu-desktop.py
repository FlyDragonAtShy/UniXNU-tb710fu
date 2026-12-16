#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Summarize a desktop workload log and time-aligned CDC samples, one run per pair."""
import argparse
import json
import re
from pathlib import Path
from statistics import mean


def fields(line):
    return dict(re.findall(r"\b(\w+)=(-?\d+(?:\.\d+)?)", line))


def power_samples(rows):
    # Join only records from the same CDC query. An incomplete response must
    # never borrow a battery or USB reading from the next sample.
    queries = {}
    for stamp, line in rows:
        if "TB710FU power:" in line:
            queries.setdefault(stamp, {}).update(fields(line))
    seen = set()
    for stamp, data in queries.items():
        if not {"cycle", "age_ms", "external", "usb_mw", "battery_mw"} <= data.keys():
            continue
        cycle = int(data["cycle"])
        if cycle in seen:
            continue
        seen.add(cycle)
        if data["external"] == "1":
            yield (stamp - int(data["age_ms"]) / 1000, cycle,
                   (int(data["usb_mw"]) - int(data["battery_mw"])) / 1000)


def summarize(log, telemetry):
    rows = []
    for line in telemetry.splitlines():
        stamp, sep, data = line.partition("\t")
        if sep:
            rows.append((float(stamp), data))
    samples = list(power_samples(rows))
    begins = {}
    results = []
    for line in log.splitlines():
        if line.startswith("BEGIN phase="):
            start = fields(line)
            begins[start["phase"]] = float(start["wall"])
        if not line.startswith("END phase="):
            continue
        end = fields(line)
        phase = end["phase"]
        begin = begins.pop(phase)
        stop = float(end["wall"])
        if abs(stop - begin - float(end["sec"])) > .1:
            raise ValueError("Clock discontinuity in phase " + phase)
        displays, gpu, faults = [], [], []
        for stamp, data in rows:
            if not begin + .65 < stamp < stop - .65:
                continue
            if " retire=" in data and " vsync_send=" in data:
                d = fields(data)
                displays.append((stamp, int(d["retire"]), int(d["vsync_send"])))
            if "dcvs state=" in data:
                d = fields(data)
                gpu.append((float(d["temp"]), int(d["busy"]), int(d["mhz"])))
            if "faults=g:" in data:
                faults.append("faults=g:00000000/gmu:00000000/gpu:00000000" not in data)
        if len(displays) < 2:
            raise ValueError("Insufficient display samples in phase " + phase)
        if any(b[0] <= a[0] or b[1] < a[1] or b[2] < a[2]
               for a, b in zip(displays, displays[1:])):
            raise ValueError("Display counters or timestamps went backwards")
        first, last = displays[0], displays[-1]
        span = last[0] - first[0]
        result = dict(phase=int(phase), target_hz=float(end["target_hz"]) if "target_hz" in end else None,
                      callback_hz=float(end["hz"]), callback_p99_ms=float(end["p99"]),
                      over25=int(end["over25"]), dpu_fps=round((last[1]-first[1])/span, 2),
                      vsync_hz=round((last[2]-first[2])/span, 2), sampled_s=round(span, 3),
                      fault_reports=len(faults), nonzero_faults=sum(faults) if faults else None)
        if gpu:
            result.update(start_c=gpu[0][0], peak_c=max(x[0] for x in gpu),
                          busy_pct=round(mean(x[1] for x in gpu), 2),
                          gpu_mhz=round(mean(x[2] for x in gpu), 1))
        if phase == "2":
            stable = [(cycle, watts) for t, cycle, watts in samples if begin + 25 <= t < stop - .65]
            result.update(pmic_cycles_w=stable,
                          estimated_w=round(mean(w for _, w in stable), 3) if stable else None)
        results.append(result)
    if begins or not results:
        raise ValueError("Incomplete workload log")
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("telemetry", type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(args.log.read_text(encoding="utf-8"),
                               args.telemetry.read_text(encoding="utf-8")), indent=2))
