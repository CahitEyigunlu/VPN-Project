#!/usr/bin/env bash
set -Eeuo pipefail
echo "=== Xboard & Bağımlılıklar ==="
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | sed 's/^/  /'
echo

echo "=== Nginx ==="
systemctl is-active --quiet nginx && echo "nginx: active" || echo "nginx: inactive"
nginx -t 2>/dev/null | sed 's/^/  /' || true
echo

echo "=== HTTP smoke (lokal) ==="
curl -fsS -o /dev/null -w "  http://127.0.0.1:7001 -> %{http_code}\n" http://127.0.0.1:7001 || echo "  Ulaşılmıyor"
echo

if [[ -n "${1:-}" ]]; then
  dom="$1"
  echo "=== HTTPS smoke (domain) ==="
  curl -fsS -o /dev/null -w "  https://${dom} -> %{http_code}\n" "https://${dom}" || echo "  Ulaşılmıyor"
fi
