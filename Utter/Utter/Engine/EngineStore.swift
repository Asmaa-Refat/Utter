import Foundation
import Observation
import UtterKit

/// One shared cache of speech engines, so dictation and the test window never load
/// the same (large) model twice. Loading is de-duplicated per engine.
@MainActor
@Observable
final class EngineStore {
    private(set) var ready: Set<EngineChoice> = []
    private(set) var loadProgress: [EngineChoice: Double] = [:]
    private(set) var loadErrors: [EngineChoice: String] = [:]

    @ObservationIgnored private var transcribers: [EngineChoice: any Transcriber] = [:]
    @ObservationIgnored private var loadTasks: [EngineChoice: Task<Void, Error>] = [:]

    func isLoading(_ engine: EngineChoice) -> Bool {
        loadTasks[engine] != nil && !ready.contains(engine)
    }

    func transcriber(for engine: EngineChoice) -> any Transcriber {
        if let existing = transcribers[engine] { return existing }
        let created = engine.makeTranscriber()
        transcribers[engine] = created
        return created
    }

    /// Downloads/loads the engine; concurrent callers share one load.
    func prepare(_ engine: EngineChoice) async throws {
        if ready.contains(engine) { return }
        if let running = loadTasks[engine] {
            try await running.value
            return
        }
        let transcriber = transcriber(for: engine)
        loadErrors[engine] = nil
        loadProgress[engine] = nil
        let task = Task {
            try await transcriber.prepare { progress in
                Task { @MainActor [weak self] in self?.loadProgress[engine] = progress }
            }
        }
        loadTasks[engine] = task
        do {
            try await task.value
            ready.insert(engine)
        } catch {
            loadTasks[engine] = nil
            loadErrors[engine] = error.localizedDescription
            throw error
        }
    }

    /// Frees memory used by engines other than `keep`.
    func unloadAll(except keep: Set<EngineChoice>) {
        for engine in EngineChoice.allCases where !keep.contains(engine) {
            loadTasks[engine]?.cancel()
            loadTasks[engine] = nil
            transcribers[engine] = nil
            ready.remove(engine)
            loadProgress[engine] = nil
        }
    }
}
