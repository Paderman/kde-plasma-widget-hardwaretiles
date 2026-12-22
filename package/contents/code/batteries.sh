#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
# Batteries known to UPower: controllers, mice, keyboards, headsets, laptops.
# One tab separated line per device:
#   <id> <type> <percent> <state> <level> <driver> <model as JSON string>
#   id     checksum of the serial number (for Bluetooth devices their address) –
#          the same after every reconnect; the number itself is not handed on
#   type   UPower device type (2 laptop battery, 5 mouse, 6 keyboard, 12 controller …)
#   state  1 charging, 2 discharging, 4 full, 5 waiting to be charged, 0 unknown
#   level  1 = the percentage is exact; otherwise the device only knows steps:
#          3 low, 4 critical, 6 normal, 7 high, 8 full
# Exit code 1: UPower does not answer.

UP=org.freedesktop.UPower
list=$(busctl --system --timeout=3 call $UP /org/freedesktop/UPower $UP EnumerateDevices 2>/dev/null) || exit 1

for p in $(printf '%s\n' "$list" | grep -o '/org/freedesktop/UPower/devices/[A-Za-z0-9_]*'); do
    # one line {"type":…,"data":…} per property, in this order
    props=$(busctl --system --timeout=3 --json=short get-property $UP "$p" $UP.Device \
            Type Percentage State BatteryLevel NativePath Serial Model 2>/dev/null) || continue
    { read -r type; read -r percent; read -r state; read -r level; read -r native; read -r serial; read -r model; } <<EOT
$(printf '%s\n' "$props" | sed 's/^.*"data":[[:space:]]*//; s/}$//')
EOT
    # mains, UPS and monitors are not devices with a battery of their own
    case $type in ''|0|1|3|4) continue ;; esac
    # laptop batteries: by their slot (BAT0), two of them can have the same number
    id=$serial
    [ "$type" = 2 ] || [ "$serial" = '""' ] && id=$native
    id=$(printf %s "$id" | tr 'A-F' 'a-f' | cksum | cut -d' ' -f1)
    case $native in
        *ps-controller-battery*) driver=playstation ;;
        *) driver=- ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$type" "$percent" "$state" "$level" "$driver" "$model"
done
exit 0
