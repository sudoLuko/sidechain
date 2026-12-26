import Foundation

/// Runs work later on the main queue. Injected so tests can drive time by hand.
public protocol Scheduler {
    /// Seconds on a clock that only moves forward.
    var now: TimeInterval { get }
    func after(_ delay: TimeInterval, _ work: @escaping () -> Void)
}

public struct MainQueueScheduler: Scheduler {
    public init() {}
    public var now: TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
    public func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Decides when to pause and when to resume. Holds no audio or UI code, so the rules
/// can be tested on their own. Call everything on the main queue.
///
/// Rules:
/// - Mic goes live and something is playing: pause it and remember which player.
/// - Mic released: wait out brief release/re-acquire flaps, then wait until the output
///   device is back in its music mode, then resume that player, only if we paused it.
/// - Nothing playing when the mic opens: do nothing, and never start playback.
public final class PauseCoordinator {
    public struct Timing {
        /// How long the mic must stay free before a resume is considered.
        public var releaseDebounce: TimeInterval = 1.0
        /// How often to check whether the output device has recovered.
        public var outputPoll: TimeInterval = 0.25
        /// Give up waiting for the output device after this long and resume anyway.
        /// Most apps free a Bluetooth headset about 2 s after they stop listening, but
        /// Firefox keeps it in call mode for about 10 s, so the cap has to outlast that.
        public var outputWaitCap: TimeInterval = 12.0
        /// Pause again this long after a resume that the mic overtook.
        public var repauseDelay: TimeInterval = 0.3

        public init() {}
    }

    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue, !isEnabled else { return }
            // Turned off: forget any pause we hold. The music stays as it is.
            generation += 1
            if pausedPlayer != nil {
                pausedPlayer = nil
                session?.record.resume = .turnedOff
                if !micActive { finishSession() }
            }
            onChange?()
        }
    }

    public var autoResume = true

    /// Non-nil while a pause made by us is in effect.
    public private(set) var pausedPlayer: PausedPlayer?
    /// Called after any state change worth redrawing.
    public var onChange: (() -> Void)?
    /// Called once per stretch of mic use, when it is over, with what was done about it.
    public var onSession: ((MicSession) -> Void)?

    private let media: MediaControlling
    private let scheduler: Scheduler
    private let outputReady: () -> Bool
    private let timing: Timing

    private var micActive = false
    private var pauseInFlight = false
    private var resumeInFlight = false
    /// Bumped on every mic transition; a pending resume only fires if it still matches.
    private var generation = 0

    /// Bookkeeping for `onSession`. It never influences the rules.
    private struct OpenSession {
        var record: MicSession
        let openedAt: TimeInterval
        var releasedAt: TimeInterval?
    }
    private var session: OpenSession?
    /// The mic reopened while a resume was on its way: starts once that resume is done.
    private var nextSession: OpenSession?

    public init(
        media: MediaControlling,
        scheduler: Scheduler = MainQueueScheduler(),
        timing: Timing = Timing(),
        outputReady: @escaping () -> Bool = AudioOutput.isHighQuality
    ) {
        self.media = media
        self.scheduler = scheduler
        self.timing = timing
        self.outputReady = outputReady
    }

    /// `apps` names the apps on the mic; it is only used for the session record.
    public func micStateChanged(active: Bool, apps: [String] = []) {
        micActive = active
        generation += 1
        trackMic(active: active, apps: apps)
        if active {
            attemptPause()
        } else if pausedPlayer != nil {
            scheduleResume()
        } else if !pauseInFlight, !resumeInFlight {
            finishSession()
        }
        onChange?()
    }

    /// Adds apps that joined a mic already in use to the session record.
    public func noteApps(_ apps: [String]) {
        guard micActive else { return }
        if nextSession != nil { nextSession?.record.add(apps) } else { session?.record.add(apps) }
    }

    private func attemptPause() {
        // A pause already held (mic flapped) or already on its way needs nothing more.
        // If a resume is on its way, its completion pauses again.
        guard micActive, pausedPlayer == nil, !pauseInFlight, !resumeInFlight else { return }
        guard isEnabled else {
            session?.record.pause = .off
            return
        }
        pauseInFlight = true
        media.pauseIfPlaying { [weak self] outcome in
            guard let self else { return }
            self.pauseInFlight = false
            // Disabled while the pause was on its way: do not track it.
            self.pausedPlayer = self.isEnabled ? outcome.player : nil
            self.trackPause(outcome)
            self.onChange?()
            // The mic may already have been released while the pause was on its way.
            if !self.micActive {
                if self.pausedPlayer != nil { self.scheduleResume() } else { self.finishSession() }
            }
        }
    }

    private func scheduleResume() {
        let expected = generation
        scheduler.after(timing.releaseDebounce) { [weak self] in
            self?.resumeWhenOutputReady(expected, waited: 0)
        }
    }

    private func resumeWhenOutputReady(_ expected: Int, waited: TimeInterval) {
        guard expected == generation, let player = pausedPlayer else { return }
        let ready = outputReady()
        if !ready, waited < timing.outputWaitCap {
            scheduler.after(timing.outputPoll) { [weak self] in
                guard let self else { return }
                self.resumeWhenOutputReady(expected, waited: waited + self.timing.outputPoll)
            }
            return
        }

        pausedPlayer = nil
        session?.record.hitWaitLimit = !ready
        onChange?()
        guard autoResume else {
            session?.record.resume = .autoResumeOff
            finishSession()
            return
        }

        resumeInFlight = true
        media.playIfPaused(player) { [weak self] result, check in
            guard let self else { return }
            self.resumeInFlight = false
            self.trackResume(result, check)
            self.onChange?()
            // The mic reopened while the play command was on its way.
            if self.micActive {
                self.scheduler.after(self.timing.repauseDelay) { [weak self] in self?.attemptPause() }
            }
        }
    }

    // MARK: - Session record

    private func trackMic(active: Bool, apps: [String]) {
        let now = scheduler.now
        // While a resume is on its way the current session is as good as over, so new
        // mic use belongs to the next one.
        var target = resumeInFlight ? nextSession : session
        if active {
            if target == nil {
                target = OpenSession(record: MicSession(startedAt: Date(), apps: []), openedAt: now)
            } else {
                target?.record.reopens += 1
            }
            target?.releasedAt = nil
            target?.record.add(apps)
        } else {
            target?.releasedAt = now
        }
        if resumeInFlight { nextSession = target } else { session = target }
    }

    private func trackPause(_ outcome: PauseOutcome) {
        guard let current = session else { return }
        session?.record.pause = outcome.result
        session?.record.pauseCheck = outcome.check
        session?.record.player = outcome.player?.name
        session?.record.pauseDelay = Self.rounded(scheduler.now - current.openedAt)
        if outcome.player != nil, !isEnabled { session?.record.resume = .turnedOff }
    }

    private func trackResume(_ result: ResumeResult, _ check: CommandCheck?) {
        if let released = session?.releasedAt {
            session?.record.resumeDelay = Self.rounded(scheduler.now - released)
        }
        session?.record.resume = result
        session?.record.resumeCheck = check
        finishSession()
        session = nextSession
        nextSession = nil
        if !micActive { finishSession() }
    }

    private func finishSession() {
        guard var done = session else { return }
        session = nil
        done.record.micSeconds = Self.rounded((done.releasedAt ?? scheduler.now) - done.openedAt)
        onSession?(done.record)
    }

    private static func rounded(_ seconds: TimeInterval) -> TimeInterval {
        (seconds * 100).rounded() / 100
    }
}

private extension MicSession {
    mutating func add(_ more: [String]) {
        for app in more where !apps.contains(app) { apps.append(app) }
    }
}
