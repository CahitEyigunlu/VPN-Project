#!/usr/bin/env bash
set -Eeuo pipefail
PORT=7001
DOMAIN="${1:-}"   # ör: panel.yr5.net
echo "Panel (lokal):     http://127.0.0.1:${PORT}"
if [[ -n "$DOMAIN" ]]; then
  echo "Panel (domain):    https://${DOMAIN}"
fi
