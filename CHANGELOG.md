# Changelog

## 0.1.0 — 2026-12-06

First release. Sidechain is a small utility at an early stage. So far it has been
tested on one Mac (Apple Silicon, macOS 26.6) with one Bluetooth headset, so expect
rough edges on other setups.

- Pauses the system's Now Playing app when any app starts using the microphone, and
  resumes it when the mic is released.
- With Bluetooth headphones, waits for them to return to music mode before resuming.
- Only resumes what it paused; never starts playback on its own.
- Per-app ignore list, master on/off switch, optional auto-resume, Launch at Login.
- Universal build (Apple Silicon and Intel), signed and notarized.
