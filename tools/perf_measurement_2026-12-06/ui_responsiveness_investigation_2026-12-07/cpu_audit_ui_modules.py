import csv, sys, os, bisect, collections, json
run = sys.argv[1]; app_pid = int(sys.argv[2]); ui_tid = int(sys.argv[3])
ev = os.path.join(run, 'events.csv')
tid2pid = {}
images = []          # (base, end, name) for app pid
samples = []         # (ip, tid) for ui thread
cnt_print = collections.Counter()
with open(ev, newline='', encoding='utf-8', errors='replace') as f:
    rd = csv.reader(f); hdr = None
    for row in rd:
        if not row: continue
        if hdr is None:
            if row[0].strip() == 'Event Name':
                hdr = [c.strip() for c in row]; ix = {c: i for i, c in enumerate(hdr)}
                ud = ix['User Data']; pidc = ix['PID']
            continue
        n, t = row[0].strip(), row[1].strip()
        try:
            if n == 'Thread' and t in ('Start', 'DCStart'):
                pid = int(row[ud], 0); tid = int(row[ud + 1], 0)
                if t == 'Start' or tid not in tid2pid: tid2pid[tid] = pid
            elif n == 'Image' and t in ('Load', 'DCStart', 'DCEnd'):
                if cnt_print['img'] < 3 and len(sys.argv) > 4:
                    print('IMG', [c.strip() for c in row[ud:ud + 8]]); cnt_print['img'] += 1
                images.append([c.strip() for c in row[ud:]])
            elif n == 'PerfInfo' and t == 'SampleProf':
                tid = int(row[ud + 1])
                if tid == ui_tid:
                    samples.append(int(row[ud], 0))
                if cnt_print['s'] < 2 and len(sys.argv) > 4:
                    print('SAMPLE', [c.strip() for c in row[ud:ud + 4]]); cnt_print['s'] += 1
        except Exception:
            pass
print('ui samples', len(samples), 'image rows', len(images))
ranges = []
for r in images:
    try:
        base = int(r[0], 0); size = int(r[1], 0); pid = int(r[2], 0); name = r[-1].strip('"')
    except Exception:
        continue
    if pid == app_pid or pid == 0:
        ranges.append((base, base + size, os.path.basename(name.replace('\\', '/')).lower()))
ranges.sort()
starts = [r[0] for r in ranges]
def lookup(ip):
    i = bisect.bisect_right(starts, ip) - 1
    while i >= 0 and ranges[i][0] <= ip:
        if ip < ranges[i][1]: return ranges[i][2]
        i -= 1
        if i < 0 or ip - ranges[i][0] > 0x10000000: break
    return None
hist = collections.Counter()
for ip in samples:
    m = lookup(ip)
    hist[m if m else ('(kernel-unmapped)' if ip >= 0xFFFF000000000000 else '(JIT/dynamic code)')] += 1
total = len(samples)
print('UI thread samples:', total, ' => %.1f%% of one core (5 ms samples)' % (total * 5 / 240000 * 100))
out = []
for k, v in hist.most_common(30):
    out.append({'module': k, 'samples': v, 'pct_of_ui_samples': round(100 * v / total, 1)})
    print('%-48s %6d  %5.1f%%' % (k, v, 100 * v / total))
json.dump({'ui_tid': ui_tid, 'samples': total, 'modules': out}, open(os.path.join(run, 'analysis_ui_modules.json'), 'w'), indent=1)
