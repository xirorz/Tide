import QtQuick
import ".."

// Drive opacity, scale and translation from one reversible, frame-timed spring.
FrameAnimation {
    required property bool open
    // Normalized time gives roughly 300 ms in and 150 ms out at 1×.
    readonly property real panelScale: Theme.reduceMotion ? 1 : 1 - 0.025 * (1 - position)
    readonly property real offsetY: Theme.reduceMotion ? 0 : -Theme.s(10) * (1 - position)

    // A replaced page has new content even when its host stayed open.
    function replay() {
        position = 0;
        velocity = 0;
        if (open && !running) start();
    }
    onOpenChanged: if (!running) start()
    property real position: 0
    property real velocity: 0
    onTriggered: {
        const goal = open ? 1 : 0;
        const dt = Math.min(frameTime, 0.032);
        const delta = position - goal;
        if (Theme.reduceMotion) {
            // Fade only, even when the animation speed setting is Off.
            velocity = 0;
            position += Math.sign(-delta) * Math.min(Math.abs(delta), dt / 0.15);
            if (position === goal) stop();
            return;
        }

        // Same frame-time spring as the island, tuned for a shorter trip.
        const step = Theme.panelStep(dt, open);
        const rate = 32;
        const decay = Math.exp(-rate * step);
        const drift = (velocity + rate * delta) * step;
        velocity = (velocity - rate * drift) * decay;
        position = goal + (delta + drift) * decay;
        if (Math.abs(position - goal) < 0.001 && Math.abs(velocity) < 0.04) {
            position = goal;
            velocity = 0;
            stop();
        }
    }
}
