# JWL Assistant v7.1.3i

Upgrade from any earlier version. Close JWL Assistant, download **JWL-Assistant-Setup-7.1.3i.exe** below and run it (your settings are kept).
This version includes everything since v7.1.1 (see RELEASE-NOTES-v7.1.1.md).

**Highlights:** the **REC** button can start and stop a recording and follows OBS; settings that were not being saved now are; **Meeting Mode** works with am/pm times; a new **Ready for the meeting?** check; OnlyT's "start the timer" reminder shows in the app.

## Please check after upgrading

- **Recording:** tick **Settings > OBS Control > OBS Recording Settings configured** and save. Earlier versions did not keep the tick.
- **Auto mute All** (Settings > Zoom Settings) and the XR ducking **Monitor Ch** (Settings > XR Family Mixer): set them again and save. Earlier versions did not save them correctly.
- **Zoom password:** if you used **Import Settings** before and joining the meeting fails, type the meeting password again.
- **Meeting Mode** now blocks music from the meeting start time for 95 minutes. Before the start, **Auto stop music before meeting** (Settings > Background Music) stops the music. With 24-hour meeting times this is a change: the music used to stop 5 minutes before the start and was not blocked afterwards.
- **Scene Auto Start** now runs before every meeting, not only the first one after the app is opened.

## New

- **Ready for the meeting?** Click **Ready?** next to the next-meeting time. It lists OBS, mixer, JW Library, year text, hand alert screen, OnlyT, Zoom and Auto Toggle. Green = ready, yellow = only timers are left to turn something on, red = something is missing or off. It only looks: nothing is switched or played.
- **OnlyT timer reminder:** when OnlyT asks "Should you have started the timer?", the countdown flashes **Start timer?** and the OnlyT button flashes. Turn on **Pop-up reminders** in OnlyT under Settings > Misc.

## Fixed

### Recording, camera and OBS
- **REC** can start a recording, and the button follows OBS when recording is started or stopped in OBS itself.
- **Stop Recording** and other confirmation boxes open on top of the app, and their buttons are no longer cut off.
- **Auto start Virtual Camera** before the meeting now works.
- **OBS login with a WebSocket password** now follows the obs-websocket 5 method.
- Reconnecting to OBS no longer switches to the camera scene.
- **<Cut** during a video no longer shows the camera for a moment, with or without a PTZ camera.

### Meetings, music and reminders
- **Meeting Mode** works with am/pm meeting times.
- A meeting time of 12:xx without am/pm is no longer read as 00:xx.
- Reminders set to show **after** the start (negative seconds) now show.

### Settings
- **Auto mute All before meeting start** and the XR ducking **Monitor Ch** are saved.
- **Import Settings** also takes the OnlyT, PiP, Web Presenter and scene Fade to Black settings, and no longer damages the Zoom meeting password.

### Zoom
- The **Zoom helper now works in the installed app**: Polls eye, mic and camera buttons, Hand Alert, status and attendance.
- **Toggle Zoom is locked while the Media scene is on**, to prevent the endless "picture in a picture" on the projector. Restoring Zoom is never locked.

### Web Presenter
- A mirrored video has the same sound and volume as on the setup page, and a video that would not start is played again.
- Auto Toggle no longer changes scenes while mirroring.
- The website's top bar no longer shows on wide mirror pages.

### Freezes and layout
- Fewer short freezes: starting OnlyT, the OnlyT parts menu, finding JW Library, connecting to OBS, and **Close All** with OBS hidden.
- **Close All** stops a running OnlyT timer first, so OnlyT can close.
- The status bar no longer cuts off the **Ready** link.

### Log
- Many errors that were ignored silently are now written to the log. A line such as `OBS: ignored error in ...` helps to find a problem; it does not by itself mean that something is broken.
- Fade to Black with a **Cut** transition no longer logs a false "not restored" message.

## New icon

- The icon now reads **Assistant** (it said "Assistand"). If Windows still shows the old picture on the taskbar, unpin the app and pin it again.

## Notes

- Checked on the development PC; not every fix has been tried live. **Not yet validated at the Kingdom Hall.**
- For a portable copy, keep the `ZoomHelper` folder next to the EXE.
- OBS Studio: use v32.1.2 for now (newer versions have PTZ control problems).
- OCR needs Tesseract OCR; setup offers to install it if it is missing.
