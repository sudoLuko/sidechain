import AppKit
import CoreAudio
import Darwin
import Foundation
import os.log

/// A process that is currently capturing audio input.
public struct CaptureClient: Equatable {
    /// Stable key used by the ignore list: the bundle ID when the process has one,
    /// otherwise its executable name (e.g. "sox").
    public let identity: String
    public let displayName: String
    public let pid: pid_t
}

/// Detects which processes are capturing audio input. Never opens the microphone.
///
/// Based on mic-pause by Ruan Martinelli (MIT), which reads CoreAudio *process objects*
/// (`kAudioProcessPropertyIsRunningInput`, macOS 14.2+) so that the answer covers every
/// input device and names the capturing process.
///
/// Changed here: in testing on macOS 26.6 a listener on a new process object's
/// "is running input" property did not fire when that process started capturing,
/// although the property read correctly. So the process objects are only *read*, and
/// the wake-up comes from signals that were seen to fire: `DeviceIsRunningSomewhere` on
/// every input device and the process-object list. While anything is capturing, a slow
/// poll catches the transitions that produce no device event (a second app joining a
/// mic already in use).
public final class MicMonitor {
    /// Called on the main queue: once with the initial state after `start()`, then on
    /// every change. "Active" means at least one non-ignored process is capturing.
    public var onActiveChange: ((Bool) -> Void)?
    /// Called on the main queue whenever the set of capturing processes changes.
    public var onClientsChange: (() -> Void)?

    public private(set) var isMicActive = false
    /// Every process capturing input right now, ignored ones included.
    public private(set) var clients: [CaptureClient] = []

    /// Identities whose mic use should not count as "active".
    public var ignoredIdentities: Set<String> = [] {
        didSet { if started, ignoredIdentities != oldValue { refresh() } }
    }

    private static let pollInterval: TimeInterval = 0.5
    private static let settleDelay: TimeInterval = 0.15

    private let logger = Logger(subsystem: "com.sudoluko.sidechain", category: "MicMonitor")
    private let queue = DispatchQueue.main
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var started = false
    private var hasReportedInitialState = false

    private var deviceListListener: AudioObjectPropertyListenerBlock?
    private var processListListener: AudioObjectPropertyListenerBlock?
    private var deviceListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var pollTimer: Timer?

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    // Process-object selectors (AudioHardware.h, macOS 14.2+). Use the SDK constants
    // rather than spelling the four-char codes by hand: a mistyped code fails silently
    // ("is running input" is 'piri').
    private static let processObjectList = kAudioHardwarePropertyProcessObjectList
    private static let processIsRunningInput = kAudioProcessPropertyIsRunningInput
    private static let processBundleID = kAudioProcessPropertyBundleID
    private static let processPID = kAudioProcessPropertyPID

    public init() {}

    public func start() {
        guard !started else { return }
        started = true

        var devicesAddr = Self.address(kAudioHardwarePropertyDevices)
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.syncDeviceListeners()
            self?.refreshSoon()
        }
        deviceListListener = devicesBlock
        AudioObjectAddPropertyListenerBlock(system, &devicesAddr, queue, devicesBlock)

        var processesAddr = Self.address(Self.processObjectList)
        let processesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.refreshSoon()
        }
        processListListener = processesBlock
        AudioObjectAddPropertyListenerBlock(system, &processesAddr, queue, processesBlock)

        syncDeviceListeners()
        refresh()
    }

    public func stop() {
        guard started else { return }
        started = false
        pollTimer?.invalidate()
        pollTimer = nil
        if let block = deviceListListener {
            var addr = Self.address(kAudioHardwarePropertyDevices)
            AudioObjectRemovePropertyListenerBlock(system, &addr, queue, block)
            deviceListListener = nil
        }
        if let block = processListListener {
            var addr = Self.address(Self.processObjectList)
            AudioObjectRemovePropertyListenerBlock(system, &addr, queue, block)
            processListListener = nil
        }
        for (device, block) in deviceListeners {
            var addr = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
            AudioObjectRemovePropertyListenerBlock(device, &addr, queue, block)
        }
        deviceListeners.removeAll()
    }

    // MARK: - Wake-up signals

    /// Keeps one `DeviceIsRunningSomewhere` listener on every device that has input
    /// streams. Bluetooth headsets get a new device ID on reconnect, hence the resync.
    private func syncDeviceListeners() {
        let current = Set(inputDevices())
        for gone in Set(deviceListeners.keys).subtracting(current) {
            var addr = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
            if let block = deviceListeners.removeValue(forKey: gone) {
                AudioObjectRemovePropertyListenerBlock(gone, &addr, queue, block)
            }
        }
        for added in current.subtracting(deviceListeners.keys) {
            var addr = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.refreshSoon()
            }
            deviceListeners[added] = block
            AudioObjectAddPropertyListenerBlock(added, &addr, queue, block)
        }
    }

    /// Reads now, and once more shortly after: the device event can arrive a moment
    /// before the process object reports input running.
    private func refreshSoon() {
        refresh()
        queue.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            self?.refresh()
        }
    }

    private func setPolling(_ on: Bool) {
        if on, pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                self?.refresh()
            }
        } else if !on, let timer = pollTimer {
            timer.invalidate()
            pollTimer = nil
        }
    }

    // MARK: - State

    private func refresh() {
        guard started else { return }
        let anyDeviceRunning = deviceListeners.keys.contains { isRunning(device: $0) }
        let capturing = capturingProcesses(anyMicRunning: anyDeviceRunning)
        setPolling(anyDeviceRunning || !capturing.isEmpty)

        if capturing != clients {
            clients = capturing
            onClientsChange?()
        }

        let active = capturing.contains { !ignoredIdentities.contains($0.identity) }
        let changed = active != isMicActive
        isMicActive = active
        guard changed || !hasReportedInitialState else { return }
        hasReportedInitialState = true
        let names = capturing.map(\.identity).joined(separator: ", ")
        logger.notice("Mic state: \(active ? "ACTIVE" : "IDLE", privacy: .public) [\(names, privacy: .public)]")
        onActiveChange?(active)
    }

    // MARK: - CoreAudio reads

    private func objectIDs(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var addr = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = Self.address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func inputDevices() -> [AudioObjectID] {
        objectIDs(system, Self.address(kAudioHardwarePropertyDevices)).filter { device in
            var addr = Self.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
            var size: UInt32 = 0
            return AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr && size > 0
        }
    }

    private func isRunning(device: AudioObjectID) -> Bool {
        (uint32(device, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0
    }

    /// Recording the Mac's own sound output through an audio tap also counts as "running
    /// input", but opens no input device. Siri's listener does that whenever something
    /// plays on the built-in speakers. In testing on macOS 26.6 a process on a real mic
    /// listed that device. One that lists none is still believed while a mic is running,
    /// in case an app reaches the mic through a device it keeps private.
    static func isUsingMic(inputDevices: [AudioObjectID], anyMicRunning: Bool) -> Bool {
        !inputDevices.isEmpty || anyMicRunning
    }

    private func capturingProcesses(anyMicRunning: Bool) -> [CaptureClient] {
        let devicesAddr = Self.address(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput)
        var result: [CaptureClient] = []
        for object in objectIDs(system, Self.address(Self.processObjectList)) {
            guard (uint32(object, Self.processIsRunningInput) ?? 0) != 0,
                  Self.isUsingMic(inputDevices: objectIDs(object, devicesAddr), anyMicRunning: anyMicRunning)
            else { continue }
            result.append(client(for: object))
        }
        return result.sorted { ($0.identity, $0.pid) < ($1.identity, $1.pid) }
    }

    private func client(for processObject: AudioObjectID) -> CaptureClient {
        var pid: pid_t = -1
        var pidAddr = Self.address(Self.processPID)
        var pidSize = UInt32(MemoryLayout<pid_t>.size)
        AudioObjectGetPropertyData(processObject, &pidAddr, 0, nil, &pidSize, &pid)

        let bundle = bundleID(of: processObject)
        let executable = pid > 0 ? Self.executableName(pid: pid) : nil
        let identity = bundle ?? executable ?? "pid-\(pid)"
        let appName = pid > 0 ? NSRunningApplication(processIdentifier: pid)?.localizedName : nil
        let name = Self.displayName(appName: appName, executable: executable, bundleID: bundle, identity: identity)
        return CaptureClient(identity: identity, displayName: name, pid: pid)
    }

    /// Picks the most readable name for a mic client: the app's own name, else its
    /// executable name, else a name made from the bundle ID. Some command-line tools
    /// ship an executable named after their version ("2.1.337"), which tells the user
    /// nothing, so an executable name without a letter in it is skipped.
    static func displayName(appName: String?, executable: String?, bundleID: String?, identity: String) -> String {
        if let appName, !appName.isEmpty { return appName }
        if let executable, executable.contains(where: \.isLetter) { return executable }
        if let last = bundleID?.split(separator: ".").last {
            let words = last.split(whereSeparator: { $0 == "-" || $0 == "_" })
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            if !words.isEmpty { return words.joined(separator: " ") }
        }
        return identity
    }

    private func bundleID(of processObject: AudioObjectID) -> String? {
        var addr = Self.address(Self.processBundleID)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(processObject, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let value = value as String?, !value.isEmpty else { return nil }
        return value
    }

    private static func executableName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let name = URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
        return name.isEmpty ? nil : name
    }
}
