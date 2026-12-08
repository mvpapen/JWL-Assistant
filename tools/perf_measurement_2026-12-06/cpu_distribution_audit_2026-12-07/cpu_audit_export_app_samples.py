import csv, sys, os
run, app_pid = sys.argv[1], int(sys.argv[2]); ev = os.path.join(run, 'events.csv')
tid2pid = {}; samples = []
with open(ev, newline='', encoding='utf-8', errors='replace') as f:
    rd = csv.reader(f); hdr = None
    for row in rd:
        if not row: continue
        if hdr is None:
            if row[0].strip() == 'Event Name': hdr = [c.strip() for c in row]; ix = {c: i for i, c in enumerate(hdr)}; ud = ix['User Data']; ct = ix['Clock-Time']; pc = ix['Processor Number']
            continue
        n, t = row[0].strip(), row[1].strip()
        try:
            if n == 'PerfInfo' and t == 'SampleProf': samples.append((int(row[ct]), int(row[ud + 1]), int(row[pc])))
            elif n == 'Thread' and t in ('Start', 'DCStart'):
                pid = int(row[ud], 0); tid = int(row[ud + 1], 0)
                if t == 'Start' or tid not in tid2pid: tid2pid[tid] = pid
        except Exception: pass
t0 = min(s[0] for s in samples)
with open(os.path.join(run, 'app_samples.csv'), 'w', newline='') as o:
    w = csv.writer(o); w.writerow(['ms_since_trace_start', 'tid', 'logical_processor'])
    n = 0
    for t, tid, cpu in sorted(samples):
        if tid2pid.get(tid) == app_pid: w.writerow([round((t - t0) / 10000.0, 1), tid, cpu]); n += 1
print('app samples written:', n)
