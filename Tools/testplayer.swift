// A stand-in music app for testing Sidechain. It registers as the system's Now Playing
// app, plays silence, and prints every command it gets. It can also misbehave on purpose.
//   testplayer <secs> [--speakers] [--ignore-pause N] [--ignore-play N] [--delay S] [--quit-on-pause]
//     --ignore-pause N   do nothing for the first N pause commands of each playing stretch
//     --ignore-play N    do nothing for the first N play commands of each paused stretch
//     --delay S          obey every command S seconds late
//     --speakers         play on the Mac's built-in speakers whatever the default output is
//     --late-rate S      report the new playback rate S seconds after the new state
//     --user-pause S     pause by itself after S seconds, as if the user had
//     --quit-on-pause    exit 0.5 s after pausing
// macOS only lists bundled apps as Now Playing: scripts/live-test.sh wraps it in one.
import AppKit
import AVFoundation
import MediaPlayer

setvbuf(stdout, nil, _IONBF, 0)
let args = CommandLine.arguments
func option(_ name: String) -> Double {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return 0 }
    return Double(args[i + 1]) ?? 0
}
let seconds = args.count > 1 ? Double(args[1]) ?? 10 : 10
let ignorePause = Int(option("--ignore-pause"))
let ignorePlay = Int(option("--ignore-play"))
let delay = option("--delay")
let lateRate = option("--late-rate")
let userPause = option("--user-pause")
let quitOnPause = args.contains("--quit-on-pause")

func log(_ text: String) { print(String(format: "%.3f %@", Date().timeIntervalSince1970, text)) }

let engine = AVAudioEngine()
let silence = AVAudioSourceNode { isSilence, _, _, buffers in
    for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
        memset(buffer.mData, 0, Int(buffer.mDataByteSize))
    }
    isSilence.pointee = true
    return noErr
}
if args.contains("--speakers") {
    var list = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &list, 0, nil, &size)
    var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &list, 0, nil, &size, &devices)
    for device in devices {
        var transport = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var type: UInt32 = 0
        size = 4
        AudioObjectGetPropertyData(device, &transport, 0, nil, &size, &type)
        var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size)
        guard type == kAudioDeviceTransportTypeBuiltIn, size > 0, let unit = engine.outputNode.audioUnit else { continue }
        var id = device
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4)
        log("speakers: device \(device)")
    }
}
engine.attach(silence)
engine.connect(silence, to: engine.mainMixerNode, format: nil)

var playing = false
var ignored = 0

func setPlaying(_ on: Bool) {
    if on { try? engine.start() } else { engine.pause() }
    playing = on
    ignored = 0
    let center = MPNowPlayingInfoCenter.default()
    DispatchQueue.main.asyncAfter(deadline: .now() + (center.nowPlayingInfo == nil ? 0 : lateRate)) {
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Sidechain test",
            MPMediaItemPropertyPlaybackDuration: 3600.0,
            MPNowPlayingInfoPropertyPlaybackRate: on ? 1.0 : 0.0,
        ]
    }
    center.playbackState = on ? .playing : .paused
    log(on ? "PLAYING" : "PAUSED")
}

func handle(_ wantsPlay: Bool) -> MPRemoteCommandHandlerStatus {
    let name = wantsPlay ? "play" : "pause"
    if playing != wantsPlay, ignored < (wantsPlay ? ignorePlay : ignorePause) {
        ignored += 1
        log("got \(name), ignored")
        return .success
    }
    log("got \(name)")
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        guard playing != wantsPlay else { return }
        setPlaying(wantsPlay)
        if !wantsPlay, quitOnPause {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { log("QUIT"); exit(0) }
        }
    }
    return .success
}

let commands = MPRemoteCommandCenter.shared()
commands.playCommand.addTarget { _ in handle(true) }
commands.pauseCommand.addTarget { _ in handle(false) }
commands.togglePlayPauseCommand.addTarget { _ in log("got TOGGLE"); return .success }

NSApplication.shared.setActivationPolicy(.accessory)
DispatchQueue.main.async { setPlaying(true) }
if userPause > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + userPause) { setPlaying(false) } }
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { log("END playing=\(playing)"); exit(0) }
NSApplication.shared.run()
