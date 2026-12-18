import QtQuick
import ".."

// Width, height and corner radius move together. Use the same spring as
// PanelReveal in pixel units and preserve velocity when the target changes.
FrameAnimation {
    required property vector3d goal
    property bool animate: true
    property vector3d pose
    property vector3d velocity
    property bool ready: false
    property bool growing: true
    readonly property vector3d current: ready ? pose : goal

    function settle() {
        stop();
        velocity = Qt.vector3d(0, 0, 0);
        pose = goal;
    }
    Component.onCompleted: { settle(); ready = true; }
    onGoalChanged: {
        if (!ready) return;
        if (!animate || Theme.reduceMotion || pose.x <= 0 || pose.y <= 0) {
            settle();
            return;
        }
        growing = goal.x * goal.y >= pose.x * pose.y;
        if (!running) start();
    }
    onTriggered: {
        const dt = Theme.panelStep(frameTime, growing);
        const rate = 39;
        const decay = Math.exp(-rate * dt);
        const delta = pose.minus(goal);
        const drift = velocity.plus(delta.times(rate)).times(dt);
        const offset = delta.plus(drift).times(decay);
        if (!animate || Theme.reduceMotion || (offset.length() < 0.1 && drift.length() < 0.1)) {
            settle();
            return;
        }
        velocity = velocity.minus(drift.times(rate)).times(decay);
        pose = goal.plus(offset);
    }
}
