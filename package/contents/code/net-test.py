#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Network facts and test for the hardware information window. No root.
#   net-test.py LOCAL       the connection of the default route: cable or
#                           Wi-Fi, its rate, the Wi-Fi signal, ping to the router
#                           (nothing leaves the local network)
#   net-test.py LAT|DOWN|UP latency, download and upload to the internet –
#                           only on request: these talk to speed.cloudflare.com,
#                           which sees the IP address like any website does
# Lines, tab separated:
#   IFACE <name> <wired|wifi> <Mbit/s> <duplex>   ("" = unknown)
#   WIFI <Mbit/s> <signal dBm> <frequency MHz>    from iw ("" = unknown)
#   GW <ms> <lost %>                              ping to the router (ms "" = no answer)
#   LAT <ms>                                      lowest time for a small request
#   DOWN <Mbit/s>    UP <Mbit/s>
#   ERR <reason>                                  noroute | offline
# Exit code 1 on ERR.

import http.client
import os
import re
import ssl
import subprocess
import sys
import threading
import time

HOST = "speed.cloudflare.com"
SECONDS = 6.0                     # per direction
STREAMS = 4                       # parallel connections: one alone rarely fills a fast line
DOWN_BYTES = 25_000_000           # per request
UP_BYTES = 4 << 20
HEADERS = {"User-Agent": "HardwareTiles"}


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


def default_route():
    """interface and router of the default route (IPv4), from the kernel's table"""
    best = None
    for line in read("/proc/net/route").splitlines()[1:]:
        f = line.split()
        if len(f) > 6 and f[1] == "00000000" and int(f[3], 16) & 2:     # destination 0, gateway flag
            metric = int(f[6])
            if best is None or metric < best[2]:
                gw = ".".join(str(int(f[2][i:i + 2], 16)) for i in (6, 4, 2, 0))
                best = (f[0], gw, metric)
    return best


def local():
    r = default_route()
    if not r:
        return err("noroute")
    dev, gw, _ = r
    wifi = os.path.isdir("/sys/class/net/%s/wireless" % dev) or os.path.isdir("/sys/class/net/%s/phy80211" % dev)
    speed = read("/sys/class/net/%s/speed" % dev)
    speed = speed if speed.isdigit() and int(speed) > 0 else ""
    duplex = read("/sys/class/net/%s/duplex" % dev)
    print("IFACE\t%s\t%s\t%s\t%s" % (dev, "wifi" if wifi else "wired", "" if wifi else speed,
                                     duplex if duplex in ("full", "half") else ""), flush=True)
    if wifi:
        rate = sig = freq = ""
        try:
            out = subprocess.run(["iw", "dev", dev, "link"], capture_output=True, text=True, timeout=5).stdout
            m = re.search(r"tx bitrate:\s*([\d.]+)\s*MBit/s", out)
            rate = str(round(float(m.group(1)))) if m else ""
            m = re.search(r"signal:\s*(-?\d+)\s*dBm", out)
            sig = m.group(1) if m else ""
            m = re.search(r"freq:\s*(\d+)", out)
            freq = m.group(1) if m else ""
        except (OSError, subprocess.SubprocessError):
            pass
        if not sig:                                        # without iw: the kernel's table
            m = re.search(r"^\s*%s:\s*\S+\s+\S+\s+(-?\d+)" % re.escape(dev), read("/proc/net/wireless"), re.M)
            sig = m.group(1) if m else ""
        print("WIFI\t%s\t%s\t%s" % (rate, sig, freq), flush=True)
    try:
        out = subprocess.run(["ping", "-n", "-q", "-c", "5", "-i", "0.2", "-W", "1", gw],
                             capture_output=True, text=True, timeout=10).stdout
        lost = re.search(r"([\d.]+)% packet loss", out)
        avg = re.search(r"= [\d.]+/([\d.]+)/", out)
        print("GW\t%s\t%s" % ("%.2f" % float(avg.group(1)) if avg else "", lost.group(1) if lost else ""), flush=True)
    except (OSError, subprocess.SubprocessError):
        print("GW\t\t", flush=True)
    return 0


def connect():
    return http.client.HTTPSConnection(HOST, timeout=10, context=ssl.create_default_context())


def latency():
    """lowest time of a few empty requests on one open connection (the first one
    also sets the connection up and does not count)"""
    c = connect()
    best = None
    for i in range(6):
        t0 = time.perf_counter()
        c.request("GET", "/__down?bytes=0", headers=HEADERS)
        c.getresponse().read()
        if i:
            best = min(best or 1e9, time.perf_counter() - t0)
    c.close()
    print("LAT\t%.1f" % (best * 1000), flush=True)


def transfer(up):
    """bytes moved by STREAMS connections in SECONDS -> Mbit/s"""
    moved = [0] * STREAMS
    stop = time.perf_counter() + SECONDS
    body = os.urandom(UP_BYTES) if up else None             # random: nothing to compress on the way
    failed = []

    def work(i):
        try:
            c = connect()
            while time.perf_counter() < stop:
                if up:
                    c.request("POST", "/__up", body=body, headers=dict(HEADERS, **{"Content-Type": "application/octet-stream"}))
                    c.getresponse().read()
                    moved[i] += len(body)
                else:
                    c.request("GET", "/__down?bytes=%d" % DOWN_BYTES, headers=HEADERS)
                    r = c.getresponse()
                    while time.perf_counter() < stop:
                        b = r.read(65536)
                        if not b:
                            break
                        moved[i] += len(b)
                    if time.perf_counter() >= stop:
                        break
            c.close()
        except (OSError, http.client.HTTPException) as e:
            failed.append(e)

    t0 = time.perf_counter()
    ts = [threading.Thread(target=work, args=(i,), daemon=True) for i in range(STREAMS)]
    for t in ts:
        t.start()
    for t in ts:
        t.join(SECONDS + 15)
    if not sum(moved) and failed:
        raise OSError("failed")
    print("%s\t%d" % ("UP" if up else "DOWN", sum(moved) * 8 / (time.perf_counter() - t0) / 1e6), flush=True)


def main():
    want = (sys.argv[1] if len(sys.argv) > 1 else "LOCAL").upper()
    if want == "LOCAL":
        return local()
    try:
        if want == "LAT":
            latency()
        elif want in ("DOWN", "UP"):
            transfer(want == "UP")
    except (OSError, http.client.HTTPException):
        return err("offline")
    return 0


def err(reason):
    print("ERR\t" + reason, flush=True)
    return 1


if __name__ == "__main__":
    # a thread still waiting on a hung connection does not keep the window waiting
    code = main()
    sys.stdout.flush()
    os._exit(code)
