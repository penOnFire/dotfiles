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

echo "[2/5] Configuring logind lid-close sleep even when docked via HDMI (/etc/systemd/logind.conf.d/fast-sleep.conf)..."
mkdir -p /etc/systemd/logind.conf.d
cat << 'EOF' > /etc/systemd/logind.conf.d/fast-sleep.conf
[Login]
HandleLidSwitch=suspend
HandleLidSwitchExternalPower=suspend
HandleLidSwitchDocked=suspend
LidSwitchIgnoreInhibited=yes
InhibitDelayMaxSec=2
HoldoffTimeoutSec=5s
EOF
systemctl reload systemd-logind

echo "[3/5] Disabling spurious i8042 (IRQ 1) s2idle wakeups (/etc/udev/rules.d/90-keyboard-wakeup.rules + sleep hook)..."
mkdir -p /etc/udev/rules.d
cat << 'EOF' > /etc/udev/rules.d/90-keyboard-wakeup.rules
ACTION=="add", SUBSYSTEM=="serio", DRIVERS=="atkbd", ATTR{power/wakeup}="disabled"
EOF
udevadm control --reload-rules
for p in /sys/devices/platform/i8042/serio*/power/wakeup; do
    [ -w "$p" ] && echo disabled > "$p"
done
mkdir -p /etc/systemd/system-sleep
cat << 'EOF' > /etc/systemd/system-sleep/disable-i8042-wake
#!/bin/sh
if [ "$1" = "pre" ]; then
    for p in /sys/devices/platform/i8042/serio*/power/wakeup; do
        [ -w "$p" ] && echo disabled > "$p"
    done
fi
EOF
chmod +x /etc/systemd/system-sleep/disable-i8042-wake

echo "[4/5] Removing pam_fprintd stall from /etc/pam.d/hyprlock (Touch ID runs via fprint-listener.py)..."
cat << 'EOF' > /etc/pam.d/hyprlock
# PAM configuration for MacLock password verification (Touch ID runs via fprint-listener.py)
@include common-auth
EOF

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
echo "    HandleLidSwitchDocked: $(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandleLidSwitchDocked)"
echo "    i8042 serio0 wakeup: $(cat /sys/devices/platform/i8042/serio0/power/wakeup 2>/dev/null || echo n/a)"
