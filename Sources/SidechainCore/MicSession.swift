import Foundation

/// What happened to the music when the mic opened.
public enum PauseResult: String, Codable {
    case paused
    /// There is a Now Playing app, but it was not playing.
    case notPlaying
    /// macOS reported no Now Playing app. Normal when nothing has been played, but it is
    /// also what every session would show if Apple closed the MediaRemote route.
    case noPlayer
    /// The helper process failed or timed out.
    case noAnswer
    /// Sidechain was switched off.
    case off
    /// The mic closed again before a pause was tried.
    case skipped
}

/// What happened to the music we paused after the mic closed.
public enum ResumeResult: String, Codable {
    case resumed
    /// Someone pressed play before we did.
    case alreadyPlaying
    /// Another app has become the Now Playing app.
    case otherPlayer
    /// macOS no longer reports a Now Playing app.
    case noPlayer
    /// The helper process failed or timed out.
    case noAnswer
    case autoResumeOff
    /// Sidechain was switched off while it held the pause.
    case turnedOff
}

/// Whether the player did what a pause or play command told it to, going by the state it
/// reports to macOS.
public enum CommandCheck: String, Codable {
    case confirmed
    /// It took a second command.
    case confirmedOnRetry
    /// Two commands were sent and the player still reports its old state.
    case unconfirmed
    /// The player quit, or another app became the Now Playing app, before it was clear.
    case playerGone
}

/// One stretch of mic use, from the mic opening until the music is back (or until the
/// mic closes, if nothing was paused). Holds app names and timings only: no audio, and
/// nothing about what was playing beyond the player's name.
public struct MicSession: Codable, Equatable {
    public var startedAt: Date
    /// Identities of the apps that used the mic.
    public var apps: [String]
    /// From the first open to the last release.
    public var micSeconds: TimeInterval = 0
    /// Times the mic reopened before the music was back.
    public var reopens = 0
    public var pause: PauseResult = .skipped
    public var player: String?
    /// Whether the player really stopped. Nil when nothing was paused.
    public var pauseCheck: CommandCheck?
    /// Mic open to the answer to our pause command.
    public var pauseDelay: TimeInterval?
    /// Nil when nothing was paused.
    public var resume: ResumeResult?
    /// Whether the player really started again. Nil when no play command was sent.
    public var resumeCheck: CommandCheck?
    /// Last mic release to the answer to our play command.
    public var resumeDelay: TimeInterval?
    /// The output device was still in call mode when we stopped waiting for it.
    public var hitWaitLimit = false

    public init(startedAt: Date, apps: [String]) {
        self.startedAt = startedAt
        self.apps = apps
    }

    /// A pause slower than this lets a noticeable stretch of distorted music through.
    static let slowPause: TimeInterval = 1.0

    /// What went wrong, in plain words. Empty when the session went as intended.
    public var problems: [String] {
        var found: [String] = []
        if pause == .noAnswer { found.append("could not tell whether music was playing (no answer from osascript)") }
        if pauseCheck == .unconfirmed { found.append("the music did not stop (\(player ?? "the player") ignored two pause commands)") }
        if pause == .paused, pauseCheck != .unconfirmed, let delay = pauseDelay, delay > Self.slowPause {
            found.append(String(format: "slow pause (%.1f s)", delay))
        }
        switch resumeCheck {
        case .unconfirmed: found.append("the music did not start again (\(player ?? "the player") ignored two play commands)")
        case .playerGone: found.append("could not tell whether the music started again (the player went away)")
        default: break
        }
        switch resume {
        case .noAnswer: found.append("music may not have resumed (no answer from osascript)")
        case .noPlayer: found.append("music not resumed (the player was gone)")
        case .resumed where hitWaitLimit: found.append("resumed while the headset was still in call mode")
        default: break
        }
        return found
    }
}
