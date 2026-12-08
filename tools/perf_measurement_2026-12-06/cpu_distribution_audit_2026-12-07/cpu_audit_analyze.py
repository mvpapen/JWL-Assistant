"""CPU distribution audit - analysis of the kernel sampled-profile trace + the per-second sampler output.
Usage: python cpu_audit_analyze.py <run_dir> <app_pid>
Inputs : events.csv (tracerpt CSV of merged.etl), thread_info.csv, threads_per_sec.csv, lp_util.csv, procs.csv, sampler_meta.json
Outputs: analysis.json, analysis.txt in <run_dir>
"""
import csv, json, sys, os, collections, statistics, math

run, app_pid = sys.argv[1], int(sys.argv[2])
sample_ms = 5.0
ev = os.path.join(run, 'events.csv')

# ---------- read the trace: SampleProf events (cpu, tid, time) and Thread Start/DCStart events (tid -> pid) ----------
samples = []            # (t, tid, cpu) of ALL non-idle samples
tid2pid = {}
n_events = 0; names = collections.Counter()
with open(ev, newline='', encoding='utf-8', errors='replace') as f:
    rd = csv.reader(f)
    header = None
    for row in rd:
        if not row: continue
        if header is None:
            if row[0].strip() == 'Event Name':
                header = [c.strip() for c in row]; ix = {c: i for i, c in enumerate(header)}; ud = ix['User Data']; ct = ix['Clock-Time']; pc = ix['Processor Number']
            continue
        n_events += 1
        name = row[0].strip(); typ = row[1].strip()
        names[(name, typ)] += 1
        if name == 'PerfInfo' and typ == 'SampleProf':
            try:
                samples.append((int(row[ct]), int(row[ud + 1]), int(row[pc])))
            except Exception:
                pass
        elif name == 'Thread' and typ in ('Start', 'DCStart'):
            try:
                pid = int(row[ud], 0); tid = int(row[ud + 1], 0)
                if typ == 'Start' or tid not in tid2pid: tid2pid[tid] = pid
            except Exception:
                pass

sys_lp = collections.Counter(); app_samples = []; sys_pid = collections.Counter()
for t, tid, cpu in samples:
    pid = tid2pid.get(tid, -1)
    if tid == 0 or pid == 0: continue            # idle thread
    sys_lp[cpu] += 1; sys_pid[pid] += 1
    if pid == app_pid: app_samples.append((t, tid, cpu))
sys_lp_all = collections.Counter(s[2] for s in samples)
samples = app_samples

out = {}
out['events_total'] = n_events
out['event_types_top'] = [(f'{a}/{b}', c) for (a, b), c in names.most_common(8)]
out['app_samples'] = len(samples)
dur_s = None
if samples:
    ts = [s[0] for s in samples]; dur_s = (max(ts) - min(ts)) / 1e7 if max(ts) > 1e12 else None
out['sample_interval_ms'] = sample_ms

# ---------- per-LP: system-wide and app ----------
nlp = max(max(sys_lp_all) + 1, 32) if sys_lp_all else 32
per_lp = []
app_lp = collections.Counter(s[2] for s in samples)
for lp in range(nlp):
    tot = sys_lp_all.get(lp, 0)
    per_lp.append({'lp': lp, 'samples': tot, 'busy_pct': round(100.0 * sys_lp.get(lp, 0) / tot, 1) if tot else None,
                   'app_samples': app_lp.get(lp, 0), 'app_share_of_lp_pct': round(100.0 * app_lp.get(lp, 0) / tot, 2) if tot else None,
                   'app_share_of_app_pct': round(100.0 * app_lp.get(lp, 0) / len(samples), 2) if samples else None})
out['per_lp'] = per_lp
out['distinct_lps_used_by_app'] = sum(1 for lp in per_lp if lp['app_samples'] > 0)
out['lps_with_>=1pct_of_app_samples'] = sum(1 for lp in per_lp if (lp['app_share_of_app_pct'] or 0) >= 1.0)
out['lps_with_>=5pct_of_app_samples'] = sum(1 for lp in per_lp if (lp['app_share_of_app_pct'] or 0) >= 5.0)
if samples:
    p = [c / len(samples) for c in app_lp.values()]
    out['effective_lps_(exp_entropy)'] = round(math.exp(-sum(x * math.log(x) for x in p)), 1)

# ---------- per-thread ----------
info = {}
with open(os.path.join(run, 'thread_info.csv'), newline='', encoding='utf-8') as f:
    for r in csv.DictReader(f): info[int(r['tid'])] = r
by_tid = collections.defaultdict(list)
for t, tid, cpu in samples: by_tid[tid].append((t, cpu))
thr = []
for tid, lst in by_tid.items():
    lst.sort()
    lps = collections.Counter(c for _, c in lst)
    top_lp, top_n = lps.most_common(1)[0]
    moves = sum(1 for a, b in zip(lst, lst[1:]) if a[1] != b[1])
    thr.append({'tid': tid, 'samples': len(lst), 'cpu_pct_of_one_core': None,
                'module': info.get(tid, {}).get('start_module', '?'), 'name': info.get(tid, {}).get('name', ''),
                'distinct_lps': len(lps), 'top_lp': top_lp, 'top_lp_share_pct': round(100.0 * top_n / len(lst), 1),
                'lp_changes_between_consecutive_samples': moves,
                'changes_per_100_samples': round(100.0 * moves / max(1, len(lst) - 1), 1),
                'lps': dict(lps.most_common(6))})
thr.sort(key=lambda x: -x['samples'])
meta = json.load(open(os.path.join(run, 'sampler_meta.json')))
secs = meta['Seconds']
for t in thr: t['cpu_pct_of_one_core'] = round(100.0 * t['samples'] * sample_ms / 1000.0 / secs, 1)
out['threads_top'] = thr[:25]
out['threads_with_samples'] = len(thr)
tot_pct = sum(t['cpu_pct_of_one_core'] for t in thr)
out['app_cpu_pct_of_one_core_from_samples'] = round(tot_pct, 1)

# ---------- per-second sampler (exact thread CPU times) ----------
cpu_ms = collections.Counter(); states = collections.defaultdict(collections.Counter)
with open(os.path.join(run, 'threads_per_sec.csv')) as f:
    for r in csv.DictReader(f):
        cpu_ms[int(r['tid'])] += float(r['cpu_ms']); states[int(r['tid'])][r['state'].split('/')[0]] += 1
tot_ms = sum(cpu_ms.values())
rows = []
for tid, ms in cpu_ms.most_common(25):
    i = info.get(tid, {})
    rows.append({'tid': tid, 'cpu_pct_of_one_core': round(ms / 10.0 / secs, 2), 'share_of_app_pct': round(100.0 * ms / tot_ms, 1), 'module': i.get('start_module', '?'), 'name': i.get('name', ''), 'ideal_start_mid_end': f"{i.get('ideal_start')}/{i.get('ideal_mid')}/{i.get('ideal_end')}"})
out['threads_exact_cpu_time'] = rows
out['app_cpu_pct_of_one_core_exact'] = round(tot_ms / 10.0 / secs, 1)
ui = rows[0]['tid'] if rows else None
out['ui_thread_tid_(busiest_managed)'] = next((r['tid'] for r in rows if r['module'] in ('clr.dll', 'coreclr.dll')), ui)
by_mod = collections.Counter()
for tid, ms in cpu_ms.items(): by_mod[info.get(tid, {}).get('start_module', '?')] += ms
out['cpu_by_start_module_pct_of_one_core'] = {m: round(v / 10.0 / secs, 2) for m, v in by_mod.most_common(10)}
uims = cpu_ms.get(out['ui_thread_tid_(busiest_managed)'], 0)
out['ui_thread_pct'] = round(uims / 10.0 / secs, 1); out['background_threads_pct'] = round((tot_ms - uims) / 10.0 / secs, 1)
top2 = sum(ms for _, ms in cpu_ms.most_common(2)); out['top2_threads_share_of_app_cpu_pct'] = round(100.0 * top2 / tot_ms, 1)
out['top1_thread_share_of_app_cpu_pct'] = round(100.0 * cpu_ms.most_common(1)[0][1] / tot_ms, 1)
out['threads_with_any_cpu'] = len(cpu_ms)
out['threads_with_>=1pct_of_a_core'] = sum(1 for ms in cpu_ms.values() if ms / 10.0 / secs >= 1.0)
out['threads_with_>=5pct_of_a_core'] = sum(1 for ms in cpu_ms.values() if ms / 10.0 / secs >= 5.0)

# ---------- system-wide per-LP load from the per-second sampler ----------
lp_rows = list(csv.reader(open(os.path.join(run, 'lp_util.csv'))))
hdr = lp_rows[0][1:]; vals = [[float(x) for x in r[1:]] for r in lp_rows[1:] if len(r) == len(lp_rows[0])]
lp_mean = [round(statistics.mean(v[i] for v in vals), 1) for i in range(len(hdr))]
out['system_lp_busy_pct_mean'] = lp_mean
out['system_total_busy_pct_of_all_lps'] = round(statistics.mean(lp_mean), 1)
out['system_busy_in_cores_equiv'] = round(sum(lp_mean) / 100.0, 2)
out['lps_over_50pct_mean'] = sum(1 for x in lp_mean if x > 50)
out['lps_over_25pct_mean'] = sum(1 for x in lp_mean if x > 25)
out['lps_under_5pct_mean'] = sum(1 for x in lp_mean if x < 5)
mx = [max(v[i] for v in vals) for i in range(len(hdr))]; out['system_lp_peak_busy_pct'] = [round(x, 1) for x in mx]

# top other processes
procs = collections.Counter(); names2 = {}
for r in csv.DictReader(open(os.path.join(run, 'procs.csv'))):
    procs[int(r['pid'])] += float(r['cpu_ms']); names2[int(r['pid'])] = r['name']
out['other_processes_pct_of_one_core'] = [(names2[p], p, round(v / 10.0 / secs, 1)) for p, v in procs.most_common(10)]

json.dump(out, open(os.path.join(run, 'analysis.json'), 'w'), indent=1)
print(json.dumps({k: out[k] for k in ('events_total', 'event_types_top', 'app_samples', 'distinct_lps_used_by_app', 'lps_with_>=1pct_of_app_samples', 'lps_with_>=5pct_of_app_samples', 'effective_lps_(exp_entropy)', 'app_cpu_pct_of_one_core_from_samples', 'app_cpu_pct_of_one_core_exact', 'ui_thread_pct', 'background_threads_pct', 'top1_thread_share_of_app_cpu_pct', 'top2_threads_share_of_app_cpu_pct', 'threads_with_any_cpu', 'threads_with_>=1pct_of_a_core', 'threads_with_>=5pct_of_a_core', 'cpu_by_start_module_pct_of_one_core', 'system_busy_in_cores_equiv', 'lps_over_50pct_mean', 'lps_over_25pct_mean', 'lps_under_5pct_mean') if k in out}, indent=1))
