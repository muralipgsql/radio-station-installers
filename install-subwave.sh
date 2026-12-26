#!/usr/bin/env bash
# SUB/WAVE native installer for Ubuntu 24.04 (no Docker).
# Installs SUB/WAVE + Navidrome + Icecast-KH + nginx. SSL is not configured.
# Usage: sudo bash install-subwave.sh [--version v1.35.0] [--port 8090] [--navidrome-port 4533] [--navidrome-version v0.x.y]
# Ports are asked interactively if not given. Safe to re-run: music, data and credentials are kept.
set -Eeuo pipefail
trap 'echo "ERROR: line $LINENO: $BASH_COMMAND" >&2' ERR

VERSION=v1.35.0
PORT=""
ND_PORT=""
ND_VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION=${2:?}; shift 2 ;;
    --port)    PORT=${2:?}; shift 2 ;;
    --navidrome-port)    ND_PORT=${2:?}; shift 2 ;;
    --navidrome-version) ND_VERSION=${2:?}; shift 2 ;;
    -h|--help) sed -n 2,5p "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done
[[ $VERSION == v* ]] || VERSION="v$VERSION"

BASE=/opt/subwave
APP=$BASE/app
STATE=/var/sub-wave            # radio.liq's default state path
HOMEDIR=/var/lib/subwave
LOGDIR=/var/log/subwave
ENVFILE=/etc/subwave/subwave.env
CREDS=/etc/subwave/credentials
SAVED=/etc/subwave/install.conf
MUSIC=/srv/music
KH_TAG=icecast-2.4.0-kh22
LIQ_MIN=2.4.6
SERVICES="subwave-web subwave-controller subwave-broadcast subwave-router"

log() { echo -e "\n\033[1;32m==> $*\033[0m"; }
die() { echo "ERROR: $*" >&2; exit 1; }
fetch() { # url destination
  [ -s "$2" ] && return 0
  curl -fL --retry 5 --retry-delay 5 -o "$2.part" "$1"
  mv "$2.part" "$2"
}

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
# subshell: os-release defines VERSION, which would overwrite ours
( . /etc/os-release; [ "$ID" = ubuntu ] && [ "$VERSION_ID" = 24.04 ] ) || die "this script targets Ubuntu 24.04"
case "$(dpkg --print-architecture)" in
  amd64) NODE_ARCH=x64;   PIPER_ARCH=x86_64 ;;
  arm64) NODE_ARCH=arm64; PIPER_ARCH=aarch64 ;;
  *) die "unsupported architecture" ;;
esac
saved() { sed -n "s/^$1=//p" $SAVED 2>/dev/null || true; }
ask_port() { # variable label default
  local v=${!1}
  if [ -z "$v" ]; then
    if [ -t 0 ]; then read -rp "$2 port [$3]: " v; fi
    v=${v:-$3}
  fi
  [[ $v =~ ^[1-9][0-9]{0,4}$ ]] && [ "$v" -le 65535 ] || die "invalid port: $v"
  case $v in 22|7700|7701|7702|1234|4534) die "port $v is reserved" ;; esac
  printf -v "$1" '%s' "$v"
}
OLD_PORT=$(saved PORT); OLD_ND_PORT=$(saved ND_PORT)
ask_port PORT    "SUB/WAVE web"  "${OLD_PORT:-8090}"
ask_port ND_PORT "Navidrome web" "${OLD_ND_PORT:-4533}"
[ "$PORT" != "$ND_PORT" ] || die "the two ports must differ"

log "Installing system packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update
HAD_NGINX=0; command -v nginx >/dev/null && HAD_NGINX=1
apt-get install -y --no-install-recommends \
  curl ca-certificates git wget tar xz-utils openssl iproute2 nginx \
  build-essential autoconf automake libtool pkg-config \
  libxml2-dev libxslt1-dev libogg-dev libvorbis-dev libtheora-dev libspeex-dev \
  libssl-dev libcurl4-openssl-dev \
  python3 python3-venv python3-dev espeak-ng libsndfile1 ffmpeg ufw logrotate
# A freshly installed nginx should not occupy port 80
if [ "$HAD_NGINX" -eq 0 ]; then rm -f /etc/nginx/sites-enabled/default; systemctl restart nginx; fi

systemctl stop $SERVICES 2>/dev/null || true
for p in 7700 7701 7702 1234 4534; do
  if ss -Hltn "sport = :$p" | grep -q .; then die "internal port $p is already in use (check: ss -ltnp)"; fi
done
OWNER=$(ss -Hltnp "sport = :$PORT" || true)
if [ -n "$OWNER" ] && ! { echo "$OWNER" | grep -q nginx && grep -qs "listen $PORT;" /etc/nginx/sites-available/subwave; }; then
  die "port $PORT is already in use; choose another with --port"
fi

OWNER=$(ss -Hltnp "sport = :$ND_PORT" || true)
if [ -n "$OWNER" ] && ! echo "$OWNER" | grep -q navidrome; then die "port $ND_PORT is already in use"; fi

log "Installing Navidrome"
mkdir -p $BASE/dl /etc/subwave $MUSIC
[ -n "$ND_VERSION" ] || ND_VERSION=$(saved ND_VERSION)
if [ -z "$ND_VERSION" ]; then
  ND_VERSION=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/navidrome/navidrome/releases/latest)
  ND_VERSION=${ND_VERSION##*/}
fi
ND_VERSION=${ND_VERSION#v}
[[ $ND_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "could not determine Navidrome version; use --navidrome-version"
ND_DEB=navidrome_${ND_VERSION}_linux_$(dpkg --print-architecture).deb
fetch "https://github.com/navidrome/navidrome/releases/download/v$ND_VERSION/$ND_DEB" $BASE/dl/$ND_DEB
apt-get install -y -o Dpkg::Options::=--force-confold $BASE/dl/$ND_DEB
cat > /etc/navidrome/navidrome.toml <<TOML
DataFolder = "/var/lib/navidrome"
MusicFolder = "$MUSIC"
Address = "0.0.0.0"
Port = $ND_PORT
ScanSchedule = "@every 15m"
TOML
chmod 755 $MUSIC
chown -R navidrome:navidrome /var/lib/navidrome
[ -f /etc/systemd/system/navidrome.service ] || [ -f /lib/systemd/system/navidrome.service ] ||
  navidrome service install --user navidrome --working-directory /var/lib/navidrome --configfile /etc/navidrome/navidrome.toml
systemctl daemon-reload
systemctl enable navidrome
systemctl restart navidrome
printf 'PORT=%s\nND_PORT=%s\nND_VERSION=%s\n' "$PORT" "$ND_PORT" "$ND_VERSION" > $SAVED

log "Installing Liquidsoap >= $LIQ_MIN (official repository; Ubuntu's 2.2.4 is too old)"
liq_ok() {
  command -v liquidsoap >/dev/null &&
  dpkg --compare-versions "$(dpkg-query -W -f='${Version}' liquidsoap 2>/dev/null | sed 's/^[0-9]*://')" ge "$LIQ_MIN"
}
if ! liq_ok; then
  tmp=$(mktemp)
  curl -fsSL https://repo.liquidsoap.info/setup.sh -o "$tmp"
  sh "$tmp" --channel "v$LIQ_MIN"
  rm -f "$tmp"
  apt-get update
  apt-get install -y liquidsoap
  liq_ok || die "Liquidsoap >= $LIQ_MIN not installed; check: apt-cache policy liquidsoap"
fi
systemctl disable --now liquidsoap 2>/dev/null || true

log "Creating user and directories"
id subwave >/dev/null 2>&1 || useradd --system --user-group --home-dir $HOMEDIR --shell /usr/sbin/nologin subwave
mkdir -p $BASE/{etc,dl,piper-voices,kokoro/models} $STATE/router/{plugins,data} $HOMEDIR/icecast $LOGDIR /etc/subwave

# Private Icecast-KH: leaves any Icecast already on this server untouched
if [ ! -x $BASE/icecast/bin/icecast ]; then
  log "Building Icecast-KH ($KH_TAG)"
  rm -rf $BASE/build-icecast
  git clone --depth 1 --branch $KH_TAG https://github.com/karlheyes/icecast-kh.git $BASE/build-icecast
  ( cd $BASE/build-icecast
    CFLAGS="-O2 -fcommon -Wno-error=incompatible-pointer-types" ./configure --prefix=$BASE/icecast
    make -j"$(nproc)"
    make install )
  rm -rf $BASE/build-icecast
fi

# Icecast-KH does not ship the JSON status page SUB/WAVE reads; take it from upstream Icecast
WEBROOT=$BASE/icecast/share/icecast/web
if [ ! -s $WEBROOT/status-json.xsl ] || [ ! -s $WEBROOT/xml2json.xslt ]; then
  rm -rf $BASE/build-status
  git clone --depth 1 --branch v2.4.4 https://github.com/xiph/Icecast-Server.git $BASE/build-status
  install -m 644 $BASE/build-status/web/status-json.xsl $BASE/build-status/web/xml2json.xslt $WEBROOT/
  rm -rf $BASE/build-status
fi

log "Installing private Node.js 24 (system Node is not changed)"
SUMS=$(curl -fsSL https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt)
NODE_FILE=$(echo "$SUMS" | awk -v a="linux-$NODE_ARCH.tar.xz" 'index($2,a){print $2; exit}')
[ -n "$NODE_FILE" ] || die "could not determine Node.js download"
fetch "https://nodejs.org/dist/latest-v24.x/$NODE_FILE" "$BASE/dl/$NODE_FILE"
( cd $BASE/dl && echo "$SUMS" | grep " $NODE_FILE\$" | sha256sum -c - )
rm -rf $BASE/node && mkdir -p $BASE/node
tar -xJf "$BASE/dl/$NODE_FILE" -C $BASE/node --strip-components=1
export PATH=$BASE/node/bin:$PATH

log "Installing Piper voice engine"
fetch "https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_linux_${PIPER_ARCH}.tar.gz" $BASE/dl/piper.tar.gz
[ -x $BASE/piper/piper ] || tar -xzf $BASE/dl/piper.tar.gz -C $BASE
HF=https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/alan/medium
fetch $HF/en_GB-alan-medium.onnx      $BASE/piper-voices/en_GB-alan-medium.onnx
fetch $HF/en_GB-alan-medium.onnx.json $BASE/piper-voices/en_GB-alan-medium.onnx.json

log "Installing Kokoro voice engine (optional; failure is not fatal)"
KREL=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
if ! ( set -e
  [ -x $BASE/kokoro/venv/bin/python ] || python3 -m venv $BASE/kokoro/venv
  $BASE/kokoro/venv/bin/pip install --no-cache-dir --upgrade pip
  $BASE/kokoro/venv/bin/pip install --no-cache-dir kokoro-onnx==0.5.0 soundfile==0.12.1 misaki==0.9.4 \
    pyopenjtalk-plus==0.4.1.post10 cn2an==0.5.24 jieba==0.42.1 ordered-set==4.1.0 pypinyin==0.55.0 pypinyin-dict==0.9.0
  fetch $KREL/kokoro-v1.0.onnx $BASE/kokoro/models/kokoro-v1.0.onnx
  fetch $KREL/voices-v1.0.bin  $BASE/kokoro/models/voices-v1.0.bin ); then
  echo "WARNING: Kokoro install failed; Piper will be used" >&2
  rm -rf $BASE/kokoro/venv
fi

log "Installing audio analyzer (BPM, key, loudness)"
[ -x $BASE/analyzer/bin/python ] || python3 -m venv $BASE/analyzer
$BASE/analyzer/bin/pip install --no-cache-dir --upgrade pip
$BASE/analyzer/bin/pip install --no-cache-dir librosa==0.11.0 soundfile==0.14.0 pyloudnorm==0.2.0

log "Downloading SUB/WAVE $VERSION"
rm -rf $APP.new
git clone --depth 1 --branch "$VERSION" https://github.com/perminder-klair/subwave.git $APP.new

log "Building controller, router and web player (needs about 4 GB RAM+swap)"
( cd $APP.new/controller && npm ci --omit=dev --no-audit --no-fund )
( cd $APP.new/router     && npm ci --omit=dev --no-audit --no-fund )
( cd $APP.new/web
  npm ci --no-audit --no-fund
  NEXT_TELEMETRY_DISABLED=1 SUBWAVE_BUILD_VERSION="$VERSION" NODE_OPTIONS=--max-old-space-size=3072 npm run build
  cp -r .next/static .next/standalone/.next/static
  cp -r public content .next/standalone/ )

rm -rf $APP.old
[ -d $APP ] && mv $APP $APP.old
mv $APP.new $APP

log "Adapting the container files for a native install"
patch_file() { # file old new : fails loudly if upstream changed
  grep -qF -- "$2" "$1" || die "expected text '$2' not found in $1 (upstream changed in $VERSION)"
  local old new
  old=$(printf '%s' "$2" | sed 's/[][\.*^$|]/\\&/g')
  new=$(printf '%s' "$3" | sed 's/[\&|]/\\&/g')
  sed -i "s|$old|$new|g" "$1"
}
EP=$BASE/etc/broadcast.sh
LIQ=$BASE/etc/radio.liq
TPL=$HOMEDIR/icecast/icecast.xml.template
cp $APP/docker/broadcast-entrypoint.sh $EP
cp $APP/liquidsoap/radio.liq $LIQ
cp $APP/docker/icecast.xml.template $TPL

patch_file $EP '/etc/icecast2/' "$HOMEDIR/icecast/"
patch_file $EP 'RADIO_LIQ=/etc/liquidsoap/radio.liq' "RADIO_LIQ=$LIQ"
patch_file $EP '/var/log/liquidsoap' "$LOGDIR"
patch_file $EP 'sudo -E -u icecast2 icecast2 -n' "$BASE/icecast/bin/icecast"

patch_file $LIQ '/var/log/liquidsoap/radio.log' "$LOGDIR/radio.log"
patch_file $LIQ '"/sounds/' "\"$APP/sounds/"
patch_file $LIQ 'settings.server.telnet.bind_addr := "0.0.0.0"' 'settings.server.telnet.bind_addr := "127.0.0.1"'

patch_file $TPL '<port>7702</port>' '<port>7702</port><bind-address>127.0.0.1</bind-address>'
patch_file $TPL '/usr/share/icecast2' "$BASE/icecast/share/icecast"
patch_file $TPL '/var/log/icecast2' "$LOGDIR"
patch_file $TPL '/var/run/icecast2/icecast.pid' "$HOMEDIR/icecast/icecast.pid"

log "Writing configuration"
if [ ! -f $CREDS ]; then
  ( umask 077; printf 'ADMIN_USER=admin\nADMIN_PASS=%s\n' "$(openssl rand -hex 16)" > $CREDS )
fi
if ! grep -q '^NAVIDROME_PASS=' $CREDS; then
  printf 'NAVIDROME_USER=admin\nNAVIDROME_PASS=%s\n' "$(openssl rand -hex 16)" >> $CREDS
fi
ND_USER=$(sed -n 's/^NAVIDROME_USER=//p' $CREDS)
ND_PASS=$(sed -n 's/^NAVIDROME_PASS=//p' $CREDS)
if [ ! -f $ENVFILE ]; then
  ( umask 077
    { cat $CREDS
      cat <<CFG
NODE_ENV=production
TZ=Asia/Kolkata
# Public URL, e.g. https://radio.example.com (restart services after editing)
SITE_URL=
STATE_DIR=$STATE
SOUNDS_DIR=$APP/sounds
LIQUIDSOAP_HOST=127.0.0.1
ICECAST_STATUS_URL=http://127.0.0.1:7702/status-json.xsl
ICECAST_ADMIN_URL=http://127.0.0.1:7702/admin/listclients
ICECAST_TRUSTED_PROXY_IPS=127.0.0.1
LISTENER_AUTH_URL=http://127.0.0.1:7701/listener-auth
MUSIC_ROUTER_URL=http://127.0.0.1:4534
ROUTER_UID=$(id -u subwave)
ROUTER_GID=$(id -g subwave)
PIPER_BIN=$BASE/piper/piper
PIPER_VOICE=$BASE/piper-voices/en_GB-alan-medium.onnx
PIPER_VOICE_CONFIG=$BASE/piper-voices/en_GB-alan-medium.onnx.json
KOKORO_PYTHON=$BASE/kokoro/venv/bin/python
KOKORO_WORKER=$APP/controller/scripts/kokoro_worker.py
KOKORO_MODEL=$BASE/kokoro/models/kokoro-v1.0.onnx
KOKORO_VOICES=$BASE/kokoro/models/voices-v1.0.bin
ANALYZE_PYTHON=$BASE/analyzer/bin/python
ANALYZE_WORKER=$APP/controller/scripts/analyze_worker.py
NUMBA_CACHE_DIR=$HOMEDIR/numba
CFG
    } > $ENVFILE )
fi

set_env() { # key value
  sed -i "/^$1=/d" $ENVFILE
  printf '%s=%s\n' "$1" "$2" >> $ENVFILE
}
set_env NAVIDROME_URL  "http://127.0.0.1:$ND_PORT"
set_env NAVIDROME_USER "$ND_USER"
set_env NAVIDROME_PASS "$ND_PASS"

log "Creating the Navidrome admin account"
ND_API=http://127.0.0.1:$ND_PORT
for _ in $(seq 1 60); do curl -fs -o /dev/null $ND_API/ping && break; sleep 2; done
BODY=$(printf '{"username":"%s","password":"%s"}' "$ND_USER" "$ND_PASS")
curl -s -o /dev/null -H 'Content-Type: application/json' -d "$BODY" $ND_API/auth/createAdmin || true
curl -fs -o /dev/null -H 'Content-Type: application/json' -d "$BODY" $ND_API/auth/login ||
  die "Navidrome login failed; if you created an account by hand, put it in $CREDS and re-run (journalctl -u navidrome)"

chown -R subwave:subwave $STATE $HOMEDIR $LOGDIR
chmod 1777 $STATE
chown -R subwave:subwave $APP/web/.next/standalone/.next
chmod 755 $EP; chmod 644 $LIQ

unit() { # name description workdir command extra-lines
  cat > /etc/systemd/system/$1.service <<UNIT
[Unit]
Description=$2
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
User=subwave
Group=subwave
WorkingDirectory=$3
Environment=HOME=$HOMEDIR
Environment=PATH=$BASE/node/bin:/usr/local/bin:/usr/bin:/bin
$5
ExecStart=$4
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
}
unit subwave-broadcast "SUB/WAVE Icecast-KH + Liquidsoap" $HOMEDIR "/bin/bash $EP" "EnvironmentFile=$ENVFILE"
unit subwave-router "SUB/WAVE music router" $APP/router "$APP/router/node_modules/.bin/tsx src/server.ts" \
"Environment=NODE_ENV=production PORT=4534 ROUTER_HOST=127.0.0.1 ROUTER_DIR=$STATE/router"
unit subwave-controller "SUB/WAVE controller (AI DJ)" $APP/controller "$APP/controller/node_modules/.bin/tsx src/server.ts" \
"EnvironmentFile=$ENVFILE
Environment=PORT=7701"
unit subwave-web "SUB/WAVE web player" $APP/web/.next/standalone "$BASE/node/bin/node server.js" \
"EnvironmentFile=$ENVFILE
Environment=PORT=7700 HOSTNAME=127.0.0.1 CONTROLLER_INTERNAL_URL=http://127.0.0.1:7701 NEXT_TELEMETRY_DISABLED=1"

log "Configuring nginx on port $PORT"
cat > /etc/nginx/sites-available/subwave <<'NGX'
# "Is this request from the station's own player?" (suppresses the browser login popup)
map "$arg_auth|$http_sec_fetch_dest|$http_sec_fetch_site" $sw_player {
    default                              0;
    "~^[^|]+\|"                          1;
    "~^\|(audio|video)\|same-origin$"    1;
}
map $http_x_forwarded_proto $sw_proto { default http; https https; }

server {
    listen __PORT__;
    listen [::]:__PORT__;
    server_name _;
    client_max_body_size 200m;
    absolute_redirect off;

    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $sw_proto;

    location ~ ^/stream\.(mp3|opus|flac|aac)$ {
        error_page 418 = @stream_player;
        if ($sw_player) { return 418; }
        proxy_pass http://127.0.0.1:7702;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header Cookie "";
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_redirect ~^http://(.*)$ $sw_proto://$1;
    }
    location @stream_player {
        proxy_pass http://127.0.0.1:7702;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header Cookie "";
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_hide_header WWW-Authenticate;
        proxy_redirect ~^http://(.*)$ $sw_proto://$1;
    }

    # Internal Icecast callback: never public
    location ~* ^/api/listener-auth { return 404; }

    location /api/ {
        proxy_pass http://127.0.0.1:7701/;
        proxy_buffering off;
        proxy_read_timeout 1h;
    }
    location ~ ^/listen\.(pls|m3u)$ { proxy_pass http://127.0.0.1:7701; }
    location / {
        proxy_pass http://127.0.0.1:7700;
    }
}
NGX
sed -i "s/__PORT__/$PORT/g" /etc/nginx/sites-available/subwave
ln -sf /etc/nginx/sites-available/subwave /etc/nginx/sites-enabled/subwave
nginx -t
systemctl enable nginx
systemctl restart nginx

cat > /etc/logrotate.d/subwave <<ROT
$LOGDIR/*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    copytruncate
    su subwave subwave
}
ROT

log "Configuring the firewall"
SSH_PORTS=$( { sshd -T 2>/dev/null | awk '$1=="port"{print $2}'; ss -Hltnp | awk '/"sshd"/{n=split($4,a,":"); print a[n]}'; } | sort -u)
for p in ${SSH_PORTS:-22} 80 443 "$PORT" "$ND_PORT"; do ufw allow "$p/tcp"; done
ufw --force enable

log "Checking the mixer script"
runuser -u subwave -- env HOME=$HOMEDIR SUBWAVE_STATE_DIR=$STATE ICECAST_HOST=127.0.0.1 ICECAST_SOURCE_PASSWORD=check \
  liquidsoap --check $LIQ || die "liquidsoap rejected radio.liq"

log "Starting services"
systemctl daemon-reload
systemctl enable $SERVICES
for s in subwave-broadcast subwave-router subwave-controller subwave-web; do systemctl restart $s; done

wait_http() {
  for _ in $(seq 1 60); do curl -fsS -o /dev/null "$1" && return 0; sleep 2; done
  return 1
}
FAIL=0
wait_http http://127.0.0.1:7702/status-json.xsl || { echo "FAIL: icecast (journalctl -u subwave-broadcast)"; FAIL=1; }
wait_http http://127.0.0.1:7701/health          || { echo "FAIL: controller (journalctl -u subwave-controller)"; FAIL=1; }
wait_http "http://127.0.0.1:$PORT/api/health"   || { echo "FAIL: nginx -> controller"; FAIL=1; }
wait_http "http://127.0.0.1:$PORT/onboarding"   || { echo "FAIL: web player (journalctl -u subwave-web)"; FAIL=1; }
for s in $SERVICES; do systemctl is-active --quiet $s || { echo "FAIL: $s is not running"; FAIL=1; }; done
[ $FAIL -eq 0 ] || die "installation finished with failures (see above)"

IP=$(hostname -I | awk '{print $1}')
log "SUB/WAVE $VERSION installed"
cat <<DONE
Navidrome    : http://$IP:$ND_PORT
Music folder : $MUSIC   (copy your songs here)
Setup wizard : http://$IP:$PORT/onboarding
Player       : http://$IP:$PORT/listen
Logins       : sudo cat $CREDS
Settings     : $ENVFILE
Station data : $STATE   (back this up)
Logs         : journalctl -u subwave-controller -f ; $LOGDIR/
DONE
