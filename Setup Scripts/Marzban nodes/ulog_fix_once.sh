
#!/usr/bin/env bash
set -Eeuo pipefail
log(){ echo -e "[ULOGD-FIX] $*"; }
die(){ echo -e "[ULOGD-FIX][ERR] $*" >&2; exit 1; }

CFG="/etc/ulogd.conf"
[ -f "$CFG" ] && cp -a "$CFG" "${CFG}.bak.$(date +%s)" || true

# Konfig: doğru pluginler ve doğru sıra
cat > "$CFG" <<'CONF'
[global]
logfile="/var/log/ulogd.log"
loglevel=3
plugin_dir="/usr/lib/x86_64-linux-gnu/ulogd"

# Gerekli eklentiler
plugin="ulogd_inpflow_NFCT.so"
plugin="ulogd_filter_IP2STR.so"
plugin="ulogd_filter_PRINTFLOW.so"
plugin="ulogd_output_LOGEMU.so"

# Doğru stack sırası:
#  NFCT (ham conntrack alanları) → IP2STR (IP'leri .str alanlarına çevirir)
#  → PRINTFLOW (flow alanlarını derler) → LOGEMU (dosyaya yazar)
stack=ct1:NFCT,ip2str1:IP2STR,print1:PRINTFLOW,emu1:LOGEMU

[ct1]
pollinterval=1

[ip2str1]
# varsayılanlar yeterli

[print1]
# varsayılanlar yeterli

[emu1]
file="/var/log/ulogd_ct.log"
sync=1
CONF

# İzinler
chown root:root "$CFG"; chmod 644 "$CFG"
install -d -o ulog -g ulog -m 755 /run/ulog || true
touch /var/log/ulogd.log /var/log/ulogd_ct.log
chown ulog:ulog /var/log/ulogd.log /var/log/ulogd_ct.log

# Promtail JSON path'i bekliyorsa symlink
[ -e /var/log/ulogd_ct.json ] || ln -sf /var/log/ulogd_ct.log /var/log/ulogd_ct.json

# Systemd override: daemon/pid yok; simple mod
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

log "OK: ulogd2 aktif (NFCT→IP2STR→PRINTFLOW→LOGEMU)."
