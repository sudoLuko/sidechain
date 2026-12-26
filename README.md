<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Sidechain app icon">
</p>

<h1 align="center">Sidechain</h1>

<p align="center">
  <strong>Pauses your music while your mic is on. Resumes it when you're done.</strong><br>
  A tiny menu-bar app for macOS.<br>
  Built for dictating to coding agents.
</p>

<p align="center">
  <a href="https://github.com/sudoLuko/sidechain/releases/latest"><img src="https://img.shields.io/github/v/release/sudoLuko/sidechain?label=download&color=5b4df2" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14.2%2B-1a1452" alt="macOS 14.2 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-1a1452" alt="Universal binary">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-1a1452" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/sudoLuko/sidechain/releases/latest"><strong>Download the latest release</strong></a>
</p>

<p align="center">
  <img src="docs/timeline.svg" width="820" alt="Timeline: the music pauses when the mic opens and resumes after the mic closes and the headphones return to music mode">
</p>

## The problem

Bluetooth headphones can't play high-quality audio and run their microphone at the same
time. The moment an app opens the headset mic, the headphones drop into call mode and
your music turns thin and distorted. If you dictate to a coding agent, a voice-typing
tool or an assistant with music on, you hear this every time you talk.

Sidechain takes the music out of the way for exactly as long as the mic is open, then
brings it back.

## What it does

- **Pauses on mic use.** When any app starts capturing audio, Sidechain pauses whatever
  is playing, about a quarter of a second later.
- **Resumes when you're done.** When the mic is released, it resumes what it paused.
- **Waits for your headphones.** With a Bluetooth headset it holds the resume until the
  headphones are back in music mode, so playback doesn't return in call quality.
- **Isn't tied to one player.** It controls the system's Now Playing session, which
  covers music apps, podcast apps and browser tabs.
- **Stays out of the way otherwise.** It only resumes what it paused, and it never
  starts playback on its own. If nothing was playing, nothing happens.
- **Lets you exclude apps.** Tick an app in the ignore list (a video-call app, say) and
  its mic use no longer pauses anything.
- **Needs no permissions.** No microphone access, no Accessibility, no Automation.

## Install

1. Download `Sidechain-x.y.z.zip` from the
   [latest release](https://github.com/sudoLuko/sidechain/releases/latest).
2. Unzip it and drag **Sidechain.app** into your Applications folder.
3. Open it. The first time, macOS asks you to confirm opening an app downloaded from
   the internet. A microphone icon then appears in the menu bar.

The app is signed with a Developer ID and notarized by Apple. It is a universal build
for Apple Silicon and Intel Macs.

To update, download the newer zip and replace the app. Sidechain does not update itself.

## Using it

Click the microphone icon in the menu bar.

| Menu item | What it does |
| --- | --- |
| Status line | Shows which app is using the mic and what Sidechain paused. |
| **Enabled** | The master switch. Off means Sidechain does nothing. |
| **Auto-resume when mic is free** | Turn off to keep the music paused until you press play yourself. |
| **Ignore mic use by** | Lists apps that have used the mic. Tick one to keep music playing while it uses the mic. |
| **Launch at Login** | Starts Sidechain when you log in. |
| **About Sidechain** | Shows the version and opens this page. |

The menu-bar icon shows the state: an outlined mic when idle, a filled mic while an app
is using the microphone, and a pause symbol while Sidechain is holding your music.

Apps appear in the ignore list after they have used the mic once.

## Compatibility

Sidechain is a small utility at an early stage. So far it has been tested on one Mac
(Apple Silicon, macOS 26.6) with one Bluetooth headset, so expect rough edges on other
setups.

| | |
| --- | --- |
| **macOS** | Built for 14.2 and later. Tested on macOS 26.6 only; older versions are unverified. |
| **Macs** | Apple Silicon and Intel. Tested on Apple Silicon only. |
| **Voice input** | Any app that opens the microphone. Confirmed with voice input in Claude Code, the Claude desktop app and Codex. |
| **Players** | Anything that appears in the system's Now Playing. Tested with music playing in a browser. |
| **Headphones** | Any. The wait before resuming applies to Bluetooth headsets; with other outputs the resume comes sooner. |

If you try it on another macOS version, an Intel Mac or with another player, an
[issue](https://github.com/sudoLuko/sidechain/issues) saying how it went is welcome.

## FAQ

**Does it listen to my microphone?**
No. Sidechain never opens the microphone and never records anything. It asks macOS
*which processes* are capturing audio, and nothing more.

**Why does it pause instead of lowering the volume?**
While the headset mic is open, the headphones are in call mode whatever the volume is,
so quieter music would still sound distorted. Pausing avoids hearing it at all. The
name is borrowed from audio production, where a sidechain lets one signal control
another.

**Why does the music take a couple of seconds to come back?**
With Bluetooth headphones, most of that time is the headset switching from call mode
back to music mode, which takes about two seconds and is outside Sidechain's control.
Sidechain waits for it so the music doesn't return distorted. After dictating in Firefox
it can take about 11 seconds, because Firefox can hold the headphones in call mode for
about 10 seconds after it stops listening.

**I hear a split second of distorted audio before the pause. Is that a bug?**
No. The headphones switch to call mode within a tenth of a second of the mic opening,
and the pause lands a moment later, usually within a quarter of a second. The gap
between the two is audible.

**My music stays paused during a call or meeting.**
An app that holds the mic open keeps the music paused the whole time. Tick that app
under **Ignore mic use by**.

**Why isn't it on the Mac App Store?**
Controlling other apps' playback relies on a private Apple framework, which App Store
apps may not use. See *Limits* below.

**Does it work with wired headphones or speakers?**
Yes, it pauses and resumes in the same way. The distortion problem is specific to
Bluetooth headsets, so you may not need it there.

## Troubleshooting

- **Nothing pauses.** Check that **Enabled** is ticked and that the app using the mic
  isn't ticked in the ignore list. Open the menu while the mic is in use: the status
  line shows what Sidechain sees.
- **The music doesn't resume.** Sidechain only resumes the player it paused, and only
  if that player is still paused. If you switched to a different player meanwhile, it
  leaves things alone. Check that **Auto-resume when mic is free** is ticked.
- **It stopped working after a macOS update.** See *Limits* below, and please open an
  issue with your macOS version.

Sidechain writes a short log of what it saw and did. To read the last hour:

    /usr/bin/log show --last 1h --predicate 'subsystem == "com.sudoluko.sidechain"'

macOS may discard that log within a day, so Sidechain also keeps its own history in
`~/Library/Logs/Sidechain/history.jsonl`: one line per stretch of mic use, with the apps
that used the mic, whether music was paused and resumed, and how long each took. To
summarize it, run `SidechainCLI --report` from a source build.

## Limits

- **It relies on a private Apple framework** (MediaRemote) to pause and play, reached
  through `/usr/bin/osascript` because macOS 15.4 and later block ordinary apps from
  using it directly. Apple could close this route in a future macOS. If that happens,
  Sidechain fails safe: nothing is paused and nothing is started.
- **It follows the system's Now Playing.** It pauses the current Now Playing app. Audio
  from something that doesn't register there is not affected.
- **No automatic updates** yet.

## Privacy

Sidechain never opens the microphone, records no audio, and makes no network
connections. Its settings (the switches and the ignore list) are stored locally in
macOS preferences. There is no analytics or telemetry.

It keeps a history of when apps used the mic and what it did about it, on your Mac only
(see *Troubleshooting*). The history holds app names, times and durations, never audio or
what you were listening to, and takes up at most about 2 MB. To turn it off, run this
and reopen Sidechain:

    defaults write com.sudoluko.sidechain recordHistory -bool false

## Uninstall

1. Untick **Launch at Login** if you turned it on, then choose **Quit Sidechain**.
2. Delete **Sidechain.app** from Applications.
3. Optionally remove its settings and history:

       defaults delete com.sudoluko.sidechain
       rm -r ~/Library/Logs/Sidechain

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
    .build/debug/SidechainCLI --report 7       # summarize the app's last 7 days, problems included
    swiftc -O Tools/micprobe.swift -o .build/micprobe
    .build/micprobe open macbook 4             # open an input device for 4 s, as a test trigger
    scripts/live-test.sh "MacBook Pro Microphone"  # real pauses and resumes against a silent test player

`scripts/release.sh` produces the signed, notarized zip. It needs a Developer ID
certificate and stored notary credentials; see the comments at the top of the script.

## How it works

- **`MicMonitor`** reads CoreAudio process objects to see which processes are capturing
  input from a mic; recording the Mac's own sound output does not count. It is woken by
  device-level "is running" events and polls every half second while anything is
  capturing.
- **`NowPlayingBridge`** sends explicit pause and play commands, never a toggle, to the
  system's Now Playing app, checks that the player obeyed, and tries once more if not.
  It keeps one `osascript` process started and waiting, so that a pause goes out at once.
- **`PauseCoordinator`** holds the rules: pause only if something is playing; resume
  only what it paused, once the mic has stayed free for a second and the output device
  is back at a music sample rate. It contains no audio or UI code and is covered by
  unit tests.
- **`HistoryLog`** and **`HistoryReport`** keep and summarize the local history.

## Roadmap

- A shorter gap before the music resumes.
- Pausing only when it helps: when the mic and the sound share a Bluetooth headset, or the
  music is on the Mac's speakers.
- Adding apps to the ignore list before they have used the mic.
- A Homebrew install.
- Update checks.

## Contributing

Bug reports and compatibility reports are welcome in
[issues](https://github.com/sudoLuko/sidechain/issues). For code changes, run
`swift test` before opening a pull request.

## Credits

Sidechain started from [mic-pause](https://github.com/ruanmartinelli/mic-pause) by
Ruan Martinelli (MIT). The menu-bar layout and the idea of reading CoreAudio process
objects come from that project. Sidechain changes how mic use is detected and how
playback is controlled, and adds the per-app ignore list and the wait for the
headphones before resuming.

## License

MIT. See [LICENSE](LICENSE).
