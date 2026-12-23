// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support

// Runs helper scripts for several readers at once: tiles and section headers
// often want the same thing (the PCIe link of a card, the programs using the
// built-in graphics). A command that ran less than maxAge ms ago gives its last
// result again; one that is running gets the caller added – the script runs once.
QtObject {
    id: cache

    // Maps, not plain objects: deleting an entry of an object and adding it again,
    // over and over, crashed plasmashell inside Qt's JavaScript engine (6.10.2,
    // QV4::Object::insertMember)
    readonly property var results: new Map()     // command -> { t: time, data }
    readonly property var waiting: new Map()     // command -> [callbacks]

    // cb(data, t): data as from the executable engine ("stdout", "exit code" …),
    // t = when that result arrived
    function run(cmd, maxAge, cb) {
        const r = results.get(cmd);
        if (r && Date.now() - r.t < maxAge) { cb(r.data, r.t); return; }
        const w = waiting.get(cmd);
        if (w) { w.push(cb); return; }
        waiting.set(cmd, [cb]);
        exec.connectSource(cmd);
    }

    property var exec: P5Support.DataSource {
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const t = Date.now();
            cache.results.set(source, { t: t, data: data });
            const cbs = cache.waiting.get(source) || [];
            cache.waiting.delete(source);
            cbs.forEach(cb => cb(data, t));
        }
    }
}
