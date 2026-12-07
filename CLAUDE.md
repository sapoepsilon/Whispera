# CLAUDE.md

Guidance for coding agents in this repository. Product overview: `README.md`. Build, test and contribution basics: `CONTRIBUTING.md`. Release flow and version bumps: `scripts/README.md`. CI secrets: `docs/CICD_SETUP.md`. Vendored dependencies and their pins: `Packages/VENDORED.md`.

## Commits and pull requests

- Never mention Anthropic or Claude Code in commits, pull requests or PR comments, and add no AI co-author or session lines. `.githooks/commit-msg` rejects such messages and `.github/workflows/repo-checks.yml` checks every PR's commits, title and body; enable the hook once with `git config core.hooksPath .githooks`.
- Never skip hooks (`--no-verify`, `--no-gpg-sign`).
- Commitlint-style messages (`feat:`, `fix(scope):`, `docs:`).

## Testing

- CI (`build-app.yml`) runs only `-only-testing:WhisperaUnitTests`; model-dependent suites skip themselves there. Before merging live-mode changes, run them on a machine with `openai_whisper-small` downloaded by the app, where a missing model must fail instead of skip:
  ```bash
  TEST_RUNNER_WHISPERA_REQUIRE_MODEL_TESTS=1 xcodebuild test -scheme Whispera -project Whispera.xcodeproj \
    -only-testing:WhisperaUnitTests -parallel-testing-enabled NO
  ```
- There is no separate `WhisperaTests` target: `WhisperaUnitTests` compiles the Swift Testing suites in `WhisperaUnitTests/` plus `AppLibraryManagerTests`, `AudioDeviceManagerTests`, `LargeModelTranscriptionTests`, `SingleInstanceTests` and `VersionTests` from `WhisperaTests/`. The other files in `WhisperaTests/` are in no target's Sources phase and do not build.
- Real-model suites use `WhisperKitTestModel` (`WhisperaUnitTests/WhisperKitTestModel.swift`): `.enabled(if: WhisperKitTestModel.runsSmallModelTests)` plus `.sharedTranscriber`, and `WhisperKitTestModel.small()` for the one model instance the process shares.
- Live-mode tests replay audio through `LiveDictationPass`, the object the app's realtime loop drives, so they exercise the production pass and final decode rather than a copy.
- Tests that touch `UserDefaults` use `UserDefaults(suiteName:)` with a unique suite name. Mock only external dependencies (network, file system); use `@MainActor` for SwiftUI-related test code.

## Transcription

- Always use real WhisperKit transcription; never implement simulated or fake responses. The onboarding test must call `WhisperKit.transcribe()`, and tests that cover transcription use real WhisperKit.
- If MPS crashes occur, fix the underlying issue rather than simulating.
- Model downloads, loads and switches are serialized through `ModelOperationQueue` (`modelOperations` in `WhisperKitTranscriber`): call `runModelOperation` and load with `loadModelInOperation`, never `loadModel` directly. A dictation that finds the model idle-unloaded reloads it with `ModelOperationQueue.restore`, so the model the user picked always wins.

## Code

- Log with `AppLogger.shared.<category>` (`Logger/`), not `print()` or `os_log`/`OSLog`. `.swiftlint.yml` flags both (warnings for now, existing hits remain).
- Comments explain why, not what, and only where the code needs it.
- No emojis in log messages or code; only in user-facing UI strings where explicitly needed.
- Show errors with `.alert()`, not inline `InfoBox`; for alerts driven by optional state use the `presenting:` form (`alert(_:isPresented:presenting:actions:message:)`).
- Folders listed as `PBXFileSystemSynchronizedRootGroup` in `Whispera.xcodeproj/project.pbxproj` pick up new files automatically; every other folder (`AudioManager/`, `ModelEngines/`, `FileTranscription/`, `Onboarding/`, root files, ...) needs the file added to `project.pbxproj`.
- New user-facing strings go into `MiscUI/Localizable.xcstrings` (Info.plist strings into `MiscUI/InfoPlist.xcstrings`) by hand with English, Spanish, German and French translations: command-line builds do not add catalog keys. `LocalizationCatalogTests` fails on a missing translation.
- Keep the tree at the latest released version and build (the appcast's `sparkle:version`), or Sparkle offers local builds the release they already are; see `scripts/README.md`.

## Plans

`plans/` is gitignored and holds local implementation plans and checklists; never commit it.
