# Önce eski container'ı durdurup silin
docker rm -f xrayr

# Ardından komutu tekrar çalıştırın
PANEL_URL="https://panel.yr5.net" \
API_KEY="5a547e4d7895d6b6af31473ac8186b528960984dd2088c50af5b4d2852d0d2ea747b8a2ce9212dc15617db0e88733c441bfcbbe1a3aaab30eb9dec43bf8df39c" \
NODE_ID=1 \
LISTEN_PORT=30001 PROTO=vless TRANSPORT=tcp CERT_MODE=none \
/bin/bash /root/node_xrayr.sh


# Ardından komutu tekrar çalıştırın
PANEL_URL="https://panel.yr5.net" \
API_KEY="5a547e4d7895d6b6af31473ac8186b528960984dd2088c50af5b4d2852d0d2ea747b8a2ce9212dc15617db0e88733c441bfcbbe1a3aaab30eb9dec43bf8df39c" \
NODE_ID=2 \
LISTEN_PORT=30002 PROTO=vless TRANSPORT=tcp CERT_MODE=none \
/bin/bash /root/node_xrayr.sh