#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
# Batteries known to UPower: controllers, mice, keyboards, headsets, laptops.
# One tab separated line per device:
#   <id> <type> <percent> <state> <level> <driver> <lights> <power> <since> <model as JSON string>
#   id     checksum of the serial number (for Bluetooth devices their address) –
#          the same after every reconnect; the number itself is not handed on
#   type   UPower device type (2 laptop battery, 5 mouse, 6 keyboard, 12 controller …)
#   state  1 charging, 2 discharging, 4 full, 5 waiting to be charged, 0 unknown
#   level  1 = the percentage is exact; otherwise the device only knows steps:
#          3 low, 4 critical, 6 normal, 7 high, 8 full
#   lights what a controller shows, from the kernel: "0100" = second of four player
#          lights is on, "#000040" = colour of the light bar, both joined with ";",
#          - = none
#   power  two letters from the kernel: C charging, F full and still on the cable,
#          D running on battery, - unknown; then B Bluetooth, U USB, - unknown
#   since  when the percentage last changed or was reported anew after connecting
#          (seconds since 1970, from UPower's history), - = unknown
# Exit code 1: UPower does not answer.

UP=org.freedesktop.UPower
list=$(busctl --system --timeout=3 call $UP /org/freedesktop/UPower $UP EnumerateDevices 2>/dev/null) || exit 1

# lights <kernel name of the battery>
lights() {
    pl="" r="" g="" b="" on=1
    for l in "/sys/class/power_supply/$1/device/leds"/*; do
        [ -r "$l/brightness" ] || continue
        read -r v < "$l/brightness" || continue
        case ${l##*/} in
            # PS3; PS5 and Nintendo; Wii
            *::sony[1-4]|*:player-[1-9]|*:p[0-3]) [ "$v" -gt 0 ] && pl=${pl}1 || pl=${pl}0 ;;
            # PS4: one entry per colour and a main switch
            *:red) r=$v ;; *:green) g=$v ;; *:blue) b=$v ;; *:global) on=$v ;;
            # PS5: all colours in one entry
            *:rgb:indicator)
                on=$v
                [ "$(cat "$l/multi_index" 2>/dev/null)" = "red green blue" ] && read -r r g b < "$l/multi_intensity" ;;
        esac
    done
    bar=""
    [ -n "$r" ] && [ -n "$g" ] && [ -n "$b" ] && [ "$on" -gt 0 ] && [ $((r + g + b)) -gt 0 ] && bar=$(printf '#%02x%02x%02x' "$r" "$g" "$b")
    out=$pl${pl:+${bar:+;}}$bar
    printf %s "${out:--}"
}

# power <kernel name of the battery>
power() {
    s=- c=-
    d=/sys/class/power_supply/$1
    if [ -r "$d/status" ]; then
        read -r st < "$d/status"
        case $st in
            Charging) s=C ;;
            # the general HID driver says "Discharging" for every device that does not
            # report charging (many keyboards), also while it is on the cable
            Discharging) case $1 in hid-*) ;; *) s=D ;; esac ;;
            Full) case $1 in hid-*) ;; *) s=F ;; esac ;;
        esac
        # bus number of the HID device. 0003 also stands for the USB receiver of a
        # wireless mouse: only said for controllers, which have a cable
        case $(basename "$(readlink -f "$d/device")") in
            0005:*) c=B ;;
            0003:*) case $1 in ps-controller-*|sony_controller_*|nintendo_*) c=U ;; esac ;;
        esac
    fi
    printf %s "$s$c"
}

# since <object path> <percentage>: start of the newest run of entries with this
# value. The history is newest first: [time,value,state],…; a reconnect puts a 0
# in between. The last number of the call is the most entries wanted – with
# fewer UPower would average them.
since() {
    busctl --system --timeout=3 --json=short call $UP "$1" $UP.Device GetHistory suu charge 604800 1000 2>/dev/null |
        grep -o '\[[0-9][^][]*\]' | tr -d '[]' | LC_ALL=C awk -F, -v p="$2" '
            { d = $2 - p; if (d > 0.01 || d < -0.01) exit; t = $1 }
            END { print t ? t : "-" }'
}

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
        *sony_controller_battery*) driver=sony ;;
        *) driver=- ;;
    esac
    name=${native#\"}; name=${name%\"}
    case $name in
        /org/bluez/*) pw=-B ;;
        *) pw=$(power "${name##*/}") ;;
    esac
    # laptop batteries change all the time and are never out of date
    [ "$type" = 2 ] && t=- || t=$(since "$p" "$percent")
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$type" "$percent" "$state" "$level" "$driver" "$(lights "${name##*/}")" "$pw" "$t" "$model"
done
exit 0
