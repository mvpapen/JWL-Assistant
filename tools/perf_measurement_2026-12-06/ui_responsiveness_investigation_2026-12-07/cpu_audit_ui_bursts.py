import csv, sys, statistics, collections
path = sys.argv[1]; ui = int(sys.argv[2])
ts = []
with open(path, newline='') as f:
    rd = csv.reader(f); next(rd)
    for r in rd:
        if int(r[1]) == ui: ts.append(float(r[0]))
ts.sort()
runs = []; s = ts[0]; p = ts[0]
for t in ts[1:]:
    if t - p > 15.0:
        runs.append((s, p + 5.0)); s = t
    p = t
runs.append((s, p + 5.0))
dur = [e - b for b, e in runs]
print('UI thread on-CPU samples:', len(ts), ' bursts:', len(runs))
print('burst duration ms: median %.0f  p90 %.0f  p99 %.0f  max %.0f' % (statistics.median(dur), sorted(dur)[int(len(dur) * .9)], sorted(dur)[int(len(dur) * .99)], max(dur)))
for lim in (20, 50, 100, 200, 500):
    n = sum(1 for d in dur if d >= lim); tot = sum(d for d in dur if d >= lim)
    print('  bursts >= %3d ms: %4d  (%.1f s of CPU in them, %.1f%% of all UI on-CPU time)' % (lim, n, tot / 1000, 100 * tot / sum(dur)))
print('longest 12 bursts (t since trace start s, ms):')
for b, e in sorted(runs, key=lambda x: x[0] - x[1])[:12]:
    print('  t=%7.2f s  %5.0f ms' % (b / 1000, e - b))
# gaps between burst starts: periodicity
starts = [b for b, e in runs]
gaps = [round(starts[i + 1] - starts[i]) for i in range(len(starts) - 1)]
c = collections.Counter(round(g / 10) * 10 for g in gaps if g < 1500)
print('most common gaps between burst starts (ms, rounded to 10):', c.most_common(10))
# busy per second
sec = collections.Counter(int(t // 1000) for t in ts)
vals = [sec.get(i, 0) * 5 for i in range(240)]
print('UI ms-on-CPU per second: mean %.0f  p90 %.0f  max %.0f  (seconds above 800 ms: %d)' % (statistics.mean(vals), sorted(vals)[int(.9 * 240)], max(vals), sum(1 for v in vals if v > 800)))
