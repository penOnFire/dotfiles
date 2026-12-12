// TouchIdWizard — Windows Hello / macOS Touch ID guided enrollment, PAM password gate,
// and live fingerprint verification sheet for MacShell System Settings.
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import "I18n.js" as I18n
import "Fonts.js" as Fonts

Item {
    id: wizard
    required property var t
    property var bar: null
    property bool settingsOpen: false
    property real cornerRadius: 12

    signal changed()

    readonly property string scriptPath: decodeURIComponent(String(Qt.resolvedUrl("fprint-manage.py")).replace(/^file:\/\//, ""))
    readonly property color rose: "#FF2D55"
    readonly property color green: "#30D158"
    readonly property color amber: "#FF9F0A"

    readonly property var fingerList: [
        { id: "right-index-finger",  label: "Right Index" },
        { id: "left-index-finger",   label: "Left Index" },
        { id: "right-thumb",         label: "Right Thumb" },
        { id: "left-thumb",          label: "Left Thumb" },
        { id: "right-middle-finger", label: "Right Middle" },
        { id: "left-middle-finger",  label: "Left Middle" },
        { id: "right-ring-finger",   label: "Right Ring" },
        { id: "left-ring-finger",    label: "Left Ring" },
        { id: "right-little-finger", label: "Right Little" },
        { id: "left-little-finger",  label: "Left Little" }
    ]

    function fingerLabel(fid) {
        for (var i = 0; i < fingerList.length; i++) {
            if (fingerList[i].id === fid) return fingerList[i].label + " Finger";
        }
        return fid || "Fingerprint";
    }

    function pickDefaultFinger(enrolled) {
        var list = enrolled || [];
        for (var i = 0; i < fingerList.length; i++) {
            if (list.indexOf(fingerList[i].id) < 0) return fingerList[i].id;
        }
        return "right-index-finger";
    }

    property bool open: false
    property string step: ""            // "auth" | "intro" | "enrolling" | "done" | "verify" | "error"
    property bool authUnlocked: false
    property string pendingAction: ""   // "enroll" | "delete" | "delete-all"
    property string pendingFinger: ""

    property var enrolledFingers: []
    property string selectedFinger: "right-index-finger"
    property int stage: 0
    property int totalStages: 10
    property string phase: "center"     // "center" | "edges" | "tip"
    property bool fingerTouching: false
    property bool stalled: false
    property string feedbackMsg: ""
    property string feedbackTone: ""    // "" | "warn" | "ok" | "err"
    property string errorMsg: ""

    property string verifyState: "waiting"  // "waiting" | "match" | "no-match" | "retry"
    property string verifyFinger: ""

    property string pamPass: ""
    property bool pamBusy: false
    property string pamError: ""

    visible: open
    anchors.fill: parent
    focus: open

    onSettingsOpenChanged: {
        if (!settingsOpen) {
            close();
            authUnlocked = false;
        }
    }

    Component.onDestruction: stopAllProcs()

    Keys.onEscapePressed: close()

    function stopAllProcs() {
        enrollProc.running = false;
        verifyProc.running = false;
        deleteProc.running = false;
        retryResetTimer.stop();
        verifyResetTimer.stop();
    }

    function close() {
        stopAllProcs();
        open = false;
        step = "";
        pamPass = "";
        pamError = "";
        pamBusy = false;
        fingerTouching = false;
        stalled = false;
        feedbackMsg = "";
        feedbackTone = "";
        errorMsg = "";
    }

    function triggerShake() {
        shakeAnim.restart();
    }

    function playUiSound(name, vol) {
        if (bar && bar.playSound) bar.playSound(name, vol);
    }

    function openEnroll(enrolled, stages) {
        stopAllProcs();
        enrolledFingers = enrolled ? enrolled.slice() : [];
        totalStages = stages > 0 ? stages : 10;
        selectedFinger = pickDefaultFinger(enrolledFingers);
        stage = 0;
        phase = "center";
        fingerTouching = false;
        stalled = false;
        feedbackMsg = "";
        feedbackTone = "";
        errorMsg = "";
        open = true;
        if (authUnlocked) {
            step = "intro";
        } else {
            pendingAction = "enroll";
            pendingFinger = "";
            openAuthStep();
        }
    }

    function openDelete(fingerId, enrolled) {
        stopAllProcs();
        enrolledFingers = enrolled ? enrolled.slice() : [];
        open = true;
        if (authUnlocked) {
            runDelete(fingerId);
        } else {
            pendingAction = "delete";
            pendingFinger = fingerId;
            openAuthStep();
        }
    }

    function openDeleteAll(enrolled) {
        stopAllProcs();
        enrolledFingers = enrolled ? enrolled.slice() : [];
        open = true;
        if (authUnlocked) {
            runDelete("all");
        } else {
            pendingAction = "delete-all";
            pendingFinger = "all";
            openAuthStep();
        }
    }

    function openVerify(enrolled) {
        stopAllProcs();
        enrolledFingers = enrolled ? enrolled.slice() : [];
        verifyState = "waiting";
        verifyFinger = "";
        fingerTouching = false;
        feedbackMsg = "";
        feedbackTone = "";
        errorMsg = "";
        open = true;
        step = "verify";
        verifyProc.command = ["python3", scriptPath, "verify"];
        verifyProc.running = true;
    }

    function openAuthStep() {
        pamPass = "";
        pamError = "";
        pamBusy = false;
        step = "auth";
        Qt.callLater(function () {
            passField.text = "";
            passField.forceActiveFocus();
        });
    }

    function submitPassword() {
        if (pamBusy || passField.text.length === 0) return;
        pamBusy = true;
        pamError = "";
        pamPass = passField.text;
        if (!pam.start()) {
            pamBusy = false;
            pamPass = "";
            pamError = I18n.tr("Could not start authentication");
            triggerShake();
        }
    }

    function runPendingAction() {
        var act = pendingAction;
        var tgt = pendingFinger;
        pendingAction = "";
        pendingFinger = "";
        if (act === "enroll") {
            step = "intro";
        } else if (act === "delete") {
            runDelete(tgt);
        } else if (act === "delete-all") {
            runDelete("all");
        } else {
            close();
        }
    }

    function startEnroll() {
        stopAllProcs();
        stage = 0;
        phase = "center";
        fingerTouching = false;
        stalled = false;
        feedbackMsg = "";
        feedbackTone = "";
        errorMsg = "";
        step = "enrolling";
        enrollProc.command = ["python3", scriptPath, "enroll", selectedFinger];
        enrollProc.running = true;
    }

    function runDelete(target) {
        stopAllProcs();
        deleteProc.command = ["python3", scriptPath, "delete", target];
        deleteProc.running = true;
    }

    // ── PAM Password Gate (reuses /etc/pam.d/hyprlock, same as MacLock) ──
    PamContext {
        id: pam
        configDirectory: "/etc/pam.d"
        config: "hyprlock"
        onPamMessage: {
            if (this.responseRequired) this.respond(wizard.pamPass);
        }
        onCompleted: result => {
            wizard.pamBusy = false;
            wizard.pamPass = "";
            if (result === PamResult.Success) {
                wizard.authUnlocked = true;
                wizard.pamError = "";
                wizard.runPendingAction();
            } else {
                wizard.pamError = result === PamResult.MaxTries
                                  ? I18n.tr("Too many attempts. Try again shortly.")
                                  : I18n.tr("Incorrect password");
                wizard.triggerShake();
                passField.text = "";
                passField.forceActiveFocus();
            }
        }
        onError: {
            wizard.pamBusy = false;
            wizard.pamPass = "";
            wizard.pamError = I18n.tr("Authentication error");
            wizard.triggerShake();
        }
    }

    // ── Live Enrollment Subprocess ──
    Process {
        id: enrollProc
        stdout: SplitParser {
            onRead: line => {
                var s = (line || "").trim();
                if (!s) return;
                try {
                    var ev = JSON.parse(s);
                    if (ev.event === "ready") {
                        wizard.totalStages = ev.stages || 10;
                        wizard.phase = ev.phase || "center";
                        wizard.stalled = false;
                    } else if (ev.event === "touch") {
                        wizard.fingerTouching = ev.present === true;
                        wizard.stalled = false;
                    } else if (ev.event === "stage") {
                        wizard.stage = ev.current || (wizard.stage + 1);
                        wizard.totalStages = ev.total || wizard.totalStages;
                        wizard.phase = ev.phase || wizard.phase;
                        wizard.stalled = false;
                        wizard.feedbackTone = "ok";
                        wizard.feedbackMsg = wizard.stage >= wizard.totalStages
                                             ? I18n.tr("Finalizing print…")
                                             : I18n.tr("Lift your finger and touch again");
                        wizard.playUiSound("tink", 0.7);
                        fpCanvas.requestPaint();
                    } else if (ev.event === "retry") {
                        wizard.stalled = false;
                        wizard.feedbackTone = "warn";
                        wizard.feedbackMsg = ev.hint || I18n.tr("Try touching the sensor again.");
                        wizard.triggerShake();
                        retryResetTimer.restart();
                        fpCanvas.requestPaint();
                    } else if (ev.event === "stall") {
                        wizard.stalled = true;
                    } else if (ev.event === "completed") {
                        wizard.stage = wizard.totalStages;
                        wizard.fingerTouching = false;
                        wizard.stalled = false;
                        if (wizard.enrolledFingers.indexOf(wizard.selectedFinger) < 0)
                            wizard.enrolledFingers = wizard.enrolledFingers.concat([wizard.selectedFinger]);
                        wizard.step = "done";
                        wizard.playUiSound("glass", 0.85);
                        wizard.changed();
                        fpCanvas.requestPaint();
                    } else if (ev.event === "error") {
                        wizard.fingerTouching = false;
                        wizard.errorMsg = ev.message || I18n.tr("Enrollment failed.");
                        wizard.step = "error";
                    }
                } catch (e) {}
            }
        }
    }

    // ── Live Verify Subprocess ──
    Process {
        id: verifyProc
        stdout: SplitParser {
            onRead: line => {
                var s = (line || "").trim();
                if (!s) return;
                try {
                    var ev = JSON.parse(s);
                    if (ev.event === "ready") {
                        if (wizard.verifyState !== "match") wizard.verifyState = "waiting";
                    } else if (ev.event === "touch") {
                        wizard.fingerTouching = ev.present === true;
                    } else if (ev.event === "match") {
                        wizard.fingerTouching = false;
                        wizard.verifyState = "match";
                        wizard.verifyFinger = ev.finger || "";
                        wizard.feedbackTone = "ok";
                        wizard.feedbackMsg = I18n.tr("Matched") + " · " + wizard.fingerLabel(ev.finger);
                        wizard.playUiSound("glass", 0.8);
                        verifyResetTimer.restart();
                        fpCanvas.requestPaint();
                    } else if (ev.event === "no-match") {
                        wizard.fingerTouching = false;
                        wizard.verifyState = "no-match";
                        wizard.feedbackTone = "err";
                        wizard.feedbackMsg = I18n.tr("Not recognized — try again");
                        wizard.triggerShake();
                        verifyResetTimer.restart();
                        fpCanvas.requestPaint();
                    } else if (ev.event === "retry") {
                        wizard.fingerTouching = false;
                        wizard.verifyState = "retry";
                        wizard.feedbackTone = "warn";
                        wizard.feedbackMsg = ev.hint || I18n.tr("Try touching again");
                        wizard.triggerShake();
                        verifyResetTimer.restart();
                        fpCanvas.requestPaint();
                    } else if (ev.event === "error") {
                        wizard.fingerTouching = false;
                        wizard.errorMsg = ev.message || I18n.tr("Verification failed.");
                        wizard.step = "error";
                    }
                } catch (e) {}
            }
        }
    }

    // ── Delete Subprocess ──
    Process {
        id: deleteProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var res = JSON.parse(text.trim());
                    if (res.ok) {
                        wizard.enrolledFingers = res.fingers || [];
                        wizard.changed();
                        wizard.close();
                    } else {
                        wizard.errorMsg = res.error || I18n.tr("Could not remove fingerprint.");
                        wizard.step = "error";
                    }
                } catch (e) {
                    wizard.errorMsg = I18n.tr("Could not remove fingerprint.");
                    wizard.step = "error";
                }
            }
        }
    }

    Timer {
        id: retryResetTimer
        interval: 2200
        onTriggered: {
            if (wizard.feedbackTone === "warn") {
                wizard.feedbackTone = "";
                fpCanvas.requestPaint();
            }
        }
    }

    Timer {
        id: verifyResetTimer
        interval: 1600
        onTriggered: {
            if (wizard.step === "verify") {
                wizard.verifyState = "waiting";
                wizard.feedbackTone = "";
                wizard.feedbackMsg = "";
                fpCanvas.requestPaint();
            }
        }
    }

    // ── Modal Backdrop (blocks clicks beneath, matches MacDock updateOverlay) ──
    MouseArea { anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.AllButtons }
    Rectangle {
        anchors.fill: parent
        radius: wizard.cornerRadius
        color: Qt.rgba(0, 0, 0, wizard.t.dark ? 0.50 : 0.28)
    }

    // ── Modal Sheet Card ──
    Rectangle {
        id: sheet
        anchors.centerIn: parent
        width: 416
        height: Math.max(250, sheetCol.implicitHeight + 48)
        radius: 16
        color: wizard.t.contentSolid
        border.width: 1
        border.color: wizard.t.buttonBorder

        property real shakeX: 0
        transform: Translate { x: sheet.shakeX }
        SequentialAnimation {
            id: shakeAnim
            NumberAnimation { target: sheet; property: "shakeX"; to: -8; duration: 48; easing.type: Easing.OutQuad }
            NumberAnimation { target: sheet; property: "shakeX"; to: 8;  duration: 64; easing.type: Easing.InOutQuad }
            NumberAnimation { target: sheet; property: "shakeX"; to: -5; duration: 56; easing.type: Easing.InOutQuad }
            NumberAnimation { target: sheet; property: "shakeX"; to: 5;  duration: 50; easing.type: Easing.InOutQuad }
            NumberAnimation { target: sheet; property: "shakeX"; to: 0;  duration: 46; easing.type: Easing.OutQuad }
        }

        Column {
            id: sheetCol
            x: 24; y: 24
            width: parent.width - 48
            spacing: 14

            // ── Shared Animated 10-Ridge Fingerprint Graphic (visible on enrolling / done / verify / intro) ──
            Item {
                visible: wizard.step !== "auth" && wizard.step !== "error"
                anchors.horizontalCenter: parent.horizontalCenter
                width: 96; height: 96

                // Soft glow halo behind ridges when sensor detects touch or succeeds
                Rectangle {
                    anchors.centerIn: parent
                    width: 88; height: 88; radius: 44
                    color: wizard.step === "done" || wizard.verifyState === "match"
                           ? Qt.rgba(0.19, 0.82, 0.35, 0.20)
                           : (wizard.feedbackTone === "err"
                              ? Qt.rgba(1, 0.27, 0.23, 0.20)
                              : (wizard.feedbackTone === "warn"
                                 ? Qt.rgba(1, 0.62, 0.04, 0.20)
                                 : Qt.rgba(1, 0.18, 0.33, wizard.fingerTouching ? 0.26 : 0.10)))
                    scale: wizard.fingerTouching ? 1.12 : 1.0
                    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 180 } }
                }

                Canvas {
                    id: fpCanvas
                    anchors.centerIn: parent
                    width: 80; height: 80
                    antialiasing: true
                    scale: wizard.fingerTouching ? 1.07 : 1.0
                    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                    property int litCount: {
                        if (wizard.step === "done") return 10;
                        if (wizard.step === "intro") return 3;
                        if (wizard.step === "verify") {
                            if (wizard.verifyState === "match") return 10;
                            if (wizard.verifyState === "no-match" || wizard.verifyState === "retry") return 10;
                            return wizard.fingerTouching ? 10 : 4;
                        }
                        if (wizard.totalStages <= 0) return 0;
                        return Math.min(10, Math.round((wizard.stage / wizard.totalStages) * 10));
                    }
                    onLitCountChanged: requestPaint()
                    Connections {
                        target: wizard
                        function onStepChanged() { fpCanvas.requestPaint(); }
                        function onFingerTouchingChanged() { fpCanvas.requestPaint(); }
                        function onFeedbackToneChanged() { fpCanvas.requestPaint(); }
                        function onVerifyStateChanged() { fpCanvas.requestPaint(); }
                    }

                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.reset();
                        var cx = width / 2, cy = height / 2 + 2;
                        var PI = Math.PI;
                        var activeCol = wizard.rose;
                        if (wizard.step === "done" || wizard.verifyState === "match") activeCol = wizard.green;
                        else if (wizard.feedbackTone === "err") activeCol = wizard.t.danger;
                        else if (wizard.feedbackTone === "warn") activeCol = wizard.amber;

                        // 10 progressive ridge arcs from inner core (stages 1-4) to outer edges & tip (stages 5-10)
                        var arcs = [
                            [ 6.5, -PI * 0.72,  PI * 0.55],
                            [11.5, -PI * 0.90,  PI * 0.25],
                            [11.5,  PI * 0.42,  PI * 0.95],
                            [16.5, -PI * 0.85,  PI * 0.05],
                            [16.5,  PI * 0.22,  PI * 0.92],
                            [21.5, -PI * 0.95, -PI * 0.15],
                            [21.5,  PI * 0.05,  PI * 0.82],
                            [26.5, -PI * 0.88, -PI * 0.22],
                            [26.5, -PI * 0.02,  PI * 0.68],
                            [31.5, -PI * 0.78,  PI * 0.38]
                        ];

                        ctx.lineCap = "round";
                        ctx.lineWidth = 2.8;
                        for (var i = 0; i < arcs.length; i++) {
                            var a = arcs[i];
                            ctx.strokeStyle = i < litCount ? activeCol : wizard.t.track;
                            ctx.beginPath();
                            ctx.arc(cx, cy, a[0], a[1], a[2], false);
                            ctx.stroke();
                        }
                    }
                }
            }

            // ═════════════ STEP 1: PAM PASSWORD GATE ═════════════
            Column {
                visible: wizard.step === "auth"
                width: parent.width
                spacing: 12

                // Small Touch ID lock badge
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 48; height: 48; radius: 13
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#FF375F" }
                        GradientStop { position: 1.0; color: "#D70015" }
                    }
                    WGlyph { anchors.centerIn: parent; width: 26; height: 26; kind: "touchid"; color: "white" }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.tr("Enter your password to modify Touch ID")
                    color: wizard.t.text
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold
                    font.pixelSize: 15
                    wrapMode: Text.WordWrap
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.tr("Touch ID settings require your Linux account password.")
                    color: wizard.t.text2
                    font.family: wizard.t.fam
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    width: parent.width; height: 34; radius: 8
                    color: wizard.t.field
                    border.width: 1
                    border.color: passField.activeFocus ? wizard.t.accent : wizard.t.buttonBorder
                    TextInput {
                        id: passField
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: TextInput.Password
                        color: wizard.t.text
                        selectionColor: wizard.t.accent
                        font.family: wizard.t.fam
                        font.pixelSize: 13
                        enabled: !wizard.pamBusy
                        onAccepted: wizard.submitPassword()
                    }
                    Text {
                        visible: passField.text.length === 0
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: Text.AlignVCenter
                        text: I18n.tr("Account password")
                        color: wizard.t.text3
                        font.family: wizard.t.fam
                        font.pixelSize: 13
                    }
                }

                Text {
                    visible: wizard.pamError !== ""
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: wizard.pamError
                    color: wizard.t.danger
                    font.family: wizard.t.fam
                    font.pixelSize: 12
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10
                    Rectangle {
                        width: 96; height: 28; radius: 7
                        color: authCancelMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("Cancel")
                            color: wizard.t.text
                            font.family: wizard.t.fam; font.pixelSize: 13
                        }
                        MouseArea { id: authCancelMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                    }
                    Rectangle {
                        width: 112; height: 28; radius: 7
                        color: wizard.pamBusy ? wizard.t.ctrl : (authOkMa.pressed ? Qt.darker(wizard.t.accent, 1.15) : wizard.t.accent)
                        Text {
                            anchors.centerIn: parent
                            text: wizard.pamBusy ? I18n.tr("Checking…") : I18n.tr("Unlock")
                            color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                            font.weight: Font.DemiBold; font.pixelSize: 13
                        }
                        MouseArea { id: authOkMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.submitPassword() }
                    }
                }
            }

            // ═════════════ STEP 2: FINGER PICKER & INTRO PRIMER ═════════════
            Column {
                visible: wizard.step === "intro"
                width: parent.width
                spacing: 12

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.tr("Set Up Touch ID")
                    color: wizard.t.text
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 17
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: I18n.tr("Choose a finger, then place and lift it on the sensor repeatedly until the fingerprint fills.")
                    color: wizard.t.text2
                    font.family: wizard.t.fam; font.pixelSize: 12
                }

                // 2-column finger selector grid
                Grid {
                    anchors.horizontalCenter: parent.horizontalCenter
                    columns: 2
                    spacing: 6
                    Repeater {
                        model: wizard.fingerList
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isSel: wizard.selectedFinger === modelData.id
                            readonly property bool isEnrolled: wizard.enrolledFingers.indexOf(modelData.id) >= 0
                            width: 176; height: 28; radius: 7
                            color: isSel ? Qt.rgba(1, 0.18, 0.33, wizard.t.dark ? 0.26 : 0.16)
                                         : (fMa.containsMouse ? wizard.t.hover : wizard.t.ctrl)
                            border.width: 1
                            border.color: isSel ? wizard.rose : wizard.t.buttonBorder
                            Row {
                                anchors { fill: parent; leftMargin: 10; rightMargin: 8 }
                                spacing: 6
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: isSel ? wizard.rose : wizard.t.text
                                    font.family: isSel ? Fonts.forWeight(Font.DemiBold, wizard.t.fam) : wizard.t.fam
                                    font.weight: isSel ? Font.DemiBold : Font.Normal
                                    font.pixelSize: 12
                                }
                                Text {
                                    visible: isEnrolled
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: I18n.tr("(replace)")
                                    color: wizard.t.text3
                                    font.family: wizard.t.fam; font.pixelSize: 11
                                }
                            }
                            MouseArea {
                                id: fMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: wizard.selectedFinger = modelData.id
                            }
                        }
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10
                    Rectangle {
                        width: 96; height: 28; radius: 7
                        color: introCancelMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text { anchors.centerIn: parent; text: I18n.tr("Cancel"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 13 }
                        MouseArea { id: introCancelMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                    }
                    Rectangle {
                        width: 124; height: 28; radius: 7
                        color: introStartMa.pressed ? Qt.darker(wizard.rose, 1.15) : wizard.rose
                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("Get Started")
                            color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                            font.weight: Font.DemiBold; font.pixelSize: 13
                        }
                        MouseArea { id: introStartMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.startEnroll() }
                    }
                }
            }

            // ═════════════ STEP 3: ACTIVE 10-STAGE GUIDED ENROLLMENT ═════════════
            Column {
                visible: wizard.step === "enrolling"
                width: parent.width
                spacing: 10

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: wizard.phase === "edges" ? I18n.tr("Adjust Your Grip")
                          : (wizard.phase === "tip" ? I18n.tr("Almost There") : I18n.tr("Place Your Finger"))
                    color: wizard.t.text
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 17
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wizard.phase === "edges"
                          ? I18n.tr("Roll slightly left and right so the outer edges of your finger are captured.")
                          : (wizard.phase === "tip"
                             ? I18n.tr("Touch slightly higher (tip) and lower (base) for reliable unlocking.")
                             : I18n.tr("Rest the center of your finger flat on the sensor, then lift when prompted."))
                    color: wizard.t.text2
                    font.family: wizard.t.fam; font.pixelSize: 12
                }

                // 10-segment progress pills
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 4
                    Repeater {
                        model: wizard.totalStages
                        delegate: Rectangle {
                            required property int index
                            width: Math.max(14, Math.floor((340 - (wizard.totalStages - 1) * 4) / wizard.totalStages))
                            height: 5; radius: 2.5
                            color: index < wizard.stage ? wizard.rose : wizard.t.track
                            Behavior on color { ColorAnimation { duration: 180 } }
                        }
                    }
                }

                // Live status pill (touch pulse / retry hint / stage count)
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wizard.feedbackTone === "warn"
                          ? wizard.feedbackMsg
                          : (wizard.fingerTouching
                             ? I18n.tr("Finger detected — hold steady…")
                             : (wizard.feedbackMsg !== ""
                                ? wizard.feedbackMsg + " (" + wizard.stage + "/" + wizard.totalStages + ")"
                                : I18n.tr("Stage") + " " + wizard.stage + " / " + wizard.totalStages + " · " + wizard.fingerLabel(wizard.selectedFinger)))
                    color: wizard.feedbackTone === "warn" ? wizard.amber
                           : (wizard.fingerTouching ? wizard.rose : wizard.t.text2)
                    font.family: wizard.feedbackTone === "warn" || wizard.fingerTouching
                                 ? Fonts.forWeight(Font.DemiBold, wizard.t.fam) : wizard.t.fam
                    font.weight: wizard.feedbackTone === "warn" || wizard.fingerTouching ? Font.DemiBold : Font.Normal
                    font.pixelSize: 12
                }

                // 20s stall recovery banner (prevents Windows Hello dead-end freeze)
                Rectangle {
                    visible: wizard.stalled
                    width: parent.width
                    height: stallTxt.implicitHeight + 16
                    radius: 8
                    color: Qt.rgba(1, 0.62, 0.04, wizard.t.dark ? 0.16 : 0.12)
                    border.width: 1; border.color: Qt.rgba(1, 0.62, 0.04, 0.40)
                    Text {
                        id: stallTxt
                        anchors { fill: parent; margins: 8 }
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: I18n.tr("No touch detected for 20s. Lift your finger completely, wipe the sensor, or click Restart Scan.")
                        color: wizard.t.text
                        font.family: wizard.t.fam; font.pixelSize: 11
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10
                    Rectangle {
                        visible: wizard.stalled
                        width: 112; height: 28; radius: 7
                        color: restartMa.pressed ? Qt.darker(wizard.t.accent, 1.15) : wizard.t.accent
                        Text {
                            anchors.centerIn: parent; text: I18n.tr("Restart Scan"); color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam); font.weight: Font.DemiBold; font.pixelSize: 12
                        }
                        MouseArea { id: restartMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.startEnroll() }
                    }
                    Rectangle {
                        width: 96; height: 28; radius: 7
                        color: enrCancelMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text { anchors.centerIn: parent; text: I18n.tr("Cancel"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 13 }
                        MouseArea { id: enrCancelMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                    }
                }
            }

            // ═════════════ STEP 4: ENROLLMENT COMPLETE ═════════════
            Column {
                visible: wizard.step === "done"
                width: parent.width
                spacing: 12

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.tr("Touch ID Is Ready")
                    color: wizard.t.text
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 17
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wizard.fingerLabel(wizard.selectedFinger) + " " + I18n.tr("is saved and ready to unlock your laptop.")
                    color: wizard.t.text2
                    font.family: wizard.t.fam; font.pixelSize: 12
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 8
                    Rectangle {
                        width: 94; height: 28; radius: 7
                        color: doneTestMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text { anchors.centerIn: parent; text: I18n.tr("Test Now"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 12 }
                        MouseArea { id: doneTestMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.openVerify(wizard.enrolledFingers) }
                    }
                    Rectangle {
                        width: 118; height: 28; radius: 7
                        color: doneAddMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text { anchors.centerIn: parent; text: I18n.tr("Add Another"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 12 }
                        MouseArea { id: doneAddMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.openEnroll(wizard.enrolledFingers, wizard.totalStages) }
                    }
                    Rectangle {
                        width: 82; height: 28; radius: 7
                        color: doneOkMa.pressed ? Qt.darker(wizard.green, 1.15) : wizard.green
                        Text {
                            anchors.centerIn: parent; text: I18n.tr("Done"); color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam); font.weight: Font.DemiBold; font.pixelSize: 13
                        }
                        MouseArea { id: doneOkMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                    }
                }
            }

            // ═════════════ STEP 5: LIVE VERIFY / TEST MODE ═════════════
            Column {
                visible: wizard.step === "verify"
                width: parent.width
                spacing: 12

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: wizard.verifyState === "match" ? I18n.tr("Fingerprint Recognized")
                          : (wizard.verifyState === "no-match" ? I18n.tr("Not Recognized") : I18n.tr("Test Touch ID"))
                    color: wizard.verifyState === "match" ? wizard.green
                           : (wizard.verifyState === "no-match" ? wizard.t.danger : wizard.t.text)
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 17
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wizard.feedbackMsg !== ""
                          ? wizard.feedbackMsg
                          : (wizard.fingerTouching ? I18n.tr("Reading fingerprint…") : I18n.tr("Touch the sensor with any enrolled finger to test recognition."))
                    color: wizard.feedbackTone === "ok" ? wizard.green
                           : (wizard.feedbackTone === "err" ? wizard.t.danger
                              : (wizard.feedbackTone === "warn" ? wizard.amber : wizard.t.text2))
                    font.family: wizard.t.fam; font.pixelSize: 12
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 96; height: 28; radius: 7
                    color: verDoneMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                    border.width: 1; border.color: wizard.t.buttonBorder
                    Text { anchors.centerIn: parent; text: I18n.tr("Done"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 13 }
                    MouseArea { id: verDoneMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                }
            }

            // ═════════════ STEP 6: ERROR RECOVERY ═════════════
            Column {
                visible: wizard.step === "error"
                width: parent.width
                spacing: 12

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.tr("Touch ID Setup Stopped")
                    color: wizard.t.danger
                    font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam)
                    font.weight: Font.DemiBold; font.pixelSize: 16
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wizard.errorMsg
                    color: wizard.t.text2
                    font.family: wizard.t.fam; font.pixelSize: 12
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10
                    Rectangle {
                        width: 96; height: 28; radius: 7
                        color: errCloseMa.pressed ? wizard.t.buttonPressed : wizard.t.button
                        border.width: 1; border.color: wizard.t.buttonBorder
                        Text { anchors.centerIn: parent; text: I18n.tr("Close"); color: wizard.t.text; font.family: wizard.t.fam; font.pixelSize: 13 }
                        MouseArea { id: errCloseMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.close() }
                    }
                    Rectangle {
                        width: 104; height: 28; radius: 7
                        color: errRetryMa.pressed ? Qt.darker(wizard.t.accent, 1.15) : wizard.t.accent
                        Text {
                            anchors.centerIn: parent; text: I18n.tr("Try Again"); color: "white"
                            font.family: Fonts.forWeight(Font.DemiBold, wizard.t.fam); font.weight: Font.DemiBold; font.pixelSize: 13
                        }
                        MouseArea { id: errRetryMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wizard.startEnroll() }
                    }
                }
            }
        }
    }
}
