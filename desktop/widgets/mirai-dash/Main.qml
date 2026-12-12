// MIRAI — telemetry console front-end ("Wired / NERV").
//
// Mirrors the status bar: the same readouts, in a native window. The data
// comes from the Telemetry context property (see src/telemetry.cpp), which
// itself runs the shared status.sh. Typography is monospaced, the palette is
// the project palette (deep black, NERV orange, Wired cyan).
import QtQuick

Window {
    id: window
    width: 760
    height: 560
    minimumWidth: 620
    minimumHeight: 480
    visible: true
    color: theme.bg
    title: qsTr("MIRAI — console de télémétrie")

    // --- Palette / typography ----------------------------------------------
    QtObject {
        id: theme
        readonly property color bg: "#06070A"
        readonly property color panel: "#0C1016"
        readonly property color line: "#141821"
        readonly property color fg: "#E6E9EE"
        readonly property color dim: "#4B5563"
        readonly property color orange: "#FF6A00"
        readonly property color amber: "#FF9E00"
        readonly property color cyan: "#22D3EE"
        readonly property color alert: "#E2231A"
        readonly property string mono: "JetBrains Mono"
    }

    // Maps a status.sh "class" onto a palette colour.
    function stateColor(state) {
        switch (state) {
        case "ime-on":
        case "eq":
        case "wired":
        case "scan":
            return theme.cyan;
        case "net-down":
        case "ime-na":
        case "warn":
        case "alert":
            return theme.alert;
        case "ime-off":
            return theme.dim;
        default:
            return theme.fg;
        }
    }

    // --- Data ---------------------------------------------------------------
    // Telemetry.readouts is a list of {id, label, value, tooltip, state}. The
    // input method gets its own panel, so it is split out of the plain rows.
    readonly property var panels: Telemetry.readouts.filter(function (r) {
        return r.id !== "ime";
    })
    readonly property var ime: Telemetry.readouts.filter(function (r) {
        return r.id === "ime";
    })[0]
    readonly property bool imeActive: ime !== undefined && ime.state === "ime-on"

    // Line shown at the bottom: the hovered item's tooltip, or an idle caption.
    property string statusText: ""

    // --- Frame --------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: theme.bg

        // Header -------------------------------------------------------------
        Rectangle {
            id: header
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 76
            color: theme.panel

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 2
                color: theme.orange
            }

            Column {
                anchors.left: parent.left
                anchors.leftMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Text {
                    text: "M I R A I   O S"
                    color: theme.orange
                    font.family: theme.mono
                    font.pixelSize: 22
                    font.bold: true
                    font.letterSpacing: 2
                }
                Text {
                    text: "console de télémétrie · phase 4"
                    color: theme.dim
                    font.family: theme.mono
                    font.pixelSize: 12
                    font.letterSpacing: 1
                }
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                text: "wired link established"
                color: theme.cyan
                font.family: theme.mono
                font.pixelSize: 12
                font.letterSpacing: 1
            }
        }

        // Readout rows -------------------------------------------------------
        Column {
            id: rows
            anchors.top: header.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 16
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            spacing: 0

            Repeater {
                model: window.panels

                delegate: Rectangle {
                    required property var modelData

                    width: rows.width
                    height: 52
                    color: hover.hovered ? theme.panel : "transparent"

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: theme.dim
                        font.family: theme.mono
                        font.pixelSize: 12
                        font.letterSpacing: 2
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.value
                        color: window.stateColor(modelData.state)
                        font.family: theme.mono
                        font.pixelSize: 18
                        font.bold: true
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: theme.line
                    }

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: window.statusText = modelData.tooltip
                        onExited: window.statusText = ""
                    }
                }
            }
        }

        // Input-method panel -------------------------------------------------
        Rectangle {
            id: imePanel
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: footer.top
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.bottomMargin: 12
            height: 96
            color: theme.panel
            border.width: 1
            border.color: window.imeActive ? theme.cyan : theme.line

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 3
                color: window.imeActive ? theme.cyan : theme.dim
            }

            Text {
                id: imeGlyph
                anchors.left: parent.left
                anchors.leftMargin: 26
                anchors.verticalCenter: parent.verticalCenter
                text: window.ime !== undefined ? window.ime.value : "--"
                color: window.ime !== undefined ? window.stateColor(window.ime.state) : theme.dim
                font.family: theme.mono
                font.pixelSize: 44
                font.bold: true
            }

            Column {
                anchors.left: imeGlyph.right
                anchors.leftMargin: 28
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    text: "MÉTHODE DE SAISIE"
                    color: theme.dim
                    font.family: theme.mono
                    font.pixelSize: 12
                    font.letterSpacing: 2
                }
                Text {
                    text: window.imeActive
                          ? "moteur actif — clic : désactiver · clic droit : moteur suivant"
                          : "saisie directe (latin) — clic : activer · clic droit : moteur suivant"
                    color: theme.fg
                    font.family: theme.mono
                    font.pixelSize: 13
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: function (mouse) {
                    if (mouse.button === Qt.RightButton)
                        Telemetry.cycleIme();
                    else
                        Telemetry.toggleIme();
                }
                onEntered: window.statusText = window.ime !== undefined ? window.ime.tooltip : ""
                onExited: window.statusText = ""
            }
        }

        // Footer: hovered tooltip --------------------------------------------
        Rectangle {
            id: footer
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 34
            color: theme.panel

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: theme.line
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 24
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: window.statusText !== "" ? window.statusText : "survolez un relevé pour afficher son détail"
                color: window.statusText !== "" ? theme.fg : theme.dim
                font.family: theme.mono
                font.pixelSize: 12
            }
        }
    }
}
