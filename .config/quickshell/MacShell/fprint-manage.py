#!/usr/bin/env python3
"""fprint-manage.py — JSON-line D-Bus bridge for MacShell Touch ID Settings.

Commands:
  status             Print device info and enrolled fingers as one JSON line
  enroll <finger>    Stream guided enrollment events (ready, touch, stage, retry, stall, completed, error)
  verify             Stream continuous verification events (ready, touch, match, no-match, retry, error)
  delete <finger|all> Delete one finger or all enrolled prints and emit updated finger list
"""
import json
import os
import pwd
import signal
import sys
import time

BUS = "net.reactivated.Fprint"
MGR = "/net/reactivated/Fprint/Manager"
DEV_IF = "net.reactivated.Fprint.Device"
PROPS_IF = "org.freedesktop.DBus.Properties"
USER = pwd.getpwuid(os.getuid()).pw_name
STALL_S = 20

VALID_FINGERS = (
    "right-index-finger",
    "left-index-finger",
    "right-thumb",
    "left-thumb",
    "right-middle-finger",
    "left-middle-finger",
    "right-ring-finger",
    "left-ring-finger",
    "right-little-finger",
    "left-little-finger",
)

RETRY_HINTS = {
    "enroll-retry-scan": "Could not read fingerprint. Press again.",
    "enroll-swipe-too-short": "Hold your finger on the sensor slightly longer.",
    "enroll-finger-not-centered": "Center your finger on the sensor and try again.",
    "enroll-remove-and-retry": "Lift your finger completely, then touch again.",
    "verify-retry-scan": "Could not read fingerprint. Press again.",
    "verify-swipe-too-short": "Hold your finger on the sensor slightly longer.",
    "verify-finger-not-centered": "Center your finger on the sensor and try again.",
    "verify-remove-and-retry": "Lift your finger completely, then touch again.",
}

FATAL_HINTS = {
    "enroll-data-full": "Fingerprint storage is full. Remove an existing print first.",
    "enroll-unknown-error": "Sensor reported an error. Lift your finger and restart setup.",
    "enroll-failed": "Enrollment could not be completed. Try again.",
    "verify-unknown-error": "Sensor reported an error during verification.",
}


def emit(payload):
    sys.stdout.write(json.dumps(payload, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def phase_for(completed, total):
    if total <= 1:
        return "center"
    if completed < max(1, round(total * 0.4)):
        return "center"
    if completed < max(2, round(total * 0.7)):
        return "edges"
    return "tip"


def connect():
    try:
        import dbus
        import dbus.mainloop.glib
        from gi.repository import GLib
    except ImportError as exc:
        emit({"ok": False, "event": "error", "code": "missing-deps", "message": f"Missing Python D-Bus modules: {exc}"})
        sys.exit(1)

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    try:
        path = dbus.Interface(bus.get_object(BUS, MGR), BUS + ".Manager").GetDefaultDevice()
    except dbus.DBusException as exc:
        emit({
            "ok": False,
            "event": "error",
            "code": "no-device",
            "message": f"No fingerprint sensor available ({exc.get_dbus_name()}).",
        })
        sys.exit(1)
    obj = bus.get_object(BUS, path)
    dev = dbus.Interface(obj, DEV_IF)
    props = dbus.Interface(obj, PROPS_IF)
    return dbus, GLib, bus, obj, dev, props


def list_fingers(dbus, dev):
    try:
        return [str(f) for f in dev.ListEnrolledFingers(USER)]
    except dbus.DBusException:
        return []


def claim_with_retry(dbus, dev):
    for attempt in range(8):
        try:
            dev.Claim(USER)
            return
        except dbus.DBusException as exc:
            if "AlreadyInUse" in str(exc.get_dbus_name()) and attempt < 7:
                time.sleep(0.15)
                continue
            raise


def cmd_status():
    dbus, _GLib, _bus, _obj, dev, props = connect()
    emit({
        "ok": True,
        "device": str(props.Get(DEV_IF, "name")),
        "scanType": str(props.Get(DEV_IF, "scan-type")),
        "stages": int(props.Get(DEV_IF, "num-enroll-stages")) or 10,
        "user": USER,
        "fingers": list_fingers(dbus, dev),
    })
    return 0


def cmd_delete(target):
    dbus, _GLib, _bus, _obj, dev, _props = connect()
    if target != "all" and target not in VALID_FINGERS:
        emit({"ok": False, "error": f"Invalid finger name: {target}"})
        return 1
    try:
        claim_with_retry(dbus, dev)
    except dbus.DBusException as exc:
        emit({"ok": False, "error": f"Sensor is busy ({exc.get_dbus_name()})."})
        return 1
    try:
        try:
            if target == "all":
                dev.DeleteEnrolledFingers2()
            else:
                dev.DeleteEnrolledFinger(target)
        except dbus.DBusException as exc:
            if "NoEnrolledPrints" not in str(exc.get_dbus_name()):
                emit({"ok": False, "error": exc.get_dbus_message() or exc.get_dbus_name()})
                return 1
        emit({"ok": True, "deleted": target, "fingers": list_fingers(dbus, dev)})
        return 0
    finally:
        try:
            dev.Release()
        except Exception:
            pass


def cmd_enroll(finger):
    if finger not in VALID_FINGERS:
        emit({"event": "error", "code": "invalid-finger", "message": f"Unsupported finger: {finger}"})
        return 1
    dbus, GLib, bus, obj, dev, props = connect()
    total = int(props.Get(DEV_IF, "num-enroll-stages")) or 10
    loop = GLib.MainLoop()
    state = {"code": 1, "completed": 0, "last": GLib.get_monotonic_time(), "stalled": False}

    def finish(code):
        state["code"] = code
        if loop.is_running():
            loop.quit()

    def on_status(result, done):
        res = str(result)
        is_done = bool(done)
        state["last"] = GLib.get_monotonic_time()
        state["stalled"] = False
        if res == "enroll-stage-passed":
            state["completed"] += 1
            emit({
                "event": "stage",
                "current": state["completed"],
                "total": total,
                "phase": phase_for(state["completed"], total),
                "done": is_done,
            })
        elif res == "enroll-completed":
            emit({"event": "completed", "finger": finger, "total": total})
            finish(0)
        elif res in RETRY_HINTS:
            emit({"event": "retry", "code": res, "hint": RETRY_HINTS[res]})
        else:
            emit({
                "event": "error",
                "code": res,
                "message": FATAL_HINTS.get(res, f"Enrollment failed ({res})."),
            })
            finish(1)

    def on_props(interface, changed, _invalidated):
        if interface != DEV_IF:
            return
        if "finger-present" in changed:
            state["last"] = GLib.get_monotonic_time()
            state["stalled"] = False
            emit({"event": "touch", "present": bool(changed["finger-present"])})

    def on_owner(name, _old, new):
        if name == BUS and not new:
            emit({"event": "error", "code": "daemon-exited", "message": "Fingerprint service stopped unexpectedly."})
            finish(2)

    def watchdog():
        if not state["stalled"] and (GLib.get_monotonic_time() - state["last"]) / 1e6 >= STALL_S:
            state["stalled"] = True
            emit({"event": "stall", "seconds": STALL_S})
        return True

    try:
        claim_with_retry(dbus, dev)
    except dbus.DBusException as exc:
        emit({"event": "error", "code": "busy", "message": f"Fingerprint sensor is in use ({exc.get_dbus_name()})."})
        return 1

    obj.connect_to_signal("EnrollStatus", on_status, dbus_interface=DEV_IF)
    obj.connect_to_signal("PropertiesChanged", on_props, dbus_interface=PROPS_IF)
    bus.add_signal_receiver(on_owner, "NameOwnerChanged", "org.freedesktop.DBus")
    for sig in (signal.SIGINT, signal.SIGTERM):
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, sig, lambda: finish(0) or False)

    try:
        dev.EnrollStart(finger)
        emit({
            "event": "ready",
            "finger": finger,
            "stages": total,
            "phase": phase_for(0, total),
            "device": str(props.Get(DEV_IF, "name")),
        })
        GLib.timeout_add_seconds(2, watchdog)
        loop.run()
    except dbus.DBusException as exc:
        emit({"event": "error", "code": "dbus", "message": exc.get_dbus_message() or exc.get_dbus_name()})
    finally:
        for fn in (dev.EnrollStop, dev.Release):
            try:
                fn()
            except Exception:
                pass
    return state["code"]


def cmd_verify():
    dbus, GLib, bus, obj, dev, _props = connect()
    enrolled = list_fingers(dbus, dev)
    if not enrolled:
        emit({"event": "error", "code": "none-enrolled", "message": "No fingerprints enrolled yet."})
        return 1

    loop = GLib.MainLoop()
    state = {"code": 0, "finger": enrolled[0], "rearm_id": None, "stopping": False}

    def cancel_rearm():
        if state["rearm_id"] is not None:
            try:
                GLib.source_remove(state["rearm_id"])
            except Exception:
                pass
            state["rearm_id"] = None

    def finish(code):
        state["stopping"] = True
        state["code"] = code
        cancel_rearm()
        if loop.is_running():
            loop.quit()

    def schedule_rearm(delay_ms):
        if state["stopping"]:
            return
        cancel_rearm()
        state["rearm_id"] = GLib.timeout_add(delay_ms, do_rearm)

    def do_rearm():
        state["rearm_id"] = None
        if state["stopping"]:
            return False
        for _ in range(5):
            try:
                dev.VerifyStart("any")
                emit({"event": "ready", "fingers": enrolled})
                return False
            except dbus.DBusException as exc:
                if "AlreadyInUse" in str(exc.get_dbus_name()):
                    try:
                        dev.VerifyStop()
                    except Exception:
                        pass
                    time.sleep(0.08)
                    continue
                emit({"event": "error", "code": "dbus", "message": exc.get_dbus_message() or exc.get_dbus_name()})
                finish(1)
                return False
        return False

    def on_finger(name):
        state["finger"] = str(name)

    def on_status(result, done):
        res = str(result)
        is_done = bool(done)
        if res == "verify-match":
            emit({"event": "match", "finger": state["finger"]})
            try:
                dev.VerifyStop()
            except Exception:
                pass
            schedule_rearm(900)
        elif res == "verify-no-match":
            emit({"event": "no-match"})
            try:
                dev.VerifyStop()
            except Exception:
                pass
            schedule_rearm(350)
        elif res in RETRY_HINTS:
            emit({"event": "retry", "code": res, "hint": RETRY_HINTS[res]})
            if is_done:
                try:
                    dev.VerifyStop()
                except Exception:
                    pass
                schedule_rearm(300)
        else:
            emit({"event": "error", "code": res, "message": FATAL_HINTS.get(res, f"Verify error ({res}).")})
            finish(1)

    def on_props(interface, changed, _invalidated):
        if interface == DEV_IF and "finger-present" in changed:
            emit({"event": "touch", "present": bool(changed["finger-present"])})

    def on_owner(name, _old, new):
        if name == BUS and not new:
            emit({"event": "error", "code": "daemon-exited", "message": "Fingerprint service stopped unexpectedly."})
            finish(2)

    try:
        claim_with_retry(dbus, dev)
    except dbus.DBusException as exc:
        emit({"event": "error", "code": "busy", "message": f"Fingerprint sensor is in use ({exc.get_dbus_name()})."})
        return 1

    obj.connect_to_signal("VerifyFingerSelected", on_finger, dbus_interface=DEV_IF)
    obj.connect_to_signal("VerifyStatus", on_status, dbus_interface=DEV_IF)
    obj.connect_to_signal("PropertiesChanged", on_props, dbus_interface=PROPS_IF)
    bus.add_signal_receiver(on_owner, "NameOwnerChanged", "org.freedesktop.DBus")
    for sig in (signal.SIGINT, signal.SIGTERM):
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, sig, lambda: finish(0) or False)

    try:
        dev.VerifyStart("any")
        emit({"event": "ready", "fingers": enrolled})
        loop.run()
    except dbus.DBusException as exc:
        emit({"event": "error", "code": "dbus", "message": exc.get_dbus_message() or exc.get_dbus_name()})
        state["code"] = 1
    finally:
        cancel_rearm()
        for fn in (dev.VerifyStop, dev.Release):
            try:
                fn()
            except Exception:
                pass
    return state["code"]


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "status":
        return cmd_status()
    if cmd == "enroll":
        return cmd_enroll(sys.argv[2] if len(sys.argv) > 2 else "right-index-finger")
    if cmd == "verify":
        return cmd_verify()
    if cmd == "delete":
        return cmd_delete(sys.argv[2] if len(sys.argv) > 2 else "all")
    emit({"ok": False, "error": f"Unknown command: {cmd}"})
    return 1


if __name__ == "__main__":
    sys.exit(main())
