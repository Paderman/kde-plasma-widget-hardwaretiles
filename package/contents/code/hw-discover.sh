#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
# Hardware discovery for Hardware Tiles. Tab separated lines:
#   GPU   <pci addr> <vendor id> <driver> <drm card no|-> <nvidia-smi index|-1> <Vendor> <Device> <SVendor>
#         <identity: vendor:device:subsystem vendor:subsystem device ids – the same in any slot>
#   GPUCAP <pci addr> <comma list of what the kernel driver reports: temp1 temp2
#          temp3 fan1 power busy vram sclk mclk>   (not for NVIDIA – nvidia-smi)
#   NVME  <pci addr> <model> <checksum of the serial number>
#   BATTERY <line of batteries.sh>   (one per connected device with a battery)
#   GDDR6 <1 if /run/gddr6/vram exists, else 0>
#   POWER <1 if the power service publishes /run/hardwaretiles-power/cpu, else 0>
#   NVFANS <nvidia-smi index> <number of fans whose speed the driver reports>
#   CPUCORE <cpu no> <package id> <core id>   (one line per processor thread)
#   SENSORS            (everything after this line is `sensors -j` output)

T=$(printf '\t')

# nvidia-smi index per PCI address
nvmap=""
if command -v nvidia-smi >/dev/null 2>&1; then
    nvmap=$(nvidia-smi --query-gpu=index,pci.bus_id --format=csv,noheader 2>/dev/null)
fi

for d in /sys/bus/pci/devices/*; do
    case $(cat "$d/class" 2>/dev/null) in 0x0300*|0x0302*|0x0380*) ;; *) continue ;; esac
    addr=$(basename "$d")
    vid=$(cat "$d/vendor" 2>/dev/null)
    drv=-
    [ -e "$d/driver" ] && drv=$(basename "$(readlink -f "$d/driver")")
    card=-
    for c in "$d"/drm/card*; do
        [ -e "$c" ] || continue
        card=${c##*/card}
        break
    done
    nvi=-1
    if [ -n "$nvmap" ]; then
        # nvidia-smi prints 00000000:02:00.0 – compare the last 12 chars (0000:02:00.0)
        nvi=$(printf '%s\n' "$nvmap" | while IFS=', ' read -r i bus; do
            b=$(printf '%s' "$bus" | tr 'A-F' 'a-f')
            case $b in *"${addr#0000:}") echo "$i"; break ;; esac
        done)
        [ -n "$nvi" ] || nvi=-1
    fi
    vend=""; dev=""; svend=""
    if command -v lspci >/dev/null 2>&1; then
        info=$(lspci -vmm -s "$addr" 2>/dev/null)
        vend=$(printf '%s\n' "$info" | sed -n 's/^Vendor:[[:space:]]*//p' | head -1)
        dev=$(printf '%s\n' "$info" | sed -n 's/^Device:[[:space:]]*//p' | head -1)
        svend=$(printf '%s\n' "$info" | sed -n 's/^SVendor:[[:space:]]*//p' | head -1)
    fi
    ident="$vid:$(cat "$d/device" 2>/dev/null):$(cat "$d/subsystem_vendor" 2>/dev/null):$(cat "$d/subsystem_device" 2>/dev/null)"
    echo "GPU$T$addr$T$vid$T$drv$T$card$T$nvi$T$vend$T$dev$T$svend$T$ident"
    # what the driver really offers: old or integrated cards (radeon, nouveau, APUs)
    # often have no temperature sensor, no own memory or no load value
    if [ "$nvi" = "-1" ]; then
        caps=""
        for h in "$d"/hwmon/hwmon*; do
            [ -d "$h" ] || continue
            for x in temp1 temp2 temp3 fan1; do [ -e "$h/${x}_input" ] && caps="$caps,$x"; done
            [ -e "$h/freq1_input" ] && caps="$caps,sclk"
            [ -e "$h/freq2_input" ] && caps="$caps,mclk"
            { [ -e "$h/power1_average" ] || [ -e "$h/power1_input" ]; } && caps="$caps,power"
        done
        [ -e "$d/gpu_busy_percent" ] && caps="$caps,busy"
        [ -e "$d/mem_info_vram_total" ] && caps="$caps,vram"
        [ -e "$d/pp_dpm_sclk" ] && caps="$caps,sclk"
        [ -e "$d/pp_dpm_mclk" ] && caps="$caps,mclk"
        # Intel graphics from the 11th generation on: why the clock is held down
        for t in "$d"/drm/card*/gt/gt0/throttle_reason_status "$d"/tile0/gt0/freq0/throttle/status; do
            [ -e "$t" ] && { caps="$caps,throttle"; break; }
        done
        # no PCIe link at all: graphics in the chipset behind a plain PCI bridge
        [ -e "$d/current_link_width" ] || caps="$caps,nopcie"
        echo "GPUCAP$T$addr$T${caps#,}"
    fi
done

for n in /sys/class/nvme/nvme*; do
    [ -e "$n/device" ] || continue
    addr=$(basename "$(readlink -f "$n/device")")
    model=$(sed 's/[[:space:]]*$//' "$n/model" 2>/dev/null)
    # tells two SSDs of the same model apart; only a checksum – the serial
    # number itself never leaves the computer (e.g. in a hardware report)
    serial=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$n/serial" 2>/dev/null)
    sid=""
    [ -n "$serial" ] && sid=$(printf '%s' "$serial" | cksum | cut -d' ' -f1)
    echo "NVME$T$addr$T$model$T$sid"
done

sh "$(dirname "$0")/batteries.sh" | sed "s/^/BATTERY$T/"

if [ -e /run/gddr6/vram ]; then echo "GDDR6${T}1"; else echo "GDDR6${T}0"; fi
if [ -e /run/hardwaretiles-power/cpu ]; then echo "POWER${T}1"; else echo "POWER${T}0"; fi
# which processor thread belongs to which core: ksystemstats shows the coretemp
# values "Core N" as cpu/cpuX/temperature of the threads of core N
for c in /sys/devices/system/cpu/cpu[0-9]*; do
    [ -r "$c/topology/core_id" ] || continue
    echo "CPUCORE$T${c##*/cpu}$T$(cat "$c/topology/physical_package_id" 2>/dev/null || echo 0)$T$(cat "$c/topology/core_id")"
done
# measured fan speeds of NVIDIA cards (driver library, needs python3)
if [ -n "$nvmap" ] && command -v python3 >/dev/null 2>&1; then
    python3 -I "$(dirname "$0")/nvml-fans.py" --probe 2>/dev/null
fi

# Fallback when the `sensors` program (package lm-sensors / lm_sensors) is missing:
# read /sys/class/hwmon directly and print the same JSON shape as `sensors -j`.
# Chip names follow libsensors (which ksystemstats uses): <name>-isa-<addr> for
# platform devices, <name>-pci-<addr> for PCI devices. Other buses are skipped.
. "$(dirname "$0")/distro.sh"

json_esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
sysfs_sensors() {
    printf '{'
    firstchip=1
    for h in /sys/class/hwmon/hwmon*; do
        [ -r "$h/name" ] || continue
        name=$(cat "$h/name")
        dev=$(readlink -f "$h/device" 2>/dev/null)
        [ -n "$dev" ] || continue
        sub=""
        [ -e "$dev/subsystem" ] && sub=$(basename "$(readlink -f "$dev/subsystem")")
        base=${dev##*/}
        case $sub in
            platform|isa)
                a=0
                case $base in *.*) a=${base##*.}; case $a in ''|*[!0-9]*) a=0 ;; esac ;; esac
                chip=$(printf '%s-isa-%04x' "$name" "$a") ;;
            pci)
                IFS=':.' read -r pd pb ps pf <<EOT
$base
EOT
                a=$(( ($(printf %d "0x$pd") << 16) + ($(printf %d "0x$pb") << 8) + ($(printf %d "0x$ps") << 3) + $(printf %d "0x$pf") ))
                chip=$(printf '%s-pci-%04x' "$name" "$a") ;;
            *) continue ;;
        esac
        dir=$h
        # older drivers keep the attributes on the device instead of the hwmon node
        set -- "$dir"/fan*_input "$dir"/temp*_input
        case "$*" in *"*_input"*" "*"*_input"*) dir=$dev ;; esac
        feats=""
        for f in "$dir"/fan*_input "$dir"/temp*_input; do
            [ -r "$f" ] || continue
            v=$(cat "$f" 2>/dev/null) || continue
            case $v in ''|*[!0-9-]*) continue ;; esac
            feat=${f##*/}; feat=${feat%_input}
            label=$feat
            [ -r "$dir/${feat}_label" ] && label=$(cat "$dir/${feat}_label")
            case $feat in temp*) v=$(awk -v x="$v" 'BEGIN { printf "%.3f", x / 1000 }') ;; esac
            feats="$feats${feats:+,}\"$(json_esc "$label")\":{\"${feat}_input\":$v}"
        done
        [ -n "$feats" ] || continue
        [ $firstchip -eq 1 ] || printf ','
        firstchip=0
        printf '"%s":{"Adapter":"sysfs",%s}' "$(json_esc "$chip")" "$feats"
    done
    printf '}\n'
}

detect_distro
echo "DISTRO$T$PM$T$PKG$T$DISTRO"

if command -v sensors >/dev/null 2>&1 && [ -z "$HARDWARETILES_SYSFS" ]; then
    echo "LMTOOL${T}1"
    echo "SENSORS"
    sensors -j 2>/dev/null
else
    echo "LMTOOL${T}0"
    echo "SENSORS"
    sysfs_sensors
fi
exit 0
