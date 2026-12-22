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
    if (f.length < 7 || !/^\d+$/.test(f[0])) return null;
    var model = "";
    try { model = String(JSON.parse(f.slice(6).join("\t")) || "").trim(); } catch (e) { }
    return { key: f[0], type: Number(f[1]), percent: Number(f[2]), state: Number(f[3]),
             level: Number(f[4]), driver: f[5], model: model };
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
function known(d) { return !isNaN(d.percent) && !(d.percent === 0 && d.state === 0); }
function charging(d) { return d.state === 1 || d.state === 5; }
// devices that only know steps: the English word, "" = exact percentage
function levelWord(d) {
    return ({ 3: "Low", 4: "Critical", 6: "Normal", 7: "High", 8: "Full" })[d.level] || "";
}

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
