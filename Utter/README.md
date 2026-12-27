<p align="center"><img src="../docs/logo.png" width="128" alt="Utter logo"></p>

# Utter

Free, on-device dictation for macOS. See [`../PLAN.md`](../PLAN.md) for the full plan and milestones.

**Status:** M0–M5 done. You can dictate into any app:
- **Hold** the hotkey (default **Right ⌥ Option**), speak, and **release**. The text is pasted at your cursor, and your clipboard is restored afterwards.
- **Double-tap** the hotkey for hands-free mode, then **tap** again to finish.
- **Esc** cancels.

**Live transcription** (on by default): Utter transcribes in the background while you speak. On release, only the last few seconds are left to process. Whisper re-reads the not-yet-final audio about twice a second and locks in finished sentences. Apple's engine streams natively. Turn it off in Settings to compare.

A floating pill shows the live waveform and the transcribing state. The hotkey, engine, language, sounds and clipboard restore are set in **Settings…** in the menu-bar menu.

## Requirements
- Apple Silicon Mac, macOS 26+
- Xcode 26+ (developed with Xcode 27.1 / Swift 6.4)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- An "Apple Development" signing certificate in your keychain (sign in with your Apple ID in Xcode → Settings → Accounts). The team is set in `project.yml` (`DEVELOPMENT_TEAM`).

## Install (optimized build, for daily use)
```bash
./scripts/install.sh              # Release build → /Applications/Utter.app, then launches it
```
Debug builds run noticeably slower (Whisper ~0.75 s vs ~0.55 s per dictation), so use this for everyday dictation.

## Build and run (development)
```bash
cd Utter
xcodegen generate                 # creates Utter.xcodeproj from project.yml
open Utter.xcodeproj              # then ⌘R in Xcode
```
Or from the command line:
```bash
xcodebuild -project Utter.xcodeproj -scheme Utter -configuration Debug -derivedDataPath build.noindex/DerivedData build
open build.noindex/DerivedData/Build/Products/Debug/Utter.app
```
Utter has no Dock icon. Look for the waveform icon in the menu bar.

## Layout
```
Utter/
├─ project.yml                 XcodeGen spec (signing, Info.plist keys, no sandbox)
├─ Utter/                      the app (SwiftUI + AppKit)
│  ├─ App/UtterApp.swift       menu-bar item, windows, Settings scene
│  ├─ Dictation/               DictationController (hotkey → record → transcribe → paste),
│  │                           HotkeyMonitor (listen-only CGEventTap), TextInserter (clipboard + ⌘V)
│  ├─ Engine/EngineStore.swift shared, de-duplicated model loading
│  ├─ Overlay/                 non-activating floating pill (waveform / transcribing / messages)
│  ├─ Settings/                preferences (UserDefaults) + Settings window
│  ├─ Permissions/             microphone / accessibility / input monitoring checks
│  ├─ Setup/                   first-run permissions window
│  ├─ TranscriptionTest/       record → transcribe test window with timings
│  └─ Resources/Assets.xcassets app icon + menu-bar template icon (generated)
├─ Packages/UtterKit/          shared Swift package (no UI)
│  ├─ Sources/UtterKit/Audio   AudioRecorder (mic → 16 kHz mono), AudioConversion, SpeechGate
│  ├─ Sources/UtterKit/ASR     Transcriber protocol, WhisperKit + Apple Speech engines
│  ├─ Sources/UtterKit/Dictation HotkeyStateMachine (hold / double-tap lock / Esc rules)
│  ├─ Sources/UtterKit/Live    live transcription (lock-in logic, Whisper windowed session, sample relay)
│  ├─ Sources/UtterKit/Text    TextSpacing (joins inserted text to what's before the cursor)
│  ├─ Sources/utter-bench      benchmark CLI
│  └─ Tests/                   unit tests (swift test)
├─ scripts/make-icons.swift    draws the logo → app icon, menu-bar icon, docs/logo.png
├─ scripts/make-test-clips.sh  English benchmark clips via text-to-speech
├─ scripts/bench.sh            runs utter-bench for all engines → ../docs/benchmarks-raw.md
└─ bench-audio/                benchmark clips (WAVs are git-ignored)
```

## Tests and benchmark
```bash
swift test --package-path Packages/UtterKit
./scripts/make-test-clips.sh
./scripts/bench.sh                       # all engines; or e.g. ./scripts/bench.sh whisper-small
```
Live mode: `utter-bench --live` feeds each clip in real time, like a microphone, then measures how long the text takes after "release". Use `--release-lag S` to set the silence before release (default 0.3 s).
To benchmark Arabic, record clips yourself (for example with QuickTime) and save them as `bench-audio/ar_<name>.wav` (or `.m4a`), with what you said in `bench-audio/ar_<name>.txt`.

Whisper models are downloaded once to `~/Library/Application Support/Utter/Models`.

## Logo
`swift scripts/make-icons.swift` redraws the logo (a voice waveform ending in a text cursor, on a violet→coral tile) at every app-icon size, plus the menu-bar template icon. Edit the colors or bar heights at the top of the script, then rerun it.

## Debugging
```bash
/usr/bin/log stream --predicate 'subsystem == "com.utter.Utter"'
```
shows hotkey, model-loading, transcription-timing and paste events.
