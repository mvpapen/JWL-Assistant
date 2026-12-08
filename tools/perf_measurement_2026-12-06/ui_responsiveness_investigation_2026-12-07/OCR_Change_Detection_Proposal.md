# Proposal C - OCR image-change detection (design for approval; no code written yet)

Base: `JWL+OBS Assistant v7.0.24b.ps1`. Line numbers refer to that file. **Constraints you set:** the 300 ms scan stays; capture and check every 300 ms; skip Tesseract only when the image is confirmed unchanged; launch immediately on a change; no extra debounce or cooldown; comparison must not delay the next scan; keep hand-raise detection and Zoom status recognition unchanged; reliable fallback when the comparison fails or is uncertain.

## 1. What I measured
| Measurement | Result |
|---|---|
| Your OCR region (114 x 80 px on DISPLAY2) shows the year text "5:3." | `ocr_roi_example.png` |
| 300 captures at 300 ms (90 s), compared exactly with the reference frame | **299 identical (99.7%)**, 0 different, 1 first frame. Today about 141 Tesseract launches in that time; with the gate **1**. |
| Cost of the exact comparison (prototype helper) | **0.03 ms median**, 0.05 ms p90 (copying the frame out included) |
| Cost of the capture (`CopyFromScreen`, Per-Monitor-V2 like the app) | **10.6-11.4 ms median**, p90 17-18 ms. Plain `BitBlt` without `CAPTUREBLT` is the same (11.2 ms), so the capture cannot be made cheaper without dropping the 300 ms check. |
| Today's scan tick on the UI thread (profiler) | 11.4 ms average per tick, 3.6% of a core; one pass = 2 ticks, so about 640 ms per pass |
| Tesseract + conhost (earlier ETW) | about 9.7% + 4.9% of a core, 382 launches per 245 s |

This **corrects my earlier estimate**: I had assumed a 4 ms capture and that skipping the capture was allowed. With a capture every 300 ms the UI thread does **not** get cheaper.

## 2. What the change does and does not give you (static year-text display)
| | Today | With the change |
|---|---|---|
| Tesseract launches | about 1.5 per second | about 0 (one per real change) |
| Tesseract + conhost CPU | about 14.6% of a core | about 0 |
| Process creations (and the temp PNG/TXT files) | about 90 per minute | about 0 |
| UI thread (capture + compare every 300 ms) | 3.6% of a core | **about 4% (+0.4 point, i.e. neutral)** |
| Time from a screen change to Tesseract starting | up to about 0.64 s | **at most 0.3 s** (next tick) |
| Screen constantly changing (video playing) | one pass per about 0.64 s | **identical to today** (no saving, no harm) |

So C is a **system-load and process-churn** improvement, not a UI-responsiveness one. It is also slightly faster to react to a real change.

## 3. Design (UI thread only: no new timers, threads or runspaces)
**New compiled helper `OcrFrameGate`** (added next to `RoiScreen`, static, used only from the UI thread):
- `Check(Bitmap)` returns **1** identical to the reference frame, **0** different, **-1** uncertain (no reference, different size or format, lock error, any exception).
- `Hold(Bitmap)` copies the frame that is being sent to Tesseract (the pending frame).
- `Commit()` makes the pending frame the reference, `Reset()` drops reference and pending.
- The comparison is an exact byte comparison on the raw capture (before the grayscale step), in place, with no allocation (one 36 KB copy per real launch).

**`scanTimer` tick (line 28559), changed only at the "start a pass" step; everything above it stays:**
1. Existing guards (running, ROI set, Tesseract path) unchanged.
2. A process is outstanding: unchanged (wait while it runs; when it has exited, collect the text). **New:** if the run was successful (output file present and exit code 0) call `Commit()`, otherwise `Reset()`. Then the existing `return` (the next tick starts a pass), so the pass cycle stays exactly as today while the screen changes.
3. No process outstanding: capture (as today). `null` capture keeps today's "ROI invalid" path.
4. `Check(bmp)`:
   - **1 (identical) and a valid stored result exists** -> no grayscale, no PNG, no process. Run the same decision logic as a collected pass, using the stored text (`_lastOcrText`).
   - **0 or -1** -> launch Tesseract **immediately in this tick** exactly as today, after `Hold(bmp)`.
5. The "decision logic" (lines 28583-28625: keyword test, hit/miss, stable count, `MinSwitchMs`, `Switch-ProgramScene`) moves unchanged into one function used by both paths. The keyword is tested against the stored **text** every time, so a keyword change in Settings applies at once without a new OCR.
6. **Reset points:** Auto Toggle start and stop (line 28475 already resets the other state), a failed run, a null capture, a Tesseract-path or ROI error. A changed ROI size gives `-1`.
7. In the identical path only the decision logic runs (no `Set-OcrHealth`, tooltip or chip refresh, because nothing changed); real passes refresh them as today.

## 4. Fallbacks (comparison fails or is uncertain)
- Any `-1` or exception inside the helper leads to a normal OCR launch, i.e. today's behaviour.
- A failed Tesseract run (no output file, non-zero exit, timeout) is never remembered: `Reset()`, so the next tick retries.
- No stored result yet (start-up, after Auto Toggle starts) always launches.
- Optional safety net (your call): a real OCR at least once per minute even if nothing changed. It is not needed for correctness (identical input gives identical output) and is not a cooldown; I recommend **leaving it out** unless you want it.

## 5. What is untouched
- **Hand-raise detection and Zoom status** use UI Automation scans on background runspaces; they never call `Get-ROI`, Tesseract or `_lastOcrText` (the only users are the JWL display monitor code: lines 17372, 17438, 19966, 28629, 30336, 30362). They are not touched, and a test will assert that.
- The 300 ms interval, `ConfirmHits`, `MinSwitchMs`, the scene logic, the manual **Check Status (OCR)**, the Settings ROI test, the 3 s `_jwlOcrTimer` (Auto Toggle off) and the start-up probe all keep running a real OCR exactly as today.

## 6. One behaviour difference to approve
While the screen is static, the hit/miss decision logic would run **every 300 ms tick** (about 3.3 per second) instead of about once per 640 ms. The outcome is the same (it is idempotent and still limited by `MinSwitchMs` = 1 s), so a manual scene change in OBS is corrected up to about 0.3 s sooner. If you prefer exactly the old cadence I can run the decision only on every second identical tick (about 6 lines more).

## 7. Risks
| Risk | Assessment |
|---|---|
| Identical pixels but a different Tesseract result | Not possible for a deterministic engine; failed runs are never cached |
| Stale reference after Settings change | ROI size change -> uncertain; same-size ROI shows other pixels -> different; keyword applied to stored text; Tesseract path change caught by the existing guard |
| Display asleep or black | Static black frames are cached with an empty result, same as today's miss |
| Small pixel noise (video compression, flicker) | Frame is then "different" and OCR runs as today (no gain, no harm). Exact equality is used on purpose: no tolerance, no uncertainty |
| More frequent decision evaluation | Section 6 |
| Thread safety | Single UI thread, one outstanding process at a time, helper state touched only from `scanTimer` |

## 8. Test plan
- **Unit tests** (real functions extracted by AST, fake helper, fake clock): static frames give 1 launch then none, with the decision evaluated every tick using the stored text; a change launches in that same tick; `-1` launches; a failed run is retried on the next tick; change and change-back; ROI size change; Reset on Auto start/stop; keyword change without new OCR; the pass cycle is unchanged while frames keep changing; hand-raise/Zoom code paths contain no reference to the gate.
- **Helper test**: identical, one-pixel difference, different size, null, disposed bitmap; timing under 0.2 ms.
- **Live test** (you): Auto Toggle on for 5 minutes with the year text showing, then play a video on the display, then back. Count `tesseract.exe` starts (I will give you a one-line way to count the temp PNG files) and watch the log for the new `OCR gate: N ticks, M skipped` summary line (once per 5 minutes) and for correct scene switching.
- Same checks as before: parse, 5.1 parse, analyzer finding count unchanged except for the helper, existing unit tests, `integrity.py verify`.

## 9. Decisions I need from you
1. Approve the design in sections 3-4 (exact equality, commit-only-on-success, reset points).
2. Section 6: decision logic every identical tick, or the old cadence?
3. The optional once-a-minute forced OCR: leave it out (recommended) or add it?
4. Also apply the gate to the 3 s display monitor used while Auto Toggle is off (`_jwlOcrTimer`, about 0.3 launches per second)? Not included unless you say so.
