# Change C - OCR change detection (v7.0.24c, working copy of v7.0.24b)

Not merged; v7.0.24 (release) and v7.0.24a/b are unchanged. Approved design: `OCR_Change_Detection_Proposal.md` (exact comparison, commit only on a clean run, reset points, decision logic on every identical tick, no forced OCR, only the 300 ms Auto Toggle scan).

## What changed
- **`OcrFrameGate`** (new compiled helper, own `Add-Type` block after `RoiScreen`): `Check` (1 identical / 0 different / -1 uncertain), `Hold`, `Commit`, `Reset`. Exact byte comparison of the raw capture, no tolerance, every error answers "uncertain".
- **`scanTimer` tick (300 ms unchanged):**
  - start tick: capture as before, compare with the reference frame; **identical and a stored result exists** -> no grayscale, no PNG, no process; the stored text goes through the decision logic at once. **Different or uncertain** -> `Hold` + the unchanged launch code in the same tick.
  - collect tick: unchanged, plus: a **clean run** (output file written and exit code 0) commits the held frame and stores its text; any other outcome resets the reference, so the next tick reads the picture again.
  - A null capture keeps the old "ROI invalid" path and drops the reference.
  - Cycle while the picture keeps changing is exactly as before (start, collect, start, collect).
- **`Invoke-OcrScanResult`** (new function): the unchanged decision block (keyword hit/miss, stable count, `MinSwitchMs`, `Switch-ProgramScene`) moved out of the tick so both paths share it. Stored text is judged against the **current keyword** every tick (a keyword change applies at once); labels, chip and tooltip are redrawn only for a real pass or when the hit changes.
- **`Start-AutoToggle`** resets the reference (a new run always starts with a real pass).
- **Log:** every 5 minutes one line `OCR change detection: N scans in the last 5 min, M unchanged (Tesseract not started), K passes started`.
- Nothing else touched: hand-raise and Zoom status code (verified by test: they contain no reference to the gate, `Get-ROI` or Tesseract), manual Check Status, the Settings ROI test, the 3 s display monitor (Auto Toggle off) and the start-up probe still run a real OCR.

## Tests
- `tools\perf_measurement_2026-12-06\ocr_gate_unit_test.ps1`: **45 of 45 pass on PowerShell 7 and Windows PowerShell 5.1.** The real helper, decision function and the real scan-tick scriptblock are extracted from the script and driven with fake frames, a fake Tesseract process and a fake clock. Covered: helper identical/different/size change/null/disposed/no-reference/Hold failure/Reset; 1 launch for 10 static ticks with the decision still running each tick; a change launches in that same tick; failed run (no output file, exit code 1) relaunches; size change; restart; keyword change without new OCR; a constantly changing picture keeps the old 2-tick cycle (5 launches in 10 ticks); null capture; nothing captured while a process runs; summary line; hand-raise/Zoom code untouched.
- Compare cost 0.006 ms per call on a 12x8 test frame (0.03 ms on your 114x80 region in the earlier probe).
- Regression: OBS request test 42/42, Zoom health 17/17, camera reconnect 34/34. Analyzer 1578 findings (identical to 24b), parse OK on 7 and 5.1, PSScriptAnalyzer hints identical to 24b (1206), `integrity.py verify` OK.

## Expected effect (static year-text display)
Tesseract launches about 1.5 per second -> about 0; Tesseract + conhost about 14.6% of a core -> about 0; UI thread about neutral (the capture every 300 ms costs about 11 ms, i.e. about 4% of a core, about the same as today); a real screen change starts Tesseract within 300 ms. A constantly changing picture (video) behaves as today.

## Not tested (needs the live run)
Real captures through the app, real Tesseract, a video on the display, Auto Toggle start/stop cycles.

## Live test plan
1. Start v7.0.24c, turn Auto Toggle on with the year text showing. In a second window run `count_ocr_passes.ps1 -Seconds 180`: expect close to 0 PNG files per second (before: about 1.5).
2. Play a video on the display for a minute: PNG files appear at about 1.5 per second again (as before) and the scenes switch as usual; stop the video and it goes quiet again.
3. Check the log for `OCR change detection: ...` after 5 minutes and that scene switching follows the display (year text -> camera scene, video -> Media) as before.
4. Send me the log.
