// Feasibility probe: can we see "mic in use" from CoreAudio, and how fast?
//   micprobe watch <secs>            print in-use / sample-rate changes for all devices
//   micprobe open <name-substr> <s>  open the named input device for <s> seconds
//   micprobe procs <secs>            poll CoreAudio process objects; print input/output changes
import CoreAudio
import Foundation

setvbuf(stdout, nil, _IONBF, 0)
let t0 = Date()
func ms() -> String { String(format: "%6.0fms", Date().timeIntervalSince(t0) * 1000) }

func addr(_ sel: AudioObjectPropertySelector,
          _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
let sys = AudioObjectID(kAudioObjectSystemObject)

func allDevices() -> [AudioDeviceID] {
    var a = addr(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids)
    return ids
}
func name(_ id: AudioDeviceID) -> String {
    var a = addr(kAudioObjectPropertyName)
    var cf: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let err = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &cf)
    return err == noErr && cf != nil ? (cf!.takeRetainedValue() as String) : "?"
}
func hasStreams(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Bool {
    var a = addr(kAudioDevicePropertyStreams, scope)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size)
    return size > 0
}
func running(_ id: AudioDeviceID) -> Bool {
    var a = addr(kAudioDevicePropertyDeviceIsRunningSomewhere)
    var v: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v)
    return v != 0
}
func rate(_ id: AudioDeviceID) -> Double {
    var a = addr(kAudioDevicePropertyNominalSampleRate)
    var v: Float64 = 0
    var size = UInt32(MemoryLayout<Float64>.size)
    AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v)
    return v
}
func describe(_ id: AudioDeviceID) -> String {
    let kind = (hasStreams(id, kAudioObjectPropertyScopeInput) ? "in" : "") +
               (hasStreams(id, kAudioObjectPropertyScopeOutput) ? "out" : "")
    return "[\(id)] \(name(id)) (\(kind)) inUse=\(running(id)) rate=\(Int(rate(id)))"
}

var watched = Set<AudioDeviceID>()
func watch(_ id: AudioDeviceID) {
    guard !watched.contains(id) else { return }
    watched.insert(id)
    for sel in [kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioDevicePropertyNominalSampleRate] {
        var a = addr(sel)
        AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main) { _, _ in
            let what = sel == kAudioDevicePropertyDeviceIsRunningSomewhere ? "IN-USE" : "RATE  "
            print("\(ms()) \(what) \(describe(id))")
        }
    }
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: watch <secs> | open <name> <secs>"); exit(2) }

if args[1] == "watch" {
    let secs = Double(args[2])!
    for id in allDevices() { print("\(ms()) start  \(describe(id))"); watch(id) }
    var a = addr(kAudioHardwarePropertyDevices)
    AudioObjectAddPropertyListenerBlock(sys, &a, DispatchQueue.main) { _, _ in
        print("\(ms()) DEVLIST changed")
        for id in allDevices() where !watched.contains(id) { print("\(ms()) new    \(describe(id))"); watch(id) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + secs) { print("\(ms()) done"); exit(0) }
    dispatchMain()
} else if args[1] == "procs" {
    let secs = Double(args[2])!
    func procObjects() -> [AudioObjectID] {
        var a = addr(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids)
        return ids
    }
    func pu32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Int {
        var a = addr(sel); var v: UInt32 = 0; var size = UInt32(4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? Int(v) : -1
    }
    func ppid(_ id: AudioObjectID) -> pid_t {
        var a = addr(kAudioProcessPropertyPID); var v: pid_t = -1; var size = UInt32(MemoryLayout<pid_t>.size)
        AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v); return v
    }
    func pbundle(_ id: AudioObjectID) -> String {
        var a = addr(kAudioProcessPropertyBundleID)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let err = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &cf)
        return err == noErr && cf != nil ? (cf!.takeRetainedValue() as String) : ""
    }
    var last: [AudioObjectID: String] = [:]
    let end = Date().addingTimeInterval(secs)
    while Date() < end {
        var seen = Set<AudioObjectID>()
        for o in procObjects() {
            seen.insert(o)
            let st = "in=\(pu32(o, kAudioProcessPropertyIsRunningInput)) out=\(pu32(o, kAudioProcessPropertyIsRunningOutput))"
            if last[o] != st {
                if last[o] != nil || !st.hasPrefix("in=0 out=0") {
                    print("\(ms()) obj \(o) pid=\(ppid(o)) bundle='\(pbundle(o))' \(st)")
                }
                last[o] = st
            }
        }
        for gone in Set(last.keys).subtracting(seen) { print("\(ms()) obj \(gone) gone"); last[gone] = nil }
        Thread.sleep(forTimeInterval: 0.1)
    }
} else if args[1] == "open" {
    let want = args[2].lowercased()
    let secs = Double(args.count > 3 ? args[3] : "3")!
    guard let dev = allDevices().first(where: {
        hasStreams($0, kAudioObjectPropertyScopeInput) && name($0).lowercased().contains(want)
    }) else { print("no input device matching \(want)"); exit(1) }
    var peak: Float = 0
    var procID: AudioDeviceIOProcID?
    let err = AudioDeviceCreateIOProcIDWithBlock(&procID, dev, nil) { _, inData, _, _, _ in
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        for buf in list {
            guard let p = buf.mData else { continue }
            let n = Int(buf.mDataByteSize) / MemoryLayout<Float32>.size
            let s = p.bindMemory(to: Float32.self, capacity: n)
            for i in 0..<n { peak = max(peak, abs(s[i])) }
        }
    }
    guard err == noErr, let pid = procID else { print("create ioproc failed \(err)"); exit(1) }
    let startErr = AudioDeviceStart(dev, pid)
    print("opened \(name(dev)) err=\(startErr)")
    Thread.sleep(forTimeInterval: secs)
    AudioDeviceStop(dev, pid)
    AudioDeviceDestroyIOProcID(dev, pid)
    print("closed \(name(dev)) peak=\(peak)")
}
