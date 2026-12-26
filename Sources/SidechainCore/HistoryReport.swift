import Foundation

/// Turns the history into a short plain-text summary: how often Sidechain acted, how
/// long it took, and everything that went wrong.
public struct HistoryReport {
    public struct Problem: Equatable {
        public let time: Date
        public let text: String
    }

    public struct BuildSummary: Equatable {
        public let build: String
        public var sessions = 0
        public var pauses = 0
        public var problems = 0
    }

    public private(set) var sessions: [MicSession] = []
    public private(set) var problems: [Problem] = []
    /// One per build that ran, in the order they first appear.
    public private(set) var builds: [BuildSummary] = []
    private let unreadable: Int

    public init(entries: [HistoryEntry], unreadable: Int = 0, since: Date = .distantPast) {
        self.unreadable = unreadable
        var build = "unknown build"
        var running = false

        for entry in entries {
            // Older entries are still read, to know which build was running and whether
            // it had quit.
            let counts = entry.time >= since
            var found: [Problem] = []
            switch entry.event {
            case .start:
                if running {
                    found.append(Problem(time: entry.time, text: "started without a clean quit before it "
                        + "(crash, force quit or power loss)"))
                }
                running = true
            case .quit:
                running = false
                if entry.holdingPause == true {
                    found.append(Problem(time: entry.time, text: "quit while holding a pause, so the music stayed paused"))
                }
            case .session:
                running = true
                if let session = entry.session {
                    let apps = session.apps.joined(separator: ", ")
                    found = session.problems.map { Problem(time: session.startedAt, text: "\($0) [\(apps)]") }
                }
            }

            // An unclean end belongs to the build that was running before this start.
            if counts, !found.isEmpty {
                problems += found
                update(build) { $0.problems += found.count }
            }
            if entry.event == .start { build = entry.build ?? "unknown build" }
            guard counts else { continue }
            update(build) { _ in }
            if let session = entry.session {
                sessions.append(session)
                update(build) {
                    $0.sessions += 1
                    if session.pause == .paused { $0.pauses += 1 }
                }
            }
        }
    }

    private mutating func update(_ build: String, _ change: (inout BuildSummary) -> Void) {
        let index = builds.firstIndex { $0.build == build } ?? builds.endIndex
        if index == builds.endIndex { builds.append(BuildSummary(build: build)) }
        change(&builds[index])
    }

    public func text() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var lines: [String] = []
        let paused = sessions.filter { $0.pause == .paused }
        lines.append("Mic sessions: \(sessions.count)")
        lines += Self.counts(sessions.map(\.pause.rawValue))
        lines.append("After a pause: \(paused.count)")
        lines += Self.counts(paused.map { $0.resume?.rawValue ?? "unknown" })
        let retries = paused.flatMap { [$0.pauseCheck, $0.resumeCheck] }.filter { $0 == .confirmedOnRetry }.count
        lines.append("Needed a second command: \(retries)")
        lines.append("Pause delay:  " + Self.spread(paused.compactMap(\.pauseDelay)))
        lines.append("Resume delay: " + Self.spread(paused.filter { $0.resume == .resumed }.compactMap(\.resumeDelay)))
        lines.append("Last pause:   " + (paused.last.map { format.string(from: $0.startedAt) } ?? "none"))

        lines.append("")
        lines.append("Apps on the mic:")
        lines += Self.counts(sessions.flatMap(\.apps))

        lines.append("")
        lines.append("Builds:")
        lines += builds.map { "  \($0.build): \($0.sessions) sessions, \($0.pauses) pauses, \($0.problems) problems" }

        lines.append("")
        lines.append("Problems: \(problems.count)")
        lines += problems.map { "  \(format.string(from: $0.time))  \($0.text)" }
        if unreadable > 0 { lines.append("Lines that could not be read: \(unreadable)") }
        return lines.joined(separator: "\n")
    }

    private static func counts(_ values: [String]) -> [String] {
        Dictionary(grouping: values, by: { $0 }).mapValues(\.count)
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { "  \($0.value)  \($0.key)" }
    }

    private static func spread(_ values: [TimeInterval]) -> String {
        let sorted = values.sorted()
        guard let longest = sorted.last else { return "no data" }
        return String(format: "median %.2f s, longest %.2f s", sorted[(sorted.count - 1) / 2], longest)
    }
}
