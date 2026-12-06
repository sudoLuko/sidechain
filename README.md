<p align="center"><img src="docs/icon.png" width="128" alt="Sidechain icon"></p>

# Sidechain

**Pauses your music while your mic is on, and resumes it when you're done.**

Sidechain is a small menu-bar app for macOS. When any app starts using the microphone,
it pauses whatever is playing (Spotify, Apple Music, a browser tab, anything that shows
up in the system's Now Playing). When the mic is released, it resumes what it paused.

## Why

Bluetooth headphones can't play high-quality audio and run their microphone at the same
time. The moment an app opens the headset mic, the headphones drop into call mode and
your music turns thin and distorted. If you dictate to a coding agent or any
voice-input tool with music on, you hear this every time you talk.

Sidechain takes the music out of the way for exactly as long as the mic is open.

## Install

1. Download `Sidechain-x.y.z.zip` from the
   [latest release](https://github.com/sudoLuko/sidechain/releases/latest).
2. Unzip it and drag `Sidechain.app` to your Applications folder.
3. Open it. A microphone icon appears in the menu bar.

The app is signed and notarized. It asks for no permissions: no microphone access,
no Accessibility, no Automation.

## Using it

Click the menu-bar icon:

- **Status line** shows who is using the mic and what was paused.
- **Enabled** is the master switch.
- **Auto-resume when mic is free** can be turned off if you'd rather press play yourself.
- **Ignore mic use by** lists apps that have used the mic. Tick one (a video-call app,
  say) and its mic use no longer pauses anything.
- **Launch at Login** starts Sidechain when you log in.

Rules it follows:

- It only pauses if something is playing, and never starts playback that it didn't pause.
- It only resumes the same player it paused, and only if that player is still paused.
- With a Bluetooth headset it waits for the headphones to return to music mode before
  resuming, so the music doesn't come back in call quality.

## Limits

- **Tested on macOS 26.6 only.** It is built for macOS 14.2 and later, but older
  versions are unverified. Reports are welcome.
- **It relies on a private Apple framework** (MediaRemote) to pause and play, reached
  through `/usr/bin/osascript` because macOS 15.4 and later block ordinary apps from
  using it. Apple could close this route in a future macOS. If that happens Sidechain
  fails safe: nothing is paused and nothing is started.
- **It pauses; it doesn't lower the volume.** The name is borrowed from audio
  production, where a sidechain lets one signal control another.
- **Resuming takes a couple of seconds with Bluetooth headphones.** Most of that is the
  headset switching back to music mode, which Sidechain waits for.
- **You may hear a split second of call-mode audio** before the pause lands, about a
  quarter of a second after the mic opens.
- An app that holds the mic open between utterances keeps the music paused the whole
  time. Use the ignore list for those.

## Privacy

Sidechain never opens the microphone and never records anything. It asks CoreAudio
*which processes* are capturing audio, nothing more. It makes no network connections.
Its settings are stored locally in macOS preferences.

## Build from source

Requires Xcode 15.1 or later.

    git clone https://github.com/sudoLuko/sidechain.git
    cd sidechain
    scripts/make-app.sh              # builds build/Sidechain.app, ad-hoc signed
    cp -R build/Sidechain.app /Applications/
    open /Applications/Sidechain.app

Development commands:

    swift test                                 # the pause/resume rules
    swift build && .build/debug/SidechainCLI   # print who is capturing the mic; --act to pause/resume too
    swiftc -O Tools/micprobe.swift -o .build/micprobe
    .build/micprobe open macbook 4             # open an input device for 4 s, as a test trigger
    /usr/bin/log show --last 5m --predicate 'subsystem == "com.sudoluko.sidechain"'

`scripts/release.sh` produces the signed, notarized zip. It needs a Developer ID
certificate and stored notary credentials; see the comments at the top of the script.

## How it works

- `MicMonitor` reads CoreAudio process objects to see which processes are capturing
  input. It is woken by device-level "is running" events, and polls every 0.5 s while
  anything is capturing.
- `NowPlayingBridge` sends explicit pause and play commands (never a toggle) to the
  system's Now Playing app.
- `PauseCoordinator` holds the rules: pause only if something is playing; resume only
  what it paused, once the mic has stayed free for a second and the output device is
  back at a music sample rate.

## Credits

Sidechain started from [mic-pause](https://github.com/ruanmartinelli/mic-pause) by
Ruan Martinelli (MIT). The menu-bar layout and the idea of reading CoreAudio process
objects come from that project. Sidechain changes how mic use is detected and how
playback is controlled, and adds the per-app ignore list and the wait for the
headphones before resuming.

## License

MIT. See [LICENSE](LICENSE).
