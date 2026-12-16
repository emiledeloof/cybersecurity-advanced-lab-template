#!/usr/bin/env bash
#
# Deploy and enable the network-segmentation firewall on companyrouter.
# Run this ON companyrouter (as a user with sudo), after copying this
# directory to it. It is idempotent and safe to re-run.
#
# Reverting: run ./disable-firewall.sh (temporary) or see README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

echo "[*] Installing nftables if needed..."
rpm -q nftables >/dev/null 2>&1 || sudo dnf install -y nftables

echo "[*] Installing ruleset to /etc/nftables/segmentation.nft ..."
sudo install -D -m 0644 "$HERE/segmentation.nft" /etc/nftables/segmentation.nft

echo "[*] Making nftables load it at boot (/etc/sysconfig/nftables.conf) ..."
INC='include "/etc/nftables/segmentation.nft"'
sudo touch /etc/sysconfig/nftables.conf
grep -qxF "$INC" /etc/sysconfig/nftables.conf || echo "$INC" | sudo tee -a /etc/sysconfig/nftables.conf >/dev/null

echo "[*] Validating and loading the ruleset now ..."
sudo nft -c -f /etc/nftables/segmentation.nft     # dry-run syntax check
sudo nft -f /etc/nftables/segmentation.nft        # load into the running kernel

echo "[*] Enabling nftables.service (persist across reboots) ..."
sudo systemctl enable --now nftables

echo "[*] Active ruleset:"
sudo nft list ruleset
echo "[+] Done. Only HTTP to 172.30.0.10 is reachable from the fake internet now."
