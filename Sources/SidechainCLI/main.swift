import Foundation
import SidechainCore

// Debug tool: prints who is capturing the mic as it changes.
//   SidechainCLI                 watch only
//   SidechainCLI --act           also pause and resume media, like the app does
//   SidechainCLI --ignore a,b    treat these identities as ignored

let formatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f
}()
func log(_ message: String) { print("[\(formatter.string(from: Date()))] \(message)") }

setvbuf(stdout, nil, _IOLBF, 0) // line-buffer even when piped, so output isn't lost

let arguments = CommandLine.arguments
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

monitor.onClientsChange = {
    let list = monitor.clients.map { "\($0.displayName) <\($0.identity)> pid \($0.pid)" }
    log("capturing: \(list.isEmpty ? "nobody" : list.joined(separator: "; "))")
}
monitor.onActiveChange = { active in
    log(active ? "MIC ACTIVE" : "MIC IDLE")
    if act { coordinator.micStateChanged(active: active) }
}

print("SidechainCLI — watching for audio capture\(act ? " (acting)" : ""). Ctrl-C to quit.")
monitor.start()
RunLoop.main.run()
