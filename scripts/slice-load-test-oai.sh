#!/usr/bin/env bash
# Per-slice RTT IDLE vs UNDER LOAD through the OAI RAN (one UE at a time). Needs only ping.
# The load (~2 Mbit/s each way) is above the mMTC UPF limit (1 Mbit/s) and below the URLLC/eMBB limits,
# so it shows the per-slice UPF shaping without overloading the simulated radio.
#   ./scripts/slice-load-test-oai.sh            (RAN must be deployed: ./scripts/oran-reset.sh)
set -uo pipefail
NS=open5gs; SL=(embb urllc mmtc); SIZE=${SIZE:-1200}; GAP=${GAP:-0.005}
k() { kubectl -n "$NS" "$@"; }
k scale deploy/ueransim --replicas=0 >/dev/null 2>&1 || true
for d in oai-cucp oai-cuup-embb oai-cuup-urllc oai-cuup-mmtc oai-du-embb oai-du-urllc oai-du-mmtc; do k scale deploy/$d --replicas=1 >/dev/null; done
for d in oai-cucp oai-cuup-embb oai-cuup-urllc oai-cuup-mmtc oai-du-embb oai-du-urllc oai-du-mmtc; do k rollout status deploy/$d --timeout=180s >/dev/null; done
sleep 20
MEC=$(k get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
mkdir -p results; OUT="results/slice-load-oai-$(date +%Y%m%d-%H%M%S).txt"
echo "target MEC $MEC  load: ping -s $SIZE -i $GAP  (rtt min/avg/max/mdev)" | tee "$OUT"
for s in "${SL[@]}"; do
  for u in "${SL[@]}"; do k scale deploy/oai-ue-$u --replicas=0 >/dev/null; done
  k scale deploy/oai-ue-$s --replicas=1 >/dev/null
  k rollout status deploy/oai-ue-$s --timeout=180s >/dev/null
  ok=0; for _ in $(seq 1 60); do k exec deploy/oai-ue-$s -- ip link show oaitun_ue1 >/dev/null 2>&1 && { ok=1; break; }; sleep 2; done
  [ $ok = 1 ] || { echo "$s: UE never attached, skipping" | tee -a "$OUT"; continue; }
  sleep 20
  rtt() { k exec deploy/oai-ue-$s -- ping -c 50 -i 0.1 -I oaitun_ue1 "$MEC" 2>&1 | tail -2 | tr '\n' ' '; }
  idle=$(rtt)
  k exec deploy/oai-ue-$s -- timeout 20 ping -q -s "$SIZE" -i "$GAP" -I oaitun_ue1 "$MEC" >/dev/null 2>&1 &
  FL=$!; sleep 3
  load=$(rtt)
  wait $FL 2>/dev/null
  printf '%-6s IDLE: %s\n%-6s LOAD: %s\n' "$s" "$idle" "" "$load" | tee -a "$OUT"
done
echo "saved: $OUT"
