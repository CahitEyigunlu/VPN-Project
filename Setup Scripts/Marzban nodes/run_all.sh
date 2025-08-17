#!/usr/bin/env bash
# run_all.sh — Trafik node tam kurulum sırası (Ubuntu 22.04)
# Sıra: base → nft → xray → ulogd → promtail → node_exporter → health → (opsiyonel) marzban.sh
set -Eeuo pipefail

# ---- Helpers ----
red(){ echo -e "\e[31m$*\e[0m"; }
grn(){ echo -e "\e[32m$*\e[0m"; }
ylw(){ echo -e "\e[33m$*\e[0m"; }

need_root() {
  if [ "$(id -u)" -ne 0 ]; then
    red "[FATAL] Lütfen root olarak çalıştırın."; exit 1
  fi
}

require_env() {
  local var="$1"
  if [ -z "${!var:-}" ]; then
    red "[FATAL] $var değişkeni set edilmemiş."
    echo "Örnek:"
    echo "  export MAIN_SECRET='BU_SUNUCUNUN_ROOT_SIFRESI'"
    echo "  export LOKI_URL='http://178.20.231.209:3100'"
    exit 1
  fi
}

run_step() {
  local script="$1"
  if [ ! -x "$script" ]; then
    if [ -f "$script" ]; then
      chmod +x "$script"
    else
      red "[FATAL] Adım dosyası yok: $script"; exit 1
    fi
  fi
  ylw ">>> Çalıştırılıyor: $script"
  if ! bash "$script"; then
    red "[ERROR] Adım HATA ile bitti: $script"
    red "Düzeltip tekrar bu scripti çalıştırabilirsiniz."
    exit 1
  fi
  grn "✔ Başarılı: $script"
}

# ---- Başlangıç kontrolleri ----
need_root
require_env MAIN_SECRET
require_env LOKI_URL

ylw "=== SPDNet Trafik Node Kurulumu Başlıyor ==="
ylw "LOKI_URL=${LOKI_URL}"
ylw "MAIN_SECRET (kısaltılmış)=${MAIN_SECRET:0:4}********"

# ---- Sıralı Kurulum ----
# Adım dosyalarının varlığını kontrol et
for step in ./00_base_prep.sh ./10_nftables_policy.sh ./20_xray_install.sh ./30_ulogd_install.sh ./40_promtail_install.sh ./50_node_exporter_install.sh; do
  if [ ! -f "$step" ]; then
    red "[FATAL] Gerekli adım dosyası eksik: $step"
    exit 1
  fi
done

# 00: Temel hazırlık
run_step ./00_base_prep.sh

# 10: nftables NAT/policy
run_step ./10_nftables_policy.sh

# 20: Xray (health amaçlı minimal)
run_step ./20_xray_install.sh

# 30: ulogd2 (DOĞRU zincir: NFCT→IP2STR→PRINTFLOW→LOGEMU)
# Not: Paketler/izinler/override bu adımda halledilir.
run_step ./30_ulogd_install.sh

# 40: Promtail (Loki'ye push)
run_step ./40_promtail_install.sh

# 50: Node Exporter
run_step ./50_node_exporter_install.sh

# 90: Sağlık kontrolü
ylw ">>> Sağlık kontrolü çalıştırılıyor"
if bash ./90_health_check.sh; then
  grn "✔ Health check tamam."
else
  red "Health check bazı FAIL/WARN verdi. Yukarıdaki çıktıya göre düzeltip tekrar çalıştırın."
  exit 1
fi

# ---- Opsiyonel: Marzban node entegrasyonu ----
# Aynı dizinde marzban.sh varsa çalıştırırız (ör: Marzban node register / systemd servis başlatma).
if [ -f ./marzban.sh ]; then
  if [ ! -x ./marzban.sh ]; then chmod +x ./marzban.sh; fi
  ylw ">>> marzban.sh bulundu, çalıştırılıyor…"
  if ./marzban.sh; then
    grn "✔ marzban.sh başarıyla tamamlandı."
  else
    red "[WARN] marzban.sh hata ile döndü. Lütfen çıktıyı kontrol edin."
    exit 1
  fi
else
  ylw "[INFO] marzban.sh bulunamadı. Marzban node/panel entegrasyonu daha sonra yapılabilir."
fi

grn "=== Tüm adımlar başarıyla tamamlandı. ==="
echo
echo "Notlar:"
echo "- ulogd akışı için gerçek trafik oluşması gerekir; trafik yoksa ulogd_ct.json geç güncellenebilir."
echo "- Loki/Grafana tarafı (178.20.231.209) hazır olunca Promtail logları görünür."
