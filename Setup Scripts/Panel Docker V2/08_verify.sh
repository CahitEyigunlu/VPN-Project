#!/usr/bin/env bash
set -Eeuo pipefail

# 08_verify.sh — Nginx + Portainer health check (colorful)
# - Reads /opt/stack/.env for domains
# - Checks Nginx service/config, UFW, Docker containers
# - Shows cert status (expiry days) if present; otherwise retry timer info
# - Probes HTTPS first, then HTTP fallback (some paths may be HTTP-only until certs are issued)

ENV_FILE="/opt/stack/.env"
PORTAINER_DOMAIN_DEFAULT="portainer.yr5.net"
PROM_DOMAIN_DEFAULT="prom.yr5.net"

# -------- Colors & glyphs --------
RESET='\033[0m'; BOLD='\033[1m'; DIM='\033[2m'
RED='\033[31m'; GREEN='\033[32m'; YELLOW='\033[33m'; BLUE='\033[34m'; CYAN='\033[36m'; MAGENTA='\033[35m'
OK="✔"; WARN="⚠"; ERR="✖"; INFO="ℹ"

log()  { echo -e "${DIM}${INFO}${RESET} $*"; }
good() { echo -e "${GREEN}${OK}${RESET} $*"; }
bad()  { echo -e "${RED}${ERR}${RESET} $*"; }
note() { echo -e "${YELLOW}${WARN}${RESET} $*"; }
hdr()  { echo -e "\n${BOLD}${CYAN}=== $* ===${RESET}"; }

# -------- Helpers --------
has_cmd(){ command -v "$1" >/dev/null 2>&1; }

get_header() {
  # print response headers (first few lines)
  curl -ksI --max-time 6 "$1" | sed -n '1,6p' || true
}

code_of() {
  # HEAD first; if 405 or 000, try GET
  local url="$1" code
  code="$(curl -ksI -o /dev/null -w '%{http_code}' --max-time 6 "$url" || true)"
  if [[ "$code" == "405" || "$code" == "000" || -z "$code" ]]; then
    code="$(curl -ks -o /dev/null -w '%{http_code}' --max-time 8 "$url" || echo 000)"
  fi
  echo -n "$code"
}

loc_of() {
  curl -ksI --max-time 6 "$1" | awk 'tolower($1)=="location:"{print $2; exit}' || true
}

expiry_info() {
  # prints "Not Before" / "Not After" and days remaining for live/<domain>
  local d="$1" live="/etc/letsencrypt/live/${d}/fullchain.pem"
  if [[ -f "$live" ]]; then
    local end start end_ts now_ts days
    end="$(openssl x509 -in "$live" -noout -enddate 2>/dev/null | cut -d= -f2-)"
    start="$(openssl x509 -in "$live" -noout -startdate 2>/dev/null | cut -d= -f2-)"
    end_ts="$(date -d "$end" +%s 2>/dev/null || echo 0)"
    now_ts="$(date +%s)"
    days=$(( (end_ts - now_ts) / 86400 ))
    echo -e "${GREEN}${OK}${RESET} cert: ${BOLD}$d${RESET}  NotBefore: ${DIM}$start${RESET}  NotAfter: ${DIM}$end${RESET}  (${BOLD}${days}${RESET} days left)"
  else
    echo -e "${YELLOW}${WARN}${RESET} cert: ${BOLD}$d${RESET}  not present yet"
  fi
}

timer_line() {
  systemctl list-timers --all 2>/dev/null | grep -E "$1" || true
}

# -------- Load env --------
mkdir -p /opt/stack
touch "$ENV_FILE"
# shellcheck disable=SC1090
source "$ENV_FILE"
: "${PORTAINER_DOMAIN:=$PORTAINER_DOMAIN_DEFAULT}"
: "${PROM_DOMAIN:=$PROM_DOMAIN_DEFAULT}"

clear || true
echo -e "${BOLD}${MAGENTA}Nginx + Portainer Verify$(printf ' %.0s' {1..20})$(date -Iseconds)${RESET}"

# -------- Nginx --------
hdr "Nginx"
if systemctl is-active --quiet nginx; then
  good "nginx service is ACTIVE"
else
  bad  "nginx service is NOT active"; systemctl status nginx --no-pager || true
fi
if nginx -t >/dev/null 2>&1; then
  good "nginx config test: OK"
else
  bad  "nginx config test: FAIL"
fi

# Ports
hdr "Listening Ports"
if has_cmd ss; then
  ss -lntp '( sport = :80 or sport = :443 )' | sed 's/^/  /'
else
  note "ss not found; skipping"
fi

# -------- UFW --------
hdr "UFW (firewall)"
if has_cmd ufw && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw status | sed 's/^/  /'
  if ufw status | grep -qE '(^| )80/tcp'; then good "UFW rule for 80/tcp present"; else bad "UFW missing 80/tcp"; fi
  if ufw status | grep -qE '(^| )443/tcp'; then good "UFW rule for 443/tcp present"; else bad "UFW missing 443/tcp"; fi
else
  note "UFW not active (or not installed) — that’s OK if network ACLs are managed elsewhere."
fi

# -------- Docker --------
hdr "Docker containers"
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' | sed 's/^/  /'

# -------- Certificates --------
hdr "Certificates (Let's Encrypt)"
expiry_info "$PORTAINER_DOMAIN"
expiry_info "$PROM_DOMAIN"
echo
note "Timers:"
timer_line 'certbot-initial-issue|certbot\.timer' | sed 's/^/  /' || true

# -------- Endpoint Probes --------
hdr "Endpoint Probes"
PORTAINER_HTTPS="https://${PORTAINER_DOMAIN}"
PORTAINER_HTTP="http://${PORTAINER_DOMAIN}"
PROM_PATH_HTTPS="https://${PROM_DOMAIN}/traefik/"
PROM_PATH_HTTP="http://${PROM_DOMAIN}/traefik/"

probe() {
  local label="$1" url="$2"
  local code loc
  code="$(code_of "$url")"
  loc="$(loc_of "$url")"
  if [[ "$code" =~ ^2|3[0-9][0-9]$ ]]; then
    good "$label -> ${BOLD}$code${RESET} ${DIM}${loc:+(Location: $loc)}${RESET}"
  elif [[ "$code" == "000" ]]; then
    bad  "$label -> connection failed"
  else
    bad  "$label -> ${BOLD}$code${RESET} ${DIM}${loc:+(Location: $loc)}${RESET}"
  fi
}

echo -e "${BLUE}Portainer:${RESET}"
probe "HTTPS ${PORTAINER_HTTPS}" "$PORTAINER_HTTPS" || true
probe "HTTP  ${PORTAINER_HTTP}"  "$PORTAINER_HTTP"  || true

echo -e "\n${BLUE}prom /traefik placeholder:${RESET}"
probe "HTTPS ${PROM_PATH_HTTPS}" "$PROM_PATH_HTTPS" || true
probe "HTTP  ${PROM_PATH_HTTP}"  "$PROM_PATH_HTTP"  || true

# -------- Nginx logs (short) --------
hdr "Nginx logs (last 30 lines)"
journalctl -u nginx -n 30 --no-pager 2>/dev/null | sed 's/^/  /' || true

echo -e "\n${BOLD}${GREEN}${OK} Done.${RESET}"
