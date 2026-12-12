#!/usr/bin/env bash
# ==============================================================================
# setup-sleep.sh - Configure fast Modern Standby (s2idle), lid-close sleep even
# when docked via HDMI, keyboard wake, Polkit suspend rule, and fast MacLock PAM.
# ==============================================================================
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "[-] Run with sudo: sudo bash $0" >&2
    exit 1
fi

echo "[1/5] Setting default suspend mode to s2idle (/etc/systemd/sleep.conf.d/s2idle.conf)..."
mkdir -p /etc/systemd/sleep.conf.d
cat << 'EOF' > /etc/systemd/sleep.conf.d/s2idle.conf
[Sleep]
MemorySleepMode=s2idle
EOF
if [ -w /sys/power/mem_sleep ]; then
    echo s2idle > /sys/power/mem_sleep
fi

echo "[2/5] Handing lid-close sleep to Hyprland (~/.local/bin/macshell-sleep) cleanly (/etc/systemd/logind.conf.d/fast-sleep.conf)..."
mkdir -p /etc/systemd/logind.conf.d
cat << 'EOF' > /etc/systemd/logind.conf.d/fast-sleep.conf
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
InhibitDelayMaxSec=2
HoldoffTimeoutSec=5s
EOF
systemctl reload systemd-logind

echo "[3/5] Configuring lid-aware i8042 keyboard wakeup (enabled when open, disabled while lid closed)..."
mkdir -p /etc/udev/rules.d
cat << 'EOF' > /etc/udev/rules.d/90-keyboard-wakeup.rules
ACTION=="add", SUBSYSTEM=="serio", DRIVERS=="atkbd", ATTR{power/wakeup}="enabled"
EOF
udevadm control --reload-rules
for p in /sys/devices/platform/i8042/serio*/power/wakeup; do
    [ -w "$p" ] && echo enabled > "$p"
done
mkdir -p /etc/systemd/system-sleep
cat << 'EOF' > /etc/systemd/system-sleep/disable-i8042-wake
#!/bin/sh
# Keep keyboard wake enabled for open-lid sleep (Apple Menu / idle),
# and disable it only while suspending with the lid closed (stops spurious IRQ 1 wakes).
set_i8042() {
    for p in /sys/devices/platform/i8042/serio*/power/wakeup; do
        [ -w "$p" ] && echo "$1" > "$p"
    done
}
case "$1" in
    pre)
        lid_closed=0
        if busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed 2>/dev/null | grep -q "true"; then
            lid_closed=1
        elif grep -qi "closed" /proc/acpi/button/lid/*/state 2>/dev/null; then
            lid_closed=1
        fi
        if [ "$lid_closed" = "1" ]; then
            set_i8042 disabled
        else
            set_i8042 enabled
        fi
        ;;
    post)
        set_i8042 enabled
        ;;
esac
EOF
chmod +x /etc/systemd/system-sleep/disable-i8042-wake

echo "[4/5] Checking /etc/pam.d/hyprlock (leaving untouched if already clean)..."
if grep -q pam_fprintd /etc/pam.d/hyprlock 2>/dev/null; then
    cat << 'EOF' > /etc/pam.d/hyprlock
# PAM configuration for MacLock password verification (Touch ID runs via fprint-listener.py)
@include common-auth
EOF
fi

echo "[5/5] Allowing sudo-group users to suspend past app inhibitors (/etc/polkit-1/rules.d/50-suspend.rules)..."
mkdir -p /etc/polkit-1/rules.d
cat << 'EOF' > /etc/polkit-1/rules.d/50-suspend.rules
/* Allow sudo-group users to suspend even when desktop apps hold a block inhibitor */
polkit.addRule(function(action, subject) {
    if ((action.id == "org.freedesktop.login1.suspend" ||
         action.id == "org.freedesktop.login1.suspend-multiple-sessions" ||
         action.id == "org.freedesktop.login1.suspend-ignore-inhibit") &&
        subject.isInGroup("sudo")) {
        return polkit.Result.YES;
    }
});
EOF
systemctl reload polkit 2>/dev/null || true

echo "[+] Done."
echo "    Active mem_sleep: $(cat /sys/power/mem_sleep)"
echo "    HandlePowerKey: $(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandlePowerKey)"
echo "    HandleLidSwitchDocked: $(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandleLidSwitchDocked)"
echo "    i8042 serio0 wakeup: $(cat /sys/devices/platform/i8042/serio0/power/wakeup 2>/dev/null || echo n/a)"
