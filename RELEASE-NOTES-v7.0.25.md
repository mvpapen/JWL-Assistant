# JWL Assistant v7.0.25

Upgrade from any earlier version. Download **JWL-Assistant-Setup-7.0.25.exe** below and run it (your settings are kept).
This version includes everything from v7.0.24 and earlier (see RELEASE-NOTES-v7.0.24.md for the mouse lock button, the lighter Zoom scans, the camera-preview size fix and the Web Presenter).

**Highlights:** OBS closing no longer freezes the app, Auto Toggle's OCR starts Tesseract only when the picture changes, and an old temp-file leak is fixed.

## Fixed and improved

### 🎥 OBS closing or crashing no longer freezes the window
- **The problem:** if OBS was closed (or its connection died) while the app was waiting for an answer, the app kept polling the dead connection for the full 5 seconds, so the window was frozen. In testing this showed as a **5.1 s "UI stall"**.
- **Now:** the app notices the closed connection at once and gives up that request immediately (log line: `the connection closed while waiting for '...' - the request was stopped at once`). In a live test, closing and reopening OBS during Auto Toggle caused **no stall at all**, and the app reconnected within 2 seconds of OBS starting.
- When OBS is still open but not answering, an ordinary request now waits **3 s instead of 5 s**. Starting or stopping the virtual camera, recording, streaming or the replay buffer, and screenshots keep the longer 5 s wait.
- While OBS is not connected, Auto Toggle's scene changes are skipped quietly instead of failing twice per second and filling the log; one line per 10 seconds says so.

### 🔁 Fewer questions to OBS during Auto Toggle
Auto Toggle used to ask OBS "which scene is live?" before every scene decision (about once every 1.3 seconds) and wait for the answer. It now trusts the scene OBS reported (a reply or OBS's own scene-change message) within the last 5 seconds and only asks again when that is older, after a reconnect, or when a different scene is wanted. Scene changes you make in OBS by hand are still followed within a couple of seconds.

### 🔍 OCR only runs when the picture changes
- Auto Toggle still checks the OCR region **every 300 ms**, but it now starts Tesseract only when the picture is different from the last one that was read. An identical picture reuses the last result, so the same decisions are made with no new process.
- **Measured live:** with the year text showing, **0 Tesseract runs in 60 seconds** (before: about 1.5 per second). In a session where you changed the display several times, **268 of 296 checks needed no Tesseract run**. Tesseract plus its console host used about 14.6% of one processor core before (measured earlier), and each run created a process.
- A change on the display is acted on within 300 ms. A video or anything that keeps changing behaves exactly as before.
- Safe by design: the comparison is exact (no tolerance), a failed Tesseract run is never remembered, and any doubt (different size, comparison error, restart of Auto Toggle) simply runs Tesseract as before. Hand-raise detection and Zoom status do not use OCR and are unchanged.
- The log shows one line every 5 minutes: `OCR change detection: N scans ... M unchanged (Tesseract not started)`.
- This saves processor time and process starts outside the app; the app's own window thread uses about the same as before.

### 🧹 Temp-file leak fixed
Every OCR pass used to leave one **empty `tmp*.tmp` file** in your temp folder (the app created a temporary file and then only changed the extension of its name). On a PC that ran for weeks this added up to tens of thousands of files. Fixed: the pictures are now named `jwlocr_*.png` and deleted after use, and nothing else is left behind.

To remove the old files (optional; empty files only, nothing from the last day), in PowerShell:
```powershell
Get-ChildItem $env:TEMP -Filter 'tmp*.tmp' -File | Where-Object { $_.Length -eq 0 -and $_.LastWriteTime -lt (Get-Date).AddDays(-1) } | Remove-Item -Force -ErrorAction SilentlyContinue
```

## Notes
- If you change the scene by hand in OBS at exactly the moment Auto Toggle wants that same scene, one switch can take up to about 2 seconds longer.
- OBS Studio: use v32.1.2 for now (newer versions have PTZ control problems).
- OCR needs Tesseract OCR; setup offers to install it if it is missing.
