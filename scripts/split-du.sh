#!/usr/bin/env bash
# One OAI DU (own cell + own rfsim server) per slice, so all 3 UEs can run at once.
#   ./scripts/split-du.sh        generates oran/ files, run from the repo root. Re-runnable.
set -euo pipefail
cd "$(dirname "$0")/.."
O=oran; IMG=021686096644.dkr.ecr.us-east-1.amazonaws.com
[ -f $O/configs/du.conf.orig ] || cp $O/configs/du.conf $O/configs/du.conf.orig   # keep the pre-split file
[ -f $O/k8s/du.yaml.orig ]  || cp $O/k8s/du.yaml  $O/k8s/du.yaml.orig
[ -f $O/k8s/ue.yaml.orig ]  || cp $O/k8s/ue.yaml  $O/k8s/ue.yaml.orig
[ -f $O/kustomization.yaml.orig ] || cp $O/kustomization.yaml $O/kustomization.yaml.orig
[ -f scripts/oran-reset.sh.orig ] || cp scripts/oran-reset.sh scripts/oran-reset.sh.orig

SL=(embb urllc mmtc); SST=(1 2 3); CELL=(100 101 102); PCI=(1 2 3)
: > $O/k8s/du.yaml; : > $O/k8s/ue.yaml

for i in 0 1 2; do
  s=${SL[$i]}; sst=${SST[$i]}
  # --- DU config: from the ORIGINAL du.conf, unique cell id / PCI, only this slice advertised
  c=$O/configs/du-$s.conf
  cp $O/configs/du.conf.orig $c
  sed -i "s/nr_cellid = 100L;/nr_cellid = ${CELL[$i]}L;/; s/physCellId = 1;/physCellId = ${PCI[$i]};/" $c
  perl -0pi -e "s/snssaiList = \(\s*\{ sst = 1 \},\s*\{ sst = 2 \},\s*\{ sst = 3 \} \)/snssaiList = ( { sst = $sst } )/" $c
  if [ "$s" != urllc ]; then   # eMBB / mMTC DU: DL-heavy DDDSU, relaxed timing (the pre-lowdelay profile)
    sed -i 's/min_rxtxtime = [0-9]*;/min_rxtxtime = 6;/; s/nrofDownlinkSlots = [0-9]*;/nrofDownlinkSlots = 3;/; s/nrofUplinkSlots = [0-9]*;/nrofUplinkSlots = 1;/; /sl_ahead/d' $c
  else                         # URLLC DU: UL-friendly DDSUU, tight timing
    sed -i 's/min_rxtxtime = [0-9]*;/min_rxtxtime = 3;/; s/nrofDownlinkSlots = [0-9]*;/nrofDownlinkSlots = 2;/; s/nrofUplinkSlots = [0-9]*;/nrofUplinkSlots = 2;/' $c
    grep -q sl_ahead $c || sed -i 's/clock_src = "internal";/clock_src = "internal";\n       sl_ahead = 1;/' $c
  fi
  # --- DU Deployment + Service
  cat >> $O/k8s/du.yaml <<YAML
# DU for slice $s (own cell, own rfsim server). F1 -> CU-CP / CU-UP-$s
apiVersion: v1
kind: Service
metadata: { name: oai-du-$s, namespace: open5gs }
spec:
  clusterIP: None
  publishNotReadyAddresses: true
  selector: { app: oai-du-$s }
  ports:
    - { name: rfsim, port: 4043, protocol: TCP }
    - { name: f1u,   port: 2153, protocol: UDP }
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: oai-du-$s, namespace: open5gs }
spec:
  replicas: 1
  strategy: { type: Recreate }
  selector: { matchLabels: { app: oai-du-$s } }
  template:
    metadata: { labels: { app: oai-du-$s, tier: du } }
    spec:
      nodeSelector:
        sixg/ran: "true"                     # dedicated RAN nodes: one DU (+ its UE) per node
      tolerations:
        - { key: sixg/ran, operator: Equal, value: "true", effect: NoSchedule }
      affinity:
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            - labelSelector:
                matchLabels: { tier: du }
              topologyKey: kubernetes.io/hostname
      containers:
        - name: du
          image: $IMG/oai-gnb:v1
          env:
            - name: POD_IP
              valueFrom: { fieldRef: { fieldPath: status.podIP } }
            - { name: DU_NAME, value: "gNB-DU-$s" }
            - { name: DU_ID,   value: "0x0C0$((i+1))" }
          command: ["/bin/sh", "-c"]
          args:
            - |
              resolve() { until ip=\$(getent hosts "\$1" | awk '{print \$1; exit}'); [ -n "\$ip" ]; do sleep 2; done; echo "\$ip"; }
              CUCP_IP=\$(resolve oai-cucp.open5gs.svc.cluster.local)
              echo "POD=\$POD_IP CUCP=\$CUCP_IP NAME=\$DU_NAME ID=\$DU_ID"
              sed -e "s/__POD_IP__/\$POD_IP/g" -e "s/__CUCP_IP__/\$CUCP_IP/g" \\
                  -e "s/__DU_NAME__/\$DU_NAME/g" -e "s/__DU_ID__/\$DU_ID/g" \\
                  /config/du.conf > /tmp/du.conf
              BIN=\$(command -v nr-softmodem || find /opt /usr/local -name nr-softmodem -type f 2>/dev/null | head -1)
              [ -x "\$BIN" ] || { echo "ERROR: nr-softmodem binary not found in image"; sleep 3600; exit 1; }
              exec \$BIN --rfsim -O /tmp/du.conf
          resources:
            requests: { cpu: 800m, memory: 2Gi }
            limits:   { cpu: 1500m, memory: 6Gi }
          volumeMounts:
            - { name: config, mountPath: /config }
      volumes:
        - name: config
          configMap:
            name: oai-du-$s-conf
            items: [ { key: du-$s.conf, path: du.conf } ]
---
YAML
  # --- UE Deployment, pointed at its own DU
  cat >> $O/k8s/ue.yaml <<YAML
# UE for slice $s, attached to its own DU (oai-du-$s). All three can run at the same time.
apiVersion: apps/v1
kind: Deployment
metadata: { name: oai-ue-$s, namespace: open5gs }
spec:
  replicas: 1
  selector: { matchLabels: { app: oai-ue-$s } }
  template:
    metadata: { labels: { app: oai-ue-$s } }
    spec:
      tolerations:
        - { key: sixg/ran, operator: Equal, value: "true", effect: NoSchedule }
      affinity:
        podAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            - labelSelector:
                matchLabels: { app: oai-du-$s }
              topologyKey: kubernetes.io/hostname
      containers:
        - name: ue
          image: $IMG/oai-nr-ue:v1
          securityContext:
            capabilities:
              add: ["NET_ADMIN"]
          env:
            - { name: UE_CONF, value: "ue-$s.conf" }
          command: ["/bin/sh", "-c"]
          args:
            - |
              resolve() { until ip=\$(getent hosts "\$1" | awk '{print \$1; exit}'); [ -n "\$ip" ]; do sleep 2; done; echo "\$ip"; }
              DU_IP=\$(resolve oai-du-$s.open5gs.svc.cluster.local)
              K="\$(cat /run/ue-auth/k)"; OPC="\$(cat /run/ue-auth/opc)"
              echo "DU=\$DU_IP CONF=\$UE_CONF"
              sed -e "s/__UE_K__/\$K/" -e "s/__UE_OPC__/\$OPC/" /config/\$UE_CONF > /tmp/ue.conf
              BIN=\$(command -v nr-uesoftmodem || find /opt /usr/local -name nr-uesoftmodem -type f 2>/dev/null | head -1)
              [ -x "\$BIN" ] || { echo "ERROR: nr-uesoftmodem binary not found in image"; sleep 3600; exit 1; }
              exec \$BIN -r 106 --numerology 1 --band 78 -C 3619200000 --ssb 516 --rfsim -O /tmp/ue.conf --rfsimulator.serveraddr \$DU_IP
          resources:
            requests: { cpu: 200m, memory: 512Mi }
            limits:   { memory: 2Gi }
          volumeMounts:
            - { name: config, mountPath: /config }
            - { name: dev-net-tun, mountPath: /dev/net/tun }
            - { name: ue-auth, mountPath: /run/ue-auth, readOnly: true }
      volumes:
        - name: config
          configMap: { name: oai-ue-conf }
        - name: dev-net-tun
          hostPath: { path: /dev/net/tun, type: CharDevice }
        - name: ue-auth
          secret: { secretName: ue-auth }
---
YAML
done
# strip trailing '---' of the last doc
for f in $O/k8s/du.yaml $O/k8s/ue.yaml; do sed -i '$ d' $f; done

cat > $O/kustomization.yaml <<'YAML'
# Run from the repo root:  kubectl apply -k oran/
namespace: open5gs
resources:
  - k8s/cucp.yaml
  - k8s/cuup.yaml
  - k8s/du.yaml
  - k8s/ue.yaml
generatorOptions:
  disableNameSuffixHash: true     # keep fixed ConfigMap names
configMapGenerator:
  - name: oai-cucp-conf
    files: [cucp.conf=configs/cucp.conf]
  - name: oai-cuup-conf
    files: [cuup.conf=configs/cuup.conf]
  - name: oai-du-embb-conf
    files: [du-embb.conf=configs/du-embb.conf]
  - name: oai-du-urllc-conf
    files: [du-urllc.conf=configs/du-urllc.conf]
  - name: oai-du-mmtc-conf
    files: [du-mmtc.conf=configs/du-mmtc.conf]
  - name: oai-ue-conf
    files:
      - ue-embb.conf=configs/ue-embb.conf
      - ue-urllc.conf=configs/ue-urllc.conf
      - ue-mmtc.conf=configs/ue-mmtc.conf
YAML

# scripts that referenced the single 'oai-du'
sed -i 's/ oai-du oai-cuup-embb/ oai-du-embb oai-du-urllc oai-du-mmtc oai-cuup-embb/' scripts/oran-reset.sh
sed -i 's/oai-cuup-mmtc oai-du)/oai-cuup-mmtc oai-du-embb oai-du-urllc oai-du-mmtc)/' scripts/measure-rtt.sh
sed -i 's/oai-cuup-mmtc oai-du; do/oai-cuup-mmtc oai-du-embb oai-du-urllc oai-du-mmtc; do/g' scripts/slice-load-test-oai.sh 2>/dev/null || true
echo "done. configs: $(ls $O/configs | grep '^du-')"
