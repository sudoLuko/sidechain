import Foundation

/// Runs work later on the main queue. Injected so tests can drive time by hand.
public protocol Scheduler {
    func after(_ delay: TimeInterval, _ work: @escaping () -> Void)
}

public struct MainQueueScheduler: Scheduler {
    public init() {}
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
        public var outputWaitCap: TimeInterval = 3.0
        /// Pause again this long after a resume that the mic overtook.
        public var repauseDelay: TimeInterval = 0.3

        public init() {}
    }

    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue, !isEnabled else { return }
            // Turned off: forget any pause we hold. The music stays as it is.
            generation += 1
            pausedPlayer = nil
            onChange?()
        }
    }

    public var autoResume = true

    /// Non-nil while a pause made by us is in effect.
    public private(set) var pausedPlayer: PausedPlayer?
    /// Called after any state change worth redrawing.
    public var onChange: (() -> Void)?

    private let media: MediaControlling
    private let scheduler: Scheduler
    private let outputReady: () -> Bool
    private let timing: Timing

    private var micActive = false
    private var pauseInFlight = false
    private var resumeInFlight = false
    /// Bumped on every mic transition; a pending resume only fires if it still matches.
    private var generation = 0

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

    public func micStateChanged(active: Bool) {
        micActive = active
        generation += 1
        if active {
            attemptPause()
        } else if pausedPlayer != nil {
            scheduleResume()
        }
        onChange?()
    }

    private func attemptPause() {
        // A pause already held (mic flapped) or already on its way needs nothing more.
        // If a resume is on its way, its completion pauses again.
        guard isEnabled, micActive, pausedPlayer == nil, !pauseInFlight, !resumeInFlight else { return }
        pauseInFlight = true
        media.pauseIfPlaying { [weak self] player in
            guard let self else { return }
            self.pauseInFlight = false
            // Disabled while the pause was on its way: do not track it.
            self.pausedPlayer = self.isEnabled ? player : nil
            self.onChange?()
            // The mic may already have been released while the pause was on its way.
            if self.pausedPlayer != nil, !self.micActive { self.scheduleResume() }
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
        if !outputReady(), waited < timing.outputWaitCap {
            scheduler.after(timing.outputPoll) { [weak self] in
                guard let self else { return }
                self.resumeWhenOutputReady(expected, waited: waited + self.timing.outputPoll)
            }
            return
        }

        pausedPlayer = nil
        onChange?()
        guard autoResume else { return }

        resumeInFlight = true
        media.playIfPaused(player) { [weak self] _ in
            guard let self else { return }
            self.resumeInFlight = false
            self.onChange?()
            // The mic reopened while the play command was on its way.
            if self.micActive {
                self.scheduler.after(self.timing.repauseDelay) { [weak self] in self?.attemptPause() }
            }
        }
    }
}
