#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Bluetooth adapters and devices for the hardware information window, tab separated:
#   adapter <hciN> <bus: usb|pci|…> <USB id> <driver> <maker> <model> <properties as JSON>
#   device  <id> <kernel driver> <maker> <properties as JSON>
#   battery <line of batteries.sh>      (the same id as the device)
#   noservice                           the Bluetooth service does not answer
# Bluetooth addresses are blanked out; the id is a checksum of the address, as
# in batteries.sh. The properties are those of the Bluetooth service (BlueZ).
# Runs only while the window is open; does not start the service.

T=$(printf '\t')
MAC='[0-9A-Fa-f][0-9A-Fa-f]\([:_-][0-9A-Fa-f][0-9A-Fa-f]\)\{5\}'
base() { [ -e "$1" ] && basename "$(readlink -f "$1")"; }
props() {   # <object path> <interface>
    busctl --system --auto-start=no --timeout=3 --json=short call org.bluez "$1" \
        org.freedesktop.DBus.Properties GetAll s "$2" 2>/dev/null
}
hwdb() {    # <modalias> <VENDOR|MODEL>
    systemd-hwdb query "$1" 2>/dev/null | sed -n "s/^ID_$2_FROM_DATABASE=//p" | head -n1
}

tree=$(busctl --system --auto-start=no --timeout=3 --json=short call org.bluez / \
       org.freedesktop.DBus.ObjectManager GetManagedObjects 2>/dev/null) || tree=""
[ -n "$tree" ] || echo "noservice${T}1"

for h in /sys/class/bluetooth/hci*; do
    n=${h##*/}
    # connections are listed there too (hci0:12)
    case $n in *:*|*\*) continue ;; esac
    bus=$(base "$h/device/subsystem"); id="" maker="" model=""
    u=$(readlink -f "$h/device/..")
    if [ "$bus" = usb ] && [ -r "$u/idVendor" ]; then
        id=$(printf '%s:%s' "$(cat "$u/idVendor")" "$(cat "$u/idProduct")" | tr 'a-f' 'A-F')
        maker=$(hwdb "usb:v${id%:*}p${id#*:}" VENDOR); model=$(hwdb "usb:v${id%:*}p${id#*:}" MODEL)
    fi
    printf 'adapter\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$bus" "$id" "$(base "$h/device/driver")" "$maker" "$model" \
        "$(props "/org/bluez/$n" org.bluez.Adapter1 | sed "s/$MAC//g")"
done

for p in $(printf '%s\n' "$tree" | grep -o '"/org/bluez/hci[0-9]*/dev_[0-9A-F_]*"' | tr -d '"' | sort -u); do
    a=$(printf %s "${p##*/dev_}" | tr 'A-F_' 'a-f:')
    json=$(props "$p" org.bluez.Device1) || continue
    # found by a search, but not a device of this computer (neighbours): left out
    case $json in *'"Paired":{"type":"b","data":true}'*|*'"Trusted":{"type":"b","data":true}'*|*'"Connected":{"type":"b","data":true}'*) ;; *) continue ;; esac
    driver=""
    for d in /sys/bus/hid/devices/0005:*; do
        grep -qix "HID_UNIQ=$a" "$d/uevent" 2>/dev/null && { driver=$(base "$d/driver"); break; }
    done
    alias=$(printf '%s\n' "$json" | sed -n 's/.*"Modalias":{"type":"s","data":"\([^"]*\)".*/\1/p')
    printf 'device\t%s\t%s\t%s\t%s\n' "$(printf '"%s"' "$a" | cksum | cut -d' ' -f1)" "$driver" \
        "${alias:+$(hwdb "$alias" VENDOR)}" "$(printf '%s\n' "$json" | sed "s/$MAC//g")"
done

sh "$(dirname "$0")/batteries.sh" | sed "s/^/battery$T/"
exit 0
