#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
# Prints the size of a folder in GiB (two decimals), without other file systems
# mounted below it.
# Usage: folder-size.sh <folder>
#
# A tile asks every second or two; how often the folder is really counted depends
# on the disk and on how long counting took the last time:
#   SSD, memory:       after 20 times that duration, 10 s to 5 min
#   hard disk:         likewise, but 5 min to 1 h, and only if something was
#                      written to the disk since – an idle disk is not woken up
#   network, unknown:  likewise, 5 min to 1 h
# In between the last result is printed again. It is kept per folder in
# XDG_RUNTIME_DIR: "<GiB> <seconds to wait> <sectors written, - = not looked at>"

dir=$1
[ -d "$dir" ] || exit 1
state=${XDG_RUNTIME_DIR:-/tmp}/hardwaretiles-folder-$(id -u)-$(printf %s "$dir" | cksum | cut -d' ' -f1)

size="" wait=0 written=-
[ -r "$state" ] && read -r size wait written < "$state"
now=$(date +%s)
if [ -n "$size" ]; then
    age=$((now - $(stat -c %Y "$state")))
    # a negative age: the clock was set back
    [ "$age" -ge 0 ] && [ "$age" -lt "$wait" ] && { echo "$size"; exit 0; }
fi

# the disk below the folder; none for tmpfs and network file systems
src=$(df --output=source "$dir" | tail -n 1)
sectors=-
min=300 max=3600
case $src in
    /dev/*)
        dev=$(basename "$(readlink -f "$src")")
        # a partition has no queue folder of its own, its disk (one up) has
        sys=$(readlink -f "/sys/class/block/$dev")
        rota=$(cat "$sys/queue/rotational" 2>/dev/null || cat "$sys/../queue/rotational" 2>/dev/null)
        case $rota in
            0) min=10 max=300 ;;
            1) sectors=$(awk '{ print $7 }' "$sys/stat" 2>/dev/null)
               sectors=${sectors:--} ;;
        esac ;;
    tmpfs) min=10 max=300 ;;
esac

if [ -n "$size" ] && [ "$sectors" != - ] && [ "$sectors" = "$written" ]; then
    touch "$state"      # nothing written: look again after the same time
    echo "$size"
    exit 0
fi

start=$(date +%s%N)
kib=$(du -sxk "$dir/" 2>/dev/null | cut -f1)
[ -n "$kib" ] || exit 1
ms=$((($(date +%s%N) - start) / 1000000))
wait=$((ms * 20 / 1000))
[ "$wait" -gt "$max" ] && wait=$max
[ "$wait" -lt "$min" ] && wait=$min
size=$(LC_ALL=C awk -v k="$kib" 'BEGIN { printf "%.2f", k / 1048576 }')
echo "$size $wait $sectors" > "$state.$$" && mv -f "$state.$$" "$state"
echo "$size"
