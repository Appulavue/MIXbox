#!/bin/bash
# MIXbox Server relay - started by MediaMTX when the stream is ready (runOnReady),
# stopped by MediaMTX when it ends. Copies the stream (no re-encoding) to the
# destination set from the MIXbox dock. MIT licence - github.com/Appulavue/mixbox
set -u

STREAM="${1:-${MTX_PATH:-live}}"
CONFIG_DIR="${MIXBOX_CONFIG_DIR:-/etc/mixbox}"
STATE_DIR="${MIXBOX_STATE_DIR:-/var/lib/mixbox}"
DEST="$CONFIG_DIR/destination.json"
STATUS="$STATE_DIR/relay.json"
LOG="$STATE_DIR/relay.log"

status() {  # state pid message
  printf '{"state":"%s","pid":%s,"since":%s,"message":"%s"}\n' "$1" "$2" "$(date +%s)" "$3" > "$STATUS.tmp" \
    && mv -f "$STATUS.tmp" "$STATUS"
}

# keep the log small
if [ -f "$LOG" ] && [ "$(stat -c %s "$LOG")" -gt 1000000 ]; then
  tail -c 200000 "$LOG" > "$LOG.tmp" && mv -f "$LOG.tmp" "$LOG"
fi

if [ ! -s "$DEST" ]; then
  status "no-destination" 0 "Set a destination and stream key in the MIXbox dock"
  sleep 10          # MediaMTX starts us again; check every 10 s
  exit 0
fi

# read URL and key without letting the shell interpret them
mapfile -t D < <(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d.get("url", "").rstrip("/")); print(d.get("key", ""))' "$DEST" 2>/dev/null)
URL="${D[0]:-}"
KEY="${D[1]:-}"
if [ -z "$URL" ] || [ -z "$KEY" ]; then
  status "error" 0 "Destination is incomplete"
  sleep 10
  exit 0
fi

echo "$(date '+%F %T') relay start -> ${URL}" >> "$LOG"
status "relaying" "$$" "Relaying to ${URL}"

# exec keeps the same PID, so the panel can see whether the relay is alive
exec ffmpeg -hide_banner -nostdin -loglevel warning \
  -rtsp_transport tcp -i "rtsp://127.0.0.1:8554/${STREAM}" \
  -c copy -f flv -flvflags no_duration_filesize \
  "${URL}/${KEY}" 2>> "$LOG"
