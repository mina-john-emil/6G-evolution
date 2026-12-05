#!/usr/bin/env bash
set -euo pipefail
NS=open5gs
for iv in 0.2 0.01; do
  echo "##### ping interval ${iv}s (UE -> UPF gateway, UERANSIM, no radio)"
  for i in 0 1 2; do
    gw="10.4$((5+i)).0.1"
    echo "== uesimtun$i -> $gw"
    kubectl -n $NS exec deploy/ueransim -c ue -- ping -c 100 -i $iv -I uesimtun$i $gw | tail -2
  done
done
