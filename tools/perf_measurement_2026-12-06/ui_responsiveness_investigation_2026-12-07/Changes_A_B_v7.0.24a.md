# Changes A and B - JWL+OBS Assistant v7.0.24a (working copy of v7.0.24)

Not merged. v7.0.24 (the released script, EXE and Setup) is unchanged. Unit test: `tools\perf_measurement_2026-12-06\obs_request_unit_test.ps1`.

## A - OBS requests no longer freeze the window on a dead socket (`Invoke-ObsRequest`)
- **Defect fixed.** When OBS closed or crashed while a request was waiting, `Receive-Text` returned at once and the wait loop spun on the dead socket until the 5 s deadline (the 5136 ms stall seen in testing). The loop now checks the socket (existing `Test-ObsSocketOpen`) whenever nothing arrives, and throws `OBS connection closed while waiting for: <request>` immediately. No backoff is set, so a reconnect can use OBS at once. A throttled log line says `the connection closed while waiting for '<request>' - the request was stopped at once`.
- **Shorter wait for ordinary requests.** An open socket with a frozen OBS now gives up after **3 s** instead of 5 s (about 3.6 s in the test including the last receive; the 4 s backoff after a timeout is unchanged). Output start/stop (`Start|Stop|Toggle` + `VirtualCam|Record|Stream|ReplayBuffer|Output`), screenshots and `SaveReplayBuffer` keep the **5 s** wait. Both values are script variables (`_obsReqDeadlineSec`, `_obsReqSlowDeadlineSec`).

## B - no repeated scene round trip (`Set-ObsScene`)
- `Set-ObsScene` used to ask OBS `GetCurrentProgramScene` on every call, and Auto Toggle's OCR loop calls it about every 1.3 s. It now returns at once when the **tracked scene already is the wanted one and OBS confirmed it less than 5 s ago** (`_obsSceneTrustSec`). Otherwise it asks OBS exactly as before.
- **Confirmation** comes from a real `GetCurrentProgramScene`/`SetCurrentProgramScene` reply or from an OBS scene-change event (`Invoke-ObsSceneChange`). It is **cleared** when the connection closes (`Close-Obs`), when a scene-change event is dropped by the 300 ms debounce, and it is never trusted while not connected. Right after start-up or a reconnect OBS is asked first.
- **Residual risk:** if someone changes the scene in OBS itself at almost the same moment the OCR loop wants the same scene the app thinks it is on, that one switch can be skipped until the OBS event arrives (at most about 2 s: the event pump runs every 2 s) and the next OCR pass (about 1.3 s later) corrects it.
- Expected effect: about 0.8 synchronous OBS round trips per second fewer while Auto Toggle runs, and no exposure to a frozen OBS from those calls.

## Test results
- `obs_request_unit_test.ps1`: **39 of 39 pass** on PowerShell 7 and Windows PowerShell 5.1 (real functions extracted by AST; fake socket, fake clock, request counters). Against v7.0.24 the same dead-socket case **spins** (the 5000-call guard trips), which shows the defect.
- Zoom health test 17/17, camera reconnect test 34/34 (both hosts) on 24a.
- Repo analyzer: 603 functions, **1578 findings, identical to v7.0.24**, 0 parse errors (incl. 5.1). Parse OK, line endings intact, `integrity.py verify` OK.
- An earlier draft defined a second `Test-ObsSocketOpen`; the analyzer flagged it as shadowing the existing one used by `Send-ObsJson`, so it was removed and the existing function is reused.

## Not tested (needs a live run)
OBS closed and reopened during a live session, OBS frozen with the socket open, Auto Toggle scene switching on a real meeting, manual scene changes in OBS while Auto Toggle runs.

## Live test plan
1. Start v7.0.24a with Auto Toggle on; confirm scene switching still works both ways (display / Media).
2. While Auto Toggle runs, **close OBS**: the app should not freeze (no "UI stall" of about 5 s); the log should show `the connection closed while waiting for ... stopped at once` or the usual `websocket closed`; start OBS again and confirm it reconnects.
3. Change the scene by hand in OBS while Auto Toggle is on; the app should follow within a couple of seconds.
4. Check the log for "UI stall" lines.
