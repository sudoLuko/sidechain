import AppKit
import SidechainCore
import os.log
import ServiceManagement

/// Menu-bar UI. Layout and launch-at-login handling follow mic-pause by Ruan Martinelli (MIT).
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum DefaultsKey {
        static let enabled = "enabled"
        static let autoResume = "autoResume"
        /// [String]: identities whose mic use is ignored.
        static let ignored = "ignoredIdentities"
        /// [String: String]: identity → display name of apps seen using the mic.
        static let knownNames = "knownClientNames"
        /// [String]: identities, most recently seen first.
        static let recent = "recentClients"
        /// Bool: keep the history file. No menu item; set it with `defaults write`.
        static let recordHistory = "recordHistory"
    }

    private static let recentLimit = 12
    private static let projectPage = URL(string: "https://github.com/sudoLuko/sidechain")!

    private let monitor = MicMonitor()
    private let coordinator = PauseCoordinator(media: NowPlayingBridge())
    private let history = HistoryLog()
    private let defaults = UserDefaults.standard
    private let logger = Logger(subsystem: "com.sudoluko.sidechain", category: "App")

    private var statusItem: NSStatusItem!
    private var statusLineItem: NSMenuItem!
    private var enabledItem: NSMenuItem!
    private var autoResumeItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private let ignoreMenu = NSMenu()

    private var ignored: Set<String> {
        get { Set(defaults.stringArray(forKey: DefaultsKey.ignored) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: DefaultsKey.ignored) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [
            DefaultsKey.enabled: true,
            DefaultsKey.autoResume: true,
            DefaultsKey.recordHistory: true,
        ])

        setUpStatusItem()

        coordinator.isEnabled = defaults.bool(forKey: DefaultsKey.enabled)
        coordinator.autoResume = defaults.bool(forKey: DefaultsKey.autoResume)
        coordinator.onChange = { [weak self] in self?.updateUI() }
        coordinator.onSession = { [weak self] in self?.record(.session($0)) }
        record(.start(build: Self.buildLabel, macOS: ProcessInfo.processInfo.operatingSystemVersionString))

        monitor.ignoredIdentities = ignored
        monitor.onActiveChange = { [weak self] active in
            guard let self else { return }
            self.coordinator.micStateChanged(active: active, apps: self.appsOnMic)
        }
        monitor.onClientsChange = { [weak self] in
            guard let self else { return }
            self.rememberClients()
            self.coordinator.noteApps(self.appsOnMic)
            self.updateUI()
        }
        monitor.start()
        updateUI()
        let ignoredList = ignored.sorted().joined(separator: ",")
        logger.notice("Sidechain started; enabled=\(self.coordinator.isEnabled, privacy: .public) ignored=[\(ignoredList, privacy: .public)]")
    }

    func applicationWillTerminate(_ notification: Notification) {
        record(.quit(holdingPause: coordinator.pausedPlayer != nil))
    }

    // MARK: - History

    /// Version, plus the commit for a build made by scripts/make-app.sh.
    private static var buildLabel: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        guard let commit = info["SidechainCommit"] as? String else { return version }
        return "\(version) (\(commit))"
    }

    private var appsOnMic: [String] {
        let ignoredNow = ignored
        return monitor.clients.map(\.identity).filter { !ignoredNow.contains($0) }
    }

    private func record(_ entry: HistoryEntry) {
        guard defaults.bool(forKey: DefaultsKey.recordHistory) else { return }
        history.append(entry)
    }

    // MARK: - Menu

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()

        statusLineItem = NSMenuItem(title: "Mic: idle", action: nil, keyEquivalent: "")
        statusLineItem.isEnabled = false
        menu.addItem(statusLineItem)
        menu.addItem(.separator())

        enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledItem.target = self
        menu.addItem(enabledItem)

        autoResumeItem = NSMenuItem(title: "Auto-resume when mic is free",
                                    action: #selector(toggleAutoResume), keyEquivalent: "")
        autoResumeItem.target = self
        menu.addItem(autoResumeItem)

        let ignoreItem = NSMenuItem(title: "Ignore mic use by", action: nil, keyEquivalent: "")
        ignoreMenu.delegate = self
        ignoreItem.submenu = ignoreMenu
        menu.addItem(ignoreItem)

        menu.addItem(.separator())

        launchAtLoginItem = NSMenuItem(title: "Launch at Login",
                                       action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let aboutTitle = version.map { "About Sidechain (\($0))" } ?? "About Sidechain"
        let aboutItem = NSMenuItem(title: aboutTitle, action: #selector(openProjectPage), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "Quit Sidechain", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    /// Rebuilds the ignore submenu each time it opens: apps using the mic now, apps
    /// seen recently, and anything already ignored.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === ignoreMenu else { return }
        menu.removeAllItems()

        let names = defaults.dictionary(forKey: DefaultsKey.knownNames) as? [String: String] ?? [:]
        let current = monitor.clients.map(\.identity)
        let recent = defaults.stringArray(forKey: DefaultsKey.recent) ?? []
        let ignoredNow = ignored

        var ordered: [String] = []
        for identity in current + recent + ignoredNow.sorted() where !ordered.contains(identity) {
            ordered.append(identity)
        }

        guard !ordered.isEmpty else {
            let empty = NSMenuItem(title: "Apps appear here after they use the mic", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }

        let header = NSMenuItem(title: "Tick an app to keep music playing while it uses the mic",
                                action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for identity in ordered {
            var title = names[identity] ?? identity
            if current.contains(identity) { title += " (using mic now)" }
            let item = NSMenuItem(title: title, action: #selector(toggleIgnored(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = identity
            item.toolTip = identity
            item.state = ignoredNow.contains(identity) ? .on : .off
            menu.addItem(item)
        }
    }

    private func rememberClients() {
        guard !monitor.clients.isEmpty else { return }
        var names = defaults.dictionary(forKey: DefaultsKey.knownNames) as? [String: String] ?? [:]
        var recent = defaults.stringArray(forKey: DefaultsKey.recent) ?? []
        for client in monitor.clients {
            names[client.identity] = client.displayName
            recent.removeAll { $0 == client.identity }
            recent.insert(client.identity, at: 0)
        }
        let keep = Array(recent.prefix(Self.recentLimit))
        let ignoredNow = ignored
        names = names.filter { keep.contains($0.key) || ignoredNow.contains($0.key) }
        defaults.set(keep, forKey: DefaultsKey.recent)
        defaults.set(names, forKey: DefaultsKey.knownNames)
    }

    @objc private func toggleIgnored(_ sender: NSMenuItem) {
        guard let identity = sender.representedObject as? String else { return }
        var set = ignored
        if set.contains(identity) { set.remove(identity) } else { set.insert(identity) }
        ignored = set
        monitor.ignoredIdentities = set
        logger.notice("Ignore list: [\(set.sorted().joined(separator: ","), privacy: .public)]")
        updateUI()
    }

    @objc private func toggleEnabled() {
        let enabled = !coordinator.isEnabled
        defaults.set(enabled, forKey: DefaultsKey.enabled)
        coordinator.isEnabled = enabled
        logger.notice("Enabled: \(enabled, privacy: .public)")
        updateUI()
    }

    @objc private func toggleAutoResume() {
        let autoResume = !coordinator.autoResume
        defaults.set(autoResume, forKey: DefaultsKey.autoResume)
        coordinator.autoResume = autoResume
        updateUI()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            logger.error("Launch at Login toggle failed: \(error, privacy: .public)")
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "Run Sidechain from /Applications/Sidechain.app to use Launch at Login."
                + "\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        updateUI()
    }

    @objc private func openProjectPage() {
        NSWorkspace.shared.open(Self.projectPage)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - UI state

    private func updateUI() {
        let clients = monitor.clients
        let paused = coordinator.pausedPlayer
        let enabled = coordinator.isEnabled

        if clients.isEmpty {
            statusLineItem.title = paused.map { "Mic: idle — resuming \($0.name)" } ?? "Mic: idle"
        } else {
            var names: [String] = []
            for name in clients.map(\.displayName) where !names.contains(name) { names.append(name) }
            var title = "Mic: in use by \(names.joined(separator: ", "))"
            if !enabled {
                title += " (Sidechain off)"
            } else if let paused {
                title += " — paused \(paused.name)"
            } else if !monitor.isMicActive {
                title += " (ignored)"
            }
            statusLineItem.title = title
        }

        enabledItem.state = enabled ? .on : .off
        autoResumeItem.state = coordinator.autoResume ? .on : .off
        launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off

        let symbolNames: [String]
        if paused != nil {
            // A crossed-out mic would read as "muted", so use a plain pause symbol.
            symbolNames = ["pause.circle.fill", "pause.fill"]
        } else if monitor.isMicActive {
            symbolNames = ["mic.fill"]
        } else {
            symbolNames = ["mic"]
        }
        statusItem.button?.image = firstAvailableSymbol(symbolNames)
        statusItem.button?.appearsDisabled = !enabled
    }

    private func firstAvailableSymbol(_ names: [String]) -> NSImage? {
        for name in names {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: "Sidechain") {
                image.isTemplate = true
                return image
            }
        }
        return nil
    }
}
