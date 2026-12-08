#!/bin/sh
# SPDX-FileCopyrightText: 2026 Paderman
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Facts for the hardware information window, one per line: key<TAB>value…
#   hw-info.sh <PCI address>   a graphics card
#   hw-info.sh system          processor, memory, mainboard, drives, software
# Runs only when the window is opened. Needs no root rights and never prints
# serial numbers (some mainboards put serial-like strings into the vendor
# fields of the firmware tables – those fields are left out).

T=$(printf '\t')
r() { v=""; { read -r v < "$1"; } 2>/dev/null; printf '%s' "$v"; }
out() { [ -n "$2" ] && printf '%s\t%s\n' "$1" "$2"; }
trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

# PCIe link: "Gen 3 ×16" from "8.0 GT/s PCIe" and a width
gen() {
    case $1 in
        2.5*) echo 1 ;; 5.0*|5\ *) echo 2 ;; 8.0*|8\ *) echo 3 ;; 16.0*|16\ *) echo 4 ;;
        32.0*|32\ *) echo 5 ;; 64.0*|64\ *) echo 6 ;; *) echo "" ;;
    esac
}
link() {   # <device dir> <prefix: current|max>
    s=$(r "$1/$2_link_speed"); w=$(r "$1/$2_link_width")
    g=$(gen "$s")
    [ -n "$g" ] && [ -n "$w" ] && [ "$w" != 0 ] && echo "Gen $g ×$w"
}

# monitor name from the EDID (display descriptor 0xFC)
edidname() {
    od -An -tu1 -v "$1" 2>/dev/null | tr -s ' \n' '  ' | awk '{
        for (o = 55; o <= 109; o += 18)
            if ($(o) == 0 && $(o+1) == 0 && $(o+2) == 0 && $(o+3) == 252) {
                s = ""
                for (i = o + 5; i < o + 18; i++) { if ($(i) == 10) break; s = s sprintf("%c", $(i)) }
                sub(/[ ]+$/, "", s); print s; exit
            }
    }'
}

if [ "$1" = system ]; then
    m=$(grep -m1 '^model name' /proc/cpuinfo | cut -d: -f2-)
    out cpu "$(trim "$m")"
    c=$(grep -m1 '^cpu cores' /proc/cpuinfo | cut -d: -f2)
    out cores "$(trim "$c")$T$(nproc 2>/dev/null)"
    f=$(r /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq)
    [ -n "$f" ] && out cpumax "$((f / 1000))"
    mc=$(grep -m1 '^microcode' /proc/cpuinfo | cut -d: -f2)
    out microcode "$(trim "$mc")"
    out memory "$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)"
    out board "$(r /sys/class/dmi/id/board_name)"
    bv=$(r /sys/class/dmi/id/bios_version); bd=$(r /sys/class/dmi/id/bios_date)
    out bios "$bv$T$bd$T$(r /sys/class/dmi/id/bios_vendor)"
    for n in /sys/class/nvme/nvme*; do
        [ -e "$n/model" ] || continue
        s=0
        for ns in "$n"/nvme*n*; do [ -e "$ns/size" ] && { s=$(r "$ns/size"); break; }; done
        dev=$(readlink -f "$n/device")
        out nvme "$(trim "$(r "$n/model")")$T$(trim "$(r "$n/firmware_rev")")$T$((s / 2048))$T$(link "$dev" current)$T$(link "$dev" max)"
    done
    for b in /sys/block/sd*; do
        [ -e "$b/device/model" ] || continue
        [ "$(r "$b/removable")" = 1 ] && continue
        s=$(r "$b/size")
        v=$(trim "$(r "$b/device/vendor")"); [ "$v" = ATA ] && v=""
        out disk "$(trim "$v $(r "$b/device/model")")$T$(trim "$(r "$b/device/rev")")$T$((${s:-0} / 2048))$T$(r "$b/queue/rotational")"
    done
    if [ -r /etc/os-release ]; then
        p=$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '"')
        out distro "$p"
    fi
    out kernel "$(uname -r)"
    # from the session file – starting plasmashell --version would need a display
    pv=$(sed -n 's/^X-KDE-PluginInfo-Version=//p' /usr/share/wayland-sessions/plasma*.desktop \
         /usr/share/xsessions/plasma*.desktop 2>/dev/null | head -n1)
    out plasma "$pv"
    exit 0
fi

# connected monitors from their EDID: maker code and name, model name, year
# and week of manufacture, size in cm. Never the serial number (bytes 12–15
# and descriptor 0xFF are not read).
if [ "$1" = monitors ]; then
    for c in /sys/bus/pci/devices/*/drm/card*/card*-*; do
        [ "$(r "$c/status")" = connected ] || continue
        name=${c##*/}; name=${name#card*-}
        p=${c%/drm/*}; p=${p##*/}
        set -- $(od -An -tu1 -v "$c/edid" 2>/dev/null | tr -s ' \n' '  ' | awk '{
            if (NF < 128) exit
            id = $9 * 256 + $10
            a = int(id / 1024) % 32; b = int(id / 32) % 32; c = id % 32
            printf "%c%c%c %d %d %d %d\n", a + 64, b + 64, c + 64, $18 + 1990, $17, $22, $23
        }')
        [ $# -ge 5 ] || { out mon "$name$T$p"; continue; }
        maker=""
        [ -r /usr/share/hwdata/pnp.ids ] && maker=$(grep -m1 "^$1$T" /usr/share/hwdata/pnp.ids | cut -f2)
        out mon "$name$T$p$T$1$T$maker$T$(edidname "$c/edid")$T$2$T$3$T$4$T$5"
        # the whole EDID as hex for the details (range, colour depth, HDR) –
        # with the serial number (bytes 12–15) and serial/text descriptors
        # (0xFF, 0xFE) zeroed
        out edid "$name$T$(od -An -tu1 -v "$c/edid" 2>/dev/null | tr -s ' \n' '  ' | awk '{
            for (i = 13; i <= 16; i++) $i = 0
            for (o = 55; o <= 109; o += 18)
                if ($(o) == 0 && $(o+1) == 0 && ($(o+3) == 255 || $(o+3) == 254))
                    for (i = o + 5; i < o + 18; i++) $i = 0
            s = ""; for (i = 1; i <= NF; i++) s = s sprintf("%02x", $i); print s
        }')"
    done
    exit 0
fi

dev=$1
case $dev in ????:*) ;; *) dev=0000:$dev ;; esac
d=/sys/bus/pci/devices/$dev
[ -e "$d" ] || exit 1

# names from the PCI database
if command -v lspci >/dev/null 2>&1; then
    lspci -s "$dev" -vmm 2>/dev/null | while IFS="$T" read -r k v; do
        case $k in
            Vendor:) out vendor "$v" ;;
            Device:) out device "$v" ;;
            SVendor:) out board "$v" ;;
        esac
    done
fi
out ids "$(r "$d/vendor" | sed 's/^0x//'):$(r "$d/device" | sed 's/^0x//')"
drv=$(readlink "$d/driver" 2>/dev/null); drv=${drv##*/}
out driver "$drv"
out kernel "$(uname -r)"

vram=0
if [ "$drv" = nvidia ] && command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi -i "$dev" --format=csv,noheader,nounits \
        --query-gpu=name,driver_version,vbios_version,memory.total,clocks.max.gr,clocks.max.mem,power.default_limit,power.max_limit,power.limit 2>/dev/null |
    awk -F', *' 'NF >= 9 {
        printf "name\t%s\ndrvver\t%s\nvbios\t%s\nvram\t%s\nmaxclock\t%s\nmaxmem\t%s\npower\t%s\t%s\t%s\n", $1, $2, $3, $4, $5, $6, $9, $7, $8
    }'
    vram=$(nvidia-smi -i "$dev" --format=csv,noheader,nounits --query-gpu=memory.total 2>/dev/null)
    # a field of its own: older drivers do not know it and would fail the query above
    out cuda "$(nvidia-smi -i "$dev" --format=csv,noheader --query-gpu=compute_cap 2>/dev/null)"
elif [ -e "$d/mem_info_vram_total" ]; then          # amdgpu
    vram=$(( $(r "$d/mem_info_vram_total") / 1048576 ))
    out vram "$vram"
    out vbios "$(r "$d/vbios_version")"
    sc=$(tail -n1 "$d/pp_dpm_sclk" 2>/dev/null | awk '{ print $2 }' | tr -dc 0-9)
    mc=$(tail -n1 "$d/pp_dpm_mclk" 2>/dev/null | awk '{ print $2 }' | tr -dc 0-9)
    out maxclock "$sc"; out maxmem "$mc"
fi
# Vulkan: the version the driver offers, and the Mesa version (AMD/Intel);
# the device found by its vendor and device id
if command -v vulkaninfo >/dev/null 2>&1; then
    ven=$(( $(r "$d/vendor") )); did=$(( $(r "$d/device") ))
    timeout 3 vulkaninfo --summary 2>/dev/null | awk -v ven="$ven" -v did="$did" '
        function hex(s,   i, c, n) { n = 0; s = tolower(s); sub(/^0x/, "", s)
            for (i = 1; i <= length(s); i++) { c = index("0123456789abcdef", substr(s, i, 1)); if (!c) break; n = n * 16 + c - 1 }
            return n }
        /^GPU[0-9]+:/ { if (hit) exit; api = ""; v = -1; dv = -1; info = "" }
        $1 == "apiVersion" { api = $3 }
        $1 == "vendorID" { v = hex($3) }
        $1 == "deviceID" { dv = hex($3) }
        $1 == "driverInfo" { info = $0; sub(/^[^=]*= */, "", info) }
        v == ven && dv == did && api != "" && info != "" && !hit { hit = 1; printf "vulkan\t%s\nvkdriver\t%s\n", api, info }
    '
fi
# OpenGL and OpenGL ES, asked of this very card (eglinfo from mesa-utils, no
# window needed): Mesa picks the card by DRI_PRIME, glvnd the vendor library;
# NVIDIA's driver gives all its cards the same versions. If the answer comes
# from another card (software rendering, another maker) it is left out.
egljson() {
    for x in /etc/glvnd/egl_vendor.d/*"$1"*.json /usr/share/glvnd/egl_vendor.d/*"$1"*.json \
             /usr/local/share/glvnd/egl_vendor.d/*"$1"*.json; do
        [ -e "$x" ] && { echo "$x"; return; }
    done
}
if command -v eglinfo >/dev/null 2>&1; then
    prime=""
    if [ "$drv" = nvidia ]; then
        lib=$(egljson nvidia); want=NVIDIA
    else
        lib=$(egljson mesa); prime=pci-$(echo "$dev" | tr ':.' '__')
        case $(r "$d/vendor") in
            0x1002) want='AMD|Radeon' ;; 0x8086) want=Intel ;; 0x10de) want=NV ;; *) want=. ;;
        esac
    fi
    env ${lib:+__EGL_VENDOR_LIBRARY_FILENAMES=$lib} ${prime:+DRI_PRIME=$prime} \
        timeout 3 eglinfo -B -p surfaceless 2>/dev/null | awk -v want="$want" '
        function ver(s) { return match(s, /[0-9]+\.[0-9]+/) ? substr(s, RSTART, RLENGTH) : "" }
        /^OpenGL core profile renderer:/ && ren == "" { ren = $0; sub(/^[^:]*: */, "", ren) }
        /^OpenGL compatibility profile renderer:/ && ren == "" { ren = $0; sub(/^[^:]*: */, "", ren) }
        /^OpenGL core profile version:/ { core = $0; sub(/^[^:]*: */, "", core) }
        /^OpenGL compatibility profile version:/ { comp = $0; sub(/^[^:]*: */, "", comp) }
        /^OpenGL ES profile version:/ { es = $0; sub(/^[^:]*: *(OpenGL ES )?/, "", es) }
        END {
            if (ren == "" || ren ~ /llvmpipe|softpipe|swrast|lavapipe/ || ren !~ want) exit
            g = core != "" ? core : comp
            mesa = match(g, /Mesa [0-9]+(\.[0-9]+)*/) ? substr(g, RSTART + 5, RLENGTH - 5) : ""
            if (ver(g) != "") printf "opengl\t%s\t%s\t%s\n", ver(g), ver(es), mesa
        }'
fi
# OpenCL: every runtime that offers this card (clinfo), found by its PCI
# address; a runtime without that information counts when the card is the
# only graphics card of its maker. Nothing found: "none".
if command -v clinfo >/dev/null 2>&1; then
    ven=$(r "$d/vendor"); same=0
    for x in /sys/bus/pci/devices/*; do
        case $(r "$x/class") in 0x03*) [ "$(r "$x/vendor")" = "$ven" ] && same=$((same + 1)) ;; esac
    done
    timeout 5 clinfo --raw 2>/dev/null | awk -v pci="$dev" -v ven="$((ven))" -v alone="$([ "$same" = 1 ] && echo 1)" '
        function hex(s,   i, c, n) { n = 0; s = tolower(s); sub(/^0x/, "", s)
            for (i = 1; i <= length(s); i++) { c = index("0123456789abcdef", substr(s, i, 1)); if (!c) break; n = n * 16 + c - 1 }
            return n }
        { tag = $1; key = $2; val = $0; sub(/^[^ ]+ +[^ ]+ +/, "", val) }
        tag ~ /\/\*\]$/ && key == "CL_PLATFORM_NAME" { p = tag; sub(/\/.*/, "", p); plat[p] = val }
        tag !~ /\/\*\]$/ {
            if (!(tag in seen)) { seen[tag] = 1; order[++n] = tag }
            if (key == "CL_DEVICE_VERSION") version[tag] = val
            if (key == "CL_DEVICE_VENDOR_ID") vid[tag] = hex(val)
            if (key == "CL_DEVICE_TYPE" && val ~ /GPU/) gpu[tag] = 1
            if (key == "CL_DEVICE_PCI_BUS_INFO_KHR" || key == "CL_DEVICE_TOPOLOGY_AMD") bus[tag] = val
        }
        END {
            short = substr(pci, 6)
            for (i = 1; i <= n; i++) {
                t = order[i]; p = t; sub(/\/.*/, "", p)
                if (bus[t] != "") hit = index(bus[t], pci) || index(bus[t], short)
                else hit = alone && gpu[t] && vid[t] == ven
                if (hit && match(version[t], /[0-9]+\.[0-9]+/)) {
                    printf "opencl\t%s\t%s\n", substr(version[t], RSTART, RLENGTH), plat[p]; any = 1
                }
            }
            if (!any) print "opencl\tnone"
        }'
fi
# Intel graphics in the processor: clock range from the kernel driver
for c in "$d"/drm/card*; do
    if [ -e "$c/gt_RP0_freq_mhz" ]; then
        out clockrange "$(r "$c/gt_RPn_freq_mhz")$T$(r "$c/gt_RP0_freq_mhz")"; out shared 1; break
    elif [ -e "$d/tile0/gt0/freq0/rp0_freq" ]; then
        g=$d/tile0/gt0/freq0
        out clockrange "$(r "$g/rpn_freq")$T$(r "$g/rp0_freq")"; out shared 1; break
    fi
done

# PCIe link of the card and of the slot it sits in
if [ -e "$d/max_link_width" ]; then
    cur=$(link "$d" current)
    [ -n "$cur" ] && out pcie "$cur$T$(link "$d" max)$T$(link "$(readlink -f "$d/..")" max)"
fi
# PCIe transmission errors since the start: replays (a packet sent again after
# a fault on the line – NVIDIA through nvidia-smi, AMD through pcie_replay_count)
# and the errors the kernel counts (AER: corrected, not correctable); all
# readable without root. Fields: replays, rollovers, corrected, not correctable
rp=""
if [ "$drv" = nvidia ] && command -v nvidia-smi >/dev/null 2>&1; then
    rp=$(nvidia-smi -q -i "$dev" 2>/dev/null | awk -F': *' '
        /Replays Since Reset/ && r == "" { r = $2 }
        /Replay Number Rollovers/ && o == "" { o = $2 }
        END { if (r ~ /^[0-9]+$/) printf "%s\t%s", r, (o ~ /^[0-9]+$/ ? o : "") }')
elif [ -e "$d/pcie_replay_count" ]; then
    rp="$(r "$d/pcie_replay_count")$T"
fi
aer() { awk -v k="$2" '$1 == k { print $2; exit }' "$d/$1" 2>/dev/null; }
cor=$(aer aer_dev_correctable TOTAL_ERR_COR)
nf=$(aer aer_dev_nonfatal TOTAL_ERR_NONFATAL); fa=$(aer aer_dev_fatal TOTAL_ERR_FATAL)
unc=""; [ -n "$nf$fa" ] && unc=$(( ${nf:-0} + ${fa:-0} ))
[ -n "$rp$cor$unc" ] && out pcierr "${rp:-$T}$T$cor$T$unc"

# Resizable BAR: the largest memory window of the card covers all of its memory.
# Also: the largest size the card offers (resourceN_resize, a bit mask of
# 2^n MiB; readable without root), whether the system starts with UEFI and
# whether the window lies above 4 GiB ("Above 4G Decoding") – so the window
# can say why it is off.
if [ "${vram:-0}" -gt 0 ] 2>/dev/null; then
    bar=0; idx=0; i=0; addr=0
    while read -r a b _; do
        if [ "$((b))" -gt 0 ] 2>/dev/null; then
            s=$(( (b - a + 1) / 1048576 ))
            [ "$s" -gt "$bar" ] && { bar=$s; idx=$i; addr=$((a)); }
        fi
        i=$((i + 1))
    done < "$d/resource"
    if [ "$bar" -gt 0 ]; then
        mask=$(r "$d/resource${idx}_resize"); can=0
        if [ -n "$mask" ]; then
            m=$((0x${mask#0x})); n=0
            while [ "$m" -gt 0 ]; do [ $((m & 1)) = 1 ] && can=$((1 << n)); m=$((m >> 1)); n=$((n + 1)); done
        fi
        uefi=0; [ -d /sys/firmware/efi ] && uefi=1
        above=0; [ "$addr" -ge 4294967296 ] && above=1
        out rebar "$([ "$bar" -ge "$vram" ] && echo 1 || echo 0)$T$bar$T$can$T$uefi$T$above"
    fi
fi

# display outputs and connected monitors
for c in "$d"/drm/card*/card*-*; do
    [ -e "$c/status" ] || continue
    name=${c##*/}; name=${name#card*-}
    st=$(r "$c/status")
    if [ "$st" = connected ]; then
        out output "$name${T}1$T$(edidname "$c/edid")$T$(head -n1 "$c/modes" 2>/dev/null)"
    else
        out output "$name${T}0"
    fi
done
exit 0
