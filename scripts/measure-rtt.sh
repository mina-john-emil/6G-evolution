#!/usr/bin/env bash
# RTT from the UE to the MEC pod (which sits next to the UPFs), per slice.
#   ./scripts/measure-rtt.sh baseline   # plain pod network: no RAN, no UPF  (the cluster floor)
#   ./scripts/measure-rtt.sh core       # UERANSIM (no radio) -> UPF -> MEC
#   ./scripts/measure-rtt.sh oai        # OAI RAN (simulated radio) -> UPF -> MEC
# optional: packets (default 100) and interval in seconds (default 0.2)
set -euo pipefail
NS=open5gs; MODE=${1:-core}; N=${2:-20}; IV=${3:-0.01}

SLICES=(embb urllc mmtc)
OAI_RAN=(oai-cucp oai-cuup-embb oai-cuup-urllc oai-cuup-mmtc oai-du-embb oai-du-urllc oai-du-mmtc)
OAI_UE=(oai-ue-embb oai-ue-urllc oai-ue-mmtc)
k() { kubectl -n "$NS" "$@"; }
wait_for() { local what=$1; shift
  for _ in $(seq 1 90); do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 2; done
  echo "TIMEOUT waiting for: $what" >&2; return 1; }

MEC_IP=$(k get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
mkdir -p results; OUT="results/rtt-$MODE-$(date +%Y%m%d-%H%M%S).txt"
echo "mode=$MODE packets=$N interval=${IV}s target=MEC $MEC_IP" | tee "$OUT"

ping_slice() { # label ref container dev
  local label=$1 ref=$2 cont=$3 dev=$4 ca=() ia=() r
  [ -n "$cont" ] && ca=(-c "$cont")
  [ -n "$dev" ]  && ia=(-I "$dev")
  r=$(k exec "$ref" "${ca[@]}" -- ping -c "$N" -i "$IV" "${ia[@]}" "$MEC_IP" | tail -2 | tr '\n' ' ')
  printf '%-8s %s\n' "$label" "$r" | tee -a "$OUT"
}

case "$MODE" in
  baseline)
    k scale deploy/ueransim --replicas=1 >/dev/null
    wait_for "ueransim ready" k rollout status deploy/ueransim --timeout=5s
    ping_slice pod-net deploy/ueransim ue ""
    ;;
  core)
    for d in "${OAI_UE[@]}" "${OAI_RAN[@]}"; do k scale deploy/$d --replicas=0 >/dev/null 2>&1 || true; done
    k scale deploy/ueransim --replicas=1 >/dev/null
    wait_for "ueransim ready" k rollout status deploy/ueransim --timeout=5s
    wait_for "3 uesimtun" bash -c "[ \$(kubectl -n $NS exec deploy/ueransim -c ue -- ip -br addr | grep -c uesimtun) -eq 3 ]"
    sleep 5
    for i in 0 1 2; do ping_slice "${SLICES[$i]}" deploy/ueransim ue "uesimtun$i"; done
    ;;
  oai)
    k scale deploy/ueransim --replicas=0 >/dev/null
    for d in "${OAI_RAN[@]}"; do k scale deploy/$d --replicas=1 >/dev/null; done
    for d in "${OAI_RAN[@]}"; do wait_for "$d ready" k rollout status deploy/$d --timeout=5s; done
    sleep 20
    for s in "${SLICES[@]}"; do
      for u in "${OAI_UE[@]}"; do k scale deploy/$u --replicas=0 >/dev/null; done
      k scale deploy/oai-ue-$s --replicas=1 >/dev/null
      wait_for "oai-ue-$s ready" k rollout status deploy/oai-ue-$s --timeout=5s
      wait_for "oaitun_ue1 on $s" k exec deploy/oai-ue-$s -- ip link show oaitun_ue1
      sleep 20
      ping_slice "$s" "deploy/oai-ue-$s" "" oaitun_ue1
    done
    ;;
  *) echo "usage: $0 baseline|core|oai [packets] [interval_s]"; exit 1 ;;
esac
echo "saved: $OUT"

