import QtQuick
import ".."

// What one of the island's pills shows (the clock, recording, a timed mode): dissolves
// crisply as the shape starts moving, and settles back in once the pill reaches rest size.
Item {
    id: f
    property Item target: parent
    property bool on: false
    visible: false
    property bool ready: false
    property bool resuming: false
    Component.onCompleted: {
        target.opacity = on ? 1 : 0;
        target.scale = 1;
        ready = true;
    }
    onOnChanged: {
        if (!ready) return;
        fadeIn.stop(); fadeOut.stop();
        if (on) {
            resuming = target.opacity > 0;
            if (!resuming) target.scale = Theme.reduceMotion ? 1 : 0.96;
            fadeIn.start();
        } else fadeOut.start();
    }
    SequentialAnimation {
        id: fadeIn
        PauseAnimation { duration: Theme.reduceMotion || f.resuming ? 0 : Theme.delayPillReveal }
        ParallelAnimation {
            NumberAnimation { target: f.target; property: "opacity"; to: 1; duration: Theme.reduceMotion ? 120 : Theme.durPillReveal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard }
            NumberAnimation { target: f.target; property: "scale"; to: 1; duration: Theme.reduceMotion ? 0 : Theme.durPillReveal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard }
        }
    }
    ParallelAnimation {
        id: fadeOut
        NumberAnimation { target: f.target; property: "opacity"; to: 0; duration: Theme.reduceMotion ? 0 : Theme.durIslandHide; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard }
        NumberAnimation { target: f.target; property: "scale"; to: Theme.reduceMotion ? 1 : 1.04; duration: Theme.reduceMotion ? 0 : Theme.durIslandHide; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard }
    }
}
