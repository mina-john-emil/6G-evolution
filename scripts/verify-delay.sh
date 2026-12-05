#!/usr/bin/env bash
set -euo pipefail
NS=open5gs
echo "RTT من الـ UE لحد الـ UPF gateway لكل slice (UERANSIM)"
for i in 0 1 2; do
  gw="10.4$((5+i)).0.1"
  echo "== uesimtun$i -> $gw"
  kubectl -n $NS exec deploy/ueransim -c ue -- ping -c 50 -i 0.2 -I uesimtun$i $gw | tail -2
done
