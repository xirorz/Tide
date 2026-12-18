import QtQuick
import ".."

// Give small bar text its own contrast without darkening the glass behind it.
Text {
    style: Theme.surface === "glass" ? Text.Outline : Text.Normal
    styleColor: Qt.rgba(0, 0, 0, 0.65)
}
