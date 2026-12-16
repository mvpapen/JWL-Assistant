# JWL Assistant v7.0.27

Upgrade from any earlier version. Download **JWL-Assistant-Setup-7.0.27.exe** below and run it (your settings are kept).
This version includes everything from v7.0.26 and earlier (see RELEASE-NOTES-v7.0.26.md: CPU Monitor, Zoom scan load, better recovery when Zoom hides its toolbar).

**Highlights:** a much more reliable **Zoom cold start** (the app no longer stays blind to Zoom), a **Web Presenter** that opens in front of Zoom and mirrors exactly what you set up, and a **one-click Toggle Zoom**.

## Improved

### 🎥 Zoom cold start (Start menu / Join Zoom)
When the app starts Zoom itself, it could stay unable to read the meeting window until the app was restarted by hand. Now:
- **Zoom is started directly by the app.** In today's live tests Zoom was read correctly from the first moment, and its meeting window was ready in 15-21 s.
- **No Zoom scan, Auto Polls or Join search touches Zoom until its meeting window has loaded.** The wait ends as soon as a meeting window has existed for 10 s (30 s at most; it was 90 s).
- **If the app still cannot read a Zoom window that is fully loaded**, it restarts itself **once**, about 10 s after the first unreadable read (it used to wait 45 s plus a separate check). Zoom stays open, OBS, OnlyT and JW Library are not touched, and the new run presses Start after 15 s. The restart only happens on a cold start (the app has never read Zoom and it is at most 5 minutes since Zoom was started).
- **The meeting link is no longer sent again** while the app is blind, because that only pulled Zoom's start window to the front.
- **More log lines** for every cold-start check (time, number of meeting windows, most elements in one) and for how Zoom was started, so a failure can be understood afterwards.

### 🌐 Web Presenter
- **The setup window opens in front of Zoom.** It is now always on top, like Zoom's meeting window, so on a small monitor it no longer opens hidden behind Zoom. If Zoom comes forward again, click the presenter window to bring it back.
- **Mirroring keeps the page as you set it up.** The projector now shows the setup view enlarged to the projector monitor (same page width). Before, the page was laid out much wider on the projector, with empty bars at the sides that had to be zoomed away by hand, and the setup window shrank to match. The -/+ buttons still zoom both together, starting from 100% = what you see in the setup window.

### 🖥️ Toggle Zoom button
- **Left-click** moves the Zoom window to the second monitor (or back when it is already there) at once. The menu (monitor, auto-start Auto Toggle after un-project, JWL Media Fix status) opens on **right-click**, in the new UI and the classic window.
- If **Auto Toggle** is running it is stopped automatically, without a question. This only happens when Zoom is really moved.
- For 8 s after a toggle no new background Zoom scan starts, so Zoom can answer the move at once (a restore took 5-6 s while Zoom was busy). The log gets one line per toggle with the time it took.

### ✋ Auto Hand Alert
- **Right-click the A dot** to choose the scan speed yourself: green A (FAST), red A (SLOW, one scan every 10 s), grey A (PAUSED) or back to the meeting schedule. Left-click still switches FAST on/off. The choice is not saved: it ends when Auto Hand Alert is switched off or the app is closed.
- **Weekday meetings** now have a second FAST range, minutes 60 to 94, besides minutes 15 to 26. The weekend is unchanged.

### 🔎 Zoom status and Polls
- **Zoom status scan:** when your own video tile is gone (Zoom puts the speaking participant's name on it), your mic and camera are read from your own row in the Participants list (about 0.5 s instead of 7 s). The row is found by its "(me)" mark, so it works as host, co-host or participant.
- A scan that finds neither tile nor row now waits longer before the next one, and the heavy desktop-wide search is limited, so Zoom is not kept busy. A scan that finds you is never delayed.
- The "controls cannot be read (toolbar hidden)" message and the Join Zoom resend now only apply when the window shows (almost) nothing.
- **Polls count:** outside a live meeting the readout keeps updating while the Polls panel is in use (one read every 5 minutes). When no data is read, the log says whether the Polls panel or the Zoom meeting window was not found.

### 🎛️ New UI
- The **Media** button is only as wide as its icon, and **PiP** (when enabled in Settings) is its own button to the right of it: orange = off, green = on.

### 📊 CPU Monitor
- Every reading of the Zoom scan load is also written to the log (busy share, level, each scan's share and the scans running at that moment), so load spikes can be analysed afterwards.

## Notes
- The automatic restart after a blind Zoom start was not needed in today's tests (five cold starts in a row were read correctly), so it has been checked by the log of an earlier live restart and by the code, not by a new live restart.
- OBS Studio: use v32.1.2 for now (newer versions have PTZ control problems).
- OCR needs Tesseract OCR; setup offers to install it if it is missing.
