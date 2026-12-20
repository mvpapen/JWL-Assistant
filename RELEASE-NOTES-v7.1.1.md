# JWL Assistant v7.1.1

Upgrade from any earlier version. Download **JWL-Assistant-Setup-7.1.1.exe** below and run it (your settings are kept).
This version includes everything from v7.0.27 and earlier (see RELEASE-NOTES-v7.0.27.md).

**Highlights:** Zoom is now read by a **separate Zoom helper**, so the app no longer goes blind to Zoom after a cold start; **Auto PiP** for still pictures; a **JW Library video return button**; and a smoother window while Auto Toggle is live.

> **Important:** the app reads Zoom through the **ZoomHelper** folder (`JWL-ZoomHelper.ps1`, `JWL-ZoomHelperClient.ps1`, `Test-ZoomHelper.ps1`). The installer puts it next to `JWL Assistant.exe`. For a portable copy, keep the `ZoomHelper` folder next to the EXE. The Zoom and mixer code are built into the EXE itself.

## New

### 🔎 Zoom helper (Settings > Zoom > Helper, on by default)
- **Zoom is read in a process of its own.** It uses the native UI Automation API, finds Zoom's windows by window class (any Zoom language), and is restarted at once when it stops answering or sees only an empty Zoom window. This cures the "app is blind to Zoom" problem **without restarting the app** (the old automatic app restart is gone).
- It is used for the **Zoom status** (mic, camera, "you are in the meeting"), **Auto Hand Alert**, **Auto-Admit / waiting room**, the **Polls count**, the **mic and camera buttons** (they press Zoom's own toolbar buttons, no keys sent) and opening the **Participants** and **Polls** panels.
- **Fallback:** after 3 failed helper reads in a row for a function the built-in reader takes over for 5 minutes, then the helper is tried again. This now also applies to **Auto Hand Alert** (before, a helper that could not start was launched again every 1-8 s). The log says when the 5 minutes are over.
- **New log line** at the first helper start of each run: helper, Zoom and Windows versions and the start time, to help on another PC.
- The helper compiles itself on its first run (a few seconds) and keeps its files in `%LOCALAPPDATA%\JWL-Assistant\zoom-helper`.

### 🖼️ Auto PiP (Settings > PiP Media)
- The PiP source goes on by itself **only while JW Library shows a still picture** during a Media scene. A picture must be on screen for 10 s with no player controls before PiP goes up, so a video never gets PiP put up and taken down again. An optional **extra delay (0-120 s)** can hold PiP back further.
- A red **A** dot on the PiP button means Auto PiP is waiting, green means PiP is up. A manual click on the PiP button wins for that Media scene.
- When "Enable PiP Media toggle button" is off, the Auto PiP rows are greyed out and the PiP button stays visible but grey.

### ⏪ JW Library video return button (Settings > PiP Media, off by default)
- While OBS shows the Media scene, the Media button turns green with a back arrow. Click it to press **Back** in JW Library and leave the video. With Auto Toggle off it also returns OBS to the previous scene first, so the audience never sees JW Library change pages.

### 🎥 Cold start Scan Gate (Settings > Zoom)
- New checkbox, **on by default** (same behaviour as before: scans wait 10 s after the meeting window shows). Off = fast start: scans start 3 s after the meeting window shows (in four live tests Zoom was read 13-15 s after it was started, instead of about 27 s).

### 🚪 Admit button and Polls count
- **Left-click on the orange Admit button admits everyone waiting** at that moment. The Auto-Admit list opens with a **right-click**. Guests admitted with the button are asked about afterwards ("Add to Auto-Admit list?").
- **Polls count:** while Auto-Admit is active the count is read at the normal pace (it could be 5+ minutes late before). After a guest is admitted, one extra read follows 75 s later if the poll is still open.
- **Hide / show the Polls window:** an eye on the Polls button hides (minimizes) and shows the Polls window without hiding it from the scans. New option *Hide Polls window after launch*.

### 🎬 Camera ready while Media is live (Settings > OBS control, on by default)
- Changing the scene during a song no longer shows the camera: **<Cut** fires the camera preset without switching, and the app goes to that scene after the media.

## Improved
- **Window moves smoothly while Auto Toggle is live.** The whole OCR scan now runs in the background (the scan interval is unchanged).
- **Auto-ducking of the podium line** no longer starts a minute late after OBS connects late.
- **Zoom scan load** readout shows the real load on Zoom (the helper's own time); the log has one line per reading.
- **Polls count under the Polls button** shows without a manual click, and the Polls window is put away the Windows way so it stays readable.
- The **Cut** button stops flashing once the media is over.
- The "Starting programs" window no longer opens in the middle of the screen (it covered Zoom's Polls window).
- Settings > Zoom layout fixes (clipped icon, tight rows, hints).
- More **log lines** for the Web Presenter audio and for each Zoom cold-start step.

## Notes
- Tested live on the development PC (several cold starts: app-started, Zoom started by hand and the app's Join button). **Not yet validated at the Kingdom Hall.** On a new PC, run `ZoomHelper\Test-ZoomHelper.ps1` once, and open Zoom once before the first meeting so the helper is compiled.
- If Windows app control (Smart App Control / WDAC) blocks the helper, the app falls back to its built-in Zoom reader; the log says why the helper did not start.
- The code is split into separate files in the source repository (Zoom, Mixer). The EXE has them built in.
- OBS Studio: use v32.1.2 for now (newer versions have PTZ control problems).
- OCR needs Tesseract OCR; setup offers to install it if it is missing.
