import Foundation
import Observation
import UtterKit

/// Drives the "record → transcribe" test window. Engines come from the shared `EngineStore`.
@MainActor
@Observable
final class TranscriptionTestModel {
    enum Phase: Equatable {
        case idle
        case preparing
        case ready
        case recording
        case transcribing
        case failed(String)
    }

    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let engine: String
        let result: TranscriptionResult
    }

    var engine: EngineChoice = .whisperLargeTurbo {
        didSet { if engine != oldValue { phase = engines.ready.contains(engine) ? .ready : .idle } }
    }
    var language: LanguageChoice = .auto
    private(set) var phase: Phase = .idle
    private(set) var level: Float = 0
    private(set) var entries: [Entry] = []
    private(set) var recordingStartedAt: Date?

    let engines: EngineStore
    @ObservationIgnored private let recorder = AudioRecorder()

    init(engines: EngineStore, engine: EngineChoice) {
        self.engines = engines
        self.engine = engine
        if engines.ready.contains(engine) { phase = .ready }
        recorder.onLevel = { [weak self] rms in
            Task { @MainActor in self?.level = rms }
        }
    }

    var isEngineReady: Bool { engines.ready.contains(engine) }
    var loadProgress: Double? { engines.loadProgress[engine] }

    func prepareEngine() async {
        let choice = engine
        phase = .preparing
        do {
            try await engines.prepare(choice)
            if engine == choice { phase = .ready }
        } catch {
            if engine == choice { phase = .failed(error.localizedDescription) }
        }
    }

    func startRecording() {
        guard isEngineReady else { return }
        do {
            try recorder.start()
            recordingStartedAt = Date()
            phase = .recording
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func stopAndTranscribe() async {
        guard phase == .recording else { return }
        let samples = recorder.stop()
        recordingStartedAt = nil
        level = 0
        guard samples.count > Int(utterSampleRate * 0.3) else {
            phase = .failed("Recording was too short. Hold for at least half a second.")
            return
        }
        phase = .transcribing
        let choice = engine
        do {
            let result = try await engines.transcriber(for: choice).transcribe(samples: samples, language: language.code)
            entries.insert(Entry(engine: choice.displayName, result: result), at: 0)
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func cancelRecording() {
        recorder.stop()
        recordingStartedAt = nil
        level = 0
        phase = isEngineReady ? .ready : .idle
    }
}
