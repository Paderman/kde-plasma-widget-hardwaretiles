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

    property var results: ({})     // command -> { t: time, data }
    property var waiting: ({})     // command -> [callbacks]

    // cb(data, t): data as from the executable engine ("stdout", "exit code" …),
    // t = when that result arrived
    function run(cmd, maxAge, cb) {
        const r = results[cmd];
        if (r && Date.now() - r.t < maxAge) { cb(r.data, r.t); return; }
        if (waiting[cmd]) { waiting[cmd].push(cb); return; }
        waiting[cmd] = [cb];
        exec.connectSource(cmd);
    }

    property var exec: P5Support.DataSource {
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const t = Date.now();
            cache.results[source] = { t: t, data: data };
            const cbs = cache.waiting[source] || [];
            delete cache.waiting[source];
            cbs.forEach(cb => cb(data, t));
        }
    }
}
