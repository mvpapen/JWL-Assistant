import csv, sys, os, collections, json
run, app_pid = sys.argv[1], int(sys.argv[2]); ev = os.path.join(run, 'events.csv')
tid2pid = {}; samples = []; starts = []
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
            elif n == 'Process' and t == 'Start':
                img = next((c.strip() for c in row[ud + 3:] if c.strip().lower().endswith('.exe')), '?')
                starts.append((int(row[ud + 1], 0), int(row[ud + 2], 0), img))
        except Exception: pass
tess = {p for p, pp, im in starts if pp == app_pid}                       # children of the app (tesseract.exe)
cons = {p for p, pp, im in starts if pp in tess}                           # their conhost.exe
secs = 240.0
def stats(pids, label):
    s = [(t, tid, cpu) for t, tid, cpu in samples if tid2pid.get(tid) in pids]
    lps = collections.Counter(c for _, _, c in s)
    return {'label': label, 'processes': len(pids), 'samples': len(s), 'cpu_pct_of_one_core': round(100.0 * len(s) * 0.005 / secs, 1), 'distinct_lps': len(lps), 'lp_share_top5': [(lp, round(100.0 * n / max(1, len(s)), 1)) for lp, n in lps.most_common(5)], 'on_first_16_lps_pct': round(100.0 * sum(1 for _, _, c in s if c < 16) / max(1, len(s)), 1)}
app = [(t, tid, c) for t, tid, c in samples if tid2pid.get(tid) == app_pid]
res = {'tesseract_children': stats(tess, 'tesseract.exe (OCR)'), 'conhost_of_tesseract': stats(cons, 'conhost.exe'), 'app_itself': {'cpu_pct_of_one_core': round(100.0 * len(app) * 0.005 / secs, 1)}}
# concurrency of tesseract threads: sampled threads per 5 ms bin
t0 = min(t for t, _, _ in samples); bins = collections.defaultdict(set)
for t, tid, c in samples:
    if tid2pid.get(tid) in tess: bins[(t - t0) // 50_000].add(tid)
res['tesseract_threads_sampled_per_5ms_bin_histogram'] = dict(sorted(collections.Counter(len(v) for v in bins.values()).items()))
res['tesseract_launches_in_capture'] = len(tess); res['launch_interval_s'] = round(245.0 / max(1, len(tess)), 2)
json.dump(res, open(os.path.join(run, 'analysis_ocr_children.json'), 'w'), indent=1); print(json.dumps(res, indent=1))
