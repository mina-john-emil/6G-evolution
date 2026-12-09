// Per-slice QoS profile = one NSI. Single place to edit 5QI / ARP / AMBR.
//   5QI : 3GPP TS 23.501 Table 5.7.4-1 (default QoS flow must be NON-GBR)
//   ARP : priority_level 1 (highest) .. 15 ; pre_emption_capability / vulnerability: 1 = disabled, 2 = enabled
//   AMBR: unit 0=bps 1=Kbps 2=Mbps 3=Gbps 4=Tbps  (kept equal to the tc shaping in core/open5gs-core/values.yaml)
const K = process.env.K, OPC = process.env.OPC;
const mbps = (dl, ul) => ({ downlink: { value: dl, unit: 2 }, uplink: { value: ul, unit: 2 } });

const SLICES = {
  embb:  { sst: 1, dnn: 'internet', fiveqi: 8,  // non-GBR, PDB 300 ms, PER 1e-6, buffered video / TCP, premium
           arp: { priority_level: 8,  pre_emption_capability: 1, pre_emption_vulnerability: 2 }, ambr: mbps(100, 50) },
  urllc: { sst: 2, dnn: 'urllc',    fiveqi: 80, // non-GBR, PDB 10 ms,  PER 1e-6, low-latency eMBB / AR
           arp: { priority_level: 2,  pre_emption_capability: 2, pre_emption_vulnerability: 1 }, ambr: mbps(20, 20) },
  mmtc:  { sst: 3, dnn: 'mmtc',     fiveqi: 9,  // non-GBR, PDB 300 ms, PER 1e-6, background / delay-tolerant IoT
           arp: { priority_level: 15, pre_emption_capability: 1, pre_emption_vulnerability: 2 }, ambr: mbps(1, 1) },
};

const sl = (p, def) => {
  const s = { sst: p.sst, session: [{ name: p.dnn, type: 3, ambr: p.ambr,
                                      qos: { index: p.fiveqi, arp: p.arp } }] };
  if (def) s.default_indicator = true;
  return s;
};
const ueAmbr = (profiles) => profiles.reduce((m, p) => ({   // UE-AMBR = largest slice AMBR
  downlink: p.ambr.downlink.value > m.downlink.value ? p.ambr.downlink : m.downlink,
  uplink:   p.ambr.uplink.value   > m.uplink.value   ? p.ambr.uplink   : m.uplink }), mbps(0, 0));

const { embb, urllc, mmtc } = SLICES;
const subs = {
  '999700000000002': [embb],
  '999700000000003': [urllc],
  '999700000000004': [mmtc],
  '999700000000005': [embb, urllc, mmtc],   // multi-slice UE, embb is the default slice
  '999700000000006': [urllc],
};
for (const [imsi, profiles] of Object.entries(subs)) {
  db.subscribers.updateOne({ imsi: imsi }, { $set: {
    imsi: imsi, security: { k: K, opc: OPC, amf: '8000' }, ambr: ueAmbr(profiles),
    slice: profiles.map((p, i) => sl(p, i === 0)),
    access_restriction_data: 32, subscriber_status: 0, network_access_mode: 0,
    subscribed_rau_tau_timer: 12, schema_version: 1, __v: 0 } }, { upsert: true });
}
print('subscribers in DB: ' + db.subscribers.countDocuments());
