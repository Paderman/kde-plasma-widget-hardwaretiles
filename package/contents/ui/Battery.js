.pragma library

// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

// Devices with a battery (code/batteries.sh, from UPower)

var _tr = null;
function tr(s) {
    var a = Array.prototype.slice.call(arguments, 1);
    if (_tr) return _tr.apply(null, [s].concat(a));
    for (var i = 0; i < a.length; ++i) s = s.split("%" + (i + 1)).join(String(a[i]));
    return s;
}

var LOW_WARN = 20, LOW_CRIT = 10;

// one line of batteries.sh, split at the tabs -> device, null = not readable
function device(f) {
    if (f.length < 10 || !/^\d+$/.test(f[0])) return null;
    var model = "";
    try { model = String(JSON.parse(f.slice(9).join("\t")) || "").trim(); } catch (e) { }
    return { key: f[0], type: Number(f[1]), percent: Number(f[2]), state: Number(f[3]),
             level: Number(f[4]), driver: f[5], lights: f[6] === "-" ? "" : f[6], power: f[7],
             since: Number(f[8]) || 0, model: model };
}

// a device can be listed twice (kernel driver and Bluetooth): the first one counts
function add(list, d) {
    if (d && !list.some(function (o) { return o.key === d.key; })) list.push(d);
}

function parse(out) {
    var list = [];
    String(out || "").split("\n").forEach(function (line) { add(list, device(line.split("\t"))); });
    return list;
}

// a controller without a charge value yet (just connected) reports 0 % and no state
function known(d) { return !isNaN(d.percent) && !(d.percent === 0 && d.state === 0) && !blind(d); }
// The kernel's word first: UPower calls every battery at 100 % full, also one
// that is being charged
function charging(d) {
    var s = d.power.charAt(0);
    return s === "C" || (s !== "F" && (d.state === 1 || d.state === 5));
}
// PS3 controllers do not tell their charge while charging, the driver then says 100 %
function blind(d) { return d.driver === "sony" && charging(d); }
// full and still on the cable: can be unplugged
function full(d) { return !charging(d) && d.power.charAt(0) === "F"; }
// "Running on battery · Bluetooth" for the tooltip, "" = nothing known. Battery or
// cable only from the kernel: UPower calls every battery at 100 % full, and one
// whose device does not report charging discharging
function supply(d, translate) {
    _tr = translate || null;
    var s = d.power.charAt(0), out = [];
    if (charging(d) || full(d)) out.push(tr("Charging cable connected"));
    else if (s === "D") out.push(tr("Running on battery"));
    if (d.power.charAt(1) === "B") out.push("Bluetooth");
    if (d.power.charAt(1) === "U") out.push("USB");
    return out.join(" · ");
}
// whole minutes since the charge last changed, 0 = just now or unknown. Some
// devices rarely report it (keyboards on the cable): the value may be out of date
function unchangedMinutes(d, now) {
    return d.since > 0 && known(d) ? Math.max(0, Math.floor((now / 1000 - d.since) / 60)) : 0;
}
// devices that only know steps: the English word, "" = exact percentage
function levelWord(d) {
    return ({ 3: "Low", 4: "Critical", 6: "Normal", 7: "High", 8: "Full" })[d.level] || "";
}

// ---- player lights and light bar ("0100", "#000040", "00100;#000080")
function dots(lights) {
    var m = String(lights || "").match(/^[01]+/);
    return m ? m[0].split("").map(function (c) { return c === "1"; }) : [];
}
// colour of the light bar for the screen, "" = none. The controller is driven
// with low values: brought to full brightness, and a little lighter, so that
// the pure blue of player 1 can be seen on a dark tile
function barColor(lights) {
    var m = String(lights || "").match(/#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i);
    if (!m) return "";
    var c = [1, 2, 3].map(function (i) { return parseInt(m[i], 16); });
    var max = Math.max.apply(null, c);
    if (!max) return "";
    return "#" + c.map(function (v) {
        return ("0" + Math.round(v / max * 255 * 0.7 + 255 * 0.3).toString(16)).slice(-2);
    }).join("");
}
// player number, 0 = unknown: only the patterns and colours the kernel drivers set
// themselves (hid-sony, hid-nintendo, hid-playstation) – games may show others
var PLAYERS = { "1000": 1, "0100": 2, "0010": 3, "0001": 4, "1100": 2, "1110": 3, "1111": 4,
                "00100": 1, "01010": 2, "10101": 3, "11011": 4, "11111": 5,
                "#000040": 1, "#400000": 2, "#004000": 3, "#200020": 4 };
function player(lights) { return PLAYERS[String(lights || "").split(";")[0].toLowerCase()] || 0; }

// PlayStation controllers call themselves just "Wireless Controller"
function name(d, translate) {
    _tr = translate || null;
    if (/PLAYSTATION\(R\)3/i.test(d.model)) return tr("%1 controller", "PS3");
    if (d.driver === "playstation")
        return tr("%1 controller", /DualSense/i.test(d.model) ? "PS5" : "PS4");
    if (d.model) return d.model;
    return d.type === 2 ? tr("Battery") : d.type === 5 ? tr("Mouse") : d.type === 6 ? tr("Keyboard")
         : d.type === 12 ? tr("Controller") : d.type === 17 || d.type === 19 ? tr("Headphones") : tr("Device with battery");
}

// [{ text, tile }] for menu and wizard; devices of the same name are numbered
function tiles(list, translate) {
    var seen = {};
    return (list || []).map(function (d) {
        var n = name(d, translate);
        seen[n] = (seen[n] || 0) + 1;
        if (seen[n] > 1) n += " " + seen[n];
        var now = levelWord(d) ? tr(levelWord(d)) : known(d) ? Math.round(d.percent) + " %" : "–";
        return { text: n + " – " + now,
                 tile: { label: n, source: "battery", key: d.key, style: "bar", max: 100,
                         lowWarn: LOW_WARN, lowCrit: LOW_CRIT } };
    });
}

// ---- first time a device is seen (main.qml, checkBatteries)
function parseSeen(json) {
    try { var a = JSON.parse(json || "[]"); if (Array.isArray(a)) return a.map(String); } catch (e) { }
    return [];
}
function keysOfTiles(items) {
    return (items || []).filter(function (t) { return t.source === "battery" && t.key; }).map(function (t) { return String(t.key); });
}
// entries of tiles() that are new: without a tile and never asked about. Laptop
// batteries are left out – Plasma shows them itself (the menu still offers them)
function fresh(list, items, seen, translate) {
    var done = seen.concat(keysOfTiles(items));
    var laptop = list.filter(function (d) { return d.type === 2; }).map(function (d) { return d.key; });
    return tiles(list, translate).filter(function (e) {
        return done.indexOf(e.tile.key) < 0 && laptop.indexOf(e.tile.key) < 0;
    });
}
// "PS4 controller" -> "PS4 controller 2" when a tile has that name already
function uniqueLabel(label, items) {
    var used = (items || []).map(function (t) { return t.label; });
    if (used.indexOf(label) < 0) return label;
    var base = label.replace(/ \d+$/, "");
    for (var n = 2; ; ++n) if (used.indexOf(base + " " + n) < 0) return base + " " + n;
}

// for xgettext: words used through levelWord()
function _words() { return [tr("Low"), tr("Critical"), tr("Normal"), tr("High"), tr("Full")]; }
