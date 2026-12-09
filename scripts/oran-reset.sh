#!/usr/bin/env bash
# After editing anything in oran/ : stop the whole OAI RAN, re-apply the manifests/configs.
# (measure-rtt.sh oai starts everything again in the right order.)
set -euo pipefail
cd "$(dirname "$0")/.."
NS=open5gs
for d in oai-ue-embb oai-ue-urllc oai-ue-mmtc oai-du-embb oai-du-urllc oai-du-mmtc oai-cuup-embb oai-cuup-urllc oai-cuup-mmtc oai-cucp; do
  kubectl -n $NS scale deploy/$d --replicas=0 >/dev/null 2>&1 || true
done
sleep 10
kubectl apply -k oran/

