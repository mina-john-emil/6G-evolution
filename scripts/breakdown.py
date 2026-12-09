#!/usr/bin/env python3
"""Round-trip delay per segment from 4 tcpdump logs (tcpdump -nn -tt).
usage: breakdown.py DIR [DU_IP CUUP_IP UPF_IP]   (IPs are read from DIR/pods.txt if omitted)
DIR has ue.txt du.txt cuup.txt upf.txt.  Every segment is a ROUND-TRIP (uplink + downlink) so that clock
offsets between pods/nodes cancel out; the segments add up to the UE ping RTT."""
import re, sys, statistics as st
d = sys.argv[1]
if len(sys.argv) >= 5: DU, CUUP, UPF = sys.argv[2:5]
else:  # read the pod IPs saved by latency-breakdown.sh in DIR/pods.txt
    t = open(f'{d}/pods.txt').read()
    DU, CUUP, UPF = (re.search(r'%s=\S+?\(([\d.]+)\)' % k, t)[1] for k in ('DU', 'CU-UP', 'UPF'))
icmp = re.compile(r'^(\d+\.\d+) .*?IP \S+ > \S+: ICMP echo (request|reply), id \d+, seq (\d+)')
udp  = re.compile(r'^(\d+\.\d+) .*?IP (\S+)\.(\d+) > (\S+)\.(\d+): UDP, length (\d+)')
def read(name): return open(f'{d}/{name}', errors='ignore').read().splitlines()
def icmps(name):
    r = {'request': {}, 'reply': {}}
    for l in read(name):
        m = icmp.match(l)
        if m: r[m[2]].setdefault(int(m[3]), float(m[1]))
    return r
def udps(name):
    out = []
    for l in read(name):
        m = udp.match(l)
        if m: out.append((float(m[1]), m[2], int(m[3]), m[4], int(m[5])))
    return sorted(out)
ue, upf = icmps('ue.txt'), icmps('upf.txt')
du, cu = udps('du.txt'), udps('cuup.txt')
def first(ev, lo, hi, src, port):
    for t, s, sp, dd, dp in ev:
        if lo <= t < hi and s == src and (sp == port or dp == port): return t
rows = []
for seq, T0 in sorted(ue['request'].items()):
    T9 = ue['reply'].get(seq); T4 = upf['request'].get(seq); T5 = upf['reply'].get(seq)
    if None in (T9, T4, T5): continue
    lo, hi = T0 - 0.3, T0 + 0.7
    T1 = first(du, lo, hi, DU,   2153); T8 = first(du, lo, hi, CUUP, 2153)
    T2 = first(cu, lo, hi, DU,   2153); T7 = first(cu, lo, hi, CUUP, 2153)
    T3 = first(cu, lo, hi, CUUP, 2152); T6 = first(cu, lo, hi, UPF,  2152)
    if None in (T1, T2, T3, T6, T7, T8): continue
    ms = lambda x: x * 1000
    rows.append((ms((T1-T0)+(T9-T8)),      # UE <-> DU : radio (rfsim) + PHY/MAC/RLC, UL+DL
                 ms((T2-T1)+(T8-T7)),      # DU <-> CU-UP : F1-U transit
                 ms((T3-T2)+(T7-T6)),      # CU-UP processing (SDAP/PDCP), UL+DL
                 ms((T4-T3)+(T6-T5)),      # CU-UP <-> UPF : N3 transit + UPF GTP-U
                 ms(T5-T4),                # UPF -> MEC -> UPF
                 ms(T9-T0),                # total as seen by the UE
                 ms(T1-T0), ms(T9-T8)))    # radio part split: UL (UE->DU) and DL (DU->UE); UE and DU share a node/clock
names = ['UE<->DU  radio+PHY/MAC/RLC', 'DU<->CU-UP F1-U transit', 'CU-UP SDAP/PDCP proc.',
         'CU-UP<->UPF N3 + UPF', 'UPF<->MEC', 'TOTAL (UE ping RTT)',
         '  radio uplink  (UE->DU)', '  radio downlink (DU->UE)']
print(f'{len(rows)} pings fully matched')
if not rows: sys.exit('nothing matched: check the 4 capture files (ue.txt du.txt cuup.txt upf.txt)')
print(f'{"segment":28s} {"median":>8s} {"mean":>8s} {"p95":>8s}  (ms, round trip)')
for i, n in enumerate(names):
    v = sorted(r[i] for r in rows)
    print(f'{n:28s} {st.median(v):8.3f} {st.mean(v):8.3f} {v[int(0.95*(len(v)-1))]:8.3f}  min {v[0]:.3f}')
print(f'check: sum of segments (median) = {sum(st.median(r[i] for r in rows) for i in range(5)):.3f} ms')
