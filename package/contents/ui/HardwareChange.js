.pragma library
.import "Hardware.js" as Hardware

// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

// Notices when graphics cards and SSDs changed since the widget last looked.
// Tiles are bound to PCI addresses ("gpu": "0000:02:00.0", "lmsensors/nvme-pci-0300/…"),
// and these addresses change when a card moves to another slot – often also for
// devices that stayed where they were, because the BIOS numbers the buses anew.
// So every device is remembered with an identity that does not depend on the slot:
//   graphics card: vendor, device and board maker ids (two identical cards look the same)
//   SSD: model and a checksum of its serial number
// Stored in the setting "knownHardware":
//   { gpus: [{ addr, ident, name }], nvmes: [{ addr, ident, name }], ignored: [ident] }

function parseKnown(json) {
    try {
        var k = JSON.parse(json || "null");
        if (k && Array.isArray(k.gpus) && Array.isArray(k.nvmes))
            return { gpus: k.gpus, nvmes: k.nvmes, ignored: Array.isArray(k.ignored) ? k.ignored : [] };
    } catch (e) {}
    return null;
}

function devices(hw) {
    return {
        gpus: (hw && hw.gpus ? hw.gpus : []).filter(function (g) { return g.ident; })
              .map(function (g) { return { addr: g.addr, ident: g.ident, name: Hardware.gpuTag(g) }; }),
        nvmes: (hw && hw.nvmes ? hw.nvmes : []).filter(function (n) { return n.ident; })
               .map(function (n) { return { addr: n.addr, ident: n.ident, name: n.model }; })
    };
}

// what is stored after a check: the hardware as it is now
function snapshot(hw, ignored) {
    var d = devices(hw);
    d.ignored = ignored || [];
    return JSON.stringify(d);
}

// Pairs remembered and present devices: same address and identity = unchanged;
// otherwise the same identity at another address = moved (identical devices are
// paired in address order – "uncertain"); the rest is removed or added.
function match(known, now) {
    var res = { moved: [], removed: [], added: [], uncertain: false };
    var key = function (d) { return d.addr + "|" + d.ident; };
    var still = {};
    now.forEach(function (d) { still[key(d)] = true; });
    var k = known.filter(function (d) { return !still[key(d)]; });
    var was = {};
    known.forEach(function (d) { was[key(d)] = true; });
    var n = now.filter(function (d) { return !was[key(d)]; });
    var byAddr = function (a, b) { return a.addr < b.addr ? -1 : a.addr > b.addr ? 1 : 0; };
    var idents = [];
    k.concat(n).forEach(function (d) { if (idents.indexOf(d.ident) < 0) idents.push(d.ident); });
    idents.forEach(function (id) {
        var ks = k.filter(function (d) { return d.ident === id; }).sort(byAddr);
        var ns = n.filter(function (d) { return d.ident === id; }).sort(byAddr);
        var pairs = Math.min(ks.length, ns.length);
        if (pairs > 1) res.uncertain = true;
        for (var i = 0; i < pairs; ++i) res.moved.push({ from: ks[i].addr, to: ns[i].addr, name: ns[i].name || ks[i].name, ident: id });
        res.removed = res.removed.concat(ks.slice(pairs));
        res.added = res.added.concat(ns.slice(pairs));
    });
    return res;
}

function chipOf(addr) { return "nvme-pci-" + Hardware.lmPci(addr); }

// Rewrites addresses in a stored setting (tiles, curves, profiles …): graphics
// cards by their PCI address, SSDs by their lm-sensors chip name. All at once,
// so two devices that swapped places don't end up on the same address.
function remapText(s, gpuMap, chipMap) {
    if (!s) return s;
    return String(s).replace(/\b0000:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]\b/gi, function (a) { return gpuMap[a.toLowerCase()] || a; })
                    .replace(/nvme-pci-[0-9a-f]{4}/gi, function (c) { return chipMap[c.toLowerCase()] || c; });
}

function tilesOfGpu(tiles, addr) {
    return tiles.filter(function (t) { return t.gpu === addr || (t.source === "pcie" && t.key === addr); }).length;
}
function tilesOfChip(tiles, chip) {
    var p = "lmsensors/" + chip + "/";
    return tiles.filter(function (t) {
        return [t.sensorId, t.refSensorId, t.ySensorId].some(function (s) { return typeof s === "string" && s.indexOf(p) === 0; });
    }).length;
}

// known: parseKnown() result; hw: probe result; tiles: stored tiles; gpuAddress: main card.
// -> { gpuMap, chipMap, moved: [{ name, to }], uncertain,
//      questions: [{ type: "swap"|"addGpu"|"addNvme"|"removeGpu"|"removeNvme", … }] }
// Removed devices that no tile refers to are simply forgotten (see remembered()).
function analyse(known, hw, tiles, gpuAddress) {
    var now = devices(hw);
    var g = match(known.gpus, now.gpus);
    var s = match(known.nvmes, now.nvmes);
    // A device that moved into the slot of a removed one whose tiles are still
    // there: moving its tiles would mix both sets on one address. Then the old
    // tiles show the device in that slot, and the moved device's own tiles are
    // asked about like those of a removed one.
    var blockInto = function (res, count) {
        res.moved = res.moved.filter(function (m) {
            var hit = res.removed.some(function (d) { return d.addr === m.to && count(d.addr) > 0; });
            if (hit) res.removed.push({ addr: m.from, ident: m.ident, name: m.name });
            return !hit;
        });
    };
    blockInto(g, function (a) { return tilesOfGpu(tiles, a); });
    blockInto(s, function (a) { return tilesOfChip(tiles, chipOf(a)); });
    var gpuMap = {}, chipMap = {};
    g.moved.forEach(function (m) { gpuMap[m.from] = m.to; });
    s.moved.forEach(function (m) { chipMap[chipOf(m.from)] = chipOf(m.to); });
    // only what changes something the widget shows
    var movedGpus = g.moved.filter(function (m) { return tilesOfGpu(tiles, m.from) > 0 || m.from === gpuAddress; });
    var movedNvmes = s.moved.filter(function (m) { return tilesOfChip(tiles, chipOf(m.from)) > 0; });
    var moved = movedGpus.map(function (m) { return { name: m.name, to: m.to }; })
                .concat(movedNvmes.map(function (m) { return { name: m.name, to: m.to }; }));

    // the tiles as they will be after moving
    var after = JSON.parse(remapText(JSON.stringify(tiles), gpuMap, chipMap));
    var mainAddr = gpuMap[gpuAddress] || gpuAddress;
    var ignored = known.ignored || [];
    var questions = [];

    var supported = {};
    (hw.gpus || []).forEach(function (x) { supported[x.addr] = x.supported; });
    var gpuTiles = after.filter(function (t) { return Hardware.usesGpu(t) && !t.compare; });
    // a new card is already shown when the main-card tiles fall back to it
    var main = Hardware.pickGpu(hw, mainAddr);
    var followers = gpuTiles.some(function (t) { return !t.gpu; });
    var shown = function (addr) { return tilesOfGpu(after, addr) > 0 || (followers && main && main.addr === addr); };

    var vendorOf = function (d) { return String(d.ident).split(":")[0]; };
    var nowAt = function (addr) { return now.gpus.filter(function (x) { return x.addr === addr; })[0] || null; };
    var goneGpus = [], swaps = [];
    g.removed.forEach(function (d) {
        if (!tilesOfGpu(after, d.addr)) return;
        // another card in the same slot: its tiles already show the new one – nothing
        // to do for the same maker; another maker reports other values (ask)
        var here = nowAt(d.addr);
        if (here && supported[here.addr]) {
            if (vendorOf(here) !== vendorOf(d)) swaps.push({ type: "swap", from: d, to: here, count: tilesOfGpu(after, d.addr) });
        } else {
            goneGpus.push(d);
        }
    });
    var newGpus = g.added.filter(function (d) {
        return supported[d.addr] && ignored.indexOf(d.ident) < 0 && !shown(d.addr) && gpuTiles.length > 0;
    });
    // one card out, one card in: probably replaced – offer to move its tiles
    if (goneGpus.length === 1 && newGpus.length === 1) {
        swaps.push({ type: "swap", from: goneGpus[0], to: newGpus[0], count: tilesOfGpu(after, goneGpus[0].addr) });
        goneGpus = []; newGpus = [];
    }
    questions = questions.concat(swaps);
    newGpus.forEach(function (d) { questions.push({ type: "addGpu", dev: d }); });
    goneGpus.forEach(function (d) { questions.push({ type: "removeGpu", dev: d, count: tilesOfGpu(after, d.addr) }); });

    var nvmeTiles = after.some(function (t) { return /^lmsensors\/nvme-pci-/.test(t.sensorId || ""); });
    s.removed.forEach(function (d) {
        var n = tilesOfChip(after, chipOf(d.addr));
        if (n) questions.push({ type: "removeNvme", dev: d, count: n });
    });
    s.added.forEach(function (d) {
        if (nvmeTiles && ignored.indexOf(d.ident) < 0 && !tilesOfChip(after, chipOf(d.addr)))
            questions.push({ type: "addNvme", dev: d });
    });
    return { gpuMap: gpuMap, chipMap: chipMap, moved: moved, uncertain: g.uncertain || s.uncertain,
             questions: questions };
}

// the remembered hardware after a check: the present devices, plus those that
// are still waiting for an answer (a removed card stays known until then, a new
// one is left out – so the question comes again after a restart)
function remembered(hw, known, questions) {
    var d = devices(hw);
    var waitingNew = [], waitingGone = [];
    questions.forEach(function (q) {
        if (q.type === "swap") { waitingNew.push(q.to.ident + "@" + q.to.addr); waitingGone.push(q.from); }
        else if (q.type === "addGpu" || q.type === "addNvme") waitingNew.push(q.dev.ident + "@" + q.dev.addr);
        else waitingGone.push(q.dev);
    });
    var isGpu = function (x) { return known.gpus.some(function (k) { return k.ident === x.ident && k.addr === x.addr; }); };
    d.gpus = d.gpus.filter(function (x) { return waitingNew.indexOf(x.ident + "@" + x.addr) < 0; })
             .concat(waitingGone.filter(isGpu));
    d.nvmes = d.nvmes.filter(function (x) { return waitingNew.indexOf(x.ident + "@" + x.addr) < 0; })
              .concat(waitingGone.filter(function (x) { return !isGpu(x); }));
    d.ignored = known.ignored || [];
    return d;
}

// can the tiles of card "from" simply be moved to card "to"? Only for the same
// maker – another one reports other values, its tiles are made anew
function sameMaker(from, to) { return String(from.ident).split(":")[0] === String(to.ident).split(":")[0]; }

// "RTX 3080 → PCI 01:00.0, Fanxiang S770 2TB → PCI 02:00.0"
function movedText(moved) {
    return moved.map(function (m) { return m.name + " → PCI " + m.to.replace(/^0000:/, ""); }).join(", ");
}

// tiles for a newly found card (like the wizard's "Graphics card – details"),
// bound to it. It is never the widget's first card, so the VRAM temperature
// must not fall back to the old single-card file (see VRAM_CMD_STRICT).
function tilesForGpu(gpu, hw, translate, newId) {
    return Hardware.build(gpu, { gpuDetails: true }, hw, translate).map(function (t) {
        t.gpu = gpu.addr;
        if (t.command === Hardware.VRAM_CMD) t.command = Hardware.VRAM_CMD_STRICT;
        t.id = newId();
        return t;
    });
}

// the temperature tile of a newly found SSD (as the wizard makes it)
function tileForNvme(dev, hw, translate, newId) {
    var chip = chipOf(dev.addr);
    var t = Hardware.build(null, { storage: true }, hw, translate)
                    .filter(function (x) { return x.sensorId === "lmsensors/" + chip + "/temp1"; })[0];
    if (t) t.id = newId();
    return t || null;
}
