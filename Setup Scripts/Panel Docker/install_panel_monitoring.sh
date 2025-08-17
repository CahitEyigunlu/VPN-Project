#!/usr/bin/env bash
# install_panel_monitoring.sh — yr5.net (server 209)
# Hardened version: error trapping, installs missing deps, fixes network and YAML,
# validates compose, brings services up, and fixes Grafana permissions automatically.

set -Eeuo pipefail

red(){ echo -e "\e[31m$*\e[0m"; }
grn(){ echo -e "\e[32m$*\e[0m"; }
ylw(){ echo -e "\e[33m$*\e[0m"; }

need_root(){ [ "$(id -u)" -eq 0 ] || { red "[FATAL] please run as root"; exit 1; }; }
require_file(){ local f="$1"; [ -f "$f" ] || { red "[FATAL] required file missing: $f"; exit 1; }; }

# docker compose command wrapper (plugin or legacy binary)
dcmd() {
  # $1 => compose file, rest => subcommand/args (e.g., config / up -d)
  local compose_file="$1"
  shift || true
  if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    docker compose --env-file .env -f "$compose_file" "$@"
  elif command -v docker-compose >/dev/null 2>&1; then
    docker-compose -f "$compose_file" "$@"
  else
    red "[FATAL] Docker Compose not found."
    exit 1
  fi
}

# compose validation
compose_check(){
  local f="$1"
  if ! dcmd "$f" config >/dev/null 2>&1; then
    red "[ERROR] compose validation failed: $f"
    dcmd "$f" config || true
    exit 1
  fi
}

# wait for container to be running, otherwise dump logs and exit
wait_for_container(){
  local name="$1" file="$2" max_wait="${3:-30}" i=0 state=""
  while :; do
    state="$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null || true)"
    if [ "$state" = "running" ]; then
      grn "[OK] ${name} is running."
      return 0
    fi
    if [ "$state" = "exited" ] || [ "$i" -ge "$max_wait" ]; then
      red "[ERROR] ${name} state: ${state:-unknown}. Dumping logs..."
      echo "----- docker ps -----"
      docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
      echo "----- docker logs (${name}) (last 200 lines) -----"
      docker logs --tail 200 "$name" || true
      echo "----- compose logs (${file}) (last 200 lines) -----"
      dcmd "$file" logs --no-color --tail 200 || true
      exit 1
    fi
    i=$((i+1)); sleep 1
  done
}

# bring up a single compose file and verify service is running
compose_up(){
  local f="$1" name="$2"
  # DO NOT use --remove-orphans here; we bring services from separate files.
  ylw "docker compose -f $f up -d"
  dcmd "$f" up -d
  wait_for_container "$name" "$f" 30
}

# ensure ${CORE_NET} -> core_net; ensure top-level 'networks.core_net.external: true' exists
fix_yml_network_keys(){
  local files="traefik.yml loki.yml promtail.yml prometheus.yml alertmanager.yml grafana.yml marzban.yml portainer.yml pgadmin.yml metabase.yml"
  for f in $files; do
    [ -f "$f" ] || continue
    if grep -q '\${CORE_NET}' "$f"; then
      ylw "[*] $f: replacing \${CORE_NET} -> core_net"
      sed -i 's/\${CORE_NET}/core_net/g' "$f"
    fi
    if ! awk '
      BEGIN { in_networks=0; found=0 }
      /^[[:space:]]*networks:[[:space:]]*$/ { in_networks=1; next }
      in_networks && /^[^[:space:]]/ { in_networks=0 }
      in_networks && /^[[:space:]]*core_net:[[:space:]]*$/ { found=1 }
      END { exit(found ? 0 : 1) }
    ' "$f"; then
      ylw "[*] $f: appending top-level networks.core_net (external: true)"
      printf '\nnetworks:\n  core_net:\n    external: true\n' >> "$f"
    fi
  done
}

# detect Grafana host bind paths and fix ownership to UID/GID 472 (Grafana)
fix_grafana_permissions(){
  local grafana_compose="grafana.yml"
  [ -f "$grafana_compose" ] || return 0

  # Extract host paths that bind to /var/lib/grafana (data) and /var/lib/grafana/plugins (plugins) etc.
  # This is a simple grep/awk heuristic; it catches lines like:
  #   - ./grafana:/var/lib/grafana
  #   - /data/grafana:/var/lib/grafana
  #   - ./grafana-plugins:/var/lib/grafana/plugins
  local host_paths
  host_paths=$(awk -F':' '
    /:\/var\/lib\/grafana(\/|$)/ {
      host=$1
      gsub(/^[[:space:]]*-\s*/, "", host)
      gsub(/[[:space:]]*$/, "", host)
      if (host != "") print host
    }
  ' "$grafana_compose" | sort -u)

  if [ -z "$host_paths" ]; then
    ylw "[*] grafana.yml: no host bind paths to /var/lib/grafana detected; skipping chown."
    return 0
  fi

  ylw "[*] Fixing Grafana host directories ownership to 472:472 ..."
  while IFS= read -r p; do
    # Expand relative paths
    case "$p" in
      ./*) p="$(pwd)/${p#./}" ;;
      ~*)  p="${p/\~/$HOME}" ;;
    esac
    mkdir -p "$p" || true
    chown -R 472:472 "$p" || {
      red "[WARN] chown 472:472 failed on $p (check filesystem/permissions)"; true;
    }
    grn "[OK] $p -> 472:472"
  done <<< "$host_paths"
}

need_root

# 0) create .env if missing
if [ ! -f .env ]; then
  ylw "[WARN] .env not found; generating sample .env for yr5.net"
  cat > .env <<'ENV'
PANEL_DOMAIN=panel.yr5.net
GRAFANA_DOMAIN=grafana.yr5.net
PROM_DOMAIN=prom.yr5.net
ALERT_DOMAIN=alert.yr5.net
LOKI_DOMAIN=loki.yr5.net
PORTAINER_DOMAIN=portainer.yr5.net
PGADMIN_DOMAIN=pgadmin.yr5.net
METABASE_DOMAIN=metabase.yr5.net
ACME_EMAIL=admin@yr5.net
CORE_NET=core_net
LOKI_RETENTION=168h
NODE_1=178.20.231.207:9100
NODE_2=178.20.231.208:9100
NODE_3=178.20.231.209:9100
NODE_4=178.20.231.210:9100
PG_HOST=178.20.231.210
PG_PORT=5432
PG_DB=marzban
PG_USER=marzban
PG_PASS=kUakxudhOszuNDl
ENV
fi

# 1) required compose files
for f in traefik.yml loki.yml promtail.yml prometheus.yml alertmanager.yml grafana.yml marzban.yml portainer.yml pgadmin.yml metabase.yml; do
  require_file "$f"
done

# 2) import .env
ylw "[*] importing .env"
set -o allexport
grep -E '^[A-Za-z_][A-Za-z0-9_]*=' .env > /tmp/.env.effective || true
. /tmp/.env.effective
set +o allexport

# 3) install Docker & Compose if missing
if ! command -v docker >/dev/null 2>&1; then
  ylw "[*] installing Docker..."
  apt-get update -y
  apt-get install -y ca-certificates curl gnupg lsb-release
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo $UBUNTU_CODENAME) stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker
  grn "[OK] Docker & Compose installed."
else
  grn "[OK] Docker already installed."
fi

# 4) network
NET="core_net"
fix_yml_network_keys
if ! docker network inspect "$NET" >/dev/null 2>&1; then
  ylw "[*] creating docker network: $NET"
  docker network create "$NET"
else
  grn "[OK] docker network exists: $NET"
fi

# 5) ACME file perms (if present)
if [ -f "./traefik/letsencrypt/acme.json" ]; then
  chmod 600 ./traefik/letsencrypt/acme.json || true
fi

# 6) validate compose files
ylw "[*] validating compose files..."
for f in traefik.yml loki.yml promtail.yml prometheus.yml alertmanager.yml grafana.yml marzban.yml portainer.yml pgadmin.yml metabase.yml; do
  compose_check "$f"
done
grn "[OK] all compose files are valid."

# 6.5) pre-fix Grafana ownership before starting it
fix_grafana_permissions

# 7) start services in order
ylw "[*] bringing services up..."
compose_up "traefik.yml"      "traefik"
compose_up "loki.yml"         "loki"
compose_up "promtail.yml"     "promtail"
compose_up "prometheus.yml"   "prometheus"
compose_up "alertmanager.yml" "alertmanager"
compose_up "grafana.yml"      "grafana"
compose_up "marzban.yml"      "marzban"
compose_up "portainer.yml"    "portainer"
compose_up "pgadmin.yml"      "pgadmin"
compose_up "metabase.yml"     "metabase"

# 8) summary
grn "[OK] all services are running."
cat <<EOF

=== ACCESS POINTS ===
Traefik dashboard  : https://${PROM_DOMAIN}/traefik
Prometheus         : https://${PROM_DOMAIN}
Alertmanager       : https://${ALERT_DOMAIN}
Grafana            : https://${GRAFANA_DOMAIN}
Marzban Panel      : https://${PANEL_DOMAIN}
Portainer          : https://${PORTAINER_DOMAIN}
pgAdmin            : https://${PGADMIN_DOMAIN}  (login: admin@yr5.net / ${PG_PASS})
Metabase           : https://${METABASE_DOMAIN}

Checks:
  docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'

Notes:
- DNS A records must point to 178.20.231.209.
- Nodes 207/208 promtail agents push to 209:3100 (Loki).
- Do NOT expose 3100 publicly; allow only 207/208 to reach it.
EOF
