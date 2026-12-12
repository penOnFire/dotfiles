// TouchIdPane — native macOS "Touch ID & Password" pane for MacShell System Settings.
import QtQuick
import Quickshell
import Quickshell.Io
import "I18n.js" as I18n
import "Fonts.js" as Fonts

Column {
    id: pane
    required property var t
    property var wizard: null
    spacing: 12

    readonly property string scriptPath: decodeURIComponent(String(Qt.resolvedUrl("fprint-manage.py")).replace(/^file:\/\//, ""))
    readonly property color rose: "#FF2D55"
    readonly property color green: "#30D158"

    property bool loading: true
    property bool sensorOk: false
    property string deviceName: "Fingerprint Sensor"
    property string scanType: "press"
    property int stages: 10
    property var fingers: []
    property string errorText: ""
    property bool confirmRemoveAll: false

    function fingerLabel(fid) {
        if (wizard && wizard.fingerLabel) return wizard.fingerLabel(fid);
        return fid;
    }

    function refresh() {
        confirmRemoveAll = false;
        loading = true;
        if (!statusProc.running) {
            statusProc.command = ["python3", scriptPath, "status"];
            statusProc.running = true;
        }
    }

    Component.onCompleted: refresh()

    Connections {
        target: pane.wizard
        function onChanged() { pane.refresh(); }
    }

    Process {
        id: statusProc
        stdout: StdioCollector {
            onStreamFinished: {
                pane.loading = false;
                try {
                    var res = JSON.parse(text.trim());
                    if (res.ok) {
                        pane.sensorOk = true;
                        pane.deviceName = res.device || "Fingerprint Sensor";
                        pane.scanType = res.scanType || "press";
                        pane.stages = res.stages || 10;
                        pane.fingers = res.fingers || [];
                        pane.errorText = "";
                    } else {
                        pane.sensorOk = false;
                        pane.fingers = [];
                        pane.errorText = res.message || res.error || I18n.tr("Fingerprint sensor unavailable.");
                    }
                } catch (e) {
                    pane.sensorOk = false;
                    pane.errorText = I18n.tr("Could not query fprintd service.");
                }
            }
        }
    }

    // ── Sensor Hero Card ──
    Rectangle {
        width: parent.width
        height: Math.max(76, heroCol.implicitHeight + 28)
        radius: 10
        color: pane.t.card
        border.width: 1
        border.color: pane.t.cardBorder

        Rectangle {
            id: heroIcon
            anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            width: 42; height: 42; radius: 11
            gradient: Gradient {
                GradientStop { position: 0.0; color: pane.sensorOk ? "#FF375F" : "#8E8E93" }
                GradientStop { position: 1.0; color: pane.sensorOk ? "#D70015" : "#636366" }
            }
            WGlyph { anchors.centerIn: parent; width: 24; height: 24; kind: "touchid"; color: "white" }
        }

        Column {
            id: heroCol
            anchors {
                left: heroIcon.right; leftMargin: 12
                right: statusPill.left; rightMargin: 10
                verticalCenter: parent.verticalCenter
            }
            spacing: 2
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: pane.deviceName
                color: pane.t.text
                font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
                font.weight: Font.DemiBold; font.pixelSize: 14
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: pane.loading ? I18n.tr("Checking hardware…")
                      : (pane.sensorOk
                         ? I18n.tr("Press sensor") + " · " + pane.stages + " " + I18n.tr("stages")
                         : pane.errorText)
                color: pane.t.text2
                font.family: pane.t.fam; font.pixelSize: 11
            }
        }

        Rectangle {
            id: statusPill
            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            width: pillTxt.implicitWidth + 16
            height: 22; radius: 11
            color: !pane.sensorOk
                   ? Qt.rgba(1, 0.27, 0.23, 0.16)
                   : (pane.fingers.length > 0 ? Qt.rgba(0.19, 0.82, 0.35, 0.18) : pane.t.ctrl)
            Text {
                id: pillTxt
                anchors.centerIn: parent
                text: pane.loading ? I18n.tr("Checking")
                      : (!pane.sensorOk ? I18n.tr("Unavailable")
                         : (pane.fingers.length > 0
                            ? pane.fingers.length + " " + (pane.fingers.length === 1 ? I18n.tr("Finger") : I18n.tr("Fingers"))
                            : I18n.tr("Not Set Up")))
                color: !pane.sensorOk ? pane.t.danger : (pane.fingers.length > 0 ? pane.green : pane.t.text2)
                font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
                font.weight: Font.DemiBold; font.pixelSize: 11
            }
        }
    }

    // ── Fingerprints Management Section ──
    Text {
        leftPadding: 12; topPadding: 4
        text: I18n.tr("Fingerprints")
        color: pane.t.text
        font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
        font.weight: Font.DemiBold; font.pixelSize: 13
    }

    Rectangle {
        width: parent.width
        height: fpListCol.implicitHeight
        radius: 10
        color: pane.t.card
        border.width: 1
        border.color: pane.t.cardBorder

        Column {
            id: fpListCol
            width: parent.width

            // Empty state
            Item {
                visible: pane.fingers.length === 0
                width: parent.width; height: Math.max(54, emptyCol.implicitHeight + 22)
                Column {
                    id: emptyCol
                    anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 2
                    Text {
                        width: parent.width; wrapMode: Text.WordWrap
                        text: I18n.tr("No fingerprints enrolled")
                        color: pane.t.text
                        font.family: pane.t.fam; font.pixelSize: 13
                    }
                    Text {
                        width: parent.width; wrapMode: Text.WordWrap
                        text: I18n.tr("Add a fingerprint to unlock your laptop with a single touch.")
                        color: pane.t.text2
                        font.family: pane.t.fam; font.pixelSize: 11
                    }
                }
                Rectangle { anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; bottom: parent.bottom } height: 1; color: pane.t.sep }
            }

            // Enrolled finger rows
            Repeater {
                model: pane.fingers
                delegate: Item {
                    required property string modelData
                    width: fpListCol.width; height: 52
                    Rectangle {
                        id: fpBadge
                        anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
                        width: 28; height: 28; radius: 8
                        color: Qt.rgba(1, 0.18, 0.33, pane.t.dark ? 0.22 : 0.14)
                        WGlyph { anchors.centerIn: parent; width: 16; height: 16; kind: "touchid"; color: pane.rose }
                    }
                    Column {
                        anchors {
                            left: fpBadge.right; leftMargin: 12
                            right: rmBtn.left; rightMargin: 10
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 1
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: pane.fingerLabel(modelData)
                            color: pane.t.text
                            font.family: pane.t.fam; font.pixelSize: 13
                        }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: I18n.tr("Active for Lock Screen Touch ID")
                            color: pane.t.text2
                            font.family: pane.t.fam; font.pixelSize: 11
                        }
                    }
                    Rectangle {
                        id: rmBtn
                        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                        width: rmTxt.implicitWidth + 20; height: 24; radius: 6
                        color: rmMa.pressed ? pane.t.buttonPressed : pane.t.button
                        border.width: 1; border.color: pane.t.buttonBorder
                        Text {
                            id: rmTxt; anchors.centerIn: parent
                            text: I18n.tr("Remove")
                            color: pane.t.danger
                            font.family: pane.t.fam; font.pixelSize: 12
                        }
                        MouseArea {
                            id: rmMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { if (pane.wizard) pane.wizard.openDelete(modelData, pane.fingers); }
                        }
                    }
                    Rectangle { anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; bottom: parent.bottom } height: 1; color: pane.t.sep }
                }
            }

            // Action bar (Add Fingerprint…, Test Fingerprint…, Remove All / Refresh)
            Item {
                width: parent.width; height: Math.max(50, actionFlow.implicitHeight + 22)
                Flow {
                    id: actionFlow
                    anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 8

                    Rectangle {
                        width: addTxt.implicitWidth + 22; height: 28; radius: 7
                        color: !pane.sensorOk ? pane.t.ctrl : (addMa.pressed ? Qt.darker(pane.rose, 1.15) : pane.rose)
                        Text {
                            id: addTxt; anchors.centerIn: parent
                            text: I18n.tr("Add Fingerprint…")
                            color: pane.sensorOk ? "white" : pane.t.text3
                            font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
                            font.weight: Font.DemiBold; font.pixelSize: 12
                        }
                        MouseArea {
                            id: addMa; anchors.fill: parent
                            enabled: pane.sensorOk
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: { if (pane.wizard) pane.wizard.openEnroll(pane.fingers, pane.stages); }
                        }
                    }

                    Rectangle {
                        visible: pane.sensorOk && pane.fingers.length > 0
                        width: testTxt.implicitWidth + 20; height: 28; radius: 7
                        color: testMa.pressed ? pane.t.buttonPressed : pane.t.button
                        border.width: 1; border.color: pane.t.buttonBorder
                        Text {
                            id: testTxt; anchors.centerIn: parent
                            text: I18n.tr("Test Fingerprint…")
                            color: pane.t.text
                            font.family: pane.t.fam; font.pixelSize: 12
                        }
                        MouseArea {
                            id: testMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { if (pane.wizard) pane.wizard.openVerify(pane.fingers); }
                        }
                    }

                    Rectangle {
                        visible: !pane.sensorOk && !pane.loading
                        width: refTxt.implicitWidth + 20; height: 28; radius: 7
                        color: refMa.pressed ? pane.t.buttonPressed : pane.t.button
                        border.width: 1; border.color: pane.t.buttonBorder
                        Text { id: refTxt; anchors.centerIn: parent; text: I18n.tr("Refresh"); color: pane.t.text; font.family: pane.t.fam; font.pixelSize: 12 }
                        MouseArea { id: refMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pane.refresh() }
                    }

                    Rectangle {
                        visible: pane.sensorOk && pane.fingers.length > 0
                        width: rmAllTxt.implicitWidth + 18; height: 28; radius: 7
                        color: rmAllMa.pressed ? pane.t.buttonPressed : pane.t.button
                        border.width: 1; border.color: pane.confirmRemoveAll ? pane.t.danger : pane.t.buttonBorder
                        Text {
                            id: rmAllTxt; anchors.centerIn: parent
                            text: pane.confirmRemoveAll ? I18n.tr("Confirm Remove All") : I18n.tr("Remove All")
                            color: pane.t.danger
                            font.family: pane.t.fam; font.pixelSize: 12
                        }
                        MouseArea {
                            id: rmAllMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!pane.confirmRemoveAll) {
                                    pane.confirmRemoveAll = true;
                                } else {
                                    pane.confirmRemoveAll = false;
                                    if (pane.wizard) pane.wizard.openDeleteAll(pane.fingers);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Usage Summary Card ──
    Text {
        leftPadding: 12; topPadding: 4
        text: I18n.tr("Use Touch ID for")
        color: pane.t.text
        font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
        font.weight: Font.DemiBold; font.pixelSize: 13
    }

    Rectangle {
        width: parent.width
        height: useCol.implicitHeight
        radius: 10
        color: pane.t.card
        border.width: 1
        border.color: pane.t.cardBorder

        Column {
            id: useCol
            width: parent.width

            Item {
                width: parent.width; height: Math.max(50, lockCol.implicitHeight + 20)
                Column {
                    id: lockCol
                    anchors { left: parent.left; leftMargin: 14; right: lockStat.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    spacing: 2
                    Text { width: parent.width; wrapMode: Text.WordWrap; text: I18n.tr("Unlocking your laptop"); color: pane.t.text; font.family: pane.t.fam; font.pixelSize: 13 }
                    Text { width: parent.width; wrapMode: Text.WordWrap; text: I18n.tr("Works automatically on MacLock whenever a fingerprint is enrolled"); color: pane.t.text2; font.family: pane.t.fam; font.pixelSize: 11 }
                }
                Text {
                    id: lockStat
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    text: pane.fingers.length > 0 ? I18n.tr("Active") : I18n.tr("Waiting")
                    color: pane.fingers.length > 0 ? pane.green : pane.t.text3
                    font.family: Fonts.forWeight(Font.DemiBold, pane.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 12
                }
                Rectangle { anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; bottom: parent.bottom } height: 1; color: pane.t.sep }
            }

            Item {
                width: parent.width; height: Math.max(50, fallbackCol.implicitHeight + 20)
                Column {
                    id: fallbackCol
                    anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 2
                    Text { width: parent.width; wrapMode: Text.WordWrap; text: I18n.tr("Password fallback"); color: pane.t.text; font.family: pane.t.fam; font.pixelSize: 13 }
                    Text { width: parent.width; wrapMode: Text.WordWrap; text: I18n.tr("Your Linux account password always works if Touch ID does not match"); color: pane.t.text2; font.family: pane.t.fam; font.pixelSize: 11 }
                }
            }
        }
    }
}
