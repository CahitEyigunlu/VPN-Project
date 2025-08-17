#!/usr/bin/env bash
set -Eeuo pipefail
log(){ echo -e "[ULOGD-SVCFIX] $*"; }
die(){ echo -e "[ULOGD-SVCFIX][ERR] $*" >&2; exit 1; }

# 0) Ortam hazırlığı: run ve log yolları + sahiplikler
install -d -o ulog -g ulog -m 755 /run/ulog || true
touch /var/log/ulogd.log
chown ulog:ulog /var/log/ulogd.log || true

# 1) JSON plugin var mı?
HAVE_JSON=""
PLUGIN_DIR="/usr/lib/x86_64-linux-gnu/ulogd"
for p in /usr/lib/x86_64-linux-gnu/ulogd/ulogd_output_JSON.so /usr/lib/ulogd/ulogd_output_JSON.so; do
  if [ -f "$p" ]; then
    HAVE_JSON="$p"
    PLUGIN_DIR="$(dirname "$p")"
    break
  fi
done

CFG="/etc/ulogd.conf"
cp -a "$CFG" "${CFG}.bak.$(date +%s)" 2>/dev/null || true

if [ -n "$HAVE_JSON" ]; then
  log "JSON plugin bulundu: $HAVE_JSON — JSON çıktısı ile yapılandırıyorum."
  cat > "$CFG" <<CONF
[global]
logfile="/var/log/ulogd.log"
loglevel=3
plugin_dir="$PLUGIN_DIR"

plugin="ulogd_inpflow_NFCT.so"
plugin="ulogd_output_JSON.so"

stack=ct1:NFCT,ct1_out:JSON

[ct1]
pollinterval=1

[ct1_out]
file="/var/log/ulogd_ct.json"
sync=1
CONF
  touch /var/log/ulogd_ct.json
  chown ulog:ulog /var/log/ulogd_ct.json || true
else
  log "JSON plugin yok — LOGEMU (metin) çıktısına geçiyorum."
  cat > "$CFG" <<'CONF'
[global]
logfile="/var/log/ulogd.log"
loglevel=3
plugin_dir="/usr/lib/x86_64-linux-gnu/ulogd"

plugin="ulogd_inpflow_NFCT.so"
plugin="ulogd_output_LOGEMU.so"

stack=ct1:NFCT,print1:LOGEMU

[ct1]
pollinterval=1

[print1]
file="/var/log/ulogd_ct.log"
sync=1
CONF
  touch /var/log/ulogd_ct.log
  chown ulog:ulog /var/log/ulogd_ct.log || true

  # Promtail JSON dosyasını bekliyorsa, aynı yere symlink verelim
  [ -e /var/log/ulogd_ct.json ] || ln -sf /var/log/ulogd_ct.log /var/log/ulogd_ct.json
fi

# 2) Systemd override: --daemon ve pidfile KAPALI (PID dosyası hatasını çözer)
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

# 3) Servisi başlat
systemctl enable ulogd2 || true
systemctl restart ulogd2 || die "ulogd2 restart failed"
sleep 1
systemctl is-active --quiet ulogd2 || die "ulogd2 still not active"

# 4) Promtail varsa dokunduralım (dosya/symlink güncellendi)
if systemctl is-enabled --quiet promtail 2>/dev/null; then
  systemctl restart promtail || true
fi

log "OK: ulogd2 aktif. Örnek kontroller:"
log "  systemctl status ulogd2 -n 20"
log "  tail -n 5 /var/log/ulogd_ct.json"
