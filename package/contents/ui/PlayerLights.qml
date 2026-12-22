// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import "Battery.js" as Battery

// The lights of a game controller as on the device: a row of player lights
// (PS3, PS5, Nintendo, Wii) and a dot in the colour of the light bar (PS4, PS5).
Row {
    id: row
    property var tile
    readonly property string lights: tile.ready && !tile.comparing ? tile.src.reader.lights : ""
    readonly property string bar: Battery.barColor(lights)
    // room for the row, 0 = as much as it needs; in a narrow tile the lights get smaller
    property real maxWidth: 0
    readonly property var dots: Battery.dots(lights)
    // width in units of one light: gaps 0.55, light bar 2.2
    readonly property real units: dots.length * 1.55 + (bar !== "" ? 2.2 : -0.55)
    readonly property real wanted: Math.max(4, Math.round(tile.u * 0.32))
    readonly property real size: maxWidth > 0 && units > 0 ? Math.max(2, Math.min(wanted, maxWidth / units)) : wanted
    visible: lights !== ""
    spacing: size * 0.55

    Repeater {
        model: row.dots
        delegate: Rectangle {
            required property bool modelData
            width: row.size; height: row.size; radius: width / 2
            color: modelData ? row.tile.accent : "transparent"
            border.width: modelData ? 0 : 1
            border.color: Qt.rgba(row.tile.fg.r, row.tile.fg.g, row.tile.fg.b, 0.4)
        }
    }
    Rectangle {
        visible: row.bar !== ""
        width: row.size * 2.2; height: row.size; radius: height / 2
        color: row.bar !== "" ? row.bar : "transparent"
        border.width: 1
        border.color: Qt.rgba(row.tile.fg.r, row.tile.fg.g, row.tile.fg.b, 0.25)
    }
}
