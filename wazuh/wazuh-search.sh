#!/bin/bash
# Run on the wazuh server: sudo ./wazuh-search.sh '<query>' [findings|events] [size]
#   query = OpenSearch query_string, e.g. 'wazuh.agent.name:web AND fim-demo'
# findings = alerts produced by rules (what the dashboard shows as alerts); events = everything ingested.
set -euo pipefail
source /etc/wazuh-indexer/export/credentials.env
q=$1; kind=${2:-findings}; size=${3:-10}
body=$(python3 -c 'import json,sys; print(json.dumps({"size":int(sys.argv[2]),"sort":[{"@timestamp":"desc"}],
  "query":{"query_string":{"query":sys.argv[1]}}}))' "$q" "$size")
curl -sk -u "admin:$WAZUH_INDEXER_ADMIN_PASSWORD" -H 'Content-Type: application/json' \
  "https://localhost:9200/wazuh-$kind-v5-*/_search" -d "$body" |
python3 -c 'import json,sys
for h in json.load(sys.stdin)["hits"]["hits"]:
    s=h["_source"]; w=s.get("wazuh",{})
    p=s.get("process",{}); u=s.get("user",{})
    title=(w.get("rule",{}).get("title")
        or (p.get("command_line") and "[%s as %s] %s" % (u.get("name","?"), u.get("effective",{}).get("name","?"), p["command_line"]))
        or s.get("message") or s.get("event",{}).get("original",""))
    print(s["@timestamp"][:19], w.get("agent",{}).get("name","-"), "|", str(title)[:110])'
