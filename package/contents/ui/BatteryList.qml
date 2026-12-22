// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.plasma5support as P5Support
import "Battery.js" as Battery

// Connected devices with a battery, for menus and the source editor.
QtObject {
    id: list
    property var devices: []
    function refresh() {
        _exec.connectSource("sh '" + Qt.resolvedUrl("../code/batteries.sh").toString().replace(/^file:\/\//, "") + "'");
    }
    property var _exec: P5Support.DataSource {
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const d = Battery.parse(data["stdout"]);
            // unchanged: keep the list, an open menu would be rebuilt
            if (JSON.stringify(d) !== JSON.stringify(list.devices)) list.devices = d;
        }
    }
    Component.onCompleted: refresh()
}
