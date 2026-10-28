#!/usr/bin/env bash
# ==============================================================================
# install-mpvpaper.sh - Build and install mpvpaper for live video wallpapers
# ==============================================================================
set -euo pipefail

echo "[*] Installing mpv and build headers from Debian repositories..."
sudo apt update -qq
sudo apt install -y mpv libmpv-dev wayland-protocols libwayland-dev

TMP_DIR=$(mktemp -d /tmp/mpvpaper-XXXXXX)
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[*] Cloning mpvpaper..."
git clone --depth 1 https://github.com/GhostNaN/mpvpaper "$TMP_DIR/src"

echo "[*] Building mpvpaper..."
meson setup "$TMP_DIR/src/build" "$TMP_DIR/src"
ninja -C "$TMP_DIR/src/build"

echo "[*] Installing mpvpaper to /usr/local/bin..."
sudo install -m 755 "$TMP_DIR/src/build/mpvpaper" /usr/local/bin/mpvpaper

echo "====================================================================="
echo "[+] mpvpaper successfully installed to /usr/local/bin/mpvpaper!"
echo "    You can now set any .mp4/.webm video as a live wallpaper."
echo "====================================================================="
