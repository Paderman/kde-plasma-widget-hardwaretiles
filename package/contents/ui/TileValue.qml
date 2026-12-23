// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

// Big number + small unit (+ optional "/ total"), shrinks to fit `maxWidth`.
RowLayout {
    id: val
    property var tile
    property int big: Math.round(tile.u * 1.6)
    property real maxWidth: 1e9
    property bool showTotal: true
    // how far the text may reach past maxWidth into the tile's inner margin
    property real slack: 0
    // size of the unit next to the number
    property real unitShare: 0.48

    // idle fan stop of a graphics card: a word instead of "0 RPM" / "0 %"
    readonly property bool fanStop: tile.ready && tile.src.valid && !!tile.src.reader && tile.src.reader.fanStopped
    readonly property bool isText: tile.ready && (tile.src.isText || fanStop)
    readonly property string num: !tile.ready ? "–" : fanStop ? i18n("Fan stop") : tile.src.numberText
    readonly property string unit: tile.ready && !fanStop ? tile.src.unitText : ""
    readonly property string fullTotal: showTotal && tile.ready && tile.src.totalText ? "/ " + tile.src.totalText : ""
    // texts ("Power-Limit, Temperatur") are set a bit smaller than numbers
    readonly property int base: isText && num.length > 4 ? Math.round(big * 0.62) : big

    TextMetrics { id: mNum; font.pixelSize: val.base; font.weight: Font.Bold; text: val.num }
    TextMetrics { id: mUnit; font.pixelSize: Math.round(val.base * val.unitShare); font.weight: Font.Medium; text: val.unit }
    TextMetrics { id: mTot; font.pixelSize: Math.round(val.base * 0.42); text: val.fullTotal }
    // widths at size px, with the smallest font sizes the labels below keep (7 px)
    function widthAt(px, withTotal) {
        const k = px / base;
        const uPx = Math.max(7, Math.round(px * unitShare)), tPx = Math.max(7, Math.round(px * 0.42));
        return mNum.advanceWidth * k
             + (unit ? mUnit.advanceWidth * uPx / Math.max(1, Math.round(base * unitShare)) + px * 0.1 : 0)
             + (withTotal ? mTot.advanceWidth * tPx / Math.max(1, Math.round(base * 0.42)) + px * 0.15 : 0);
    }
    // "/ total" only if it really fits at the size it would get – otherwise narrow
    // tiles cut it off ("350 MHz / 1,200 M"); it stays in the tooltip. Measured at
    // that size, with the smallest font sizes of the labels (an estimate was off by
    // a few pixels, which is just what decides here).
    readonly property int sizeWithTotal: Math.max(8, Math.floor(Math.min(base, base * maxWidth / Math.max(1, widthAt(base, true)))))
    TextMetrics { id: tNum; font.pixelSize: val.sizeWithTotal; font.weight: Font.Bold; font.features: { "tnum": 1 }; text: val.num }
    TextMetrics { id: tUnit; font.pixelSize: Math.max(7, Math.round(val.sizeWithTotal * val.unitShare)); font.weight: Font.Medium; text: val.unit }
    TextMetrics { id: tTot; font.pixelSize: Math.max(7, Math.round(val.sizeWithTotal * 0.42)); text: val.fullTotal }
    readonly property bool totalFits: {
        if (fullTotal === "") return false;
        const gap = Math.round(sizeWithTotal * 0.1);
        const w = tNum.advanceWidth + (unit ? gap + tUnit.advanceWidth : 0)
                + gap + Math.round(sizeWithTotal * 0.05) + tTot.advanceWidth;
        return w <= maxWidth + slack;
    }
    readonly property string total: totalFits ? fullTotal : ""
    readonly property real natural: widthAt(base, total !== "")
    readonly property int size: Math.max(8, Math.floor(natural > maxWidth && maxWidth > 0 ? base * maxWidth / natural : base))

    spacing: Math.round(size * 0.1)

    QQC2.Label {
        Layout.alignment: Qt.AlignBaseline
        text: val.num
        font.pixelSize: val.size
        font.weight: Font.Bold
        font.features: { "tnum": 1 }
        color: val.tile.ready && val.tile.src.level > 0 ? val.tile.accent : val.tile.fg
        Behavior on color { ColorAnimation { duration: 400 } }
    }
    QQC2.Label {
        color: val.tile.fg
        Layout.alignment: Qt.AlignBaseline
        visible: text !== ""
        text: val.unit
        font.pixelSize: Math.max(7, Math.round(val.size * val.unitShare))
        font.weight: Font.Medium
        opacity: val.tile.lightTheme ? 0.72 : 0.6
    }
    QQC2.Label {
        color: val.tile.fg
        Layout.alignment: Qt.AlignBaseline
        Layout.leftMargin: Math.round(val.size * 0.05)
        visible: text !== ""
        text: val.total
        font.pixelSize: Math.max(7, Math.round(val.size * 0.42))
        opacity: val.tile.lightTheme ? 0.62 : 0.45
    }
}
