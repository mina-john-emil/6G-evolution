#!/usr/bin/env bash
# Staged low-delay edits for the OAI RAN. Edits files only; deploy/measure yourself:
#   ./scripts/lowdelay.sh A|B|C     apply a stage (stages stack: B needs A, C is independent)
#   ./scripts/lowdelay.sh rollback  restore the files saved before the first stage
#   then: ./scripts/oran-reset.sh && ./scripts/measure-rtt.sh oai 100 0.2
#
# A  SYS_NICE for DU+UE (real-time thread priority), drop CPU limits on DU/CU-CP/CU-UP
# B  CU-CP + CU-UPs pinned to the DU node (podAffinity), cpu request 100m so they fit
# C  -E (3/4 sampling rate) on BOTH DU and UE   <- may break attach; roll back if so
set -euo pipefail
cd "$(dirname "$0")/.."
K=oran/k8s; BAK=.lowdelay-bak
FILES="$K/du.yaml $K/ue.yaml $K/cucp.yaml $K/cuup.yaml"
save() { [ -d $BAK ] || { mkdir -p $BAK; for f in $FILES oran/configs/du.conf; do cp --parents "$f" $BAK/; done; echo "backup -> $BAK/"; }; }
affinity() { sed -i '/^      containers:/i\      affinity:\n        podAffinity:\n          requiredDuringSchedulingIgnoredDuringExecution:\n            - labelSelector:\n                matchLabels: { app: oai-du }\n              topologyKey: kubernetes.io/hostname' "$1"; }
case "${1:-}" in
  A)
    save
    grep -q SYS_NICE $K/du.yaml || sed -i '/^          image: .*oai-gnb:v1/a\          securityContext:\n            capabilities:\n              add: ["SYS_NICE"]' $K/du.yaml
    sed -i 's/add: \["NET_ADMIN"\]/add: ["NET_ADMIN", "SYS_NICE"]/' $K/ue.yaml
    sed -i 's/limits:   { cpu: 1500m, memory: 6Gi }/limits:   { memory: 6Gi }/' $K/du.yaml
    sed -i 's/limits:   { cpu: 500m, memory: 1Gi }/limits:   { memory: 1Gi }/' $K/cucp.yaml $K/cuup.yaml ;;
  B)
    save
    grep -q podAffinity $K/cucp.yaml || affinity $K/cucp.yaml
    [ "$(grep -c podAffinity $K/cuup.yaml)" -ge 3 ] || affinity $K/cuup.yaml
    sed -i 's/requests: { cpu: 200m, memory: 256Mi }/requests: { cpu: 100m, memory: 256Mi }/' $K/cucp.yaml $K/cuup.yaml ;;
  C)
    save
    sed -i 's/exec \$BIN --rfsim -O \/tmp\/du.conf/exec $BIN --rfsim -E -O \/tmp\/du.conf/' $K/du.yaml
    sed -i 's/--rfsim -O \/tmp\/ue.conf/--rfsim -E -O \/tmp\/ue.conf/' $K/ue.yaml ;;
  rollback)
    [ -d $BAK ] || { echo "no backup"; exit 1; }
    (cd $BAK && find . -type f | while read -r f; do cp "$f" "../$f"; done); echo restored ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
grep -cE "SYS_NICE|podAffinity| -E " $K/*.yaml || true
echo "now run: ./scripts/oran-reset.sh && ./scripts/measure-rtt.sh oai 100 0.2"
