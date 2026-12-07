// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2

// Put inside a settings control: resets that one setting to its default –
// middle click directly, right click through a small menu. Left clicks and
// the wheel stay with the control. Takes effect like any change (Apply).
//
// page: the settings page with defaults (key -> value), resetKeys(keys)
// and isDefault(keys). keys: the cfg keys (without "cfg_") of this control.
Item {
    id: rh
    anchors.fill: parent
    // above the control's own parts (e.g. the text field of a spin box), so
    // middle and right clicks reach this first – middle click would paste there
    z: 1000

    property var page
    property var keys: []
    // the default as shown to the user; empty = worked out from the control
    property string valueText: ""

    readonly property var control: parent
    // The menu and its texts are only made on a right click: a settings page has
    // hundreds of these (19 per tile on the Sensors page) – made in advance, they
    // made the settings window take seconds to open.
    function defaultText() {
        if (valueText) return valueText;
        const def = page && keys.length ? page.defaults[keys[0]] : undefined;
        if (def === undefined || !control) return "";
        if (typeof def === "boolean") return def ? i18n("On") : i18n("Off");
        if (control.textFromValue) return control.textFromValue(def, Qt.locale());
        if (control.valueRole && Array.isArray(control.model)) {
            const m = control.model.find(e => e[control.valueRole] === def);
            return m ? m[control.textRole] : "";
        }
        return String(def);
    }

    TapHandler {
        acceptedButtons: Qt.MiddleButton
        onTapped: rh.page.resetKeys(rh.keys)
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: {
            const m = menuComponent.createObject(rh, { shown: rh.defaultText(), atDefault: rh.page ? rh.page.isDefault(rh.keys) : true });
            m.closed.connect(() => m.destroy());
            m.popup();
        }
    }
    Component {
        id: menuComponent
        KeyMenu {
            id: resetMenu
            property string shown
            property bool atDefault
            QQC2.MenuItem {
                icon.name: "edit-reset"
                text: resetMenu.shown ? i18n("Restore default (%1)", resetMenu.shown) : i18n("Restore default")
                enabled: !resetMenu.atDefault
                onTriggered: rh.page.resetKeys(rh.keys)
            }
        }
    }
}
