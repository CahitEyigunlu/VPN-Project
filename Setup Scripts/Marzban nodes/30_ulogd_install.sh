
#!/usr/bin/env bash
set -Eeuo pipefail
log() { echo -e "[ULOGD][$(date +'%F %T')] $*"; }
die() { echo "[ULOGD][ERROR] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Run as root."

if ! dpkg -s ulogd2 >/dev/null 2>&1; then
  apt-get update -y || die "apt update failed"
  apt-get install -y ulogd2 || die "ulogd2 install failed"
else
  log "ulogd2 already installed."
fi

CFG="/etc/ulogd.conf"
BACK="/etc/ulogd.conf.bak.spdnet"
[ -f "${BACK}" ] || cp -a "${CFG}" "${BACK}"

log "Configure ulogd2 (NFCT -> JSON)"
cat > "${CFG}" <<'EOF'
[global]
logfile="/var/log/ulogd.log"
loglevel=3
plugin_dir="/usr/lib/x86_64-linux-gnu/ulogd"

plugin="ulogd_inpflow_NFCT.so"
plugin="ulogd_output_JSON.so"

stack=ct1:NFCT,ct1_out:JSON

[ct1]
pollinterval=1

[ct1_out]
file="/var/log/ulogd_ct.json"
sync=1
EOF

systemctl enable ulogd2 || die "enable ulogd2 failed"
systemctl restart ulogd2 || die "restart ulogd2 failed"
touch /var/log/ulogd_ct.json || die "cannot write /var/log/ulogd_ct.json"
log "ulogd2 configured."
