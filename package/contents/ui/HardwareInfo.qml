// SPDX-FileCopyrightText: 2026 Paderman
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import QtCore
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
    // small enough for a laptop, large enough that the labels keep one line
    // and several rows stay in view
    minimumWidth: Math.round(u * 30)
    minimumHeight: Math.round(u * 20)

    property var devices: []          // [{ key: PCI address | "monitors" | "system", title }]
    // a Bluetooth adapter is there (looked up each time the window opens)
    property bool bluetooth: false
    // the Bluetooth tab after the monitors
    readonly property var otherDevices: {
        const l = devices.filter(d => !isGpuKey(d.key));
        if (bluetooth) l.splice(l.findIndex(d => d.key === "monitors") + 1, 0, { key: "bluetooth", title: i18n("Bluetooth") });
        return l;
    }
    property string current: ""       // the tab: "gpus" | PCI address | "monitors" | "bluetooth" | "system" | "tests"
    property string focusGpu: ""      // the card the window was opened for (marked in the table)
    function isGpuKey(k) { return /^([0-9a-fA-F]{4}:)?[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$/.test(k); }
    readonly property var gpuList: devices.filter(d => isGpuKey(d.key))
    // heading of a card: its full name (the tab keeps the short one); two cards
    // of the same name get their PCI address
    function gpuHeading(g) {
        const n = g.name || g.title;
        return gpuList.filter(o => (o.name || o.title) === n).length > 1 ? n + " · " + g.key.replace(/^0000:/, "") : n;
    }
    // several graphics cards share one tab, like the monitors; a single card
    // keeps a tab with its own name
    // last: the tests (speed of the main memory and of NVIDIA cards)
    readonly property var tabList: (gpuList.length > 1
        ? [{ key: "gpus", title: i18n("Graphics cards") }]
        : gpuList).concat(otherDevices).concat(devices.length ? [{ key: "tests", title: i18n("Tests") }] : [])
    property var rows: []
    property bool loading: false
    property bool copied: false
    readonly property real u: Kirigami.Units.gridUnit
    readonly property string currentTitle: {
        const d = tabList.find(x => x.key === current);
        return d ? d.title : "";
    }
    // built when loading, not as a binding: in onCurrentChanged a binding on
    // `current` may still hold the previous device's command
    function codePath(file) { return Qt.resolvedUrl("../code/" + file).toString().replace(/^file:\/\//, ""); }
    function commandFor(key) {
        const script = Qt.resolvedUrl("../code/hw-info.sh").toString().replace(/^file:\/\//, "");
        // monitors: KDE's display settings as JSON, then the EDID facts.
        // kscreen-doctor waits forever without a display connection (e.g. a
        // QT_QPA_PLATFORM=offscreen inherited) – normal platform and a time limit,
        // at worst the EDID facts remain
        if (key === "monitors")
            return "env -u QT_QPA_PLATFORM timeout 5 kscreen-doctor -j 2>/dev/null; echo; echo '#EDID'; sh '" + script + "' monitors";
        if (key === "bluetooth")
            return "sh '" + codePath("bluetooth.sh") + "'";
        // tests: the local network facts (cable or Wi-Fi, ping to the router) and
        // which driver each card uses – the results come from the speed tests
        if (key === "tests")
            return ["echo '#NET'; python3 -I '" + codePath("net-test.py") + "' LOCAL; echo '#END'"].concat(gpuList.map(g => {
                const a = /^[0-9a-fA-F]{4}:/.test(g.key) ? g.key : "0000:" + g.key;
                return "echo '#GPU " + g.key + "'; d=$(readlink /sys/bus/pci/devices/" + a + "/driver); printf 'driver\\t%s\\n' \"${d##*/}\"";
            })).join("; ");
        // all graphics cards: one block per card, each after a "#GPU <address>" line
        if (key === "gpus")
            return gpuList.map(g => "echo '#GPU " + g.key + "'; sh '" + script + "' " + g.key).join("; ");
        const arg = key === "system" ? "system" : isGpuKey(key) ? key : "";
        return arg ? "sh '" + script + "' " + arg : "";
    }
    property string pending: ""       // source whose answer is awaited
    property string lastOut: ""       // the answer for the current tab (rows are rebuilt from it)

    // ---- tests: processor ("cpu", code/cpu-speedtest.py), main memory ("ram",
    // code/ram-speedtest.py), network ("net", code/net-test.py) and NVIDIA cards
    // (PCI address, code/gpu-speedtest.py) ---------------------------------------
    // results stay while the window is open: { key: lines of the script }
    property var speed: ({})
    property var speedBefore: ({})    // the run before, shown in brackets next to the new one
    property var testQueue: []        // what is still to test
    property string testing: ""       // the key being tested
    // one script call per test: each row is filled as soon as its test is done
    readonly property var testScripts: ({
        cpu: { file: "cpu-speedtest.py", steps: ["SINGLE", "MULTI"] },
        ram: { file: "ram-speedtest.py", steps: ["READ", "WRITE", "COPY"] },
        net: { file: "net-test.py", steps: ["LAT", "DOWN", "UP"] }
    })
    function stepsFor(key) { return (testScripts[key] || { steps: ["H2D", "D2H", "BIDI", "VRAM"] }).steps; }
    property var stepQueue: []        // tests of the card still to run
    property string testStep: ""      // the test running now
    // the NVIDIA cards in the answer of hw-info.sh (one card or "#GPU" blocks)
    function nvidiaIn(key, out) {
        if (key === "gpus" || key === "tests") {
            const l = [];
            let cur = "";
            out.split("\n").forEach(line => {
                const m = /^#GPU (\S+)$/.exec(line);
                if (m) cur = m[1];
                else if (cur && line === "driver\tnvidia") l.push(cur);
            });
            return l;
        }
        return isGpuKey(key) && /^driver\tnvidia$/m.test(out) ? [key] : [];
    }
    // keys: the cards to test (PCI addresses), one after the other
    function runSpeedTest(keys) {
        testQueue = keys.slice();
        nextTest();
    }
    function nextTest() {
        if (!testQueue.length) { testing = ""; testStep = ""; status = ""; showTests(); return; }
        testing = testQueue[0];
        testQueue = testQueue.slice(1);
        const g = gpuList.find(d => d.key === testing);
        status = testing === "ram" ? i18n("Testing the main memory – about 15 seconds. The computer may react slowly meanwhile.")
               : testing === "cpu" ? i18n("Testing the processor – about 15 seconds. The computer may react slowly meanwhile.")
               : testing === "net" ? i18n("Testing the internet connection via speed.cloudflare.com – about 15 seconds.")
               : i18n("Testing %1 – about 15 seconds. The PCIe tiles show the data meanwhile.", g ? g.title : testing);
        // the old results move into the brackets; a failed run keeps the one before it
        const old = speed[testing] || "";
        if (new RegExp("^(" + stepsFor(testing).join("|") + ")\t", "m").test(old)) setSpeed(speedBefore, testing, old, "speedBefore");
        setSpeed(speed, testing, "", "speed");
        stepQueue = stepsFor(testing);
        nextStep();
    }
    function nextStep() {
        if (!stepQueue.length) { nextTest(); return; }
        testStep = stepQueue[0];
        stepQueue = stepQueue.slice(1);
        showTests();
        const own = testScripts[testing];
        speedExec.connectSource("python3 -I '" + codePath(own ? own.file : "gpu-speedtest.py") + "' "
                                + (own ? "" : testing + " ") + testStep + " #" + Date.now());
    }
    function setSpeed(map, key, text, name) {
        const s = Object.assign({}, map);
        s[key] = text;
        info[name] = s;
    }
    function showTests() {
        if (current === "tests") rows = rowsFor(current, lastOut);
    }
    P5Support.DataSource {
        id: speedExec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            // no python3: the shell's answer has no lines of the script
            const out = String(data["stdout"] || "").trim() || "ERR\tfailed";
            // each call repeats the LINK line: one line per kind
            const lines = {};
            (info.speed[info.testing] || "").split("\n").concat(out.split("\n")).forEach(l => {
                if (l) lines[l.split("\t")[0]] = l;
            });
            info.setSpeed(info.speed, info.testing, Object.values(lines).join("\n"), "speed");
            if ("ERR" in lines) info.stepQueue = [];     // the other tests would fail the same way
            info.nextStep();
        }
    }

    function openFor(key) {
        focusGpu = isGpuKey(key) ? key : "";
        if (isGpuKey(key) && gpuList.length > 1) key = "gpus";
        current = tabList.some(d => d.key === key) ? key : (tabList.length ? tabList[0].key : "");
        load();
        exec.connectSource(bluetoothProbe);
        if (!visible) {
            width = Math.round(u * 40);
            height = Math.round(u * 32);
        }
        show();
        raise();
        requestActivate();
    }
    readonly property string bluetoothProbe: "ls /sys/class/bluetooth 2>/dev/null #probe"
    function load() {
        rows = [];
        lastOut = "";
        liveSource = "";
        copied = false;
        const cmd = commandFor(current);
        if (!cmd) { loading = false; pending = ""; return; }
        loading = true;
        // a new source string each time: the engine would otherwise hand back the old result
        pending = cmd + " #" + Date.now();
        exec.connectSource(pending);
    }
    onCurrentChanged: if (visible) load()

    // ---- live: what can be changed while the system runs (brightness, scale,
    // resolution, HDR, a monitor plugged in, the power limit …) shows without
    // reopening the window. The tab is read again in the background; the rows
    // change only when the answer did – a selection in them stays otherwise.
    // Monitors every 2 s (kscreen-doctor and EDID take a few ms), graphics
    // cards every 5 s (nvidia-smi and co. take most of a second)
    property string liveSource: ""
    // two names taking turns instead of a new one each time: the data source keeps
    // an entry for every name it has seen, and Plasma's memory grew by tens of MB a
    // minute with a new name every 2 s. A name is free again once its answer came.
    property bool liveTurn: false
    Timer {
        interval: info.current === "monitors" ? 2000 : 5000
        repeat: true
        running: info.visible && !info.exporting
                 && (info.current === "monitors" || info.current === "bluetooth" || info.current === "gpus" || info.isGpuKey(info.current))
        onTriggered: {
            if (info.loading || info.liveSource) return;
            const cmd = info.commandFor(info.current);
            if (!cmd) return;
            info.liveTurn = !info.liveTurn;
            info.liveSource = cmd + " #live" + (info.liveTurn ? "a" : "b");
            exec.connectSource(info.liveSource);
        }
    }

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
            if (source === info.bluetoothProbe) {
                info.bluetooth = /^hci/m.test(String(data["stdout"] || ""));
                return;
            }
            const job = info.jobs.find(j => source in j.wait);
            if (job) { info.jobPart(job, source, String(data["stdout"] || "")); return; }
            if (source === info.liveSource) {
                info.liveSource = "";
                const out = String(data["stdout"] || "");
                // an empty answer (a tool hanging, timeout) keeps what is shown
                if (out.trim() && out !== info.lastOut) {
                    info.lastOut = out;
                    // the Bluetooth answer also holds values that are not shown
                    const rs = info.rowsFor(info.current, out);
                    if (JSON.stringify(rs) !== JSON.stringify(info.rows)) info.rows = rs;
                }
                return;
            }
            if (source !== info.pending) return;   // an older request (other tab)
            info.loading = false;
            info.lastOut = String(data["stdout"] || "");
            info.rows = info.rowsFor(info.current, info.lastOut);
        }
    }

    // ---- several devices at once (export, comparison table) -----------------
    property var jobs: []             // [{ wait: {source: key}, results: {key: text}, left, done }]
    function fetchMany(keys, done) {
        const job = { wait: {}, results: {}, left: 0, done: done };
        keys.forEach(k => {
            const c = commandFor(k);
            if (!c) return;
            job.wait[c + " #many" + Date.now()] = k;
            job.left++;
        });
        if (!job.left) { done({}); return; }
        jobs = jobs.concat([job]);
        Object.keys(job.wait).forEach(src => exec.connectSource(src));
    }
    function jobPart(job, source, out) {
        job.results[job.wait[source]] = out;
        if (--job.left > 0) return;
        jobs = jobs.filter(j => j !== job);
        job.done(job.results);
    }

    // ---- export: all devices into one TXT or CSV file -----------------------
    property bool exporting: false
    property string status: ""
    function rowsFor(key, out) {
        if (key === "system") return HwInfo.systemRows(out, fmt, UpdateCheck.current);
        if (key === "bluetooth") return HwInfo.bluetoothRows(out, fmt);
        if (key === "monitors") {
            const names = {};
            devices.forEach(d => names[d.key] = d.title);
            return HwInfo.monitorRows(out, fmt, names);
        }
        if (key === "tests") {
            // processor, main memory and network first, then one section per NVIDIA
            // card with its results; other cards cannot be tested
            const nv = nvidiaIn(key, out);
            const net = (/^#NET\n([\s\S]*?)^#END$/m.exec(out) || ["", ""])[1];
            const progress = k => ({
                before: speedBefore[k] || "",
                running: testing === k ? testStep : "",
                waiting: testing === k ? stepQueue : []
            });
            let rs = [{ label: i18n("Processor"), value: "", head: true, key: "cpu", test: true }]
                     .concat(HwInfo.cpuRows(speed.cpu || "", fmt, progress("cpu")))
                     .concat([{ label: i18n("Main memory"), value: "", head: true, key: "ram", test: true }])
                     .concat(HwInfo.ramRows(speed.ram || "", fmt, progress("ram")))
                     .concat([{ label: i18n("Network"), value: "", head: true, key: "net", test: true }])
                     .concat(HwInfo.netRows(net, speed.net || "", fmt, progress("net")));
            gpuList.filter(g => nv.indexOf(g.key) >= 0).forEach(g => {
                // key: the heading gets the start button of this card
                rs.push({ label: gpuHeading(g), value: "", head: true, key: g.key, test: true });
                rs = rs.concat(HwInfo.testRows(speed[g.key] || "", fmt, progress(g.key)));
            });
            if (gpuList.length && !nv.length)
                rs.push({ label: i18n("Graphics cards"), value: "", head: true },
                        { label: i18n("Speed test"), value: i18n("Needs an NVIDIA graphics card with the NVIDIA driver") });
            return rs;
        }
        if (key === "gpus") {
            // the blocks in the order of the cards, each under a heading with its name
            const blocks = {};
            let cur = null;
            out.split("\n").forEach(l => {
                const m = /^#GPU (\S+)$/.exec(l);
                if (m) { cur = m[1]; blocks[cur] = []; }
                else if (cur) blocks[cur].push(l);
            });
            let rs = [];
            gpuList.forEach(g => {
                if (!(g.key in blocks)) return;
                rs.push({ label: gpuHeading(g), value: "", head: true, key: g.key });
                rs = rs.concat(HwInfo.gpuRows(blocks[g.key].join("\n"), fmt));
            });
            return rs;
        }
        return HwInfo.gpuRows(out, fmt);
    }
    function exportAll(file, csv) {
        exporting = true;
        status = i18n("Saving …");
        fetchMany(tabList.map(d => d.key), results => writeExport(file, csv, results));
    }
    function writeExport(file, csv, results) {
        exporting = false;
        const job = { file: file, csv: csv };
        const sections = tabList.filter(d => d.key in results)
                                .map(d => ({ title: d.title, rows: rowsFor(d.key, results[d.key]) }));
        const stamp = new Date().toLocaleString(Qt.locale(), Locale.ShortFormat);
        const text = job.csv
            ? HwInfo.asCsv(sections, Qt.locale().decimalPoint === "," ? ";" : ",", [i18n("Device"), i18n("Property"), i18n("Value")])
            : HwInfo.asTextAll(i18n("Hardware information") + " – " + i18n("Hardware Tiles") + " " + UpdateCheck.current + " – " + stamp, sections);
        // QML cannot write files: the text goes base64-encoded through the shell
        // (only [A-Za-z0-9+/=] in the command line), the path single-quoted
        const path = "'" + job.file.split("'").join("'\\''") + "'";
        writer.target = job.file;
        writer.connectSource("printf '%s' '" + Qt.btoa(text) + "' | base64 -d > " + path + " #" + Date.now());
    }
    P5Support.DataSource {
        id: writer
        engine: "executable"
        connectedSources: []
        property string target: ""
        onNewData: (source, data) => {
            disconnectSource(source);
            info.status = Number(data["exit code"]) === 0 ? i18n("Saved: %1", target) : i18n("Could not save the file");
            statusTimer.restart();
        }
    }
    Timer { id: statusTimer; interval: 6000; onTriggered: info.status = "" }

    FileDialog {
        id: saveDialog
        title: i18n("Save hardware information")
        fileMode: FileDialog.SaveFile
        nameFilters: [i18n("Text file (*.txt)"), i18n("CSV table (*.csv)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            let p = decodeURIComponent(selectedFile.toString().replace(/^file:\/\//, ""));
            // the ending decides; without one the chosen file type
            const csv = /\.csv$/i.test(p) || (!/\.txt$/i.test(p) && selectedNameFilter.index === 1);
            if (!/\.(txt|csv)$/i.test(p)) p += csv ? ".csv" : ".txt";
            info.exportAll(p, csv);
        }
    }

    // ---- comparison table ----------------------------------------------------
    // one column per graphics card or per monitor
    property bool tableMode: false
    property bool diffOnly: false
    property bool markEqual: false
    // colours of the groups of equal values (marking): several groups in one row
    // (two monitors at 60 Hz, two at 144 Hz) are told apart
    readonly property var groupColors: [Kirigami.Theme.highlightColor, Kirigami.Theme.positiveTextColor,
                                        Kirigami.Theme.neutralTextColor, "#b07cff", "#2fb6c8"]
    // tests tab: the table compares the graphics cards only – the main memory
    // has other rows and stays a section of its own above the table
    // tests tab: compared only when there are two cards or more; the rest are
    // blocks of their own (side by side when there is room)
    function inTable(sec) {
        if (current === "bluetooth") return sec.key !== "adapter";
        return current !== "tests" || (isGpuKey(sec.key) && scroll.sections.filter(o => isGpuKey(o.key)).length > 1);
    }
    readonly property var tableSections: scroll.sections.filter(sec => inTable(sec))
    readonly property var tableData: HwInfo.table(tableSections)
    readonly property var tableRows: diffOnly ? tableData.rows.filter(r => r.differs) : tableData.rows

    // clipboard: QML has no direct access – a hidden text field copies its text
    TextEdit { id: clip; visible: false }
    function copyAll() {
        if (tableMode && tableData.columns.length > 1) {
            // the sections above the table first (tests tab: main memory)
            const above = scroll.listSections.map(sec => HwInfo.asText(sec.title, sec.rows));
            toClipboard(above.concat([HwInfo.tableText({ columns: tableSections.map(s => s.plain || s.title), rows: tableRows })]).join("\n\n"));
        } else {
            toClipboard(HwInfo.asText(currentTitle, rows));
        }
        copiedPart = "";
        copied = true;
        copiedTimer.restart();
    }
    // one device: a section of the list or a column of the table
    property string copiedPart: ""    // title of the device just copied
    function copySection(sec) {
        toClipboard(HwInfo.asText(sec.plain || sec.title, sec.rows));
        copied = false;
        copiedPart = sec.title;
        copiedTimer.restart();
    }
    function toClipboard(text) {
        clip.text = text;
        clip.selectAll();
        clip.copy();
    }
    Timer { id: copiedTimer; interval: 2500; onTriggered: { info.copied = false; info.copiedPart = ""; } }

    // Esc ends a screen test steered from here first
    Shortcut { sequences: [StandardKey.Cancel]; onActivated: steering.active ? screenTestWindow.end() : info.close() }
    Shortcut { enabled: steering.active && screenTestWindow.started; sequences: ["Right", "Space", "PgDown"]; onActivated: screenTestWindow.go(1) }
    Shortcut { enabled: steering.active && screenTestWindow.started; sequences: ["Left", "PgUp"]; onActivated: screenTestWindow.go(-1) }

    // start button of the speed test of the main memory or of one card (tests tab:
    // in its heading); the progress shows in the rows
    component TestButton: QQC2.ToolButton {
        property string cardKey: ""
        property string title: ""         // screen test: the monitor's name
        property real hz: 0               // screen test: its refresh rate
        // monitors tab: the screen test of that output, in full screen
        readonly property bool screenTest: cardKey.indexOf("screen:") === 0
        icon.name: screenTest ? "view-fullscreen" : "speedometer"
        text: screenTest ? i18n("Screen test") : i18n("Start test")
        display: QQC2.AbstractButton.IconOnly
        enabled: screenTest || (!info.testing && !info.loading)
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.text: screenTest
            ? i18n("Screen test in full screen on this monitor: plain colours for pixel faults and uneven backlight, gradients for banding, a moving bar for ghosting and skipped frames.")
              + " " + i18n("Contains bright full-screen colours and a moving bar – if you are sensitive to light, take care.")
            : cardKey === "ram"
            ? i18n("Start test: reads, writes and copies large blocks of the main memory for about 15 seconds and measures how fast that goes. The computer may react slowly meanwhile.")
            : cardKey === "cpu"
            ? i18n("Start test: compresses text on one core, then on all cores, for about 15 seconds and watches the clock and the temperature meanwhile. The computer may react slowly meanwhile.")
            : cardKey === "net"
            ? i18n("Start test: measures the latency, download and upload to the internet for about 15 seconds. Uses the server speed.cloudflare.com, which sees your IP address like any website – and depending on the line some hundred MB of data.")
            : i18n("Start test: copies data between main memory and the card and within its video memory for about 15 seconds and measures how fast that goes.")
        // the screen test steered from here when this window is on another monitor
        onClicked: screenTest ? info.openScreenTest(cardKey.slice(7), title, !!info.screen && info.screen.name !== cardKey.slice(7), hz)
                              : info.runSpeedTest([cardKey])
    }
    // the screen test: as a program of its own when qml6 is there (a window of
    // its own draws smoothly; inside Plasma it is drawn together with all of
    // Plasma's windows on both monitors and stutters), else as a window here.
    // With the program this one only mirrors it for the steering.
    ScreenTest {
        id: screenTestWindow
        external: screenRunner.program !== ""
        strings: screenRunner.strings
        send: closing => screenRunner.command(closing)
    }
    function openScreenTest(name, title, steered, hz) {
        if (screenTestWindow.running) screenTestWindow.end();   // one at a time
        screenTestWindow.openOn(name, title, steered, hz);
        if (screenTestWindow.external) screenRunner.launch(name, title, steered, hz);
    }
    // the screen test ends with this window (it is steered from here)
    onVisibleChanged: if (!visible && screenTestWindow.running) screenTestWindow.end()

    P5Support.DataSource {
        id: screenRunner
        engine: "executable"
        connectedSources: []
        property string program: ""       // qml6, if there is one
        property var strings: ({})        // the screen test's texts, translated
        property string launched: ""      // the source of the running program
        property string id: ""            // its folder below the base folder
        property var openArgs: []         // to open it here instead, if it fails at once
        property real launchedAt: 0
        // commands: one at a time, the newest wins. Without a counter in them, so
        // the source names repeat (see liveTurn: a new name for every page turned
        // made Plasma's memory grow by hundreds of MB when turning fast)
        property string sending: ""       // the command on its way
        property string sendingJson: ""
        property string sent: ""          // the last command written
        property bool again: false        // something chosen while one was on its way
        property bool closeWanted: false
        property int stamp: 0             // last state taken over
        readonly property string base: '"${XDG_RUNTIME_DIR:-/tmp}/hardwaretiles-screentest"'
        function sh(v) { return "'" + String(v).split("'").join("'\\''") + "'"; }
        function uiPath(file) { return Qt.resolvedUrl(file).toString().replace(/^file:\/\//, ""); }

        // find qml6 and collect the texts of the screen test (tr("…") in its file)
        Component.onCompleted: connectSource("command -v qml6 || command -v /usr/lib/qt6/bin/qml || true; echo '#SRC'; cat "
                                             + sh(uiPath("ScreenTest.qml")) + " #find")
        function takeTexts(src) {
            const map = {}, re = /tr\("((?:[^"\\]|\\.)*)"/g;
            let m;
            while ((m = re.exec(src)) !== null) {
                let key;
                try { key = JSON.parse('"' + m[1] + '"'); } catch (e) { continue; }
                // placeholders stay placeholders: %1 for %1
                const n = Math.max(0, ...(key.match(/%\d/g) || []).map(x => Number(x.slice(1))));
                const args = [];
                for (let i = 1; i <= n; ++i) args.push("%" + i);
                map[key] = i18n(key, ...args);
            }
            strings = map;
        }
        function launch(name, title, steered, hz) {
            id = String(Date.now());
            openArgs = [name, title, steered, hz];
            launchedAt = Date.now();
            sending = "";
            again = false;
            closeWanted = false;
            sent = '{"seq":0}';
            stamp = 0;
            // a new folder each time; removing the old one also ends a program still open
            launched = 'b=' + base + '; rm -rf "$b"; d="$b/' + id + '"; mkdir -p "$d"'
                + " && printf '%s' '" + Qt.btoa(JSON.stringify(strings)) + "' | base64 -d > \"$d/strings.json\""
                + " && echo '{\"seq\":0}' > \"$d/cmd.json\""
                // threaded: frames in step with the monitor (Qt picks a fixed 16 ms clock
                // with NVIDIA's driver otherwise: 62.5 frames a second on every monitor)
                + " && QSG_RENDER_LOOP=threaded QT_QUICK_CONTROLS_STYLE=org.kde.desktop QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 "
                + sh(program) + " " + sh(uiPath("screentest-app.qml")) + ' -- "$d" ' + sh(name) + " " + sh(title)
                + " " + (steered ? 1 : 0) + " " + (Number(hz) || 0) + " #launch" + id;
            connectSource(launched);
        }
        // the state chosen here, for the program; closing ends it
        function command(closing) {
            if (!id) return;
            if (closing) closeWanted = true;
            if (sending) { again = true; return; }
            const t = screenTestWindow;
            sendingJson = JSON.stringify({ close: closeWanted, started: t.started, safe: t.safe, page: t.page, resets: t.resets });
            sending = 'd=' + base + '/' + id + "; printf '%s' '" + Qt.btoa(sendingJson) + "' | base64 -d > \"$d/cmd.tmp\""
                      + ' && mv "$d/cmd.tmp" "$d/cmd.json" #cmd';
            connectSource(sending);
        }
        onNewData: (source, data) => {
            disconnectSource(source);
            const out = data.stdout || "";
            if (/#find$/.test(source)) {
                const at = out.indexOf("#SRC");
                takeTexts(out.slice(at + 4));
                program = (out.slice(0, at).trim().split("\n")[0] || "").trim();
            } else if (source === sending) {
                sending = "";
                sent = sendingJson;
                if (again) { again = false; command(false); }
            } else if (source === launched) {
                launched = "";
                // failed at once (e.g. without the QML modules): here instead
                if (Number(data["exit code"]) !== 0 && Date.now() - launchedAt < 3000 && screenTestWindow.running) {
                    program = "";
                    screenTestWindow.openOn(openArgs[0], openArgs[1], openArgs[2], openArgs[3]);
                } else if (screenTestWindow.external) {
                    screenTestWindow.running = false;
                }
            } else if (/#state/.test(source)) {
                let st;
                try { st = JSON.parse(out); } catch (e) { return; }
                if (!st || st.stamp <= stamp) return;
                stamp = st.stamp;
                const t = screenTestWindow;
                t.extMeasured = st.measured || 0;
                t.extMissed = st.missed || 0;
                t.extElapsed = st.elapsed || 0;
                // the program's choice (a click there) once it has taken over ours
                if (!sending && !again && st.applied === sent) {
                    t.safe = !!st.safe;
                    t.started = !!st.started;
                    t.page = st.page || 0;
                }
            }
        }
    }
    // the program's state for the steering here
    Timer {
        interval: 250
        repeat: true
        running: screenTestWindow.external && screenTestWindow.running && screenTestWindow.remote && screenRunner.id !== ""
        // a fixed name (see liveTurn): while an answer is still out, this does nothing
        onTriggered: screenRunner.connectSource("cat " + screenRunner.base + "/" + screenRunner.id + "/state.json 2>/dev/null #state")
    }
    // heading of a device: its name, at the right edge of its block (tests tab)
    // start test and copy – in the list and in the table alike
    component SectionHeading: RowLayout {
        property var sec: null
        property bool mark: false
        spacing: Kirigami.Units.smallSpacing
        QQC2.Label {
            id: headingText
            // as wide as the name, narrower (wrapped) only when there is no room;
            // measured in the bold font – implicitWidth was a few pixels short and
            // broke "System" into "Syste" and "m"
            Layout.fillWidth: true
            Layout.maximumWidth: Math.ceil(headingMetrics.advanceWidth) + 2
            text: sec ? sec.title : ""
            wrapMode: Text.Wrap
            font.weight: Font.Bold
            color: mark ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
            TextMetrics { id: headingMetrics; font: headingText.font; text: headingText.text }
        }
        Item { Layout.fillWidth: true }
        TestButton {
            visible: !!parent.sec && !!parent.sec.test
            cardKey: parent.sec ? parent.sec.key : ""
            title: parent.sec ? parent.sec.title : ""
            hz: parent.sec && parent.sec.hz || 0
        }
        CopyPartButton { sec: parent.sec }
    }
    // copies one device (in its heading); a tick for a moment after copying
    component CopyPartButton: QQC2.ToolButton {
        property var sec: null
        readonly property bool done: !!sec && info.copiedPart === sec.title
        icon.name: done ? "checkmark" : "edit-copy"
        text: done ? i18n("Copied") : i18n("Copy")
        display: QQC2.AbstractButton.IconOnly
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.text: i18n("Copy the information to the clipboard")
        onClicked: info.copySection(sec)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing * 2
        spacing: Kirigami.Units.largeSpacing

        RowLayout {
            Layout.fillWidth: true
            Kirigami.Icon {
                source: info.current === "system" ? "computer" : info.current === "monitors" ? "preferences-desktop-display"
                      : info.current === "bluetooth" ? "preferences-system-bluetooth"
                      : info.current === "tests" ? "chronometer" : "video-display"
                implicitWidth: Kirigami.Units.iconSizes.medium
                implicitHeight: implicitWidth
            }
            Kirigami.Heading {
                Layout.fillWidth: true
                level: 3
                text: i18n("Hardware information")
                elide: Text.ElideRight
            }
            QQC2.CheckBox {
                visible: info.tableMode && info.tableData.columns.length > 1
                text: i18n("Mark equal values")
                checked: info.markEqual
                onToggled: info.markEqual = checked
            }
            QQC2.CheckBox {
                visible: info.tableMode && info.tableData.columns.length > 1
                text: i18n("Only differences")
                checked: info.diffOnly
                onToggled: info.diffOnly = checked
            }
            // list (as on spec pages) or comparison table
            QQC2.ToolButton {
                icon.name: "view-list-details"
                text: i18n("List")
                checkable: true
                checked: !info.tableMode
                onClicked: { info.tableMode = false; checked = Qt.binding(() => !info.tableMode); }
            }
            QQC2.ToolButton {
                icon.name: "table"
                text: i18n("Comparison table")
                checkable: true
                checked: info.tableMode
                onClicked: { info.tableMode = true; checked = Qt.binding(() => info.tableMode); }
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: i18n("Graphics cards or monitors side by side, one column each")
            }
        }

        // one tab per graphics card and one for the system
        QQC2.TabBar {
            id: tabs
            Layout.fillWidth: true
            visible: info.tabList.length > 1
            currentIndex: Math.max(0, info.tabList.findIndex(d => d.key === info.current))
            Repeater {
                model: info.tabList
                QQC2.TabButton {
                    required property var modelData
                    text: modelData.title
                    width: implicitWidth
                    onClicked: info.current = modelData.key
                }
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            QQC2.ScrollView {
                id: scroll
                anchors.fill: parent
                // the content size is set: with more than one child the ScrollView
                // would not take it from the grid, and nothing could be scrolled
                // a table with many columns may be wider than the window: then it scrolls sideways
                contentWidth: info.tableMode ? Math.max(availableWidth, tableGrid.needed) : availableWidth
                contentHeight: info.tableMode && tableGrid.visible ? tableGrid.y + tableGrid.implicitHeight : sectionsGrid.implicitHeight
                QQC2.ScrollBar.horizontal.policy: info.tableMode ? QQC2.ScrollBar.AsNeeded : QQC2.ScrollBar.AlwaysOff

                // the rows split at their heading rows (one per monitor); without
                // headings one untitled section
                readonly property var sections: {
                    const out = [];
                    let cur = null;
                    for (let i = 0; i < info.rows.length; ++i) {
                        const r = info.rows[i];
                        // without headings (system, a single card): the device's name, so it
                        // has a heading with the copy button like the others
                        if (r.head || !cur) {
                            const g = info.gpuList.find(d => d.key === info.current);
                            cur = r.head ? { title: r.label, plain: r.plain || "", key: r.key || "", test: !!r.test, hz: r.hz || 0, rows: [] }
                                         : { title: g ? info.gpuHeading(g) : info.currentTitle, key: info.current, test: false, rows: [] };
                            out.push(cur);
                        }
                        if (!r.head) cur.rows.push(r);
                    }
                    return out;
                }
                // table mode: the sections that are not compared (tests tab: main
                // memory) – blocks of their own above the compared devices
                readonly property var listSections: info.tableMode ? sections.filter(sec => !info.inTable(sec)) : []
                // a wide window shows the sections side by side, like spec pages on
                // the web: one column per ~26 grid units
                // the sections shown as cards: all in the list, the blocks in table mode
                readonly property var shownSections: info.tableMode ? listSections : sections
                readonly property int sectionColumns: Math.max(1, Math.min(shownSections.length,
                                                      Math.floor(availableWidth / (info.u * 26))))
                // side by side each section is at most 30 grid units wide: in a very
                // wide window they stay next to each other instead of drifting apart
                // one width for the labels of all sections, so the values start at
                // the same place in each (the widest label, at most 12 grid units)
                FontMetrics { id: labelMetrics }
                readonly property real labelWidth: {
                    let w = 0;
                    info.rows.forEach(r => { if (!r.head) w = Math.max(w, labelMetrics.advanceWidth(r.label)); });
                    return Math.min(info.u * 12, Math.ceil(w) + 2);
                }
                // blocks in table mode: at most 34 grid units, like a table column group
                readonly property real sectionWidth: sectionColumns < 2 ? (info.tableMode ? Math.min(availableWidth, info.u * 34) : availableWidth)
                    : Math.min(info.u * 30, (availableWidth - sectionsGrid.columnSpacing * (sectionColumns - 1)) / sectionColumns)

                // comparison table: a header row with the columns, then one row per
                // property with a thin rule under it; equal values are dimmed
                // columns of a fixed width: between 12 and 22 grid units – they stay
                // next to each other in a wide window instead of spreading over it,
                // and with many monitors the table scrolls sideways instead of
                // squeezing them
                GridLayout {
                    id: tableGrid
                    visible: info.tableMode && cols > 0
                    // below the blocks (tests tab)
                    y: scroll.listSections.length ? sectionsGrid.implicitHeight + info.u * 1.5 : 0
                    readonly property int cols: info.tableData.columns.length
                    readonly property int span: Math.max(1, cols)    // value columns of the grid
                    // with blocks above (tests tab) their label width, so the values of
                    // both start at the same place
                    readonly property real labelW: scroll.listSections.length ? scroll.labelWidth : info.u * 11
                    readonly property real colW: Math.max(info.u * 12, Math.min(info.u * 22,
                        (scroll.availableWidth - labelW - columnSpacing * span) / span))
                    readonly property real needed: labelW + span * (colW + columnSpacing)
                    width: needed
                    columns: 1 + span
                    columnSpacing: info.u
                    rowSpacing: Math.round(Kirigami.Units.smallSpacing * 0.75)
                    Repeater {
                        model: {
                            if (!info.tableMode) return [];
                            const n = tableGrid.cols, cells = [{ kind: "corner", text: "" }];
                            if (!n) return [];
                            // the card the window was opened for
                            const fg = info.current === "gpus" ? info.gpuList.find(g => g.key === info.focusGpu) : null;
                            const cur = fg ? info.tableSections.findIndex(s => s.key === fg.key) : -1;
                            info.tableData.columns.forEach((t, i) => cells.push({ kind: "title", text: t, mark: i === cur,
                                                                                 sec: info.tableSections[i] || null }));
                            cells.push({ kind: "rule", span: 1 + n });
                            info.tableRows.forEach(r => {
                                cells.push({ kind: "label", text: r.label });
                                r.values.forEach((v, i) => cells.push({ kind: "value", text: v || "–", empty: !v,
                                                                        dim: n > 1 && !r.differs && !info.markEqual,
                                                                        group: info.markEqual ? r.groups[i] : -1 }));
                                cells.push({ kind: "rule", span: 1 + n, faint: true });
                            });
                            return cells;
                        }
                        delegate: Loader {
                            required property var modelData
                            Layout.alignment: Qt.AlignTop
                            Layout.columnSpan: modelData.span || 1
                            Layout.fillWidth: modelData.kind === "rule"
                            // the label column stays in place when the table scrolls
                            // sideways (like a frozen first column in a spreadsheet)
                            readonly property bool frozen: modelData.kind === "label" || modelData.kind === "corner"
                            z: frozen ? 2 : 0
                            Layout.fillHeight: frozen
                            transform: Translate { x: frozen ? scroll.contentItem.contentX : 0 }
                            readonly property real cellW: modelData.kind === "label" || modelData.kind === "corner" ? tableGrid.labelW
                                                        : modelData.kind === "rule" ? -1 : tableGrid.colW
                            Layout.preferredWidth: cellW
                            Layout.maximumWidth: cellW < 0 ? Number.POSITIVE_INFINITY : cellW
                            sourceComponent: modelData.kind === "rule" ? ruleCell : modelData.kind === "value" ? valueCell
                                           : modelData.kind === "title" ? titleCell
                                           : frozen ? frozenCell : textCell
                            // column title: the heading of its device
                            Component {
                                id: titleCell
                                SectionHeading {
                                    sec: modelData.sec
                                    mark: !!modelData.mark
                                }
                            }
                            Component {
                                id: ruleCell
                                Rectangle {
                                    implicitHeight: 1
                                    color: Kirigami.Theme.textColor
                                    opacity: modelData.faint ? 0.08 : 0.25
                                }
                            }
                            // a value; marked: tinted in the colour of its group of equal values
                            Component {
                                id: valueCell
                                Item {
                                    implicitHeight: valueText.implicitHeight
                                    Rectangle {
                                        visible: modelData.group >= 0
                                        anchors.fill: parent
                                        anchors.margins: -Math.round(Kirigami.Units.smallSpacing / 2)
                                        anchors.leftMargin: -Kirigami.Units.smallSpacing
                                        radius: Kirigami.Units.cornerRadius
                                        readonly property color c: info.groupColors[Math.max(0, modelData.group) % info.groupColors.length]
                                        color: Qt.rgba(c.r, c.g, c.b, 0.2)
                                        border.width: 1
                                        border.color: Qt.rgba(c.r, c.g, c.b, 0.45)
                                    }
                                    Kirigami.SelectableLabel {
                                        id: valueText
                                        width: parent.width
                                        text: modelData.text
                                        wrapMode: Text.Wrap
                                        opacity: modelData.empty ? 0.35 : modelData.dim ? 0.55 : 1
                                        font.features: { "tnum": 1 }
                                    }
                                }
                            }
                            // label of a row: an opaque cell, so it covers the values that
                            // scroll under it sideways
                            Component {
                                id: frozenCell
                                Item {
                                    implicitHeight: frozenText.implicitHeight
                                    // window colour, reaching into the gaps to the next row and
                                    // the first value column
                                    Rectangle {
                                        visible: scroll.contentItem.contentX > 0
                                        color: info.color
                                        anchors.fill: parent
                                        anchors.topMargin: -Math.ceil(tableGrid.rowSpacing / 2) - 1
                                        anchors.bottomMargin: -Math.ceil(tableGrid.rowSpacing / 2) - 1
                                        anchors.rightMargin: -tableGrid.columnSpacing / 2
                                    }
                                    Kirigami.SelectableLabel {
                                        id: frozenText
                                        width: parent.width
                                        text: modelData.text
                                        wrapMode: Text.Wrap
                                        opacity: 0.7
                                    }
                                }
                            }
                            Component {
                                id: textCell
                                Kirigami.SelectableLabel {
                                    text: modelData.text
                                    wrapMode: Text.Wrap
                                    font.weight: modelData.kind === "title" ? Font.Bold : Font.Normal
                                    color: modelData.mark ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                                    opacity: modelData.kind === "label" ? 0.7 : modelData.empty ? 0.35 : modelData.dim ? 0.55 : 1
                                    font.features: { "tnum": 1 }
                                }
                            }
                        }
                    }
                }

                GridLayout {
                    id: sectionsGrid
                    visible: scroll.shownSections.length > 0
                    // table mode: the blocks have rules like the table
                    width: scroll.sectionColumns * scroll.sectionWidth + columnSpacing * (scroll.sectionColumns - 1)
                    columns: scroll.sectionColumns
                    columnSpacing: info.u * 1.5
                    rowSpacing: info.u
                    uniformCellWidths: true
                    Repeater {
                        model: scroll.shownSections
                        ColumnLayout {
                            id: section
                            required property var modelData
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: scroll.sectionWidth
                            Layout.maximumWidth: scroll.sectionWidth
                            spacing: info.tableMode ? Math.round(Kirigami.Units.smallSpacing * 0.75) : Math.round(Kirigami.Units.smallSpacing * 1.5)
                            readonly property real contentWidth: {
                                let w = 0;
                                modelData.rows.forEach(r => w = Math.max(w, labelMetrics.advanceWidth(r.value)));
                                return scroll.labelWidth + info.u + Math.ceil(w);
                            }
                            SectionHeading {
                                Layout.fillWidth: true
                                // as wide as the content (label + longest value), so in a
                                // section over the whole window (system, a single card) the
                                // buttons end with the longest line, not at the window's edge
                                // table mode: the whole width, the name above the values
                                Layout.maximumWidth: info.tableMode ? -1 : Math.max(implicitWidth, section.contentWidth)
                                Layout.leftMargin: info.tableMode ? scroll.labelWidth + info.u : 0
                                visible: section.modelData.title !== ""
                                sec: section.modelData
                            }
                            Rectangle {
                                visible: info.tableMode
                                Layout.fillWidth: true
                                implicitHeight: 1
                                color: Kirigami.Theme.textColor
                                opacity: 0.25
                            }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: info.u
                                rowSpacing: info.tableMode ? Math.round(Kirigami.Units.smallSpacing * 0.75) : Math.round(Kirigami.Units.smallSpacing * 1.5)
                                Repeater {
                                    // label and value as two cells of the grid; table mode: a faint
                                    // rule under each row
                                    model: {
                                        const cells = [];
                                        const rs = section.modelData.rows;
                                        for (let i = 0; i < rs.length; ++i) {
                                            cells.push({ text: rs[i].label, head: true }, { text: rs[i].value, head: false });
                                            if (info.tableMode) cells.push({ rule: true });
                                        }
                                        return cells;
                                    }
                                    Loader {
                                        id: cell
                                        required property var modelData
                                        Layout.alignment: Qt.AlignTop
                                        Layout.columnSpan: modelData.rule ? 2 : 1
                                        Layout.fillWidth: !modelData.head
                                        Layout.preferredWidth: modelData.head ? scroll.labelWidth : -1
                                        Layout.maximumWidth: modelData.head ? scroll.labelWidth : -1
                                        sourceComponent: modelData.rule ? sectionRule : sectionText
                                        Component {
                                            id: sectionRule
                                            Rectangle {
                                                implicitHeight: 1
                                                color: Kirigami.Theme.textColor
                                                opacity: 0.08
                                            }
                                        }
                                        Component {
                                            id: sectionText
                                            Kirigami.SelectableLabel {
                                                text: cell.modelData.text
                                                wrapMode: Text.Wrap
                                                opacity: cell.modelData.head ? 0.7 : 1
                                                font.features: { "tnum": 1 }
                                            }
                                        }
                                    }
                                }
                            }
                        }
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
                visible: !info.loading && (info.rows.length === 0 || (info.tableMode && info.diffOnly && info.tableRows.length === 0))
                text: info.rows.length ? i18n("No differences") : i18n("No information found")
                opacity: 0.6
            }
        }

        // steering of a screen test on another monitor: that one shows only the picture
        Rectangle {
            id: steering
            readonly property bool active: screenTestWindow.running && screenTestWindow.remote
            visible: active
            Layout.fillWidth: true
            implicitHeight: steerRow.implicitHeight + Kirigami.Units.largeSpacing * 2
            radius: Kirigami.Units.cornerRadius
            color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.15)
            border.color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.5)
            RowLayout {
                id: steerRow
                anchors.fill: parent
                anchors.margins: Kirigami.Units.largeSpacing
                spacing: Kirigami.Units.largeSpacing
                Kirigami.Icon {
                    source: "view-fullscreen"
                    implicitWidth: Kirigami.Units.iconSizes.medium
                    implicitHeight: implicitWidth
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: screenTestWindow.started ? i18n("Screen test on %1: %2", screenTestWindow.monitor, screenTestWindow.caption)
                                                       : i18n("Screen test on %1", screenTestWindow.monitor)
                        font.weight: Font.Bold
                        wrapMode: Text.Wrap
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: screenTestWindow.started ? screenTestWindow.cur.hint : screenTestWindow.startText
                        wrapMode: Text.Wrap
                    }
                    // the motion values; restarting them sits beside them, so the
                    // buttons below stay in place on every picture
                    RowLayout {
                        Layout.fillWidth: true
                        visible: screenTestWindow.started && screenTestWindow.cur.kind === "motion"
                        QQC2.Label {
                            Layout.fillWidth: true
                            text: screenTestWindow.motionInfo
                            font.weight: Font.Bold
                            wrapMode: Text.Wrap
                        }
                        QQC2.ToolButton {
                            icon.name: "view-refresh"
                            text: i18n("Restart measuring")
                            display: QQC2.AbstractButton.TextBesideIcon
                            onClicked: screenTestWindow.restartMeasuring()
                        }
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        visible: screenTestWindow.started
                        text: screenTestWindow.warning
                        opacity: 0.7
                        wrapMode: Text.Wrap
                    }
                    // choose a picture directly; wraps in a narrow window
                    ScreenTestChips {
                        visible: screenTestWindow.started
                        Layout.fillWidth: true
                        Layout.topMargin: Kirigami.Units.smallSpacing
                        test: screenTestWindow
                    }
                    // below the text, so a narrow window does not cut them off
                    Flow {
                        Layout.fillWidth: true
                        Layout.topMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.smallSpacing
                        // start page: the choice
                        QQC2.Button {
                            visible: !screenTestWindow.started
                            text: i18n("All test pictures")
                            onClicked: screenTestWindow.start(false)
                        }
                        QQC2.Button {
                            visible: !screenTestWindow.started
                            text: i18n("Without patterns and motion")
                            onClicked: screenTestWindow.start(true)
                        }
                        QQC2.Button {
                            visible: screenTestWindow.started
                            icon.name: "go-previous"
                            text: i18n("Back")
                            enabled: screenTestWindow.page > 0
                            onClicked: screenTestWindow.go(-1)
                        }
                        QQC2.Button {
                            visible: screenTestWindow.started
                            icon.name: "go-next"
                            text: i18n("Next")
                            enabled: screenTestWindow.page < screenTestWindow.pages.length - 1
                            onClicked: screenTestWindow.go(1)
                        }
                        QQC2.Button {
                            icon.name: "dialog-close"
                            text: screenTestWindow.started ? i18n("End") : i18n("Cancel")
                            onClicked: screenTestWindow.end()
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            QQC2.Label {
                Layout.fillWidth: true
                text: info.status || (info.current === "tests"
                      ? i18n("Each test takes about 15 seconds and starts with the speedometer next to its name. The network facts are read when the tab opens; the internet test talks to speed.cloudflare.com only on request.")
                      : info.current === "system" ? i18n("Read from the system when the window opens – without serial numbers.")
                      : i18n("Kept up to date while the window is open – without serial numbers."))
                font: Kirigami.Theme.smallFont
                wrapMode: Text.Wrap
                opacity: 0.6
            }
            QQC2.Button {
                icon.name: "document-save-as"
                text: i18n("Save as …")
                enabled: info.devices.length > 0 && !info.exporting
                onClicked: {
                    saveDialog.selectedFile = saveDialog.currentFolder + "/" + i18n("hardware-information") + ".txt";
                    saveDialog.open();
                }
            }
            QQC2.Button {
                icon.name: info.copied ? "checkmark" : "edit-copy"
                text: info.copied ? i18n("Copied") : i18n("Copy all")
                enabled: info.rows.length > 0
                onClicked: info.copyAll()
            }
            // a little apart from the other buttons
            Item { implicitWidth: Kirigami.Units.gridUnit }
            QQC2.Button {
                icon.name: "window-close"
                text: i18n("Close")
                onClicked: info.close()
            }
        }
    }
}
