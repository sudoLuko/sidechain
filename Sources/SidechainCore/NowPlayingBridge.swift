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

/// The answer to a pause request.
public enum PauseOutcome: Equatable {
    case paused(PausedPlayer, CommandCheck = .confirmed)
    case notPlaying
    case noPlayer
    case noAnswer

    public var player: PausedPlayer? {
        if case .paused(let player, _) = self { return player }
        return nil
    }

    var check: CommandCheck? {
        if case .paused(_, let check) = self { return check }
        return nil
    }

    var result: PauseResult {
        switch self {
        case .paused: return .paused
        case .notPlaying: return .notPlaying
        case .noPlayer: return .noPlayer
        case .noAnswer: return .noAnswer
        }
    }
}

/// What the coordinator needs from a media controller. Completions arrive on the main queue.
public protocol MediaControlling: AnyObject {
    /// Pauses the system "now playing" app if it is playing. Completes with the player
    /// that was told to pause and whether it did, or with the reason nothing was sent.
    func pauseIfPlaying(completion: @escaping (PauseOutcome) -> Void)
    /// Starts `player` again, but only if it is still the current now-playing app and
    /// is paused. Completes with `.resumed` if a play command was sent, and whether the
    /// player obeyed it, else with the reason nothing was sent.
    func playIfPaused(_ player: PausedPlayer, completion: @escaping (ResumeResult, CommandCheck?) -> Void)
}

/// Controls the system-wide "now playing" session (browsers included) with explicit
/// pause and play commands, never a toggle.
///
/// The private MediaRemote framework ignores ordinary binaries since macOS 15.4, so the
/// calls are made from `/usr/bin/osascript`, an Apple-signed host that is still allowed.
/// Each call uses up one process, and the next one is started ahead of time, because the
/// headphones play call-quality sound until the pause lands. If Apple closes this route, the
/// calls fail closed: nothing is paused and nothing is ever started.
///
/// After a command the script watches the player's reported state. A player that has not
/// obeyed gets the command once more, and the reply says how it ended.
public final class NowPlayingBridge: MediaControlling {
    /// Longer than the script's own waits, so that it is never cut off between sending a
    /// command and reporting it.
    private static let timeout: TimeInterval = 4.0

    private static let script = """
    ObjC.import("Foundation");
    function run() {
      $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework/").load;
      const R = $.NSClassFromString("MRNowPlayingRequest");
      ObjC.bindFunction("MRMediaRemoteSendCommand", ["bool", ["unsigned int", "id"]]);
      // Everything above is done ahead of time. This waits for the request.
      const request = $.NSFileHandle.fileHandleWithStandardInput.availableData;
      if (request.length == 0) return "";
      const argv = JSON.parse(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(request, 4)));
      function now() {
        try {
          const client = R.localNowPlayingPlayerPath.client;
          const info = R.localNowPlayingItem.nowPlayingInfo;
          const rate = ObjC.unwrap(info.valueForKey("kMRMediaRemoteNowPlayingInfoPlaybackRate"));
          return { id: ObjC.unwrap(client.bundleIdentifier), name: ObjC.unwrap(client.displayName),
                   playing: Number(rate) > 0, isPlaying: Boolean(R.localIsPlaying) };
        } catch (e) { return null; }
      }
      function send(command) {
        $.MRMediaRemoteSendCommand(command, $());
      }
      // The command is delivered while the run loop turns; exiting at once would drop it.
      // Players report their state twice, as a playback rate and as "is playing", and
      // either can lag (Brave's rate by over half a second). The first to change counts,
      // unless the two disagreed from the start.
      function check(before, playing, seconds) {
        const end = Date.now() + seconds * 1000;
        while (Date.now() < end) {
          $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05));
          const n = now();
          if (!n || n.id !== before.id) return "playerGone";
          if (n.playing === playing) return "confirmed";
          if (before.playing === before.isPlaying && n.isPlaying === playing) return "confirmed";
        }
        return "unconfirmed";
      }
      function act(n, command, playing) {
        send(command);
        let result = check(n, playing, 0.6);
        if (result === "unconfirmed") {
          send(command);
          result = check(n, playing, 1.0);
          if (result === "confirmed") result = "confirmedOnRetry";
        }
        return JSON.stringify({ acted: true, id: n.id, name: n.name, check: result });
      }
      const n = now();
      if (argv[0] === "state") return JSON.stringify(n || {});
      if (argv[0] === "pause-if-playing") {
        if (n && n.playing) return act(n, 1, false);
        return JSON.stringify({ acted: false, why: n ? "notPlaying" : "noPlayer" });
      }
      if (argv[0] === "play-if-paused") {
        if (n && !n.playing && n.id === argv[1]) return act(n, 0, true);
        return JSON.stringify({ acted: false, why: !n ? "noPlayer" : n.id !== argv[1] ? "otherPlayer" : "alreadyPlaying" });
      }
      return JSON.stringify({ error: "bad command" });
    }
    """

    private let logger = Logger(subsystem: "com.sudoluko.sidechain", category: "Bridge")
    /// Serial, so a play and a pause can never overlap or reorder.
    private let work = DispatchQueue(label: "com.sudoluko.sidechain.bridge")
    /// Started and waiting for the next command. Only touched on `work`.
    private var spare: ScriptHelper?

    public init() {
        work.async { [self] in spare = ScriptHelper(script: Self.script) }
    }

    public func pauseIfPlaying(completion: @escaping (PauseOutcome) -> Void) {
        run(["pause-if-playing"]) { [logger] reply in
            guard let reply else {
                logger.error("pause-if-playing: no answer from osascript; doing nothing")
                completion(.noAnswer)
                return
            }
            guard reply["acted"] as? Bool == true, let id = reply["id"] as? String else {
                let nothingThere = reply["why"] as? String == "noPlayer"
                logger.notice("Nothing to pause (\(nothingThere ? "no player" : "not playing", privacy: .public))")
                completion(nothingThere ? .noPlayer : .notPlaying)
                return
            }
            let player = PausedPlayer(id: id, name: reply["name"] as? String ?? id)
            let check = Self.check(in: reply)
            logger.notice("Paused \(player.name, privacy: .public) (\(check.rawValue, privacy: .public))")
            completion(.paused(player, check))
        }
    }

    public func playIfPaused(_ player: PausedPlayer, completion: @escaping (ResumeResult, CommandCheck?) -> Void) {
        run(["play-if-paused", player.id]) { [logger] reply in
            if let reply, reply["acted"] as? Bool == true {
                let check = Self.check(in: reply)
                logger.notice("Resumed \(player.name, privacy: .public) (\(check.rawValue, privacy: .public))")
                completion(.resumed, check)
            } else {
                let result = (reply?["why"] as? String).flatMap(ResumeResult.init) ?? .noAnswer
                if reply == nil { logger.error("play-if-paused: no answer from osascript; doing nothing") }
                logger.notice("Did not resume \(player.name, privacy: .public) (\(result.rawValue, privacy: .public))")
                completion(result, nil)
            }
        }
    }

    private static func check(in reply: [String: Any]) -> CommandCheck {
        (reply["check"] as? String).flatMap(CommandCheck.init) ?? .unconfirmed
    }

    /// Reads the current now-playing state; nil if it could not be read.
    public func state(completion: @escaping ([String: Any]?) -> Void) {
        run(["state"], completion: completion)
    }

    private func run(_ arguments: [String], completion: @escaping ([String: Any]?) -> Void) {
        work.async { [self] in
            var answer = ScriptHelper.Answer.died
            if let spare { answer = spare.ask(arguments, timeout: Self.timeout) }
            // No spare, or it had quit while waiting: start one now.
            if case .died = answer, let fresh = ScriptHelper(script: Self.script) {
                answer = fresh.ask(arguments, timeout: Self.timeout)
            }
            var reply: [String: Any]?
            if case .reply(let data) = answer {
                reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
            DispatchQueue.main.async { completion(reply) }
            spare = ScriptHelper(script: Self.script)
        }
    }
}

/// One `osascript` process that has loaded its script and waits for a single request on
/// its standard input. Starting it is the slow part (0.15 to 0.7 s), so it is done ahead
/// of time. It looks nothing up until it is asked, so waiting does not make it stale. It
/// quits by itself when this process does, because its input then closes.
final class ScriptHelper {
    enum Answer {
        case reply(Data)
        case timedOut
        /// It ended without answering.
        case died
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init?(script: String) {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a helper that has quit must fail, not end this process.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }
    }

    /// Sends the one request and waits for the answer. Use each helper once.
    func ask(_ arguments: [String], timeout: TimeInterval) -> Answer {
        guard process.isRunning, let request = try? JSONSerialization.data(withJSONObject: arguments),
              (try? input.fileHandleForWriting.write(contentsOf: request)) != nil else { return .died }
        try? input.fileHandleForWriting.close()

        let deadline = DispatchTime.now() + timeout
        let killer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: deadline, execute: killer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        if process.terminationStatus == 0, !data.isEmpty { return .reply(data) }
        return DispatchTime.now() >= deadline ? .timedOut : .died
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
