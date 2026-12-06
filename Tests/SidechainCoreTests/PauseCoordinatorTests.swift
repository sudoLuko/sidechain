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
    /// When true, completions are held until `flush()` to simulate a slow bridge.
    var deferCompletions = false
    private var pending: [() -> Void] = []

    func pauseIfPlaying(completion: @escaping (PausedPlayer?) -> Void) {
        var result: PausedPlayer?
        if !unavailable, playing {
            playing = false
            pauseCommands += 1
            result = PausedPlayer(id: currentID, name: "Player")
        }
        deliver { completion(result) }
    }

    func playIfPaused(_ player: PausedPlayer, completion: @escaping (Bool) -> Void) {
        var acted = false
        if !unavailable, !playing, player.id == currentID {
            playing = true
            playCommands += 1
            acted = true
        }
        deliver { completion(acted) }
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
    private var now: TimeInterval = 0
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

    private func makeCoordinator() -> PauseCoordinator {
        PauseCoordinator(media: media, scheduler: clock, outputReady: { [unowned self] in self.outputReady })
    }

    override func setUp() {
        media = FakeMedia()
        clock = FakeScheduler()
        outputReady = true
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
        clock.advance(3.9)
        XCTAssertFalse(media.playing)
        clock.advance(0.5)
        XCTAssertTrue(media.playing, "1.0 s debounce + 3.0 s cap has passed")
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
}
