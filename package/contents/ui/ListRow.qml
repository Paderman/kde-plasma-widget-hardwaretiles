// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.quickcharts as Charts
import "Hardware.js" as Hardware

// List view: one tile as a line – dot, name, bar (or a small history line) and
// value. The columns have fixed shares of the width, so they line up from row to
// row. `tile` is the SensorTile, `graph` its own style is the history graph.
RowLayout {
    id: row
    property var tile
    property bool graph: false
    readonly property real u: tile.u
    readonly property var src: tile.src
    // texts ("Power limit", "Gen 4 ×16") have no bar and use its room
    readonly property bool plain: !tile.ready || src.isText || src.reader.isPcie || src.isCurve
    // fan curve: the fan speed, with the temperature it belongs to
    readonly property bool curve: tile.ready && src.isCurve
    readonly property string note: tile.ready && src.reader.isBattery ? src.detailText : ""
    readonly property real barWidth: Math.max(u * 2.5, width * 0.24)
    readonly property real valueWidth: Math.max(u * 4.2, width * 0.22)
    spacing: Math.round(u * 0.4)

    Rectangle {
        Layout.preferredWidth: Math.round(row.u * 0.4)
        Layout.preferredHeight: Layout.preferredWidth
        radius: width / 2
        color: row.tile.accent
        Behavior on color { ColorAnimation { duration: 400 } }
    }
    QQC2.Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: !row.tile.ready ? "" : (row.tile.headerText || row.src.label)
        color: row.tile.fg
        elide: Text.ElideRight
        maximumLineCount: 1
        font.pixelSize: Math.round(row.u * 0.72)
        opacity: row.tile.lightTheme ? 0.9 : 0.85
    }
    PlayerLights { tile: row.tile; maxWidth: row.u * 2.2 }
    QQC2.Label {
        visible: text !== ""
        Layout.maximumWidth: row.width * 0.24
        text: row.note
        color: row.tile.fg
        elide: Text.ElideRight
        font.pixelSize: Math.round(row.u * 0.58)
        opacity: row.tile.lightTheme ? 0.75 : 0.65
    }

    // compare tile: one value per graphics card, in the colour of the card
    Repeater {
        model: row.tile.comparing ? row.tile.srcs : []
        delegate: RowLayout {
            required property var modelData
            spacing: Math.round(row.u * 0.25)
            Rectangle {
                Layout.preferredWidth: Math.round(row.u * 0.3)
                Layout.preferredHeight: Layout.preferredWidth
                radius: width / 2
                color: Hardware.gpuColor(modelData.slot, row.tile.lightTheme)
            }
            QQC2.Label {
                text: modelData.src.formatted
                color: modelData.src.level > 0 ? modelData.src.color : row.tile.fg
                font.pixelSize: Math.round(row.u * 0.72)
                font.weight: Font.Bold
                font.features: { "tnum": 1 }
            }
        }
    }

    Item {
        id: bar
        visible: !row.tile.comparing && !row.plain
        Layout.preferredWidth: row.barWidth
        Layout.maximumWidth: row.barWidth
        Layout.preferredHeight: row.graph ? Math.round(row.u * 1.2) : Math.max(3, Math.round(row.u * 0.36))
        SmoothValue { id: smooth; to: row.tile.ready ? row.src.fraction : 0 }
        Rectangle {
            visible: !row.graph
            anchors.fill: parent
            radius: height / 2
            color: Qt.rgba(row.tile.fg.r, row.tile.fg.g, row.tile.fg.b, 0.10)
        }
        Rectangle {
            visible: !row.graph
            height: parent.height
            width: smooth.value > 0.005 ? Math.max(height, parent.width * smooth.value) : 0
            radius: height / 2
            color: row.tile.accent
        }
        Repeater {
            model: row.graph ? [] : row.tile.thresholdMarkers
            delegate: Rectangle {
                required property var modelData
                width: 2; radius: 1
                height: bar.height + 4
                y: -2
                x: bar.width * modelData.pos - 1
                color: modelData.color
                opacity: 0.9
            }
        }
        Loader {
            anchors.fill: parent
            active: row.graph
            sourceComponent: Charts.LineChart {
                interpolate: true
                lineWidth: Math.max(1, row.u * 0.08)
                fillOpacity: 0.25
                direction: Charts.XYChart.ZeroAtEnd
                yRange {
                    from: row.tile.ready ? row.src.minimum : 0
                    to: row.tile.ready ? row.src.maximum : 100
                    automatic: false
                }
                colorSource: Charts.SingleValueSource { value: row.tile.accent }
                valueSources: row.tile.ready ? [row.src.history] : []
            }
        }
    }
    Item {
        visible: !row.tile.comparing
        Layout.preferredWidth: row.valueWidth + (row.plain ? row.barWidth + row.spacing : 0)
        Layout.maximumWidth: Layout.preferredWidth
        Layout.fillHeight: true
        QQC2.Label {
            visible: row.curve
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: !row.curve ? "" : (row.src.yReader.valid ? row.src.yReader.formatted : "–") + (row.src.valid ? "  @ " + row.src.formatted : "")
            color: row.tile.fg
            font.pixelSize: Math.round(row.u * 0.78)
            font.weight: Font.Bold
            font.features: { "tnum": 1 }
        }
        TileValue {
            visible: !row.curve
            unitShare: 0.68
            tile: row.tile
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            big: Math.round(row.u * (isText ? 1.2 : 0.95))
            maxWidth: parent.width
        }
    }
}
