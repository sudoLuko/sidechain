import Foundation
import SidechainCore

// Debug tool: prints who is capturing the mic as it changes.
//   SidechainCLI                 watch only
//   SidechainCLI --act           also pause and resume media, like the app does
//   SidechainCLI --ignore a,b    treat these identities as ignored
//   SidechainCLI --history FILE  also write session records to FILE, like the app does
//   SidechainCLI --report [N]    summarize the app's history (last N days) and exit

let formatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f
}()
func log(_ message: String) { print("[\(formatter.string(from: Date()))] \(message)") }

setvbuf(stdout, nil, _IOLBF, 0) // line-buffer even when piped, so output isn't lost

let arguments = CommandLine.arguments

if let index = arguments.firstIndex(of: "--report") {
    let days = index + 1 < arguments.count ? Double(arguments[index + 1]) : nil
    let since = days.map { Date(timeIntervalSinceNow: -$0 * 86_400) } ?? .distantPast
    let (entries, unreadable) = HistoryLog().load()
    if entries.isEmpty, unreadable == 0 {
        print("No history yet at \(HistoryLog.defaultURL.path)")
    } else {
        print(HistoryReport(entries: entries, unreadable: unreadable, since: since).text())
    }
    exit(0)
}

let act = arguments.contains("--act")
var ignored: Set<String> = []
if let index = arguments.firstIndex(of: "--ignore"), index + 1 < arguments.count {
    ignored = Set(arguments[index + 1].split(separator: ",").map(String.init))
}

let monitor = MicMonitor()
monitor.ignoredIdentities = ignored
let coordinator = PauseCoordinator(media: NowPlayingBridge())
var lastPaused: PausedPlayer?
coordinator.onChange = {
    guard coordinator.pausedPlayer != lastPaused else { return }
    lastPaused = coordinator.pausedPlayer
    log(lastPaused.map { "HOLDING PAUSE on \($0.name)" } ?? "pause released")
}

if let index = arguments.firstIndex(of: "--history"), index + 1 < arguments.count {
    let history = HistoryLog(url: URL(fileURLWithPath: arguments[index + 1]))
    coordinator.onSession = { history.append(.session($0)) }
}

monitor.onClientsChange = {
    let list = monitor.clients.map { "\($0.displayName) <\($0.identity)> pid \($0.pid)" }
    log("capturing: \(list.isEmpty ? "nobody" : list.joined(separator: "; "))")
}
monitor.onActiveChange = { active in
    log(active ? "MIC ACTIVE" : "MIC IDLE")
    if act { coordinator.micStateChanged(active: active, apps: monitor.clients.map(\.identity)) }
}

print("SidechainCLI — watching for audio capture\(act ? " (acting)" : ""). Ctrl-C to quit.")
monitor.start()
RunLoop.main.run()
