import Foundation
import UtterKit

// utter-bench — measure on-device speech-to-text speed and accuracy.
//
// Usage:
//   utter-bench --engine whisper-large-v3-turbo [--lang auto|en|ar] [--runs 3] [--markdown out.md] file1.wav file2.wav …
//   utter-bench --live …   feeds each file in real time, like a microphone, through live transcription and
//                          measures how long the text takes after the audio ends ("after release").
//
// For each audio file, an optional sibling `<name>.txt` holds the reference transcript used
// to compute word error rate (WER). Engines: whisper-large-v3-turbo, whisper-small, apple-speech.

struct Options {
    var engine: EngineChoice = .whisperLargeTurbo
    var language: String?
    var runs = 3
    var markdownPath: String?
    var files: [URL] = []
    var live = false
    /// Silence added after each file in live mode: the moment between finishing speaking and
    /// releasing the key.
    var releaseLag = 0.3
}

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    func usage() -> Never {
        let engines = EngineChoice.allCases.map(\.rawValue).joined(separator: "|")
        FileHandle.standardError.write(Data("""
        usage: utter-bench --engine \(engines) [--lang auto|en|ar] [--runs N] [--live] [--markdown FILE] AUDIO…

        """.utf8))
        exit(2)
    }
    while !args.isEmpty {
        let arg = args.removeFirst()
        switch arg {
        case "--engine":
            guard let value = args.first, let engine = EngineChoice(rawValue: value) else { usage() }
            options.engine = engine
            args.removeFirst()
        case "--lang":
            guard let value = args.first else { usage() }
            options.language = value == "auto" ? nil : value
            args.removeFirst()
        case "--runs":
            guard let value = args.first, let runs = Int(value), runs > 0 else { usage() }
            options.runs = runs
            args.removeFirst()
        case "--markdown":
            guard let value = args.first else { usage() }
            options.markdownPath = value
            args.removeFirst()
        case "--live":
            options.live = true
        case "--release-lag":
            guard let value = args.first, let lag = Double(value), lag >= 0 else { usage() }
            options.releaseLag = lag
            args.removeFirst()
        case "-h", "--help":
            usage()
        default:
            options.files.append(URL(fileURLWithPath: arg))
        }
    }
    if options.files.isEmpty { usage() }
    return options
}

struct Row {
    var file: String
    var audioSeconds: Double
    var medianSeconds: Double
    var rtf: Double
    var wer: Double?
    var language: String?
    var text: String
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

func format(_ value: Double, _ digits: Int = 2) -> String {
    String(format: "%.\(digits)f", value)
}

let options = parseOptions()
let appleLocale = Locale(identifier: options.language == "ar" ? "ar_SA" : "en_US")
let transcriber = options.engine.makeTranscriber(appleLocale: appleLocale)

print("Engine: \(options.engine.displayName)")
print("Language: \(options.language ?? "auto-detect")   Runs per file: \(options.runs) (+1 warm-up)")

let clock = ContinuousClock()
let loadStart = clock.now
do {
    try await transcriber.prepare { progress in
        let percent = Int(progress * 100)
        FileHandle.standardError.write(Data("\rPreparing model… \(percent)%   ".utf8))
    }
} catch {
    FileHandle.standardError.write(Data("\nFailed to prepare engine: \(error.localizedDescription)\n".utf8))
    exit(1)
}
let loadDuration = loadStart.duration(to: clock.now)
let loadSeconds = Double(loadDuration.components.seconds) + Double(loadDuration.components.attoseconds) / 1e18
FileHandle.standardError.write(Data("\n".utf8))
print("Model ready in \(format(loadSeconds, 1)) s (includes download/compile on first run)\n")

/// Streams `samples` into a live session at real-time speed, then returns the final text and
/// the time from the end of the audio to the text being ready.
func runLive(_ samples: [Float]) async throws -> (text: String, afterRelease: Double, passes: Int?) {
    guard let live = transcriber as? any LiveCapableTranscriber else {
        throw TranscriberError.engineUnavailable("this engine has no live mode")
    }
    let session = try await live.makeLiveSession(language: options.language) { _ in }
    let chunk = Int(utterSampleRate / 10)            // 100 ms, like microphone buffers
    let start = clock.now
    var offset = 0
    while offset < samples.count {
        let end = min(offset + chunk, samples.count)
        session.append(Array(samples[offset..<end]))
        offset = end
        // Keep pace with real time.
        let due = start + .milliseconds(Int(Double(offset) / utterSampleRate * 1000))
        if clock.now < due { try await clock.sleep(until: due) }
    }
    let released = clock.now
    let text = try await session.finish()
    let elapsed = released.duration(to: clock.now)
    let passes = await (session as? WindowedLiveSession)?.passCount()
    return (text, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18, passes)
}

var rows: [Row] = []
for file in options.files where options.live {
    do {
        let samples = try AudioConversion.loadSamples(from: file)
            + Array(repeating: 0, count: Int(options.releaseLag * utterSampleRate))
        _ = try await transcriber.transcribe(samples: samples, language: options.language)          // warm-up
        let batch = try await transcriber.transcribe(samples: samples, language: options.language)
        var timings: [Double] = []
        var last: (text: String, afterRelease: Double, passes: Int?)?
        for _ in 0..<options.runs {
            let run = try await runLive(samples)
            timings.append(run.afterRelease)
            last = run
        }
        guard let last else { continue }
        let referenceURL = file.deletingPathExtension().appendingPathExtension("txt")
        let reference = try? String(contentsOf: referenceURL, encoding: .utf8)
        let wer = reference.map { WordErrorRate.compute(reference: $0, hypothesis: last.text) }
        let row = Row(file: file.lastPathComponent, audioSeconds: batch.audioSeconds, medianSeconds: median(timings),
                      rtf: batch.processingSeconds, wer: wer, language: batch.language, text: last.text)
        rows.append(row)
        print("\(row.file)  audio \(format(row.audioSeconds, 1)) s  →  live: ready \(format(row.medianSeconds)) s after release  (batch: \(format(batch.processingSeconds)) s)  passes \(last.passes.map(String.init) ?? "n/a")  WER \(row.wer.map { format($0 * 100, 1) + "%" } ?? "n/a")")
        print("   “\(row.text)”\n")
    } catch {
        print("\(file.lastPathComponent): ERROR \(error.localizedDescription)\n")
    }
}

for file in options.files where !options.live {
    do {
        let samples = try AudioConversion.loadSamples(from: file)
        // Warm-up run so one-time graph setup isn't counted.
        _ = try await transcriber.transcribe(samples: samples, language: options.language)
        var timings: [Double] = []
        var last: TranscriptionResult?
        for _ in 0..<options.runs {
            let result = try await transcriber.transcribe(samples: samples, language: options.language)
            timings.append(result.processingSeconds)
            last = result
        }
        guard let last else { continue }
        let referenceURL = file.deletingPathExtension().appendingPathExtension("txt")
        let reference = try? String(contentsOf: referenceURL, encoding: .utf8)
        let wer = reference.map { WordErrorRate.compute(reference: $0, hypothesis: last.text) }
        let row = Row(
            file: file.lastPathComponent,
            audioSeconds: last.audioSeconds,
            medianSeconds: median(timings),
            rtf: median(timings) / max(last.audioSeconds, 0.001),
            wer: wer,
            language: last.language,
            text: last.text
        )
        rows.append(row)
        print("\(row.file)  audio \(format(row.audioSeconds, 1)) s  →  \(format(row.medianSeconds)) s  (RTF \(format(row.rtf, 3)))  WER \(row.wer.map { format($0 * 100, 1) + "%" } ?? "n/a")  [\(row.language ?? "?")]")
        print("   “\(row.text)”\n")
    } catch {
        print("\(file.lastPathComponent): ERROR \(error.localizedDescription)\n")
    }
}

if let path = options.markdownPath, options.live {
    var md = "### Live: \(options.engine.displayName)\n\n"
    md += "Language: \(options.language ?? "auto-detect") · audio fed in real time, then \(format(options.releaseLag, 1)) s of silence before release · median of \(options.runs) runs\n\n"
    md += "| File | Audio (s) | Live: ready after release (s) | Batch: ready after release (s) | WER (live) | Output |\n|---|---:|---:|---:|---:|---|\n"
    for row in rows {
        let text = row.text.replacingOccurrences(of: "|", with: "\\|")
        md += "| \(row.file) | \(format(row.audioSeconds, 1)) | \(format(row.medianSeconds)) | \(format(row.rtf)) | \(row.wer.map { format($0 * 100, 1) + "%" } ?? "n/a") | \(text) |\n"
    }
    md += "\n"
    let url = URL(fileURLWithPath: path)
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile(); handle.write(Data(md.utf8)); try? handle.close()
    } else {
        try? md.write(to: url, atomically: true, encoding: .utf8)
    }
    print("Appended results to \(path)")
} else if let path = options.markdownPath {
    var md = "### \(options.engine.displayName)\n\n"
    md += "Language: \(options.language ?? "auto-detect") · model ready in \(format(loadSeconds, 1)) s · median of \(options.runs) runs after 1 warm-up\n\n"
    md += "| File | Audio (s) | Transcribe (s) | RTF | WER | Lang | Output |\n|---|---:|---:|---:|---:|---|---|\n"
    for row in rows {
        let text = row.text.replacingOccurrences(of: "|", with: "\\|")
        md += "| \(row.file) | \(format(row.audioSeconds, 1)) | \(format(row.medianSeconds)) | \(format(row.rtf, 3)) | \(row.wer.map { format($0 * 100, 1) + "%" } ?? "n/a") | \(row.language ?? "?") | \(text) |\n"
    }
    md += "\n"
    let url = URL(fileURLWithPath: path)
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(Data(md.utf8))
        try? handle.close()
    } else {
        try? md.write(to: url, atomically: true, encoding: .utf8)
    }
    print("Appended results to \(path)")
}
