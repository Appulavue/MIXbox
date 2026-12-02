#!/bin/bash
# MIXbox Server - counts bonded SRTLA links (runs as root because it reads the
# kernel's connection table). Writes /var/lib/mixbox/links.json every 5 s.
# A link counts as active if it sent a packet in the last ~10 seconds.
set -u
PORT="${1:-5000}"
STATE_DIR="${MIXBOX_STATE_DIR:-/var/lib/mixbox}"
OUT="$STATE_DIR/links.json"
# conntrack keeps an active UDP flow for 120 s (nf_conntrack_udp_timeout_stream);
# a remaining timeout above this threshold means "seen recently"
LIMIT=$(( $(cat /proc/sys/net/netfilter/nf_conntrack_udp_timeout_stream 2>/dev/null || echo 120) - 12 ))

while true; do
  n=$(conntrack -L -p udp --orig-port-dst "$PORT" 2>/dev/null \
      | awk -v lim="$LIMIT" '$3+0 >= lim { for (i=4;i<=NF;i++) if ($i ~ /^src=/) { s=$i; break }
                                           for (i=4;i<=NF;i++) if ($i ~ /^sport=/) { p=$i; break }
                                           print s, p }' \
      | sort -u | wc -l)
  printf '{"links":%d,"t":%d}\n' "$n" "$(date +%s)" > "$OUT.tmp" && mv -f "$OUT.tmp" "$OUT"
  chmod 644 "$OUT" 2>/dev/null
  sleep 5
done
