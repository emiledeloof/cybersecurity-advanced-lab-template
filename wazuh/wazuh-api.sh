#!/bin/bash
# Run on the wazuh server: sudo ./wazuh-api.sh <GET path>   e.g. sudo ./wazuh-api.sh '/agents?select=name,ip,status,version'
set -euo pipefail
source /etc/wazuh-manager/export/credentials.env
T=$(curl -sk -u "wazuh:$WAZUH_MANAGER_API_PASSWORD" -X POST "https://localhost:55000/security/user/authenticate?raw=true")
curl -sk -H "Authorization: Bearer $T" "https://localhost:55000${1:-/agents}"
