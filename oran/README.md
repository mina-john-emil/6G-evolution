# OAI disaggregated RAN on the Open5GS EKS cluster

Replaces the monolithic UERANSIM gNB with an OAI split RAN (rfsim, no radio hardware):
CU-CP + 3 CU-UP (one per slice) + 1 DU + UEs. Core (Open5GS) is unchanged. Namespace: `open5gs`.

## Layout (this folder is `oai-ran/`)
    configs/   cucp.conf cuup.conf du.conf ue-embb.conf ue-urllc.conf ue-mmtc.conf   (OAI configs, hand-written)
    k8s/       cucp.yaml cuup.yaml du.yaml ue.yaml                                    (Deployments + headless Services)
    kustomization.yaml                                                               (builds the ConfigMaps from configs/)

Config placeholders are filled in by each pod's start command (sed): `__POD_IP__`, `__AMF_IP__`, `__CUCP_IP__`,
`__CUUP_NAME__/__CUUP_ID__/__SST__` (set per CU-UP Deployment), `__DU_NAME__/__DU_ID__`, `__UE_K__/__UE_OPC__` (from secret `ue-auth`).

## Prerequisites (check before deploying)
1. Core healthy: `kubectl -n open5gs get pods` -> all 1/1 Running (UDM needs secret `open5gs-udm-hnet`).
2. Subscribers in MongoDB: IMSIs 999700000000002..4 with K/OPc equal to secret `ue-auth` (keys `k`, `opc`).
3. Images in ECR (us-east-1, account 021686096644), tag `v1`:
   `oai-gnb` (CU-CP and DU), `oai-nr-cuup`, `oai-nr-ue` — mirrored from docker.io/oaisoftwarealliance/*:develop
   (pin a release tag instead of `develop` when stable).
4. Node capacity: DU ~0.8-1.5 vCPU and UE ~0.5-1 vCPU (rfsim busy-polls). Nodes are m7i-flex.large (2 vCPU).
5. SCTP between pods must work (F1-C, E1, NGAP). VPC CNI supports it; node SG already allows all node-to-node traffic.

## Deploy
    kubectl -n open5gs scale deploy/ueransim --replicas=0
    kubectl apply -k .
    kubectl -n open5gs get pods -w

## Verify, in order
    kubectl -n open5gs logs deploy/open5gs-amf | grep -iE "gNB|ng-path"      # CU-CP registered at AMF (NGAP)
    kubectl -n open5gs logs deploy/oai-cucp | grep -iE "E1|F1" | tail         # CU-UPs (E1) and DU (F1) set up
    kubectl -n open5gs logs deploy/oai-du | tail -30                          # cell up
    kubectl -n open5gs logs deploy/oai-ue-embb | tail -40                     # registered, PDU session
    kubectl -n open5gs exec deploy/oai-ue-embb -- ping -I oaitun_ue1 -c 3 8.8.8.8

Slices: only ONE UE can run at a time (one rfsim DU = one UE). Switch:
    kubectl -n open5gs scale deploy/oai-ue-embb --replicas=0
    kubectl -n open5gs scale deploy/oai-ue-urllc --replicas=1     # UE IP expected in 10.46.0.0/24 (mmtc: 10.47.0.0/24, embb: 10.45.0.0/16)

## Known unverified points (fix here first if something fails)
- Binary lookup uses `command -v` then `find /opt /usr/local`; check pod logs for "binary not found".
- Config parameter names follow OAI `develop` (Nov 2026). cucp.conf and du.conf were parse-tested in the image; cuup.conf and ue-*.conf not yet.
- Whether the CU-CP picks the matching CU-UP per slice depends on the OAI release; check CU-CP logs for the E1 bearer setup target.
- Open5GS UPF must route the urllc/mmtc DNNs (SMF subnets 10.46.0.0/24, 10.47.0.0/24 already defined).

## Troubleshooting
    kubectl -n open5gs describe pod <pod> | tail -25
    kubectl -n open5gs logs <pod> --previous
    kubectl -n open5gs get events --sort-by=.lastTimestamp | tail -20
After editing anything in configs/:  `kubectl apply -k . && kubectl -n open5gs rollout restart deploy/oai-cucp deploy/oai-cuup-embb deploy/oai-cuup-urllc deploy/oai-cuup-mmtc deploy/oai-du`
