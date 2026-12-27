import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Observation

/// The macOS privacy permissions Utter needs.
enum Permission: String, CaseIterable, Identifiable {
    case microphone
    case accessibility
    case inputMonitoring

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var reason: String {
        switch self {
        case .microphone: "To hear what you say while you hold the dictation key."
        case .accessibility: "To paste text into the app you're using and read the text around your cursor."
        case .inputMonitoring: "To notice when you press and release the dictation key in any app."
        }
    }

    var systemImage: String {
        switch self {
        case .microphone: "mic.fill"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        }
    }

    /// Deep link into the matching System Settings → Privacy & Security pane.
    var settingsURL: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

enum PermissionState: Equatable {
    case granted
    case denied
    case notDetermined

    var isGranted: Bool { self == .granted }
}

/// Reads and requests permissions. Accessibility and Input Monitoring have no change
/// notification, so the setup window polls `refresh()` while it is open.
@MainActor
@Observable
final class PermissionsModel {
    private(set) var states: [Permission: PermissionState] = [:]

    init() { refresh() }

    var allGranted: Bool { Permission.allCases.allSatisfy { state(of: $0).isGranted } }

    func state(of permission: Permission) -> PermissionState {
        states[permission] ?? .notDetermined
    }

    func refresh() {
        var next: [Permission: PermissionState] = [:]
        next[.microphone] = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
        next[.accessibility] = AXIsProcessTrusted() ? .granted : .denied
        next[.inputMonitoring] = CGPreflightListenEventAccess() ? .granted : .denied
        if next != states { states = next }
    }

    /// Shows the system prompt where one exists; otherwise opens System Settings.
    func request(_ permission: Permission) {
        switch permission {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    Task { @MainActor in self.refresh() }
                }
            } else {
                openSettings(for: permission)
            }
        case .accessibility:
            // Adds Utter to the Accessibility list and shows the system prompt.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options) { openSettings(for: permission) }
        case .inputMonitoring:
            if !CGRequestListenEventAccess() { openSettings(for: permission) }
        }
        refresh()
    }

    func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}
