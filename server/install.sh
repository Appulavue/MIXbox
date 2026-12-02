#!/bin/bash
# =============================================================================
#  MIXbox Server installer  ·  by AppulaVue  ·  MIT licence
#  https://github.com/Appulavue/mixbox
#
#  On a fresh Ubuntu 24.04+ / Debian 12+ VPS, as root:
#     curl -fsSL https://raw.githubusercontent.com/Appulavue/mixbox/main/server/install.sh | sudo bash
#
#  Asks for a password and a stream ID, installs everything, and shows the
#  IP, port and stream ID to enter in MIXbox. Safe to run again (updates).
#
#  Without a terminal (e.g. a provider's startup script) set:
#     MIXBOX_PASSWORD=...  MIXBOX_STREAM_ID=...
# =============================================================================
set -euo pipefail

MIXBOX_VERSION="1.0.0"
REPO="${MIXBOX_REPO:-Appulavue/mixbox}"
BRANCH="${MIXBOX_BRANCH:-main}"
MEDIAMTX_VERSION="${MIXBOX_MEDIAMTX_VERSION:-v1.9.3}"
SRTLA_GIT="${MIXBOX_SRTLA_GIT:-https://github.com/BELABOX/srtla.git}"
SRTLA_PORT=5000
PREFIX=/opt/mixbox-server
APP="$PREFIX/app"
CONF=/etc/mixbox
STATE=/var/lib/mixbox
LOGFILE=/var/log/mixbox-install.log
CERT_NAME=mixbox-ip

UPDATE=0
for a in "$@"; do
  case "$a" in
    --update) UPDATE=1 ;;
    *) echo "Unknown option: $a"; exit 1 ;;
  esac
done

# ---------------------------------------------------------------- output ----
if [ -t 1 ]; then G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; B=$'\e[1m'; D=$'\e[2m'; N=$'\e[0m'
else G=""; Y=""; R=""; B=""; D=""; N=""; fi
TTY=""
if ( exec </dev/tty ) 2>/dev/null; then TTY=/dev/tty; fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%s!%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '\n%s✗ %s%s\n' "$R" "$*" "$N"; printf '  Full log: %s\n\n' "$LOGFILE"; exit 1; }
STEP=0; STEPS=7
step() { STEP=$((STEP+1)); printf '%-44s' "[$STEP/$STEPS] $*"; }
done_() { printf '%sdone%s\n' "$G" "$N"; }
run()  { "$@" >>"$LOGFILE" 2>&1; }      # quiet command, output to the log

trap 'echo; die "Installation stopped at step $STEP (line $LINENO)."' ERR

mkdir -p "$(dirname "$LOGFILE")"
echo "=== MIXbox Server install $(date -u) ===" >> "$LOGFILE"

# ---------------------------------------------------------------- banner ----
cat <<EOF

${G}${B}  ▲  MIXbox Server${N}  installer v${MIXBOX_VERSION}  ${D}· by AppulaVue${N}
  ${D}Bonded mobile streaming for OBS · github.com/${REPO}${N}

EOF

# ---------------------------------------------------------------- checks ----
[ "$(id -u)" -eq 0 ] || die "Please run as root:  curl -fsSL <url> | sudo bash"
. /etc/os-release
case "${ID}-${VERSION_ID}" in
  ubuntu-2[4-9].*|debian-1[2-9]) ;;
  *) die "Unsupported system: ${PRETTY_NAME:-$ID}. Use Ubuntu 24.04 (or newer) or Debian 12." ;;
esac
case "$(uname -m)" in
  x86_64)  MTX_ARCHES="linux_amd64" ;;
  aarch64) MTX_ARCHES="linux_arm64v8 linux_arm64" ;;
  *) die "Unsupported CPU type: $(uname -m) (needs x86_64 or arm64)." ;;
esac
CPUS=$(nproc); MEM=$(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 ))
ok "${PRETTY_NAME} · ${CPUS} vCPU · ${MEM} MB RAM"

# refuse to fight with something else already using our ports
port_owner() { ss -H "$1" -lnp "sport = :$2" 2>/dev/null | grep -o 'users:(("[^"]*"' | head -n1 | cut -d'"' -f2 || true; }
for check in "-u $SRTLA_PORT" "-t 443"; do
  set -- $check
  owner="$(port_owner "$1" "$2")"
  if [ -n "$owner" ] && [ "$owner" != "srtla_rec" -o ! -f "$CONF/config.json" ] && [ "$owner" != "python3" -o ! -f "$CONF/config.json" ]; then
    die "Port $2 is already used by '$owner'. Please install MIXbox Server on a fresh server."
  fi
done

# ---------------------------------------------------------------- inputs ----
EXISTING=0; [ -f "$CONF/config.json" ] && EXISTING=1
PASSWORD="${MIXBOX_PASSWORD:-}"
STREAM_ID="${MIXBOX_STREAM_ID:-}"

valid_pw()  { local p="$1"; [ ${#p} -ge 8 ] && [ ${#p} -le 64 ] && [[ ! "$p" =~ [[:space:]:\'\"\\] ]]; }
valid_sid() { [[ "$1" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; }

if [ "$EXISTING" -eq 1 ] && [ -z "$PASSWORD" ] && [ -z "$STREAM_ID" ]; then
  ok "Existing MIXbox Server found: keeping its password and stream ID (updating)"
else
  if [ -z "$PASSWORD" ]; then
    [ -n "$TTY" ] || die "No terminal to ask questions. Set MIXBOX_PASSWORD and MIXBOX_STREAM_ID."
    say ""
    while true; do
      printf '%sSet a server password%s (8+ characters, no spaces or colons): ' "$B" "$N" > "$TTY"
      read -rs PASSWORD < "$TTY"; printf '\n' > "$TTY"
      if ! valid_pw "$PASSWORD"; then
        say "${Y}  Use 8-64 characters, without spaces, colons, quotes or backslashes.${N}"; continue
      fi
      printf 'Repeat the password: ' > "$TTY"
      read -rs PW2 < "$TTY"; printf '\n' > "$TTY"
      [ "$PASSWORD" = "$PW2" ] && break
      say "${Y}  The passwords don't match. Try again.${N}"
    done
  fi
  valid_pw "$PASSWORD" || die "MIXBOX_PASSWORD: use 8-64 characters, no spaces, colons, quotes or backslashes."
  if [ -z "$STREAM_ID" ]; then
    [ -n "$TTY" ] || die "No terminal to ask questions. Set MIXBOX_STREAM_ID."
    while true; do
      printf '%sStream ID%s (letters, numbers, - and _, e.g. live): ' "$B" "$N" > "$TTY"
      read -r STREAM_ID < "$TTY"
      STREAM_ID="${STREAM_ID:-live}"
      valid_sid "$STREAM_ID" && break
      say "${Y}  Use 1-32 letters, numbers, - or _.${N}"
    done
  fi
  valid_sid "$STREAM_ID" || die "MIXBOX_STREAM_ID: use 1-32 letters, numbers, - or _."
  say ""
fi

# ------------------------------------------------------------ 1 packages ----
step "Installing packages"
export DEBIAN_FRONTEND=noninteractive
echo 'DPkg::Lock::Timeout "300";' > /etc/apt/apt.conf.d/99mixbox-lock-timeout
run apt-get update -y
run apt-get install -y --no-install-recommends \
  ca-certificates curl git build-essential cmake ffmpeg python3 python3-venv \
  ufw conntrack vnstat openssl iproute2 tar
run systemctl enable --now vnstat || true
done_

# -------------------------------------------------------- 2 srtla receiver ----
step "SRTLA receiver  (UDP $SRTLA_PORT)"
id -u mixbox >/dev/null 2>&1 || run useradd --system --home-dir "$STATE" --shell /usr/sbin/nologin mixbox
install -d -m 755 "$PREFIX" "$PREFIX/bin" "$PREFIX/src"
install -d -m 750 -o mixbox -g mixbox "$CONF" "$CONF/tls" "$STATE"
rm -rf "$PREFIX/src/srtla"
run git clone --depth 1 "$SRTLA_GIT" "$PREFIX/src/srtla"
(
  cd "$PREFIX/src/srtla"
  if [ -f Makefile ]; then
    make -j"$CPUS" srtla_rec || make -j"$CPUS"
  else
    cmake -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build -j"$CPUS"
  fi
) >>"$LOGFILE" 2>&1 || die "Building srtla_rec failed."
SRTLA_BIN="$(find "$PREFIX/src/srtla" -type f -name srtla_rec -perm -u+x | head -n1)"
[ -n "$SRTLA_BIN" ] || die "srtla_rec was not built."
install -m 755 "$SRTLA_BIN" "$PREFIX/bin/srtla_rec"
# newer forks use named options, the original BELABOX one uses positions
if "$PREFIX/bin/srtla_rec" --help 2>&1 | grep -q -- '--srtla_port'; then
  SRTLA_ARGS="--srtla_port $SRTLA_PORT --srt_hostname 127.0.0.1 --srt_port 8890"
else
  SRTLA_ARGS="$SRTLA_PORT 127.0.0.1 8890"
fi
done_

# ------------------------------------------------------------ 3 mediamtx ----
step "SRT server  (MediaMTX $MEDIAMTX_VERSION)"
TMP="$(mktemp -d)"
got=0
for arch in $MTX_ARCHES; do
  url="https://github.com/bluenviron/mediamtx/releases/download/${MEDIAMTX_VERSION}/mediamtx_${MEDIAMTX_VERSION}_${arch}.tar.gz"
  if curl -fsSL --retry 3 -o "$TMP/mtx.tgz" "$url" >>"$LOGFILE" 2>&1; then got=1; break; fi
done
[ "$got" -eq 1 ] || die "Could not download MediaMTX $MEDIAMTX_VERSION."
run tar -xzf "$TMP/mtx.tgz" -C "$TMP" mediamtx
install -m 755 "$TMP/mediamtx" "$PREFIX/bin/mediamtx"
rm -rf "$TMP"
done_

# --------------------------------------------------- 4 relay, probe, panel ----
step "Relay, stream probe and panel"
TMP="$(mktemp -d)"
if [ -n "${MIXBOX_SRC:-}" ] && [ -d "$MIXBOX_SRC/server/mixbox-server" ]; then
  cp -r "$MIXBOX_SRC/server/mixbox-server" "$TMP/app"
else
  run curl -fsSL --retry 3 -o "$TMP/repo.tgz" "https://codeload.github.com/${REPO}/tar.gz/refs/heads/${BRANCH}" \
    || die "Could not download MIXbox from github.com/${REPO}."
  run tar -xzf "$TMP/repo.tgz" -C "$TMP"
  src="$(find "$TMP" -maxdepth 3 -type d -path '*/server/mixbox-server' | head -n1)"
  [ -n "$src" ] || die "The download from github.com/${REPO} has no server/mixbox-server folder."
  cp -r "$src" "$TMP/app"
fi
rm -rf "$APP"
cp -r "$TMP/app" "$APP"
rm -rf "$TMP"
chown -R root:root "$APP"
chmod -R go-w "$APP"
chmod 755 "$APP"/*.sh "$APP/mixbox-server" "$APP/panel.py"
ln -sf "$APP/mixbox-server" /usr/local/bin/mixbox-server

PUBLIC_IP="$(curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || true)"
[ -n "$PUBLIC_IP" ] || PUBLIC_IP="$(curl -4 -fsS --max-time 6 https://ifconfig.me 2>/dev/null || true)"
[ -n "$PUBLIC_IP" ] || PUBLIC_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')"
[[ "$PUBLIC_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not find this server's public IPv4 address."

INIT_ARGS=(init --port "$SRTLA_PORT" --public-ip "$PUBLIC_IP")
[ -n "$STREAM_ID" ] && INIT_ARGS+=(--stream-id "$STREAM_ID")
runuser -u mixbox -- env MIXBOX_PASSWORD="$PASSWORD" python3 "$APP/panel.py" "${INIT_ARGS[@]}" >>"$LOGFILE" 2>&1 \
  || die "Writing the configuration failed."
unset PASSWORD PW2
done_

# ------------------------------------------------------------ 5 firewall ----
step "Firewall  (UDP $SRTLA_PORT, TCP 443, TCP 80)"
# keep SSH open: ports from sshd's own config (works with socket-activated ssh on Ubuntu 24.04)
SSH_PORTS="$( { sshd -T 2>/dev/null | awk '$1=="port"{print $2}'; \
                ss -H -tlnp 2>/dev/null | awk '/"sshd"/ {n=split($4,a,":"); print a[n]}'; } | sort -u || true)"
[ -n "$SSH_PORTS" ] || SSH_PORTS=22
for p in $SSH_PORTS; do run ufw allow "$p/tcp"; done
run ufw allow "$SRTLA_PORT/udp"
run ufw allow 443/tcp
run ufw allow 80/tcp          # only for the free certificate checks
run ufw --force enable
done_

# ---------------------------------------------------------- 6 services ----
step "Services"
unit() { cat > "/etc/systemd/system/$1.service"; }
HARDEN="NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes"

unit mixbox-mediamtx <<EOF
[Unit]
Description=MIXbox Server - SRT server (MediaMTX)
After=network-online.target
Wants=network-online.target

[Service]
User=mixbox
Group=mixbox
WorkingDirectory=$STATE
ExecStart=$PREFIX/bin/mediamtx $CONF/mediamtx.yml
Restart=always
RestartSec=2
ReadWritePaths=$STATE
$HARDEN

[Install]
WantedBy=multi-user.target
EOF

unit mixbox-srtla <<EOF
[Unit]
Description=MIXbox Server - SRTLA bonding receiver
After=network-online.target mixbox-mediamtx.service
Wants=network-online.target

[Service]
User=mixbox
Group=mixbox
ExecStart=$PREFIX/bin/srtla_rec $SRTLA_ARGS
Restart=always
RestartSec=2
$HARDEN

[Install]
WantedBy=multi-user.target
EOF

unit mixbox-panel <<EOF
[Unit]
Description=MIXbox Server - panel and API (HTTPS)
After=network-online.target mixbox-mediamtx.service

[Service]
User=mixbox
Group=mixbox
ExecStart=/usr/bin/python3 $APP/panel.py serve --port 443
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
Restart=always
RestartSec=2
ReadWritePaths=$CONF $STATE
$HARDEN

[Install]
WantedBy=multi-user.target
EOF

unit mixbox-stats <<EOF
[Unit]
Description=MIXbox Server - bonded link counter
After=network-online.target

[Service]
ExecStart=$APP/stats.sh $SRTLA_PORT
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

# self-signed certificate so the panel can start straight away
if [ ! -s "$CONF/tls/fullchain.pem" ]; then
  run openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 825 \
    -subj "/CN=$PUBLIC_IP" -addext "subjectAltName=IP:$PUBLIC_IP" \
    -keyout "$CONF/tls/privkey.pem" -out "$CONF/tls/fullchain.pem"
  chown mixbox:mixbox "$CONF/tls/"*.pem
  chmod 600 "$CONF/tls/privkey.pem"
fi

run systemctl daemon-reload
run systemctl enable mixbox-mediamtx mixbox-srtla mixbox-panel mixbox-stats
run systemctl restart mixbox-mediamtx mixbox-srtla mixbox-stats mixbox-panel
done_

# ----------------------------------------------------- 7 https certificate ----
step "Free HTTPS certificate for $PUBLIC_IP"
TLS_MODE="self-signed"
CB="$PREFIX/certbot/bin/certbot"
LIVE="/etc/letsencrypt/live/$CERT_NAME"
if [ "${MIXBOX_NO_LETSENCRYPT:-0}" != "1" ]; then
  if [ ! -x "$CB" ] || [ "$UPDATE" -eq 1 ]; then
    run python3 -m venv "$PREFIX/certbot" && run "$PREFIX/certbot/bin/pip" install --upgrade pip certbot || true
  fi
  # a certificate for an old IP (e.g. a rebuilt server) is replaced
  if [ -f "$LIVE/cert.pem" ] && ! openssl x509 -in "$LIVE/cert.pem" -noout -ext subjectAltName 2>/dev/null | grep -q "IP Address:$PUBLIC_IP"; then
    run "$CB" delete --non-interactive --cert-name "$CERT_NAME" || true
  fi
  if [ -x "$CB" ]; then
    if [ -f "$LIVE/cert.pem" ] || run "$CB" certonly --standalone --non-interactive --agree-tos \
         --register-unsafely-without-email --preferred-profile shortlived \
         --ip-address "$PUBLIC_IP" --cert-name "$CERT_NAME" \
         --deploy-hook "$APP/cert-deploy.sh"; then
      RC="/etc/letsencrypt/renewal/$CERT_NAME.conf"
      # 6-day certificates: renew when less than 3 days are left
      if [ -f "$RC" ] && ! grep -q '^renew_before_expiry' "$RC"; then
        sed -i '1i renew_before_expiry = 3 days' "$RC"
      fi
      RENEWED_LINEAGE="$LIVE" run "$APP/cert-deploy.sh" && TLS_MODE="letsencrypt"
      cat > /etc/systemd/system/mixbox-cert-renew.service <<EOF
[Unit]
Description=MIXbox Server - renew HTTPS certificate

[Service]
Type=oneshot
ExecStart=$CB renew --quiet
EOF
      cat > /etc/systemd/system/mixbox-cert-renew.timer <<'EOF'
[Unit]
Description=MIXbox Server - renew HTTPS certificate twice a day

[Timer]
OnCalendar=*-*-* 03,15:00:00
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
      run systemctl daemon-reload
      run systemctl enable --now mixbox-cert-renew.timer
    fi
  fi
fi
runuser -u mixbox -- python3 "$APP/panel.py" init --port "$SRTLA_PORT" --tls "$TLS_MODE" >>"$LOGFILE" 2>&1 || true
if [ "$TLS_MODE" = "letsencrypt" ]; then done_; else printf '%sself-signed%s\n' "$Y" "$N"; fi

# -------------------------------------------------------------- health ----
trap - ERR
healthy=1
for i in $(seq 1 15); do
  if ss -H -uln "sport = :$SRTLA_PORT" | grep -q . && curl -fsk --max-time 2 https://127.0.0.1/api/hello >/dev/null; then
    healthy=1; break
  fi
  healthy=0; sleep 1
done
for s in mixbox-mediamtx mixbox-srtla mixbox-panel mixbox-stats; do
  systemctl is-active --quiet "$s" || { warn "$s is not running (see: mixbox-server logs)"; healthy=0; }
done

SID_NOW="$(python3 -c 'import json;print(json.load(open("/etc/mixbox/config.json"))["stream_id"])')"
W=56
line() { printf '%s│%s %-*s%s│%s\n' "$G" "$N" $((W-2)) "$1" "$G" "$N"; }
echo
printf '%s┌%s┐%s\n' "$G" "$(printf '─%.0s' $(seq 1 $W))" "$N"
line "${B}MIXbox Server is ready${N}"
line ""
line "Server IP     $PUBLIC_IP"
line "Port          $SRTLA_PORT  (SRTLA, UDP)"
line "Stream ID     $SID_NOW"
line "Server panel  https://$PUBLIC_IP"
line ""
line "Enter the IP, port, stream ID and your password"
line "in MIXbox on your laptop."
printf '%s└%s┘%s\n' "$G" "$(printf '─%.0s' $(seq 1 $W))" "$N"
[ "$TLS_MODE" = "letsencrypt" ] || warn "Using a self-signed certificate: your browser will warn once. MIXbox retries the free certificate on: sudo mixbox-server update"
[ "$healthy" -eq 1 ] || warn "Some parts didn't start. Run: mixbox-server logs"
say "${D}Commands: mixbox-server status | logs | reset-password | update | uninstall${N}"
say "${D}Support the project: https://github.com/sponsors/Appulavue${N}"
echo
