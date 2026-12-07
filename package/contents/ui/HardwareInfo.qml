// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support
import "HwInfo.js" as HwInfo
import "UpdateCheck.js" as UpdateCheck

// Window with the facts of one graphics card or of the system (model, driver,
// graphics BIOS, memory, limits, PCIe, monitors …). The facts are read only
// when the window is opened (hw-info.sh); "Copy" puts them on the clipboard
// as plain text – for forums and bug reports. No serial numbers.
// A normal window, not a popup: under Wayland a popup belongs to the window
// that has the focus – opened from the context menu it was closed together
// with the menu. A window also stays open while one looks elsewhere.
Window {
    id: info
    flags: Qt.Dialog
    title: i18n("Hardware information") + " – " + i18n("Hardware Tiles")
    color: Kirigami.Theme.backgroundColor
    Kirigami.Theme.colorSet: Kirigami.Theme.Window
    Kirigami.Theme.inherit: false
    minimumWidth: Math.round(u * 22)
    minimumHeight: Math.round(u * 12)

    property var devices: []          // [{ key: PCI address | "system", title }]
    property string current: ""
    property var rows: []
    property bool loading: false
    property bool copied: false
    readonly property real u: Kirigami.Units.gridUnit
    readonly property string currentTitle: {
        const d = devices.find(x => x.key === current);
        return d ? d.title : "";
    }
    // built when loading, not as a binding: in onCurrentChanged a binding on
    // `current` may still hold the previous device's command
    function commandFor(key) {
        const script = Qt.resolvedUrl("../code/hw-info.sh").toString().replace(/^file:\/\//, "");
        const arg = key === "system" ? "system"
                  : /^([0-9a-fA-F]{4}:)?[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$/.test(key) ? key : "";
        return arg ? "sh '" + script + "' " + arg : "";
    }
    property string pending: ""       // source whose answer is awaited

    function openFor(key) {
        current = devices.some(d => d.key === key) ? key : (devices.length ? devices[0].key : "");
        load();
        if (!visible) {
            width = Math.round(u * 36);
            height = Math.round(u * 28);
        }
        show();
        raise();
        requestActivate();
    }
    function load() {
        rows = [];
        copied = false;
        const cmd = commandFor(current);
        if (!cmd) { loading = false; pending = ""; return; }
        loading = true;
        // a new source string each time: the engine would otherwise hand back the old result
        pending = cmd + " #" + Date.now();
        exec.connectSource(pending);
    }
    onCurrentChanged: if (visible) load()

    readonly property var fmt: ({
        num: (v, d) => Number(v).toLocaleString(Qt.locale(), "f", d || 0),
        date: (y, m, d) => new Date(y, m - 1, d).toLocaleDateString(Qt.locale(), Locale.ShortFormat),
        translate: (...a) => i18n(...a)
    })

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            if (source !== info.pending) return;   // an older request (other tab)
            info.loading = false;
            const out = String(data["stdout"] || "");
            info.rows = info.current === "system" ? HwInfo.systemRows(out, info.fmt, UpdateCheck.current)
                                                  : HwInfo.gpuRows(out, info.fmt);
        }
    }

    // clipboard: QML has no direct access – a hidden text field copies its text
    TextEdit { id: clip; visible: false }
    function copyAll() {
        clip.text = HwInfo.asText(currentTitle, rows);
        clip.selectAll();
        clip.copy();
        copied = true;
        copiedTimer.restart();
    }
    Timer { id: copiedTimer; interval: 2500; onTriggered: info.copied = false }

    Shortcut { sequences: [StandardKey.Cancel]; onActivated: info.close() }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing * 2
        spacing: Kirigami.Units.largeSpacing

        RowLayout {
            Layout.fillWidth: true
            Kirigami.Icon {
                source: info.current === "system" ? "computer" : "video-display"
                implicitWidth: Kirigami.Units.iconSizes.medium
                implicitHeight: implicitWidth
            }
            Kirigami.Heading {
                Layout.fillWidth: true
                level: 3
                text: i18n("Hardware information")
                elide: Text.ElideRight
            }
        }

        // one tab per graphics card and one for the system
        QQC2.TabBar {
            id: tabs
            Layout.fillWidth: true
            visible: info.devices.length > 1
            currentIndex: Math.max(0, info.devices.findIndex(d => d.key === info.current))
            Repeater {
                model: info.devices
                QQC2.TabButton {
                    required property var modelData
                    text: modelData.title
                    width: implicitWidth
                    onClicked: info.current = modelData.key
                }
            }
        }

        QQC2.ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

            GridLayout {
                id: grid
                width: scroll.availableWidth
                columns: 2
                columnSpacing: info.u
                rowSpacing: Math.round(Kirigami.Units.smallSpacing * 1.5)
                Repeater {
                    // label and value as two cells of the grid
                    model: {
                        const cells = [];
                        for (let i = 0; i < info.rows.length; ++i)
                            cells.push({ text: info.rows[i].label, head: true }, { text: info.rows[i].value, head: false });
                        return cells;
                    }
                    Kirigami.SelectableLabel {
                        required property var modelData
                        Layout.alignment: Qt.AlignTop
                        Layout.fillWidth: !modelData.head
                        Layout.maximumWidth: modelData.head ? info.u * 12 : -1
                        text: modelData.text
                        wrapMode: Text.Wrap
                        opacity: modelData.head ? 0.7 : 1
                        font.features: { "tnum": 1 }
                    }
                }
            }
            QQC2.BusyIndicator {
                anchors.centerIn: parent
                running: info.loading
                visible: running
            }
            QQC2.Label {
                anchors.centerIn: parent
                visible: !info.loading && info.rows.length === 0
                text: i18n("No information found")
                opacity: 0.6
            }
        }

        RowLayout {
            Layout.fillWidth: true
            QQC2.Label {
                Layout.fillWidth: true
                text: i18n("Read from the system when the window opens – without serial numbers.")
                font: Kirigami.Theme.smallFont
                wrapMode: Text.Wrap
                opacity: 0.6
            }
            QQC2.Button {
                icon.name: info.copied ? "checkmark" : "edit-copy"
                text: info.copied ? i18n("Copied") : i18n("Copy")
                enabled: info.rows.length > 0
                onClicked: info.copyAll()
            }
        }
    }
}
