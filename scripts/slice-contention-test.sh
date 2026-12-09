#!/usr/bin/env bash
# All 3 slices at once (one DU + one UE each). URLLC RTT idle vs while eMBB and mMTC are loaded.
#   ./scripts/slice-contention-test.sh        (RAN up:  ./scripts/oran-reset.sh && wait for pods Running)
set -uo pipefail
NS=open5gs; SIZE=${SIZE:-1200}; GAP=${GAP:-0.005}; DUR=${DUR:-25}
k() { kubectl -n "$NS" "$@"; }
for s in embb urllc mmtc; do
  k rollout status deploy/oai-ue-$s --timeout=180s >/dev/null 2>&1 || { echo "oai-ue-$s not ready"; exit 1; }
  ok=0; for _ in $(seq 1 60); do k exec deploy/oai-ue-$s -- ip link show oaitun_ue1 >/dev/null 2>&1 && { ok=1; break; }; sleep 2; done
  [ $ok = 1 ] || { echo "$s: UE never attached (check: kubectl -n $NS logs deploy/oai-ue-$s | tail -40)"; exit 1; }
  echo "$s UE up: $(k exec deploy/oai-ue-$s -- ip -4 -br addr show oaitun_ue1 | awk '{print $3}')"
done
sleep 20
MEC=$(k get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
mkdir -p results; OUT="results/slice-contention-$(date +%Y%m%d-%H%M%S).txt"
echo "target MEC $MEC  load on embb+mmtc: ping -s $SIZE -i $GAP for ${DUR}s" | tee "$OUT"
rtt() { k exec deploy/oai-ue-$1 -- ping -c 100 -i 0.1 -I oaitun_ue1 "$MEC" 2>&1 | tail -2 | tr '\n' ' '; }
for s in embb urllc mmtc; do printf '%-6s IDLE: %s\n' "$s" "$(rtt $s)" | tee -a "$OUT"; done
for s in embb mmtc; do
  k exec deploy/oai-ue-$s -- timeout "$DUR" ping -q -s "$SIZE" -i "$GAP" -I oaitun_ue1 "$MEC" >/dev/null 2>&1 &
done
sleep 3
printf '%-6s LOADED (embb+mmtc flooding): %s\n' urllc "$(rtt urllc)" | tee -a "$OUT"
wait 2>/dev/null
echo "saved: $OUT"
