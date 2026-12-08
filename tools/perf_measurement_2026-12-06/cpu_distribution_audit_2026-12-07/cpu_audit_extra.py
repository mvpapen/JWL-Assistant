"""Extra analysis: thread names (ETW SetName), child processes started by the app (Tesseract etc.), per-physical-core / CCD distribution,
and how many distinct logical processors the app used per second. Usage: python cpu_audit_extra.py <run_dir> <app_pid> <ui_tid>"""
import csv, sys, os, collections, json, statistics
run, app_pid, ui_tid = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ev = os.path.join(run, 'events.csv')
tid2pid = {}; names = {}; samples = []; starts = []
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
            elif n == 'Thread' and t == 'SetName':
                pid = int(row[ud], 0); tid = int(row[ud + 1], 0); nm = ','.join(row[ud + 2:]).strip().strip('"')
                if pid == app_pid and nm: names[tid] = nm
            elif n == 'Process' and t == 'Start':
                # UniqueProcessKey, ProcessId, ParentId, SessionId, ExitStatus, ..., ImageFileName (a string near the end)
                pid = int(row[ud + 1], 0); ppid = int(row[ud + 2], 0)
                img = next((c.strip() for c in row[ud + 3:] if c.strip().lower().endswith('.exe')), '?')
                starts.append((int(row[ct]), pid, ppid, img))
        except Exception:
            pass
out = {}
app = [(t, tid, cpu) for t, tid, cpu in samples if tid2pid.get(tid) == app_pid]
# ---- thread names seen in the trace for the app's busiest threads
cnt = collections.Counter(tid for _, tid, _ in app)
out['app_thread_names_(top by samples)'] = [(tid, n, names.get(tid, '')) for tid, n in cnt.most_common(15)]
out['distinct_named_threads_in_app'] = len(names)
out['name_histogram'] = collections.Counter(names.values()).most_common(12)
# ---- child processes started by the app during the capture
kids = [s for s in starts if s[2] == app_pid]
out['child_processes_started_by_app'] = collections.Counter(k[3] for k in kids).most_common(10)
out['child_processes_total'] = len(kids)
# ---- physical cores (SMT siblings = LP 2k, 2k+1) and CCD split (LP 0-15 = cores 0-7, LP 16-31 = cores 8-15)
total = len(app)
core = collections.Counter(cpu // 2 for _, _, cpu in app)
out['app_samples_by_physical_core_pct'] = {f'core{c}': round(100.0 * n / total, 1) for c, n in sorted(core.items())}
out['app_samples_on_first_16_LPs_pct'] = round(100.0 * sum(1 for _, _, c in app if c < 16) / total, 1)
out['app_samples_on_last_16_LPs_pct'] = round(100.0 * sum(1 for _, _, c in app if c >= 16) / total, 1)
top4 = sum(1 for _, _, c in app if c < 4); out['app_samples_on_LP0_3_pct'] = round(100.0 * top4 / total, 1)
ui = [(t, cpu) for t, tid, cpu in app if tid == ui_tid]
uc = collections.Counter(cpu // 2 for _, cpu in ui)
out['ui_thread_samples_by_physical_core_pct'] = {f'core{c}': round(100.0 * n / len(ui), 1) for c, n in sorted(uc.items())}
out['ui_thread_samples_on_first_16_LPs_pct'] = round(100.0 * sum(1 for _, c in ui if c < 16) / len(ui), 1)
# ---- distinct LPs per second (all app threads) and per 100 ms (instantaneous parallelism)
t0 = min(t for t, _, _ in app); per_s = collections.defaultdict(set); per_100 = collections.defaultdict(set); per_100_threads = collections.defaultdict(set)
for t, tid, cpu in app:
    per_s[(t - t0) // 10_000_000].add(cpu); per_100[(t - t0) // 1_000_000].add(cpu); per_100_threads[(t - t0) // 1_000_000].add(tid)
out['distinct_LPs_per_1s_mean'] = round(statistics.mean(len(v) for v in per_s.values()), 1)
out['distinct_LPs_per_1s_max'] = max(len(v) for v in per_s.values())
out['distinct_LPs_per_100ms_mean'] = round(statistics.mean(len(v) for v in per_100.values()), 2)
out['distinct_LPs_per_100ms_max'] = max(len(v) for v in per_100.values())
out['threads_running_per_100ms_mean'] = round(statistics.mean(len(v) for v in per_100_threads.values()), 2)
out['threads_running_per_100ms_max'] = max(len(v) for v in per_100_threads.values())
# instantaneous concurrency: within each 5 ms tick how many app threads were sampled (different LPs at ~same time)
bins = collections.defaultdict(set)
for t, tid, cpu in app: bins[(t - t0) // 50_000].add(tid)       # 5 ms bins
conc = collections.Counter(len(v) for v in bins.values())
out['concurrent_app_threads_per_5ms_bin_histogram'] = dict(sorted(conc.items()))
json.dump(out, open(os.path.join(run, 'analysis_extra.json'), 'w'), indent=1, default=str)
print(json.dumps(out, indent=1, default=str))
