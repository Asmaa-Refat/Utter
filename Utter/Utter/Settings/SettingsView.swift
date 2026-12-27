import SwiftUI
import UtterKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DictationController.self) private var dictation
    @Environment(EngineStore.self) private var engines

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Dictation") {
                Picker("Hold to talk", selection: $settings.hotkey) {
                    ForEach(HotkeyKey.allCases) { Text($0.title).tag($0) }
                }
                if settings.hotkey == .fn {
                    Text("Set System Settings → Keyboard → “Press 🌐 key to” → Do Nothing, otherwise the Globe key also opens the emoji picker.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Hold the key and speak, release to type. Double-tap to keep listening hands-free; tap again to finish. Esc cancels.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Speech recognition") {
                Picker("Engine", selection: $settings.engine) {
                    ForEach(EngineChoice.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Language", selection: $settings.language) {
                    ForEach(LanguageChoice.allCases) { Text($0.title).tag($0) }
                }
                if settings.engine == .appleSpeech && settings.language != .english {
                    Text("Apple's engine supports English but not Arabic, and can't auto-detect.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Toggle("Live transcription while speaking", isOn: $settings.liveTranscription)
                Text("Transcribes in the background while you talk, so the text is ready sooner when you release. Uses the Neural Engine while you speak.")
                    .font(.caption).foregroundStyle(.secondary)
                EngineStatus(engine: settings.engine)
            }

            Section("Behavior") {
                Toggle("Play sounds", isOn: $settings.playSounds)
                Toggle("Restore my clipboard after pasting", isOn: $settings.restoreClipboard)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: settings.hotkey) { dictation.settingsChanged() }
        .onChange(of: settings.engine) { dictation.settingsChanged() }
        .onAppear { NSApp.activate() }
    }
}

private struct EngineStatus: View {
    @Environment(EngineStore.self) private var engines
    let engine: EngineChoice

    var body: some View {
        HStack(spacing: 8) {
            if engines.ready.contains(engine) {
                Label("Loaded and ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let error = engines.loadErrors[engine] {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if let progress = engines.loadProgress[engine], progress < 1 {
                ProgressView(value: progress)
                Text("Downloading \(Int(progress * 100))%").monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
                Text("Loading model…").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}
