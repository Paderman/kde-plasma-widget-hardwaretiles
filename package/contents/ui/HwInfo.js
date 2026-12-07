.pragma library
.import "Hardware.js" as Hardware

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
    if (drv) add(tr("Driver"), drv + (one(f, "drvver") ? " " + one(f, "drvver") : "")
                              + (!one(f, "drvver") && one(f, "kernel") ? " (" + tr("Linux kernel %1", one(f, "kernel")) + ")" : ""));
    add(tr("Graphics BIOS"), one(f, "vbios"));
    if (one(f, "vram")) add(tr("Video memory"), mib(one(f, "vram")));
    else if (one(f, "shared")) add(tr("Video memory"), tr("Uses part of the main memory"));
    if (one(f, "maxclock")) add(tr("Highest GPU clock"), _num(one(f, "maxclock"), 0) + " MHz");
    if (one(f, "maxmem")) add(tr("Highest memory clock"), _num(one(f, "maxmem"), 0) + " MHz");
    if (one(f, "clockrange")) add(tr("GPU clock"), tr("%1 to %2 MHz", _num(one(f, "clockrange", 0), 0), _num(one(f, "clockrange", 1), 0)));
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
    if (one(f, "rebar")) {
        var rb = f.rebar[0];
        var on = rb[0] === "1";
        add(tr("Resizable BAR"), on ? tr("On") + " · " + mib(rb[1])
                                    : tr("Off – the processor sees %1 of the video memory at a time", mib(rb[1])));
        if (!on) add(tr("Hint"), rebarHint(Number(rb[1]) || 0, Number(rb[2]) || 0, rb[3], rb[4]));
    }
    var outs = f.output || [];
    outs.filter(function (o) { return o[1] === "1"; }).forEach(function (o) {
        add(tr("Monitor on %1", o[0]), [o[2], o[3]].filter(function (x) { return !!x; }).join(" · ") || tr("connected"));
    });
    var free = outs.filter(function (o) { return o[1] !== "1"; }).map(function (o) { return o[0]; });
    if (free.length) add(tr("Free outputs"), free.join(", "));
    return rows;
}

// why Resizable BAR is off: bar/can in MiB (can 0 = unknown), uefi/above "1"/"0"/""
function rebarHint(bar, can, uefi, above) {
    if (can > 0 && can <= bar)
        return tr("The card itself does not offer a larger window – a newer graphics BIOS from the card maker may add Resizable BAR.");
    var t = can > 0 ? tr("The card can use up to %1.", mib(can)) + " " : "";
    if (uefi === "0")
        return t + tr("The system starts in the old BIOS mode (CSM). Resizable BAR needs UEFI: switch off CSM in the mainboard BIOS and start the system in UEFI mode.");
    if (above === "0")
        return t + tr("“Above 4G Decoding” is off. Switch it on in the mainboard BIOS, together with “Re-Size BAR Support”, and switch off CSM.");
    if (above !== "1")
        return t + tr("To switch it on: “Above 4G Decoding” and “Re-Size BAR Support” on and CSM off in the mainboard BIOS.");
    return t + tr("“Above 4G Decoding” is on. If “Re-Size BAR Support” is on as well, CSM is probably still enabled – Resizable BAR only works with CSM switched off (in the mainboard BIOS, often under Boot).");
}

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
    rows.forEach(function (r) { w = Math.max(w, r.label.length); });
    return title + "\n" + rows.map(function (r) {
        return "  " + r.label + ":" + new Array(w - r.label.length + 2).join(" ") + r.value;
    }).join("\n");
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
        s.rows.forEach(function (r) { lines.push([s.title, r.label, r.value].map(q).join(sep)); });
    });
    return "﻿" + lines.join("\r\n") + "\r\n";
}
