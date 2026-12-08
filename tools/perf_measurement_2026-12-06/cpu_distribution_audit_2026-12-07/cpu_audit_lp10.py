import csv, sys, os, collections
run = sys.argv[1]; ev = os.path.join(run, 'events.csv')
tid2pid = {}; samples = []; names = {}
with open(ev, newline='', encoding='utf-8', errors='replace') as f:
    rd = csv.reader(f); hdr = None
    for row in rd:
        if not row: continue
        if hdr is None:
            if row[0].strip() == 'Event Name': hdr = [c.strip() for c in row]; ix = {c: i for i, c in enumerate(hdr)}; ud = ix['User Data']; ct = ix['Clock-Time']; pc = ix['Processor Number']
            continue
        n, t = row[0].strip(), row[1].strip()
        try:
            if n == 'PerfInfo' and t == 'SampleProf': samples.append((int(row[ud + 1]), int(row[pc])))
            elif n == 'Thread' and t in ('Start', 'DCStart'):
                pid = int(row[ud], 0); tid = int(row[ud + 1], 0)
                if t == 'Start' or tid not in tid2pid: tid2pid[tid] = pid
            elif n == 'Process' and t in ('Start', 'DCStart'):
                img = next((c.strip() for c in row[ud + 3:] if c.strip().lower().endswith('.exe')), None)
                if img: names[int(row[ud + 1], 0)] = img
        except Exception: pass
by_lp = collections.defaultdict(collections.Counter)
for tid, cpu in samples:
    pid = tid2pid.get(tid, -1)
    if tid == 0 or pid == 0: continue
    by_lp[cpu][pid] += 1
for lp in (10, 1, 0, 2, 3):
    tot = sum(by_lp[lp].values())
    print(f'LP{lp}: non-idle samples {tot} ({100.0*tot*0.005/240:.1f}% busy by samples)  top: ' + ', '.join(f'{names.get(p, p)}({p}) {100.0*n/tot:.0f}%' for p, n in by_lp[lp].most_common(4)))
allp = collections.Counter()
for lp in by_lp:
    for p, n in by_lp[lp].items(): allp[p] += n
print('system-wide busiest processes (CPU% of one core by sampling, 240 s): ' + ', '.join(f'{names.get(p, p)}({p}) {100.0*n*0.005/240:.1f}%' for p, n in allp.most_common(10)))
