
# SPDNet — Traffic Node Installer (Ubuntu 22.04)

This package contains idempotent Bash scripts to prepare and instrument *traffic nodes* (Marzban/Xray, nftables, ulogd2, promtail, node_exporter). Each script exits on error and can be re-run safely after fixes.

## Contents
- `00_base_prep.sh` — Base OS prep (chrony, sysctl, UFW, nftables, limits)
- `10_nftables_policy.sh` — nftables NAT/policy skeleton
- `20_xray_install.sh` — Xray Core minimal install + service
- `30_ulogd_install.sh` — ulogd2 -> JSON flow logs
- `40_promtail_install.sh` — Promtail (push to Loki)
- `50_node_exporter_install.sh` — Prometheus Node Exporter
- `90_health_check.sh` — Post-install validation
- `check-per-user-ip-deps.sh` — (optional) environment/dependency auditor for per-session IP mapping
- `run_all.sh` — Helper to run all scripts in order

## Environment variables
Before running scripts **on each node**:

```bash
# Use that node's root password as MAIN_SECRET (as requested)
export MAIN_SECRET='YOUR_NODE_ROOT_PASSWORD'

# Panel & Monitoring server (Loki endpoint)
export LOKI_URL='http://178.20.231.209:3100'
```

## Usage
```bash
chmod +x *.sh
# (optional) dry-run dependency audit
./check-per-user-ip-deps.sh

# Install in order
./run_all.sh

# Re-run health check any time:
./90_health_check.sh
```

## Notes
- Scripts are idempotent and safe to re-run.
- Xray minimal config listens on 127.0.0.1:10808 for health; Marzban will later manage the real inbounds.
- nftables file lays a NAT skeleton; per-plan SNAT maps can be layered later.
- Promtail targets `${LOKI_URL}`. Ensure Loki is reachable from traffic nodes (firewall/routing).
