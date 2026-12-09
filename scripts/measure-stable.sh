#!/usr/bin/env bash
# Steady-state RTT per slice. Waits until the RAN stops restarting, then R rounds x P pings per slice, prints the mean.
#   ./scripts/measure-stable.sh [rounds=3] [pings=100] [interval=0.2]
set -uo pipefail
cd "$(dirname "$0")/.."
NS=open5gs; R=${1:-3}; P=${2:-100}; IV=${3:-0.2}
k() { kubectl -n "$NS" "$@"; }
snap() { k get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].restartCount}{"\n"}{end}' | grep -E '^oai-' | sort | md5sum; }
echo "waiting for the RAN pods ..."
for s in embb urllc mmtc; do
  k rollout status deploy/oai-du-$s --timeout=300s >/dev/null || { echo "oai-du-$s not ready"; exit 1; }
  k rollout status deploy/oai-ue-$s --timeout=300s >/dev/null || { echo "oai-ue-$s not ready"; exit 1; }
done
echo "waiting until nothing restarts for 60 s ..."
last=$(snap); calm=0
while [ $calm -lt 6 ]; do sleep 10; now=$(snap); if [ "$now" = "$last" ]; then calm=$((calm+1)); else calm=0; last=$now; fi; done
for s in embb urllc mmtc; do until k exec deploy/oai-ue-$s -- ip link show oaitun_ue1 >/dev/null 2>&1; do sleep 3; done; done
sleep 20
MEC=$(k get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
mkdir -p results; OUT="results/stable-$(date +%Y%m%d-%H%M%S).txt"; TMP=$(mktemp)
echo "target MEC $MEC  rounds=$R pings=$P interval=$IV" | tee "$OUT"
for r in $(seq "$R"); do
  for s in embb urllc mmtc; do
    line=$(k exec deploy/oai-ue-$s -- ping -c "$P" -i "$IV" -I oaitun_ue1 "$MEC" 2>&1 | tail -1)
    avg=$(echo "$line" | awk -F/ 'NF>=7{print $5}')
    if [ -z "$avg" ]; then echo "round $r $s: FAILED ($line)" | tee -a "$OUT"; continue; fi
    echo "round $r $s: $line" | tee -a "$OUT"; echo "$s $avg" >> "$TMP"
  done
done
echo "--- mean of the per-round averages" | tee -a "$OUT"
awk '{s[$1]+=$2; n[$1]++; if(!($1 in mn)||$2<mn[$1])mn[$1]=$2; if($2>mx[$1])mx[$1]=$2} END{for(k in s) printf "%-6s %.2f ms  (rounds: %d, best %.2f, worst %.2f)\n",k,s[k]/n[k],n[k],mn[k],mx[k]}' "$TMP" | sort | tee -a "$OUT"
rm -f "$TMP"; echo "saved: $OUT"
