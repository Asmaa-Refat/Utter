import Foundation
import Observation
import UtterKit

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var hotkey: HotkeyKey {
        didSet { defaults.set(hotkey.rawValue, forKey: Keys.hotkey) }
    }
    var engine: EngineChoice {
        didSet { defaults.set(engine.rawValue, forKey: Keys.engine) }
    }
    var language: LanguageChoice {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }
    var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Keys.playSounds) }
    }
    var restoreClipboard: Bool {
        didSet { defaults.set(restoreClipboard, forKey: Keys.restoreClipboard) }
    }
    /// Transcribe while speaking, so text is ready sooner after release.
    var liveTranscription: Bool {
        didSet { defaults.set(liveTranscription, forKey: Keys.liveTranscription) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hotkey = defaults.string(forKey: Keys.hotkey).flatMap(HotkeyKey.init) ?? .rightOption
        engine = defaults.string(forKey: Keys.engine).flatMap(EngineChoice.init) ?? .whisperLargeTurbo
        language = defaults.string(forKey: Keys.language).flatMap(LanguageChoice.init) ?? .auto
        playSounds = defaults.object(forKey: Keys.playSounds) as? Bool ?? true
        restoreClipboard = defaults.object(forKey: Keys.restoreClipboard) as? Bool ?? true
        liveTranscription = defaults.object(forKey: Keys.liveTranscription) as? Bool ?? true
    }

    private enum Keys {
        static let hotkey = "hotkey"
        static let engine = "engine"
        static let language = "language"
        static let playSounds = "playSounds"
        static let restoreClipboard = "restoreClipboard"
        static let liveTranscription = "liveTranscription"
    }
}

/// Language choices. `nil` code = auto-detect (Whisper only).
enum LanguageChoice: String, CaseIterable, Identifiable {
    case auto, english, arabic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Auto-detect"
        case .english: "English"
        case .arabic: "Arabic"
        }
    }

    var code: String? {
        switch self {
        case .auto: nil
        case .english: "en"
        case .arabic: "ar"
        }
    }
}
