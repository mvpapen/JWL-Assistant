# JWL Assistant v7.0.26

Upgrade from any earlier version. Download **JWL-Assistant-Setup-7.0.26.exe** below and run it (your settings are kept).
This version includes everything from v7.0.25 and earlier (see RELEASE-NOTES-v7.0.25.md: OBS no longer freezes the window when it closes, OCR runs only when the picture changes, the temp-file leak fix).

**Highlights:** a new optional **CPU Monitor** and live **Zoom scan load** readout in the status bar, and a better recovery when Zoom hides its toolbar.

## New

### 📊 CPU Monitor (Settings > User interface - Mouse - CPU Monitor)
A new **CPU Monitor** box, **off by default**. Tick *Enable CPU Monitor* and pick how often it reads: every **5, 10, 30 or 60 seconds** (10 is a good everyday choice, 5 shows short spikes, 60 keeps the log small). Changes take effect when you press OK.

- **Status bar:** shows `CPU: app N% | all N%` next to the version. *app* is this program; *all* is the total of the programs listed below. Hover over it for the per-program values and the app's memory.
- **Log:** one line per interval, for example
  `CPU Monitor (share of the whole CPU, 32 logical cores): JWL Assistant 1.1%, Tesseract OCR 0.0%, JW Library 0.0%, Zoom 0.9%, OBS 0.7%, OnlyT 0.2% | app memory 1217 MB`
- **Programs measured:** this app (including the OCR screen capture), Tesseract OCR, JW Library, Zoom, OBS and OnlyT.
- **All figures are a share of the whole CPU** (all logical cores), so they add up and can be compared with Task Manager's total.
- It only reads each program's CPU time (one quick check per interval). It does not talk to Zoom, OBS or any other program.
- Tesseract is included even though each OCR pass lasts only a fraction of a second: every finished pass adds its CPU time to the next reading.
- While the start-up progress line is showing, the readout is hidden.

### 🟢🟡🔴 Zoom scan load (same box)
A separate tick: *Show the Zoom scan load in the status bar*. It shows how busy the app keeps Zoom: `Zoom scans N%` is the share of time in which at least one of the app's background scans (status, Hand Alert, Waiting Room, Attendance) was asking Zoom something.

- **Green** up to 45%, **yellow** up to 65%, **red** above 65%.
- Hover for the split per scan type.
- It uses the interval chosen above and needs no extra access to Zoom. It is meant for live meetings, to show early when Zoom is being asked too much.

Both ticks use one shared timer and are off until you switch them on.

## Improved

### 🎥 Zoom hides its toolbar
When Zoom's meeting window is open but none of its controls can be read (Zoom hides its toolbar when the mouse is away; seen after restarting the app in a running meeting):
- After 20 seconds the log now says so and names the fix: move the mouse over Zoom, or turn on **Zoom > Settings > Accessibility > Always show meeting controls**.
- **Join Zoom** now sends the meeting link again after 15 seconds of this, instead of only refreshing the status.
- This applies to a meeting the app has not read yet (for example after an app restart). If the toolbar hides later in a meeting the app was already reading, only the log message appears and the status is kept.

## Notes
- The CPU Monitor and the Zoom scan load are for checking and tuning; leave them off for normal use if you prefer a cleaner status bar.
- The Zoom link resend was checked with automatic tests only; it has not yet been seen in a live meeting.
- OBS Studio: use v32.1.2 for now (newer versions have PTZ control problems).
- OCR needs Tesseract OCR; setup offers to install it if it is missing.
