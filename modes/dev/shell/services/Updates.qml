pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// Pending updates (scripts/updates.py: pacman, AUR, Flatpak, Arch news) and the
// update itself, which runs in your terminal, floating (bin/tide-term, scripts/update-run.sh). The panel
// follows the terminal's log: phase, percent, the package being installed, and
// when pacman is waiting for an answer. A shell restart picks a running update up
// again from the same log.
Singleton {
    id: root

    property var groups: ({ system: [], apps: [], aur: [], flatpak: [] })
    property var news: ({ ok: false, posts: [] })
    property var recent: []
    property real checkedAt: 0
    property bool checking: false

    // the panel's switches, kept in theme.json
    readonly property bool includeAur: Theme.opt("updatesAur", true)
    readonly property bool includeFlatpak: Theme.opt("updatesFlatpak", true)
    readonly property bool snapshot: Theme.opt("updatesSnapshot", true)
    readonly property bool reviewAur: Theme.opt("updatesReviewAur", true)
    // the AUR helper (scripts/aur-helper.sh): Settings → System, "auto" finds it
    readonly property string aurHelper: Theme.opt("updatesAurHelper", "auto")
    property var helperInfo: ({ use: "", auto: "", found: [] })
    function loadHelper() { if (!helperProc.running) helperProc.running = true; }
    Process {
        id: helperProc
        command: ["bash", Quickshell.shellDir + "/scripts/aur-helper.sh", "--json", root.aurHelper]
        stdout: StdioCollector { onStreamFinished: { try { root.helperInfo = JSON.parse(text); } catch (e) {} } }
    }
    onAurHelperChanged: loadHelper()
    property bool isCachyOs: false
    Process { id: distroCheck; running: true; command: ["grep", "-qi", "cachyos", "/etc/os-release"]; onExited: code => root.isCachyOs = code === 0 }
    Component.onCompleted: loadHelper()
    // CachyOS news next to Arch's (default on CachyOS; Settings can change it)
    readonly property bool cachyNews: Theme.opt("updatesCachyNews", isCachyOs)

    // held back (theme.json "updatesHeld": package names, Flatpak app ids): still listed,
    // but not counted and skipped by the update (pacman/yay --ignore) until released
    readonly property var held: Theme.opt("updatesHeld", [])
    function key(r) { return r.id || r.name; }
    function isHeld(r) { return held.indexOf(key(r)) >= 0; }
    function setHeld(r, on) {
        const h = held.filter(x => x !== key(r));
        if (on) h.push(key(r));
        Theme.set("updatesHeld", h);
    }
    readonly property int listed: ["system", "apps", "aur", "flatpak"].reduce((s, k) => s + (included(k) ? groups[k].length : 0), 0)
    function included(key) {
        return (key !== "aur" || includeAur) && (key !== "flatpak" || includeFlatpak);
    }
    readonly property int count: ["system", "apps", "aur", "flatpak"].reduce((s, k) => s + (included(k) ? groups[k].filter(r => !isHeld(r)).length : 0), 0)
    readonly property int availableCount: count + (TideUpdate.available ? 1 : 0)
    readonly property real totalMb: ["system", "apps", "aur", "flatpak"].reduce((s, k) => s + (included(k) ? groups[k].reduce((a, r) => a + (isHeld(r) ? 0 : r.mb), 0) : 0), 0)

    function mb(n) {
        if (n <= 0) return "";
        if (n >= 1000) return (n / 1000).toFixed(2) + " GB";
        return (n >= 10 ? Math.round(n) : n.toFixed(1)) + " MB";
    }
    function ago(t) {
        if (!t) return "";
        const s = Math.max(0, Date.now() / 1000 - t);
        if (s < 60) return "just now";
        if (s < 3600) return Math.floor(s / 60) + " min ago";
        if (s >= 86400) return Math.floor(s / 86400) + " d ago";
        return Math.floor(s / 3600) + " h ago";
    }

    function check() {
        if (phase === "busy" || TideUpdate.installing) return;
        TideUpdate.check();
        if (checker.running) return;
        root.checking = true;
        checker.running = true;
    }
    Process {
        id: checker
        command: ["env", "TIDE_AUR_HELPER=" + root.aurHelper, "python3", "-I", Quickshell.shellDir + "/scripts/updates.py", "--news", root.cachyNews ? "arch,cachyos" : "arch"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.checking = false;
                let d;
                try { d = JSON.parse(text); } catch (e) { return; }
                root.groups = { system: d.system, apps: d.apps, aur: d.aur, flatpak: d.flatpak };
                if (d.news.ok) root.news = d.news;
                root.recent = Array.isArray(d.recent) ? d.recent : [];
                root.checkedAt = d.checked;
            }
        }
        onExited: root.checking = false
    }
    Timer {
        interval: Theme.updatesEveryMinutes * 60 * 1000
        running: true
        repeat: true
        onTriggered: root.check()
    }
    // first check shortly after login
    Timer { interval: 30000; running: true; onTriggered: root.check() }

    // ---------- the update ----------
    property string phase: "list"          // list | busy | done
    property bool dryRun: false            // rehearse with sample output (IPC: updates dryRun true)
    property int planned: 0                // packages when it started
    property var plannedNames: []
    property bool needsRestart: false      // kernel, drivers or firmware were updated
    property string step: ""               // pacman | aur | flatpak
    property string onlyGroup: ""          // "" | flatpak | aur
    property string onlyTarget: ""         // single ref/pkg when installing or uninstalling one item
    property string targetLabel: ""        // display label for single item
    property string runAction: "update"    // update | uninstall
    property string onlyKey: ""            // updatesHeld key to clear after uninstall
    property string stage: ""              // the design's phase line
    property int pct: 0
    property string current: ""
    property int doneN: 0
    property int installN: 0               // pacman's (k/N) total
    property bool waiting: false           // a question is open in the terminal
    property var pacnew: []
    property var codes: ({})
    property int seconds: 0
    // the log is only read once this run's id shows up (an old log may still be there)
    property string runId: ""
    property bool seenRun: false
    readonly property bool failed: Object.keys(codes).some(k => codes[k] !== 0)
    readonly property string dir: (Quickshell.env("XDG_RUNTIME_DIR") || (Quickshell.env("HOME") + "/.cache")) + "/tide-updates"
    property real busySince: 0
    property int deadChecks: 0

    signal started()
    function launchRun(opts) {
        if (phase === "busy" || TideUpdate.installing) return;
        const og = opts && opts.group ? opts.group : "";
        const ot = opts && opts.target ? opts.target : "";
        const tl = opts && opts.label ? opts.label : "";
        const act = opts && opts.action === "uninstall" ? "uninstall" : "update";
        const okKey = opts && opts.key ? opts.key : "";
        const names = [];
        let restart = false;
        if (ot) {
            names.push(tl || ot);
        } else if (og) {
            for (const r of (groups[og] || [])) if (!isHeld(r)) names.push(r.name);
        } else {
            if (count === 0) return;
            for (const k of ["system", "apps", "aur", "flatpak"]) {
                if (!included(k)) continue;
                for (const r of groups[k]) if (!isHeld(r)) names.push(r.name);
                if (k === "system" && groups[k].some(r => !isHeld(r))) restart = true;
            }
        }
        if (names.length === 0) return;
        onlyGroup = og;
        onlyTarget = ot;
        targetLabel = tl;
        runAction = act;
        onlyKey = okKey;
        plannedNames = names;
        planned = names.length;
        needsRestart = restart;
        resetRun();
        runId = String(Date.now());
        seenRun = false;
        busySince = Date.now();
        phase = "busy";
        Quickshell.execDetached([
            "env",
            "TIDE_ACCENT=" + Theme.accentTarget,
            "TIDE_AUR_HELPER=" + aurHelper,
            "TIDE_HELD=" + (ot ? "" : held.join(",")),
            "TIDE_ONLY_GROUP=" + og,
            "TIDE_ONLY_TARGET=" + ot,
            "TIDE_ACTION=" + act,
            termTool, act === "uninstall" ? "Uninstall" : "Updates",
            "bash", Quickshell.shellDir + "/scripts/update-run.sh",
            dryRun ? "dry" : "real",
            includeAur ? "1" : "0",
            includeFlatpak ? "1" : "0",
            snapshot ? "1" : "0",
            runId,
            reviewAur ? "1" : "0"
        ]);
        follow.restart();
        started();
    }
    function start() { launchRun({}); }
    function startGroup(groupKey) {
        if (groupKey !== "flatpak" && groupKey !== "aur") return;
        launchRun({ group: groupKey });
    }
    function installOne(groupKey, row) {
        if (!row) return;
        if (groupKey === "flatpak") {
            const tgt = row.ref || row.id || "";
            if (!tgt) return;
            launchRun({ group: "flatpak", target: tgt, label: row.name || row.id });
        } else if (groupKey === "aur") {
            const tgt = row.name || row.id || "";
            if (!tgt) return;
            launchRun({ group: "aur", target: tgt, label: row.name || row.id });
        }
    }
    function uninstallOne(groupKey, row) {
        if (!row) return;
        if (groupKey === "flatpak") {
            const tgt = row.ref || row.id || "";
            if (!tgt) return;
            launchRun({ group: "flatpak", target: tgt, label: row.name || row.id, key: key(row), action: "uninstall" });
        } else if (groupKey === "aur") {
            const tgt = row.name || row.id || "";
            if (!tgt) return;
            launchRun({ group: "aur", target: tgt, label: row.name || row.id, key: key(row), action: "uninstall" });
        }
    }
    function resetRun() {
        step = "";
        if (runAction === "uninstall") {
            stage = "Uninstalling " + (targetLabel || onlyTarget);
            current = onlyGroup === "flatpak" ? "Preparing Flatpak…" : "Preparing pacman…";
        } else if (onlyGroup === "flatpak") {
            stage = onlyTarget ? ("Updating " + (targetLabel || onlyTarget)) : "Updating Flatpak apps";
            current = "Preparing Flatpak…";
        } else if (onlyGroup === "aur") {
            stage = onlyTarget ? ("Updating " + (targetLabel || onlyTarget)) : "Updating AUR packages";
            current = "Preparing " + (helperInfo.use || "the AUR helper") + "…";
        } else {
            stage = "Checking for conflicts";
            current = "Preparing…";
        }
        pct = 0; doneN = 0; installN = 0; waiting = false; pacnew = []; codes = ({}); seconds = 0;
        deadChecks = 0;
    }
    // back to the list after "Close" on the done view
    function finish() {
        onlyGroup = "";
        onlyTarget = "";
        targetLabel = "";
        runAction = "update";
        onlyKey = "";
        phase = "list";
        check();
    }
    // your terminal, as a floating window (bin/tide-term)
    readonly property string termTool: Quickshell.env("HOME") + "/.config/Tide/bin/tide-term"
    function restartNow() { Quickshell.execDetached(["systemctl", "reboot"]); }
    function reviewPacnew() {
        Quickshell.execDetached([termTool, "pacdiff", "sudo", "pacdiff"]);
    }
    function openNews() {
        const p = news.posts[0];
        const url = p && /^https?:\/\//i.test(String(p.link || "")) ? p.link : "https://archlinux.org/news/";
        Quickshell.execDetached(["xdg-open", url]);
    }

    // reads the log from the top every time it starts (also after a shell restart)
    Timer {
        id: follow
        interval: 700
        onTriggered: {
            if (tail.running) {
                tail.running = false;
                Qt.callLater(() => { if (root.phase === "busy") tail.running = true; });
            } else {
                tail.running = true;
            }
        }
    }
    Process {
        id: tail
        command: ["tail", "-n", "+1", "-F", root.dir + "/log"]
        stdout: SplitParser { onRead: line => root.feed(line) }
    }
    function feed(raw) {
        // pacman redraws progress with \r; colour codes are dropped
        const parts = raw.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "").split("\r");
        for (let i = 0; i < parts.length; i++) {
            const l = parts[i];
            if (l.trim() === "" && i < parts.length - 1) continue;
            line(l, i === parts.length - 1);
        }
    }
    function line(l, last) {
        if (l.startsWith("Script started") || l.startsWith("Script done")) return;
        const m = l.match(/^::tide:: (\w+) ?(.*)$/);
        if (runId !== "" && !seenRun) {
            if (m && m[1] === "run" && m[2] === runId) seenRun = true;
            return;
        }
        if (m) {
            const a = m[2].split(" ");
            if (m[1] === "step") {
                step = a[0];
                if (step === "aur") {
                    if (runAction === "uninstall") {
                        stage = "Uninstalling " + (targetLabel || onlyTarget);
                        pct = Math.max(pct, 25);
                        current = "Removing " + (targetLabel || onlyTarget);
                    } else {
                        stage = onlyTarget ? ("Updating " + (targetLabel || onlyTarget)) : "Updating AUR packages";
                        pct = Math.max(pct, onlyGroup ? 25 : 85);
                        current = onlyTarget ? ("Building " + (targetLabel || onlyTarget)) : ("Building with " + (helperInfo.use || "the AUR helper"));
                    }
                }
                if (step === "flatpak") {
                    if (runAction === "uninstall") {
                        stage = "Uninstalling " + (targetLabel || onlyTarget);
                        pct = Math.max(pct, 25);
                        current = "Removing " + (targetLabel || onlyTarget);
                    } else {
                        stage = onlyTarget ? ("Updating " + (targetLabel || onlyTarget)) : "Updating Flatpak apps";
                        pct = Math.max(pct, onlyGroup ? 25 : 93);
                        current = onlyTarget ? ("Updating " + (targetLabel || onlyTarget)) : "flatpak update";
                    }
                }
            } else if (m[1] === "rc") {
                const c = Object.assign({}, codes);
                c[a[0]] = parseInt(a[1]);
                codes = c;
            } else if (m[1] === "end") {
                seconds = parseInt(a[0]) || 0;
                waiting = false;
                pct = 100;
                tail.running = false;
                phase = "done";
                if (!failed) {
                    doneN = planned;
                    if (runAction === "uninstall" && onlyKey !== "" && held.indexOf(onlyKey) >= 0)
                        Theme.set("updatesHeld", held.filter(x => x !== onlyKey));
                }
                root.check();
            }
            return;
        }
        if (phase !== "busy") phase = "busy";
        let k;
        if (/^:: Synchronizing/.test(l)) { stage = "Checking for conflicts"; pct = Math.max(pct, 3); }
        else if (/^:: Starting full system upgrade/.test(l)) pct = Math.max(pct, 8);
        else if (/^:: Retrieving packages/.test(l)) { stage = "Downloading"; pct = Math.max(pct, 15); current = "Downloading " + root.mb(root.totalMb); }
        else if (/checking keys|checking package integrity/.test(l)) { stage = "Installing"; pct = Math.max(pct, 35); }
        else if ((k = l.match(/^\((\s*\d+)\/(\d+)\) (upgrading|installing|reinstalling|downgrading|removing) (\S+)/))) {
            const n = parseInt(k[1]), of = parseInt(k[2]);
            stage = k[3] === "removing" ? "Removing" : "Installing";
            installN = of;
            doneN = Math.min(planned, n);
            current = (k[3] === "removing" ? "Removed " : "Updated ") + n + " of " + of + " · " + k[4];
            pct = Math.max(pct, 40 + Math.round(35 * n / of));
        }
        else if (/^:: Running post-transaction hooks/.test(l)) { stage = "Running post-install steps"; pct = Math.max(pct, 78); current = "Post-install hooks"; }
        else if ((k = l.match(/installed as (\S+\.pacnew)/))) pacnew = pacnew.concat([k[1]]);
        else if (step === "flatpak" && (k = l.match(/^\s*(\d+)\.\s+\S+\s+(\S+)/))) {
            current = "Flatpak · " + k[2];
            if (onlyGroup === "flatpak" && planned > 0)
                pct = Math.max(pct, Math.min(95, 25 + Math.round(70 * Math.min(planned, parseInt(k[1]) || 1) / planned)));
        }
    }

    // pacman, sudo or the AUR helper waiting for an answer: the log's unfinished last line
    // ends in a question (SplitParser only sees finished lines, so poll the tail)
    Timer {
        interval: 1000
        repeat: true
        running: root.phase === "busy"
        onTriggered: if (!promptProc.running) promptProc.running = true
    }
    Process {
        id: promptProc
        command: ["tail", "-c", "400", root.dir + "/log"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lastLine = text.slice(text.lastIndexOf("\n") + 1).split("\r").pop().replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "");
                root.waiting = root.phase === "busy" && /(\[[YyNn](\/[YyNnAa])+\]|password[^:]*:|\[default=[^\]]*\]:?|Enter a [^:]*:|==>.*)\s*$/.test(lastLine);
            }
        }
    }

    // verify the update script PID is alive (resuming after restart & recovering if closed abruptly)
    Process {
        id: aliveCheck
        property bool resumeMode: false
        command: ["sh", "-c", 'p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null', "sh", root.dir + "/pid"]
        onExited: code => {
            const resuming = resumeMode;
            resumeMode = false;
            if (resuming) {
                if (code === 0 && root.phase === "list") {
                    root.resetRun();
                    root.runId = "";
                    root.planned = root.count;
                    root.busySince = Date.now();
                    root.phase = "busy";
                    follow.restart();
                } else if (code !== 0) {
                    Quickshell.execDetached(["rm", "-f", root.dir + "/pid"]);
                }
                return;
            }
            if (root.phase !== "busy") return;
            if (code === 0) {
                root.deadChecks = 0;
                return;
            }
            if (!root.seenRun && root.runId !== "") {
                if (Date.now() - root.busySince > 8000) {
                    tail.running = false;
                    root.waiting = false;
                    root.phase = "list";
                    Quickshell.execDetached(["rm", "-f", root.dir + "/pid"]);
                }
                return;
            }
            root.deadChecks++;
            if (root.deadChecks >= 2) {
                tail.running = false;
                root.waiting = false;
                Quickshell.execDetached(["rm", "-f", root.dir + "/pid"]);
                root.codes = Object.assign({}, root.codes, { run: 1 });
                root.phase = "done";
            }
        }
    }
    Timer {
        interval: 3000
        repeat: true
        running: root.phase === "busy"
        onTriggered: {
            if (Date.now() - root.busySince >= 3000 && !aliveCheck.running) {
                aliveCheck.resumeMode = false;
                aliveCheck.running = true;
            }
        }
    }

    // a shell restart mid-update: carry on following the same log (only if the pid is alive)
    FileView {
        id: pidFile
        path: root.dir + "/pid"
        printErrors: false
        onLoaded: {
            if (text().trim() !== "" && root.phase === "list" && !aliveCheck.running) {
                aliveCheck.resumeMode = true;
                aliveCheck.running = true;
            }
        }
    }

    IpcHandler {
        target: "updates"
        function dryRun(on: bool): void { root.dryRun = on; }
        function check(): void { root.check(); }
        function state(): string { return root.phase + " " + root.pct + "% " + root.stage + " · " + root.current + (root.waiting ? " · waiting" : "") + " · count " + root.availableCount + " · Tide " + TideUpdate.status.state; }
    }
}
