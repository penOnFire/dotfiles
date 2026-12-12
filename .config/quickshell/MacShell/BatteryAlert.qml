// BatteryAlert — low-battery notifications (20%, 10%) and 5% live sleep countdown for MacShell.
//
//   qs -c MacShell ipc call battery status
//   qs -c MacShell ipc call battery test 20 | 10 | 5
//   qs -c MacShell ipc call battery cancel
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.UPower
import "I18n.js" as I18n
import "Fonts.js" as Fonts

Scope {
    id: root
    property var hub: null
    readonly property var bar: hub ? hub.bar : null
    readonly property var dock: hub ? hub.dock : null
    readonly property bool darkMode: dock ? dock.darkMode : true
    readonly property string fam: dock ? dock.fontFamily : "Open Runde"
    readonly property string soundDir: Quickshell.env("HOME") + "/.local/share/sounds/macshell"

    readonly property var bat: bar ? bar.bat : UPower.displayDevice
    readonly property bool hasBattery: bar ? bar.hasBattery : (bat !== null && bat !== undefined && bat.isPresent)
    readonly property int pct: bar ? Math.round(bar.batPct) : 0
    readonly property bool charging: bar ? bar.charging : false
    readonly property bool pluggedIn: charging || !UPower.onBattery
    readonly property bool discharging: hasBattery && !pluggedIn && bat !== null && bat !== undefined
                                        && bat.state === UPowerDeviceState.Discharging

    readonly property int countdownDuration: 60
    property bool ready: false
    property int warnedLevel: 100           // lowest threshold already fired this discharge cycle (100, 20, 10, 5)
    property bool countdownActive: false
    property bool bannerMounted: false
    property bool testMode: false
    property int secondsLeft: countdownDuration
    property int displayPct: 5

    // Let UPower finish its initial D-Bus GetAll before evaluating thresholds
    Timer {
        id: settleTimer
        interval: 3000
        running: true
        onTriggered: {
            root.ready = true;
            root.checkBattery();
        }
    }

    Timer {
        id: unmountTimer
        interval: 360
        onTriggered: if (!root.countdownActive) root.bannerMounted = false
    }

    Timer {
        id: countdownTimer
        interval: 1000
        repeat: true
        running: root.countdownActive
        onTriggered: {
            if (!root.testMode && root.pluggedIn) {
                root.cancelCountdown();
                return;
            }
            if (root.secondsLeft > 1) {
                root.secondsLeft--;
                if (root.secondsLeft === 10) root.playAlert("tink", 0.9);
                return;
            }
            root.secondsLeft = 0;
            root.finishCountdown();
        }
    }

    function playAlert(name, vol) {
        if (bar && !bar.uiSounds) return;
        Quickshell.execDetached(["pw-play", "--volume=" + (vol === undefined ? 0.9 : vol), soundDir + "/" + name + ".wav"]);
    }

    function sendToast(urgency, icon, title, body) {
        Quickshell.execDetached(["notify-send", "-a", "battery", "-u", urgency, "-i", icon, title, body]);
    }

    function startCountdown(isTest, shownPct) {
        unmountTimer.stop();
        testMode = isTest === true;
        displayPct = shownPct !== undefined ? shownPct : pct;
        secondsLeft = countdownDuration;
        bannerMounted = true;
        countdownActive = true;
        playAlert("alarm", 0.9);
    }

    function cancelCountdown() {
        if (!countdownActive && !bannerMounted) return;
        countdownActive = false;
        testMode = false;
        unmountTimer.restart();
    }

    function finishCountdown() {
        var wasTest = testMode;
        countdownActive = false;
        testMode = false;
        unmountTimer.restart();
        if (wasTest) {
            sendToast("normal", "battery-caution-symbolic",
                      "Battery Alert Test",
                      "Countdown reached 0s (sleep skipped in test mode).");
            return;
        }
        if (!pluggedIn && bar) bar.sleepMachine();
    }

    function sleepNow() {
        var wasTest = testMode;
        cancelCountdown();
        if (wasTest) {
            sendToast("normal", "battery-caution-symbolic",
                      "Battery Alert Test",
                      "Sleep Now clicked (sleep skipped in test mode).");
            return;
        }
        if (bar) bar.sleepMachine();
    }

    function checkBattery() {
        if (!ready || !hasBattery) return;
        if (pluggedIn) {
            warnedLevel = 100;
            if (countdownActive && !testMode) cancelCountdown();
            return;
        }
        if (!discharging || pct <= 0) return;

        // Hysteresis: re-arm a tier only if battery reading climbs >= 3% above it
        if (warnedLevel <= 5 && pct >= 8) warnedLevel = 10;
        if (warnedLevel <= 10 && pct >= 13) warnedLevel = 20;
        if (warnedLevel <= 20 && pct >= 23) warnedLevel = 100;

        if (pct <= 5 && warnedLevel > 5) {
            warnedLevel = 5;
            startCountdown(false, pct);
        } else if (pct <= 10 && warnedLevel > 10) {
            warnedLevel = 10;
            sendToast("critical", "battery-caution-symbolic",
                      "Battery Very Low (" + pct + "%)",
                      "Plug in your charger soon. Sleep countdown starts at 5%.");
        } else if (pct <= 20 && warnedLevel > 20) {
            warnedLevel = 20;
            sendToast("normal", "battery-level-20-symbolic",
                      "Low Battery (" + pct + "%)",
                      "Connect your laptop to power.");
        }
    }

    function triggerTest(level) {
        if (level <= 5) {
            startCountdown(true, 5);
        } else if (level <= 10) {
            sendToast("critical", "battery-caution-symbolic",
                      "Battery Very Low (10%)",
                      "Plug in your charger soon. Sleep countdown starts at 5%.");
        } else {
            sendToast("normal", "battery-level-20-symbolic",
                      "Low Battery (20%)",
                      "Connect your laptop to power.");
        }
    }

    function statusJson() {
        return JSON.stringify({
            ready: ready,
            hasBattery: hasBattery,
            pct: pct,
            charging: charging,
            pluggedIn: pluggedIn,
            discharging: discharging,
            warnedLevel: warnedLevel,
            countdownActive: countdownActive,
            testMode: testMode,
            secondsLeft: secondsLeft
        });
    }

    onPctChanged: {
        if (countdownActive && !testMode) displayPct = pct;
        checkBattery();
    }
    onPluggedInChanged: checkBattery()
    onDischargingChanged: checkBattery()

    // ═════════════ 5% CRITICAL COUNTDOWN BANNER (all monitors, non-focus-stealing) ═════════════
    Variants {
        model: root.bannerMounted ? Quickshell.screens : []
        PanelWindow {
            id: alertWin
            required property var modelData
            screen: modelData
            anchors { top: true; right: true }
            margins { top: 38; right: 12 }
            implicitWidth: 388; implicitHeight: 108
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "macshell-battery-alert"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            Rectangle {
                id: card
                property bool appeared: false
                Component.onCompleted: Qt.callLater(function () { appeared = true; })
                readonly property bool on: root.countdownActive && appeared
                readonly property color fg: root.darkMode ? "white" : "#1D1D1F"
                readonly property color fg2: root.darkMode ? Qt.rgba(1, 1, 1, 0.65) : Qt.rgba(0, 0, 0, 0.58)
                readonly property color critRed: "#FF453A"

                width: 372; height: 92; x: 8; y: 4
                radius: 20
                clip: true
                opacity: on ? 1 : 0
                transform: Translate {
                    x: card.on ? 0 : 60
                    Behavior on x { NumberAnimation { duration: 480; easing.type: Easing.OutQuint } }
                }
                Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

                color: root.darkMode ? Qt.rgba(0.17, 0.14, 0.15, 0.94) : Qt.rgba(0.98, 0.96, 0.96, 0.95)
                border.width: 1
                border.color: Qt.rgba(1, 0.27, 0.23, root.darkMode ? 0.42 : 0.35)
                layer.enabled: true
                layer.effect: MultiEffect { shadowEnabled: true; shadowBlur: 0.8; shadowOpacity: 0.38; shadowVerticalOffset: 6 }

                // Critical battery percentage badge
                Rectangle {
                    id: badge
                    x: 14; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2
                    width: 44; height: 44; radius: 13
                    color: Qt.rgba(1, 0.27, 0.23, root.darkMode ? 0.22 : 0.15)
                    border.width: 1; border.color: Qt.rgba(1, 0.27, 0.23, 0.45)
                    Text {
                        anchors.centerIn: parent
                        text: root.displayPct + "%"
                        color: card.critRed
                        font.family: Fonts.forWeight(Font.Bold, root.fam)
                        font.pixelSize: 15
                        font.weight: Font.Bold
                    }
                }

                // Title + live countdown subtitle
                Column {
                    x: 68; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2
                    width: parent.width - 68 - btns.width - 18
                    spacing: 2
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: root.testMode
                              ? I18n.tr("Critical Battery (Test)")
                              : I18n.tr("Critical Battery") + " (" + root.displayPct + "%)"
                        color: card.fg
                        font.family: Fonts.forWeight(Font.DemiBold, root.fam)
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: I18n.tr("Sleeping in") + " " + root.secondsLeft + "s · " + I18n.tr("Plug in charger")
                        color: card.fg2
                        font.family: root.fam
                        font.pixelSize: 12
                    }
                }

                // Sleep Now + Cancel buttons
                Column {
                    id: btns
                    anchors.right: parent.right; anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: -2
                    spacing: 6
                    Rectangle {
                        width: 86; height: 28; radius: 14
                        color: sleepMa.pressed ? Qt.darker(card.critRed, 1.15) : card.critRed
                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("Sleep Now")
                            color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, root.fam)
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: sleepMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.sleepNow()
                        }
                    }
                    Rectangle {
                        width: 86; height: 28; radius: 14
                        color: cancelMa.pressed ? Qt.rgba(0.5, 0.5, 0.5, 0.45) : Qt.rgba(0.5, 0.5, 0.5, 0.28)
                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("Cancel")
                            color: card.fg
                            font.family: Fonts.forWeight(Font.DemiBold, root.fam)
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: cancelMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.cancelCountdown()
                        }
                    }
                }

                // Bottom draining progress bar (inset cleanly inside the rounded card)
                Rectangle {
                    anchors { left: parent.left; right: parent.right; leftMargin: 16; rightMargin: 16; bottom: parent.bottom; bottomMargin: 7 }
                    height: 3; radius: 1.5
                    color: Qt.rgba(1, 0.27, 0.23, 0.18)
                    Rectangle {
                        height: parent.height; radius: 1.5
                        width: parent.width * Math.max(0, Math.min(1, root.secondsLeft / root.countdownDuration))
                        color: card.critRed
                        Behavior on width { NumberAnimation { duration: 950; easing.type: Easing.Linear } }
                    }
                }
            }
        }
    }
}
