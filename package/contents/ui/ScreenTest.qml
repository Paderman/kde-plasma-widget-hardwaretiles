// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

// Full screen test of one monitor, opened from the monitors tab of the hardware
// information window: plain colours (pixels that stay lit or dark, uneven
// backlight), gradients (banding), black and white level, a test card, fine line
// patterns (sharpness, scaling, flicker) and a moving bar (ghosting).
// Click, Space or → for the next picture, right click or ← for the one before,
// Esc ends. The hint at the bottom hides after a few seconds, so it does not
// cover what one looks for; moving the mouse brings it back.
// remote: the hardware information window is on another monitor and steers the
// test – this window then shows nothing but the picture.
// It starts with a dark page that warns about bright colours and stripes and
// lets one choose all pictures or those without patterns and motion.
// Runs as a program of its own (screentest-app.qml started with qml6) where
// it can: inside Plasma its window is drawn together with panels and desktops of
// both monitors and the motion pictures stutter. In Plasma an instance of it with
// external set then only mirrors the program for the steering: its methods send
// what was chosen (send), and the state the program writes comes back into it.
// Texts: tr() looks them up in strings, filled by the hardware information window
// with its translations (a program of its own has no i18n()).
// The patterns are drawn in device pixels: a line one pixel wide is one pixel of
// the monitor, so scaling shows as blur.
Window {
    id: test
    flags: Qt.FramelessWindowHint
    // not a window of the hardware information window: KWin would put it on the
    // monitor of that window instead of the one chosen
    transientParent: null
    color: "black"
    title: tr("Screen test") + " – " + tr("Hardware Tiles")

    property var strings: ({})          // English text → translation
    function tr(s, ...a) {
        let r = strings[s] || s;
        for (let i = 0; i < a.length; ++i) r = r.split("%" + (i + 1)).join(String(a[i]));
        return r;
    }
    property bool external: false        // only mirrors the program of its own
    property var send: null              // external: passes the state on to the program
    property bool running: false         // open, here or as a program of its own
    property real extMeasured: 0         // external: the program's motion values
    property int extMissed: 0
    property real extElapsed: 0
    property int resets: 0               // measurement restarted (counts, for the program)
    property int page: 0
    property bool started: false         // past the start page
    // pictures only where they are seen: the mirror in Plasma (external) builds
    // none – full-screen canvases and hundreds of text lines made Plasma's memory
    // grow with every page turned
    readonly property bool drawn: started && !external
    property bool safe: false            // without patterns and motion
    property bool remote: false
    property string monitor: ""          // name of the monitor, for the steering in the other window
    property string output: ""           // e.g. DP-2
    property real hz: 0                  // refresh rate of the output (from KDE's display settings)
    readonly property real dpr: screen ? screen.devicePixelRatio : 1
    readonly property int pxW: Math.round(width * dpr)
    readonly property int pxH: Math.round(height * dpr)

    readonly property string warning: test.tr("Bright areas, fine patterns and motion – if you are sensitive to light, end the test with Esc at any time.")
    readonly property string startText: test.tr("The test shows bright full-screen colours, fine striped patterns and a moving bar. In people with photosensitive epilepsy, high-contrast stripes in particular can trigger seizures. Esc ends the test at any time.")
    // pattern: left out when started without patterns and motion
    readonly property var allPages: [
        { kind: "color", color: "#000000", name: test.tr("Black"),
          hint: test.tr("Pixels that stay lit show here, and light seeping in at the edges (backlight bleeding). Best in a dark room.") },
        { kind: "color", color: "#ffffff", name: test.tr("White"),
          hint: test.tr("Pixels that stay dark show here, and uneven brightness.") },
        { kind: "color", color: "#ff0000", name: test.tr("Red"),
          hint: test.tr("Each colour shows pixels whose red, green or blue part is stuck.") },
        { kind: "color", color: "#00ff00", name: test.tr("Green"),
          hint: test.tr("Each colour shows pixels whose red, green or blue part is stuck.") },
        { kind: "color", color: "#0000ff", name: test.tr("Blue"),
          hint: test.tr("Each colour shows pixels whose red, green or blue part is stuck.") },
        { kind: "color", color: "#808080", name: test.tr("Grey"),
          hint: test.tr("Clouds, bands or a colour tint show best on grey.") },
        { kind: "gradient", name: test.tr("Gradients"),
          hint: test.tr("The transitions should be smooth. Visible steps (banding) are normal with 6 bits per colour, rare with 8 or 10.") },
        { kind: "black", name: test.tr("Black level"),
          hint: test.tr("As many fields as possible should stand out from the black. If the first ones vanish, brightness or black level is set too low.") },
        { kind: "white", name: test.tr("White level"),
          hint: test.tr("As many fields as possible should stand out from the white. If the first ones vanish, contrast is set too high.") },
        { kind: "card", name: test.tr("Test card"),
          hint: test.safe ? test.tr("The circle should be round and the squares equal, the frame at the edge fully visible. Colour bars and grey steps show colour and gradation.")
                          : test.tr("The circle should be round and the squares equal, the frame at the edge fully visible. Colour bars, grey steps and fine lines show colour, gradation and sharpness.") },
        { kind: "text", name: test.tr("Text"),
          hint: test.tr("Small text should be sharp and even across the whole screen, in the corners too. Coloured fringes come from font smoothing, blur from scaling.") },
        { kind: "lines", name: test.tr("Line patterns"), pattern: true,
          hint: test.tr("Lines one and two pixels wide, a checkerboard and hatching: each field should look even and sharp, without flicker or moiré. Blurred patterns mean the picture is scaled, e.g. when the native resolution is not set.") },
        { kind: "motion", name: test.tr("Motion"), pattern: true,
          hint: test.tr("The edges of the moving bar should stay sharp – a trail behind it is ghosting.") + " "
                + test.tr("Fewer frames than the refresh rate usually mean that Plasma draws the window more slowly – not a fault of the monitor.") + " "
                + test.tr("R restarts the measuring, e.g. to count the missed frames over a minute.") },
        { kind: "speeds", name: test.tr("Speeds"), pattern: true,
          hint: test.tr("Four bars at different speeds: from which speed on does a trail appear behind the bar?") },
        { kind: "overdrive", name: test.tr("Overdrive"), pattern: true,
          hint: test.tr("The bar on different greys: a bright or dark fringe behind it (inverse ghosting) means the monitor's overdrive is set too strong – a lower setting in its menu helps.") },
        { kind: "scroll", name: test.tr("Moving text"), pattern: true,
          hint: test.tr("Moving text should stay readable. Smeared or doubled letters come from slow pixels.") }
    ]
    // a line of text for the text pictures, in the language of the desktop
    readonly property string sample: test.tr("The quick brown fox jumps over the lazy dog. 0123456789")
    readonly property var pages: safe ? allPages.filter(p => !p.pattern) : allPages
    readonly property var cur: pages[Math.min(page, pages.length - 1)]
    readonly property string caption: started ? (page + 1) + "/" + pages.length + " · " + cur.name : test.tr("Warning")
    // the motion picture's values, for this window and the steering in the other
    readonly property string motionInfo: (hz > 0 ? test.tr("Refresh rate: %1 Hz", hz.toLocaleString(Qt.locale(), "f", 2)) : test.tr("Refresh rate: unknown"))
        + " · " + test.tr("Frames per second: %1", fps ? fps.toLocaleString(Qt.locale(), "f", 1) : "…")
        + " · " + test.tr("Frames missed: %1", missedFrames)
        + " · " + test.tr("Measuring time: %1", clock(elapsed))
    readonly property real fps: external ? extMeasured : motion.measured
    readonly property int missedFrames: external ? extMissed : motion.missed
    readonly property real elapsed: external ? extElapsed : motion.elapsed
    // m:ss, or h:mm:ss after an hour
    function clock(sec) {
        const s = Math.floor(sec), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, r = s % 60;
        const two = n => (n < 10 ? "0" : "") + n;
        return h ? h + ":" + two(m) + ":" + two(r) : m + ":" + two(r);
    }
    // counts again from zero: missed frames over a chosen time
    function restartMeasuring() {
        motion.reset();
        resets++;
        showHint();
        pass();
    }

    // name: the output, as KDE's display settings call it (e.g. DP-2); title: the
    // monitor's name; steered: the calling window is on another monitor; rate:
    // the refresh rate (QML's Screen does not tell it)
    function openOn(name, title, steered, rate) {
        output = name;
        monitor = title || name;
        remote = !!steered;
        hz = rate || 0;
        started = false;
        safe = false;
        page = 0;
        extMeasured = 0;
        extMissed = 0;
        running = true;
        if (external) return;               // the program opens its own window
        const s = Array.prototype.find.call(Qt.application.screens, x => x.name === name);
        if (visible) hide();                // full screen on another monitor: from hidden
        if (s) {
            screen = s;
            // X11 places by position; Wayland takes the screen for full screen
            x = s.virtualX;
            y = s.virtualY;
            width = s.width;
            height = s.height;
        }
        hint.shown = false;
        showFullScreen();
        raise();
        // steered from the other window: that one keeps the keyboard
        if (!remote) requestActivate();
    }
    // from the start page: all pictures, or without patterns and motion
    function start(withoutPatterns) {
        safe = withoutPatterns;
        page = 0;
        started = true;
        motion.reset();
        showHint();
        pass();
    }
    function show(i) {
        page = i;
        showHint();
        pass();
    }
    function go(step) {
        if (!started) return;
        if (page + step >= pages.length || page + step < 0) { end(); return; }
        page += step;
        showHint();
        pass();
    }
    // ends the test, here or in the program of its own
    function end() {
        running = false;
        if (external) pass(true);
        else close();
    }
    function pass(closing) { if (external && send) send(!!closing); }
    onVisibleChanged: if (!visible && !external) running = false
    function showHint() {
        hint.shown = !remote;
        hintTimer.restart();
    }
    onPageChanged: { motion.reset(); lanes.t = 0; }

    // black behind everything, also on the start page
    Rectangle { anchors.fill: parent; color: "black" }

    // plain colour; a change blends over in a quarter second instead of flashing
    // from black to white at once
    Rectangle {
        anchors.fill: parent
        visible: test.drawn && test.cur.kind === "color"
        color: test.cur.color || "black"
        Behavior on color { ColorAnimation { duration: 250 } }
    }

    // gradients: grey, red, green, blue from black to full
    Column {
        anchors.fill: parent
        visible: test.drawn && test.cur.kind === "gradient"
        Repeater {
            model: ["#ffffff", "#ff0000", "#00ff00", "#0000ff"]
            Rectangle {
                required property string modelData
                width: test.width
                height: test.height / 4
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "black" }
                    GradientStop { position: 1; color: modelData }
                }
            }
        }
    }

    // black level, white level, test card and line patterns: drawn once per page,
    // in device pixels (the context is scaled back by the pixel ratio)
    Canvas {
        id: pattern
        anchors.fill: parent
        readonly property string kind: test.cur.kind
        visible: test.drawn && (kind === "black" || kind === "white" || kind === "card" || kind === "lines")
        onPaint: draw()
        Connections { target: test; function onSafeChanged() { if (pattern.visible) pattern.requestPaint(); } }
        // smooth edges for the circle and the arrows of the test card; the line
        // patterns stay hard (fills on whole pixels are sharp either way)
        antialiasing: kind !== "lines"
        onAntialiasingChanged: if (visible) requestPaint()
        onKindChanged: if (visible) requestPaint()
        onWidthChanged: if (visible) requestPaint()
        onHeightChanged: if (visible) requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        function draw() {
            const c = getContext("2d");
            c.reset();
            c.scale(1 / test.dpr, 1 / test.dpr);
            const W = test.pxW, H = test.pxH;
            if (kind === "black" || kind === "white") levels(c, W, H, kind === "black");
            else if (kind === "card") card(c, W, H);
            else if (kind === "lines") lines(c, W, H);
        }
        function grey(v) { return "rgb(" + v + "," + v + "," + v + ")"; }

        // twelve fields just above black (or just below white), numbered with their
        // 8-bit level
        function levels(c, W, H, dark) {
            const steps = dark ? [1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25]
                               : [254, 253, 252, 251, 250, 249, 247, 245, 243, 240, 235, 230];
            c.fillStyle = dark ? "black" : "white";
            c.fillRect(0, 0, W, H);
            const cols = 6, gap = Math.round(Math.min(W, H) / 40);
            // a field, below it its number (a seventh of the field high, with room)
            const size = Math.floor(Math.min((W - gap * (cols + 1)) / cols, (H - gap * 3) / (2 + 4 / 7)));
            const lh = Math.round(size / 7), pitch = size + lh * 2 + gap;
            const x0 = Math.round((W - cols * size - (cols - 1) * gap) / 2);
            const y0 = Math.round((H - pitch - size - lh * 2) / 2);
            c.font = lh + "px sans-serif";
            c.textAlign = "center";
            c.textBaseline = "top";
            for (let i = 0; i < steps.length; ++i) {
                const x = x0 + (i % cols) * (size + gap);
                const y = y0 + Math.floor(i / cols) * pitch;
                c.fillStyle = grey(steps[i]);
                c.fillRect(x, y, size, size);
                c.fillStyle = "#808080";
                c.fillText(String(steps[i]), x + size / 2, y + size + lh / 3);
            }
        }

        // a test card: grid of squares on grey, a circle touching top and bottom,
        // colour bars, grey steps, line gratings, centre cross and a frame on the
        // outermost pixels with arrows at the middle of each edge
        function card(c, W, H) {
            c.fillStyle = grey(96);
            c.fillRect(0, 0, W, H);
            // grid: squares, 12 across the shorter side, centred; works upright too
            const sq = Math.min(W, H) / 12;
            const nx = Math.floor(W / sq), ox = (W - nx * sq) / 2;
            const ny = Math.floor(H / sq), oy = (H - ny * sq) / 2;
            c.fillStyle = grey(200);
            for (let i = 0; i <= nx; ++i) c.fillRect(Math.min(W - 1, Math.round(ox + i * sq)), 0, 1, H);
            for (let j = 0; j <= ny; ++j) c.fillRect(0, Math.min(H - 1, Math.round(oy + j * sq)), W, 1);
            // circle, touching the shorter sides
            const cx = Math.round(W / 2), cy = Math.round(H / 2), r = Math.min(W, H) / 2 - 1;
            c.fillStyle = grey(32);
            c.beginPath(); c.arc(cx, cy, r, 0, Math.PI * 2); c.fill();
            c.strokeStyle = "white"; c.lineWidth = 2;
            c.beginPath(); c.arc(cx, cy, r, 0, Math.PI * 2); c.stroke();
            // bands inside the circle, as wide as the inner square of it
            const bw = Math.round(r * 1.4), bx = cx - Math.round(bw / 2), bh = Math.round(r / 5);
            // colour bars at 75 %
            const bars = ["#bfbfbf", "#bfbf00", "#00bfbf", "#00bf00", "#bf00bf", "#bf0000", "#0000bf", "#000000"];
            let y = cy - Math.round(r * 0.62);
            for (let i = 0; i < bars.length; ++i) {
                c.fillStyle = bars[i];
                c.fillRect(bx + Math.round(i * bw / bars.length), y, Math.ceil(bw / bars.length), bh);
            }
            // grey steps 0–100 % in 11 steps
            y += bh;
            for (let i = 0; i <= 10; ++i) {
                c.fillStyle = grey(Math.round(i * 25.5));
                c.fillRect(bx + Math.round(i * bw / 11), y, Math.ceil(bw / 11), bh);
            }
            // line gratings: vertical lines of 1, 2, 3 and 4 pixels (not without patterns)
            y = cy + Math.round(r * 0.12);
            const gw = Math.floor(bw / 4);
            for (let k = 0; k < 4 && !test.safe; ++k) {
                const p = k + 1, x0 = bx + k * gw;
                c.fillStyle = "black";
                c.fillRect(x0, y, gw, bh);
                c.fillStyle = "white";
                for (let x = 0; x + p <= gw; x += 2 * p) c.fillRect(x0 + x, y, p, bh);
            }
            // the same, horizontal
            y += bh;
            for (let k = 0; k < 4 && !test.safe; ++k) {
                const p = k + 1, x0 = bx + k * gw;
                c.fillStyle = "black";
                c.fillRect(x0, y, gw, bh);
                c.fillStyle = "white";
                for (let yy = 0; yy + p <= bh; yy += 2 * p) c.fillRect(x0, y + yy, gw, p);
            }
            // resolution and output
            c.fillStyle = "white";
            c.font = Math.round(bh * 0.55) + "px sans-serif";
            c.textAlign = "center";
            c.textBaseline = "middle";
            c.fillText(W + " × " + H + (test.output ? "  ·  " + test.output : ""), cx, y + bh * 1.9);
            // centre cross
            c.fillRect(cx - Math.round(sq / 2), cy, Math.round(sq), 1);
            c.fillRect(cx, cy - Math.round(sq / 2), 1, Math.round(sq));
            // frame on the outermost pixels, arrows at the middle of the edges
            c.fillStyle = "white";
            c.fillRect(0, 0, W, 1); c.fillRect(0, H - 1, W, 1);
            c.fillRect(0, 0, 1, H); c.fillRect(W - 1, 0, 1, H);
            const a = Math.round(sq / 3);
            c.beginPath();
            c.moveTo(cx, 0); c.lineTo(cx - a, a); c.lineTo(cx + a, a); c.closePath();
            c.moveTo(cx, H); c.lineTo(cx - a, H - a); c.lineTo(cx + a, H - a); c.closePath();
            c.moveTo(0, cy); c.lineTo(a, cy - a); c.lineTo(a, cy + a); c.closePath();
            c.moveTo(W, cy); c.lineTo(W - a, cy - a); c.lineTo(W - a, cy + a); c.closePath();
            c.fill();
        }

        // six fields: lines of 1 and 2 pixels across and down, a checkerboard of
        // single pixels and diagonal hatching
        function lines(c, W, H) {
            c.fillStyle = "black";
            c.fillRect(0, 0, W, H);
            const fw = Math.floor(W / 3), fh = Math.floor(H / 2);
            c.fillStyle = "white";
            // across: 1 pixel, then 2 pixels
            for (let y = 0; y < fh; y += 2) c.fillRect(0, y, fw, 1);
            for (let y = 0; y < fh; y += 4) c.fillRect(0, fh + y, fw, 2);
            // down: 1 pixel, then 2 pixels
            for (let x = 0; x < fw; x += 2) c.fillRect(fw + x, 0, 1, fh);
            for (let x = 0; x < fw; x += 4) c.fillRect(fw + x, fh, 2, fh);
            // checkerboard of single pixels: columns, then every other row inverted
            for (let x = 0; x < fw; x += 2) c.fillRect(2 * fw + x, 0, 1, fh);
            c.globalCompositeOperation = "qt-difference";
            for (let y = 1; y < fh; y += 2) c.fillRect(2 * fw, y, fw, 1);
            c.globalCompositeOperation = "source-over";
            // hatching: diagonal lines one pixel wide, 4 pixels apart, clipped
            c.save();
            c.beginPath(); c.rect(2 * fw, fh, W - 2 * fw, H - fh); c.clip();
            c.strokeStyle = "white";
            c.lineWidth = 1;
            c.beginPath();
            for (let d = -fh; d < fw; d += 4) {
                c.moveTo(2 * fw + d + 0.5, fh);
                c.lineTo(2 * fw + d + fh + 0.5, H);
            }
            c.stroke();
            c.restore();
            // thin dividers between the fields
            c.fillStyle = grey(128);
            c.fillRect(fw - 1, 0, 1, H); c.fillRect(2 * fw - 1, 0, 1, H);
            c.fillRect(0, fh - 1, W, 1);
        }
    }

    // motion: a light grey bar crossing the black screen in about two seconds,
    // moved by the time each frame took. Light grey, not white: a little less
    // contrast for eyes sensitive to light; a trail still shows clearly
    Item {
        id: motion
        anchors.fill: parent
        visible: test.drawn && test.cur.kind === "motion"
        property real pos: 0
        property real measured: 0        // frames per second over the last second
        property int missed: 0           // frames that came more than half a frame late
        property real settle: 0          // the first half second is not counted
        property int frames: 0
        property real span: 0
        property real elapsed: 0         // time counted, since the picture opened or the restart
        readonly property real frameHz: test.hz > 0 ? test.hz : (measured > 0 ? measured : 60)
        function reset() { pos = 0; measured = 0; missed = 0; settle = 0; frames = 0; span = 0; elapsed = 0; }
        FrameAnimation {
            running: motion.visible && test.visible
            onTriggered: {
                const dt = frameTime;
                motion.pos = (motion.pos + dt * test.width / 2) % (test.width + bar.width);
                if (motion.settle < 0.5) { motion.settle += dt; return; }
                if (dt * motion.frameHz > 1.5) motion.missed += Math.round(dt * motion.frameHz) - 1;
                motion.frames++;
                motion.span += dt;
                motion.elapsed += dt;
                if (motion.span >= 1) {
                    motion.measured = motion.frames / motion.span;
                    motion.frames = 0;
                    motion.span = 0;
                }
            }
        }
        // a few grey lines: ghosting shows as a shadow on them too
        Repeater {
            model: 5
            Rectangle {
                required property int index
                y: test.height * (index + 1) / 6
                width: test.width
                height: 2
                color: "#404040"
            }
        }
        Rectangle {
            id: bar
            x: motion.pos - width
            width: Math.round(test.width / 24)
            height: test.height
            color: "#b4b4b4"
        }
        // the values; steered from the other window they are shown there
        Text {
            visible: !test.remote
            x: Kirigami.Units.gridUnit
            y: Kirigami.Units.gridUnit
            color: "#a0a0a0"
            font.pixelSize: Kirigami.Units.gridUnit * 0.9
            text: test.motionInfo.split(" · ").join("\n")
        }
    }

    // text: lines of small text from 8 to 16 pixels, black on white on the left,
    // white on black on the right, down to the corners
    Row {
        id: textPage
        anchors.fill: parent
        visible: test.drawn && test.cur.kind === "text"
        Repeater {
            model: [["white", "black"], ["black", "white"]]
            Rectangle {
                required property var modelData
                width: test.width / 2
                height: test.height
                color: modelData[0]
                clip: true
                Column {
                    x: 4
                    y: 2
                    Repeater {
                        model: textPage.visible ? Math.ceil(test.height / 11) : 0
                        Text {
                            required property int index
                            readonly property var sizes: [8, 9, 10, 11, 12, 13, 14, 16]
                            font.pixelSize: sizes[index % sizes.length]
                            color: parent.parent.modelData[1]
                            text: (font.pixelSize + " px  " + test.sample + "  ").repeat(6)
                        }
                    }
                }
            }
        }
    }

    // the moving pictures beside "motion": bars at four speeds, a bar on five
    // greys (overdrive) and moving text; t is the time since the picture opened
    Item {
        id: lanes
        anchors.fill: parent
        readonly property string kind: test.cur.kind
        visible: test.drawn && (kind === "speeds" || kind === "overdrive" || kind === "scroll")
        property real t: 0
        FrameAnimation {
            running: lanes.visible && test.visible
            onTriggered: lanes.t += frameTime
        }
        // x of a thing w wide that crosses the screen at speed (screen widths a second)
        function at(speed, w) { return (t * speed * test.width) % (test.width + w) - w; }

        // speeds: a quarter, a half, one and one and a half screen widths a second
        Repeater {
            model: lanes.visible && lanes.kind === "speeds" ? [0.25, 0.5, 1, 1.5] : []
            Item {
                required property real modelData
                required property int index
                y: index * test.height / 4
                width: test.width
                height: test.height / 4
                Rectangle { y: parent.height - 1; width: parent.width; height: 1; color: "#404040" }
                Rectangle {
                    width: Math.round(test.width / 32)
                    height: parent.height * 0.7
                    anchors.verticalCenter: parent.verticalCenter
                    x: lanes.at(modelData, width)
                    color: "#b4b4b4"
                }
                Text {
                    x: Kirigami.Units.gridUnit
                    y: Kirigami.Units.smallSpacing
                    color: "#808080"
                    font.pixelSize: Kirigami.Units.gridUnit * 0.8
                    text: test.tr("%1 pixels per second", Math.round(modelData * test.width))
                }
            }
        }
        // overdrive: five greys, the bar a clear step lighter or darker
        Repeater {
            model: lanes.visible && lanes.kind === "overdrive" ? [40, 80, 128, 176, 216] : []
            Rectangle {
                required property int modelData
                required property int index
                y: index * test.height / 5
                width: test.width
                height: Math.ceil(test.height / 5)
                color: Qt.rgba(modelData / 255, modelData / 255, modelData / 255, 1)
                Rectangle {
                    readonly property int v: modelData < 128 ? modelData + 96 : modelData - 96
                    width: Math.round(test.width / 24)
                    height: parent.height * 0.7
                    anchors.verticalCenter: parent.verticalCenter
                    x: lanes.at(0.75, width)
                    color: Qt.rgba(v / 255, v / 255, v / 255, 1)
                }
            }
        }
        // moving text: three sizes, the larger slower
        Repeater {
            model: lanes.visible && lanes.kind === "scroll" ? [[0.15, 3], [0.3, 2], [0.5, 1.2]] : []
            Item {
                required property var modelData
                required property int index
                y: index * test.height / 3
                width: test.width
                height: test.height / 3
                Text {
                    id: line
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: Kirigami.Units.gridUnit * parent.modelData[1]
                    color: "#d0d0d0"
                    text: test.sample
                    x: test.width - (lanes.t * parent.modelData[0] * test.width) % (test.width + width)
                }
            }
        }
    }

    Timer { id: hintTimer; interval: 4000; onTriggered: hint.shown = false }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        // the pointer is hidden with the hint: it would look like a pixel fault
        cursorShape: hint.shown || !test.started ? Qt.ArrowCursor : Qt.BlankCursor
        enabled: test.started
        onClicked: mouse => test.go(mouse.button === Qt.RightButton ? -1 : 1)
        onPositionChanged: test.showHint()
    }
    // the hint: which picture, what to look for, how to go on, and the warning
    // above the click area: its picture row takes the clicks
    Rectangle {
        id: hint
        property bool shown: false
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Kirigami.Units.gridUnit * 2
        visible: test.started && !test.remote
        width: Math.min(test.width - Kirigami.Units.gridUnit * 4, Math.max(hintText.implicitWidth, chipRow.width) + Kirigami.Units.gridUnit * 2)
        height: hintCol.implicitHeight + Kirigami.Units.gridUnit
        radius: Kirigami.Units.cornerRadius
        color: Qt.rgba(0.1, 0.1, 0.1, 0.85)
        border.color: Qt.rgba(1, 1, 1, 0.25)
        opacity: shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 300 } }
        // keeps the hint up while the pointer is on it; clicks here do not turn pages
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPositionChanged: test.showHint()
        }
        Column {
            id: hintCol
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing
            Text {
                id: hintText
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, test.width - Kirigami.Units.gridUnit * 6)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: "white"
                font.pixelSize: Kirigami.Units.gridUnit * 0.9
                textFormat: Text.StyledText
                text: "<b>" + test.caption + "</b><br>" + test.cur.hint
                      + "<br><font color='#a0a0a0'>" + test.tr("Click, Space or → next · right click or ← back · Esc ends")
                      + "<br>" + test.warning + "</font>"
            }
            ScreenTestChips {
                id: chipRow
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(rowWidth, test.width - Kirigami.Units.gridUnit * 6)
                test: test
            }
        }
    }


    // start page: what the test shows, and the choice; steered from the other
    // window it is shown there and this one stays black
    Rectangle {
        visible: !test.started && !test.remote
        anchors.centerIn: parent
        width: Math.min(test.width - Kirigami.Units.gridUnit * 4, Kirigami.Units.gridUnit * 36)
        height: startCol.implicitHeight + Kirigami.Units.gridUnit * 2
        radius: Kirigami.Units.cornerRadius
        color: "#1c1c1c"
        border.color: Qt.rgba(1, 1, 1, 0.25)
        Column {
            id: startCol
            anchors.centerIn: parent
            width: parent.width - Kirigami.Units.gridUnit * 2
            spacing: Kirigami.Units.largeSpacing
            Text {
                width: parent.width
                color: "white"
                font.pixelSize: Kirigami.Units.gridUnit * 1.2
                font.weight: Font.Bold
                wrapMode: Text.Wrap
                text: test.tr("Screen test on %1", test.monitor)
            }
            Text {
                width: parent.width
                color: "white"
                font.pixelSize: Kirigami.Units.gridUnit * 0.9
                wrapMode: Text.Wrap
                text: test.startText
            }
            Row {
                spacing: Kirigami.Units.largeSpacing
                QQC2.Button { text: test.tr("All test pictures"); onClicked: test.start(false) }
                QQC2.Button { text: test.tr("Without patterns and motion"); onClicked: test.start(true) }
                QQC2.Button { text: test.tr("Cancel"); onClicked: test.end() }
            }
        }
    }
    Item {
        focus: true
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) test.end();
            else if (!test.started) return;
            else if (event.key === Qt.Key_Space || event.key === Qt.Key_Right || event.key === Qt.Key_PageDown || event.key === Qt.Key_Return) test.go(1);
            else if (event.key === Qt.Key_R && test.cur.kind === "motion") test.restartMeasuring();
            else if (event.key === Qt.Key_Left || event.key === Qt.Key_PageUp || event.key === Qt.Key_Backspace) test.go(-1);
            else return;
            event.accepted = true;
        }
    }
}
