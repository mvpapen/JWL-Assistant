# Stability, UI stall and split-off audit: v7.1.3

Audit date: 2026-12-24. Audit only, no code was changed.

## Scope and method

| Source | What it covers |
| --- | --- |
| `JWL+OBS Assistant v7.1.3.ps1` (28,087 lines, 1.5 MB) | Main script |
| `Zoom\JWL-Zoom.ps1` (6,789 lines), `Mixer\JWL-Mixer.ps1` (3,820 lines) | Modules |
| `tools\jwl_analyzer` run on `dist\JWL+OBS Assistant v7.1.3.ps1` | 670 functions, 1,698 candidate findings, 0 parse errors |
| App logs in `%APPDATA%\JWL-OBS-Assistant\logs` (14 files) | Real stalls, errors, CPU and memory |

Limits: the app was not run during the audit. The logs cover several builds, most of them older than v7.1.3. Stall causes are matched by the log lines written around each stall, so they show correlation, not proof. Line numbers refer to the v7.1.3 main script.

## Verdict

- **Stability is good.** The logs hold no `UNHANDLED` or `FATAL` entry. Exception handlers are in place for WinForms, WPF and other threads, and settings are saved atomically.
- **Stalls are real but mostly short.** Most happen at start-up.
- **Splitting is safe if it only moves functions.** It makes the file easier to work in. It does not reduce stalls or coupling.

## 1. UI stalls

202 stalls of 500 ms or more, in 26 sessions of v7.0.27 to v7.1.3:

| When | Count | Median | Longest | Impact |
| --- | --- | --- | --- | --- |
| First 10 s after "Ready" | 119 | 1.7 s | 3.5 s | Low, mostly behind the start-up splash |
| Settings dialog / page build | 20 | 0.6 s | 1.0 s | Visible |
| OBS connect (success) | 15 | 0.7 s | 1.2 s | Visible |
| OnlyT start | 14 | 0.9 s | 1.4 s | Visible |
| Close All / exit | 13 | 2.7 s | 2.8 s | Low, the app is closing |
| OBS launch / auto-minimize / virtual camera | 7 | 1.0 s | 1.4 s | Visible |
| Other or unidentified | 14 | 0.6 s | 2.9 s | |

### 1.1 Confirmed cause: a sleep on the UI thread after OBS connects

`Invoke-AutoStartScenes` runs `Start-Sleep -Milliseconds 500` (line 10942) between the scene switch and the XR snapshot. Your `Speaker` row has Auto Start and a snapshot, so this runs on the first connect of each session. It is most of the typical 0.7 s stall.

**Fix:** restore the snapshot from a one-shot `Forms.Timer` instead of sleeping. Small change, low risk.

### 1.2 Latent risk: OBS requests are synchronous on the UI thread

`Invoke-ObsRequest` (line 13667) waits for the reply without pumping messages. If OBS is frozen but its socket stays open, one call can block the window for 3 s (5 s for virtual camera, record, stream and screenshot requests). A 4 s backoff then limits repeats. I did not find this clearly in the logs.

**Fix (large):** send OBS requests from a background runspace, as the OnlyT monitor and Zoom status already do. Do this only if measurements show OBS calls are slow.

### 1.3 Settings pages

Median build time: ScenePicker + Snapshots 849 ms (2 samples), XR Family Mixer 693 ms (3), Zoom Settings 454 ms (12), OBS Control 305 ms (3). Pages are already built only when opened. Improve these only if it bothers you.

### 1.4 Cause not established

- **OnlyT start** (14 stalls): follows `Start-OnlyTApp`.
- **Close All** (13 stalls, very consistently 2.7 s): falls between `Virtual Camera: OFF` and `asked OBS to exit`.

**Next step:** the stall detector (around line 14430) reports how long, not what. Add a small timing wrapper that logs the name of any timer tick or click handler taking over 300 ms, and time the steps in `Close-ObsGracefully`.

### 1.5 Checked and not a stall cause

`XrMeterTimer` re-sends the meter subscription every 50 ms, 13 UDP packets each time (about 260 per second). The 5 s keepalive timer already re-subscribes. Measured cost in Windows PowerShell 5.1 against a dummy port: 0.39 ms per tick, about 0.8 % of the UI thread. It is redundant network traffic. Change it only with the mixer connected to test.

## 2. Stability

### 2.1 A reconnect to OBS switches to the camera scene (decide if wanted)

`Connect-Obs` (line 13806) sets the program scene to the camera scene on every successful connect, unless a scene was preserved. Nothing in the three source files ever sets `$script:_preservedScene` to a value. If the OBS control socket drops while media is live, the reconnect cuts to `Speaker`. The 2026-12-07 log shows such a drop (`Receive-Text: websocket closed`).

**Suggested:** switch to the camera scene only on the first connect of a session. On a reconnect, leave the scene alone.

### 2.2 Some OBS failures are lost silently

| Where | Lines | What could go unnoticed |
| --- | --- | --- |
| Fade to Black | 15716-15718, 15735-15736, 15747-15748 | Scene not switched, or your transition not restored |
| `Stop-ObsOutputsForExit` | from 26807 | Stream, recording or virtual camera not stopped |

**Fix:** add `Write-ThrottledLog` to these empty `catch` blocks.

### 2.3 Empty catch blocks

The analyzer counts 1,298 empty catches and 94 that only return a default value. Do not try to fix them all. It rates 20 as high severity: mostly OBS actions (2.2), closing programs, and a few single cases (settings backup, meter receiver, preview worker, Polls, Attendance timer).

### 2.4 Redefined functions

- The main script replaces four Zoom module functions with wrappers (lines 118-260): `Start-ZoomColdGate`, `Start-WaitingRoomRunspace`, `Add-ZoomAdmissionLogEntry`, `Get-ZoomAttendanceMode`. This works, but only because of load order.
- `Update-MusicButtonVisual` is defined twice (lines 11438 and 19333). The second one wins.

### 2.5 CPU and memory

- CPU: median 1.7 % of 32 cores, about half of one core (10-24 December logs). I did not find which thread uses it. Measure per thread while the app runs.
- Memory: v7.1.x sessions of about an hour peaked at 710 MB. Some builds up to v7.0.27 reached 2.6 GB. I did not establish why it changed, so keep an eye on the CPU Monitor line.

### 2.6 Already fixed

The 17 `Scene change FAILED` lines in the logs all come from one v7.0.24 session. `Set-ObsScene` now skips the request when OBS is not connected.

## 3. Split-off plan

Moving a function into a dot-sourced file keeps the same scope, so behaviour stays the same. `Build.ps1` picks up new dot-source lines by itself, and the installer only ships the flattened EXE.

### 3.1 Clean up first

1. **Version history** (lines 278-919, about 640 lines) to `CHANGELOG.md`.
2. **Delete unused functions.** These 13 names appear only at their definition: `New-WpfShellAfControl`, `Connect-ObsLegacy`, `Find-ExistingConfigs`, `Start-StartMenuEarlyApps`, `Set-JwlOutputFocus`, `Invoke-ObsRequestLegacy`, `Get-SourceScreenshotBase64`, `Get-JwlProjectorDisplayToggle`, `New-Cts`, `Get-TrackedSceneName`, `Get-OnlyMProcess`, `Register-ConfigChangeCallback`, `Get-InputList`. `Send-ObsJsonLegacy` and `Read-ObsJsonLegacy` are only used by the legacy pair, so they can go too.
3. **Fold the four Zoom wrappers into the Zoom module** and remove the first `Update-MusicButtonVisual`.

### 3.2 Move, in this order

| Step | New file | Content | About | Notes |
| --- | --- | --- | --- | --- |
| 1 | `Web\JWL-WebPresenter.ps1` | 31 functions and `$script:_wpSyncScript` (lines 17755-19100) | 1,300 lines | Compact block, good first test |
| 2 | `Settings\JWL-Settings.ps1` | `Show-SettingsDialog` (from line 19914) | 4,100 lines | Largest single gain, one function |
| 3 | `Music\JWL-Music.ps1` | LibVLC, music engine, player popup (mostly lines 10486-11760) | 1,200 lines | Leave the timers and button wiring |
| 4 | `OnlyT\JWL-OnlyT.ps1` | OnlyT / OnlyM functions | 600 lines | Spread over several places |
| 5 | `Obs\JWL-Obs.ps1` | Send, receive, request, connect (around lines 13390-14021) | 700 lines | Prepares for 1.2; test with OBS |

Leave the WPF shell, camera / Auto Frame and the large timer and form handlers in the main script for now. They share the most state.

### 3.3 Rules for each step

- Add a profile to `tools\Split-Module.ps1` (it has only `Zoom` and `Mixer`) and an entry in `tools\Update-Index.ps1`.
- Move only functions and self-contained variables. Event wiring and `Add-Type` blocks stay where they are.
- One module per version. Build the EXE and try that feature before the next step.

## 4. Recommended order

| Priority | Item | Size | Section |
| --- | --- | --- | --- |
| 1 | Keep the current scene on OBS reconnect | Small | 2.1 |
| 2 | Replace the 500 ms sleep with a timer | Small | 1.1 |
| 3 | Log which handler stalled | Small | 1.4 |
| 4 | Log the silent OBS failures | Small | 2.2 |
| 5 | Changelog, unused code, wrappers | Medium | 3.1 |
| 6 | Module moves, one at a time | Medium each | 3.2 |
| 7 | OBS requests off the UI thread, if measurements justify it | Large | 1.2 |

Also minor: `Build-App.ps1` still defaults to version `7.0.9` and a `new UI.ps1` source, so it fails without parameters.
