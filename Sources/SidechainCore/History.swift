import Foundation
import os.log

/// One line of the history file.
public struct HistoryEntry: Codable, Equatable {
    public enum Event: String, Codable { case start, quit, session }

    public var time: Date
    public var event: Event
    /// Which build wrote this, on `start` lines.
    public var build: String?
    public var macOS: String?
    /// On `quit` lines: music was still paused by us.
    public var holdingPause: Bool?
    public var session: MicSession?

    public static func start(build: String, macOS: String, at time: Date = Date()) -> HistoryEntry {
        HistoryEntry(time: time, event: .start, build: build, macOS: macOS)
    }

    public static func quit(holdingPause: Bool, at time: Date = Date()) -> HistoryEntry {
        HistoryEntry(time: time, event: .quit, holdingPause: holdingPause)
    }

    public static func session(_ session: MicSession, at time: Date = Date()) -> HistoryEntry {
        HistoryEntry(time: time, event: .session, session: session)
    }
}

/// An append-only file with one JSON object per line. macOS keeps the system log for as
/// little as a day, which is too short to see how the app behaves over time.
///
/// At `maxBytes` the file becomes `history.1.jsonl`, replacing the previous one, so the
/// history never takes more than about twice that.
public final class HistoryLog {
    public static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Sidechain/history.jsonl")

    private let url: URL
    private let maxBytes: Int
    private let logger = Logger(subsystem: "com.sudoluko.sidechain", category: "History")

    private var olderURL: URL {
        url.deletingPathExtension().appendingPathExtension("1.jsonl")
    }

    public init(url: URL = HistoryLog.defaultURL, maxBytes: Int = 1_000_000) {
        self.url = url
        self.maxBytes = maxBytes
    }

    /// Never throws: failing to keep history must not get in the way of the music.
    public func append(_ entry: HistoryEntry) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var line = try encoder.encode(entry)
            line.append(0x0A)

            let files = FileManager.default
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? files.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if size > 0, size + line.count > maxBytes {
                try? files.removeItem(at: olderURL)
                try files.moveItem(at: url, to: olderURL)
            }
            if !files.fileExists(atPath: url.path) {
                guard files.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } catch {
            logger.error("Could not write history: \(error, privacy: .public)")
        }
    }

    /// Everything on disk, oldest first, and how many lines could not be read.
    public func load() -> (entries: [HistoryEntry], unreadable: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var entries: [HistoryEntry] = []
        var unreadable = 0
        for file in [olderURL, url] {
            guard let data = try? Data(contentsOf: file) else { continue }
            for line in data.split(separator: 0x0A) {
                if let entry = try? decoder.decode(HistoryEntry.self, from: line) {
                    entries.append(entry)
                } else {
                    unreadable += 1
                }
            }
        }
        return (entries, unreadable)
    }
}
