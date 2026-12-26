#!/usr/bin/env bash
#
# install-onair-ubuntu24.sh  (v2)
# One-shot setup on a fresh Ubuntu 24.04 machine:
#   Rivolution (Rivendell fork) + JACK/audio permissions + GlassCoder/GlassGui + Icecast
#   Target chain: Rivendell -> JACK -> GlassCoder -> Icecast -> Wirecast
#
# Usage:  sudo ./install-onair-ubuntu24.sh
#
# Optional environment variables:
#   RD_PASSWORD=...          password for the 'rd' user (prompted if not set)
#   HOSTNAME_RD=onair        Rivolution hostname
#   GATEWAY=192.168.29.1     network gateway (auto-detected from the IP if not set)
#   ICECAST_MOUNT=/air       Icecast mount point used by GlassGui / GlassCoder
#   ONAIR_HEADLESS_ENCODER=no  yes = also run an always-on GlassCoder service as 'rd'
#                              (then GlassGui defaults to ${ICECAST_MOUNT}-gui so they never clash)
#
# NOT removed or changed on purpose: pipewire / pipewire-jack. Rivolution depends on them.
# Removing them also removes Rivolution.
set -euo pipefail

HOSTNAME_RD="${HOSTNAME_RD:-onair}"
RD_USER="rd"
ICECAST_MOUNT="${ICECAST_MOUNT:-/air}"
ONAIR_HEADLESS_ENCODER="${ONAIR_HEADLESS_ENCODER:-no}"
INSTALLER_REPO="https://github.com/anjeleno/rivolution-unified-installer.git"
INSTALLER_DIR="/opt/rivolution-unified-installer"
CRED_FILE="/root/onair-credentials.txt"
LOG="/var/log/onair-install.log"
exec > >(tee -a "$LOG") 2>&1

step() { echo -e "\n==> $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root: sudo $0"
. /etc/os-release
[[ "${ID}" == "ubuntu" && "${VERSION_ID}" == 24.* ]] || die "Ubuntu 24.04 required (found: ${PRETTY_NAME})"

# --- 0. Passwords ------------------------------------------------------------
if [[ -z "${RD_PASSWORD:-}" ]]; then
  read -r -s -p "Choose a password for the '${RD_USER}' user: " RD_PASSWORD; echo
  [[ -n "$RD_PASSWORD" ]] || die "Password cannot be empty"
fi
rand() { openssl rand -hex 8 2>/dev/null || date +%s%N | sha256sum | cut -c1-16; }
ICECAST_SOURCE_PASSWORD="${ICECAST_SOURCE_PASSWORD:-$(rand)}"
ICECAST_ADMIN_PASSWORD="${ICECAST_ADMIN_PASSWORD:-$(rand)}"
ICECAST_RELAY_PASSWORD="$(rand)"

# --- 1. Network: make sure there is a working default route -----------------
step "Checking network"
IFACE="$(ip -o -4 route show to default 2>/dev/null | awk '{print $5; exit}')"
[[ -n "$IFACE" ]] || IFACE="$(ip -o -4 addr show scope global | awk '{print $2; exit}')"
IP4="$(ip -o -4 addr show dev "$IFACE" scope global | awk '{print $4}' | cut -d/ -f1 | head -1)"
GATEWAY="${GATEWAY:-$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}')}"
[[ -n "${GATEWAY}" ]] || GATEWAY="$(echo "$IP4" | awk -F. '{print $1"."$2"."$3".1"}')"

# Fix a netplan default route whose gateway is really a netmask (e.g. "255.255.255.0")
shopt -s nullglob
for f in /etc/netplan/*.yaml; do
  if grep -Eq 'via: *"?255\.[0-9.]+"?' "$f"; then
    echo "Fixing bad gateway in $f -> $GATEWAY"
    cp "$f" "/root/$(basename "$f").bak"
    sed -Ei "s|via: *\"?255\.[0-9.]+\"?|via: \"${GATEWAY}\"|" "$f"
    chmod 600 "$f"
    netplan apply || true
  fi
done
shopt -u nullglob

if ! ip route | grep -q '^default'; then
  echo "No default route; adding via ${GATEWAY} on ${IFACE}"
  ip route add default via "$GATEWAY" dev "$IFACE" || true
fi
ping -c2 -W3 github.com >/dev/null 2>&1 || die "No internet (cannot reach github.com). Check gateway (${GATEWAY}) and VM network mode, then re-run."

# --- 2. apt basics (wait for unattended-upgrades) ----------------------------
step "Preparing apt"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
echo 'DPkg::Lock::Timeout "900";' > /etc/apt/apt.conf.d/99-lock-timeout
while fuser /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock >/dev/null 2>&1; do
  echo "Waiting for another package process to finish..."; sleep 10
done
apt-get update
apt-get install -y git ansible curl python3 pipewire-bin ffmpeg

# --- 3. Rivolution via the unified installer --------------------------------
if dpkg -s rivolution >/dev/null 2>&1; then
  step "Rivolution already installed - skipping"
else
  step "Installing Rivolution (standalone, deb)"
  if [[ -d "$INSTALLER_DIR/.git" ]]; then git -C "$INSTALLER_DIR" pull --ff-only; else git clone "$INSTALLER_REPO" "$INSTALLER_DIR"; fi
  cd "$INSTALLER_DIR"; chmod +x configure.sh
  # Answers in prompt order: local, deb, latest tag, standalone, user, password,
  # no hardening, no tailscale, hostname
  if ! printf '%s\n' 2 1 "" 1 "$RD_USER" "$RD_PASSWORD" N N "$HOSTNAME_RD" | ./configure.sh; then
    die "Unattended Rivolution install failed. Run it by hand: cd $INSTALLER_DIR && sudo ./configure.sh
Answers: 2 (local), 1 (deb), blank, 1 (standalone), ${RD_USER}, <password>, N, N, ${HOSTNAME_RD}"
  fi
fi
dpkg -s rivolution >/dev/null 2>&1 || die "Rivolution is not installed after the installer ran."

# Protect against accidental removal (removing pipewire-jack also removes Rivolution)
apt-mark manual rivolution >/dev/null 2>&1 || true
apt-mark hold pipewire-jack >/dev/null 2>&1 || true

# --- 4. Users, groups, limits ------------------------------------------------
step "Configuring users and audio permissions"
# Every real desktop user (UID 1000+, with a login shell) can operate the station.
mapfile -t HUMANS < <(getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1}')
for u in "$RD_USER" "${HUMANS[@]}"; do id "$u" >/dev/null 2>&1 && usermod -aG audio "$u" || true; done
# New users created later with 'adduser' get the audio group automatically
if [[ -f /etc/adduser.conf ]]; then
  sed -Ei 's/^#?ADD_EXTRA_GROUPS=.*/ADD_EXTRA_GROUPS=1/' /etc/adduser.conf
  grep -q '^EXTRA_GROUPS=.*audio' /etc/adduser.conf || \
    { sed -Ei '/^#?EXTRA_GROUPS=/d' /etc/adduser.conf; echo 'EXTRA_GROUPS="audio"' >> /etc/adduser.conf; }
fi
printf '@audio - rtprio 95\n@audio - memlock unlimited\n' > /etc/security/limits.d/99-audio.conf

# --- 5. libjack must be PipeWire's (otherwise GlassCoder talks to a JACK that does not exist) ---
step "Installing GlassCoder and GlassGui"
apt-get install -y glasscoder glassgui
multiarch_dir="$(ls -d /usr/lib/*-linux-gnu 2>/dev/null | head -n1)"
pwconf="pipewire-jack-$(basename "$multiarch_dir").conf"
if [[ ! -e "/etc/ld.so.conf.d/00-$pwconf" && -e "/usr/share/doc/pipewire/examples/ld.so.conf.d/$pwconf" ]]; then
  cp "/usr/share/doc/pipewire/examples/ld.so.conf.d/$pwconf" "/etc/ld.so.conf.d/00-$pwconf"
fi
ldconfig
if ldd /usr/bin/glasscoder 2>/dev/null | grep -i 'libjack' | grep -q pipewire; then
  echo "OK: glasscoder uses PipeWire's libjack"
else
  echo "WARNING: glasscoder does not resolve libjack to PipeWire:"; ldd /usr/bin/glasscoder | grep -i jack || true
fi
if glasscoder --list-codecs 2>/dev/null | grep -qi mp3; then CODEC=mp3; else
  echo "WARNING: MP3 codec not offered by glasscoder; falling back to the first codec it lists"
  CODEC="$(glasscoder --list-codecs 2>/dev/null | awk 'NR==1{print tolower($1)}')"; CODEC="${CODEC:-mp3}"
fi

# --- 6. Icecast --------------------------------------------------------------
step "Installing and configuring Icecast"
echo "icecast2 icecast2/icecast-setup boolean false" | debconf-set-selections
apt-get install -y icecast2
XML=/etc/icecast2/icecast.xml
cp -n "$XML" "${XML}.orig"
sed -Ei "s|<source-password>[^<]*</source-password>|<source-password>${ICECAST_SOURCE_PASSWORD}</source-password>|" "$XML"
sed -Ei "s|<relay-password>[^<]*</relay-password>|<relay-password>${ICECAST_RELAY_PASSWORD}</relay-password>|" "$XML"
sed -Ei "s|<admin-password>[^<]*</admin-password>|<admin-password>${ICECAST_ADMIN_PASSWORD}</admin-password>|" "$XML"
sed -Ei "s|<sources>[0-9]+</sources>|<sources>20</sources>|" "$XML"
[[ -f /etc/default/icecast2 ]] && sed -Ei 's|^ENABLE=.*|ENABLE=true|' /etc/default/icecast2
systemctl enable icecast2
systemctl restart icecast2
sleep 2
if command -v ufw >/dev/null && ufw status | grep -q 'Status: active'; then ufw allow 8000/tcp || true; fi

# Quick proof that Icecast accepts a source with our password (5 s test tone)
if timeout 20 ffmpeg -loglevel error -re -f lavfi -i "sine=frequency=440:duration=4" -c:a libmp3lame -b:a 64k \
     -content_type audio/mpeg -f mp3 "icecast://source:${ICECAST_SOURCE_PASSWORD}@127.0.0.1:8000/onair-selftest"; then
  echo "OK: Icecast accepted a test source on /onair-selftest"
else
  echo "WARNING: Icecast self-test failed - check: systemctl status icecast2 ; tail /var/log/icecast2/error.log"
fi

umask 077
cat > "$CRED_FILE" <<EOF
rd user password:        ${RD_PASSWORD}
Icecast source user:     source
Icecast source password: ${ICECAST_SOURCE_PASSWORD}
Icecast admin user:      admin
Icecast admin password:  ${ICECAST_ADMIN_PASSWORD}
Icecast status page:     http://${IP4}:8000
Stream URL for Wirecast: http://${IP4}:8000${ICECAST_MOUNT}
EOF
umask 022

# --- 7. Shared audio graph: everything audio runs as 'rd' on /run/pipewire-system -----------
step "Setting up the shared JACK/PipeWire environment"

# (a) Let EVERY local user reach rd's PipeWire socket (default is rd-only, mode 755).
cat > /usr/local/bin/onair-pw-perms <<'EOF'
#!/bin/sh
D=/run/pipewire-system
i=0
while [ ! -S "$D/pipewire-0" ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i+1)); done
for s in "$D"/pipewire-0 "$D"/pipewire-0-manager; do [ -S "$s" ] && chmod 666 "$s"; done
exit 0
EOF
chmod 755 /usr/local/bin/onair-pw-perms
mkdir -p /etc/systemd/system/pipewire-system.service.d /etc/systemd/system/rivendell.service.d
cat > /etc/systemd/system/pipewire-system.service.d/onair.conf <<'EOF'
[Service]
UMask=0000
ExecStartPost=+/usr/local/bin/onair-pw-perms
EOF
# Rivendell (caed) must start after the PipeWire socket exists
cat > /etc/systemd/system/rivendell.service.d/onair-order.conf <<'EOF'
[Unit]
After=pipewire-system.service wireplumber-system.service
Wants=pipewire-system.service wireplumber-system.service
EOF

# (b) Environment wrapper + wrappers that make desktop tools use rd's audio graph automatically
cat > /usr/local/bin/rd-jack-env <<'EOF'
#!/bin/sh
# Run a command against Rivendell's system-wide PipeWire/JACK graph (owned by 'rd').
export PIPEWIRE_RUNTIME_DIR=/run/pipewire-system
export PIPEWIRE_REMOTE=pipewire-0
exec "$@"
EOF
chmod 755 /usr/local/bin/rd-jack-env
for t in glassgui glasscoder qjackctl; do
  real="/usr/bin/$t"; [[ -x "$real" ]] || continue
  printf '#!/bin/sh\n# Auto-generated: run %s on the Rivendell audio graph\nexec /usr/local/bin/rd-jack-env %s "$@"\n' "$t" "$real" > "/usr/local/bin/$t"
  chmod 755 "/usr/local/bin/$t"
done
# Menu entries: same desktop-file ID as the stock one, so the normal 'GlassGui' icon now works too
mkdir -p /usr/local/share/applications
if [[ -f /usr/share/applications/glassgui.desktop ]]; then
  sed 's|^Exec=.*|Exec=/usr/local/bin/glassgui|' /usr/share/applications/glassgui.desktop > /usr/local/share/applications/glassgui.desktop
else
  printf '[Desktop Entry]\nType=Application\nName=GlassGui\nExec=/usr/local/bin/glassgui\nIcon=audio-x-generic\nCategories=AudioVideo;Audio;\n' > /usr/local/share/applications/glassgui.desktop
fi
rm -f /usr/local/share/applications/glassgui-onair.desktop
cat > /usr/local/share/applications/qjackctl-onair.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=QjackCtl (Rivendell audio)
Comment=Patch ports on the Rivendell graph (do NOT press Start)
Exec=/usr/local/bin/rd-jack-env qjackctl
Icon=audio-x-generic
Categories=AudioVideo;Audio;
EOF
update-desktop-database /usr/local/share/applications 2>/dev/null || true

# (c) Auto-patching: Rivendell playout -> GlassCoder inputs.
#  - onair-linker (runs as rd) links within ~2 s whenever GlassCoder/GlassGui starts.
#  - the links are ALSO saved in Rivolution's patchbay.json. This is the key fix: rivapi
#    reconciles the graph every 30 s and DELETES every link that is not saved there,
#    which is why manual links never stayed and the GlassGui meters showed no signal.
cat > /usr/local/bin/onair-linker <<'EOF'
#!/bin/sh
export XDG_RUNTIME_DIR=/run/pipewire-system PIPEWIRE_RUNTIME_DIR=/run/pipewire-system PIPEWIRE_REMOTE=pipewire-0
while :; do
  OUT="$(pw-link -o 2>/dev/null)"; IN="$(pw-link -i 2>/dev/null)"
  for gc in $(printf '%s\n' "$IN" | grep -oE '^glasscoder[^:]*:input_1' | sed 's/:input_1$//'); do
    for p in $(printf '%s\n' "$OUT" | grep -E '^rivendell[^:]*:playout_[0-9]+L$'); do pw-link "$p" "$gc:input_1" >/dev/null 2>&1; done
    for p in $(printf '%s\n' "$OUT" | grep -E '^rivendell[^:]*:playout_[0-9]+R$'); do pw-link "$p" "$gc:input_2" >/dev/null 2>&1; done
  done
  sleep 2
done
EOF
chmod 755 /usr/local/bin/onair-linker
cat > /etc/systemd/system/onair-linker.service <<EOF
[Unit]
Description=Auto-connect Rivendell playout to GlassCoder inputs
After=pipewire-system.service wireplumber-system.service
Wants=pipewire-system.service

[Service]
User=${RD_USER}
ExecStart=/usr/local/bin/onair-linker
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

RD_HOME="$(getent passwd "$RD_USER" | cut -d: -f6)"
PB="$RD_HOME/etc/rivolution/patchbay.json"
install -d -o "$RD_USER" -g "$RD_USER" -m 755 "$(dirname "$PB")"
python3 - "$PB" <<'PY'
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p))
    if not isinstance(d, list): d = []
except Exception:
    d = []
have = {(l.get("Output"), l.get("Input")) for l in d}
for i in range(8):
    for side, port in (("L", 1), ("R", 2)):
        o, n = f"rivendell_0:playout_{i}{side}", f"glasscoder:input_{port}"
        if (o, n) not in have:
            d.append({"Output": o, "Input": n})
tmp = p + ".tmp"
json.dump(d, open(tmp, "w"), indent=2)
os.replace(tmp, p)
PY
chown "$RD_USER:$RD_USER" "$PB"

# (d) Credentials for the optional always-on encoder
mkdir -p /etc/glasscoder
cat > /etc/glasscoder/credentials <<EOF
[Credentials]
Username=source
Password=${ICECAST_SOURCE_PASSWORD}
EOF
chown -R "$RD_USER":"$RD_USER" /etc/glasscoder
chmod 700 /etc/glasscoder; chmod 600 /etc/glasscoder/credentials

# (e) Optional headless encoder service (runs as rd, survives reboots, no GUI needed)
GUI_MOUNT="${ICECAST_MOUNT}"
cat > /etc/systemd/system/glasscoder-onair.service <<EOF
[Unit]
Description=GlassCoder stream encoder (Rivendell -> Icecast)
After=rivendell.service icecast2.service pipewire-system.service network-online.target
Wants=rivendell.service icecast2.service

[Service]
User=${RD_USER}
Environment=XDG_RUNTIME_DIR=/run/pipewire-system
Environment=PIPEWIRE_RUNTIME_DIR=/run/pipewire-system
Environment=PIPEWIRE_REMOTE=pipewire-0
ExecStart=/usr/bin/glasscoder --audio-device=jack --audio-format=${CODEC} --audio-bitrate=128 --audio-channels=2 --audio-samplerate=48000 --server-type=icecast2 --server-url=http://127.0.0.1:8000${ICECAST_MOUNT} --credentials-file=/etc/glasscoder/credentials
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
if [[ "$ONAIR_HEADLESS_ENCODER" == "yes" ]]; then
  GUI_MOUNT="${ICECAST_MOUNT}-gui"
fi

# (f) GlassGui default configuration for rd, every existing user, and all future users
write_glassgui_conf() {   # $1=target dir (the .glassgui dir)  $2=owner (or empty)
  local d="$1" owner="$2" f
  install -d -m 700 "$d"
  f="$d/glassguirc"
  [[ -f "$f" ]] && cp -f "$f" "$f.bak"
  local u64 p64
  u64="$(printf '%s' source | base64)"; p64="$(printf '%s' "$ICECAST_SOURCE_PASSWORD" | base64)"
  cat > "$f" <<EOF
[GlassGui]
ServerType=icecast2
ServerLocation=http://127.0.0.1:8000${GUI_MOUNT}
ServerUsernameSecret=${u64}
ServerPasswordSecret=${p64}
ServerUsername=source
ServerPassword=${ICECAST_SOURCE_PASSWORD}
ServerUseIdentity=0
ServerSshIdentity=
ServerScriptDown=
ServerScriptUp=
ServerMaxConnections=-1
ServerNoDeletes=1
ServerPrecleanPublishPoint=0
MetadataPort=0
VerboseLogging=0
AudioFormat=${CODEC}
AudioSamplerate=48000
AudioChannels=2
AudioBitrate1=128
AudioDevice=jack
AlsaDevice=
FileName=
JackServerName=
JackClientName=glasscoder
JackGain=0
StreamName=On Air
StreamDescription=Rivendell on-air stream
StreamUrl=http://${IP4}:8000
StreamGenre=Various
StreamIcq=
StreamAim=
StreamIrc=
StreamTimestampOffset=0
EOF
  chmod 600 "$f"
  [[ -n "$owner" ]] && chown -R "$owner":"$(id -gn "$owner")" "$d"
  return 0
}
write_glassgui_conf /etc/skel/.glassgui ""
for u in "$RD_USER" "${HUMANS[@]}"; do
  h="$(getent passwd "$u" | cut -d: -f6)"
  [[ -n "$h" && -d "$h" ]] && write_glassgui_conf "$h/.glassgui" "$u"
done

# (g) Diagnostics
cat > /usr/local/bin/onair-doctor <<'EOF'
#!/bin/sh
export PIPEWIRE_RUNTIME_DIR=/run/pipewire-system PIPEWIRE_REMOTE=pipewire-0
echo "== services =="; systemctl is-active pipewire-system wireplumber-system rivendell icecast2 rivapi onair-linker glasscoder-onair 2>&1 | paste -sd' '
echo "== socket =="; ls -l /run/pipewire-system/ 2>&1
echo "== processes (user) =="; ps -eo user,pid,cmd | grep -E 'pipewire|wireplumber|caed|glasscoder|icecast' | grep -v grep
echo "== ports =="; pw-link -o 2>&1 | head -30; pw-link -i 2>&1 | grep -i glasscoder
echo "== links =="; pw-link -l 2>&1 | grep -iE -B1 -A1 'glasscoder|rivendell' | head -40
echo "== libjack used by glasscoder =="; ldd /usr/bin/glasscoder | grep -i jack
echo "== icecast =="; curl -s -o /dev/null -w "HTTP %{http_code}\n" http://127.0.0.1:8000/
EOF
chmod 755 /usr/local/bin/onair-doctor

# --- 8. Enable + start --------------------------------------------------------
step "Enabling services"
systemctl daemon-reload
systemctl enable onair-linker.service
if [[ "$ONAIR_HEADLESS_ENCODER" == "yes" ]]; then systemctl enable glasscoder-onair.service; else systemctl disable glasscoder-onair.service >/dev/null 2>&1 || true; fi
# Apply what can be applied without a reboot
/usr/local/bin/onair-pw-perms || true
systemctl restart onair-linker.service || true
[[ "$ONAIR_HEADLESS_ENCODER" == "yes" ]] && { systemctl restart glasscoder-onair.service || true; }

cat <<EOF

========================================================================
Done. Reboot now:  sudo reboot      (recommended; ensures correct start order)

Credentials: ${CRED_FILE}

Who runs what
  rd           : PipeWire, WirePlumber, Rivendell (caed...), rivapi, auto-linker$( [[ "$ONAIR_HEADLESS_ENCODER" == yes ]] && echo ", GlassCoder service")
  icecast2     : Icecast (its package's own account; works the same for every user)
  any user     : logs into the desktop, opens GlassGui / Rivolution tools and manages everything.
                 All users' tools automatically attach to rd's audio graph.

To stream with GlassGui (already configured for you):
  1. Applications -> GlassGui   (Server=Icecast2, 127.0.0.1:8000${GUI_MOUNT}, JACK, ${CODEC} 128k, stereo)
  2. RDAdmin: card 0 driver = JACK (the installer sets this), then play something in RDAirPlay.
  3. Press Start in GlassGui. Rivendell is patched to GlassCoder automatically within ~2 s;
     the meters move and the stream appears at  http://${IP4}:8000${GUI_MOUNT}
  4. Wirecast -> Web Stream: http://${IP4}:8000${GUI_MOUNT}

Troubleshooting:  onair-doctor
Never run: apt remove pipewire-jack / pipewire   (it removes Rivolution).
Log: ${LOG}
========================================================================
EOF
