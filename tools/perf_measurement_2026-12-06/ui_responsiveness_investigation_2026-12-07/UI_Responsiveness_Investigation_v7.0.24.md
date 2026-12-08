# UI-thread responsiveness investigation - JWL Assistant v7.0.24 (no code changed)

Investigation of 2026-12-07 on `JWL+OBS Assistant v7.0.24.ps1` (line numbers refer to that file). Evidence is labelled:
**[M]** measured (ETW trace of the live meeting, app log, or a benchmark of the real functions), **[C]** seen in the code, **[E]** estimate / not measured.

## 1. What the measurements say

| Finding | Source |
|---|---|
| UI thread (tid 33104) = 46.5% of one core, 76% of the app's CPU; machine 12.8% busy; CPU capacity is not the limit | [M] CPU audit, 240 s live meeting |
| **Where the UI thread's samples land (by module):** PowerShell/.NET runtime about 58% (clr 26.0, mscorlib 14.3, System.Management.Automation 9.7, JIT code 4.9, vcruntime/ucrt/System.* 3.5), kernel (ntoskrnl) 26.0%, GUI syscalls (win32k*) 6.2%, GDI+ 1.1%, WinForms 0.6%, System.Drawing 0.2% | [M] `analysis_ui_modules.json` |
| => The UI thread's time is the **PowerShell script running in timer ticks and handlers**, not drawing. Rendering is about 8% at most. | [M] |
| The UI thread runs in **4,706 short bursts** (19.6 per second): median 15 ms, p90 54 ms, p99 99 ms, **longest 184 ms; none >= 200 ms**. Busiest second 550 ms of 1000. | [M] `cpu_audit_ui_bursts.py` |
| => CPU work alone can delay a click by at most about 0.2 s. Every logged stall of 0.5-5 s is a **blocking wait**, not CPU work. | [M] |
| Logged "UI stall" lines today (9 sessions, 36 stalls): **start-up 23** (max 4.0 s), **shutdown 5** (max 2.7 s), **steady state 8** (max 1.03 s) | [M] app log |
| The 8 steady-state stalls all follow an operator action: Settings page build (552/576 ms), Auto Start scene (685/1030 ms), Start menu OnlyT/JW steps (746/936/985 ms), Attendance start (969 ms) | [M] log lines before each stall |
| The one multi-second steady-state stall seen in testing: **5136 ms right after OBS closed** (`Receive-Text: websocket closed` then `OBS request skipped`) | [M] log from the test runs |

## 2. Ranked bottlenecks

### #1 Synchronous OBS requests on the UI thread - genuine blocking (largest stalls)
| Function | Line | What happens |
|---|---|---|
| `Invoke-ObsRequest` | 13732 | Sends, then polls for the reply until a **5 s deadline**; a timeout sets a 4 s backoff. Called from the UI thread by timers and clicks. |
| `Send-ObsJson` / `Receive-Text` | 13495 / 13574 | Send waits up to 500 ms; receive waits up to 1200 ms per call. |
| **Defect [C]** | 13732-13770 + 13574-13590 | After the socket closes, `Receive-Text` returns `$null` **immediately**, and `Invoke-ObsRequest` does `if (-not $msg) { continue }`: a request that was in flight when OBS closed **spins on the dead socket for the full 5 s** (this matches the 5136 ms stall), then sets the 4 s backoff. |
| `Set-ObsScene` | 10171 | Before every scene switch it makes its own synchronous `GetCurrentProgramScene` round trip "to prevent redundant switches". |
| `scanTimer` tick (Auto Toggle) | 28519-28606 | After each OCR result with `ConfirmHits=1`, once `MinSwitchMs` (1000 ms) has passed it calls `Switch-ProgramScene`, so **while Auto Toggle runs there is a synchronous OBS round trip about every 1.3 s** even when the scene is already right. [C] cadence; cost per call not measured. |
| `Connect-Obs` from `obsAutoTimer` (2 s) and the Connect click | 13860 / 14343-14402 | Connect (500 ms), handshake (1200 ms), VCam status (3 retries), scene switch: no single bound. |
| `obsPingTimer` -> `Sync-ObsVirtualCamStatus` | 14430-14465 / 13837 | A VCam status request about every 20 s on the UI thread. |
| `Get-PipItemId` / `Set-PipVisible` | 15127 / 15150 | Synchronous scene-item queries on a click. |
| `Stop-ObsOutputsForExit` | 29547 | Several sequential requests plus a 10 s poll at exit (pumps the UI via `Wait-AppCloseTick`). |

*Already fine:* the OBS preview worker (`Start-ObsPreviewWorker` 14038) is a separate runspace with its own socket; `obsTimer` (80 ms, 14297) only moves memory to the picture box.

### #2 OCR scan pass in `scanTimer` (28519) - CPU work, not blocking
- **Per pass on the UI thread [M]** (real functions, Windows PowerShell 5.1, your 114x80 px ROI, 60 passes): capture 3.8 ms median (p90 17.7), grayscale 0.9, temp file + PNG 1.1, `Process.Start` 3.5, collect 2.8 = **18.6 ms mean per pass = 2.9% of a core at 1.56 passes/s** (about 6% of the UI thread's load). Worst single steps 12-38 ms.
- **Why 382 launches in 245 s [M/C]:** Tesseract itself finishes in about 100 ms (60 passes in 6.5 s), but the timer is 300 ms and a pass takes two ticks (start, then collect), so the cycle is about 0.64 s. The scan is **not change-gated**: nothing checks whether the ROI picture changed (28588-28602).
- **Cost outside the UI thread [M]:** tesseract about 9.7% + conhost about 4.9% of a core.
- **Process reuse is not practical [E, general knowledge]:** the Tesseract command line has no server mode; the only reuse route is the native Tesseract library (a new native-interop subsystem). **Reduced launch frequency is practical**: skip the launch when the ROI is unchanged.
- Other OCR callers: `_jwlOcrTimer` 3 s (30248, only when Auto is off), startup probe (30317), manual `Invoke-OcrTextCore` (29229) which waits in a `DoEvents` loop (29249-29261, blocks the caller up to 15 s, manual click only).

### #3 XR meter subscription re-sent every 50 ms - duplicated work, small cost
- `XrMeterTimer` (27872) calls `Receive-XrMeterPackets` and then `Register-XrMeterSubscription` (26940) **every tick**: 13 UDP packets built with PowerShell array concatenation, while the 5 s `XrKeepaliveTimer` (26909) also re-subscribes. **[M] 0.44 ms per call = 1.2% of a core (8.8 ms of the UI thread per second) and about 260 datagrams per second** to the mixer (Windows PowerShell 5.1 and 7 gave the same).
- Receiving is already efficient: the compiled `XrDrain` empties the socket and only the newest packet per bank is decoded (27190).
- Not measured: whether the mixer really needs a renewal every 50 ms (the code comment says so); the 5 s keepalive suggests 1-5 s is enough. **Must be verified with a long soak before changing.**

### #4 Operator-triggered synchronous sequences - blocking, one-off (<= 1 s)
- `Invoke-AutoStartScenes` (11005): `Set-ObsScene` + `Start-Sleep 500` + `Restore-XrSnapshot` on the UI thread (observed 685-1030 ms).
- Start menu steps: `Start-OnlyTApp` (16421), `Expand-OnlyTWindow` (5221/5234, 2 x 400 ms), `Restore-ZoomFromMonitor` (7053/7065, `DoEvents` loops).
- Zoom key presses: `Set-ZoomWindowFocus` (24022) = AppActivate + 120 ms sleeps, plus 120 ms in the click handlers: **about 240-360 ms per Alt+A / Alt+V** (needed so the key reaches Zoom).
- Settings first-open of a page (19480-19760): 550 ms observed.
- `Start-XrMeterReceiver` (26871): 100 + 50 ms sleeps on mixer (re)connect.
- Inventory: 80 `Start-Sleep`, 20 `DoEvents` (17 functions), 33 `.Wait/.Result` calls; many sit inside background-runspace scripts (Zoom scans, OBS worker) and are harmless.

### #5 Unmeasured - needs data before any change
- `_mixerPanelTimer` (34626, 100 ms): invalidates 10 meter panels, updates 9 labels, runs the limiter loop; **not gated on the panel being visible** [C]. The cost of the Paint handlers is unknown.
- 112 timers exist; about 12 run at <= 100 ms (hotkey poll 50 ms is a flag read; `_uiStallTimer` 100 ms; `obsTimer` 80 ms in-memory); five 1 s clock-style timers (`clockTimer` 11961, `meetingTickTimer` 11992, `meetingTimer` 28875, `cdTimer` 17029, `_onlyTTimer` 16105) may duplicate work. **No per-timer cost has ever been measured** (the built-in tick profiler has never been switched on; no profiler lines exist in any log).

## 3. Timers and overlap (requirements 5 and 8)
- All 112 are WinForms/Dispatcher timers on one UI thread: **two ticks can never run at the same time**; a slow tick only delays later ticks (Windows merges missed WM_TIMER messages, so they do not pile up).
- Re-entrancy is possible only through the 20 `DoEvents` call sites (17 functions). The risky ones are those reachable from a timer or click while another handler waits: `Connect-Obs` (13884), `Invoke-OcrTextCore` (29249, guarded by `_ocrInFlight`), `Find-XrMixer`/`Find-XAirByBroadcast` (26266/26306, legacy synchronous path; live auto-scan uses a background runspace), `Restore-ZoomFromMonitor`, `Wait-AppCloseTick`. Existing guards (`_connectInProgress`, `_xrBusy`, `_ocrInFlight`) cover the main ones.
- Duplicated work found: meter subscription (#3); `GetCurrentProgramScene` asked by three paths (preview worker, `Set-ObsScene`, OBS events); VCam status by events plus a 20 s poll (a deliberate safety net).

## 4. What can run asynchronously without touching controls from other threads
Everything below can stay on the UI thread but stop **waiting**, or become pure data work:
1. OBS requests: no new thread needed. **Fail fast** (see plan) and use the event-fed scene state the app already keeps (`_lastProgramScene`, updated by OBS events and the preview worker) instead of asking OBS each time.
2. OCR: change detection is pure in-memory work on the captured bitmap; Tesseract is already out-of-process.
3. Meter subscription: a timer-rate change, no threading.
4. Sleep-based sequences: could become timer-driven state machines (a larger change; not recommended now).

## 5. Proposed changes, expected gain, risk

| # | Change (minimal) | Expected gain | Risk / thread-safety |
|---|---|---|---|
| A | **Fail fast on a dead OBS socket:** in `Invoke-ObsRequest`, stop polling and throw at once when the socket is not Open (and set the existing 4 s backoff); lower the 5 s deadline for UI-thread callers to about 2 s (local OBS answers in ms) | Removes the 5.1 s freeze when OBS closes or its socket dies; worst steady-state stall falls to about 1 s [E] | Low. A busy OBS (scene collection loading) could occasionally time out at 2 s instead of 5 s: it is retried by the existing logic. No threading change. |
| B | **Skip redundant scene requests:** in `Switch-ProgramScene`/`Set-ObsScene`, if the tracked scene already equals the target and was verified in the last few seconds, return without a round trip; keep one verification every N s | Removes about 0.8 synchronous OBS round trips per second while Auto Toggle runs [E: each normally a few ms] and the exposure to #1 | Low-medium: the tracked scene could be stale if an event is missed, hence the periodic verification. OBS->XR snapshot logic must not change. |
| C | **OCR change detection:** hash the (already captured) grayscale ROI; if unchanged since the last pass, reuse the last text instead of launching Tesseract, still running the existing switch logic every tick; force a real OCR at least every few seconds | UI -2.9% core, tesseract + conhost up to -14.6% core, far fewer process launches [M basis, gain E] | Low-medium: no gain while media is playing; the decision logic (`_stableCount`, `MinSwitchMs`) must see the same results at the same cadence. |
| D | **Throttle the meter subscription** to about once per second (keep the 5 s keepalive) | UI -1.2% core, 260 -> about 13 packets/s [M] | Medium: risk of meter dropouts if the mixer needs faster renewal; needs a long soak test with real meters. |
| E | **Measure first (no code):** create `%APPDATA%\JWL-OBS-Assistant\profile.on` and run one live meeting (10+ min); the existing profiler logs `Tick profile` (top timers by total ms) and `Slow tick` (>= 150 ms) | Names the real owners of the remaining 58% script time: mixer panel, clocks, etc. | None (existing feature; slight overhead). |
| F | Only if E shows it: gate `_mixerPanelTimer` on the panel being visible; merge duplicate 1 s timers | Unknown until measured | Low. |
| - | Not recommended now: replacing the sleep-based sequences (#4), the Zoom key-focus sleeps (needed for the key to arrive), Tesseract reuse via the native library, new runspaces | - | - |

**Realistic expectation [E]:** A + B remove the large, rare stalls; C + D remove about 4 points of the 46.5% (about 9%); the rest of the UI load is many small PowerShell ticks, which only step E can attribute. No change here will make the UI thread dramatically cheaper, and none is needed for CPU capacity (the machine is 87% idle).

## 6. Recommended minimal-change plan (needs approval)
0. **E first** (no code): one profiled live meeting.
1. **A** (fail-fast OBS), the smallest change with the largest effect on stalls.
2. **B** (skip redundant scene round trips).
3. **C** (OCR change detection).
4. **D** (meter subscription rate) only after a soak test; skip if there is any doubt.
5. **F** only if the profile calls for it.
Every step is a new numbered working copy with unit tests that extract the real functions (as for the camera reconnect), no new runspaces or timers, no affinity or priority changes, and reconnect/shutdown paths re-tested (OBS closed/reopened, mixer unplugged, app exit).

## 7. Limits of this investigation
- The ETW trace has no call stacks, so the per-module split is by instruction pointer; the **kernel 26%** is not attributed (probably socket sends, GDI/window messages, process creation and memory management; **not verified**).
- No per-timer cost exists yet (E). The OBS round-trip cost, the mixer panel paint cost and the clock timers are not measured.
- Benchmarks ran in Windows PowerShell 5.1 on this PC, outside the live app (loopback UDP; the real mixer path may differ slightly).
- Stall classification (start-up / shutdown / steady) uses the log only: start-up = first 60 s, shutdown = last 90 s of a session.

## 8. Files
`analysis_ui_modules.json` (UI-thread samples by module), `cpu_audit_ui_modules.py`, `cpu_audit_ui_bursts.py` (burst analysis of `app_samples.csv` in the CPU audit folder), `bench_xr_subscription.ps1`, `bench_ocr_pass.ps1`. The ETL/CSV traces stay in the Copilot session folder (see the CPU audit report).
