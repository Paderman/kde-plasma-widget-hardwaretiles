#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Short test of the processor, started from the hardware information window:
# compresses text with zlib (the C library behind gzip, it runs in parallel
# without Python's lock) on one thread, then on all threads, and watches the
# clock, the temperature and the throttle counters meanwhile. No root.
#   cpu-speedtest.py [SINGLE] [MULTI]
# Without test names both, one after the other.
# Lines, tab separated:
#   INFO <highest MHz> <cores> <threads>      first line
#   SINGLE <MB/s> <MHz>                       one thread; the clock of the busiest core
#   MULTI <MB/s> <MHz> <temp before> <temp highest> <throttle events>
#                           all threads; mean clock of all cores, °C ("" = unknown),
#                           times the processor slowed down because it was too hot
#                           ("" = the kernel does not count it)
#   ERR <reason>            failed
# Exit code 1 on ERR.

import glob
import os
import random
import sys
import threading
import time
import zlib

SECONDS = {"SINGLE": 4.0, "MULTI": 10.0}   # all cores longer: the temperature has time to rise
CHUNK = 4 << 20


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


def cpus():
    return sorted(int(p[len("/sys/devices/system/cpu/cpu"):]) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*")
                  if read(p + "/online") != "0")


def info():
    ids = cpus()
    top = max([int(read("/sys/devices/system/cpu/cpu%d/cpufreq/cpuinfo_max_freq" % c) or 0) for c in ids] or [0]) // 1000
    cores = set()
    for c in ids:
        t = "/sys/devices/system/cpu/cpu%d/topology/" % c
        cores.add((read(t + "physical_package_id"), read(t + "core_id")))
    return "INFO\t%d\t%d\t%d" % (top, len(cores), len(ids))


def clocks():
    """MHz of each processor thread now"""
    out = []
    for c in cpus():
        v = read("/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq" % c)
        if v.isdigit():
            out.append(int(v) // 1000)
    return out


def temp():
    """highest temperature of the processor's own sensor (°C), None when there is none"""
    best = None
    for h in glob.glob("/sys/class/hwmon/hwmon*"):
        if read(h + "/name") not in ("coretemp", "k10temp", "zenpower"):
            continue
        for t in glob.glob(h + "/temp*_input"):
            v = read(t)
            if v.lstrip("-").isdigit():
                best = max(best or -999, int(v) / 1000)
    return best


def throttled():
    """sum of the kernel's thermal throttle counters, None without them (AMD)"""
    files = glob.glob("/sys/devices/system/cpu/cpu*/thermal_throttle/core_throttle_count")
    if not files:
        return None
    n = sum(int(read(f) or 0) for f in files)
    return n + int(read("/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count") or 0)


def text():
    """some MB of words: compresses like ordinary text, not like zeros"""
    rnd = random.Random(1)
    words = ["".join(rnd.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(rnd.randint(2, 9))) for _ in range(5000)]
    return " ".join(rnd.choice(words) for _ in range(CHUNK // 5)).encode()[:CHUNK]


def run(data, threads, seconds, watch):
    """compresses on that many threads for that long; MB/s, the samples of watch()"""
    count = [0] * threads
    stop = time.perf_counter() + seconds

    def work(i):
        while time.perf_counter() < stop:
            zlib.compress(data, 6)
            count[i] += 1

    ts = [threading.Thread(target=work, args=(i,)) for i in range(threads)]
    t0 = time.perf_counter()
    for t in ts:
        t.start()
    samples = []
    time.sleep(0.5)                                        # the clock settles first
    while any(t.is_alive() for t in ts):
        samples.append(watch())
        time.sleep(0.25)
    for t in ts:
        t.join()
    return sum(count) * len(data) / (time.perf_counter() - t0) / 1e6, samples


def main():
    want = [a.upper() for a in sys.argv[1:]] or ["SINGLE", "MULTI"]
    print(info(), flush=True)
    try:
        data = text()
        if "SINGLE" in want:
            rate, s = run(data, 1, SECONDS["SINGLE"], lambda: max(clocks() or [0]))
            print("SINGLE\t%d\t%d" % (rate, sum(s) / len(s) if s else 0), flush=True)
        if "MULTI" in want:
            before, tr0 = temp(), throttled()
            hot = [before]

            def watch():
                c = clocks()
                t = temp()
                if t is not None:
                    hot.append(t)
                return sum(c) / len(c) if c else 0
            rate, s = run(data, len(cpus()) or 1, SECONDS["MULTI"], watch)
            tr1 = throttled()
            known = [h for h in hot if h is not None]
            print("MULTI\t%d\t%d\t%s\t%s\t%s" % (rate, sum(s) / len(s) if s else 0,
                  "" if before is None else "%d" % round(before), "%d" % round(max(known)) if known else "",
                  "" if tr0 is None or tr1 is None else tr1 - tr0), flush=True)
    except (MemoryError, OSError, zlib.error):
        print("ERR\tfailed", flush=True)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
