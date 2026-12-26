import XCTest
@testable import SidechainCore

/// Stands in for the real player: tracks whether it is "playing" and counts commands.
private final class FakeMedia: MediaControlling {
    var playing = false
    var currentID = "com.example.player"
    var pauseCommands = 0
    var playCommands = 0
    /// When true, the bridge cannot read state (as if osascript timed out).
    var unavailable = false
    var pauseCheck = CommandCheck.confirmed
    var playCheck = CommandCheck.confirmed
    /// When true, completions are held until `flush()` to simulate a slow bridge.
    var deferCompletions = false
    private var pending: [() -> Void] = []

    func pauseIfPlaying(completion: @escaping (PauseOutcome) -> Void) {
        var result: PauseOutcome = unavailable ? .noAnswer : .notPlaying
        if !unavailable, playing {
            playing = pauseCheck == .unconfirmed
            pauseCommands += 1
            result = .paused(PausedPlayer(id: currentID, name: "Player"), pauseCheck)
        }
        deliver { completion(result) }
    }

    func playIfPaused(_ player: PausedPlayer, completion: @escaping (ResumeResult, CommandCheck?) -> Void) {
        var result: ResumeResult = unavailable ? .noAnswer : playing ? .alreadyPlaying : .otherPlayer
        if !unavailable, !playing, player.id == currentID {
            playing = playCheck != .unconfirmed
            playCommands += 1
            result = .resumed
        }
        let check = result == .resumed ? playCheck : nil
        deliver { completion(result, check) }
    }

    private func deliver(_ work: @escaping () -> Void) {
        if deferCompletions { pending.append(work) } else { work() }
    }

    func flush() {
        let work = pending
        pending = []
        work.forEach { $0() }
    }
}

/// A clock the test advances by hand.
private final class FakeScheduler: Scheduler {
    private(set) var now: TimeInterval = 0
    private var queue: [(due: TimeInterval, work: () -> Void)] = []

    func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        queue.append((now + delay, work))
    }

    func advance(_ seconds: TimeInterval) {
        let end = now + seconds
        while let index = queue.indices.filter({ queue[$0].due <= end }).min(by: { queue[$0].due < queue[$1].due }) {
            let item = queue.remove(at: index)
            now = item.due
            item.work()
        }
        now = end
    }
}

final class PauseCoordinatorTests: XCTestCase {
    private var media: FakeMedia!
    private var clock: FakeScheduler!
    private var outputReady = true

    private var sessions: [MicSession] = []

    private func makeCoordinator() -> PauseCoordinator {
        let c = PauseCoordinator(media: media, scheduler: clock, outputReady: { [unowned self] in self.outputReady })
        c.onSession = { [unowned self] in self.sessions.append($0) }
        return c
    }

    override func setUp() {
        media = FakeMedia()
        clock = FakeScheduler()
        outputReady = true
        sessions = []
    }

    func testPausesOnMicOnAndResumesAfterRelease() {
        media.playing = true
        let c = makeCoordinator()

        c.micStateChanged(active: true)
        XCTAssertFalse(media.playing)
        XCTAssertEqual(c.pausedPlayer?.id, "com.example.player")

        c.micStateChanged(active: false)
        clock.advance(0.9)
        XCTAssertFalse(media.playing, "must not resume before the release debounce")
        clock.advance(0.2)
        XCTAssertTrue(media.playing)
        XCTAssertNil(c.pausedPlayer)
        XCTAssertEqual(media.pauseCommands, 1)
        XCTAssertEqual(media.playCommands, 1)
    }

    func testNothingPlayingMeansNoPauseAndNoResume() {
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertFalse(media.playing, "must never start playback it did not pause")
        XCTAssertEqual(media.pauseCommands, 0)
        XCTAssertEqual(media.playCommands, 0)
    }

    func testMicFlapInsideDebounceDoesNotResumeOrPauseTwice() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(0.5)
        c.micStateChanged(active: true)
        clock.advance(10)
        XCTAssertFalse(media.playing, "mic is live again; the stale resume must not fire")
        XCTAssertEqual(media.pauseCommands, 1)
        XCTAssertEqual(media.playCommands, 0)

        c.micStateChanged(active: false)
        clock.advance(1.1)
        XCTAssertTrue(media.playing)
        XCTAssertEqual(media.playCommands, 1)
    }

    func testWaitsForOutputDeviceToRecover() {
        media.playing = true
        outputReady = false
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(2.0)
        XCTAssertFalse(media.playing, "headset still in call mode")
        outputReady = true
        clock.advance(0.3)
        XCTAssertTrue(media.playing)
    }

    func testResumesAnywayAfterOutputWaitCap() {
        media.playing = true
        outputReady = false
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(12.9)
        XCTAssertFalse(media.playing)
        clock.advance(0.5)
        XCTAssertTrue(media.playing, "1.0 s debounce + 12.0 s cap has passed")
    }

    func testWaitsOutAHeadsetHeldInCallModeForTenSeconds() {
        // Firefox keeps a Bluetooth headset in call mode for about 10 s after it stops
        // listening. The music must not come back before the headset does.
        media.playing = true
        outputReady = false
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(10.5)
        XCTAssertFalse(media.playing, "headset still in call mode")
        XCTAssertNotNil(c.pausedPlayer)
        outputReady = true
        clock.advance(0.3)
        XCTAssertTrue(media.playing)
        XCTAssertEqual(media.playCommands, 1)
    }

    func testDisabledDoesNothing() {
        media.playing = true
        let c = makeCoordinator()
        c.isEnabled = false
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertTrue(media.playing)
        XCTAssertEqual(media.pauseCommands, 0)
    }

    func testDisablingMidPauseForgetsThePause() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.isEnabled = false
        XCTAssertNil(c.pausedPlayer)
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertEqual(media.playCommands, 0)
    }

    func testAutoResumeOffLeavesMusicPaused() {
        media.playing = true
        let c = makeCoordinator()
        c.autoResume = false
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertFalse(media.playing)
        XCTAssertNil(c.pausedPlayer)
    }

    func testBridgeUnavailableDoesNothing() {
        media.playing = true
        media.unavailable = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertNil(c.pausedPlayer)
        XCTAssertEqual(media.pauseCommands + media.playCommands, 0)
    }

    func testDoesNotResumeADifferentPlayer() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        media.currentID = "com.example.other" // user switched to another player meanwhile
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertFalse(media.playing)
        XCTAssertEqual(media.playCommands, 0)
    }

    func testDoesNotDoubleStartIfUserResumedManually() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        media.playing = true // user pressed play during dictation
        c.micStateChanged(active: false)
        clock.advance(10)
        XCTAssertTrue(media.playing)
        XCTAssertEqual(media.playCommands, 0)
    }

    func testMicReleasedBeforeSlowPauseLands() {
        media.playing = true
        media.deferCompletions = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false) // released before the bridge answered
        media.flush()
        XCTAssertNotNil(c.pausedPlayer)
        media.deferCompletions = false
        clock.advance(1.1)
        XCTAssertTrue(media.playing, "the pause that landed late must still be undone")
    }

    func testMicReopensWhileResumeIsInFlight() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        media.deferCompletions = true
        clock.advance(1.1) // play command sent, answer not back yet
        XCTAssertTrue(media.playing)
        c.micStateChanged(active: true)
        media.deferCompletions = false
        media.flush()
        clock.advance(0.5)
        XCTAssertFalse(media.playing, "mic is live again, so the music must end up paused")
        XCTAssertNotNil(c.pausedPlayer)
    }

    // MARK: - Session records

    func testRecordsAPauseAndResume() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true, apps: ["a"])
        clock.advance(5)
        c.noteApps(["a", "b"])
        c.micStateChanged(active: false)
        XCTAssertTrue(sessions.isEmpty, "not over until the music is back")
        clock.advance(2)
        XCTAssertEqual(sessions.count, 1)
        let s = sessions[0]
        XCTAssertEqual(s.apps, ["a", "b"])
        XCTAssertEqual(s.micSeconds, 5)
        XCTAssertEqual(s.pause, .paused)
        XCTAssertEqual(s.player, "Player")
        XCTAssertEqual(s.resume, .resumed)
        XCTAssertEqual(s.resumeDelay, 1.0)
        XCTAssertFalse(s.hitWaitLimit)
        XCTAssertEqual(s.problems, [])
    }

    func testRecordsWhyNothingWasPaused() {
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        media.unavailable = true
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        c.isEnabled = false
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        XCTAssertEqual(sessions.map(\.pause), [.notPlaying, .noAnswer, .off])
        XCTAssertEqual(sessions.map(\.resume), [nil, nil, nil])
        XCTAssertEqual(sessions.map(\.problems.count), [0, 1, 0])
    }

    func testRecordsHittingTheWaitLimitAsAProblem() {
        media.playing = true
        outputReady = false
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(20)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertTrue(sessions[0].hitWaitLimit)
        XCTAssertEqual(sessions[0].resumeDelay, 13)
        XCTAssertEqual(sessions[0].problems, ["resumed while the headset was still in call mode"])
    }

    func testAFlapIsOneSession() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        clock.advance(1)
        c.micStateChanged(active: false)
        clock.advance(0.5)
        c.micStateChanged(active: true)
        clock.advance(1)
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].reopens, 1)
        XCTAssertEqual(sessions[0].micSeconds, 2.5)
        XCTAssertEqual(sessions[0].resumeDelay, 1.0)
    }

    func testRecordsResumesThatDidNotHappen() {
        media.playing = true
        var c = makeCoordinator()
        c.micStateChanged(active: true)
        media.playing = true
        c.micStateChanged(active: false)
        clock.advance(5)

        c = makeCoordinator()
        c.autoResume = false
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(5)

        media.playing = true
        c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        c.isEnabled = false
        clock.advance(5)
        XCTAssertEqual(sessions.map(\.resume), [.alreadyPlaying, .autoResumeOff, .turnedOff])
    }

    func testMicReopeningDuringAResumeStartsASecondSession() {
        media.playing = true
        let c = makeCoordinator()
        c.micStateChanged(active: true, apps: ["first"])
        c.micStateChanged(active: false)
        media.deferCompletions = true
        clock.advance(1.1)
        c.micStateChanged(active: true, apps: ["second"])
        media.deferCompletions = false
        media.flush()
        clock.advance(0.5)
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertEqual(sessions.map(\.apps), [["first"], ["second"]])
        XCTAssertEqual(sessions.map(\.resume), [.resumed, .resumed])
        XCTAssertEqual(sessions[1].pauseDelay, 0.3)
    }

    func testMicReleasedBeforeSlowPauseLandsIsStillOneSession() {
        media.playing = true
        media.deferCompletions = true
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        XCTAssertTrue(sessions.isEmpty)
        media.deferCompletions = false
        media.flush()
        clock.advance(5)
        XCTAssertEqual(sessions.map(\.resume), [.resumed])
    }

    func testRecordsAPlayerThatIgnoredThePause() {
        media.playing = true
        media.pauseCheck = .unconfirmed
        let c = makeCoordinator()
        media.deferCompletions = true
        c.micStateChanged(active: true)
        clock.advance(1.7)
        media.deferCompletions = false
        media.flush()
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertEqual(media.playCommands, 0, "it never stopped, so there is nothing to start")
        XCTAssertEqual(sessions.map(\.pauseCheck), [.unconfirmed])
        XCTAssertEqual(sessions.map(\.resume), [.alreadyPlaying])
        XCTAssertEqual(sessions[0].problems, ["the music did not stop (Player ignored two pause commands)"])
    }

    func testStillResumesAPlayerThatPausedLate() {
        media.playing = true
        media.pauseCheck = .unconfirmed
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        media.playing = false
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertTrue(media.playing)
        XCTAssertEqual(sessions.map(\.resumeCheck), [.confirmed])
    }

    func testRecordsAPlayerThatIgnoredThePlay() {
        media.playing = true
        media.playCheck = .unconfirmed
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertEqual(sessions.map(\.resumeCheck), [.unconfirmed])
        XCTAssertEqual(sessions[0].problems, ["the music did not start again (Player ignored two play commands)"])
    }

    func testASecondCommandThatWorkedIsNotAProblem() {
        media.playing = true
        media.pauseCheck = .confirmedOnRetry
        let c = makeCoordinator()
        c.micStateChanged(active: true)
        c.micStateChanged(active: false)
        clock.advance(5)
        XCTAssertEqual(sessions[0].problems, [])
        let entries = sessions.map { HistoryEntry.session($0) }
        XCTAssertTrue(HistoryReport(entries: entries).text().contains("Needed a second command: 1"))
    }
}
