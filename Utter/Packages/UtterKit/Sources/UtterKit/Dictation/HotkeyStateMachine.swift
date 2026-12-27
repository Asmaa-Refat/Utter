import Foundation

/// Turns raw hotkey presses into dictation actions. Pure and clock-free (times are passed in),
/// so every timing rule is unit-tested.
///
/// Rules (mirroring Wispr Flow's `ptt` / `popo` / `dismiss` behaviour):
/// - **Hold to talk:** press starts recording; releasing after `tapThreshold` stops and transcribes.
/// - **Double-tap to lock (hands-free):** a short tap, then a second press within
///   `doubleTapWindow`, locks recording on. The next press stops and transcribes.
/// - **Single short tap:** treated as accidental; the recording is discarded.
/// - **Esc** cancels any recording. **Another key while holding** cancels too (the user was
///   typing a shortcut with the modifier, not dictating). In locked mode typing is allowed.
public struct HotkeyStateMachine: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case idle
        /// Hotkey is down and recording, since `since` (seconds).
        case holding(since: Double)
        /// A short tap happened; recording continues until `deadline` waiting for a second press.
        case awaitingSecondTap(deadline: Double)
        /// Hands-free recording. `pressHeld` is true while the press that locked it is still down.
        case locked(pressHeld: Bool)
    }

    public enum Event: Sendable, Equatable {
        case press(at: Double)
        case release(at: Double)
        case otherKey(at: Double)
        case escape
        case timeout(at: Double)
    }

    public enum CancelReason: String, Sendable, Equatable {
        case accidentalTap, escape, otherKeyPressed
    }

    public enum Action: Sendable, Equatable {
        case startRecording
        case stopAndTranscribe
        case cancel(CancelReason)
        /// Recording continues hands-free.
        case lock
        /// Deliver `.timeout(at:)` at (or after) this time.
        case scheduleTimeout(at: Double)
    }

    public private(set) var state: State = .idle
    public var tapThreshold: Double
    public var doubleTapWindow: Double

    public init(tapThreshold: Double = 0.25, doubleTapWindow: Double = 0.35) {
        self.tapThreshold = tapThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public var isRecording: Bool { state != .idle }

    @discardableResult
    public mutating func handle(_ event: Event) -> [Action] {
        switch (state, event) {
        // Idle
        case let (.idle, .press(t)):
            state = .holding(since: t)
            return [.startRecording]
        case (.idle, _):
            return []

        // Holding
        case let (.holding(since), .release(t)):
            if t - since >= tapThreshold {
                state = .idle
                return [.stopAndTranscribe]
            }
            let deadline = t + doubleTapWindow
            state = .awaitingSecondTap(deadline: deadline)
            return [.scheduleTimeout(at: deadline)]
        case (.holding, .otherKey):
            state = .idle
            return [.cancel(.otherKeyPressed)]
        case (.holding, .escape):
            state = .idle
            return [.cancel(.escape)]
        case (.holding, .press), (.holding, .timeout):
            return []

        // Waiting for the second tap of a double-tap
        case let (.awaitingSecondTap(deadline), .press(t)):
            if t <= deadline {
                state = .locked(pressHeld: true)
                return [.lock]
            }
            // The timeout hasn't been delivered yet but the window is over: discard, start fresh.
            state = .holding(since: t)
            return [.cancel(.accidentalTap), .startRecording]
        case let (.awaitingSecondTap(deadline), .timeout(t)):
            guard t >= deadline else { return [] }
            state = .idle
            return [.cancel(.accidentalTap)]
        case (.awaitingSecondTap, .otherKey):
            state = .idle
            return [.cancel(.accidentalTap)]
        case (.awaitingSecondTap, .escape):
            state = .idle
            return [.cancel(.escape)]
        case (.awaitingSecondTap, .release):
            return []

        // Hands-free
        case (.locked(pressHeld: true), .release):
            state = .locked(pressHeld: false)
            return []
        case (.locked(pressHeld: false), .press):
            state = .idle
            return [.stopAndTranscribe]
        case (.locked, .escape):
            state = .idle
            return [.cancel(.escape)]
        case (.locked, _):
            return []
        }
    }

    /// Forces the machine back to idle (for example when the app stops a recording itself).
    public mutating func reset() {
        state = .idle
    }
}
