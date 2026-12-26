#!/usr/bin/env bash
# Lightweight XFCE desktop for Ubuntu 24.04 Server (minimal) + xrdp remote access
# Intended for managing Rivendell (radio automation) from a desktop session.
#
# Usage:
#   chmod +x install-desktop.sh
#   sudo ./install-desktop.sh            # desktop + RDP + audio basics
#   sudo ./install-desktop.sh --no-rdp   # desktop only (local console / VM display)

set -euo pipefail

if [ "$EUID" -ne 0 ]; then
  echo "Please run with sudo:  sudo ./install-desktop.sh"
  exit 1
fi

WITH_RDP=1
[ "${1:-}" = "--no-rdp" ] && WITH_RDP=0

TARGET_USER="${SUDO_USER:-test}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"

if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
  echo "User '$TARGET_USER' not found or has no home directory."
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> Fixing any half-installed packages from earlier attempts"
dpkg --configure -a || true
apt-get -f install -y || true

echo "==> Updating package lists"
apt-get update

echo "==> Choosing LightDM as the login screen (avoids the GDM 'Failed to start session' problem)"
echo "lightdm shared/default-x-display-manager select lightdm" | debconf-set-selections

echo "==> Installing minimal XFCE desktop (no xfce4-goodies, no extras)"
apt-get install -y --no-install-recommends \
  xorg dbus-x11 \
  xfce4-session xfce4-panel xfce4-settings xfdesktop4 xfwm4 \
  xfce4-terminal thunar mousepad xfce4-notifyd \
  lightdm lightdm-gtk-greeter \
  adwaita-icon-theme gtk2-engines-pixbuf \
  policykit-1-gnome

echo "==> Installing audio basics (Rivendell uses ALSA or JACK)"
apt-get install -y --no-install-recommends \
  alsa-utils jackd2 qjackctl pavucontrol

if [ "$WITH_RDP" -eq 1 ]; then
  echo "==> Installing xrdp for remote desktop"
  apt-get install -y xrdp xorgxrdp
  adduser xrdp ssl-cert || true

  # Make xrdp start XFCE for the user
  echo "xfce4-session" > "$TARGET_HOME/.xsession"
  chown "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.xsession"
  chmod +x "$TARGET_HOME/.xsession"

  systemctl enable xrdp
  systemctl restart xrdp

  if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow 3389/tcp
  fi
fi

echo "==> Making sure the home folder is owned by $TARGET_USER"
chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME"
rm -f "$TARGET_HOME/.Xauthority" "$TARGET_HOME/.ICEauthority"

echo "==> Adding $TARGET_USER to audio and realtime groups"
usermod -aG audio,video "$TARGET_USER"

echo "==> Setting boot target to graphical and enabling LightDM"
systemctl set-default graphical.target
systemctl enable lightdm

cat <<EOF

Done.

Next steps:
  1. Reboot:            sudo reboot
  2. Connect:
       - RDP client to  <server-ip>:3389  (login as $TARGET_USER)
       - or at the local screen, choose "Xfce Session" in LightDM
  3. Do NOT stay logged in locally and via RDP as the same user at once.
  4. Install Rivendell afterwards (see its own installation docs).
     Rivendell also needs MariaDB/MySQL; its installer sets that up.

EOF
