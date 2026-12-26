#!/bin/bash
# Run on companyrouter: sudo ./configure-suricata.sh   (IDS mode, af-packet on eth2)
set -euo pipefail
Y=/etc/suricata/suricata.yaml
cp -n $Y $Y.orig
sed -i 's|^    HOME_NET: .*|    HOME_NET: "[172.30.0.0/16,172.10.10.0/24,10.8.0.0/24]"|' $Y
sed -i '0,/^  - interface: eth0/s//  - interface: eth2/' $Y          # af-packet section
grep -q 'local.rules' $Y || sed -i 's|^  - suricata.rules$|&\n  - /etc/suricata/rules/local.rules|' $Y
sed -i 's|^OPTIONS=.*|OPTIONS="-i eth2 --user suricata "|' /etc/sysconfig/suricata
install -m 644 local.rules /etc/suricata/rules/local.rules
suricata-update -q --no-test || true                                 # ET Open -> /var/lib/suricata/rules/suricata.rules
suricata -T -c $Y -v 2>&1 | grep -E "rules successfully loaded|Configuration provided was successfully loaded|Error" || true
chown -R suricata:suricata /var/log/suricata    # suricata -T (as root) created root-owned logs
systemctl enable --now suricata
systemctl restart suricata
