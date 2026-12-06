import CoreAudio
import Foundation
import os.log

/// The player we paused, so that only that player is resumed.
public struct PausedPlayer: Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// What the coordinator needs from a media controller. Completions arrive on the main queue.
public protocol MediaControlling: AnyObject {
    /// Pauses the system "now playing" app if it is playing. Completes with the player
    /// that was paused, or nil if nothing was playing or the state could not be read.
    func pauseIfPlaying(completion: @escaping (PausedPlayer?) -> Void)
    /// Starts `player` again, but only if it is still the current now-playing app and
    /// is paused. Completes with whether a play command was sent.
    func playIfPaused(_ player: PausedPlayer, completion: @escaping (Bool) -> Void)
}

/// Controls the system-wide "now playing" session (browsers included) with explicit
/// pause and play commands, never a toggle.
///
/// The private MediaRemote framework ignores ordinary binaries since macOS 15.4, so the
/// calls are made from `/usr/bin/osascript`, an Apple-signed host that is still allowed.
/// Each call is one short-lived process (about 0.2 s). If Apple closes this route, the
/// calls fail closed: nothing is paused and nothing is ever started.
public final class NowPlayingBridge: MediaControlling {
    private static let timeout: TimeInterval = 2.0

    private static let script = """
    ObjC.import("Foundation");
    function run(argv) {
      $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework/").load;
      const R = $.NSClassFromString("MRNowPlayingRequest");
      function now() {
        try {
          const client = R.localNowPlayingPlayerPath.client;
          const info = R.localNowPlayingItem.nowPlayingInfo;
          const rate = ObjC.unwrap(info.valueForKey("kMRMediaRemoteNowPlayingInfoPlaybackRate"));
          return { id: ObjC.unwrap(client.bundleIdentifier), name: ObjC.unwrap(client.displayName), playing: Number(rate) > 0 };
        } catch (e) { return null; }
      }
      function send(command) {
        ObjC.bindFunction("MRMediaRemoteSendCommand", ["bool", ["unsigned int", "id"]]);
        $.MRMediaRemoteSendCommand(command, $());
        // The command is delivered asynchronously; exiting at once would drop it.
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.15));
      }
      const n = now();
      if (argv[0] === "state") return JSON.stringify(n || {});
      if (argv[0] === "pause-if-playing") {
        if (n && n.playing) { send(1); return JSON.stringify({ acted: true, id: n.id, name: n.name }); }
        return JSON.stringify({ acted: false });
      }
      if (argv[0] === "play-if-paused") {
        if (n && !n.playing && n.id === argv[1]) { send(0); return JSON.stringify({ acted: true, id: n.id, name: n.name }); }
        return JSON.stringify({ acted: false });
      }
      return JSON.stringify({ error: "bad command" });
    }
    """

    private let logger = Logger(subsystem: "com.sudoluko.sidechain", category: "Bridge")
    /// Serial, so a play and a pause can never overlap or reorder.
    private let work = DispatchQueue(label: "com.sudoluko.sidechain.bridge")

    public init() {}

    public func pauseIfPlaying(completion: @escaping (PausedPlayer?) -> Void) {
        run(["pause-if-playing"]) { [logger] reply in
            guard let reply, reply["acted"] as? Bool == true, let id = reply["id"] as? String else {
                if reply == nil { logger.error("pause-if-playing: no answer from osascript; doing nothing") }
                completion(nil)
                return
            }
            let player = PausedPlayer(id: id, name: reply["name"] as? String ?? id)
            logger.notice("Paused \(player.name, privacy: .public)")
            completion(player)
        }
    }

    public func playIfPaused(_ player: PausedPlayer, completion: @escaping (Bool) -> Void) {
        run(["play-if-paused", player.id]) { [logger] reply in
            let acted = reply?["acted"] as? Bool == true
            if reply == nil { logger.error("play-if-paused: no answer from osascript; doing nothing") }
            logger.notice("\(acted ? "Resumed" : "Did not resume", privacy: .public) \(player.name, privacy: .public)")
            completion(acted)
        }
    }

    /// Reads the current now-playing state; nil if it could not be read.
    public func state(completion: @escaping ([String: Any]?) -> Void) {
        run(["state"], completion: completion)
    }

    private func run(_ arguments: [String], completion: @escaping ([String: Any]?) -> Void) {
        work.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-e", Self.script] + arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice

            var reply: [String: Any]?
            do {
                try process.run()
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout, execute: killer)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                killer.cancel()
                if process.terminationStatus == 0 {
                    reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
            } catch {
                reply = nil
            }
            DispatchQueue.main.async { completion(reply) }
        }
    }
}

public enum AudioOutput {
    /// False while the default output device is in a low-rate mode, which is how a
    /// Bluetooth headset looks while it is in its call profile (16 or 24 kHz, against
    /// 44.1 or 48 kHz for music). True when the rate cannot be read.
    public static func isHighQuality() -> Bool {
        var deviceAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &deviceAddr, 0, nil, &size, &device) == noErr,
            device != kAudioObjectUnknown else { return true }

        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &rateAddr, 0, nil, &size, &rate) == noErr, rate > 0 else {
            return true
        }
        return rate >= 44_100
    }
}
