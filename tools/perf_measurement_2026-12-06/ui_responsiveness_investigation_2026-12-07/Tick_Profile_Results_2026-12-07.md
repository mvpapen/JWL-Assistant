# Tick profile results - step E of the UI responsiveness investigation

Live session 2026-12-07 **22:00:36 - 22:16:19 (about 15.7 min)**, `JWL+OBS Assistant v7.0.24.ps1` (same code as v7.0.23i), built-in tick profiler on (`profile.on`), XR mixer panel open (its 100 ms timer ran 9.1 times per second), mixer connected, Auto Toggle used. Figures are summed from the 15 one-minute "Tick profile" blocks (top 8 items per minute). The raw log is not stored here (it contains meeting details); the aggregated numbers are.

## UI-thread time per timer (steady state, blocks 3-15)

| Timer / work item | Line | ms per minute | % of one core | Avg per tick | Max tick |
|---|---|---:|---:|---:|---:|
| **XrMeterTimer** (meter receive + re-subscribe, 50 ms) | 27872 | 3,027 | **5.0%** | 3.16 ms | 141 ms |
| **_mixerPanelTimer** (invalidate meters, labels, limiter, 100 ms) | 34625 | 2,316 | **3.9%** | 4.21 ms | 132 ms |
| **scanTimer** (OCR pass, 300 ms) | 28519 | 2,188 | **3.6%** | 11.40 ms | 33 ms |
| work: shell row3 (WPF dispatcher timer) | - | 536 | 0.9% | 1.55 ms | 107 ms |
| work: shell row4 | - | 425 | 0.7% | 2.49 ms | 41 ms |
| work: shell status bar | - | 327 | 0.5% | 5.53 ms | 24 ms |
| `_afTimer`, `_jwlOcrTimer`, `_obsAutoMinTimer`, `meetingTimer` | various | about 195 each | 0.3% each | 0.1-11.5 ms | <= 41 ms |
| **Total of the timers listed** | | | **about 15% of one core** | | |

- The timers explain only about **15% of one core**. The UI thread was 46.5% of a core in the earlier live audit, so **roughly two thirds of the UI thread's work is not inside a timer tick** (paint handlers, WPF dispatch/rendering, event handlers, OBS/Zoom result handling). The profiler cannot see those.
- **`XrMeterTimer` costs 3.16 ms per tick**, not the 0.44 ms measured for the re-subscription alone: about 2.7 ms per tick is receiving and decoding meter packets in PowerShell. It ran 15.8 times per second (ticks arrive late), so the meter timer is the largest single timer.
- `scanTimer`'s two ticks per OCR pass (about 22 ms together) match the 18.6 ms per pass measured in the benchmark.
- The mixer panel timer's **Paint handlers run outside the tick** and are not in these numbers.

## Slow ticks (>= 150 ms) and stalls
- **None after 22:01:31** (14.5 minutes of steady state): no slow tick, no "UI stall" line.
- All 6 slow ticks were in the first 90 s: repaintTimer 194 ms, startTimer 161 ms, **obsAutoTimer 528 and 678 ms** (`Connect-Obs` on the UI thread at start-up), joinTimer 153 ms, `_participantsPollTimer` 167 ms.
- "UI stall" lines: 3,576 ms at 22:00:40 (start-up), 676 ms at 22:00:50 (the OBS connect), 834 ms at 22:01:03, 2,691 ms at 22:16:18 (shutdown).
