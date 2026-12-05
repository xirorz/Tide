pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import ".."

// Sound: the outputs and inputs (the control center picks the default of each) and
// their volumes. "speakersSink" / "headphonesSink" in theme.json (parts of names) are
// what the volume pop-up's quick switch flips between.
Singleton {
    id: root
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream && n.audio)
    function sinkFor(part) { return part ? sinks.find(n => (n.description || n.name).indexOf(part) >= 0) || null : null; }
    // both named outputs exist here: the control center shows them as two buttons
    readonly property bool quickPair: speakers !== null && headphones !== null
    readonly property var speakers: sinkFor(Theme.speakersSink)
    readonly property var headphones: sinkFor(Theme.headphonesSink)
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property real volume: sink && sink.audio ? sink.audio.volume : 0
    readonly property bool muted: sink && sink.audio ? sink.audio.muted : false
    readonly property bool headphonesActive: sink !== null && sink === headphones

    function setVolume(v) { if (sink && sink.audio) sink.audio.volume = Math.max(0, Math.min(1, v)); }
    // wpctl, not preferredDefaultAudioSink: Quickshell skips a request for the device it last
    // asked for, even after something else moved the default away. Then every stream going
    // that way loses its pinned device (a move in pavucontrol, a remembered app) so it follows.
    function use(node) {
        if (!node) return;
        let cmd = "wpctl set-default " + node.id;
        Pipewire.nodes.values.filter(n => n.isStream && n.audio && n.isSink === node.isSink)
            .forEach(n => cmd += "; pw-metadata -d " + n.id + " target.object; pw-metadata -d " + n.id + " target.node");
        Quickshell.execDetached(["sh", "-c", "(" + cmd + ") >/dev/null 2>&1"]);
    }
    // headphones <-> speakers
    function toggleOutput() { use(headphonesActive ? speakers : headphones); }

    // every output and input (the control center lists them), and the input's volume
    readonly property var sources: Pipewire.nodes.values.filter(n => !n.isSink && !n.isStream && n.audio)
    readonly property var source: Pipewire.defaultAudioSource
    readonly property real inVolume: source && source.audio ? source.audio.volume : 0
    readonly property bool inMuted: source && source.audio ? source.audio.muted : false
    function setInVolume(v) { if (source && source.audio) source.audio.volume = Math.max(0, Math.min(1, v)); }
    function useSource(node) { use(node); }
    function label(n) { return n ? (n.description || n.nickname || n.name) : "None"; }

    PwObjectTracker { objects: [root.sink, root.source].filter(n => n) }
}
