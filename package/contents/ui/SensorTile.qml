// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Effects
import org.kde.kirigami as Kirigami
import org.kde.quickcharts as Charts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import "Explain.js" as Explain
import "Defaults.js" as Defaults

// A single card. `src` is a SensorSource.
Rectangle {
    id: card

    property var src: null
    property string style: "ring"
    property string tileStyle: "glass"
    // text colour of the "clear" style: "theme", "light" or "dark". Without a tile
    // surface the wallpaper decides what is readable, not the colour scheme – the
    // tile then takes the text and background colour of a dark or light scheme,
    // so rings, warning colours and the halo follow as well
    property string textMode: "theme"
    readonly property string forcedText: tileStyle === "clear" && (textMode === "light" || textMode === "dark") ? textMode : ""
    Kirigami.Theme.textColor: forcedText === "light" ? "#fcfcfc" : forcedText === "dark" ? "#232629"
                              : parent ? parent.Kirigami.Theme.textColor : "#fcfcfc"
    Kirigami.Theme.backgroundColor: forcedText === "light" ? "#202326" : forcedText === "dark" ? "#ffffff"
                                    : parent ? parent.Kirigami.Theme.backgroundColor : "#202326"
    // background opacity of the widget (0…1). The less of it there is, the more
    // solid the tile's own backing gets – text keeps its contrast on any wallpaper
    property real fillFactor: 1
    // how solid the backing gets at 0 % background (setting "tile opacity")
    property real backing: 0.85
    property real scale_: 1.0
    // drag & drop state (set by FullView)
    property bool dragging: false
    // graphics card marker (several GPUs without sections); transparent = none
    property color gpuColor: "transparent"
    // compare tile: [{src, slot, tag}] – one source per graphics card
    property var srcs: []
    readonly property bool comparing: srcs.length > 1 && style !== "curve"
    // narrow PCIe tile: short title (the section header already names the card)
    // in a GPU section the header already names the card
    property bool inSection: false
    readonly property bool compactPcie: ready && src.reader.isPcie && style === "value" && (inSection || width < u * 11)
    readonly property string headerText: compactPcie ? "PCIe" : ""
    opacity: dragging ? 0.35 : 1
    // off while the edit mode fades the tile out itself (removing)
    property bool fadeBehavior: true
    Behavior on opacity { enabled: card.fadeBehavior; NumberAnimation { duration: 150 } }

    // ring size: every ring tile reports the size it could have (ringNatural);
    // FullView sets ringLimit to the smallest, so all rings are the same size –
    // a name on two lines ("VRAM-Temperatur") no longer makes one ring smaller
    property real ringNatural: 0
    property real ringLimit: 0
    // same for the name: extra height of a two-line name (ringExtra), the
    // largest of all rings (ringExtraMax) – rings are placed as if every name
    // were that high, so they stay level
    property real ringExtra: 0
    property real ringExtraMax: 0
    readonly property bool ready: src !== null && src !== undefined
    readonly property color fg: Kirigami.Theme.textColor
    readonly property bool lightTheme: Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Light
    readonly property color accent: ready ? src.color : Kirigami.Theme.highlightColor
    readonly property real u: Kirigami.Units.gridUnit * scale_
    // "clear": no fill at all, only a thin frame; the content gets a soft halo
    // (dark behind light text, light behind dark text) so it stays readable on
    // any wallpaper
    readonly property bool clear: tileStyle === "clear"

    // list view: a line instead of a tile; graph = its own style is the history graph
    readonly property bool row: style === "row"
    property bool rowGraph: false

    radius: Math.round(u * (row ? 0.4 : 0.75))
    clip: true

    // dark themes: a faint light film over the background; light themes: bright,
    // nearly opaque cards – a light film over a grey (translucent) background
    // would only look muddy
    readonly property color bg: Kirigami.Theme.backgroundColor
    // light: filled = nearly opaque, glass = clearly see-through, outline = only a
    // faint brightening so the grey background does not shine through untouched
    color: clear ? "transparent"
         : lightTheme ? Qt.rgba(bg.r, bg.g, bg.b, tileStyle === "solid" ? 0.95 : tileStyle === "outline" ? 0.3 : 0.4)
         : tileStyle === "outline" ? "transparent"
         : tileStyle === "solid" ? Qt.rgba(fg.r, fg.g, fg.b, 0.07)
         : Qt.rgba(fg.r, fg.g, fg.b, 0.045)
    border.width: tileStyle === "solid" && !lightTheme ? 0 : 1
    border.color: clear ? Qt.rgba(fg.r, fg.g, fg.b, lightTheme ? 0.45 : 0.38)
                : tileStyle === "outline" ? Qt.rgba(accent.r, accent.g, accent.b, 0.45)
                                          : Qt.rgba(fg.r, fg.g, fg.b, lightTheme ? 0.13 : 0.09)
    Behavior on border.color { ColorAnimation { duration: 400 } }

    // backing in the theme colour below the tile's fill (negative z = behind the
    // tile's own colour): stands in for the widget background that was faded out
    Rectangle {
        anchors.fill: parent
        z: -1
        radius: card.radius
        visible: card.fillFactor < 1 && !card.clear
        color: Qt.rgba(card.bg.r, card.bg.g, card.bg.b, (1 - card.fillFactor) * card.backing)
    }

    // stripe on the left edge in the colour of the tile's graphics card
    Rectangle {
        visible: card.gpuColor.a > 0
        z: 2
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: card.radius
        anchors.bottomMargin: card.radius
        width: Math.max(2, Math.round(card.u * 0.18))
        radius: width / 2
        color: card.gpuColor
    }

    // soft accent wash in the corner – reacts to warn/crit colour
    Rectangle {
        visible: card.tileStyle !== "outline" && !card.clear
        anchors.fill: parent
        radius: card.radius
        opacity: card.ready && card.src.level > 0 ? (card.lightTheme ? 0.12 : 0.22) : (card.lightTheme ? 0.05 : 0.10)
        Behavior on opacity { NumberAnimation { duration: 400 } }
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: card.accent }
            GradientStop { position: 1.0; color: "transparent" }
        }
    }

    // pulsing ring when critical
    Rectangle {
        anchors.fill: parent
        radius: card.radius
        color: "transparent"
        border.width: 2
        border.color: Defaults.critColor(card.lightTheme)
        visible: card.ready && card.src.level === 2
        SequentialAnimation on opacity {
            running: card.ready && card.src.level === 2
            loops: Animation.Infinite
            NumberAnimation { from: 0.15; to: 0.9; duration: 900; easing.type: Easing.InOutSine }
            NumberAnimation { from: 0.9; to: 0.15; duration: 900; easing.type: Easing.InOutSine }
        }
    }

    // native Plasma tooltip: its own window, never clipped by the widget
    // true while the tile's context menu is open – the tooltip would cover it
    property bool menuOpen: false
    // "Edit tiles" mode: no tooltips while editing
    property bool arranging: false
    onMenuOpenChanged: if (menuOpen) tip.hideImmediately()

    TipArea {
        id: tip
        anchors.fill: parent
        z: 100
        wanted: card.ready && !card.dragging && !card.menuOpen && !card.arranging
        mainText: card.ready ? card.src.label : ""
        subText: {
            if (!card.ready) return "";
            const lines = [];
            const about = Explain.about(card.src.cfg, (...a) => i18n(...a));
            if (card.comparing) {
                card.srcs.forEach(e => lines.push(e.tag + ": " + e.src.formatted + (e.src.totalText ? " / " + e.src.totalText : "")));
                if (about) lines.push("", about);
                return lines.join("\n");
            }
            if (card.src.fullName && card.src.fullName !== card.src.label) lines.push(card.src.fullName);
            if (card.src.cfg.style === "curve") {
                if (card.src.valid && card.src.yReader.valid)
                    lines.push(i18n("Fan %1 at %2", card.src.yReader.formatted, card.src.formatted));
            } else {
                lines.push(card.src.formatted + (card.src.totalText ? " / " + card.src.totalText
                                                                   + "  (" + card.src.percentOf(card.src.value) + " %)" : ""));
                if (card.src.swapText) lines.push(card.src.swapText);
                if (!card.src.isText && !card.src.reader.isBattery && !isNaN(card.src.peak))
                    lines.push(i18n("Highest since start: %1", card.src.reader.format(card.src.peak)));
            }
            if (card.src.detailText) lines.push(card.src.detailText);
            if (card.src.reader.chargeUnknown) lines.push(i18n("This controller does not report its charge while it is charging."));
            const age = card.src.reader.chargeAge;
            if (age >= 60) lines.push(i18np("Charge last changed %1 hour ago", "Charge last changed %1 hours ago", Math.floor(age / 60)));
            else if (age > 0) lines.push(i18np("Charge last changed %1 minute ago", "Charge last changed %1 minutes ago", age));
            if (card.src.reader.supplyText) lines.push(card.src.reader.supplyText);
            if (card.src.reader.player > 0) lines.push(i18n("Player %1", card.src.reader.player));
            if (card.src.reader.clientsText) lines.push(card.src.reader.clientsText);
            if (card.src.reader.fansText) lines.push(card.src.reader.fansText);
            if (card.src.reader.fanStopped)
                lines.push(i18n("Fan stop: the card has switched its fans off because it is cool enough. That is intended."));
            // plain-language part: what it measures, what the value means, thresholds
            const explain = [];
            if (about) explain.push(about);
            const nowText = card.src.valid ? Explain.now(card.src.cfg, card.src.formatted, card.src.value, (...a) => i18n(...a)) : "";
            if (nowText) explain.push(i18n("Now: %1", nowText));
            const th = card.thresholdText;
            if (th) explain.push(th);
            if (explain.length) lines.push("", explain.join("\n"));
            return lines.join("\n");
        }
        textFormat: Text.PlainText
        icon: "utilities-system-monitor"
    }

    // "Normal – Warnung ab 75 °C, kritisch ab 85 °C" (only for numeric tiles with thresholds)
    readonly property string thresholdText: {
        if (!ready || src.isText || !src.valid || src.cfg.style === "curve") return "";
        const w = src.warn, c = src.crit, lw = src.lowWarn, lc = src.lowCrit;
        const f = v => src.reader.format(v) + (src.relThresholds ? " (" + src.percentOf(v) + " %)" : "");
        const high = w > 0 || c > 0;
        if (!high && !src.hasLow) return "";
        if (src.low && src.level === 2) return i18n("Critical – below the threshold of %1.", f(lc));
        if (src.low && src.level === 1) return i18n("Low – below the warning threshold of %1.", f(lw));
        if (src.hasLow && high && src.level === 0)
            return i18n("In the normal range between %1 and %2.", f(lw > 0 ? lw : lc), f(w > 0 ? w : c));
        if (src.hasLow && src.level === 0) {
            if (lw > 0 && lc > 0) return i18n("In the normal range · warning below %1, critical below %2.", f(lw), f(lc));
            return lw > 0 ? i18n("In the normal range · warning below %1.", f(lw)) : i18n("In the normal range · critical below %1.", f(lc));
        }
        if (src.level === 2) return i18n("Critical – above the threshold of %1.", f(c));
        if (src.level === 1) return i18n("Elevated – above the warning threshold of %1.", f(w));
        if (w > 0 && c > 0) return i18n("In the normal range · warning from %1, critical from %2.", f(w), f(c));
        return w > 0 ? i18n("In the normal range · warning from %1.", f(w)) : i18n("In the normal range · critical from %1.", f(c));
    }

    readonly property var thresholdMarkers: {
        if (!ready) return [];
        const m = [];
        const span = Math.max(1e-9, src.maximum - src.minimum);
        if (src.warn > src.minimum && src.warn < src.maximum) m.push({ pos: (src.warn - src.minimum) / span, color: Defaults.warnColor(card.lightTheme) });
        if (src.crit > src.minimum && src.crit < src.maximum) m.push({ pos: (src.crit - src.minimum) / span, color: Defaults.critColor(card.lightTheme) });
        if (src.lowWarn > src.minimum && src.lowWarn < src.maximum) m.push({ pos: (src.lowWarn - src.minimum) / span, color: Defaults.warnColor(card.lightTheme) });
        if (src.lowCrit > src.minimum && src.lowCrit < src.maximum) m.push({ pos: (src.lowCrit - src.minimum) / span, color: Defaults.critColor(card.lightTheme) });
        return m;
    }

    implicitWidth: u * 8
    implicitHeight: row ? u * 1.9
                  : style === "ring" ? u * 7.4
                  : style === "curve" ? u * 9.5
                  : style === "graph" ? u * 7.4
                  : style === "bar" ? (comparing ? Math.max(u * 5.0, u * (2.8 + srcs.length * 1.75))
                                                 : Math.max(u * 5.0, loader.item ? loader.item.implicitHeight + pad * 2 : 0))
                  : comparing ? Math.max(u * 5.0, u * (2.6 + srcs.length * 1.3))
                  : Math.max(u * 5.0, loader.item ? loader.item.implicitHeight + pad * 2 : 0)
    readonly property real pad: Math.round(u * 0.7)

    // "clear": soft halo behind the content. Dark text on a light theme needs a
    // denser halo than light text needs a shadow – there the halo is laid twice
    component Halo: MultiEffect {
        shadowEnabled: true
        shadowColor: card.lightTheme ? "white" : Qt.rgba(0, 0, 0, 0.85)
        shadowBlur: card.lightTheme ? 0.3 : 0.45
        blurMax: 12
        shadowHorizontalOffset: 0
        shadowVerticalOffset: card.lightTheme ? 0 : 1
    }
    Item {
        anchors.fill: parent
        anchors.margins: card.pad
        anchors.topMargin: card.row ? 0 : card.pad
        anchors.bottomMargin: card.row ? 0 : card.pad
        layer.enabled: card.clear && card.lightTheme
        layer.effect: Halo { }
        Loader {
            id: loader
            anchors.fill: parent
            // device switched off: the tile keeps its place, dimmed
            opacity: card.ready && !card.comparing && card.src.reader.absent ? 0.45 : 1
            Behavior on opacity { NumberAnimation { duration: 400 } }
            layer.enabled: card.clear
            layer.effect: Halo { }
            sourceComponent: card.row ? rowStyle
                           : card.comparing ? compareStyle
                           : card.style === "curve" ? curveStyle
                           : card.style === "bar" ? barStyle
                           : card.style === "graph" ? graphStyle
                           : card.style === "value" ? valueStyle
                           : ringStyle
        }
    }

    // ------------------------------------------------------------------ list
    Component {
        id: rowStyle
        Item {
            ListRow {
                tile: card
                graph: card.rowGraph
                anchors.fill: parent
                // "Edit tiles": the × sits at the right end
                anchors.rightMargin: card.arranging ? Math.round(card.u * 1.3) : 0
            }
        }
    }

    // ------------------------------------------------------------------ ring
    Component {
        id: ringStyle
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            TileHeader {
                id: ringHeader
                tile: card
                Layout.fillWidth: true
                onExtraHeightChanged: card.ringExtra = extraHeight
                Component.onCompleted: card.ringExtra = extraHeight
            }
            Item {
                id: ringArea
                Layout.fillWidth: true
                Layout.fillHeight: true
                readonly property real natural: Math.max(0, Math.min(width, height * 1.1))
                onNaturalChanged: card.ringNatural = natural
                Component.onCompleted: card.ringNatural = natural
                Component.onDestruction: card.ringNatural = 0
                RingGauge {
                    id: gauge
                    anchors.horizontalCenter: parent.horizontalCenter
                    // placed as if the name were as high as the highest ring name, so rings stay level
                    y: {
                        const e = ringHeader.extraHeight, emax = Math.max(e, card.ringExtraMax);
                        return emax - e + (ringArea.height + e - emax - height) / 2;
                    }
                    width: card.ringLimit > 0 ? Math.min(ringArea.natural, card.ringLimit) : ringArea.natural
                    height: width
                    fraction: card.ready ? card.src.fraction : 0
                    color: card.accent
                    trackColor: Qt.rgba(card.fg.r, card.fg.g, card.fg.b, card.lightTheme ? 0.09 : 0.10)
                    glowOpacity: card.lightTheme ? 0.12 : 0.22
                    markers: card.thresholdMarkers
                }
                TileValue {
                    tile: card
                    anchors.centerIn: gauge
                    anchors.verticalCenterOffset: gauge.height * 0.03
                    big: Math.round(Math.max(card.u * 0.8, gauge.height * 0.25))
                    maxWidth: gauge.width * 0.62
                }
                // in the gap at the bottom of the ring
                PlayerLights {
                    tile: card
                    anchors.horizontalCenter: gauge.horizontalCenter
                    anchors.bottom: gauge.bottom
                    anchors.bottomMargin: gauge.height * 0.1
                    maxWidth: gauge.width * 0.45
                }
            }
        }
    }

    // ------------------------------------------------------------------- bar
    Component {
        id: barStyle
        ColumnLayout {
            id: barCol
            spacing: Math.round(card.u * 0.3)
            TileHeader { tile: card; Layout.fillWidth: true }
            Item { Layout.fillHeight: true }
            RowLayout {
                Layout.fillWidth: true
                TileValue {
                    id: barValue
                    tile: card
                    big: Math.round(card.u * 1.35)
                    maxWidth: barCol.width
                    slack: card.pad * 0.5
                }
                Item { Layout.fillWidth: true; visible: !barNote.visible }
                // batteries: lights of the controller, "Charging", "Not connected"
                Item {
                    id: barNote
                    visible: card.ready && card.src.reader.isBattery
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignBottom
                    implicitHeight: noteCol.height
                    Column {
                        id: noteCol
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        spacing: Math.round(card.u * 0.15)
                        PlayerLights {
                            tile: card
                            anchors.right: parent.right
                            maxWidth: noteCol.width
                            bottomPadding: noteText.visible ? 0 : Math.round(card.u * 0.2)
                        }
                        QQC2.Label {
                            id: noteText
                            visible: text !== ""
                            text: card.ready ? card.src.detailText : ""
                            color: card.fg
                            width: parent.width
                            horizontalAlignment: Text.AlignRight
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            font.pixelSize: Math.round(card.u * 0.6)
                            opacity: card.lightTheme ? 0.75 : 0.65
                        }
                    }
                }
                QQC2.Label {
                    color: card.fg
                    Layout.alignment: Qt.AlignBottom
                    // only if it fits next to the value – narrow tiles would cut it off ("100 9")
                    visible: card.ready && card.src.valid && !card.src.isText && card.src.totalText === ""
                         && card.src.unitText !== "%"
                         && barValue.implicitWidth + implicitWidth + card.u * 0.5 <= barCol.width
                    text: card.ready ? Math.round(card.src.fraction * 100) + " %" : ""
                    font.pixelSize: Math.round(card.u * 0.6)
                    font.features: { "tnum": 1 }
                    opacity: card.lightTheme ? 0.65 : 0.45
                }
            }
            Item {
                id: barBox
                Layout.fillWidth: true
                Layout.preferredHeight: Math.round(card.u * 0.5)
                SmoothValue { id: barSmooth; to: card.ready ? card.src.fraction : 0 }
                readonly property real shown: barSmooth.value

                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: Qt.rgba(card.fg.r, card.fg.g, card.fg.b, 0.10)
                }
                // glow
                Rectangle {
                    x: -height * 0.17; y: -height * 0.17
                    height: parent.height * 1.34
                    width: barBox.shown > 0.005 ? Math.max(height, parent.width * barBox.shown + height * 0.34) : 0
                    radius: height / 2
                    color: card.accent
                    opacity: card.lightTheme ? 0.1 : 0.2
                }
                Rectangle {
                    height: parent.height
                    width: barBox.shown > 0.005 ? Math.max(height, parent.width * barBox.shown) : 0
                    radius: height / 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.lighter(card.accent, card.lightTheme ? 1.25 : 1.4) }
                        GradientStop { position: 1.0; color: card.accent }
                    }
                }
                Repeater {
                    model: card.thresholdMarkers
                    delegate: Rectangle {
                        required property var modelData
                        width: 2; radius: 1
                        height: barBox.height + 6
                        y: -3
                        x: barBox.width * modelData.pos - 1
                        color: modelData.color
                        opacity: 0.9
                    }
                }
            }
        }
    }

    // ----------------------------------------------------------------- graph
    Component {
        id: graphStyle
        ColumnLayout {
            id: graphCol
            spacing: Kirigami.Units.smallSpacing
            TileHeader { tile: card; Layout.fillWidth: true }
            TileValue {
                tile: card
                big: Math.round(card.u * 1.35)
                maxWidth: graphCol.width
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                // baseline grid
                Repeater {
                    model: 3
                    Rectangle {
                        required property int index
                        width: parent.width; height: 1
                        y: Math.round(parent.height * (index + 1) / 4)
                        color: Qt.rgba(card.fg.r, card.fg.g, card.fg.b, 0.06)
                    }
                }
                Charts.LineChart {
                    anchors.fill: parent
                    interpolate: true
                    lineWidth: Math.max(1.5, card.u * 0.11)
                    fillOpacity: 0.3
                    direction: Charts.XYChart.ZeroAtEnd
                    yRange {
                        from: card.ready ? card.src.minimum : 0
                        to: card.ready ? card.src.maximum : 100
                        automatic: false
                    }
                    colorSource: Charts.SingleValueSource { value: card.accent }
                    valueSources: card.ready ? [card.src.history] : []
                }
            }
        }
    }

    // --------------------------------------------------------------- compare
    Component {
        id: compareStyle
        CompareView { tile: card }
    }

    // ----------------------------------------------------------------- curve
    Component {
        id: curveStyle
        FanCurve { tile: card }
    }

    // ----------------------------------------------------------------- value
    Component {
        id: valueStyle
        ColumnLayout {
            id: valueCol
            spacing: 0
            // narrow PCIe tile: only "Gen 3 ×8" – card name and slot details are in the tooltip
            readonly property bool compact: card.compactPcie
            TileHeader { tile: card; Layout.fillWidth: true }
            // device name (e.g. graphics card of the PCIe tile)
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: Math.round(card.u * 0.25)
                visible: card.ready && card.src.subtitleText !== "" && !valueCol.compact
                spacing: 0
                QQC2.Label {
                    color: card.fg
                    Layout.fillWidth: true
                    text: card.ready ? card.src.subtitleText : ""
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.pixelSize: Math.round(card.u * 0.78)
                    font.weight: Font.DemiBold
                    opacity: 0.9
                }
                QQC2.Label {
                    color: card.fg
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: card.ready ? card.src.subtitleInfo : ""
                    elide: Text.ElideRight
                    font.pixelSize: Math.round(card.u * 0.55)
                    opacity: 0.5
                }
            }
            Item { Layout.fillHeight: true }
            TileValue {
                tile: card
                big: Math.round(card.u * (card.ready && card.src.detailText && !valueCol.compact ? 1.45 : 1.7))
                maxWidth: valueCol.width
                slack: card.pad * 0.5
            }
            QQC2.Label {
                Layout.fillWidth: true
                Layout.topMargin: Math.round(card.u * 0.15)
                visible: text !== "" && !valueCol.compact
                text: card.ready ? card.src.detailText : ""
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.pixelSize: Math.max(8, Math.round(card.u * 0.55))
                lineHeight: 1.1
                color: card.ready && card.src.level > 0 ? card.accent : card.fg
                opacity: card.ready && card.src.level > 0 ? 0.95 : 0.55
            }
            PlayerLights { tile: card; maxWidth: valueCol.width; Layout.topMargin: Math.round(card.u * 0.2) }
            Item { Layout.fillHeight: true }
        }
    }
}
