// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick

// The screen test as a program of its own, started by the hardware information
// window with qml6, so it draws its window alone and not together with all of
// Plasma's windows on both monitors.
//   qml6 screentest-app.qml -- <dir> <output> <monitor name> <steered 0|1> <refresh rate>
// In <dir> (in XDG_RUNTIME_DIR) it reads strings.json (the translations) and
// cmd.json (what the steering in the other window chose) and writes state.json
// (page, choice, motion values) for it. Reading and writing files needs
// QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1.
ScreenTest {
    id: app

    readonly property var args: {
        const a = Qt.application.arguments, i = a.indexOf("--");
        return i >= 0 ? a.slice(i + 1) : [];
    }
    readonly property string dir: args[0] || ""
    property string applied: ""          // the last command taken over, as written
    property int stamp: 0                // counts the states written

    function read(file, done) {
        const x = new XMLHttpRequest();
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return;
            try { done(x.responseText ? JSON.parse(x.responseText) : null); } catch (e) { done(null); }
        };
        x.open("GET", "file://" + dir + "/" + file);
        x.send();
    }
    function writeState() {
        if (!dir) return;
        const x = new XMLHttpRequest();
        x.open("PUT", "file://" + dir + "/state.json");
        x.send(JSON.stringify({ stamp: ++stamp, applied: applied, page: page, started: started, safe: safe,
                                measured: Math.round(fps * 10) / 10, missed: missedFrames,
                                elapsed: Math.floor(elapsed), resets: resets }));
    }

    Component.onCompleted: {
        read("strings.json", s => {
            if (s) strings = s;
            openOn(args[1] || "", args[2] || "", args[3] === "1", Number(args[4]) || 0);
            writeState();
            poll.start();
        });
    }
    // closed here (Esc, past the last picture) or from the other window: end
    onRunningChanged: if (!running) Qt.quit()
    onPageChanged: writeState()
    onStartedChanged: writeState()
    onSafeChanged: writeState()
    onFpsChanged: writeState()
    onMissedFramesChanged: writeState()
    property int second: Math.floor(elapsed)
    onSecondChanged: writeState()

    // the choices of the steering in the other window
    Timer {
        id: poll
        interval: 50
        repeat: true
        onTriggered: {
            const x = new XMLHttpRequest();
            x.onreadystatechange = () => {
                if (x.readyState !== XMLHttpRequest.DONE) return;
                const text = (x.responseText || "").trim();
                // the folder removed: a new test was started from the other window
                if (!text) { app.end(); return; }
                if (text === app.applied) return;
                let c;
                try { c = JSON.parse(text); } catch (e) { return; }   // half written
                app.applied = text;
                if (c.close) { app.end(); return; }
                if (c.started && !app.started) app.start(!!c.safe);
                if (c.started && c.page !== app.page) app.show(c.page);
                if ((c.resets || 0) > app.resets) { app.resets = c.resets - 1; app.restartMeasuring(); }
                app.writeState();
            };
            x.open("GET", "file://" + app.dir + "/cmd.json");
            x.send();
        }
    }
}
