#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Sample CPU votes after three on-device Metal submissions. See POWER_BATTERY.md."""
import argparse
import json
import re
import shlex
import statistics
import subprocess
import time
from pathlib import Path


def clock(ssh):
    # Measure RTT on an established channel, excluding SSH connection setup.
    remote = "perl -MTime::HiRes=time -e '$|=1; while (<STDIN>) {print time, chr(10)}'"
    samples = []
    with subprocess.Popen(ssh + [remote], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True) as proc:
        for i in range(16):
            start = time.time()
            print(i, file=proc.stdin, flush=True)
            stamp = float(proc.stdout.readline())
            end = time.time()
            samples.append((stamp - (start + end) / 2, end - start))
        proc.stdin.close()
        if proc.wait(timeout=5):
            raise RuntimeError("Remote clock unavailable")
    return min(samples, key=lambda x: x[1])


def capture(args):
    import serial
    from serial.tools import list_ports

    if not any(p.device == args.port and p.serial_number == "TB710FUCDC001"
               for p in list_ports.comports()):
        raise RuntimeError("TB710FU CDC device missing")
    ssh = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "--", args.host]
    mode = subprocess.check_output(ssh + ["/usr/local/bin/tb710fu-power-mode --status"], text=True)
    if mode.strip() != "macOS=0 governor=0":
        raise RuntimeError("Select automatic mode before testing")
    offset, rtt = clock(ssh)
    if rtt >= .035:
        raise RuntimeError("Clock RTT too high")
    remote = "caffeinate -diu " + shlex.quote(args.binary) + " " + str(args.trials)
    with serial.Serial(args.port, 115200, timeout=.115, write_timeout=2) as port, \
            args.file.open("x", encoding="utf-8") as out:
        def query(command, key):
            port.write(command)
            lines = port.read(96000).decode(errors="ignore").splitlines()
            return [line for line in lines if key in line]

        port.reset_input_buffer()
        port.read(96000)
        query(b"gpu\r", "dcvs state=")
        with subprocess.Popen(ssh + [remote], stdout=subprocess.PIPE, text=True) as proc:
            seen = 0
            for line in proc.stdout:
                fields = line.split()
                if len(fields) != 9:
                    raise RuntimeError("Unexpected Metal test output")
                trial, pattern = map(int, fields[:2])
                if trial != seen - 1 or pattern != max(0, trial) % 3:
                    raise RuntimeError("Unexpected trial sequence")
                stamp = float(fields[2])
                delay = stamp + .175 - time.time() - offset
                if delay > .175:
                    raise RuntimeError("Tablet clock jumped forward")
                time.sleep(max(0, delay))
                sample = (time.time() + offset - stamp) * 1000
                cpu = query(b"cpu\r", "cpufreq: mode=")
                gpu = query(b"gpu\r", "A750:")
                row = dict(i=trial, pattern=pattern, t=stamp, times=list(map(float, fields[3:])),
                           sample=sample, cpu=cpu[-1:], gpu=[line for line in gpu
                           if "faults=g" in line or "dcvs state=" in line])
                print(json.dumps(row), file=out, flush=True)
                seen += 1
            if proc.wait() or seen != args.trials + 1:
                raise RuntimeError("Incomplete Metal workload")
    end_offset, end_rtt = clock(ssh)
    if end_rtt >= .035 or abs(end_offset - offset) > .020:
        raise RuntimeError("Clock changed during capture. Discard this run.")


def report(path):
    # Count isolated bursts only. Any extra GPU submissions could independently
    # raise the CPU floor. CDC reports whole MHz rounded down.
    results = [[], [], []]
    previous = None
    excluded = 0
    for line in path.read_text(encoding="utf-8").splitlines():
        row = json.loads(line)
        gpu = " ".join(row["gpu"])
        cpu = " ".join(row["cpu"])
        fence = re.search(r"fences=(\d+):(\d+)", gpu)
        current = int(fence[1]) if fence else None
        clean = (current is not None and previous is not None and
                 (current - previous) % 2**32 == 3 and current == int(fence[2]))
        previous = current
        if row["i"] == -1:
            continue
        votes = [int(x) for x in re.findall(r"d[0-3]=(\d+)MHz", cpu)]
        if ("faults=g:00000000/gmu:00000000/gpu:00000000" not in gpu or
                "mode=4 stage=3" not in cpu or "tcap=0" not in cpu or len(votes) != 4 or not clean or
                not 135 <= row["sample"] <= 235):
            excluded += 1
            continue
        hit = all(v >= floor for v, floor in zip(votes, (1459, 1920, 2169, 1920)))
        results[row["pattern"]].append((hit, votes[2]))
    print(path, "excluded", excluded)
    for label, group in zip(("late pair", "spaced", "early pair"), results):
        if not group:
            raise RuntimeError("No isolated samples for " + label)
        hits, d2 = zip(*group)
        print(label, f"{sum(hits)}/{len(group)}", "median d2 MHz", statistics.median(d2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument("--host", help="SSH destination. Omit to analyze a saved capture.")
    parser.add_argument("--port", help="TB710FU serial port")
    parser.add_argument("--binary", help="Absolute path to the compiled Metal test on the tablet")
    parser.add_argument("--trials", type=int, default=45)
    args = parser.parse_args()
    if args.host:
        if not args.port or not args.binary or not args.binary.startswith("/"):
            parser.error("Capture requires --port and an absolute --binary path")
        if not 3 <= args.trials <= 300 or args.trials % 3:
            parser.error("Use a multiple of three between 3 and 300")
        capture(args)
    report(args.file)
