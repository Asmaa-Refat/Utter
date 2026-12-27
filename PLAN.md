# Utter — a free, on-device dictation app for macOS

*App name: Utter ("to say out loud"). Plan written 2026-11-14. Progress: M0–M5 done (see `Utter/README.md`).*

Hold a hotkey, speak, release, and the text appears in whatever app you're typing in. That's Wispr Flow's core dictation feature. Utter rebuilds it as our own native Mac app. Speech recognition and text cleanup run **entirely on your Mac**, so there's no subscription, no account, and no audio leaving the machine.

**Ground rules**
- Utter is our own code. It reuses no Wispr code, assets, branding or servers.
- We copy the *behavior*, which is standard macOS technique (event taps, the Accessibility API, clipboard paste), not their implementation.
- It never calls Wispr's backend. That would be using their paid service without paying, and it would also break the moment they change anything.

---

## 1. What we learned from the installed Wispr Flow (v1.6.1483)

This comes from static analysis of `app.asar` and the native helper's imported APIs. Nothing was launched.

| Stage | How Wispr Flow does it | What Utter does instead |
|---|---|---|
| App shell | An Electron app (~140 MB of JavaScript) plus a native Swift helper, talking over JSON pipes with 105 message types | **One native Swift app.** No Electron, no IPC between processes. |
| Hotkey | Swift helper: `CGEventTapCreate` for keys, `IOHIDManager` as a hardware fallback for fn. Electron runs the shortcut logic: `ptt` (hold), `popo` (locked hands-free), `command`, `dismiss`, `paste_last_text` | `CGEventTap` listening for key and modifier changes. Same hold / double-tap-to-lock / Esc-to-cancel logic, in Swift. |
| Audio capture | Hidden Chromium window: `getUserMedia` at 16 kHz, an AudioWorklet producing 40 ms chunks, 16-bit PCM or Opus | `AVAudioEngine` input tap converted to 16 kHz mono Float32 in memory |
| Context | The helper reads the focused app, the text before/after the cursor, the selection and nearby text via `AXUIElement`. A `screenshot` field also exists. | `AXUIElement` reads of the app name and the text around the cursor. **No screenshots.** |
| Transcription | **Cloud:** a two-way gRPC stream to `inference.wisprflow.com` (`flow_api.v1.TranscriptionService/TranscribeStream`), with speech recognition + LLM cleanup on Baseten, and an HTTP fallback | **Local:** WhisperKit (Whisper on Core ML / the Apple Neural Engine). Apple's built-in on-device `SpeechAnalyzer` is an alternative engine. |
| Cleanup / formatting | A server-side LLM (punctuation, filler removal, style, custom vocabulary) | Rules (custom words, replacements) plus **optional** on-device LLM cleanup with Apple's Foundation Models framework |
| Insertion | Save the clipboard → helper writes the text → simulated ⌘V (`CGEventCreateKeyboardEvent` + `CGEventPost`) → `PasteOutcome` → restore the clipboard. "Paste last text" if it fails. | Same approach, with an Accessibility-based fallback (set `kAXSelectedTextAttribute`) |
| Feedback | Always-on-top status bar, start/stop sounds, level meter | A non-activating `NSPanel` overlay with a level meter, plus system sounds |

**We deliberately leave out of v1:** meeting recording, BLE headsets, the Chrome extension, team features, analytics/telemetry, accounts, and cloud sync.

## 2. v1 scope (what "done" means)

1. Menu-bar app that starts at login.
2. **Hold-to-talk** on a configurable hotkey (default: **Right ⌥ Option**, which is reliable to capture; fn/Globe is offered as an option). Release → text inserted at the cursor in any app.
3. **Hands-free mode**: double-tap the hotkey to lock recording on, tap again to stop. **Esc** cancels.
4. On-device transcription with automatic language detection (Whisper supports ~99 languages, Arabic and English included).
5. Basic cleanup: capitalization and punctuation (Whisper already does most of this), removal of filler words ("um", "uh"), a custom dictionary, and text replacements.
6. Optional **AI polish** (on-device LLM) with a tone setting. Off by default.
7. Clipboard-safe paste: whatever was on your clipboard is restored afterwards.
8. "Paste last transcript" hotkey and a history window, stored locally.
9. Overlay showing listening / transcribing / error states, plus start and stop sounds.
10. A first-run setup that walks through permissions and downloads a model.

**Targets on your M2 Pro (to be measured in M2):** under ~1 s from key release to inserted text for a 10 s utterance with the `large-v3-turbo` model, and under ~300 ms from key press to recording.

## 3. Architecture

```
Utter.app  (Swift 6, SwiftUI + AppKit, macOS 26+, Apple Silicon)
├─ AppCore / DictationController   state machine: idle → recording → transcribing → inserting → idle
├─ Input/HotkeyMonitor             CGEventTap (keyDown/keyUp/flagsChanged), shortcut matcher, hold / double-tap / Esc logic
├─ Audio/AudioRecorder             AVAudioEngine tap → AVAudioConverter → 16 kHz mono Float32 buffer + RMS level
├─ ASR/Transcriber (protocol)
│   ├─ WhisperKitTranscriber       default; model large-v3-turbo (quantized), prewarmed at launch
│   └─ AppleSpeechTranscriber      SpeechAnalyzer/SpeechTranscriber; zero download, fast, fewer languages
├─ Text/PostProcessor              filler removal, dictionary bias (Whisper prompt), replacements, spacing/capitalization against the cursor context
├─ Text/AIPolish (optional)        FoundationModels on-device LLM, strict "only fix, don't rewrite" prompt + timeout → fall back to raw text
├─ Context/FocusContext            AX: frontmost app, focused element, text before/after the cursor, selection, secure-field detection
├─ Output/TextInserter             strategy 1: clipboard swap + CGEvent ⌘V + restore; strategy 2: AX set selected text; verification by reading the field back
├─ UI/OverlayPanel                 non-activating NSPanel near the bottom of the screen: waveform, state, errors
├─ UI/MenuBar + Settings + History SwiftUI; history stored with SwiftData
└─ System/Permissions              Microphone, Accessibility, Input Monitoring checks + deep links to System Settings
```

### Key design decisions
- **Native and single-process.** Wispr needs Electron + a helper + 105 message types because its UI is web-based. We don't, and having one process removes a whole class of bugs (helper crashes, pipe desyncs, keypress-index mismatches that Wispr logs about).
- **Transcribe on release (batch), not streaming, in v1.** Local Whisper turbo is fast enough that batch processing feels instant for normal utterances. For long dictations (over ~30 s), audio is cut at silences into ≤30 s windows and transcribed while you're still talking, so release stays fast.
- **Engine behind a protocol**, so WhisperKit, Apple Speech or whisper.cpp can be swapped and benchmarked.
- **AI polish is optional and bounded.** If the on-device LLM is slow, unavailable or changes the meaning (checked by a length/word-overlap test), we insert the raw transcript.
- **Privacy:** no network calls except a one-time model download from Hugging Face. No telemetry.

### How hotkey handling works (mirroring Wispr's `ptt` / `popo` / `dismiss`)
- The tap listens for `flagsChanged` (modifiers, fn) and `keyDown`/`keyUp`. It is created **listen-only by default**, so it never swallows keys.
- **Hold:** press → start recording right away (audio pre-roll keeps the first syllable). Release → stop and transcribe. Presses shorter than 250 ms are ignored as accidental.
- **Double-tap within 300 ms** → hands-free lock; the next tap stops.
- **Esc while recording** → cancel and discard.
- **Other keys pressed during the hold** (for example Option+letter) → cancel, because you were using a shortcut, not dictating.
- If macOS disables the tap (the timeout or user-input callback event), re-enable it. Watchdog: check `CGEventTapIsEnabled` every few seconds.
- **fn/Globe caveat:** macOS uses the Globe key for the emoji picker or input switching. Setup tells you to set *System Settings → Keyboard → "Press 🌐 key to" → Do Nothing* if you choose fn. Wispr's IOHID fallback exists because of this; we only add one if needed (M7).

### How text insertion works
1. Read the focused element through AX. If it's a secure text field (`AXSecureTextField`) or `IsSecureEventInputEnabled()`, don't paste; show "can't type into password fields".
2. Snapshot every clipboard item, in all formats, and the `changeCount`.
3. Write the transcript, with a private type marker so clipboard managers can ignore it (`org.nspasteboard.TransientType`, `org.nspasteboard.ConcealedType`).
4. Post ⌘V via `CGEvent` (virtual key 0x09 with `.maskCommand`) from a private event source, after making sure no physical modifiers are still held.
5. Wait about 150–300 ms (adjusted per app), then restore the clipboard **only if** `changeCount` is still ours.
6. If the paste can't be verified (AX read-back) or the app refuses ⌘V, fall back to `AXUIElementSetAttributeValue(kAXSelectedTextAttribute)`. If that fails too, keep the text on the clipboard and notify you.
7. Fix spacing against the context: add a leading space if the text before the cursor ends in a letter; capitalize at the start of a sentence.

## 4. Permissions and signing

| Permission | Why | Notes |
|---|---|---|
| Microphone | Recording | `NSMicrophoneUsageDescription` |
| Accessibility | Posting ⌘V, reading/writing text fields | The user must enable it manually in System Settings → Privacy & Security |
| Input Monitoring | The listen-only event tap for hotkeys | Requested via `CGRequestListenEventAccess()` |

- **Build with a stable signing identity**: an "Apple Development" certificate from your free Apple ID in Xcode. macOS ties these permissions to the code signature. Ad-hoc signing changes on every build, and you'd have to re-grant Accessibility each time.
- **No App Sandbox.** Event taps and cross-app Accessibility don't work inside it, so the app is distributed directly (just you), not through the Mac App Store.

## 5. Milestones

Each milestone ends with something you can try.

| # | Milestone | Done when |
|---|---|---|
| **M0** | Project skeleton: Xcode project (SwiftUI app, menu-bar only via `LSUIElement`), signing, Swift Package deps (WhisperKit), lint/format, unit-test target | App launches as a menu-bar icon and quits cleanly |
| **M1** | Permissions + setup screen: check/request Mic, Accessibility, Input Monitoring; live status with "Open Settings" buttons | A fresh install reaches "all permissions granted" with clear guidance |
| **M2** | **Transcription spike**: record from a menu button → WhisperKit → show text. Model download with progress; prewarm at launch. **Benchmark** `large-v3-turbo` vs `small` vs Apple SpeechAnalyzer on 5/10/30 s English and Arabic clips | Text is correct, and the latency table is written to `docs/benchmarks.md`; engine/model default chosen from real numbers |
| **M3** | Hotkey: CGEventTap, configurable shortcut, hold / double-tap lock / Esc cancel, tap watchdog | Holding the key records in any app; the state machine has unit tests |
| **M4** | **Insertion**: clipboard-swap paste + restore, AX fallback, secure-field guard, spacing fixes | Works in Notes, TextEdit, Safari, Chrome, Slack, VS Code, Terminal, Mail; clipboard contents survive |
| **M5** | Overlay + sounds + menu-bar states | Listening / transcribing / error are visible without stealing focus |
| **M6** | Post-processing: filler removal, custom dictionary (passed as a Whisper prompt), replacements, history window (SwiftData), "paste last" hotkey | Custom names transcribe correctly more often; history is searchable |
| **M7** | Long dictation (silence-cut chunking while recording), hands-free polish, fn/Globe option (+ IOHID fallback only if the tap misses fn), launch at login (`SMAppService`) | A 2-minute dictation inserts within ~1–2 s of stopping |
| **M8** | Optional **AI polish** with Foundation Models: tone presets, timeout, meaning-preservation check, per-app on/off | Turning polish on improves messy speech; it never blocks or garbles output |
| **M9** | Hardening: mic device switching, sleep/wake, audio interruptions, crash-free 1-week personal use, `.app` export + install script | Daily-driver quality on your machine |

**Suggested order of risk:** M2 (is local speech recognition fast and accurate enough?) and M4 (does pasting work everywhere?) are the two make-or-break pieces. Build them early, as spikes, before polishing anything.

## 6. Tech stack

- **Swift 6.4, SwiftUI + AppKit, Xcode 27.1**, deployment target macOS 26 (your Mac runs 26.6).
- **WhisperKit** (Argmax, MIT) via Swift Package Manager: Whisper models compiled for Core ML / the Neural Engine. Default model `openai_whisper-large-v3-v20240930_turbo` (quantized variant ~600 MB); `small` as a low-memory fallback. Exact package version pinned at M0.
- **Apple Speech `SpeechAnalyzer`** (macOS 26): built-in, no download, an alternative engine.
- **Apple FoundationModels** (macOS 26): on-device LLM for optional polish. Needs Apple Intelligence enabled; this is detected at runtime and the feature hides itself if it's unavailable.
- **SwiftData** for history, `UserDefaults` for settings, `SMAppService` for launch at login.
- No third-party analytics, no network SDKs.

## 7. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Permissions reset on every rebuild | Stable Apple Development signing identity (M0) |
| Event tap disabled by macOS under load | Re-enable on the timeout event + watchdog; keep the callback tiny (dispatch work off the tap thread) |
| fn/Globe key conflicts | Default to Right Option; guided setting for Globe; IOHID fallback only if needed |
| Paste fails in some apps (Electron apps, terminals, remote desktops) | Per-app delay table, AX fallback, read-back verification, "paste last" hotkey |
| Clipboard managers record every transcript | Mark transient/concealed pasteboard types |
| First-run model download (~0.6–1.6 GB) and Core ML compile (~1–2 min once) | Progress UI; prewarm in the background at launch |
| Whisper hallucinations on silence ("Thank you." on empty audio) | Voice-activity / energy gate; drop clips under ~0.3 s of speech; WhisperKit's no-speech threshold |
| Arabic/English code-switching accuracy | Language auto-detect + an optional fixed-language setting; benchmark in M2 |
| Battery/heat with the large model | Turbo model + model unload after idle; `small` model option |

## 8. Testing

- **Unit tests:** hotkey state machine (hold / double-tap / cancel timings via an injected clock), post-processor rules, spacing/capitalization logic, clipboard snapshot/restore (against a private `NSPasteboard`).
- **Golden audio set:** about 20 short WAV clips (English, Arabic, names, numbers) with expected transcripts. The word error rate is tracked so a model or setting change can't silently regress.
- **Manual insertion matrix:** a checklist of apps from M4, re-run before each milestone is called done.
- **Soak test:** a week of daily use, with logs (local only) of latency, paste outcome and failures.

## 9. Decisions for you (defaults are what the plan assumes)

1. **App name:** Utter (decided).
2. **Default hotkey:** Right ⌥ Option (alternatively fn/Globe, or a custom combo).
3. **Default engine:** WhisperKit `large-v3-turbo` with auto language detection, **confirmed by the M2 benchmark** (0.83 s for a 9.5 s clip; Apple SpeechAnalyzer has no Arabic). See `docs/benchmarks.md`.
4. **AI polish:** included as an optional M8 feature, off by default.
5. **Location:** a new Xcode project in this folder, `WisperClo/Utter/`, and a git repo initialized here.
