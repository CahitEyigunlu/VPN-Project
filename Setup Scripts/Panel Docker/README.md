
# yr5.net — Server 209 (Panel & Monitoring)

Separate Docker Compose files per service + installer.

## DNS
panel|grafana|prom|alert|portainer|pgadmin|metabase.yr5.net → 178.20.231.209

## Install
```bash
unzip yr5_209_panel_monitoring_full.zip
cd yr5_209_panel_monitoring_full
# .env zaten yr5.net için doldurulmuş
bash install_panel_monitoring.sh
```
