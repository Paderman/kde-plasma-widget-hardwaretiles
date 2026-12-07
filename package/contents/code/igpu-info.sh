#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
# Load and clock of Intel graphics built into the processor, read from sysfs
# (no root needed). ksystemstats reports these as a constant 0.
#   <idle residency ms> <current MHz> <maximum MHz>      (-1 = not available)
# The load is derived by the widget from two idle readings: the share of time
# the graphics was NOT in its power-saving sleep (RC6 / gt idle).
# Usage: igpu-info.sh <pci-address>
# Drivers: i915 (cardN/gt_*_freq_mhz, power/rc6_residency_ms) and
#          xe (tile0/gt0/freq0/*, tile0/gt0/gtidle/idle_residency_ms)

dev=$1
case $dev in ????:*) ;; *) dev=0000:$dev ;; esac
d=/sys/bus/pci/devices/$dev
[ -e "$d" ] || { echo "-1 -1 0"; exit 1; }

# read with the shell itself – this runs at every update, a "cat" per value cost more
r() { v=""; { read -r v < "$1"; } 2>/dev/null; echo "${v:--1}"; }

card=""
for c in "$d"/drm/card*; do
    [ -e "$c/gt_act_freq_mhz" ] && { card=$c; break; }
done

if [ -n "$card" ]; then                 # i915
    idle=$(r "$card/power/rc6_residency_ms")
    act=$(r "$card/gt_act_freq_mhz")
    max=$(r "$card/gt_RP0_freq_mhz")
    [ "$max" -gt 0 ] 2>/dev/null || max=$(r "$card/gt_max_freq_mhz")
    t=$card/gt/gt0; tp=throttle_reason_
else                                    # xe
    g=$d/tile0/gt0
    idle=$(r "$g/gtidle/idle_residency_ms")
    act=$(r "$g/freq0/act_freq")
    max=$(r "$g/freq0/rp0_freq")
    [ "$max" -gt 0 ] 2>/dev/null || max=$(r "$g/freq0/max_freq")
    t=$g/freq0/throttle; tp=reason_
fi
# why the clock is held down – only Intel graphics from the 11th generation on
# report it. Bits: 1 PL1, 2 PL2, 4 PL4 (power limits), 8 thermal, 16 prochot,
# 32 ratl (running average thermal limit), 64/128 voltage regulator; -1 unknown
thr=-1
if [ -e "$t/${tp}status" ] || [ -e "$t/status" ]; then
    thr=0; b=1
    for x in pl1 pl2 pl4 thermal prochot ratl vr_thermalert vr_tdc; do
        [ "$(r "$t/$tp$x")" = 1 ] && thr=$((thr + b))
        b=$((b * 2))
    done
fi
echo "$idle $act $max $thr"
