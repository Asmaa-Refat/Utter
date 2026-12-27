import SwiftUI
import UtterKit

/// M2 test window: pick an engine and language, record, and see the text plus timings.
struct TranscriptionTestView: View {
    @Environment(TranscriptionTestModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 16) {
            Form {
                Picker("Engine", selection: $model.engine) {
                    ForEach(EngineChoice.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Language", selection: $model.language) {
                    ForEach(LanguageChoice.allCases) { Text($0.title).tag($0) }
                }
                if model.engine == .appleSpeech && model.language == .auto {
                    Text("Apple's engine can't auto-detect; it will use English.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(model.phase == .recording || model.phase == .transcribing)

            controls

            Divider()

            if model.entries.isEmpty {
                ContentUnavailableView(
                    "No transcriptions yet",
                    systemImage: "waveform",
                    description: Text("Load the engine, press Record, speak, then press Stop.")
                )
                .frame(maxHeight: .infinity)
            } else {
                List(model.entries) { entry in
                    EntryRow(entry: entry)
                }
                .listStyle(.inset)
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 560)
        .onAppear { NSApp.activate() }
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 14) {
            switch model.phase {
            case .idle, .failed:
                Button {
                    Task { await model.prepareEngine() }
                } label: {
                    Label(model.isEngineReady ? "Engine loaded" : "Load engine", systemImage: "arrow.down.circle")
                }
                .controlSize(.large)
                if case let .failed(message) = model.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
                if model.isEngineReady { recordButton }

            case .preparing:
                if let progress = model.loadProgress, progress < 1 {
                    ProgressView(value: progress) {
                        Text("Downloading model… \(Int(progress * 100))%")
                    }
                } else {
                    ProgressView().controlSize(.small)
                    Text("Loading model (the first load compiles it for this Mac and can take a minute)…")
                        .foregroundStyle(.secondary)
                }

            case .ready:
                recordButton
                Text("Engine ready.").foregroundStyle(.secondary)

            case .recording:
                Button(role: .destructive) {
                    Task { await model.stopAndTranscribe() }
                } label: {
                    Label("Stop", systemImage: "stop.circle.fill")
                }
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])
                LevelMeter(level: model.level)
                if let started = model.recordingStartedAt {
                    TimelineView(.periodic(from: started, by: 0.1)) { context in
                        Text(String(format: "%.1f s", context.date.timeIntervalSince(started)))
                            .monospacedDigit()
                    }
                }
                Button("Cancel") { model.cancelRecording() }
                    .keyboardShortcut(.cancelAction)

            case .transcribing:
                ProgressView().controlSize(.small)
                Text("Transcribing…")
            }
            Spacer()
        }
        .frame(minHeight: 36)
    }

    private var recordButton: some View {
        Button {
            model.startRecording()
        } label: {
            Label("Record", systemImage: "record.circle")
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.space, modifiers: [])
    }
}

private struct EntryRow: View {
    let entry: TranscriptionTestModel.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.result.text.isEmpty ? "(no speech detected)" : entry.result.text)
                .textSelection(.enabled)
                .font(.body)
            HStack(spacing: 12) {
                Text(entry.engine)
                Text(String(format: "audio %.1f s", entry.result.audioSeconds))
                Text(String(format: "transcribed in %.2f s", entry.result.processingSeconds))
                Text(String(format: "RTF %.3f", entry.result.realTimeFactor))
                if let lang = entry.result.language { Text("lang: \(lang)") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Simple horizontal level meter fed with RMS values.
private struct LevelMeter: View {
    let level: Float

    var body: some View {
        // Map RMS to 0…1 on a dB scale (-60 dB … 0 dB).
        let db = 20 * log10(max(Double(level), 1e-6))
        let fraction = min(max((db + 60) / 60, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.green.gradient).frame(width: geo.size.width * fraction)
            }
        }
        .frame(width: 140, height: 8)
        .animation(.linear(duration: 0.08), value: fraction)
    }
}
