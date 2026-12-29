#!/usr/bin/env bash
# Read-only aggregate of actual lab app logs; no raw event or credential output.
set -euo pipefail
[[ $(hostname -s) == soc-app ]] || { echo 'Run on soc-app only.' >&2; exit 1; }
echo "Forwarder: $(systemctl is-active soccloud-log-forwarder.service || true)"
echo "AMA: $(systemctl is-active azuremonitoragent.service || true)"
k3s kubectl -n soc-lab logs deployment/soc-web --since=30m --tail=500 |
python3 -c '
import collections,datetime,json,sys
groups=collections.Counter()
latest={}
for line in sys.stdin:
    try: d=json.loads(line)
    except ValueError: continue
    if not isinstance(d,dict) or d.get("event")!="http_not_found": continue
    ip=str(d.get("source_ip",""))
    label=ip if ip.startswith("10.42.") else "Loopback" if ip.startswith("127.") else "Missing" if not ip else "Other (masked)"
    groups[label]+=1
    try: latest[label]=max(latest.get(label,0),int(d.get("epoch",0)))
    except (ValueError,TypeError): pass
if not groups: print("No HTTP 404 events in bounded recent pod logs.")
for label,count in groups.items():
    timestamp=datetime.datetime.fromtimestamp(latest.get(label,0),datetime.timezone.utc).isoformat() if latest.get(label,0) else "Unknown"
    print(f"HTTP 404 source={label} count={count} latestUTC={timestamp}")
'
echo 'Read-only. No application, network, agent or forwarding changes.'
