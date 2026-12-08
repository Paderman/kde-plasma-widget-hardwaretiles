#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Short speed test of the main memory, started from the hardware information
# window: reads, writes and copies large buffers with one thread per processor
# thread, so that all memory channels are busy, and measures how fast that
# goes. Uses the C library's memcmp, memset and memmove through ctypes (they
# run in parallel, without Python's lock) – no compiler, no numpy, no root.
# Not a test for memory errors: that needs the memory for itself (memtest86+
# from the boot menu).
#   ram-speedtest.py [READ] [WRITE] [COPY]
# Without test names all three, one after the other.
# Lines, tab separated, rates in MB/s:
#   LIMIT <rate> <type> <MT/s> <channels>   what the modules allow together
#                           (from the firmware's tables via udev; first line,
#                           missing when they say too little)
#   READ <rate>             read (two buffers compared)
#   WRITE <rate>            write (a buffer filled)
#   COPY <rate>             copy, read + write counted
#   ERR <reason>            nomemory | failed
# Exit code 1 on ERR.

import ctypes
import mmap
import os
import re
import subprocess
import sys
import threading
import time

SECONDS = 4.0                     # per test, like the speed test of the graphics cards
BUF = 1 << 30                     # per buffer; far larger than any processor cache
MIN_BUF = 256 << 20


def limit():
    """LIMIT line from the memory modules udev reads from the firmware (SMBIOS)"""
    try:
        out = subprocess.run(["udevadm", "info", "/sys/devices/virtual/dmi/id"],
                             capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    dev = {}
    for m in re.finditer(r"^E: MEMORY_DEVICE_(\d+)_(\w+)=(.*)$", out, re.M):
        dev.setdefault(m.group(1), {})[m.group(2)] = m.group(3).strip()
    mods = [d for d in dev.values() if d.get("SIZE", "0").isdigit() and int(d.get("SIZE", "0")) > 0]
    if not mods:
        return None
    speeds = [int(d.get("CONFIGURED_SPEED_MTS") or d.get("SPEED_MTS") or 0) for d in mods]
    mts = min(speeds)
    # the channel from the slot name: "ChannelA-DIMM1", "CHANNEL B DIMM 0", "DIMM_A2", "A1"
    chans = set()
    for d in mods:
        loc = d.get("LOCATOR", "") + " " + d.get("BANK_LOCATOR", "")
        m = re.search(r"channel\s*-?\s*([a-h])\b", loc, re.I) or \
            re.search(r"\bdimm[\s_-]?([a-h])\d", loc, re.I) or \
            re.search(r"(?:^|[\s_-])([a-h])\d\b", loc, re.I)
        if not m:
            return None
        chans.add(m.group(1).upper())
    if mts <= 0:
        return None
    width = int(mods[0].get("DATA_WIDTH") or 64) // 8    # bytes per transfer and channel
    return "LIMIT\t%d\t%s\t%d\t%d" % (mts * width * len(chans), mods[0].get("TYPE", ""), mts, len(chans))


def main():
    want = set(a.upper() for a in sys.argv[1:]) or {"READ", "WRITE", "COPY"}
    line = limit()
    if line:
        print(line, flush=True)

    libc = ctypes.CDLL(None)
    libc.memcmp.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t]
    libc.memcmp.restype = ctypes.c_int

    # at most a quarter of the free memory for the two buffers together
    size = BUF
    try:
        with open("/proc/meminfo") as f:
            free = int(re.search(r"^MemAvailable:\s+(\d+)", f.read(), re.M).group(1)) * 1024
        while size > MIN_BUF and 2 * size > free // 4:
            size //= 2
        if 2 * size > free // 2:
            return err("nomemory")
    except (OSError, AttributeError, ValueError):
        size = MIN_BUF
    try:
        maps = [mmap.mmap(-1, size) for _ in range(2)]
    except (OSError, ValueError):
        return err("nomemory")
    try:
        a, b = (ctypes.addressof(ctypes.c_char.from_buffer(m)) for m in maps)
        # touched once: the system hands out the pages now, not during the measurement
        ctypes.memset(a, 1, size)
        ctypes.memset(b, 1, size)

        n = len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else (os.cpu_count() or 1)
        part = size // n // 4096 * 4096

        def run(step):
            """step(offset) on n threads, each on its own part; seconds for one round"""
            ts = [threading.Thread(target=step, args=(i * part,)) for i in range(n)]
            t0 = time.perf_counter()
            for t in ts:
                t.start()
            for t in ts:
                t.join()
            return time.perf_counter() - t0

        def timed(step, per_round):
            run(step)                                      # warm-up
            done, total = 0, 0.0
            while total < SECONDS:
                total += run(step)
                done += per_round
            return done / total / 1e6

        # the buffers hold the same bytes: memcmp reads both to the end
        if "READ" in want:
            print("READ\t%d" % timed(lambda o: libc.memcmp(a + o, b + o, part), 2 * part * n), flush=True)
        if "WRITE" in want:
            print("WRITE\t%d" % timed(lambda o: ctypes.memset(b + o, 1, part), part * n), flush=True)
        if "COPY" in want:
            print("COPY\t%d" % timed(lambda o: ctypes.memmove(b + o, a + o, part), 2 * part * n), flush=True)
    finally:
        for m in maps:
            try:
                m.close()
            except BufferError:
                pass
    return 0


def err(reason):
    print("ERR\t" + reason, flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
