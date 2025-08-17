# 1) ulogd.conf izinlerini düzelt (everyone-readable olmalı)
chown root:root /etc/ulogd.conf
chmod 644 /etc/ulogd.conf

# 2) Çalışma dizini ve log dosyaları ulog:ulog olsun
install -d -o ulog -g ulog -m 755 /run/ulog
touch /var/log/ulogd.log
chown ulog:ulog /var/log/ulogd.log

# JSON plugin yoktu; LOGEMU kullanıyoruz → dosya izinleri:
if grep -q 'ulogd_ct.log' /etc/ulogd.conf; then
  touch /var/log/ulogd_ct.log
  chown ulog:ulog /var/log/ulogd_ct.log
  # Promtail JSON dosyası bekliyorsa symlink:
  [ -e /var/log/ulogd_ct.json ] || ln -sf /var/log/ulogd_ct.log /var/log/ulogd_ct.json
else
  # JSON modu ise:
  touch /var/log/ulogd_ct.json
  chown ulog:ulog /var/log/ulogd_ct.json
fi

# 3) Systemd override dosyamızı tekrar yazıp emin olalım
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

# 4) Servisi temiz başlat
systemctl enable ulogd2 >/dev/null 2>&1 || true
systemctl restart ulogd2
sleep 1
systemctl status ulogd2 -n 30 --no-pager
