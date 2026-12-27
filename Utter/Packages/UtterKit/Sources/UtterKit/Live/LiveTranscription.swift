import Foundation

// Live transcription: text is produced while you speak, so on release only a little work is left.

/// What the overlay shows while you speak.
public struct LivePreview: Sendable, Equatable {
    /// Text that will not change any more.
    public var confirmed: String
    /// The engine's current guess for the most recent words; may still change.
    public var tentative: String

    public init(confirmed: String = "", tentative: String = "") {
        self.confirmed = confirmed
        self.tentative = tentative
    }

    public var isEmpty: Bool { confirmed.isEmpty && tentative.isEmpty }
}

/// A transcription that runs while audio is still arriving.
public protocol LiveTranscriptionSession: Sendable {
    /// Feeds 16 kHz mono samples as they are recorded. Safe to call from the audio thread.
    func append(_ samples: [Float])
    /// No more audio is coming: returns the final text.
    func finish() async throws -> String
    /// Abandons the session (for example when the user pressed Esc).
    func cancel() async
}

/// An engine that can transcribe while you speak.
public protocol LiveCapableTranscriber: Transcriber {
    func makeLiveSession(
        language: String?,
        onPreview: @escaping @Sendable (LivePreview) -> Void
    ) async throws -> any LiveTranscriptionSession
}

/// Joins pieces of transcript with single spaces.
func joinTranscript(_ parts: [String]) -> String {
    parts
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
}

/// Buffers recorded samples until a live session is ready, then forwards them to it.
///
/// Recording starts immediately when the hotkey is pressed, but creating a live session can
/// take a moment; the relay makes sure no audio from that gap is lost or duplicated.
public final class LiveSampleRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var pending: [Float] = []
    private var session: (any LiveTranscriptionSession)?

    public init() {}

    /// Starts buffering for a new recording.
    public func begin() {
        lock.lock(); defer { lock.unlock() }
        active = true
        pending.removeAll(keepingCapacity: true)
        session = nil
    }

    /// Hands everything buffered so far to `session` and forwards new audio to it from now on.
    public func attach(_ session: any LiveTranscriptionSession) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        if !pending.isEmpty {
            session.append(pending)
            pending.removeAll(keepingCapacity: false)
        }
        self.session = session
    }

    /// Called from the audio thread with each converted chunk.
    public func push(_ samples: [Float]) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        if let session {
            session.append(samples)
        } else {
            pending.append(contentsOf: samples)
        }
    }

    /// Stops forwarding and drops anything buffered.
    public func end() {
        lock.lock(); defer { lock.unlock() }
        active = false
        pending.removeAll(keepingCapacity: false)
        session = nil
    }
}
