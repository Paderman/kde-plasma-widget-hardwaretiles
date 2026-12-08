// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

// A row of small previews of the screen test's pictures; a click shows that
// picture. Used in the hint of the test window and in the steering of the
// hardware information window. A Flow: it wraps when its width is set narrower.
Flow {
    id: chips
    required property var test            // the ScreenTest window
    property real size: Kirigami.Units.gridUnit * 1.6
    spacing: Kirigami.Units.smallSpacing
    // one row of all previews, for a width not set from outside
    readonly property real rowWidth: test.pages.length * (size + spacing) - spacing

    Repeater {
        model: chips.test.pages
        Rectangle {
            id: chip
            required property var modelData
            required property int index
            readonly property string kind: modelData.kind
            readonly property bool current: index === chips.test.page
            width: chips.size
            height: chips.size
            radius: 3
            clip: true
            color: kind === "color" ? modelData.color
                 : kind === "white" || kind === "text" ? "white"
                 : kind === "card" || kind === "overdrive" ? "#606060" : "black"
            border.width: current ? 3 : 1
            border.color: current ? Kirigami.Theme.highlightColor : Qt.rgba(0.5, 0.5, 0.5, 0.8)

            // a hint of what the picture holds
            Rectangle {                     // gradients
                visible: chip.kind === "gradient"
                anchors.fill: parent
                anchors.margins: 2
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "black" }
                    GradientStop { position: 1; color: "white" }
                }
            }
            Rectangle {                     // black or white level: a field just off it
                visible: chip.kind === "black" || chip.kind === "white"
                anchors.centerIn: parent
                width: parent.width / 2
                height: width
                color: chip.kind === "black" ? "#262626" : "#d0d0d0"
            }
            Rectangle {                     // test card: the circle
                visible: chip.kind === "card"
                anchors.centerIn: parent
                width: parent.width * 0.7
                height: width
                radius: width / 2
                color: "#202020"
                border.color: "white"
            }
            Row {                           // line patterns: stripes
                visible: chip.kind === "lines"
                anchors.centerIn: parent
                spacing: 2
                Repeater {
                    model: Math.floor(chips.size / 4)
                    Rectangle { width: 2; height: chips.size - 6; color: "white" }
                }
            }
            Column {                        // text: lines
                visible: chip.kind === "text"
                anchors.centerIn: parent
                spacing: 2
                Repeater {
                    model: Math.floor((chips.size - 6) / 3)
                    Rectangle { width: chips.size - 8; height: 1; color: "#404040" }
                }
            }
            Repeater {                      // speeds: bars at different places
                model: chip.kind === "speeds" ? 3 : 0
                Rectangle {
                    required property int index
                    x: 3 + index * (chips.size - 9) / 2
                    y: 3 + index * (chips.size - 6) / 3
                    width: 3
                    height: (chips.size - 6) / 3
                    color: "#b4b4b4"
                }
            }
            Rectangle {                     // overdrive: a dark bar on grey
                visible: chip.kind === "overdrive"
                anchors.centerIn: parent
                width: parent.width / 5
                height: parent.height - 4
                color: "#202020"
            }
            Text {                          // moving text
                visible: chip.kind === "scroll"
                anchors.centerIn: parent
                color: "#d0d0d0"
                font.pixelSize: chips.size * 0.5
                font.weight: Font.Bold
                text: "Ab"
            }
            Rectangle {                     // motion: the bar
                visible: chip.kind === "motion"
                anchors.centerIn: parent
                width: parent.width / 5
                height: parent.height - 4
                color: "#b4b4b4"
            }
            // keep the highlight on top of the previews
            Rectangle {
                anchors.fill: parent
                color: "transparent"
                radius: parent.radius
                border.width: parent.border.width
                border.color: parent.border.color
            }

            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: chips.test.show(chip.index)
            }
            QQC2.ToolTip.visible: area.containsMouse
            QQC2.ToolTip.text: (chip.index + 1) + " · " + chip.modelData.name
            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
        }
    }
}
