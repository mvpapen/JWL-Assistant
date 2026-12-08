# CPU Distribution Audit - JWL Assistant v7.0.23e (live)

Measured 2026-12-07, window **07:33:11 - 07:37:11 (240 s)**, app PID 39224, running in a live Zoom meeting with OBS, the XR mixer and the camera preview active.
No application code, processor affinity or priority was changed. No threads, timers or runspaces were added.
All figures are **measured** unless marked *(inferred)*.

## 1. System

| Item | Value |
|---|---|
| CPU | AMD Ryzen 9 5950X |
| Physical cores / logical processors | 16 / 32 (1 socket, SMT on) |
| Max clock | 3401 MHz (power plan "AMD Ryzen High Performance") |
| App PID / host | 39224 / Windows PowerShell 5.1 |
| Process affinity | `0xFFFFFFFF` = all 32 logical processors (LPs) allowed |
| Priority | Normal |
| Threads at start | 165 |

## 2. Method

* **Kernel ETW trace** (elevated xperf, PROC_THREAD + LOADER + PROFILE), sampled profile every **5 ms** on every LP, so every sample says which thread ran on which LP.
  851,171 events, 25,673 samples belong to the app. Thread to process mapping comes from the trace's thread start events.
* **Concurrent non-elevated sampler:** per-LP utilisation counters, per-thread CPU time (exact, from the OS) and a process table every second or 10 s.
* ETW samples slightly undercount CPU (app = 53.1% of one core from samples, **61.0% exact** from thread CPU time). Exact figures are used for CPU totals; samples are used for *where* (which LP) work ran.
* LP pairs (2k, 2k+1) are treated as SMT siblings (one core), and LP 0-15 as the first CCD *(inferred from the standard Ryzen numbering)*.

## 3. CPU distribution

### 3.1 App totals

| Metric | Value |
|---|---|
| App CPU, exact | **61.0% of one core** (about 1.9% of the whole 32-LP CPU) |
| App plus its OCR child processes | about 75% of one core |
| UI thread (tid 33104) | **46.5%** of one core = **76.1%** of app CPU |
| All background threads | 14.6% of one core |
| Top 2 threads | 83.0% of app CPU |
| Threads with any CPU / at least 1% of a core / at least 5% of a core | 36 / 6 / **1** |

Thread count is not core count: the process has 165 threads, but only 36 used any CPU and only one used more than 5% of a core.

### 3.2 Which logical processors the app ran on

* **All 32 LPs** received at least one app sample, but only **12 LPs** hold 1% or more of the samples and 8 hold 5% or more. The effective LP count (exp-entropy) is **10.5**.
* **96.9%** of the app samples were on LP 0-15 (cores 0-7), **3.1%** on LP 16-31. **63.4%** were on LP 0-3 (cores 0-1).
* Share by physical core: core0 41.2%, core1 22.2%, core7 11.5%, core5 10.6%, core3 5.8%, core6 3.0%, core4 1.5%, core14 1.4%, core2 1.0%, the rest 0.9% combined.

Concurrency (how many LPs run the app at once):

| Window | Mean | Max |
|---|---:|---:|
| Distinct LPs per 1 s | 13.8 | 22 |
| Distinct LPs per 100 ms | 4.86 | 13 |
| App threads running per 100 ms | 2.7 | 8 |

Within the 5 ms sample bins: 1 app thread was running in **87.8%** of bins, 2 in 11.1%, 3 or more in 0.8%.
Typically one app thread is running at a time.

### 3.3 Per-LP table (all 32 LPs)

"System busy" is the whole machine's mean utilisation of that LP (all processes) in the window.

| LP | Core | App samples | Share of app | System busy (mean) |
|---:|---:|---:|---:|---:|
| 0 | 0 | 2443 | 9.52% | 32.2% |
| 1 | 0 | 8134 | 31.68% | 56.0% |
| 2 | 1 | 2880 | 11.22% | 33.3% |
| 3 | 1 | 2823 | 11.00% | 27.9% |
| 4 | 2 | 138 | 0.54% | 6.5% |
| 5 | 2 | 123 | 0.48% | 5.2% |
| 6 | 3 | 766 | 2.98% | 18.4% |
| 7 | 3 | 730 | 2.84% | 14.4% |
| 8 | 4 | 172 | 0.67% | 9.2% |
| 9 | 4 | 202 | 0.79% | 7.8% |
| 10 | 5 | 1438 | 5.60% | 84.9% |
| 11 | 5 | 1285 | 5.01% | 11.3% |
| 12 | 6 | 413 | 1.61% | 13.0% |
| 13 | 6 | 366 | 1.43% | 10.4% |
| 14 | 7 | 1509 | 5.88% | 24.1% |
| 15 | 7 | 1448 | 5.64% | 20.6% |
| 16 | 8 | 43 | 0.17% | 2.1% |
| 17 | 8 | 34 | 0.13% | 1.6% |
| 18 | 9 | 13 | 0.05% | 0.8% |
| 19 | 9 | 10 | 0.04% | 0.8% |
| 20 | 10 | 5 | 0.02% | 0.6% |
| 21 | 10 | 6 | 0.02% | 0.5% |
| 22 | 11 | 25 | 0.10% | 1.0% |
| 23 | 11 | 18 | 0.07% | 1.2% |
| 24 | 12 | 46 | 0.18% | 2.1% |
| 25 | 12 | 28 | 0.11% | 1.9% |
| 26 | 13 | 34 | 0.13% | 2.9% |
| 27 | 13 | 47 | 0.18% | 2.5% |
| 28 | 14 | 136 | 0.53% | 4.6% |
| 29 | 14 | 216 | 0.84% | 3.7% |
| 30 | 15 | 76 | 0.30% | 4.0% |
| 31 | 15 | 66 | 0.26% | 3.8% |

### 3.4 Machine as a whole

* System busy **12.8%** of all LPs = **4.09 core-equivalents of 32**.
* 2 LPs above 50% mean, 5 above 25%, **16 below 5%**.
* LP 10 is 84.9% busy mostly because of PID 46868, which uses about 102% of one core. That process is named `updater` now (the PID still exists). It is **not JWL Assistant** (the app has only 5.6% of its own samples on LP 10).
* Other busy processes in the window (sampler, % of one core): Zoom main process about 67%, three more processes at 27%, 16% and 13% (names not resolved, as those PIDs have exited since). The sampler's process table shows Code 5.1%, OnlyT 4.3% and others lower.

## 4. Thread analysis

Exact CPU time, % of one core:

| Thread (tid) | CPU | Start module | Role |
|---|---:|---|---|
| 33104 | **46.5%** | clr.dll | **UI thread** (busiest managed thread, ideal LP 1) - UI timers, OBS requests, XR mixer polling, UI-side Zoom/OCR orchestration |
| 45732 | 4.2% | clr.dll | Background managed thread, wakes every 1-4 s *(inferred: a runspace worker such as Zoom scanning)* |
| 21312 | 2.8% | obs-virtualcam-module64.dll | **OBS Virtual Camera DirectShow filter** thread (in-process, frame rescale/delivery) |
| 55844 / 45364 / 50848 | 1.79 / 1.36 / 0.59 | msvcrt.dll | **LibVLC** worker threads (about 3.7% in total) |
| (driver) | 1.5% | nvwgf2umx.dll | NVIDIA user-mode driver (rendering the preview) |
| (render) | 0.8% | wpfgfx_v0400.dll | WPF render thread |
| three others | 0.6 / 0.2 / 0.2 | clr.dll | Other managed threads |

By start module: clr.dll 51.9%, msvcrt (LibVLC) 3.75%, virtualcam 2.84%, nvwgf2umx 1.6%, wpfgfx 0.79%, UIAutomationCore 0.08%.

By category:

| Category | Finding |
|---|---|
| UI thread | 46.5% of a core; 97.3% of its samples on LP 0-15; it moves between LPs a lot (32 distinct LPs, about 56 changes per 100 consecutive samples; top LP 1 = 38%); its ideal processor stays at 1 |
| LibVLC video | about 3.7% (three threads); video is raw I420 so there is no decode; no GPU video decode in use |
| OBS communication | no dedicated busy thread: OBS WebSocket requests run from UI-thread timers (the OBS preview worker is stopped in live-camera mode) |
| OBS Virtual Camera filter | 2.8%, one thread (small because the camera size now matches OBS output) |
| OCR / Tesseract | **separate processes**, not threads: 382 `tesseract.exe` launches in about 245 s (one every 0.64 s), each with a `conhost.exe`. Sampled CPU: tesseract about 9.7% of a core, conhost 4.9%. Tesseract used 1 thread in 87% of its busy 5 ms bins and ran on 29 LPs (97.5% on LP 0-15) |
| XR mixer monitoring | runs in UI-thread timers (from the earlier code audit), no separate busy thread |
| Zoom scanning | runspace threads; background total is small (14.6% for all of them). Not individually identifiable because **thread names are empty** under Windows PowerShell 5.1 (the trace has no thread-name events for the app); the 4.2% thread is the best candidate *(inferred, from its 1-4 s periodicity)* |
| ThreadPool tasks | only the new one-shot reconnect Stop could appear here, and none occurred in the window |

## 5. Interpretation

* **How many LPs receive the work?** All 32 were touched at least once, but the work is on **about 10-12 LPs** (effective 10.5), 97% of it on cores 0-7. At any 100 ms there are on average 4.9 distinct LPs and 2.7 running threads. The spread across LPs is mostly the OS scheduler moving *one* thread around; it is not parallel work.
* **Distributed or concentrated?** **Concentrated in one thread.** The UI thread is 76% of app CPU; the top two threads are 83%. In 88% of the 5 ms samples only one app thread was running.
* **Is the app limited by a single busy thread?** Structurally yes: the UI thread does the OBS, XR, timer and UI work serially. It averages 46.5% of a core, so it is **not saturated** (it has about 53% free on average). Earlier stalls ("UI stall ... ms") happen when that one thread blocks on something, not because all cores are busy.
* **Is there CPU headroom?** Yes, large. The whole machine is 12.8% busy (4.09 of 32 core-equivalents), 16 LPs sit below 5%, and the app plus OCR children is about 75% of one core, which is about 2.3% of the machine. The only hot LP (LP 10) belongs to an unrelated process.
* **Would more multithreading help?** Not in practice for CPU: the free cores are not the constraint. The remaining UI thread cost is serial UI/timer work. Moving more of it off-thread could lower the *risk of stalls* (a blocking call no longer freezes clicks), but it would not lower total CPU and it adds the thread-safety work that PowerShell runspaces need. The only sizeable separable load is OCR (about 15% of a core in tesseract + conhost); it already runs in separate processes, and its launch rate (every 0.64 s) is a cost in process-creation overhead rather than in core count.

## 6. Limits and caveats

* ETW samples are every 5 ms, so very short bursts are under-represented (samples 53.1% vs exact 61.0%).
* Thread names are blank, so the thread-to-function mapping uses start module, period and ideal processor, not names. The UI thread is identified as the busiest `clr.dll` thread with ideal LP 1; a `EnumWindows` cross-check could not be done because the app was closed (normal shutdown 07:38:32) before it was attempted.
* "Moves between LPs" counts consecutive samples on different LPs, which includes sleep/wake migration.
* The window was one 4-minute slice of a live meeting; Auto Toggle, OCR scans and Zoom scans were all in their normal pacing, but peaks outside the window were not seen.
* The system clock showed a jump (hardware-clock sync events 2026-12-07 06:57 and 17:28) around this time. Capture timestamps are from the trace clock and are not affected.

## 7. Files in this folder

| File | Content |
|---|---|
| `lp_util.csv`, `threads_per_sec.csv`, `procs.csv`, `thread_info.csv`, `sampler_meta.json` | Raw sampler output |
| `app_samples.csv` | Every app-only ETW sample (time since trace start, tid, LP): 25,673 rows |
| `analysis.json`, `analysis_extra.json`, `analysis_ocr_children.json` | Derived results quoted above |
| `tracerpt_summary.txt`, `etw_capture.log` | Trace summary and capture log |
| `etw_capture.ps1`, `cpu_dist_sampler.ps1`, `cpu_audit_*.py` | Scripts used (capture, sampler, analysis, export) |

**Not stored here:** `kernel.etl`, `merged.etl` (94 MB, contains the names and paths of every process on the machine) and the 322 MB `events.csv`. They are kept in the Copilot session folder (`...\71c9160f-f99e-40d6-b3d8-448b8546c211\files\cpu_audit_run\`) and can be re-analysed with `cpu_audit_analyze.py`.
