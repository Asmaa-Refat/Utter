import AppKit
import CoreGraphics
import UtterKit

/// Keys that can be used as the hold-to-talk hotkey. Modifier keys are used because they
/// never type a character, so holding one doesn't disturb the app you're dictating into.
enum HotkeyKey: String, CaseIterable, Identifiable {
    case rightOption, leftOption, rightCommand, rightControl, rightShift, fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightOption: "Right ⌥ Option"
        case .leftOption: "Left ⌥ Option"
        case .rightCommand: "Right ⌘ Command"
        case .rightControl: "Right ⌃ Control"
        case .rightShift: "Right ⇧ Shift"
        case .fn: "fn / 🌐 Globe"
        }
    }

    /// Virtual key code reported in `flagsChanged` events.
    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .leftOption: 58
        case .rightCommand: 54
        case .rightControl: 62
        case .rightShift: 60
        case .fn: 63
        }
    }

    /// Device-specific flag bit that is set while this exact key is down
    /// (NX_DEVICE*KEYMASK values from IOKit's IOLLEvent.h; fn uses the secondary-fn flag).
    var downMask: UInt64 {
        switch self {
        case .rightOption: 0x0000_0040
        case .leftOption: 0x0000_0020
        case .rightCommand: 0x0000_0010
        case .rightControl: 0x0000_2000
        case .rightShift: 0x0000_0004
        case .fn: CGEventFlags.maskSecondaryFn.rawValue
        }
    }
}

/// Watches the keyboard system-wide with a listen-only event tap (needs Input Monitoring).
/// It never blocks or changes keystrokes. Events are delivered on the main thread.
@MainActor
final class HotkeyMonitor {
    var key: HotkeyKey {
        didSet { if key != oldValue { isDown = false } }
    }
    /// Called on the main thread for every hotkey-relevant event.
    var onEvent: ((HotkeyStateMachine.Event) -> Void)?

    private(set) var isRunning = false
    private(set) var isDown = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var watchdog: Timer?

    init(key: HotkeyKey) {
        self.key = key
    }

    /// Returns false when macOS refuses the tap (Input Monitoring not granted).
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        isRunning = true

        // macOS can silently disable a tap (e.g. after a slow callback); turn it back on.
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let tap = self.tap else { return }
                if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            }
        }
        return true
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
        isRunning = false
        isDown = false
    }

    /// Waits (up to `timeout`) until the hotkey is released, so a synthetic ⌘V isn't
    /// combined with a still-held modifier.
    func waitForRelease(timeout: Duration = .milliseconds(1500)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while isDown, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    fileprivate func handle(_ event: TapEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        switch event.type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            guard event.keyCode == key.keyCode else { return }
            let down = event.flags & key.downMask != 0
            guard down != isDown else { return }
            isDown = down
            onEvent?(down ? .press(at: now) : .release(at: now))
        case .keyDown:
            if event.isAutorepeat { return }
            let escapeKeyCode: Int64 = 53
            onEvent?(event.keyCode == escapeKeyCode ? .escape : .otherKey(at: now))
        default:
            break
        }
    }
}

/// The few values Utter needs from a tapped event, copied out so no `CGEvent`
/// crosses into main-actor code.
private struct TapEvent: Sendable {
    let type: CGEventType
    let keyCode: Int64
    let flags: UInt64
    let isAutorepeat: Bool

    init(type: CGEventType, event: CGEvent) {
        self.type = type
        keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        flags = event.flags.rawValue
        isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    }
}

/// C callback for the event tap. The tap is attached to the main run loop, so this runs on
/// the main thread. Listen-only taps must return the event unchanged.
private let hotkeyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        let values = TapEvent(type: type, event: event)
        MainActor.assumeIsolated {
            monitor.handle(values)
        }
    }
    return Unmanaged.passUnretained(event)
}
