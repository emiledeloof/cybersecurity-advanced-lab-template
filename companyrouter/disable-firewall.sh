#!/usr/bin/env bash
#
# Revert the network segmentation: make companyrouter a plain router again
# (no forward filtering), i.e. the original "insecure" behaviour.
# Run this ON companyrouter.
#
#   --temporary (default) : just flush the ruleset from the running kernel.
#                           The firewall comes back on the next reboot / on
#                           `nft -f /etc/nftables/segmentation.nft`.
#   --permanent           : also stop & disable the service and remove the
#                           include line, so it stays off after a reboot.
set -euo pipefail

MODE="${1:---temporary}"

echo "[*] Flushing the segmentation table from the running kernel ..."
sudo nft delete table inet segmentation 2>/dev/null || sudo nft flush ruleset

if [ "$MODE" = "--permanent" ]; then
    echo "[*] Disabling nftables.service and removing the include line ..."
    sudo systemctl disable --now nftables || true
    sudo sed -i '\#include "/etc/nftables/segmentation.nft"#d' /etc/sysconfig/nftables.conf 2>/dev/null || true
    echo "[+] Firewall permanently disabled."
else
    echo "[+] Firewall flushed (temporary). It returns on reboot or on:"
    echo "    sudo nft -f /etc/nftables/segmentation.nft"
fi

echo "[*] Current ruleset:"
sudo nft list ruleset || echo "(empty)"
