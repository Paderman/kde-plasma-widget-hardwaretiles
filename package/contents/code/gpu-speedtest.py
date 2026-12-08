#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Short speed test of an NVIDIA graphics card, started from the hardware
# information window: copies data between main memory and the card and on
# the card itself and measures how fast that goes. Uses the CUDA library of
# the driver (libcuda.so.1) through ctypes – no CUDA toolkit, no root.
# Each test runs a few seconds, long enough that the PCIe tiles show it.
#   gpu-speedtest.py <PCI address> [H2D] [D2H] [BIDI] [VRAM]
# Without test names all four, one after the other. The window runs one test
# per call, so it can fill in each result as soon as it is there.
# Lines, tab separated, rates in MB/s:
#   H2D <rate>              main memory -> card (the card receives)
#   D2H <rate>              card -> main memory (the card sends)
#   BIDI <rate>             both directions at the same time, rate of each
#   VRAM <rate>             copy within the video memory (read + write)
#   LINK <rate> <gen> <lanes>  what the PCIe link of card and slot allows per
#                           direction (from the driver's NVML library; first line)
#   ERR <reason>            nocuda | nodevice | nomemory | failed
# Exit code 1 on ERR.

import ctypes
import sys
import time

SECONDS = 4.0                     # per test: the PCIe tiles (every 1.5 s) catch each one
HOST_BUF = 128 << 20              # page-locked main memory per buffer
VRAM_BUF = 256 << 20              # per buffer for the copy on the card


# MB/s per lane and direction, after line coding, PCIe generation 1 … 6
LANE_MBS = {1: 250, 2: 500, 3: 985, 4: 1969, 5: 3938, 6: 7563}


class Fail(Exception):
    pass


def link(addr):
    """LINK line from NVML: highest generation and width of card and slot together"""
    try:
        nvml = ctypes.CDLL("libnvidia-ml.so.1")
    except OSError:
        return None
    if nvml.nvmlInit_v2() != 0:
        return None
    try:
        dev = ctypes.c_void_p()
        if nvml.nvmlDeviceGetHandleByPciBusId_v2(addr.encode(), ctypes.byref(dev)) != 0:
            return None
        gen, width = ctypes.c_uint(), ctypes.c_uint()
        if nvml.nvmlDeviceGetMaxPcieLinkGeneration(dev, ctypes.byref(gen)) != 0 or \
           nvml.nvmlDeviceGetMaxPcieLinkWidth(dev, ctypes.byref(width)) != 0 or gen.value not in LANE_MBS:
            return None
        return "LINK\t%d\t%d\t%d" % (LANE_MBS[gen.value] * width.value, gen.value, width.value)
    finally:
        nvml.nvmlShutdown()


def main():
    if len(sys.argv) < 2:
        return err("nodevice")
    addr = sys.argv[1]
    want = set(a.upper() for a in sys.argv[2:]) or {"H2D", "D2H", "BIDI", "VRAM"}
    if len(addr.split(":")) == 2:
        addr = "0000:" + addr
    line = link(addr)
    if line:
        print(line, flush=True)
    try:
        cu = ctypes.CDLL("libcuda.so.1")
    except OSError:
        return err("nocuda")

    def ok(r, what="failed"):
        if r != 0:
            raise Fail(what)

    u64 = ctypes.c_ulonglong
    vp = ctypes.c_void_p
    for name, args in (("cuMemcpyHtoD_v2", [u64, vp, ctypes.c_size_t]),
                       ("cuMemcpyDtoH_v2", [vp, u64, ctypes.c_size_t]),
                       ("cuMemcpyDtoD_v2", [u64, u64, ctypes.c_size_t]),
                       ("cuMemcpyHtoDAsync_v2", [u64, vp, ctypes.c_size_t, vp]),
                       ("cuMemcpyDtoHAsync_v2", [vp, u64, ctypes.c_size_t, vp]),
                       ("cuMemFree_v2", [u64]),
                       ("cuMemFreeHost", [vp])):
        getattr(cu, name).argtypes = args

    if cu.cuInit(0) != 0:
        return err("nocuda")
    dev = ctypes.c_int()
    if cu.cuDeviceGetByPCIBusId(ctypes.byref(dev), addr.encode()) != 0:
        return err("nodevice")
    # wait for the card by sleeping, not by spinning on a processor core
    cu.cuDevicePrimaryCtxSetFlags_v2(dev, 4)               # CU_CTX_SCHED_BLOCKING_SYNC
    ctx = vp()
    if cu.cuDevicePrimaryCtxRetain(ctypes.byref(ctx), dev) != 0:
        return err("failed")
    host, devmem, streams = [], [], []
    try:
        ok(cu.cuCtxSetCurrent(ctx))
        for _ in range(2):
            p = vp()
            ok(cu.cuMemAllocHost_v2(ctypes.byref(p), ctypes.c_size_t(HOST_BUF)), "nomemory")
            host.append(p)
        free, total = ctypes.c_size_t(), ctypes.c_size_t()
        ok(cu.cuMemGetInfo_v2(ctypes.byref(free), ctypes.byref(total)))
        vbuf = VRAM_BUF
        while vbuf > 16 << 20 and 2 * vbuf + 2 * HOST_BUF > free.value * 0.8:
            vbuf //= 2
        if 2 * vbuf + 2 * HOST_BUF > free.value:
            raise Fail("nomemory")
        for size in (HOST_BUF, HOST_BUF, vbuf, vbuf):
            d = u64()
            ok(cu.cuMemAlloc_v2(ctypes.byref(d), ctypes.c_size_t(size)), "nomemory")
            devmem.append(d.value)
        for _ in range(2):
            s = vp()
            ok(cu.cuStreamCreate(ctypes.byref(s), 1))      # non-blocking
            streams.append(s)

        def timed(step):
            step()                                         # warm-up
            ok(cu.cuCtxSynchronize())
            n, t0 = 0, time.perf_counter()
            while True:
                step()
                ok(cu.cuCtxSynchronize())
                n += 1
                dt = time.perf_counter() - t0
                if dt >= SECONDS:
                    return n, dt

        # several copies queued at a time: the copy engine never waits for the program
        def up():
            for _ in range(4):
                ok(cu.cuMemcpyHtoDAsync_v2(devmem[0], host[0], HOST_BUF, streams[0]))
        def down():
            for _ in range(4):
                ok(cu.cuMemcpyDtoHAsync_v2(host[0], devmem[0], HOST_BUF, streams[0]))
        if "H2D" in want:
            n, dt = timed(up)
            print("H2D\t%d" % (n * 4 * HOST_BUF / dt / 1e6), flush=True)
        if "D2H" in want:
            n, dt = timed(down)
            print("D2H\t%d" % (n * 4 * HOST_BUF / dt / 1e6), flush=True)

        def both():
            for _ in range(4):
                ok(cu.cuMemcpyHtoDAsync_v2(devmem[0], host[0], HOST_BUF, streams[0]))
                ok(cu.cuMemcpyDtoHAsync_v2(host[1], devmem[1], HOST_BUF, streams[1]))
        # both queues carry the same amount; the rate is per direction
        if "BIDI" in want:
            n, dt = timed(both)
            print("BIDI\t%d" % (n * 4 * HOST_BUF / dt / 1e6), flush=True)

        def vram():
            for _ in range(8):
                ok(cu.cuMemcpyDtoD_v2(devmem[3], devmem[2], vbuf))
        if "VRAM" in want:
            n, dt = timed(vram)
            # every byte is read once and written once
            print("VRAM\t%d" % (n * 8 * 2 * vbuf / dt / 1e6), flush=True)
    except Fail as e:
        return err(str(e))
    finally:
        cu.cuCtxSynchronize()
        for s in streams:
            cu.cuStreamDestroy_v2(s)
        for d in devmem:
            cu.cuMemFree_v2(d)
        for p in host:
            cu.cuMemFreeHost(p)
        cu.cuDevicePrimaryCtxRelease_v2(dev)
    return 0


def err(reason):
    print("ERR\t" + reason, flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
