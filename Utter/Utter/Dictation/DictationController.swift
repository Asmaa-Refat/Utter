import AppKit
import AVFoundation
import Observation
import os
import UtterKit

private let log = Logger(subsystem: "com.utter.Utter", category: "dictation")

/// The heart of Utter: hotkey → record → transcribe → paste.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case recording(locked: Bool)
        case transcribing
    }

    private(set) var phase: Phase = .idle
    private(set) var hotkeyActive = false
    private(set) var lastTranscript: String?
    private(set) var lastError: String?

    let settings: AppSettings
    let engines: EngineStore

    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let inserter = TextInserter()
    @ObservationIgnored private let overlay = OverlayController()
    @ObservationIgnored private let monitor: HotkeyMonitor
    @ObservationIgnored private var machine = HotkeyStateMachine()
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var hotkeyRetryTask: Task<Void, Never>?
    /// Live transcription for the current recording, if enabled and available.
    @ObservationIgnored private let liveRelay = LiveSampleRelay()
    @ObservationIgnored private var liveSessionTask: Task<any LiveTranscriptionSession, Error>?

    init(settings: AppSettings, engines: EngineStore) {
        self.settings = settings
        self.engines = engines
        self.monitor = HotkeyMonitor(key: settings.hotkey)

        monitor.onEvent = { [weak self] event in self?.handle(event) }
        recorder.onLevel = { [weak self] rms in
            Task { @MainActor in self?.overlay.model.push(rms: rms) }
        }
        recorder.onSamples = { [liveRelay] chunk in liveRelay.push(chunk) }
    }

    /// Call once at launch: preloads the speech model and starts listening for the hotkey.
    func start() {
        preloadEngine()
        startHotkey()
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            recorder.prewarm()
        }
    }

    /// Re-applies settings after the user changes them.
    func settingsChanged() {
        if monitor.key != settings.hotkey {
            monitor.key = settings.hotkey
            machine.reset()
        }
        engines.unloadAll(except: [settings.engine])
        preloadEngine()
    }

    func preloadEngine() {
        let engine = settings.engine
        Task {
            let started = ContinuousClock.now
            do {
                try await engines.prepare(engine)
                let seconds = Double((ContinuousClock.now - started).components.seconds)
                log.notice("Speech engine ready: \(engine.rawValue, privacy: .public) (loaded in \(Int(seconds), privacy: .public)s)")
            } catch {
                log.error("Speech engine failed to load: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func copyLastTranscript() {
        guard let lastTranscript else { return }
        inserter.copyToClipboard(lastTranscript)
    }

    func pasteLastTranscript() {
        guard let lastTranscript else { return }
        Task { _ = await inserter.insert(lastTranscript, restoreClipboard: settings.restoreClipboard) }
    }

    // MARK: - Hotkey

    private func startHotkey() {
        hotkeyActive = monitor.start()
        log.notice("Hotkey listener \(self.hotkeyActive ? "started" : "waiting for Input Monitoring", privacy: .public) (key: \(self.settings.hotkey.rawValue, privacy: .public))")
        guard !hotkeyActive else { return }
        // Input Monitoring not granted yet: keep retrying quietly until it is.
        hotkeyRetryTask?.cancel()
        hotkeyRetryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if self.monitor.start() {
                    self.hotkeyActive = true
                    log.notice("Hotkey listener started after permission was granted")
                    return
                }
            }
        }
    }

    private func handle(_ event: HotkeyStateMachine.Event) {
        for action in machine.handle(event) {
            perform(action)
        }
    }

    private func perform(_ action: HotkeyStateMachine.Action) {
        switch action {
        case .startRecording:
            beginRecording()
        case .lock:
            phase = .recording(locked: true)
            overlay.show(.listening(locked: true))
        case let .scheduleTimeout(deadline):
            timeoutTask?.cancel()
            let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.handle(.timeout(at: ProcessInfo.processInfo.systemUptime))
            }
        case .stopAndTranscribe:
            timeoutTask?.cancel()
            Task { await finishRecording() }
        case .cancel:
            timeoutTask?.cancel()
            recorder.stop()
            cancelLiveSession()
            phase = .idle
            overlay.hide()
        }
    }

    // MARK: - Recording and transcription

    private func beginRecording() {
        let live = startLiveSessionIfPossible()
        do {
            try recorder.start()
        } catch {
            if live { cancelLiveSession() }
            machine.reset()
            fail("Microphone unavailable: \(error.localizedDescription)")
            return
        }
        phase = .recording(locked: false)
        overlay.model.resetLevels()
        overlay.show(.listening(locked: false))
        Sounds.play(.start, enabled: settings.playSounds)
    }

    private func finishRecording() async {
        let releasedAt = ContinuousClock.now
        let samples = recorder.stop()
        let liveSession = liveSessionTask
        liveSessionTask = nil
        liveRelay.end()
        guard SpeechGate.containsSpeech(samples) else {
            if let liveSession { Task { try? await liveSession.value.cancel() } }
            phase = .idle
            overlay.flash("No speech heard", isError: true, for: .seconds(1.2))
            return
        }

        let engine = settings.engine
        phase = .transcribing
        do {
            if !engines.ready.contains(engine) {
                // Model still loading: say so instead of a misleading "Transcribing…".
                log.notice("Dictation waiting for the speech model to finish loading")
                overlay.show(.loadingModel)
                try await engines.prepare(engine)
            }
            overlay.show(.transcribing)
            let text = try await transcribe(samples, engine: engine, liveSession: liveSession, releasedAt: releasedAt)
            guard !text.isEmpty else {
                phase = .idle
                overlay.flash("No speech recognized", isError: true, for: .seconds(1.2))
                return
            }
            lastTranscript = text
            lastError = nil

            await monitor.waitForRelease()
            let outcome = await inserter.insert(text, restoreClipboard: settings.restoreClipboard)
            log.notice("Insert outcome: \(String(describing: outcome), privacy: .public)")
            phase = .idle
            switch outcome {
            case .pasted:
                overlay.hide()
                Sounds.play(.done, enabled: settings.playSounds)
            case .copiedOnly:
                overlay.flash("Copied — grant Accessibility to paste", isError: true, for: .seconds(3))
            case .blockedSecureInput:
                overlay.flash("Can't type into password fields", isError: true, for: .seconds(2.5))
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Final text for a recording: from the live session when there is one, otherwise (or if
    /// live transcription fails) by transcribing the whole recording.
    private func transcribe(
        _ samples: [Float],
        engine: EngineChoice,
        liveSession: Task<any LiveTranscriptionSession, Error>?,
        releasedAt: ContinuousClock.Instant
    ) async throws -> String {
        let audioSeconds = String(format: "%.1f", Double(samples.count) / utterSampleRate)
        if let liveSession {
            do {
                let text = try await liveSession.value.finish().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    log.notice("Live: \(audioSeconds, privacy: .public)s of audio, text ready \(Self.secondsSince(releasedAt), privacy: .public)s after release")
                    return text
                }
                log.notice("Live transcription returned no text; transcribing the whole recording")
            } catch {
                log.error("Live transcription failed (\(error.localizedDescription, privacy: .public)); transcribing the whole recording")
            }
        }
        let result = try await engines.transcriber(for: engine)
            .transcribe(samples: samples, language: settings.language.code)
        log.notice("Batch: \(audioSeconds, privacy: .public)s of audio, text ready \(Self.secondsSince(releasedAt), privacy: .public)s after release (engine \(String(format: "%.2f", result.processingSeconds), privacy: .public)s)")
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts a live session for this recording when enabled and the engine is loaded.
    /// Audio recorded before the session is ready is buffered by the relay.
    private func startLiveSessionIfPossible() -> Bool {
        liveSessionTask = nil
        liveRelay.end()
        let engine = settings.engine
        guard settings.liveTranscription,
              engines.ready.contains(engine),
              let live = engines.transcriber(for: engine) as? any LiveCapableTranscriber
        else { return false }

        liveRelay.begin()
        let relay = liveRelay
        let language = settings.language.code
        liveSessionTask = Task {
            // Words aren't shown while speaking; live mode is only used to finish sooner.
            let session = try await live.makeLiveSession(language: language) { _ in }
            relay.attach(session)
            return session
        }
        return true
    }

    private func cancelLiveSession() {
        liveRelay.end()
        if let task = liveSessionTask {
            Task { try? await task.value.cancel() }
        }
        liveSessionTask = nil
    }

    private static func secondsSince(_ instant: ContinuousClock.Instant) -> String {
        let elapsed = ContinuousClock.now - instant
        return String(format: "%.2f", Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    private func fail(_ message: String) {
        phase = .idle
        lastError = message
        overlay.flash(message, isError: true, for: .seconds(3))
        Sounds.play(.error, enabled: settings.playSounds)
    }
}

/// Short system sounds for start / done / error.
enum Sounds {
    enum Cue { case start, done, error }

    static func play(_ cue: Cue, enabled: Bool) {
        guard enabled else { return }
        let name = switch cue {
        case .start: "Tink"
        case .done: "Pop"
        case .error: "Basso"
        }
        NSSound(named: name)?.play()
    }
}
