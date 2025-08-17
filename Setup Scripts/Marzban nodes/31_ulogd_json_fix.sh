#!/usr/bin/env bash
set -Eeuo pipefail
log(){ echo -e "[ULOGD-FIX] $*"; }
die(){ echo -e "[ULOGD-FIX][ERR] $*" >&2; exit 1; }

# 1) JSON plugin var mı?
HAVE_JSON=""
for p in /usr/lib/x86_64-linux-gnu/ulogd/ulogd_output_JSON.so /usr/lib/ulogd/ulogd_output_JSON.so; do
  [ -f "$p" ] && HAVE_JSON="$p" && break
done

if [ -z "$HAVE_JSON" ]; then
  log "JSON plugin yok; paket arıyorum…"
  apt-get update -y
  # Olası paket adlarını tek tek dene (dağıtıma göre değişebiliyor)
  apt-get install -y --no-install-recommends \
    ulogd2 ulogd2-plugin-json ulogd2-json ulogd2-output-json libjson-c5 || true

  for p in /usr/lib/x86_64-linux-gnu/ulogd/ulogd_output_JSON.so /usr/lib/ulogd/ulogd_output_JSON.so; do
    [ -f "$p" ] && HAVE_JSON="$p" && break
  done
fi

CFG="/etc/ulogd.conf"
BACK="/etc/ulogd.conf.bak.$(date +%s)"
[ -f "$CFG" ] && cp -a "$CFG" "$BACK" || true

if [ -n "$HAVE_JSON" ]; then
  log "JSON plugin bulundu: $HAVE_JSON  → JSON konfigi yazıyorum."
  cat > "$CFG" <<'EOF'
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
  touch /var/log/ulogd_ct.json
  chmod 640 /var/log/ulogd_ct.json || true
  systemctl daemon-reload
  systemctl enable ulogd2
  systemctl restart ulogd2 || die "ulogd2 restart failed (JSON mode)"
  systemctl is-active --quiet ulogd2 || die "ulogd2 not active (JSON mode)"
  log "OK: ulogd2 JSON output ile çalışıyor."
  exit 0
fi

# 2) JSON hala yoksa → Alternatif B: LOGEMU'ya düş (metin), promtail aynı dosyayı okuyacak şekilde ayarlarız
log "JSON plugin bulunamadı. Alternatif B (LOGEMU metin çıkışı) etkinleştiriliyor."

cat > "$CFG" <<'EOF'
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
EOF

touch /var/log/ulogd_ct.log
chmod 640 /var/log/ulogd_ct.log || true

systemctl daemon-reload
systemctl enable ulogd2
systemctl restart ulogd2 || die "ulogd2 restart failed (LOGEMU mode)"
systemctl is-active --quiet ulogd2 || die "ulogd2 not active (LOGEMU mode)"
log "OK: ulogd2 LOGEMU metin çıkışı ile çalışıyor."

# Promtail ayarı JSON dosyasını bekliyor olabilir; varsa küçük bir link bırakıyoruz:
if [ -f /etc/promtail/config.yml ]; then
  # Eğer JSON dosyasını bekleyen job varsa, metin dosyasını aynı isimle symlinkle
  [ -e /var/log/ulogd_ct.json ] || ln -sf /var/log/ulogd_ct.log /var/log/ulogd_ct.json
  systemctl restart promtail || true
  log "Promtail yeniden başlatıldı (dosya linki ayarlandı)."
fi
