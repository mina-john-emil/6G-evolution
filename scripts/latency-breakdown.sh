#!/usr/bin/env bash
# Delay of each segment of the OAI path (UE -> DU -> CU-UP -> UPF -> MEC) for one slice.
#   ./scripts/latency-breakdown.sh [embb|urllc|mmtc] [pings=30]
# Starts tcpdump (ephemeral netshoot containers) at 4 points, pings the MEC once per second,
# then scripts/breakdown.py matches every ping across the 4 captures.
set -euo pipefail
cd "$(dirname "$0")/.."
S=${1:-embb}; N=${2:-30}; NS=open5gs; ID=$(date +%H%M%S)
k() { kubectl -n "$NS" "$@"; }
OUT="results/breakdown-$S-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"

# RAN up, only this slice's UE running
k scale deploy/ueransim --replicas=0 >/dev/null 2>&1 || true
for d in oai-cucp oai-cuup-embb oai-cuup-urllc oai-cuup-mmtc oai-du-$S; do k scale deploy/$d --replicas=1 >/dev/null; done
for u in embb urllc mmtc; do [ "$u" = "$S" ] || k scale deploy/oai-ue-$u --replicas=0 >/dev/null; done
k scale deploy/oai-ue-$S --replicas=1 >/dev/null
for d in oai-cucp oai-cuup-$S oai-du-$S oai-ue-$S; do k rollout status deploy/$d --timeout=180s >/dev/null; done
until k exec deploy/oai-ue-$S -- ip link show oaitun_ue1 >/dev/null 2>&1; do sleep 2; done
sleep 20

pod() { k get pod -l app="$1" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}'; }
pip() { k get pod "$1" -o jsonpath='{.status.podIP}'; }
UE=$(pod oai-ue-$S); DU=$(pod oai-du-$S); CU=$(pod oai-cuup-$S); UPF=$(pod open5gs-upf-$S)
DU_IP=$(pip $DU); CU_IP=$(pip $CU); UPF_IP=$(pip $UPF)
MEC=$(k get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
echo "UE=$UE DU=$DU($DU_IP) CU-UP=$CU($CU_IP) UPF=$UPF($UPF_IP) MEC=$MEC" | tee "$OUT/pods.txt"

W=$((N + 40))
cap() { # pod container iface filter
  k debug "$1" --image=nicolaka/netshoot --profile=netadmin -c "$2" --quiet -- \
    sh -c "timeout $W tcpdump -i $3 -nn -tt -l '$4'" >/dev/null
}
cap $UE  c-ue-$ID   oaitun_ue1 "icmp"
cap $DU  c-du-$ID   any        "udp port 2153 and host $CU_IP and greater 100"
cap $CU  c-cuup-$ID any        "(udp port 2153 and host $DU_IP and greater 100) or (udp port 2152 and host $UPF_IP and greater 100)"
cap $UPF c-upf-$ID  ogstun     "icmp"

echo "waiting for the 4 captures to start (first run pulls the image) ..."
for p in "$UE c-ue-$ID" "$DU c-du-$ID" "$CU c-cuup-$ID" "$UPF c-upf-$ID"; do
  set -- $p
  for _ in $(seq 1 90); do k logs "$1" -c "$2" 2>&1 | grep -q "listening on" && break; sleep 2; done
done

echo "pinging $N x 1s ..."
k exec "$UE" -- ping -c "$N" -i 1 -I oaitun_ue1 "$MEC" > "$OUT/ping.txt" || true
sleep 3
k logs $UE  -c c-ue-$ID   > "$OUT/ue.txt"
k logs $DU  -c c-du-$ID   > "$OUT/du.txt"
k logs $CU  -c c-cuup-$ID > "$OUT/cuup.txt"
k logs $UPF -c c-upf-$ID  > "$OUT/upf.txt"
tail -2 "$OUT/ping.txt"
python3 scripts/breakdown.py "$OUT" "$DU_IP" "$CU_IP" "$UPF_IP" | tee "$OUT/summary.txt"
echo "raw captures + summary: $OUT/"
