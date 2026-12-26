import XCTest
@testable import SidechainCore

final class HistoryTests: XCTestCase {
    private var directory: URL!
    private var url: URL { directory.appendingPathComponent("logs/history.jsonl") }

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86_400) }

    private func session(on n: Double, _ change: (inout MicSession) -> Void = { _ in }) -> HistoryEntry {
        var s = MicSession(startedAt: day(n), apps: ["app"])
        s.pause = .paused
        s.pauseDelay = 0.25
        s.resume = .resumed
        s.resumeDelay = 2.6
        change(&s)
        return .session(s, at: day(n))
    }

    func testEntriesSurviveARoundTripAndABrokenLine() throws {
        let entries = [HistoryEntry.start(build: "1", macOS: "26", at: day(1)), session(on: 2),
                       .quit(holdingPause: false, at: day(3))]
        let log = HistoryLog(url: url)
        entries.prefix(2).forEach(log.append)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"half a li\n".utf8))
        try handle.close()
        log.append(entries[2])

        let loaded = HistoryLog(url: url).load()
        XCTAssertEqual(loaded.entries, entries)
        XCTAssertEqual(loaded.unreadable, 1)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testRotationKeepsTheNewestEntriesAndBoundsTheSize() throws {
        let log = HistoryLog(url: url, maxBytes: 2_000)
        for n in 1...100 { log.append(session(on: Double(n))) }
        let days = log.load().entries.map(\.time)
        XCTAssertEqual(days.last, day(100))
        XCTAssertEqual(days, days.sorted())
        XCTAssertGreaterThan(days.count, 5)
        let files = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(),
                                                                includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        for file in files { XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 2_000) }
    }

    func testReportFindsProblemsAndSplitsThemByBuild() {
        let report = HistoryReport(entries: [
            .start(build: "old", macOS: "26", at: day(1)),
            session(on: 2),
            session(on: 3) { $0.hitWaitLimit = true },
            .start(build: "new", macOS: "26", at: day(4)), // "old" never quit
            session(on: 5),
            .quit(holdingPause: false, at: day(6)),
            .start(build: "new", macOS: "26", at: day(7)),
        ])
        XCTAssertEqual(report.problems.map(\.time), [day(3), day(4)])
        XCTAssertEqual(report.builds.map(\.build), ["old", "new"])
        XCTAssertEqual(report.builds.map(\.sessions), [2, 1])
        XCTAssertEqual(report.builds.map(\.problems), [2, 0])
    }

    func testReportWindowLeavesOutOlderEntriesButKnowsTheBuild() {
        let report = HistoryReport(entries: [
            .start(build: "b", macOS: "26", at: day(1)),
            session(on: 2) { $0.resume = .noAnswer },
            session(on: 5),
        ], since: day(4))
        XCTAssertEqual(report.sessions.count, 1)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.builds.map(\.build), ["b"])
        XCTAssertTrue(report.text().contains("Problems: 0"))
    }
}
