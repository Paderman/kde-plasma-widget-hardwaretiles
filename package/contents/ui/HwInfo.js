.pragma library
.import "Hardware.js" as Hardware
.import "Battery.js" as Battery

// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

// Rows of the hardware information window from the output of hw-info.sh.
// Everything here is plain data -> [{label, value}], so it can be tested
// without Plasma. `fmt` holds the number formatting of the QML side:
// { num(value, decimals), translate(i18n) }.

var _tr = null;
function tr(s) {
    var a = Array.prototype.slice.call(arguments, 1);
    if (_tr) return _tr.apply(null, [s].concat(a));
    for (var i = 0; i < a.length; ++i) s = s.split("%" + (i + 1)).join(String(a[i]));
    return s;
}
// numbers that are no amounts (years, pixels) go to tr() as strings: KDE's
// i18n formats number arguments itself ("2,022")
var _num = function (v, d) { return Number(v).toFixed(d || 0); };
var _date = function (y, m, d) { return y + "-" + (m < 10 ? "0" : "") + m + "-" + (d < 10 ? "0" : "") + d; };
// one decimal only where it says something: 62.5 GiB, but 24 GiB, 2 TB
function round1(v) { return _num(v, Math.abs(v - Math.round(v)) < 0.05 ? 0 : 1); }

// "key<TAB>a<TAB>b" lines -> { key: [[a, b], …] }
function parse(text) {
    var f = {};
    String(text || "").split("\n").forEach(function (l) {
        var p = l.split("\t");
        if (p.length < 2 || !p[0]) return;
        (f[p[0]] = f[p[0]] || []).push(p.slice(1));
    });
    return f;
}
function one(f, k, i) { return f[k] && f[k][0] && f[k][0][i || 0] ? String(f[k][0][i || 0]) : ""; }

// MiB -> "10 GiB" / "256 MiB"
function mib(v) {
    v = Number(v) || 0;
    if (v >= 1024) return round1(v / 1024) + " GiB";
    return _num(v, 0) + " MiB";
}
// MiB of a drive -> decimal size as on the box ("2 TB", "512 GB")
function driveSize(v) {
    var b = (Number(v) || 0) * 1048576;
    if (b >= 1e12) return round1(b / 1e12) + " TB";
    return _num(b / 1e9, 0) + " GB";
}
function watts(v) { return _num(Math.round(Number(v) || 0), 0) + " W"; }

function setup(fmt) {
    _tr = fmt && fmt.translate ? fmt.translate : null;
    if (fmt && fmt.num) _num = fmt.num;
    if (fmt && fmt.date) _date = fmt.date;
}

// a graphics card
function gpuRows(text, fmt) {
    setup(fmt);
    var f = parse(text), rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: v }); }
    var n = Hardware.gpuNames(one(f, "vendor"), one(f, "device"), one(f, "board"));
    var m = one(f, "device").match(/^(.*?)\s*\[(.+)\]\s*$/);
    add(tr("Model"), one(f, "name") || n.name);
    add(tr("Chip"), m ? m[1] : "");
    var board = one(f, "board");
    add(tr("Card made by"), board && Hardware.shortVendor(board) !== Hardware.shortVendor(one(f, "vendor")) ? board : "");
    add(tr("Device ID"), one(f, "ids"));
    var drv = one(f, "driver");
    // Mesa (the graphics driver of AMD and Intel cards in user space) with its version
    // (from Vulkan, else from OpenGL)
    var mesa = (one(f, "vkdriver").match(/^Mesa (\d+(\.\d+)*)/) || [])[1] || one(f, "opengl", 2);
    if (drv) add(tr("Driver"), drv + (one(f, "drvver") ? " " + one(f, "drvver") : "") + (mesa ? " · Mesa " + mesa : "")
                              + (!one(f, "drvver") && one(f, "kernel") ? " (" + tr("Linux kernel %1", one(f, "kernel")) + ")" : ""));
    add(tr("Graphics BIOS"), one(f, "vbios"));
    if (one(f, "vram")) add(tr("Video memory"), mib(one(f, "vram")));
    else if (one(f, "shared")) add(tr("Video memory"), tr("Uses part of the main memory"));
    if (one(f, "maxclock")) add(tr("Highest GPU clock"), _num(one(f, "maxclock"), 0) + " MHz");
    // Intel: the same row as the other cards' highest clock, so the comparison table
    // puts them side by side; the lowest clock after it
    else if (one(f, "clockrange"))
        add(tr("Highest GPU clock"), _num(one(f, "clockrange", 1), 0) + " MHz · "
                                     + tr("lowest %1 MHz", _num(one(f, "clockrange", 0), 0)));
    if (one(f, "maxmem")) add(tr("Highest memory clock"), _num(one(f, "maxmem"), 0) + " MHz");
    var vk = one(f, "vulkan").match(/^(\d+)\.(\d+)/);
    if (vk) add(tr("Vulkan"), vk[1] + "." + vk[2]);
    if (one(f, "opengl"))
        add(tr("OpenGL"), one(f, "opengl") + (one(f, "opengl", 1) ? " · " + tr("OpenGL ES %1", one(f, "opengl", 1)) : ""));
    // OpenCL: every runtime that offers the card, or none installed
    if (one(f, "opencl") === "none") add(tr("OpenCL"), tr("No OpenCL driver installed"));
    else add(tr("OpenCL"), (f.opencl || []).map(function (c) {
        return c[0] + (c[1] ? " (" + c[1] + ")" : "");
    }).join(" · "));
    add(tr("CUDA compute capability"), one(f, "cuda").trim());
    if (one(f, "power")) {
        var p = f.power[0];
        var t = watts(p[0]);
        if (p[1] && Math.round(p[1]) !== Math.round(p[0])) t += " · " + tr("default %1", watts(p[1]));
        if (p[2] && Math.round(p[2]) > Math.round(p[0])) t += " · " + tr("can be raised to %1", watts(p[2]));
        add(tr("Power limit"), t);
    }
    if (one(f, "pcie")) {
        var l = f.pcie[0];
        var lt = l[0];
        var extra = [];
        if (l[1] && l[1] !== l[0]) extra.push(tr("card can do %1", l[1]));
        if (l[2] && l[2] !== l[1]) extra.push(tr("slot can do %1", l[2]));
        add(tr("PCIe link"), lt + (extra.length ? " (" + extra.join(", ") + ")" : ""));
    }
    // transmission errors since the start: replays (packets sent again), the
    // kernel's corrected and not correctable errors
    if (f.pcierr) {
        var pe = f.pcierr[0].map(function (x) { return x === "" ? -1 : Number(x) || 0; });
        var errs = [];
        if (pe[0] > 0) errs.push(tr("sent again: %1", pe[0]) + (pe[1] > 0 ? " (" + tr("counter ran over %1 times", pe[1]) + ")" : ""));
        if (pe[2] > 0) errs.push(tr("corrected: %1", pe[2]));
        if (pe[3] > 0) errs.push(tr("not correctable: %1", pe[3]));
        add(tr("PCIe errors since the start"), errs.length ? errs.join(" · ") : tr("None"));
        if (errs.length)
            // a label of its own: the comparison table joins rows of the same label
            add(tr("PCIe hint"), tr("A few are harmless. If the numbers keep growing, check that the card sits firmly in the slot and any riser cable – or set the PCIe generation of the slot one step lower in the mainboard BIOS."));
    }
    if (one(f, "rebar")) {
        var rb = f.rebar[0];
        var on = rb[0] === "1";
        // the window is a power of two: 16 GiB for a 10 GiB card – say that it covers all
        var larger = Number(rb[1]) > (Number(one(f, "vram")) || 0) && one(f, "vram");
        add(tr("Resizable BAR"), on ? tr("On") + " · " + (larger ? tr("window %1, covers all of the video memory", mib(rb[1])) : mib(rb[1]))
                                    : tr("Off – the processor sees %1 of the video memory at a time", mib(rb[1])));
        if (!on) add(tr("Hint"), rebarHint(Number(rb[1]) || 0, Number(rb[2]) || 0, rb[3], rb[4]));
    }
    var outs = f.output || [];
    outs.filter(function (o) { return o[1] === "1"; }).forEach(function (o) {
        // one label for every output, so the comparison table puts the monitors of
        // all cards in one row; the output follows the name
        var res = (o[3] || "").replace(/^(\d+)x(\d+)$/, "$1 × $2");
        add(tr("Monitor"), [o[2] || tr("connected"), res, o[0]].filter(function (x) { return !!x; }).join(" · "));
    });
    var free = outs.filter(function (o) { return o[1] !== "1"; }).map(function (o) { return o[0]; });
    if (free.length) add(tr("Free outputs"), free.join(", "));
    return rows;
}

// ---- the "Tests" tab: results of gpu-speedtest.py for one card (rates in MB/s);
// empty text = not measured yet. opts: { before: lines of the run before,
// running: the test running now, waiting: [tests still to run] } – while a run
// goes on, each test has its row: measuring, waiting or its result; the value
// of the run before follows in brackets
function testRows(text, fmt, opts) {
    setup(fmt);
    opts = opts || {};
    var f = parse(text), b = parse(opts.before || ""), rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: keepTogether(v) }); }
    function gbs(v) { v = (Number(v) || 0) / 1000; return _num(v, v >= 100 ? 0 : 1) + " GB/s"; }
    var busy = !!opts.running;
    if (!String(text || "").trim() && !busy) {
        add(tr("Result"), tr("Not measured yet"));
        return rows;
    }
    if (one(f, "ERR")) {
        var why = one(f, "ERR");
        add(tr("Result"), why === "nocuda" ? tr("Not possible: the CUDA library of the NVIDIA driver (libcuda) is missing")
                        : why === "nomemory" ? tr("Not possible: not enough free memory")
                        : tr("Not possible with this card"));
    }
    var link = one(f, "LINK") ? f : b;
    // on paper: what the link of card and slot allows per direction – packet
    // headers and flow control leave about 70–85 % of it in practice
    // (Gen 3 ×16: 15.8 GB/s, measured 12–13 GB/s)
    if (one(link, "LINK"))
        add(tr("Theoretical maximum"), tr("%1 per direction (Gen %2 ×%3)", gbs(one(link, "LINK")), one(link, "LINK", 1), one(link, "LINK", 2))
                                       // xgettext:no-javascript-format
                                       + " – " + tr("in practice 70–85 % of it are usual"));
    var top = Number(one(link, "LINK")) || 0;
    function rate(v) {
        v = Number(v) || 0;
        // xgettext:no-javascript-format
        return gbs(v) + (top ? " (" + tr("%1 % of the maximum", _num(Math.round(v * 100 / top), 0)) + ")" : "");
    }
    var row = progressRow(f, b, opts, add);
    row("H2D", tr("Main memory → card"), rate, gbs);
    row("D2H", tr("Card → main memory"), rate, gbs);
    row("BIDI", tr("Both directions at once"), function (v) { return tr("each %1", rate(v)); }, function (v) { return tr("each %1", gbs(v)); });
    row("VRAM", tr("Copy within the video memory"), function (v) { return tr("%1 (read + write)", gbs(v)); }, gbs);
    return rows;
}

// numbers stay with their unit and ranges stay whole when a line wraps:
// "65–80 %", "35.6 GB/s", "Gen 3 ×16" (no-break space, word joiner after the dash)
function keepTogether(v) {
    return String(v).replace(/(\d) (%|GB\/s|MB\/s|×)/g, "$1\u00a0$2")
                    .replace(/(\d)–(\d)/g, "$1–\u2060$2")
                    .replace(/(Gen) (\d)/g, "$1\u00a0$2");
}

// one row of a test while a run goes on: the result, measuring or waiting,
// followed by the value of the run before in brackets
function progressRow(f, b, opts, add) {
    var waiting = opts.waiting || [];
    return function (k, label, show, showBefore) {
        var was = one(b, k) ? " (" + tr("before: %1", showBefore(one(b, k))) + ")" : "";
        if (one(f, k)) add(label, show(one(f, k)) + was);
        else if (opts.running === k) add(label, tr("Measuring …") + was);
        else if (waiting.indexOf(k) >= 0) add(label, tr("Waiting") + was);
    };
}

// ---- the "Tests" tab: results of ram-speedtest.py (rates in MB/s), opts as
// for testRows. Always ends with where to look for memory errors.
function ramRows(text, fmt, opts) {
    setup(fmt);
    opts = opts || {};
    var f = parse(text), b = parse(opts.before || ""), rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: keepTogether(v) }); }
    function gbs(v) { v = (Number(v) || 0) / 1000; return _num(v, v >= 100 ? 0 : 1) + " GB/s"; }
    if (!String(text || "").trim() && !opts.running) add(tr("Result"), tr("Not measured yet"));
    else {
        if (one(f, "ERR"))
            add(tr("Result"), one(f, "ERR") === "nomemory" ? tr("Not possible: not enough free memory") : tr("Not possible"));
        var lim = one(f, "LIMIT") ? f : b;
        var top = Number(one(lim, "LIMIT")) || 0;
        if (top) {
            var kind = one(lim, "LIMIT", 1) + "-" + one(lim, "LIMIT", 2), ch = Number(one(lim, "LIMIT", 3));
            // on paper: transfers per second × 8 bytes × channels – refresh, commands
            // and row changes leave about 65–80 % of it in practice
            add(tr("Theoretical maximum"), (ch === 1 ? tr("%1 (%2, one channel)", gbs(top), kind)
                                                     : tr("%1 (%2, %3 channels)", gbs(top), kind, String(ch)))
                                           // xgettext:no-javascript-format
                                           + " – " + tr("in practice 65–80 % of it are usual"));
        }
        // extra: said before the share, in the same brackets
        function rate(v, extra) {
            v = Number(v) || 0;
            // xgettext:no-javascript-format
            var parts = (extra ? [extra] : []).concat(top ? [tr("%1 % of the maximum", _num(Math.round(v * 100 / top), 0))] : []);
            return gbs(v) + (parts.length ? " (" + parts.join(", ") + ")" : "");
        }
        var row = progressRow(f, b, opts, add);
        row("READ", tr("Read"), function (v) { return rate(v); }, gbs);
        row("WRITE", tr("Write"), function (v) { return rate(v); }, gbs);
        row("COPY", tr("Copy"), function (v) { return rate(v, tr("read + write")); }, gbs);
    }
    add(tr("Memory errors"), tr("This test only measures the speed. Errors are found only by a test that has the memory for itself, e.g. memtest86+ from the boot menu."));
    return rows;
}

// ---- the "Tests" tab: results of cpu-speedtest.py, opts as for testRows
function cpuRows(text, fmt, opts) {
    setup(fmt);
    opts = opts || {};
    var f = parse(text), b = parse(opts.before || ""), rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: keepTogether(v) }); }
    function mbs(v) { return _num(Number(v) || 0, 0) + " MB/s"; }
    function mhz(v) { return _num(Number(v) || 0, 0) + " MHz"; }
    if (!String(text || "").trim() && !opts.running) {
        add(tr("Result"), tr("Not measured yet"));
        return rows;
    }
    if (one(f, "ERR")) add(tr("Result"), tr("Not possible"));
    var row = progressRow(f, b, opts, add);
    var single = Number(one(f, "SINGLE")) || 0;
    row("SINGLE", tr("One core"), function (v) {
        return mbs(v) + (Number(one(f, "SINGLE", 1)) ? " (" + tr("at %1", mhz(one(f, "SINGLE", 1))) + ")" : "");
    }, mbs);
    row("MULTI", tr("All cores"), function (v) {
        var x = single ? Number(v) / single : 0;
        return mbs(v) + (x ? " (" + tr("%1 × one core", _num(x, 1)) + ")" : "");
    }, mbs);
    if (one(f, "MULTI")) {
        var m = f.MULTI[0];
        var top = Number(one(f, "INFO")) || 0;
        // the highest clock is the one of a single core; under load on all cores
        // a lower one is normal
        if (Number(m[1])) add(tr("Clock under load"), tr("%1 on average on all cores", mhz(m[1]))
                                                   + (top ? " (" + tr("highest %1 on one core", mhz(top)) + ")" : ""));
        if (m[3] !== "" && m[3] !== undefined)
            add(tr("Temperature under load"), m[2] !== "" ? tr("from %1 to %2 °C", m[2], m[3]) : tr("up to %1 °C", m[3]));
        if (m[4] !== "" && m[4] !== undefined)
            add(tr("Slowed down for heat"), Number(m[4]) > 0 ? tr("%1 times – check the cooler and the thermal paste", m[4]) : tr("No"));
    }
    return rows;
}

// ---- the "Tests" tab: the network. local: lines of net-test.py LOCAL (shown
// always), text: of LAT, DOWN and UP (on request), opts as for testRows
function netRows(local, text, fmt, opts) {
    setup(fmt);
    opts = opts || {};
    var l = parse(local), f = parse(text), b = parse(opts.before || ""), rows = [];
    function add(lb, v) { if (v) rows.push({ label: lb, value: keepTogether(v) }); }
    function mbit(v) {
        v = Number(v) || 0;
        return v >= 1000 ? _num(v / 1000, v % 1000 ? 1 : 0) + " Gbit/s" : _num(v, 0) + " Mbit/s";
    }
    if (one(l, "ERR")) add(tr("Connection"), tr("No connection to a network"));
    if (one(l, "IFACE")) {
        var i = l.IFACE[0];
        if (i[1] === "wifi") {
            var w = (l.WIFI || [[]])[0];
            var parts = [tr("Wi-Fi")];
            var fq = Number(w[2]) || 0;
            if (fq) parts.push(fq >= 5925 ? "6 GHz" : fq >= 4900 ? "5 GHz" : _num(2.4, 1) + " GHz");
            if (Number(w[0])) parts.push(mbit(w[0]));
            add(tr("Connection"), parts.join(" · ") + " (" + i[0] + ")");
            var sg = Number(w[1]);
            if (w[1] !== "" && w[1] !== undefined)
                add(tr("Signal"), _num(sg, 0) + " dBm (" + (sg >= -55 ? tr("very good") : sg >= -67 ? tr("good")
                                                           : sg >= -75 ? tr("fair") : tr("weak")) + ")");
        } else {
            var p = [tr("Cable")];
            if (Number(i[2])) p.push(mbit(i[2]));
            if (i[3] === "full") p.push(tr("full duplex"));
            else if (i[3] === "half") p.push(tr("half duplex"));
            add(tr("Connection"), p.join(" · ") + " (" + i[0] + ")");
        }
    }
    if (one(l, "GW") !== undefined && l.GW) {
        var g = l.GW[0];
        add(tr("Latency to the router"), g[0] ? _num(Number(g[0]), Number(g[0]) < 1 ? 2 : Number(g[0]) < 10 ? 1 : 0) + " ms"
                                               + (Number(g[1]) > 0 ? " (" + tr("%1 % lost", g[1]) + ")" : "")
                                             : tr("No answer"));
    }
    if (!String(text || "").trim() && !opts.running) {
        add(tr("Internet"), tr("Not measured yet"));
        return rows;
    }
    if (one(f, "ERR")) add(tr("Internet"), tr("Not reachable"));
    function ms(v) { return _num(Number(v) || 0, 0) + " ms"; }
    var row = progressRow(f, b, opts, add);
    row("LAT", tr("Latency to the internet"), ms, ms);
    row("DOWN", tr("Download"), mbit, mbit);
    row("UP", tr("Upload"), mbit, mbit);
    return rows;
}

// why Resizable BAR is off: bar/can in MiB (can 0 = unknown), uefi/above "1"/"0"/""
function rebarHint(bar, can, uefi, above) {
    if (can > 0 && can <= bar)
        return tr("The card itself does not offer a larger window – a newer graphics BIOS from the card maker may add Resizable BAR.");
    var t = can > 0 ? tr("The card can use up to %1.", mib(can)) + " " : "";
    // many mainboards have the switch twice: a shortcut in the simple view and
    // the single options in a submenu, which can override the shortcut
    var twice = " " + tr("Many mainboards have these options twice: a switch in the simple view and the single options in a submenu (often Advanced → PCI Subsystem Settings). Both must allow it – “Auto” counts as on.");
    if (uefi === "0")
        return t + tr("The system starts in the old BIOS mode (CSM). Resizable BAR needs UEFI: switch off CSM in the mainboard BIOS and start the system in UEFI mode.");
    if (above === "0")
        return t + tr("“Above 4G Decoding” is off. Switch it on in the mainboard BIOS, together with “Re-Size BAR Support”, and switch off CSM.") + twice;
    if (above !== "1")
        return t + tr("To switch it on: “Above 4G Decoding” and “Re-Size BAR Support” on and CSM off in the mainboard BIOS.") + twice;
    return t + tr("“Above 4G Decoding” is on. If “Re-Size BAR Support” is on as well, CSM is probably still enabled – Resizable BAR only works with CSM switched off (in the mainboard BIOS, often under Boot).") + twice;
}

// common names of aspect ratios
function aspect(w, h) {
    if (!w || !h) return "";
    if (w < h) { var t = w; w = h; h = t; }
    var r = w / h, best = "", diff = 1;
    [["4:3", 4 / 3], ["5:4", 5 / 4], ["16:10", 16 / 10], ["16:9", 16 / 9], ["21:9", 64 / 27], ["32:9", 32 / 9]]
        .forEach(function (a) { var d = Math.abs(r - a[1]) / a[1]; if (d < diff) { diff = d; best = a[0]; } });
    return diff < 0.04 ? best : "";
}

// facts from an EDID (hex): input, colour depth, refresh range, gamma, HDR,
// colour space, HDMI variable refresh rate. Only what the monitor reports.
function edidFacts(hex) {
    var b = [];
    for (var i = 0; i + 1 < (hex || "").length; i += 2) b.push(parseInt(hex.substr(i, 2), 16));
    var f = {};
    if (b.length < 128 || b[0] !== 0 || b[1] !== 255) return f;
    f.digital = (b[20] & 0x80) !== 0;
    if (f.digital && b[18] === 1 && b[19] >= 4) {   // EDID 1.4: depth and interface
        f.depth = [0, 6, 8, 10, 12, 14, 16, 0][(b[20] >> 4) & 7];
        f.iface = { 1: "DVI", 2: "HDMI", 3: "HDMI", 4: "MDDI", 5: "DisplayPort" }[b[20] & 15] || "";
    }
    if (b[23] !== 255) f.gamma = (b[23] + 100) / 100;
    for (var o = 54; o <= 108; o += 18) {
        if (b[o] === 0 && b[o + 1] === 0 && b[o + 3] === 0xFD) {   // display range limits
            var fl = b[o + 4];
            f.vmin = b[o + 5] + (fl & 1 ? 255 : 0);
            f.vmax = b[o + 6] + (fl & 2 ? 255 : 0);
        }
    }
    // CTA-861 extensions: data block collection up to the first detailed timing
    for (var x = 128; x + 127 < b.length; x += 128) {
        if (b[x] !== 0x02) continue;
        var end = x + (b[x + 2] || 4), p = x + 4;
        while (p < end && p < x + 127) {
            var tag = b[p] >> 5, len = b[p] & 31;
            if (tag === 7 && len >= 2) {
                var et = b[p + 1];
                if (et === 5 && (b[p + 2] & 0xE0)) f.bt2020 = true;           // colorimetry
                if (et === 6) {                                              // HDR static metadata
                    var eotf = b[p + 2];
                    f.hdr = [];
                    if (eotf & 4) f.hdr.push("HDR10");
                    if (eotf & 8) f.hdr.push("HLG");
                    if (len >= 4 && b[p + 4]) f.maxLum = 50 * Math.pow(2, b[p + 4] / 32);
                    if (len >= 6 && f.maxLum) f.minLum = f.maxLum * Math.pow(b[p + 6] / 255, 2) / 100;
                }
            }
            // HDMI Forum block (HDMI 2.x): range of the variable refresh rate
            if (tag === 3 && len >= 10 && b[p + 1] === 0xD8 && b[p + 2] === 0x5D && b[p + 3] === 0xC4) {
                var vmin = b[p + 9] & 0x3F, vmax = ((b[p + 9] & 0xC0) << 2) | b[p + 10];
                if (vmin && vmax > vmin) { f.vrrMin = vmin; f.vrrMax = vmax; }
            }
            p += len + 1;
        }
    }
    return f;
}

// connected monitors: the output of "kscreen-doctor -j" (KDE's own display
// settings: mode, scale, rotation, HDR, size in mm), the line "#EDID", then
// the "mon" lines of hw-info.sh (maker, model, year). gpuTitles: {addr: name}
function monitorRows(text, fmt, gpuTitles) {
    setup(fmt);
    var parts = String(text || "").split("\n#EDID\n");
    var ks = null;
    try { ks = JSON.parse(parts.length > 1 ? parts[0] : "{}"); } catch (e) { ks = null; }
    var edid = {}, raw = {};
    var ef = parse(parts.length > 1 ? parts[1] : parts[0]);
    (ef.mon || []).forEach(function (m) { edid[m[0]] = m; });
    (ef.edid || []).forEach(function (m) { raw[m[0]] = edidFacts(m[1]); });
    var outs = ks && ks.outputs ? ks.outputs.filter(function (o) { return o.connected; }) : [];
    outs.sort(function (a, b) { return (a.priority || 99) - (b.priority || 99); });
    // without KDE's display settings: what the EDID tells
    if (!outs.length) outs = Object.keys(edid).map(function (k) { return { name: k }; });
    var rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: v }); }
    function res(m) { return m && m.size ? tr("%1 × %2 at %3 Hz", String(m.size.width), String(m.size.height), _num(Math.round(m.refreshRate || 0), 0)) : ""; }
    outs.forEach(function (o) {
        var e = edid[o.name] || [];
        var model = e[4] || "", maker = e[3] || "", code = e[2] || "";
        var title = model || (maker ? maker + " " : "") + o.name;
        if (outs.length > 1 && o.priority === 1) title += " – " + tr("primary monitor");
        // key: the heading gets the button of the screen test on this output (not
        // for one that is switched off)
        // hz: the refresh rate now, for the motion picture of the screen test (QML
        // itself does not know it)
        rows.push({ label: title, value: "", head: true, key: "screen:" + o.name, test: o.enabled !== false,
                    hz: ((o.modes || []).filter(function (m) { return m.id === o.currentModeId; })[0] || {}).refreshRate || 0 });
        add(tr("Manufacturer"), maker ? maker + (code ? " (" + code + ")" : "") : code);
        add(tr("Model"), model);
        add(tr("Connected to"), [gpuTitles && gpuTitles[e[1]] || "", o.name].filter(function (x) { return !!x; }).join(" · "));
        if (o.enabled === false) add(tr("State"), tr("switched off"));
        // size: KDE's value in mm, else the EDID's in cm
        var wmm = o.sizeMM ? o.sizeMM.width : (Number(e[7]) || 0) * 10;
        var hmm = o.sizeMM ? o.sizeMM.height : (Number(e[8]) || 0) * 10;
        var modes = o.modes || [];
        var cur = modes.filter(function (m) { return m.id === o.currentModeId; })[0];
        var pref = modes.filter(function (m) { return (o.preferredModes || []).indexOf(m.id) >= 0; })[0] || cur;
        if (wmm > 0 && hmm > 0) {
            var inch = Math.sqrt(wmm * wmm + hmm * hmm) / 25.4;
            var ar = pref && pref.size ? aspect(pref.size.width, pref.size.height) : aspect(wmm, hmm);
            // as sold: 34″, but 23.8″
            var inchText = _num(inch, Math.abs(inch - Math.round(inch)) < 0.25 ? 0 : 1);
            add(tr("Screen size"), inchText + "″ (" + _num(inch * 2.54, 0) + " cm)" + (ar ? " · " + ar : "")
                                   + " · " + _num(wmm, 0) + " × " + _num(hmm, 0) + " mm");
            if (pref && pref.size)
                add(tr("Pixel density"), _num(Math.sqrt(Math.pow(pref.size.width, 2) + Math.pow(pref.size.height, 2)) / inch, 0) + " ppi");
        }
        add(tr("Resolution"), res(cur));
        if (pref && cur && pref.size && cur.size && (pref.size.width !== cur.size.width || pref.size.height !== cur.size.height))
            add(tr("Native resolution"), pref.size.width + " × " + pref.size.height);
        // highest refresh rate at the native resolution
        var top = 0;
        modes.forEach(function (m) {
            if (pref && pref.size && m.size && m.size.width === pref.size.width && m.size.height === pref.size.height)
                top = Math.max(top, m.refreshRate || 0);
        });
        if (top > 0) add(tr("Highest refresh rate"), _num(Math.round(top), 0) + " Hz");
        var x = raw[o.name] || {};
        // the range the monitor names covers all its resolutions: a 60 Hz monitor
        // may take 75 Hz at 1024 × 768 – said, so it is not read as 75 Hz at full size
        if (x.vmin && x.vmax) {
            var range = _num(x.vmin, 0) + "–" + _num(x.vmax, 0) + " Hz";
            if (top > 0 && x.vmax > Math.round(top) + 1)
                range += " · " + tr("above %1 Hz only at lower resolutions", _num(Math.round(top), 0));
            add(tr("Refresh rate range"), range);
        }
        if (x.vrrMin) add(tr("Variable refresh rate"), _num(x.vrrMin, 0) + "–" + _num(x.vrrMax, 0) + " Hz");
        if (x.digital !== undefined) {
            var inp = [x.digital ? tr("digital") : tr("analogue")];
            if (x.iface) inp.push(x.iface);
            if (x.depth) inp.push(tr("%1 bits per colour", String(x.depth)));
            add(tr("Input"), inp.join(" · "));
        }
        if (o.scale) add(tr("Scale"), _num(Math.round(o.scale * 100), 0) + " %");
        var rot = { 2: 90, 4: 180, 8: 270 }[o.rotation];
        if (rot) add(tr("Rotation"), tr("%1°", String(rot)));
        if (o.hdr !== undefined) add(tr("HDR"), (o.hdr ? tr("On") : tr("Off")) + (o.wcg ? " · " + tr("wide colour gamut") : ""));
        // what the monitor says it can do in HDR – brightness in cd/m² (nits)
        if (x.hdr && x.hdr.length) {
            var hd = [x.hdr.join(", ")];
            if (x.maxLum) hd.push(tr("up to %1 cd/m²", _num(Math.round(x.maxLum), 0))
                                  + (x.minLum ? " (" + tr("darkest %1 cd/m²", _num(x.minLum, 2)) + ")" : ""));
            add(tr("HDR capability"), hd.join(" · "));
        }
        if (x.bt2020) add(tr("Colour space"), "BT.2020");
        if (o.hdr && o["sdr-brightness"]) add(tr("SDR brightness in HDR mode"), tr("%1 cd/m²", _num(o["sdr-brightness"], 0)));
        if (o.brightness !== undefined) add(tr("Brightness"), _num(Math.round(o.brightness * 100), 0) + " %");
        if (o.maxBpc > 0) add(tr("Highest colour depth"), tr("%1 bits per colour", String(o.maxBpc)));
        if (o.rgbRange !== undefined) add(tr("RGB range"), [tr("automatic"), tr("full"), tr("limited")][o.rgbRange] || "");
        if (o.iccProfilePath) add(tr("Colour profile"), String(o.iccProfilePath).split("/").pop());
        if (x.gamma) add(tr("Gamma"), _num(x.gamma, 1));
        var y = Number(e[5]) || 0, w = Number(e[6]) || 0;
        // week 255: the year is the model year
        if (y > 1990) add(tr("Manufactured"), w > 0 && w < 54 ? tr("week %1 of %2", String(w), String(y)) : String(y));
    });
    return rows;
}

// Bluetooth: adapters, then the devices (code/bluetooth.sh)
// version numbers of the Bluetooth standard as the adapter reports them
var BT_VERSIONS = ["1.0b", "1.1", "1.2", "2.0", "2.1", "3.0", "4.0", "4.1", "4.2", "5.0", "5.1", "5.2", "5.3", "5.4", "6.0"];
function btKind(icon) {
    return ({ "input-gaming": tr("Gamepad"), "input-keyboard": tr("Keyboard"), "input-mouse": tr("Mouse"),
              "input-tablet": tr("Graphics tablet"), "audio-headset": tr("Headset"), "audio-headphones": tr("Headphones"),
              "audio-card": tr("Audio device"), "phone": tr("Phone"), "computer": tr("Computer") })[icon] || tr("Bluetooth device");
}
// "85 % · Running on battery", "Charging", "Low"
function btBattery(d) {
    var word = Battery.levelWord(d);
    var out = [word ? tr(word) : Battery.known(d) ? _num(Math.round(d.percent), 0) + " %" : ""];
    if (Battery.charging(d)) out.push(tr("Charging"));
    else if (Battery.full(d)) out.push(tr("Full"));
    else if (d.power.charAt(0) === "D") out.push(tr("Running on battery"));
    return out.filter(function (x, i) { return x && out.indexOf(x) === i; }).join(" · ");
}
function bluetoothRows(text, fmt) {
    setup(fmt);
    var f = parse(text), rows = [], batteries = {};
    function add(l, v) { if (v) rows.push({ label: l, value: v }); }
    function yes(v) { return v ? tr("Yes") : tr("No"); }
    // BlueZ's answer {"data":[{"Name":{"data":…}}]} -> { Name: … }
    function props(json) {
        var o = {};
        try {
            var d = JSON.parse(json).data[0];
            Object.keys(d).forEach(function (k) { o[k] = d[k].data; });
        } catch (e) { return null; }
        return o;
    }
    (f.battery || []).forEach(function (b) {
        var d = Battery.device(b);
        if (d && !batteries[d.key]) batteries[d.key] = d;
    });
    (f.adapter || []).forEach(function (a) {
        var p = props(a[6]);
        rows.push({ label: tr("Bluetooth adapter") + (f.adapter.length > 1 ? " · " + a[0] : ""), value: "", head: true, key: "adapter" });
        add(tr("Manufacturer"), a[4]);
        add(tr("Model"), a[5]);
        add(tr("Connection"), [a[1] ? a[1].toUpperCase() : "", a[2]].filter(function (x) { return !!x; }).join(" · "));
        add(tr("Driver"), a[3]);
        if (!p) { add(tr("State"), f.noservice ? tr("The Bluetooth service does not answer") : ""); return; }
        if (p.Version !== undefined) add(tr("Bluetooth version"), BT_VERSIONS[p.Version] || "");
        add(tr("State"), p.Powered ? tr("On") : tr("Off"));
        if (p.Powered) {
            add(tr("Visible to other devices"), yes(p.Discoverable));
            add(tr("Searching for devices"), yes(p.Discovering));
        }
    });
    var list = (f.device || []).map(function (d) {
        return { bat: batteries[d[0]] || null, driver: d[1], maker: d[2], p: props(d.slice(3).join("\t")) };
    }).filter(function (d) { return !!d.p; });
    var seen = {}, seenPlain = {};
    function numbered(map, n) { map[n] = (map[n] || 0) + 1; return map[n] > 1 ? n + " " + map[n] : n; }
    list.forEach(function (d) {
        var p = d.p, kind = btKind(p.Icon);
        var m = String(p.Modalias || "").match(/^\w+:v([0-9A-F]{4})p([0-9A-F]{4})/i);
        d.id = m ? (m[1] + ":" + m[2]).toUpperCase() : "";
        d.kind = kind;
        // PlayStation controllers call themselves just "Wireless Controller"
        var ps = { "054C:0268": "PS3", "054C:05C4": "PS4", "054C:09CC": "PS4", "054C:0CE6": "PS5", "054C:0DF2": "PS5" }[d.id];
        var known = ps ? tr("%1 controller", ps) : "";
        var own = p.Alias && p.Alias !== p.Name ? p.Alias : "";     // renamed by the user
        d.title = own || known || p.Name || kind;
        // names are often personal ("Anna's phone"): what is copied and saved
        // says the kind and the model number instead
        d.plain = known || kind + (d.id ? " (" + d.id + ")" : "");
    });
    // connected ones first, then by name
    list.sort(function (a, b) { return (b.p.Connected ? 1 : 0) - (a.p.Connected ? 1 : 0) || a.title.localeCompare(b.title); });
    list.forEach(function (d) {
        var p = d.p;
        rows.push({ label: numbered(seen, d.title), plain: numbered(seenPlain, d.plain), value: "", head: true, key: "bluetooth" });
        add(tr("Kind"), d.kind);
        add(tr("Manufacturer"), d.maker);
        add(tr("Model number"), d.id);
        // a radio link alone is no input device yet: BlueZ refuses unpaired ones
        add(tr("State"), p.Blocked ? tr("Blocked") : !p.Connected ? tr("Not connected")
            : /^input-/.test(p.Icon || "") && !d.driver ? tr("Radio link only – not set up as an input device") : tr("Connected"));
        add(tr("Paired"), p.Paired ? tr("Yes") : p.CablePairing ? tr("Set up by cable") : tr("No"));
        add(tr("Trusted"), yes(p.Trusted));
        add(tr("Driver"), d.driver);
        if (d.bat && p.Connected) {
            add(tr("Battery"), btBattery(d.bat));
            var pl = Battery.player(d.bat.lights);
            if (pl) add(tr("Player"), String(pl));
        }
    });
    return rows;
}

// heading of a device in copied and saved text, without personal names
function headText(r) { return r.plain || r.label; }

// processor, memory, mainboard, drives, software
function systemRows(text, fmt, version) {
    setup(fmt);
    var f = parse(text), rows = [];
    function add(l, v) { if (v) rows.push({ label: l, value: v }); }
    add(tr("Processor"), one(f, "cpu").replace(/\((R|TM|tm)\)/g, "").replace(/\s+/g, " "));
    if (one(f, "cores")) {
        var c = one(f, "cores", 0), th = one(f, "cores", 1);
        add(tr("Cores"), c && th && c !== th ? tr("%1 cores, %2 threads", c, th) : (c || th));
    }
    if (one(f, "cpumax")) add(tr("Highest processor clock"), _num(one(f, "cpumax"), 0) + " MHz");
    add(tr("Microcode"), one(f, "microcode"));
    if (one(f, "memory")) add(tr("Main memory"), mib(Number(one(f, "memory")) / 1024));
    add(tr("Mainboard"), one(f, "board"));
    if (one(f, "bios")) {
        var b = f.bios[0];
        // the firmware gives the date as MM/DD/YYYY
        var dm = (b[1] || "").match(/^(\d\d)\/(\d\d)\/(\d{4})$/);
        var date = dm ? _date(Number(dm[3]), Number(dm[1]), Number(dm[2])) : (b[1] || "");
        add(tr("BIOS"), [b[0], date ? tr("from %1", date) : "", b[2] ? "(" + b[2] + ")" : ""]
                        .filter(function (x) { return !!x; }).join(" "));
    }
    (f.nvme || []).forEach(function (d) {
        var v = [d[0], driveSize(d[2])];
        if (d[1]) v.push(tr("firmware %1", d[1]));
        if (d[3]) v.push("PCIe " + d[3] + (d[4] && d[4] !== d[3] ? " (" + tr("drive can do %1", d[4]) + ")" : ""));
        add(tr("NVMe drive"), v.join(" · "));
    });
    (f.disk || []).forEach(function (d) {
        var v = [d[0], driveSize(d[2]), d[3] === "1" ? tr("hard disk") : tr("SSD")];
        if (d[1]) v.push(tr("firmware %1", d[1]));
        add(tr("SATA drive"), v.join(" · "));
    });
    add(tr("Operating system"), one(f, "distro"));
    add(tr("Linux kernel"), one(f, "kernel"));
    add(tr("Plasma"), one(f, "plasma"));
    add(tr("Hardware Tiles"), version || "");
    return rows;
}

// plain text for the clipboard (forums, bug reports)
function asText(title, rows) {
    var w = 0;
    rows.forEach(function (r) { if (!r.head) w = Math.max(w, r.label.length); });
    return title + "\n" + rows.map(function (r) {
        if (r.head) return "\n  " + headText(r);
        return "  " + r.label + ":" + new Array(w - r.label.length + 2).join(" ") + r.value;
    }).join("\n").replace(/^\n/, "");
}

// ---- export of all devices: sections = [{ title, rows }]
function asTextAll(heading, sections) {
    return heading + "\n\n" + sections.map(function (s) { return asText(s.title, s.rows); }).join("\n\n") + "\n";
}
// CSV: one line per fact, every field quoted (RFC 4180). sep "," or ";" – the
// latter where the comma is the decimal point, so spreadsheets split it right.
// Starts with a byte order mark: without it Excel reads UTF-8 as Latin-1.
function asCsv(sections, sep, heads) {
    function q(v) { return '"' + String(v).split('"').join('""') + '"'; }
    var lines = [heads.map(q).join(sep)];
    sections.forEach(function (s) {
        var sub = "";   // a heading row (one monitor) names the device of the rows below it
        s.rows.forEach(function (r) {
            if (r.head) { sub = headText(r); return; }
            lines.push([sub ? s.title + " · " + sub : s.title, r.label, r.value].map(q).join(sep));
        });
    });
    return "﻿" + lines.join("\r\n") + "\r\n";
}

// ---- comparison table: sections = [{ title, rows }] -> one column per section,
// one row per property (in the order they first appear). A property that a
// section lacks stays empty; "differs" marks rows whose values are not all equal.
function table(sections) {
    var labels = [], seen = {};
    sections.forEach(function (s) {
        s.rows.forEach(function (r) {
            if (r.head || seen[r.label]) return;
            seen[r.label] = true;
            labels.push(r.label);
        });
    });
    var rows = labels.map(function (l) {
        var values = sections.map(function (s) {
            // a property can occur twice in one section (e.g. two NVMe drives)
            return s.rows.filter(function (r) { return !r.head && r.label === l; })
                         .map(function (r) { return r.value; }).join("\n");
        });
        var differs = sections.length > 1 && values.some(function (v) { return v !== values[0]; });
        // groups of equal values: per value the number of its group (0, 1, …) when
        // at least two columns share it, else -1 – for colouring equal values
        var count = {}, group = {}, next = 0;
        values.forEach(function (v) { if (v) count[v] = (count[v] || 0) + 1; });
        var groups = values.map(function (v) {
            if (!v || count[v] < 2) return -1;
            if (!(v in group)) group[v] = next++;
            return group[v];
        });
        return { label: l, values: values, differs: differs, groups: groups };
    });
    return { columns: sections.map(function (s) { return s.title; }), rows: rows };
}

// the table as aligned plain text (clipboard); "–" for a missing value
function tableText(t) {
    var head = [""].concat(t.columns);
    var lines = [head].concat(t.rows.map(function (r) {
        return [r.label].concat(r.values.map(function (v) { return (v || "–").split("\n").join(", "); }));
    }));
    var w = head.map(function (_, c) {
        // long cells (hints) overflow instead of widening the whole column
        return Math.min(50, Math.max.apply(null, lines.map(function (l) { return String(l[c]).length; })));
    });
    return lines.map(function (l) {
        return l.map(function (cell, c) {
            return c === l.length - 1 ? cell : cell + new Array(Math.max(0, w[c] - String(cell).length) + 3).join(" ");
        }).join("");
    }).join("\n");
}
