import SwiftUI
import UtterKit

enum WindowID {
    static let setup = "setup"
    static let transcriptionTest = "transcription-test"
}

/// Utter lives in the menu bar (LSUIElement = YES, no Dock icon).
@main
struct UtterApp: App {
    @State private var permissions: PermissionsModel
    @State private var settings: AppSettings
    @State private var engines: EngineStore
    @State private var dictation: DictationController
    @State private var transcriptionTest: TranscriptionTestModel

    /// Captured once at launch: show setup automatically only when something is missing.
    private let needsSetupAtLaunch: Bool

    init() {
        let permissions = PermissionsModel()
        let settings = AppSettings()
        let engines = EngineStore()
        let dictation = DictationController(settings: settings, engines: engines)
        _permissions = State(initialValue: permissions)
        _settings = State(initialValue: settings)
        _engines = State(initialValue: engines)
        _dictation = State(initialValue: dictation)
        _transcriptionTest = State(initialValue: TranscriptionTestModel(engines: engines, engine: settings.engine))
        needsSetupAtLaunch = !permissions.allGranted
        dictation.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environment(permissions)
                .environment(settings)
                .environment(engines)
                .environment(dictation)
        } label: {
            // The Utter glyph; dimmed while listening or transcribing (the overlay shows details).
            Image("MenuBarIcon")
                .renderingMode(.template)
                .opacity(dictation.phase == .idle ? 1 : 0.55)
        }
        .menuBarExtraStyle(.menu)

        Window("Set up Utter", id: WindowID.setup) {
            SetupView()
                .environment(permissions)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(needsSetupAtLaunch ? .presented : .suppressed)

        Window("Transcription Test", id: WindowID.transcriptionTest) {
            TranscriptionTestView()
                .environment(transcriptionTest)
        }
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(engines)
                .environment(dictation)
        }
    }
}

private struct MenuContent: View {
    @Environment(PermissionsModel.self) private var permissions
    @Environment(AppSettings.self) private var settings
    @Environment(EngineStore.self) private var engines
    @Environment(DictationController.self) private var dictation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusLine)
        if let last = dictation.lastTranscript {
            Divider()
            Text("Last: \(last.prefix(48))\(last.count > 48 ? "…" : "")")
            Button("Copy Last Transcript") { dictation.copyLastTranscript() }
            Button("Paste Last Transcript") { dictation.pasteLastTranscript() }
        }
        Divider()
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")
        Button("Transcription Test…") {
            openWindow(id: WindowID.transcriptionTest)
            NSApp.activate()
        }
        Button(permissions.allGranted ? "Permissions…" : "Finish Setup…") {
            openWindow(id: WindowID.setup)
            NSApp.activate()
        }
        Divider()
        Button("Quit Utter") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        switch dictation.phase {
        case .recording(locked: true): return "Listening (hands-free) — tap \(settings.hotkey.title) to finish"
        case .recording: return "Listening…"
        case .transcribing: return "Transcribing…"
        case .idle: break
        }
        if !dictation.hotkeyActive { return "Grant Input Monitoring to use the hotkey" }
        if let progress = engines.loadProgress[settings.engine], progress < 1, !engines.ready.contains(settings.engine) {
            return "Downloading speech model… \(Int(progress * 100))%"
        }
        if engines.loadErrors[settings.engine] != nil { return "Speech model failed to load — see Settings" }
        if !engines.ready.contains(settings.engine) { return "Loading speech model…" }
        return "Ready — hold \(settings.hotkey.title) to dictate"
    }
}
