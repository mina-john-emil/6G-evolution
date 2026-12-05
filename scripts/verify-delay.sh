#!/usr/bin/env bash
set -euo pipefail
NS=open5gs
MEC_IP=$(kubectl -n $NS get pod -l app=mec -o jsonpath='{.items[0].status.podIP}')
for iv in 0.2 0.01; do
  echo "##### ping interval ${iv}s (UERANSIM, no radio)"
  for i in 0 1 2; do
    gw="10.4$((5+i)).0.1"
    echo "== uesimtun$i -> UPF gateway $gw"
    kubectl -n $NS exec deploy/ueransim -c ue -- ping -c 100 -i $iv -I uesimtun$i $gw | tail -2
    echo "== uesimtun$i -> MEC pod $MEC_IP"
    kubectl -n $NS exec deploy/ueransim -c ue -- ping -c 100 -i $iv -I uesimtun$i $MEC_IP | tail -2
  done
done
