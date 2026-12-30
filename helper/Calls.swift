import CoreAudio
import Foundation

func processObjects() -> [AudioObjectID] { objects(kAudioHardwarePropertyProcessObjectList) }

func processID(_ object: AudioObjectID) -> pid_t {
    var address = propertyAddress(kAudioProcessPropertyPID)
    var pid: pid_t = -1
    var size = UInt32(MemoryLayout<pid_t>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &pid) == noErr ? pid : -1
}

private func objects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var address = propertyAddress(selector)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
    return list
}

private func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
    var address = propertyAddress(selector)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
}

private func bundle(_ object: AudioObjectID) -> String {
    var address = propertyAddress(kAudioProcessPropertyBundleID)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return "" }
    return value.map { $0.takeRetainedValue() as String } ?? ""
}

func isAnythingPlaying() -> Bool {
    objects(kAudioHardwarePropertyProcessObjectList).contains { flag($0, kAudioProcessPropertyIsRunningOutput) }
}

/// Apps that hold meetings, matched by bundle identifier prefix because browsers record from helper processes.
private let callApps: [(prefix: String, name: String)] = [
    ("us.zoom.", "Zoom"),
    ("com.google.Chrome", "Chrome"),
    ("com.apple.Safari", "Safari"),
    ("com.apple.WebKit.GPU", "Safari"),
    ("company.thebrowser.", "Arc"),
    ("org.mozilla.firefox", "Firefox"),
    ("com.microsoft.edgemac", "Edge"),
    ("com.brave.Browser", "Brave"),
    ("com.microsoft.teams", "Teams"),
    ("com.tinyspeck.slackmacgap", "Slack"),
    ("com.apple.FaceTime", "FaceTime"),
]

func callApp(_ bundle: String) -> String? { callApps.first { bundle.hasPrefix($0.prefix) }?.name }

/// The meeting apps using the microphone right now. Reading this needs no permission.
func activeCalls() -> [String] {
    objects(kAudioHardwarePropertyProcessObjectList).filter { flag($0, kAudioProcessPropertyIsRunningInput) }.compactMap { callApp(bundle($0)) }
}

func watchCalls(events: Events) -> Never {
    var last: String?
    var pending: (app: String?, count: Int) = (nil, 0)
    Lifetime.keep([whenParentExits { exit(0) }])
    events.send("call", ["app": ""])
    while true {
        let app = activeCalls().first
        // Two matching readings in a row, so a device switch does not look like hanging up.
        pending = app == pending.app ? (app, pending.count + 1) : (app, 1)
        if pending.count >= 2, app != last {
            last = app
            events.send("call", ["app": app ?? ""])
        }
        Thread.sleep(forTimeInterval: 1.5)
    }
}
