#!/bin/bash
# Run on the wazuh server: sudo ./enable-integration.sh suricata
# CLI equivalent of Dashboard > Ruleset management > Standard space > <integration> > Actions > Enable.
set -euo pipefail
source /etc/wazuh-indexer/export/credentials.env
A=(-sk -u "admin:$WAZUH_INDEXER_ADMIN_PASSWORD" -H Content-Type:application/json)
I=https://localhost:9200
ID=$(curl "${A[@]}" "$I/wazuh-threatintel-integrations-a/_search?q=document.metadata.title:${1:?integration name}" |
     python3 -c 'import json,sys; print(json.load(sys.stdin)["hits"]["hits"][0]["_id"])')
curl "${A[@]}" "$I/wazuh-threatintel-integrations-a/_doc/$ID" |
  python3 -c 'import json,sys; d=json.load(sys.stdin)["_source"]["document"]; d["enabled"]=True; print(json.dumps({"resource":d}))' |
  curl "${A[@]}" -X PUT "$I/_plugins/_content_manager/integrations/$ID" -d @-; echo
echo "manager picks it up within ~1 min: grep 'Successfully synchronized space' /var/wazuh-manager/logs/wazuh-manager.log"
