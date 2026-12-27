# M2 speech-engine benchmark

*Measured 2026-11-14 on an Apple M2 Pro, 16 GB RAM, macOS 26.6.2, with `Utter/scripts/bench.sh`. The raw output is in [`benchmarks-raw.md`](benchmarks-raw.md).*

## Results (English)

Transcription time is the median of 3 runs after 1 warm-up. RTF (real-time factor) = processing time ÷ audio length; lower is faster.

| Engine | 3.3 s clip | 9.5 s clip | 27.5 s clip | WER (all clips) | First-time setup | Later model load | Arabic |
|---|---:|---:|---:|---:|---:|---:|---|
| **Whisper large-v3 turbo** (632 MB) | 0.55 s | **0.83 s** | 1.58 s | 0% / 0% / 0% | ~6.8 min (download + Core ML compile, once) | ~7 s | ✅ supported |
| Whisper small (~480 MB) | 0.25 s | 0.56 s | 1.39 s | 0% / 0% / 0% | ~3.1 min (once) | ~5 s | ✅ supported (weaker) |
| Apple on-device speech (built in) | 0.10 s | 0.20 s | 0.46 s | 0% / 0% / 2.2% | ~7 s (system language asset) | instant | ❌ **not supported** |

- Auto-detecting the language costs nothing measurable with Whisper (turbo: 0.83 s vs 0.83 s on the 9.5 s clip), and it detected English correctly every time.
- Apple's engine is about 4× faster than Whisper turbo, but made real mistakes on the long clip: "from one. 2%" instead of "1.2%", and "Riyad" instead of "Riyadh". Whisper turbo and small were word-perfect, including numbers and percentages.
- `SpeechTranscriber.supportedLocales` lists 30 locales on this Mac, and **none of them is Arabic**.

## Decision

**Default engine: Whisper large-v3 turbo, with automatic language detection.**
- It meets the plan's target (under ~1 s from release to text for a 10 s utterance): 0.83 s.
- It's the only tested engine with both strong English and Arabic support.
- Whisper small stays as a lower-memory/faster option. Apple's engine stays as a near-instant option for English-only users.
- The ~7 s model load happens once at app launch (prewarm), not per dictation.

## Caveats
- The clips are **macOS text-to-speech**, which is cleaner than a real voice in a real room. Expect real-world WER to be higher, especially for Whisper small and Apple's engine.
- **Arabic hasn't been measured yet**: no Arabic text-to-speech voice is installed. To measure it, record clips as `Utter/bench-audio/ar_<name>.wav` (or `.m4a`) with matching `.txt` transcripts, and run `Utter/scripts/bench.sh`. You can also try Arabic live in the app's *Transcription Test* window.
- WER compares lowercased words with punctuation removed. Number formatting counts ("2.4" vs "two point four"), so the references use the written form a dictation app should produce.

## Live transcription (2026-11-15)

Each clip was fed in real time, like a microphone, followed by 0.3 s of silence (the moment between finishing speaking and releasing the key). "Ready after release" is how long until the final text exists. Median of 3 runs on an M2 Pro, Release build, auto-detect language for Whisper.

| Clip | Whisper turbo: batch | Whisper turbo: live | Apple (en): batch | Apple (en): live |
|---|---:|---:|---:|---:|
| 3.6 s | 0.55 s | 0.56 s | 0.29 s | 0.10 s |
| 9.8 s | 0.82 s | 0.86 s | 0.23 s | 0.15 s |
| 27.8 s | 1.54 s | 0.96 s | 0.45 s | 0.13 s |

Accuracy was unchanged (0% WER on all three clips for Whisper live).

**Why Whisper live doesn't help short clips:** every Whisper pass costs about 0.45 s of fixed encoder time, even for one second of audio. Speech usually continues past the start of the last live pass, so one more pass is needed after release, and that pass costs as much as batch mode for a short clip. Live mode stops long dictations from getting slower, and shows words while you speak. Apple's engine streams natively, so it is close to instant.
