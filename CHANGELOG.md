# Changelog

## 0.1.1 — 2026-12-26

- Waits up to 12 seconds (was 3) for Bluetooth headphones to return to music mode.
  Firefox can hold them in call mode for about 10 seconds after it stops listening, and
  the music used to come back distorted.
- No longer mistakes an app recording the Mac's own sound for mic use. Siri's listener
  does that when something plays on the built-in speakers, so music could be paused
  shortly after it started.
- Pauses sooner, so less call-quality sound is heard when the mic opens: the helper that
  sends the command is now started ahead of time.
- Checks that the player really paused or resumed, sends the command once more if it did
  not, and notes it in the history when that fails too.
- Keeps a local history of mic use, pauses, resumes and problems in
  `~/Library/Logs/Sidechain`. It never leaves your Mac and can be turned off; see
  *Privacy* in the README.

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
