# Changelog

## 0.1.0 — 2026-12-06

First release.

- Pauses the system's Now Playing app when any app starts using the microphone, and
  resumes it when the mic is released.
- With Bluetooth headphones, waits for them to return to music mode before resuming.
- Only resumes what it paused; never starts playback on its own.
- Per-app ignore list, master on/off switch, optional auto-resume, Launch at Login.
- Universal build (Apple Silicon and Intel), signed and notarized.
