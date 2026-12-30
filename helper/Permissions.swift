import AVFoundation
import ApplicationServices
import EventKit
import UserNotifications

/// What macOS lets Minutes do. macOS counts this helper as part of the app that started it, so these are the
/// app's own permissions, read fresh each time.
enum Permission: String, CaseIterable {
    case microphone, audio, accessibility, notifications, calendar, screen

    /// `ask` means macOS will show its question; after a `denied` only System Settings can change the answer.
    /// `add` means macOS never asks, and the user adds the app in System Settings.
    enum State: String { case granted, denied, ask, add, unknown }

    func state() async -> State {
        switch self {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .ask
            default: .denied
            }
        case .audio: Privacy.state("kTCCServiceAudioCapture")
        case .accessibility:
            // From macOS 27.3 only assistive technology gets a question. Checking is still what puts Minutes
            // under Recently Requested in System Settings, where the user adds it.
            if ZoomWindow.allowed { .granted } else if #available(macOS 27.3, *) { .add } else {
                // The public check cannot tell "never asked" from "turned off".
                Privacy.state("kTCCServiceAccessibility") == .denied ? .denied : .ask
            }
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: .granted
            case .notDetermined: .ask
            default: .denied
            }
        case .screen:
            // The public check cannot tell "never asked" from "turned off".
            if CGPreflightScreenCaptureAccess() { .granted } else { Privacy.state("kTCCServiceScreenCapture") == .denied ? .denied : .ask }
        case .notifications:
            // Without a bundle, as when run from the source folder, asking would crash.
            if Bundle.main.bundleIdentifier == nil { .unknown } else {
                switch await UNUserNotificationCenter.current().notificationSettings() {
                case let s where s.authorizationStatus == .notDetermined: .ask
                case let s where s.authorizationStatus == .denied || s.alertSetting != .enabled: .denied
                default: .granted
                }
            }
        }
    }

    /// Shows macOS's question. The app asks about notifications itself, by sending one.
    func ask() async {
        switch self {
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .audio: await Privacy.ask("kTCCServiceAudioCapture")
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .calendar: _ = try? await EKEventStore().requestFullAccessToEvents()
        case .screen: CGRequestScreenCaptureAccess()
        case .notifications: break
        }
    }
}

/// macOS has no public way to check or ask for system audio recording, so this looks up the calls its own
/// frameworks use. If a macOS update removes them the answer is `unknown`, and the first recording asks instead.
private enum Privacy {
    private typealias Check = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Ask = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW).flatMap { dlsym($0, name) }
    }

    static func state(_ service: String) -> Permission.State {
        guard let check = symbol("TCCAccessPreflight") else { return .unknown }
        return switch unsafeBitCast(check, to: Check.self)(service as CFString, nil) {
        case 0: .granted
        case 1: .denied
        default: .ask
        }
    }

    static func ask(_ service: String) async {
        guard let ask = symbol("TCCAccessRequest") else { return }
        await withCheckedContinuation { done in
            unsafeBitCast(ask, to: Ask.self)(service as CFString, nil) { _ in done.resume() }
        }
    }
}
