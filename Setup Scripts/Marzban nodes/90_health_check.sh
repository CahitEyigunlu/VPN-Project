
#!/usr/bin/env bash
set -Eeuo pipefail
ok() { echo -e "[HEALTH][OK] $*"; }
warn() { echo -e "[HEALTH][WARN] $*" >&2; }
bad() { echo -e "[HEALTH][FAIL] $*" >&2; exit 1; }

check_service() {
  local svc="$1"
  systemctl is-active --quiet "$svc" && ok "Service $svc is active" || bad "Service $svc not active"
}

echo "=== HEALTH CHECK BEGIN $(date +'%F %T') ==="

check_service chrony
check_service nftables
check_service xray
check_service ulogd2
check_service promtail
check_service node_exporter

ss -lntp | grep -q ":10808" && ok "Xray inbound 10808 listening" || warn "Xray inbound 10808 not found"
nft list table inet spdnet_nat >/dev/null 2>&1 && ok "nftables NAT table present" || warn "nftables NAT table missing"

if [ -f /var/log/ulogd_ct.json ]; then
  MTIME=$(stat -c %Y /var/log/ulogd_ct.json)
  NOW=$(date +%s)
  AGE=$(( NOW - MTIME ))
  if [ "$AGE" -lt 600 ]; then
    ok "/var/log/ulogd_ct.json updated recently (${AGE}s)"
  else
    warn "/var/log/ulogd_ct.json not updated in last ${AGE}s"
  fi
else
  warn "/var/log/ulogd_ct.json does not exist"
fi

echo "=== HEALTH CHECK END ==="
