// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick

// A value that glides to its new level (rings, bars) – but only for changes you
// can see. Small ones are shown at once: with dozens of tiles updating every
// 1.5 s, gliding every 1 % step kept the widget drawing about half of the time
// (about 40 % of its processor load) for movements nobody notices.
QtObject {
    id: sv

    property real to: 0            // the real value (fraction 0…1)
    property real value: 0         // what is drawn
    property real jump: 0.03       // changes below this are shown at once
    property int duration: 700

    onToChanged: {
        const t = isFinite(to) ? to : 0;       // NaN would stick in the animation
        if (!anim.running && Math.abs(t - value) < jump) { value = t; return; }
        anim.to = t;
        anim.restart();
    }
    property NumberAnimation anim: NumberAnimation {
        target: sv
        property: "value"
        duration: sv.duration
        easing.type: Easing.OutCubic
    }
    Component.onCompleted: value = isFinite(to) ? to : 0
}
