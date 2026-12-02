#!/bin/bash
# Certbot deploy hook: copy the renewed certificate for the panel and restart it.
set -eu
SRC="${RENEWED_LINEAGE:-}"
[ -n "$SRC" ] || SRC="$(ls -d /etc/letsencrypt/live/*/ 2>/dev/null | grep -v README | head -n1)"
SRC="${SRC%/}"
[ -f "$SRC/fullchain.pem" ] || { echo "cert-deploy: no certificate in '$SRC'"; exit 1; }
install -d -m 750 -o mixbox -g mixbox /etc/mixbox/tls
install -m 640 -o mixbox -g mixbox "$SRC/fullchain.pem" /etc/mixbox/tls/fullchain.pem
install -m 600 -o mixbox -g mixbox "$SRC/privkey.pem" /etc/mixbox/tls/privkey.pem
systemctl try-restart mixbox-panel.service || true
