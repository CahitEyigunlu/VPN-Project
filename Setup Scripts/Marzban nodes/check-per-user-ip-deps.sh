#!/bin/bash
set -euo pipefail

# ==========================================================
# Marzban/Xray per-session IP allocator - dependency checker
# Target: Ubuntu 20.04/22.04/24.04 (bash required)
# Modes:
#   (default)         : Audit-only
#   --fix-sysctl      : Apply ip_forward=1 and rp_filter=0 persistently
#   --fix-packages    : Install minimal missing tools (jq, python3-pip, postgresql-client, ulogd2)
# This script NEVER keeps nft rules; it uses temporary test rulesets.
# ==========================================================

RED()   { printf "\033[31m%s\033[0m\n" "$*"; }
GREEN() { printf "\033[32m%s\033[0m\n" "$*"; }
YELL()  { printf "\033[33m%s\033[0m\n" "$*"; }
BLUE()  { printf "\033[34m%s\033[0m\n" "$*"; }

DO_FIX_SYSCTL=false
DO_FIX_PKGS=false

# --- Argument parsing (fixed) ---
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix-sysctl)   DO_FIX_SYSCTL=true; shift ;;
    --fix-packages) DO_FIX_PKGS=true;   shift ;;
    *) YELL "Unknown arg: $1"; shift ;;
  esac
done

PASS=()
WARN=()
FAIL=()
NFT_ERRORS=()

req_cmds=( "bash" "uname" "lsb_release" "sysctl" "ip" "nft" "curl" "python3" )
opt_cmds=( "jq" "pip3" "psql" "docker" )

need_python_pkgs=( "requests" "psycopg2-binary" )

MIN_UBU_MAJOR=20
MIN_UBU_MINOR=04

header() { echo; BLUE "==== $1 ===="; }

need_root() {
  header "Privilege"
  if [[ $EUID -ne 0 ]]; then
    FAIL+=("Must run as root (sudo).")
    RED "FAIL: Please run with sudo."
    exit 2
  fi
  PASS+=("Running as root.")
  GREEN "OK: running as root"
}

check_os() {
  header "Operating System"
  if ! command -v lsb_release >/dev/null 2>&1; then
    FAIL+=("lsb_release missing. apt-get install -y lsb-release")
    RED "FAIL: lsb_release missing"
    return
  fi
  dist=$(lsb_release -is 2>/dev/null || echo "Unknown")
  rel=$(lsb_release -rs 2>/dev/null || echo "0")
  echo "Detected: ${dist} ${rel}"
  if [[ "$dist" != "Ubuntu" ]]; then
    WARN+=("This script targets Ubuntu. Detected: $dist")
    YELL "WARN: Non-Ubuntu detected ($dist)."
  fi
  IFS='.' read -r maj min <<< "$rel"
  maj=${maj:-0}; min=${min:-0}
  if (( maj < MIN_UBU_MAJOR )) || { (( maj == MIN_UBU_MAJOR )) && (( min < MIN_UBU_MINOR )); }; then
    FAIL+=("Ubuntu ${MIN_UBU_MAJOR}.${MIN_UBU_MINOR}+ required. Detected $rel")
    RED "FAIL: Ubuntu ${MIN_UBU_MAJOR}.${MIN_UBU_MINOR}+ required"
  else
    PASS+=("Ubuntu version OK ($rel)")
    GREEN "OK: Ubuntu $rel"
  fi
}

check_kernel_sysctl() {
  header "Kernel sysctl (routing/NAT)"
  ipf=$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo "0")
  if [[ "$ipf" != "1" ]]; then
    WARN+=("net.ipv4.ip_forward=1 recommended. Current: $ipf")
    YELL "WARN: ip_forward=$ipf (should be 1)"
    if $DO_FIX_SYSCTL; then
      echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-vpn.conf
      sysctl --system >/dev/null
      ipf2=$(sysctl -n net.ipv4.ip_forward || echo "0")
      [[ "$ipf2" == "1" ]] && GREEN "FIXED: ip_forward=1" || RED "FIX FAIL: ip_forward"
    fi
  else
    PASS+=("ip_forward=1")
    GREEN "OK: net.ipv4.ip_forward=1"
  fi

  rpa=$(sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null || echo "1")
  rpd=$(sysctl -n net.ipv4.conf.default.rp_filter 2>/dev/null || echo "1")
  if [[ "$rpa" != "0" || "$rpd" != "0" ]]; then
    WARN+=("rp_filter should be 0 for /32 & asymmetric flows. Current all=$rpa default=$rpd")
    YELL "WARN: rp_filter all=$rpa default=$rpd (recommend 0)"
    if $DO_FIX_SYSCTL; then
      {
        echo "net.ipv4.conf.all.rp_filter=0"
        echo "net.ipv4.conf.default.rp_filter=0"
      } >> /etc/sysctl.d/99-vpn.conf
      sysctl --system >/dev/null
      rpa2=$(sysctl -n net.ipv4.conf.all.rp_filter || echo "1")
      rpd2=$(sysctl -n net.ipv4.conf.default.rp_filter || echo "1")
      [[ "$rpa2" == "0" && "$rpd2" == "0" ]] && GREEN "FIXED: rp_filter=0" || RED "FIX FAIL: rp_filter"
    fi
  else
    PASS+=("rp_filter=0 (all/default)")
    GREEN "OK: rp_filter settings"
  fi
}

check_commands() {
  header "Commands"
  for c in "${req_cmds[@]}"; do
    if command -v "$c" >/dev/null 2>&1; then
      PASS+=("$c present")
      GREEN "OK: $c"
    else
      FAIL+=("$c missing")
      RED "FAIL: $c not found"
    fi
  done
  for c in "${opt_cmds[@]}"; do
    if command -v "$c" >/dev/null 2>&1; then
      PASS+=("$c present")
      GREEN "OK: $c"
    else
      WARN+=("$c missing")
      YELL "WARN: $c missing"
    fi
  done

  if $DO_FIX_PKGS; then
    header "Package quick-fix (apt)"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y
    for pkg in jq python3-pip postgresql-client ulogd2; do
      if ! dpkg -s "$pkg" >/dev/null 2>&1; then
        apt-get install -y "$pkg" || YELL "WARN: apt install failed for $pkg"
      fi
    done
  fi
}

ensure_nft_modules() {
  header "Kernel modules for nftables/NAT"
  need=( nf_tables nf_nat nf_conntrack )
  for m in "${need[@]}"; do
    if lsmod | grep -q "^${m}"; then
      GREEN "OK: module $m loaded"
    else
      YELL "WARN: module $m not loaded; trying modprobe"
      if modprobe "$m" 2>/dev/null; then
        PASS+=("modprobe $m")
        GREEN "OK: modprobe $m"
      else
        WARN+=("Could not load $m (may be builtin or missing). If nft tests fail, check kernel config.")
      fi
    fi
  done
}

test_nft_basic_snat() {
  header "nftables basic SNAT test"
  tmp=$(mktemp)
  cat >"$tmp" <<'EOF'
flush ruleset
table ip nat_t1 {
  chain POSTROUTING {
    type nat hook postrouting priority 100; policy accept;
    snat to 198.18.0.1
  }
}
EOF
  if nft -f "$tmp" >/dev/null 2>&1; then
    PASS+=("nft basic SNAT rule accepted")
    GREEN "OK: basic 'snat to <ip>' works"
  else
    NFT_ERRORS+=("basic_snat: $(nft -f "$tmp" 2>&1 || true)")
    FAIL+=("nft cannot accept basic SNAT rule")
    RED "FAIL: basic SNAT failed"
  fi
  nft 'flush ruleset' >/dev/null 2>&1 || true
  rm -f "$tmp"
}

test_nft_map_snat() {
  header "nftables map→SNAT test"
  # Step 1: table + set
  if ! nft -f - >/dev/null 2>&1 <<'EOF'
flush ruleset
table ip nat_t2 {
  set mark2ip {
    type mark : ipv4_addr
    elements = { 12345 : 198.18.0.2 }
  }
}
EOF
  then
    err=$(nft -f - 2>&1 <<'EOF'
flush ruleset
table ip nat_t2 {
  set mark2ip {
    type mark : ipv4_addr
    elements = { 12345 : 198.18.0.2 }
  }
}
EOF
)
    NFT_ERRORS+=("create_set: $err")
    FAIL+=("nft cannot create mark2ip set")
    RED "FAIL: nft set creation failed"
    nft 'flush ruleset' >/dev/null 2>&1 || true
    return
  fi

  # Step 2: chain variant A (no parens)
  if ! nft -f - >/dev/null 2>&1 <<'EOF'
table ip nat_t2 {
  chain POSTROUTING {
    type nat hook postrouting priority 100; policy accept;
    meta mark set ct mark
    snat to meta mark map @mark2ip
  }
}
EOF
  then
    errA=$(nft -f - 2>&1 <<'EOF'
table ip nat_t2 {
  chain POSTROUTING {
    type nat hook postrouting priority 100; policy accept;
    meta mark set ct mark
    snat to meta mark map @mark2ip
  }
}
EOF
)
  else
    PASS+=("nft map→SNAT supported (variant A, no parens)")
    GREEN "OK: map→SNAT (no parens)"
    nft 'flush ruleset' >/dev/null 2>&1 || true
    return
  fi

  # Step 3: chain variant B (with parens)
  if ! nft -f - >/dev/null 2>&1 <<'EOF'
flush ruleset
table ip nat_t3 {
  set mark2ip {
    type mark : ipv4_addr
    elements = { 12345 : 198.18.0.2 }
  }
  chain POSTROUTING {
    type nat hook postrouting priority 100; policy accept;
    meta mark set ct mark
    snat to (meta mark map @mark2ip)
  }
}
EOF
  then
    errB=$(nft -f - 2>&1 <<'EOF'
flush ruleset
table ip nat_t3 {
  set mark2ip {
    type mark : ipv4_addr
    elements = { 12345 : 198.18.0.2 }
  }
  chain POSTROUTING {
    type nat hook postrouting priority 100; policy accept;
    meta mark set ct mark
    snat to (meta mark map @mark2ip)
  }
}
EOF
)
    NFT_ERRORS+=("variantA: $errA")
    NFT_ERRORS+=("variantB: $errB")
    FAIL+=("nft map→SNAT not supported by current nftables/netfilter (both variants failed).")
    RED "FAIL: nft cannot apply map→SNAT on this system."
  else
    PASS+=("nft map→SNAT supported (variant B, with parens)")
    GREEN "OK: map→SNAT (with parens)"
  fi

  nft 'flush ruleset' >/dev/null 2>&1 || true
}

check_python_packages() {
  header "Python packages"
  if ! command -v python3 >/dev/null 2>&1; then
    RED "SKIP: python3 missing"
    return
  fi
  for pkg in "${need_python_pkgs[@]}"; do
    if python3 -c "import ${pkg}" >/dev/null 2>&1; then
      PASS+=("python ${pkg} present")
      GREEN "OK: python package '${pkg}'"
    else
      WARN+=("pip3 install ${pkg}")
      YELL "WARN: python package '${pkg}' not found"
      if $DO_FIX_PKGS && command -v pip3 >/dev/null 2>&1; then
        pip3 install --upgrade "${pkg}" >/dev/null 2>&1 && GREEN "Installed ${pkg}" || YELL "WARN: pip install failed for ${pkg}"
      fi
    fi
  done
}

check_ulogd() {
  header "ulogd (conntrack/flow logging)"
  if command -v ulogd >/dev/null 2>&1; then
    PASS+=("ulogd present")
    GREEN "OK: ulogd"
  else
    WARN+=("ulogd2 not found")
    YELL "WARN: ulogd missing"
  fi
}

check_psql_connect() {
  header "PostgreSQL connectivity (optional)"
  if ! command -v psql >/dev/null 2>&1; then
    YELL "SKIP: psql missing"
    return
  fi
  if [[ -n "${PG_DSN:-}" ]]; then
    python3 - <<'PY' || true
import os, psycopg2
dsn = os.environ.get('PG_DSN')
try:
    conn = psycopg2.connect(dsn)
    cur = conn.cursor()
    cur.execute('SELECT 1')
    print('PSQL_OK')
except Exception as e:
    print('PSQL_ERR', e)
PY
  else
    YELL "INFO: Set PG_DSN to test DB connectivity, e.g.:"
    echo "      PG_DSN='host=127.0.0.1 dbname=logs5651 user=allocator password=***' $0"
  fi
}

check_lo_add_ip_capability() {
  header "Loopback /32 assignment sanity"
  test_ip="198.18.0.1"
  if ip addr add "${test_ip}/32" dev lo 2>/dev/null; then
    PASS+=("Can assign /32 to lo")
    GREEN "OK: can add /32 to lo"
    ip addr del "${test_ip}/32" dev lo || true
  else
    FAIL+=("Cannot assign /32 to lo. Check permissions or kernel.")
    RED "FAIL: cannot add /32 to lo (ip addr add ${test_ip}/32 dev lo)"
  fi
}

summary() {
  header "Summary"
  [[ ${#PASS[@]} -gt 0 ]] && { GREEN "PASS:"; printf '  - %s\n' "${PASS[@]}"; echo; }
  [[ ${#WARN[@]} -gt 0 ]] && { YELL "WARN:"; printf '  - %s\n' "${WARN[@]}"; echo; }
  [[ ${#FAIL[@]} -gt 0 ]] && { RED "FAIL:"; printf '  - %s\n' "${FAIL[@]}"; echo; }

  if [[ ${#NFT_ERRORS[@]} -gt 0 ]]; then
    YELL "nftables error details (for troubleshooting):"
    for e in "${NFT_ERRORS[@]}"; do
      echo "  - $e" | sed 's/^/    /'
    done
    echo
  fi

  if [[ ${#FAIL[@]} -gt 0 ]]; then
    RED "Environment NOT ready. Please address FAIL items."
    exit 2
  else
    GREEN "Environment looks OK (with possible warnings)."
  fi
}

main() {
  need_root
  check_os
  check_kernel_sysctl
  check_commands
  ensure_nft_modules
  test_nft_basic_snat
  test_nft_map_snat
  check_python_packages
  check_ulogd
  check_psql_connect
  check_lo_add_ip_capability
  summary
}

main "$@"
