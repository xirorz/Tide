import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "../components"
import "../components/Icons.js" as Icons
import "../services"

// Settings → Monitors. A draft of every screen (from hyprctl): drag them anywhere around
// each other (they snap edge to edge with alignment guides and close gaps), pick resolution,
// refresh rate, scale and rotation from each screen's real modes, and the main screen.
// Apply pushes it to Hyprland live and asks to keep it; without Keep it goes back
// to how it was after 15 seconds. Keep saves ~/.config/hypr/monitors.conf.
ColumnLayout {
    id: mo
    spacing: Theme.s(16)

    property var live: []        // what Hyprland runs now
    property var draft: []       // what the page shows
    property string sel: ""
    property string mainName: Theme.monitor
    property string pendingMain: ""
    property bool confirming: false
    property int countdown: 15
    Component.onDestruction: { if (confirming) undo(); IslandState.hideIdentify(); }
    onSelChanged: if (IslandState.identifyMonitors) IslandState.identifySelected = sel

    readonly property var selMon: draft.find(m => m.name === sel) || draft[0] || null
    readonly property bool changed: JSON.stringify(strip(draft)) !== JSON.stringify(strip(live)) || mainName !== Theme.monitor

    function strip(l) {
        return l.map(m => Object.assign({
            n: m.name, w: m.w, h: m.h, hz: m.hz, x: m.x, y: m.y, s: m.scale, t: m.transform,
            v: m.vrr, b: m.bitdepth, c: m.cm, sb: m.sdrbrightness, ss: m.sdrsaturation
        }, Addons.hasHdr ? Addons.hdr.stripExtras(m) : ({})));
    }

    // what monitors.conf says beyond the mode (Hyprland reports whether VRR is active
    // right now, not the setting, so the setting is read from the file)
    property var saved: ({})
    property var hdrMeta: ({})
    FileView {
        id: confFile
        path: Quickshell.env("HOME") + "/.config/hypr/monitors.conf"
        printErrors: false
        onLoaded: {
            const s = {};
            const txt = text();
            for (const line of txt.split("\n")) {
                const k = line.match(/^\s*monitor\s*=\s*([^,]+),[^,]+,[^,]+,[\d.]+(.*)$/);
                if (!k) continue;
                const extra = {};
                const parts = k[2].split(",").map(x => x.trim()).filter(x => x !== "");
                for (let i = 0; i + 1 < parts.length; i += 2) extra[parts[i]] = parts[i + 1];
                s[k[1].trim()] = extra;
            }
            mo.saved = s;
            mo.hdrMeta = Addons.hasHdr ? Addons.hdr.parseConf(txt) : ({});
            mo.reload();
        }
    }
    function clone(l) { return l.map(m => Object.assign({}, m)); }
    function hzText(r) { return Number(r).toFixed(2); }

    // ---------- reading ----------
    function reload() { reader.running = true; }
    Component.onCompleted: reload()
    Process {
        id: reader
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let raw;
                try { raw = JSON.parse(text); } catch (e) { return; }
                const l = raw.filter(m => !m.disabled).map(m => {
                    const modes = {};
                    for (const s of m.availableModes) {
                        const k = s.match(/^(\d+)x(\d+)@([\d.]+)Hz$/);
                        if (!k) continue;
                        const res = k[1] + "x" + k[2];
                        (modes[res] = modes[res] || []);
                        const hz = Number(k[3]).toFixed(2);
                        if (modes[res].indexOf(hz) < 0) modes[res].push(hz);
                    }
                    for (const r in modes) modes[r].sort((a, b) => b - a);
                    const sv = mo.saved[m.name] || {};
                    const extras = Addons.hasHdr ? Addons.hdr.decorateMonitor(m, sv, mo.hdrMeta) : ({});
                    return Object.assign({
                        name: m.name, model: m.model || "", desc: m.description || m.model || "",
                        w: m.width, h: m.height, hz: mo.hzText(m.refreshRate),
                        x: m.x, y: m.y, scale: m.scale, transform: m.transform,
                        vrr: sv.vrr !== undefined ? Number(sv.vrr) : 0,
                        bitdepth: sv.bitdepth !== undefined ? Number(sv.bitdepth) : (String(m.currentFormat).indexOf("2101010") >= 0 ? 10 : 8),
                        cm: sv.cm || m.colorManagementPreset || "srgb",
                        hdrCapable: !m.hardwareDetails || m.hardwareDetails.hdr !== false,
                        sdrbrightness: Number(m.sdrBrightness || 1), sdrsaturation: Number(m.sdrSaturation || 1),
                        modes: modes, idx: 0
                    }, extras);
                });
                const existingIdx = {};
                for (const prev of mo.live) if (prev.idx) existingIdx[prev.name] = prev.idx;
                l.sort((a, b) => (a.x - b.x) || (a.y - b.y) || a.name.localeCompare(b.name));
                const seen = {};
                const canReuse = l.length > 0 && l.every(m => {
                    const id = existingIdx[m.name];
                    if (!id || id < 1 || id > l.length || seen[id]) return false;
                    seen[id] = true;
                    return true;
                });
                for (let i = 0; i < l.length; i++) l[i].idx = canReuse ? existingIdx[l[i].name] : (i + 1);
                mo.live = l;
                if (!mo.confirming) mo.draft = mo.clone(l);
                if (!mo.sel && l.length) mo.sel = (l.find(m => m.name === Theme.monitor) || l[0]).name;
            }
        }
    }

    function identify() {
        const info = {};
        for (const m of mo.draft) {
            info[m.name] = {
                num: m.idx,
                name: m.name,
                model: m.model || "",
                res: m.w + " × " + m.h + " · " + Math.round(m.hz) + " Hz",
                main: m.name === mo.mainName
            };
        }
        IslandState.showIdentify(info, mo.sel);
    }

    function setField(name, patch) {
        const d = clone(draft);
        const m = d.find(x => x.name === name);
        Object.assign(m, patch);
        // the highest refresh rate when the resolution changes and the old one isn't offered
        if (patch.w !== undefined) {
            const rates = m.modes[m.w + "x" + m.h] || [];
            if (rates.indexOf(m.hz) < 0) m.hz = rates[0];
        }
        const overlaps = d.some(o => o.name !== name && overlapsRect(m.x, m.y, lw(m), lh(m), o.x, o.y, lw(o), lh(o)));
        draft = (overlaps || !isConnected(d)) ? arrange(d, name) : d;
    }

    // size on the desk (logical pixels: scale and rotation applied)
    function lw(m) { return Math.round((m.transform % 2 ? m.h : m.w) / m.scale); }
    function lh(m) { return Math.round((m.transform % 2 ? m.w : m.h) / m.scale); }

    function overlapsRect(ax, ay, aw, ah, bx, by, bw, bh) {
        return ax < bx + bw && ax + aw > bx && ay < by + bh && ay + ah > by;
    }
    function touchingRect(ax, ay, aw, ah, bx, by, bw, bh) {
        const horiz = (ay + ah === by || by + bh === ay) && Math.min(ax + aw, bx + bw) > Math.max(ax, bx);
        const vert = (ax + aw === bx || bx + bw === ax) && Math.min(ay + ah, by + bh) > Math.max(ay, by);
        return horiz || vert;
    }
    function touching(a, b) {
        return touchingRect(a.x, a.y, lw(a), lh(a), b.x, b.y, lw(b), lh(b));
    }
    function componentsOf(list) {
        const comps = [];
        const seen = new Set();
        for (let start = 0; start < list.length; start++) {
            if (seen.has(start)) continue;
            seen.add(start);
            const queue = [start];
            const comp = [];
            for (let qi = 0; qi < queue.length; qi++) {
                const i = queue[qi];
                comp.push(list[i]);
                for (let j = 0; j < list.length; j++) {
                    if (!seen.has(j) && touching(list[i], list[j])) {
                        seen.add(j);
                        queue.push(j);
                    }
                }
            }
            comps.push(comp);
        }
        return comps;
    }
    function isConnected(list) { return list.length <= 1 || componentsOf(list).length === 1; }

    function edgeTouchSpan(aPos, aLen, bPos, bLen) {
        return Math.min(aPos + aLen, bPos + bLen) - Math.max(aPos, bPos);
    }
    function snapGuide(raw, guides, isValid, magnet) {
        let best = null, bestDist = magnet + 1;
        for (const g of guides) {
            if (!isValid(g)) continue;
            const d = Math.abs(g - raw);
            if (d < bestDist) { bestDist = d; best = g; }
        }
        return best !== null ? best : raw;
    }

    function snapTo(m, others, tx, ty) {
        const mw = lw(m), mh = lh(m);
        if (!others.length) return { x: Math.round(tx), y: Math.round(ty) };
        const minOX = Math.min(...others.map(o => o.x));
        const maxOR = Math.max(...others.map(o => o.x + lw(o)));
        const minOY = Math.min(...others.map(o => o.y));
        const maxOB = Math.max(...others.map(o => o.y + lh(o)));
        const horizGuides = [Math.round((minOX + maxOR - mw) / 2)];
        const vertGuides = [Math.round((minOY + maxOB - mh) / 2)];
        for (const o of others) {
            const ow = lw(o), oh = lh(o);
            horizGuides.push(o.x, o.x + ow - mw, Math.round(o.x + (ow - mw) / 2), Math.round(o.x + ow - mw / 2));
            vertGuides.push(o.y, o.y + oh - mh, Math.round(o.y + (oh - mh) / 2), Math.round(o.y + oh - mh / 2));
        }

        const rawCands = [];
        function validHoriz(gx, cy) {
            return others.some(q => (cy + mh === q.y || q.y + lh(q) === cy)
                && edgeTouchSpan(gx, mw, q.x, lw(q)) >= Math.min(120, Math.round(Math.min(mw, lw(q)) * 0.25)));
        }
        function validVert(cx, gy) {
            return others.some(q => (cx + mw === q.x || q.x + lw(q) === cx)
                && edgeTouchSpan(gy, mh, q.y, lh(q)) >= Math.min(120, Math.round(Math.min(mh, lh(q)) * 0.25)));
        }
        function pushHorizEdge(rawX, cy) {
            const gx = snapGuide(rawX, horizGuides, g => validHoriz(g, cy), 180);
            if (!others.some(p => overlapsRect(gx, cy, mw, mh, p.x, p.y, lw(p), lh(p)))) {
                rawCands.push([gx, cy]);
                return;
            }
            rawCands.push([rawX, cy]);
            for (const p of others) {
                if (overlapsRect(gx, cy, mw, mh, p.x, p.y, lw(p), lh(p))) rawCands.push([p.x - mw, cy], [p.x + lw(p), cy]);
            }
        }
        function pushVertEdge(cx, rawY) {
            const gy = snapGuide(rawY, vertGuides, g => validVert(cx, g), 180);
            if (!others.some(p => overlapsRect(cx, gy, mw, mh, p.x, p.y, lw(p), lh(p)))) {
                rawCands.push([cx, gy]);
                return;
            }
            rawCands.push([cx, rawY]);
            for (const p of others) {
                if (overlapsRect(cx, gy, mw, mh, p.x, p.y, lw(p), lh(p))) rawCands.push([cx, p.y - mh], [cx, p.y + lh(p)]);
            }
        }

        for (const o of others) {
            const ow = lw(o), oh = lh(o);
            const minTouchH = Math.min(120, Math.round(Math.min(mw, ow) * 0.25));
            const minTouchV = Math.min(120, Math.round(Math.min(mh, oh) * 0.25));
            const loX = o.x - mw + minTouchH, hiX = o.x + ow - minTouchH;
            const loY = o.y - mh + minTouchV, hiY = o.y + oh - minTouchV;
            const rawX = Math.max(loX, Math.min(hiX, Math.round(tx)));
            const rawY = Math.max(loY, Math.min(hiY, Math.round(ty)));

            pushHorizEdge(rawX, o.y - mh);
            pushHorizEdge(rawX, o.y + oh);
            pushVertEdge(o.x - mw, rawY);
            pushVertEdge(o.x + ow, rawY);

            rawCands.push(
                [o.x + ow, o.y], [o.x - mw, o.y], [o.x, o.y + oh], [o.x, o.y - mh],
                [o.x + ow, o.y + (oh - mh) / 2], [o.x - mw, o.y + (oh - mh) / 2],
                [o.x + ow, o.y + oh - mh], [o.x - mw, o.y + oh - mh],
                [o.x + (ow - mw) / 2, o.y + oh], [o.x + (ow - mw) / 2, o.y - mh]
            );
        }
        rawCands.push(
            [Math.round((minOX + maxOR - mw) / 2), minOY - mh],
            [Math.round((minOX + maxOR - mw) / 2), maxOB],
            [minOX - mw, Math.round((minOY + maxOB - mh) / 2)],
            [maxOR, Math.round((minOY + maxOB - mh) / 2)]
        );

        let bestTouch = null, bestAny = null;
        for (const c of rawCands) {
            const rx = Math.round(c[0]), ry = Math.round(c[1]);
            if (others.some(p => overlapsRect(rx, ry, mw, mh, p.x, p.y, lw(p), lh(p)))) continue;
            const d = Math.hypot(rx - tx, ry - ty);
            const touches = others.some(p => touchingRect(rx, ry, mw, mh, p.x, p.y, lw(p), lh(p)));
            if (touches && (!bestTouch || d < bestTouch.d)) bestTouch = { x: rx, y: ry, d: d };
            if (!bestAny || d < bestAny.d) bestAny = { x: rx, y: ry, d: d };
        }
        const pick = bestTouch || bestAny;
        return pick ? { x: pick.x, y: pick.y } : { x: Math.round(tx), y: Math.round(ty) };
    }

    function compactComponents(others) {
        const origMinX = Math.min(...others.map(o => o.x));
        const origMaxR = Math.max(...others.map(o => o.x + lw(o)));
        const origMinY = Math.min(...others.map(o => o.y));
        const origMaxB = Math.max(...others.map(o => o.y + lh(o)));
        const origCx = (origMinX + origMaxR) / 2;
        const origCy = (origMinY + origMaxB) / 2;

        const comps = componentsOf(others);
        if (comps.length <= 1) return { list: others.map(o => Object.assign({}, o)), shiftX: 0, shiftY: 0 };

        comps.sort((a, b) => (b.length - a.length)
            || (Math.min(...a.map(x => x.y)) - Math.min(...b.map(x => x.y)))
            || (Math.min(...a.map(x => x.x)) - Math.min(...b.map(x => x.x))));
        const placed = comps[0].map(o => Object.assign({}, o));
        const rem = comps.slice(1).map(c => c.map(o => Object.assign({}, o)));
        while (rem.length > 0) {
            let bestStep = null;
            for (let ci = 0; ci < rem.length; ci++) {
                const comp = rem[ci];
                for (const u of comp) {
                    const target = snapTo(u, placed, u.x, u.y);
                    const dx = target.x - u.x, dy = target.y - u.y;
                    const overlaps = comp.some(v => placed.some(q => overlapsRect(v.x + dx, v.y + dy, lw(v), lh(v), q.x, q.y, lw(q), lh(q))));
                    const dist = Math.hypot(dx, dy);
                    if (!overlaps && (!bestStep || dist < bestStep.d)) bestStep = { ci: ci, dx: dx, dy: dy, d: dist };
                }
            }
            if (!bestStep) {
                const comp = rem[0];
                const cMinX = Math.min(...comp.map(v => v.x)), cMinY = Math.min(...comp.map(v => v.y));
                const cW = Math.max(...comp.map(v => v.x + lw(v))) - cMinX;
                const pMaxR = Math.max(...placed.map(q => q.x + lw(q)));
                bestStep = { ci: 0, dx: pMaxR - cMinX, dy: placed[0].y - cMinY, d: 0 };
                if (cW <= 0) bestStep = { ci: 0, dx: 0, dy: 0, d: 0 };
            }
            const chosen = rem.splice(bestStep.ci, 1)[0];
            for (const v of chosen) { v.x += bestStep.dx; v.y += bestStep.dy; placed.push(v); }
        }
        const newMinX = Math.min(...placed.map(o => o.x));
        const newMaxR = Math.max(...placed.map(o => o.x + lw(o)));
        const newMinY = Math.min(...placed.map(o => o.y));
        const newMaxB = Math.max(...placed.map(o => o.y + lh(o)));
        return {
            list: placed,
            shiftX: (newMinX + newMaxR) / 2 - origCx,
            shiftY: (newMinY + newMaxB) / 2 - origCy
        };
    }

    // snap the moved screen to a touching edge of the remaining screens (supporting full
    // 2D continuous edge sliding, magnetic alignment detents, and gap compaction when
    // pulling a middle screen splits a row), optionally shifting top-left to 0,0
    function arrangeLayout(d, moved, normalize) {
        const origOrder = d.map(x => x.name);
        const src = d.map(x => Object.assign({}, x));
        const m = src.find(x => x.name === moved);
        const others = src.filter(x => x.name !== moved);
        let result = src;
        if (m && others.length) {
            let cand = null;
            if (isConnected(others)) {
                const p1 = snapTo(m, others, m.x, m.y);
                const m1 = Object.assign({}, m, { x: p1.x, y: p1.y });
                const opt1 = others.map(o => Object.assign({}, o)).concat([m1]);
                if (isConnected(opt1)) cand = opt1;
            }
            if (!cand) {
                const comp = compactComponents(others);
                const p2 = snapTo(m, comp.list, m.x + comp.shiftX, m.y + comp.shiftY);
                const m2 = Object.assign({}, m, { x: p2.x, y: p2.y });
                cand = comp.list.concat([m2]);
            }
            result = cand;
        }
        if (normalize && result.length) {
            const minX = Math.min(...result.map(x => x.x));
            const minY = Math.min(...result.map(x => x.y));
            for (const x of result) { x.x -= minX; x.y -= minY; }
        }
        const byName = {};
        for (const item of result) byName[item.name] = item;
        return { list: origOrder.map(n => byName[n]) };
    }
    function arrange(d, moved) { return arrangeLayout(d, moved, true).list; }

    // ---------- applying ----------
    function luaFor(m) {
        return "hl.monitor({ output = " + JSON.stringify(String(m.name)) + ", mode = " + JSON.stringify(m.w + "x" + m.h + "@" + m.hz) +
               ", position = " + JSON.stringify(m.x + "x" + m.y) + ", scale = " + m.scale + ", transform = " + m.transform +
               ", vrr = " + m.vrr + ", bitdepth = " + m.bitdepth + ", cm = " + JSON.stringify(String(m.cm)) +
               ", sdrbrightness = " + m.sdrbrightness + ", sdrsaturation = " + m.sdrsaturation +
               (Addons.hasHdr ? Addons.hdr.luaExtras(m) : "") + " })";
    }
    function push(list) {
        if (!list.length) return;
        const code = list.map(luaFor).join("\n") + (Addons.hasHdr ? Addons.hdr.pushExtras(list) : "");
        Quickshell.execDetached(["hyprctl", "eval", code]);
    }
    property var before: []
    function apply() {
        before = clone(live);
        push(draft);
        confirming = true;
        countdown = 15;
        tick.restart();
        settle.restart();
    }
    function keep() {
        confirming = false;
        tick.stop();
        pendingMain = mainName;
        const saveScript = Addons.hasHdr ? Addons.hdr.saveScript : (Quickshell.shellDir + "/scripts/monitors-save.py");
        saver.command = ["python3", "-I", saveScript,
            JSON.stringify(draft.map(m => Object.assign({
                name: m.name, mode: m.w + "x" + m.h + "@" + m.hz, x: m.x, y: m.y, scale: m.scale, transform: m.transform,
                vrr: m.vrr, bitdepth: m.bitdepth, cm: m.cm, sdrbrightness: m.sdrbrightness, sdrsaturation: m.sdrsaturation
            }, Addons.hasHdr ? Addons.hdr.saveEntry(m) : ({}))))];
        saver.running = true;
    }
    function undo() {
        confirming = false;
        tick.stop();
        push(before);
        mainName = Theme.monitor;
        draft = clone(before);
        settle.restart();
    }
    Timer {
        id: tick
        interval: 1000
        repeat: true
        onTriggered: { mo.countdown -= 1; if (mo.countdown <= 0) mo.undo(); }
    }
    // read back what Hyprland actually did (it may round the scale)
    Timer { id: settle; interval: 1500; onTriggered: mo.reload() }
    Process {
        id: saver
        onExited: {
            confFile.reload();
            const next = mo.pendingMain;
            mo.pendingMain = "";
            if (next && /^[A-Za-z0-9._-]+$/.test(next)) {
                Quickshell.execDetached(["sh", "-c", "command -v xrandr >/dev/null 2>&1 && xrandr --output \"$1\" --primary || true", "xrandr", next]);
            }
            // last: moving the bar to another screen rebuilds this window
            if (next && next !== Theme.monitor) Theme.set("monitor", next);
        }
    }

    // ---------- layout ----------
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.s(12)
        Heading {
            Layout.fillWidth: true
            text: "Monitors"
            sub: "Drag screens anywhere around each other — side by side, stacked, or centered on top. Where they touch is where your mouse crosses over."
        }
        HoverButton {
            implicitWidth: idRow.implicitWidth + Theme.s(24)
            implicitHeight: Theme.s(36)
            radius: Theme.s(10)
            hoverFill: false
            color: IslandState.identifyMonitors ? Theme.accentSoft : hovered ? Theme.white(0.14) : Theme.white(0.08)
            border.width: 1
            border.color: IslandState.identifyMonitors ? Theme.accentLine : Theme.white(0.1)
            onClicked: mo.identify()
            Row {
                id: idRow
                anchors.centerIn: parent
                spacing: Theme.s(7)
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    path: Icons.shotScreen
                    size: Theme.s(14)
                    color: IslandState.identifyMonitors ? Theme.accent : Theme.text2
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Identify"
                    color: IslandState.identifyMonitors ? Theme.accent : Theme.text
                    font.family: Theme.sans
                    font.pixelSize: Theme.s(12)
                    font.weight: Font.Medium
                }
            }
        }
    }

    Rectangle {
        id: desk
        Layout.fillWidth: true
        implicitHeight: Theme.s(340)
        radius: Theme.s(18)
        color: Qt.rgba(0, 0, 0, 0.3)
        border.width: 1; border.color: Theme.white(0.07)
        clip: true
        // dotted grid
        Canvas {
            anchors.fill: parent
            onPaint: {
                const c = getContext("2d");
                c.fillStyle = "rgba(255,255,255,0.07)";
                for (let x = 10; x < width; x += 20) for (let y = 10; y < height; y += 20) c.fillRect(x, y, 1, 1);
            }
        }
        // fit every screen with drag room above/below rows and left/right of columns
        readonly property real minX: mo.draft.length ? Math.min(...mo.draft.map(m => m.x)) : 0
        readonly property real minY: mo.draft.length ? Math.min(...mo.draft.map(m => m.y)) : 0
        readonly property real spanW: mo.draft.length ? Math.max(...mo.draft.map(m => m.x + mo.lw(m))) - minX : 1
        readonly property real spanH: mo.draft.length ? Math.max(...mo.draft.map(m => m.y + mo.lh(m))) - minY : 1
        readonly property real maxW: mo.draft.length ? Math.max(...mo.draft.map(m => mo.lw(m))) : 1
        readonly property real maxH: mo.draft.length ? Math.max(...mo.draft.map(m => mo.lh(m))) : 1
        readonly property real fitW: mo.draft.length > 1 && spanW < maxW * 1.5 ? spanW + maxW * 1.8 : spanW
        readonly property real fitH: mo.draft.length > 1 && spanH < maxH * 1.5 ? spanH + maxH * 2.0 : spanH
        readonly property real k: Math.max(0.01, Math.min((width - Theme.s(64)) / Math.max(1, fitW), (height - Theme.s(36)) / Math.max(1, fitH)))
        readonly property real ox: (width - spanW * k) / 2
        readonly property real oy: (height - spanH * k) / 2
        property var dragPreview: null
        function updatePreview(item) {
            const nx = Math.round((item.x - ox) / k + minX);
            const ny = Math.round((item.y - oy) / k + minY);
            const d = mo.clone(mo.draft);
            const m = d.find(v => v.name === item.modelData.name);
            if (!m) return;
            m.x = nx; m.y = ny;
            const res = mo.arrangeLayout(d, m.name, false);
            dragPreview = { moved: m.name, list: res.list };
        }

        // live snap preview while dragging
        Repeater {
            model: desk.dragPreview ? desk.dragPreview.list : []
            delegate: Rectangle {
                required property var modelData
                readonly property bool isMoved: desk.dragPreview && modelData.name === desk.dragPreview.moved
                readonly property var orig: mo.draft.find(m => m.name === modelData.name)
                readonly property bool neighborMoved: !isMoved && orig && (orig.x !== modelData.x || orig.y !== modelData.y)
                visible: isMoved || neighborMoved
                z: 0
                x: desk.ox + (modelData.x - desk.minX) * desk.k
                y: desk.oy + (modelData.y - desk.minY) * desk.k
                width: mo.lw(modelData) * desk.k
                height: mo.lh(modelData) * desk.k
                radius: Theme.s(10)
                color: isMoved ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14) : Theme.white(0.05)
                border.width: isMoved ? 2 : 1
                border.color: isMoved ? Theme.accent : Theme.white(0.32)
            }
        }

        Repeater {
            model: mo.draft
            delegate: Rectangle {
                id: scr
                required property var modelData
                readonly property bool picked: mo.sel === modelData.name
                property bool dragging: false
                z: dragging ? 10 : (picked ? 2 : 1)
                Binding { target: scr; property: "x"; when: !scr.dragging; value: desk.ox + (scr.modelData.x - desk.minX) * desk.k; restoreMode: Binding.RestoreNone }
                Binding { target: scr; property: "y"; when: !scr.dragging; value: desk.oy + (scr.modelData.y - desk.minY) * desk.k; restoreMode: Binding.RestoreNone }
                onXChanged: if (dragging) desk.updatePreview(scr)
                onYChanged: if (dragging) desk.updatePreview(scr)
                width: mo.lw(modelData) * desk.k
                height: mo.lh(modelData) * desk.k
                radius: Theme.s(10)
                color: picked ? Theme.white(0.14) : Theme.white(0.08)
                border.width: picked ? 2 : 1
                border.color: picked ? Theme.accent : Theme.white(0.22)
                Behavior on x { enabled: !scr.dragging && !Theme.reduceMotion; NumberAnimation { duration: Theme.durHover; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard } }
                Behavior on y { enabled: !scr.dragging && !Theme.reduceMotion; NumberAnimation { duration: Theme.durHover; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard } }
                Rectangle {
                    x: Theme.s(8); y: Theme.s(8)
                    width: Theme.s(20); height: Theme.s(20); radius: Theme.s(6)
                    color: scr.picked ? Theme.accent : Theme.white(0.14)
                    Text {
                        anchors.centerIn: parent
                        text: String(scr.modelData.idx || "")
                        color: scr.picked ? Theme.ink : Theme.text
                        font.family: Theme.mono
                        font.pixelSize: Theme.s(11)
                        font.weight: Font.Bold
                    }
                }
                Column {
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - Theme.s(12))
                    spacing: Theme.s(3)
                    Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; text: scr.modelData.name; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(13); font.weight: Font.DemiBold }
                    Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; text: scr.modelData.w + " × " + scr.modelData.h + " · " + Math.round(scr.modelData.hz) + " Hz"; color: Theme.text2; font.family: Theme.mono; font.pointSize: Theme.sf(7.875) }
                    Text { visible: scr.modelData.name === mo.mainName; width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; text: "Main"; color: Theme.accent; font.family: Theme.sans; font.pointSize: Theme.sf(7.875); font.weight: Font.DemiBold }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !mo.confirming
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property real dragStartX: 0
                    property real dragStartY: 0
                    drag.target: scr
                    drag.threshold: Theme.s(10)
                    drag.minimumX: -scr.width * 0.4
                    drag.maximumX: desk.width - scr.width * 0.6
                    drag.minimumY: -scr.height * 0.5
                    drag.maximumY: desk.height - scr.height * 0.5
                    onPressed: mo.sel = scr.modelData.name
                    drag.onActiveChanged: {
                        if (drag.active) {
                            dragStartX = scr.x;
                            dragStartY = scr.y;
                            scr.dragging = true;
                            desk.updatePreview(scr);
                            return;
                        }
                        const movedPx = Math.hypot(scr.x - dragStartX, scr.y - dragStartY);
                        // dropped: back to desk pixels, clear preview, then snap if moved deliberately
                        const nx = Math.round((scr.x - desk.ox) / desk.k + desk.minX);
                        const ny = Math.round((scr.y - desk.oy) / desk.k + desk.minY);
                        scr.dragging = false;
                        desk.dragPreview = null;
                        if (movedPx < Theme.s(8)) return;
                        const d = mo.clone(mo.draft);
                        const m = d.find(v => v.name === scr.modelData.name);
                        m.x = nx; m.y = ny;
                        mo.draft = mo.arrange(d, m.name);
                    }
                }
            }
        }
    }

    // ---------- the selected screen ----------
    SCard {
        visible: mo.selMon !== null
        SRow {
            label: mo.selMon ? mo.selMon.name : ""
            sub: mo.selMon ? mo.selMon.desc : ""
            Text { text: mo.selMon ? mo.lw(mo.selMon) + " × " + mo.lh(mo.selMon) + " · at " + mo.selMon.x + ", " + mo.selMon.y : ""; color: Theme.muted; font.family: Theme.sans; font.pixelSize: Theme.s(12) }
        }
        SRow {
            label: "Resolution"
            SDropdown {
                interactive: !mo.confirming
                options: mo.selMon ? Object.keys(mo.selMon.modes).sort((a, b) => b.split("x")[0] * b.split("x")[1] - a.split("x")[0] * a.split("x")[1])
                    .map((r, i) => ({ label: r.replace("x", " × "), value: r, note: i === 0 ? "native" : "" })) : []
                value: mo.selMon ? mo.selMon.w + "x" + mo.selMon.h : ""
                onPicked: v => mo.setField(mo.selMon.name, { w: Number(v.split("x")[0]), h: Number(v.split("x")[1]) })
            }
        }
        SRow {
            label: "Refresh rate"
            SDropdown {
                interactive: !mo.confirming
                options: mo.selMon ? (mo.selMon.modes[mo.selMon.w + "x" + mo.selMon.h] || []).map((r, i) => ({ label: (Number(r) % 1 ? Number(r).toFixed(2) : Math.round(r)) + " Hz", value: r, note: i === 0 ? "highest" : "" })) : []
                value: mo.selMon ? mo.selMon.hz : ""
                onPicked: v => mo.setField(mo.selMon.name, { hz: v })
            }
        }
        ChipRow {
            label: "Scale"
            options: [1, 1.25, 1.5, 1.75, 2].map(s => ({ label: s + "×", value: s }))
            value: mo.selMon ? mo.selMon.scale : 1
            onPicked: v => mo.setField(mo.selMon.name, { scale: v })
        }
        ChipRow {
            label: "Rotation"
            options: [{ label: "Normal", value: 0 }, { label: "90°", value: 1 }, { label: "180°", value: 2 }, { label: "270°", value: 3 }]
            value: mo.selMon ? mo.selMon.transform : 0
            onPicked: v => mo.setField(mo.selMon.name, { transform: v })
        }
        SRow {
            last: true
            label: "Main screen (bar and island live here)"
            SToggle { interactive: !mo.confirming; on: mo.selMon !== null && mo.selMon.name === mo.mainName; onToggled: if (!on) mo.mainName = mo.selMon.name }
        }
    }

    // ---------- display options (same Apply / Keep) ----------
    Loader {
        visible: Addons.hasHdr && mo.selMon !== null
        active: Addons.hasHdr
        Layout.fillWidth: true
        source: active ? Qt.resolvedUrl("MonitorsHdrCard.qml") : ""
        onLoaded: if (item) item.mo = mo
    }
    SCard {
        visible: !Addons.hasHdr && mo.selMon !== null
        title: "Display"
        SRow {
            label: "Variable refresh rate (VRR)"
            sub: "Fullscreen only turns it on for games and video in fullscreen"
            SSegment {
                options: [{ label: "Off", value: 0 }, { label: "On", value: 1 }, { label: "Fullscreen only", value: 2 }]
                value: mo.selMon ? mo.selMon.vrr : 0
                onPicked: v => { if (!mo.confirming) mo.setField(mo.selMon.name, { vrr: v }); }
            }
        }
        SRow {
            label: "10-bit output"
            sub: "Smoother gradients when the screen and cable support it"
            SToggle { interactive: !mo.confirming; on: mo.selMon !== null && mo.selMon.bitdepth === 10; onToggled: mo.setField(mo.selMon.name, { bitdepth: on ? 8 : 10 }) }
        }
        SRow {
            label: "Wide color gamut"
            sub: "Use the screen's full color range instead of sRGB"
            SToggle { interactive: !mo.confirming; on: mo.selMon !== null && mo.selMon.cm === "wide"; onToggled: mo.setField(mo.selMon.name, { cm: on ? "srgb" : "wide" }) }
        }
        SRow {
            label: "SDR brightness"
            sub: "For normal content while HDR is on"
            Row {
                spacing: Theme.s(12)
                Text { anchors.verticalCenter: parent.verticalCenter; width: Theme.s(36); horizontalAlignment: Text.AlignRight; text: sdrB.shown.toFixed(2); color: Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(12) }
                SSlider { id: sdrB; from: 0.5; to: 2; step: 0.05; value: mo.selMon ? mo.selMon.sdrbrightness : 1; onReleased: v => { if (!mo.confirming) mo.setField(mo.selMon.name, { sdrbrightness: Math.round(v * 100) / 100 }); } }
            }
        }
        SRow {
            last: true
            label: "SDR saturation"
            sub: "For normal content while HDR is on"
            Row {
                spacing: Theme.s(12)
                Text { anchors.verticalCenter: parent.verticalCenter; width: Theme.s(36); horizontalAlignment: Text.AlignRight; text: sdrS.shown.toFixed(2); color: Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(12) }
                SSlider { id: sdrS; from: 0.5; to: 1.5; step: 0.05; value: mo.selMon ? mo.selMon.sdrsaturation : 1; onReleased: v => { if (!mo.confirming) mo.setField(mo.selMon.name, { sdrsaturation: Math.round(v * 100) / 100 }); } }
            }
        }
    }

    // ---------- apply / keep ----------
    // pinned to the bottom of the Settings window (Settings.qml hosts `footer`), so
    // "Keep these settings?" is always in view
    property Item footer: footerRow
    RowLayout {
        id: footerRow
        visible: false
        spacing: Theme.s(8)
        Text {
            Layout.fillWidth: true
            visible: mo.confirming
            text: "Keep these settings? Going back in " + mo.countdown + " s"
            color: Theme.warning; font.family: Theme.sans; font.pixelSize: Theme.s(13); font.weight: Font.Medium
        }
        Item { Layout.fillWidth: true; visible: !mo.confirming }
        Btn {
            label: mo.confirming ? "Go back" : "Revert"
            enabled: mo.confirming || mo.changed
            onClicked: { if (mo.confirming) mo.undo(); else { mo.draft = mo.clone(mo.live); mo.mainName = Theme.monitor; } }
        }
        Btn {
            label: mo.confirming ? "Keep" : "Apply"
            primary: true
            enabled: mo.confirming || mo.changed
            onClicked: mo.confirming ? mo.keep() : mo.apply()
        }
    }

    // a labelled row of chips (resolutions, rates, scales): wraps when there are many
    component ChipRow: Item {
        id: cr
        property string label
        property var options: []
        property var value
        signal picked(var value)
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.s(28), flow.implicitHeight) + Theme.s(24)
        Text { x: Theme.s(16); y: Theme.s(12) + Theme.s(6); text: cr.label; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(13) }
        Flow {
            id: flow
            x: Theme.s(180); y: Theme.s(12)
            width: cr.width - Theme.s(180) - Theme.s(16)
            spacing: Theme.s(6)
            Repeater {
                model: cr.options
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    readonly property bool on: String(cr.value) === String(modelData.value)
                    width: ct.implicitWidth + Theme.s(22); height: Theme.s(28); radius: Theme.s(8)
                    color: on ? Theme.accent : chipMa.containsMouse ? Theme.white(0.12) : Theme.white(0.07)
                    Text { id: ct; anchors.centerIn: parent; text: chip.modelData.label; color: chip.on ? Theme.ink : Theme.text2; font.family: Theme.mono; font.pixelSize: Theme.s(12); font.weight: chip.on ? Font.DemiBold : Font.Normal }
                    MouseArea { id: chipMa; anchors.fill: parent; hoverEnabled: true; enabled: !mo.confirming; cursorShape: Qt.PointingHandCursor; onClicked: cr.picked(chip.modelData.value) }
                }
            }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.white(0.06) }
    }
    component Btn: HoverButton {
        property string label
        property bool primary: false
        implicitWidth: bt.implicitWidth + Theme.s(34); implicitHeight: Theme.s(38); radius: Theme.s(11)
        hoverFill: false
        opacity: enabled ? 1 : 0.4
        color: primary ? (hovered ? Qt.lighter(Theme.accent, 1.12) : Theme.accent) : Theme.white(hovered ? 0.12 : 0.08)
        Text { id: bt; anchors.centerIn: parent; text: parent.label; color: parent.primary ? Theme.ink : Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(13); font.weight: parent.primary ? Font.DemiBold : Font.Normal }
    }
}
