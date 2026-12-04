#!/usr/bin/env bash
set -euo pipefail
NS=open5gs
kubectl -n $NS get pods
for s in embb urllc mmtc; do
  echo "===== slice $s ====="
  for o in embb urllc mmtc; do kubectl -n $NS scale deploy/oai-ue-$o --replicas=0 >/dev/null; done
  kubectl -n $NS scale deploy/oai-ue-$s --replicas=1
  kubectl -n $NS rollout status deploy/oai-ue-$s --timeout=180s
  sleep 40
  kubectl -n $NS exec deploy/oai-ue-$s -- ip -br addr show oaitun_ue1
  kubectl -n $NS exec deploy/oai-ue-$s -- ping -I oaitun_ue1 -c 5 8.8.8.8 | tail -3
done
