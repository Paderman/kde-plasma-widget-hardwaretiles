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
    property string current: ""       // the tab: "gpus" | PCI address | "monitors" | "system"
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
        ? [{ key: "gpus", title: i18n("Graphics cards") }].concat(devices.filter(d => !isGpuKey(d.key)))
        : devices).concat(devices.length ? [{ key: "tests", title: i18n("Tests") }] : [])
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
    function commandFor(key) {
        const script = Qt.resolvedUrl("../code/hw-info.sh").toString().replace(/^file:\/\//, "");
        // monitors: KDE's display settings as JSON, then the EDID facts.
        // kscreen-doctor waits forever without a display connection (e.g. a
        // QT_QPA_PLATFORM=offscreen inherited) – normal platform and a time limit,
        // at worst the EDID facts remain
        if (key === "monitors")
            return "env -u QT_QPA_PLATFORM timeout 5 kscreen-doctor -j 2>/dev/null; echo; echo '#EDID'; sh '" + script + "' monitors";
        // tests: only which driver each card uses – the results come from the speed tests
        if (key === "tests")
            return ["echo"].concat(gpuList.map(g => {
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

    // ---- speed tests: main memory ("ram", code/ram-speedtest.py) and NVIDIA
    // cards (PCI address, code/gpu-speedtest.py) ---------------------------------
    // results stay while the window is open: { "ram" | PCI address: lines of the script }
    property var speed: ({})
    property var speedBefore: ({})    // the run before, shown in brackets next to the new one
    property var testQueue: []        // what is still to test
    property string testing: ""       // "ram" or the card being tested
    // one script call per test: each row is filled as soon as its test is done
    function stepsFor(key) { return key === "ram" ? ["READ", "WRITE", "COPY"] : ["H2D", "D2H", "BIDI", "VRAM"]; }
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
               : i18n("Testing %1 – about 15 seconds. The PCIe tiles show the data meanwhile.", g ? g.title : testing);
        // the old results move into the brackets; a failed run keeps the one before it
        const old = speed[testing] || "";
        if (/^(H2D|D2H|BIDI|VRAM|READ|WRITE|COPY)\t/m.test(old)) setSpeed(speedBefore, testing, old, "speedBefore");
        setSpeed(speed, testing, "", "speed");
        stepQueue = stepsFor(testing);
        nextStep();
    }
    function nextStep() {
        if (!stepQueue.length) { nextTest(); return; }
        testStep = stepQueue[0];
        stepQueue = stepQueue.slice(1);
        showTests();
        const ram = testing === "ram";
        const script = Qt.resolvedUrl(ram ? "../code/ram-speedtest.py" : "../code/gpu-speedtest.py").toString().replace(/^file:\/\//, "");
        speedExec.connectSource("python3 -I '" + script + "' " + (ram ? "" : testing + " ") + testStep + " #" + Date.now());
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
        if (!visible) {
            width = Math.round(u * 40);
            height = Math.round(u * 32);
        }
        show();
        raise();
        requestActivate();
    }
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
    Timer {
        interval: info.current === "monitors" ? 2000 : 5000
        repeat: true
        running: info.visible && !info.exporting
                 && (info.current === "monitors" || info.current === "gpus" || info.isGpuKey(info.current))
        onTriggered: {
            if (info.loading || info.liveSource) return;
            const cmd = info.commandFor(info.current);
            if (!cmd) return;
            info.liveSource = cmd + " #live" + Date.now();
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
            const job = info.jobs.find(j => source in j.wait);
            if (job) { info.jobPart(job, source, String(data["stdout"] || "")); return; }
            if (source === info.liveSource) {
                info.liveSource = "";
                const out = String(data["stdout"] || "");
                // an empty answer (a tool hanging, timeout) keeps what is shown
                if (out.trim() && out !== info.lastOut) {
                    info.lastOut = out;
                    info.rows = info.rowsFor(info.current, out);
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
        if (key === "monitors") {
            const names = {};
            devices.forEach(d => names[d.key] = d.title);
            return HwInfo.monitorRows(out, fmt, names);
        }
        if (key === "tests") {
            // main memory first, then one section per NVIDIA card with its results;
            // other cards cannot be tested
            const nv = nvidiaIn(key, out);
            const progress = k => ({
                before: speedBefore[k] || "",
                running: testing === k ? testStep : "",
                waiting: testing === k ? stepQueue : []
            });
            let rs = [{ label: i18n("Main memory"), value: "", head: true, key: "ram", test: true }]
                     .concat(HwInfo.ramRows(speed.ram || "", fmt, progress("ram")));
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
    function inTable(sec) { return current !== "tests" || isGpuKey(sec.key); }
    readonly property var tableSections: scroll.sections.filter(sec => inTable(sec))
    readonly property var tableData: HwInfo.table(tableSections)
    readonly property var tableRows: diffOnly ? tableData.rows.filter(r => r.differs) : tableData.rows

    // clipboard: QML has no direct access – a hidden text field copies its text
    TextEdit { id: clip; visible: false }
    function copyAll() {
        if (tableMode && tableData.columns.length > 1) {
            // the sections above the table first (tests tab: main memory)
            const above = scroll.listSections.map(sec => HwInfo.asText(sec.title, sec.rows));
            toClipboard(above.concat([HwInfo.tableText({ columns: tableData.columns, rows: tableRows })]).join("\n\n"));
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
        toClipboard(HwInfo.asText(sec.title, sec.rows));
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

    Shortcut { sequences: [StandardKey.Cancel]; onActivated: info.close() }

    // start button of the speed test of the main memory or of one card (tests tab:
    // in its heading); the progress shows in the rows
    component TestButton: QQC2.ToolButton {
        property string cardKey: ""
        icon.name: "speedometer"
        text: i18n("Start test")
        display: QQC2.AbstractButton.IconOnly
        enabled: !info.testing && !info.loading
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.text: cardKey === "ram"
            ? i18n("Start test: reads, writes and copies large blocks of the main memory for about 15 seconds and measures how fast that goes. The computer may react slowly meanwhile.")
            : i18n("Start test: copies data between main memory and the card and within its video memory for about 15 seconds and measures how fast that goes.")
        onClicked: info.runSpeedTest([cardKey])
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
                contentHeight: info.tableMode ? tableGrid.implicitHeight : sectionsGrid.implicitHeight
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
                            cur = r.head ? { title: r.label, key: r.key || "", test: !!r.test, rows: [] }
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
                readonly property int sectionColumns: Math.max(1, Math.min(sections.length,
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
                readonly property real sectionWidth: sectionColumns < 2 ? availableWidth
                    : Math.min(info.u * 30, (availableWidth - sectionsGrid.columnSpacing * (sectionColumns - 1)) / sectionColumns)

                // comparison table: a header row with the columns, then one row per
                // property with a thin rule under it; equal values are dimmed
                // columns of a fixed width: between 12 and 22 grid units – they stay
                // next to each other in a wide window instead of spreading over it,
                // and with many monitors the table scrolls sideways instead of
                // squeezing them
                GridLayout {
                    id: tableGrid
                    visible: info.tableMode
                    readonly property int cols: info.tableData.columns.length
                    readonly property int span: Math.max(1, cols)    // value columns of the grid
                    // with blocks above the compared devices (tests tab: main memory)
                    // the widest label of all, so nothing wraps there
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
                            const n = tableGrid.cols, all = tableGrid.span, cells = [];
                            // devices that are not compared (tests tab: main memory) first, each
                            // as a block of its own in the same style; its values span all columns
                            scroll.listSections.forEach(sec => {
                                // its name above the values, like the names of the compared devices
                                cells.push({ kind: "corner", text: "" }, { kind: "title", text: sec.title, sec: sec, span: all });
                                cells.push({ kind: "rule", span: 1 + all });
                                sec.rows.forEach(r => {
                                    cells.push({ kind: "label", text: r.label },
                                               { kind: "value", text: r.value || "–", empty: !r.value, dim: false, group: -1, span: all });
                                    cells.push({ kind: "rule", span: 1 + all, faint: true });
                                });
                                cells.push({ kind: "gap", span: 1 + all });
                            });
                            if (!n) return cells;
                            cells.push({ kind: "corner", text: "" });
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
                            Layout.fillWidth: modelData.kind === "rule" || modelData.kind === "gap"
                            // the label column stays in place when the table scrolls
                            // sideways (like a frozen first column in a spreadsheet)
                            readonly property bool frozen: modelData.kind === "label" || modelData.kind === "corner"
                            z: frozen ? 2 : 0
                            Layout.fillHeight: frozen
                            transform: Translate { x: frozen ? scroll.contentItem.contentX : 0 }
                            readonly property real cellW: modelData.kind === "label" || modelData.kind === "corner" ? tableGrid.labelW
                                                        : modelData.kind === "rule" || modelData.kind === "gap" ? -1
                                                        : modelData.span > 1 ? modelData.span * tableGrid.colW + (modelData.span - 1) * tableGrid.columnSpacing
                                                        : tableGrid.colW
                            Layout.preferredWidth: cellW
                            Layout.maximumWidth: cellW < 0 ? Number.POSITIVE_INFINITY : cellW
                            sourceComponent: modelData.kind === "rule" ? ruleCell : modelData.kind === "gap" ? gapCell
                                           : modelData.kind === "value" ? valueCell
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
                            // space between a block and the compared devices
                            Component {
                                id: gapCell
                                Item { implicitHeight: info.u }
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
                    visible: !info.tableMode
                    width: scroll.sectionColumns * scroll.sectionWidth + columnSpacing * (scroll.sectionColumns - 1)
                    columns: scroll.sectionColumns
                    columnSpacing: info.u * 1.5
                    rowSpacing: info.u
                    uniformCellWidths: true
                    Repeater {
                        model: info.tableMode ? [] : scroll.sections
                        ColumnLayout {
                            id: section
                            required property var modelData
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: scroll.sectionWidth
                            Layout.maximumWidth: scroll.sectionWidth
                            spacing: Math.round(Kirigami.Units.smallSpacing * 1.5)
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
                                Layout.maximumWidth: Math.max(implicitWidth, section.contentWidth)
                                visible: section.modelData.title !== ""
                                sec: section.modelData
                            }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: info.u
                                rowSpacing: Math.round(Kirigami.Units.smallSpacing * 1.5)
                                Repeater {
                                    // label and value as two cells of the grid
                                    model: {
                                        const cells = [];
                                        const rs = section.modelData.rows;
                                        for (let i = 0; i < rs.length; ++i)
                                            cells.push({ text: rs[i].label, head: true }, { text: rs[i].value, head: false });
                                        return cells;
                                    }
                                    Kirigami.SelectableLabel {
                                        required property var modelData
                                        Layout.alignment: Qt.AlignTop
                                        Layout.fillWidth: !modelData.head
                                        Layout.preferredWidth: modelData.head ? scroll.labelWidth : -1
                                        Layout.maximumWidth: modelData.head ? scroll.labelWidth : -1
                                        text: modelData.text
                                        wrapMode: Text.Wrap
                                        opacity: modelData.head ? 0.7 : 1
                                        font.features: { "tnum": 1 }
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

        RowLayout {
            Layout.fillWidth: true
            QQC2.Label {
                Layout.fillWidth: true
                text: info.status || (info.current === "tests"
                      ? i18n("Each test takes about 15 seconds. Main memory: reads, writes and copies with all processor threads. Graphics card: copies data between main memory and the card and within its video memory – the PCIe tiles show the data.")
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
