#!/bin/bash
# Run on an AlmaLinux Wazuh agent: sudo ./configure-linux-agent.sh [--suricata]
#  - FIM: real-time monitoring of /home/csa (with diff of changed text files)
#  - command logging: auditd execve rules (key audit-wazuh-c) -> Wazuh "Audit: Command" alerts
#  - --suricata: also ship /var/log/suricata/eve.json (companyrouter)
set -euo pipefail
C=/var/ossec/etc/ossec.conf
cp -n $C $C.orig
# re-run safe: drop an earlier lab section
perl -0pi -e "s/\n<ossec_config>\n  <!-- lab: lesson 7 -->.*?<\/ossec_config>\n//s" $C

block='  <!-- lab: lesson 7 -->
  <syscheck>
    <directories realtime="yes" check_all="yes" report_changes="yes">/home/csa</directories>
    <ignore>/home/csa/.cache</ignore>
  </syscheck>'
# (the default agent config already reads /var/log/audit/audit.log in audit format)
if [[ ${1:-} == --suricata ]]; then block+='
  <localfile>
    <log_format>json</log_format>
    <location>/var/log/suricata/eve.json</location>
  </localfile>'; fi

if true; then
    # append as an extra <ossec_config> section (Wazuh merges multiple sections)
    printf '\n<ossec_config>\n%s\n</ossec_config>\n' "$block" >> $C
fi

# auditd: log every command (execve) by root and by real users
cat > /etc/audit/rules.d/wazuh.rules <<'EOT'
-a exit,always -F arch=b64 -F euid=0 -S execve -k audit-wazuh-c
-a exit,always -F arch=b32 -F euid=0 -S execve -k audit-wazuh-c
-a exit,always -F arch=b64 -F auid>=1000 -F auid!=-1 -S execve -k audit-wazuh-c
-a exit,always -F arch=b32 -F auid>=1000 -F auid!=-1 -S execve -k audit-wazuh-c
EOT
augenrules --load >/dev/null
systemctl restart wazuh-agent
auditctl -l | grep -c audit-wazuh-c
