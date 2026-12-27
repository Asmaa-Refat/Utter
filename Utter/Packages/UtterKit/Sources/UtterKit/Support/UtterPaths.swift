import Foundation

/// File locations shared by the app and the command-line tools.
public enum UtterPaths {
    /// `~/Library/Application Support/Utter`
    public static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Utter", directoryHint: .isDirectory)
    }

    /// Where downloaded Whisper models live: `~/Library/Application Support/Utter/Models`
    public static var modelsDirectory: URL {
        applicationSupport.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Creates a directory (and parents) if it does not exist yet.
    @discardableResult
    public static func ensureDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
