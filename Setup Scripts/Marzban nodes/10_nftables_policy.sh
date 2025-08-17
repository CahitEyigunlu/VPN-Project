
#!/usr/bin/env bash
set -Eeuo pipefail
log() { echo -e "[NFT][$(date +'%F %T')] $*"; }
die() { echo "[NFT][ERROR] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Run as root."

NFT_CONF="/etc/nftables.conf"

if grep -q "# SPDNET-VPN-NAT-BEGIN" "${NFT_CONF}" 2>/dev/null; then
  log "nftables policy already present, skipping rewrite."
else
  log "Writing nftables NAT & policy skeleton..."
  cat >> "${NFT_CONF}" <<'EOF'

# SPDNET-VPN-NAT-BEGIN
table inet spdnet_nat {
  chain prerouting {
    type nat hook prerouting priority -100;
  }
  chain postrouting {
    type nat hook postrouting priority 100;
    oifname != "lo" masquerade
  }
}

table inet spdnet_fw {
  chain forward {
    type filter hook forward priority 0; policy accept;
  }
}
# SPDNET-VPN-NAT-END
EOF
fi

log "Apply nftables rules"
nft -f "${NFT_CONF}" || die "nftables apply failed"

log "Validate ruleset"
nft list ruleset >/dev/null || die "nft list ruleset failed"
log "nftables policy ready."
