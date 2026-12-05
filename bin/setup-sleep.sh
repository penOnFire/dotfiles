#!/usr/bin/env bash
# ==============================================================================
# setup-sleep.sh - Configure fast Modern Standby (s2idle), cap sleep inhibitor
# delays on lid close, and remove the pam_fprintd stall on MacLock passwords.
# ==============================================================================
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "[-] Run with sudo: sudo bash $0" >&2
    exit 1
fi

echo "[1/4] Setting default suspend mode to s2idle (/etc/systemd/sleep.conf.d/s2idle.conf)..."
mkdir -p /etc/systemd/sleep.conf.d
cat << 'EOF' > /etc/systemd/sleep.conf.d/s2idle.conf
[Sleep]
MemorySleepMode=s2idle
EOF
if [ -w /sys/power/mem_sleep ]; then
    echo s2idle > /sys/power/mem_sleep
fi

echo "[2/4] Capping sleep inhibitor delay on lid close (/etc/systemd/logind.conf.d/fast-sleep.conf)..."
mkdir -p /etc/systemd/logind.conf.d
cat << 'EOF' > /etc/systemd/logind.conf.d/fast-sleep.conf
[Login]
HandleLidSwitch=suspend
HandleLidSwitchExternalPower=suspend
HandleLidSwitchDocked=suspend
InhibitDelayMaxSec=2
HoldoffTimeoutSec=5s
EOF
systemctl kill -s HUP systemd-logind 2>/dev/null || true

echo "[3/4] Enabling built-in keyboard wakeup (/etc/udev/rules.d/90-keyboard-wakeup.rules)..."
mkdir -p /etc/udev/rules.d
cat << 'EOF' > /etc/udev/rules.d/90-keyboard-wakeup.rules
ACTION=="add", SUBSYSTEM=="serio", DRIVERS=="atkbd", ATTR{power/wakeup}="enabled"
EOF
udevadm control --reload-rules
if [ -w /sys/devices/platform/i8042/serio0/power/wakeup ]; then
    echo enabled > /sys/devices/platform/i8042/serio0/power/wakeup
fi

echo "[4/4] Removing pam_fprintd stall from /etc/pam.d/hyprlock (Touch ID runs via fprint-listener.py)..."
cat << 'EOF' > /etc/pam.d/hyprlock
# PAM configuration for MacLock password verification (Touch ID runs via fprint-listener.py)
@include common-auth
EOF

echo "[+] Done. Active mem_sleep: $(cat /sys/power/mem_sleep)"
