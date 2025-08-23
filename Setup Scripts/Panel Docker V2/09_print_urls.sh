#!/usr/bin/env bash
set -Eeuo pipefail

ENV_FILE="/opt/stack/.env"
PORTAINER_DOMAIN_DEFAULT="portainer.yr5.net"
PROM_DOMAIN_DEFAULT="prom.yr5.net"

RESET='\033[0m'; BOLD='\033[1m'
RED='\033[31m'; GREEN='\033[32m'; YELLOW='\033[33m'; CYAN='\033[36m'
OK="✔"; WARN="⚠"; ERR="✖"

# load env
touch "$ENV_FILE"
# shellcheck disable=SC1090
source "$ENV_FILE"
: "${PORTAINER_DOMAIN:=$PORTAINER_DOMAIN_DEFAULT}"
: "${PROM_DOMAIN:=$PROM_DOMAIN_DEFAULT}"

stat_line () {
  local url="$1" code loc
  code="$(curl -ksI -o /dev/null -w '%{http_code}' --max-time 5 "$url" || echo 000)"
  if [[ "$code" == "405" || "$code" == "000" || -z "$code" ]]; then
    code="$(curl -ks -o /dev/null -w '%{http_code}' --max-time 7 "$url" || echo 000)"
  fi
  loc="$(curl -ksI --max-time 5 "$url" | awk 'tolower($1)=="location:"{print $2; exit}')"
  local color="$GREEN" glyph="$OK"
  [[ "$code" == "000" || "$code" =~ ^4|5 ]] && { color="$RED"; glyph="$ERR"; }
  [[ "$code" =~ ^3 ]] && { color="$YELLOW"; glyph="$WARN"; }
  echo -e "  ${glyph} ${url}  ->  ${color}${BOLD}${code}${RESET} ${loc:+${color}(Location: ${loc})${RESET}}"
}

echo -e "${CYAN}${BOLD}Service URLs${RESET}"
echo -e "Portainer         : https://${PORTAINER_DOMAIN}"
echo -e "prom (/traefik)   : https://${PROM_DOMAIN}/traefik/"

echo
echo -e "${CYAN}${BOLD}Quick status${RESET}"
stat_line "https://${PORTAINER_DOMAIN}"
stat_line "http://${PORTAINER_DOMAIN}"
stat_line "https://${PROM_DOMAIN}/traefik/"
stat_line "http://${PROM_DOMAIN}/traefik/"

echo
echo -e "${GREEN}${OK}${RESET} Use: ./08_verify.sh for full diagnostics."
