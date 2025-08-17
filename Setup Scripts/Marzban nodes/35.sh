#!/usr/bin/env bash
set -Eeuo pipefail
log(){ echo -e "[ULOGD-NFCT-FLOW-FIX] $*"; }
die(){ echo -e "[ULOGD-NFCT-FLOW-FIX][ERR] $*" >&2; exit 1; }

CFG="/etc/ulogd.conf"
[ -f "$CFG" ] && cp -a "$CFG" "${CFG}.bak.$(date +%s)" || true

# 1) Doğru stack: NFCT -> PRINTFLOW -> LOGEMU
cat > "$CFG" <<'CONF'
[global]
logfile="/var/log/ulogd.log"
loglevel=3
plugin_dir="/usr/lib/x86_64-linux-gnu/ulogd"

# Gerekli pluginler
plugin="ulogd_inpflow_NFCT.so"
plugin="ulogd_filter_PRINTFLOW.so"
plugin="ulogd_output_LOGEMU.so"

# DOGRUSU: ct1:NFCT, print1:PRINTFLOW, emu1:LOGEMU
stack=ct1:NFCT,print1:PRINTFLOW,emu1:LOGEMU

[ct1]
pollinterval=1

# PRINTFLOW ek ayar gerektirmez ama bölüm tanımı opsiyoneldir.
[print1]

[emu1]
file="/var/log/ulogd_ct.log"
sync=1
CONF

# 2) İzinler
chown root:root /etc/ulogd.conf
chmod 644 /etc/ulogd.conf

install -d -o ulog -g ulog -m 755 /run/ulog || true
touch /var/log/ulogd.log
chown ulog:ulog /var/log/ulogd.log

touch /var/log/ulogd_ct.log
chown ulog:ulog /var/log/ulogd_ct.log

# Promtail JSON bekliyorsa, symlink verelim ki aynı path'ten toplasın
[ -e /var/log/ulogd_ct.json ] || ln -sf /var/log/ulogd_ct.log /var/log/ulogd_ct.json

# 3) Systemd override (daemon/pid yok; Type=simple)
install -d /etc/systemd/system/ulogd2.service.d
cat > /etc/systemd/system/ulogd2.service.d/override.conf <<'OVR'
[Service]
Type=simple
ExecStart=
ExecStart=/usr/sbin/ulogd -c /etc/ulogd.conf
PIDFile=
User=ulog
Group=ulog
OVR

systemctl daemon-reload
systemctl enable ulogd2 >/dev/null 2>&1 || true
systemctl restart ulogd2 || die "ulogd2 restart failed"
sleep 1
systemctl is-active --quiet ulogd2 || die "ulogd2 still not active"

log "OK: ulogd2 aktif ve NFCT→PRINTFLOW→LOGEMU zinciriyle çalışıyor."