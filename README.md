# Glimmer Native

[![Support me on Patreon](https://img.shields.io/badge/Patreon-Support%20my%20work-FF424D?style=flat&logo=patreon&logoColor=white)](https://www.patreon.com/AndersBjarby)

A native macOS (Swift, Metal, SwiftUI) port of [Glimmer](https://github.com/fltman/glimmer), the AI-first, layer-based image editor.

- **Standalone.** AI features call OpenRouter directly with your own API key, stored in the Keychain. No server.
- **On-device where possible.** Cutout, Select Subject, Magic Select, depth and Real-ESRGAN upscaling run locally with Vision and Core ML; Apple Intelligence handles simple assistant requests without a paid call. Auto Enhance and Auto Color (as editable adjustment layers), Auto Straighten, Suggest Crop, Select People, Select Sky, Straighten Document, photo rating in Batch Process and turning the text in a photo into editable text layers come from local image analysis, which also drives the omnibar's suggestions for the open photo.
- **Requires** macOS 27 and Xcode 27.

Architecture and roadmap: [docs/PLAN.md](docs/PLAN.md) (in Swedish).

## Build and test

```sh
brew install xcodegen          # the .xcodeproj is generated from project.yml
scripts/test.sh                # package tests + app build (build/DerivedData)
open Glimmer.xcodeproj         # after `xcodegen generate`
```

**Debug builds are a separate app**, `com.brattoo.glimmer.debug`, with their own container, settings, saved windows and keychain item, and they talk to Flimmer's and Jämmer's debug builds. Only `scripts/release.sh` builds Glimmer itself (`com.brattoo.glimmer`, Release).

**No test spends money.** Start test copies of the app with `env -u OPENROUTER_API_KEY open …` (debug builds read the key from the environment), and never send `"allowPaid": true` to a real provider from a test. `scripts/test.sh` clears the key for you. `scripts/test-app.sh <command>` starts a test copy without the key under the series' shared GUI lock (`the-apps/tools/with-gui-lock.sh`, exit 75 when it isn't free), runs the command with `GLIMMER_PORT` set, and quits that copy (by its pid) when the command ends. Synthetic clicks and drags go through `the-apps/tools/safepointer` (it refuses points outside the app's window or canvas).

**Glimmer runs on its own.** `scripts/test-offline.sh` proves it: it makes a copy of the Debug build without the sandbox's outgoing-network entitlement (`scripts/offline-copy.sh`, signed ad hoc, own bundle id; nothing else on the Mac is changed), starts it cold without a key and checks opening, editing, the on-device features, export and the agent API, and that what needs the network (a model download, OpenRouter, a sibling app) answers with a clear message within seconds. `GLIMMER_OFFLINE_CONFIG=Release scripts/test-offline.sh` runs the same checks on the optimized build (built on the spot, ad hoc signed, without the updater key).

Opt-in suites: `GLIMMER_LIVE_AI=1` (real OpenRouter calls, the only deliberate exception) and `GLIMMER_MODELS_DIR=<dir>` (on-device Core ML models). Golden-image references live in `Packages/GlimmerKit/Tests/GlimmerRenderTests/Golden`; re-record them with `GLIMMER_RECORD_GOLDEN=1`.

There are no XCUITest UI tests: they moved the real pointer and typed system-wide, outside the safe input every GUI test here keeps to (keys and clicks only to the test copy's own pid, checked in front, under the GUI lock). The target was removed on 2026-11-30, after standing unused since 2026-11-26. Its flows (new document, paint, undo, save, export) are covered in a guest copy by `scripts/test-accessibility.sh`, `test-psd-save-panel.sh`, `test-psd-import.sh`, `test-agent-coverage.sh` and `test-linked-restart.sh`, all but painting with the brush by the pointer. Git keeps the old tests (`UITests/`, until 2026-11-30).

## CI

`.github/workflows/ci.yml` runs the package tests and builds the app on every push to `main`. The app targets macOS 27, which GitHub's hosted machines don't offer yet, so the job runs on a self-hosted Mac: `scripts/setup-runner.sh` registers this one (`scripts/setup-runner.sh remove` undoes it).

## Release

`scripts/release.sh [<version>] [--publish]` runs the tests, sets the version and raises the build number, archives a Release build, has Xcode export it with the Developer ID certificate (Brattoo AB) and notarize it with the account signed in under Xcode › Settings › Accounts, packs the stapled app into a signed DMG and writes a Sparkle appcast. `--publish` also commits the version, tags it, pushes and creates a GitHub release with the DMG and `appcast.xml`.

One-time setup:

1. The first run creates the Sparkle EdDSA signing key in your login keychain and builds its public key into the app. Back the key up (`generate_keys -x <file>`, in `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin`): updates can't be signed without it.
2. Sparkle reads the feed from `https://github.com/fltman/glimmer-native/releases/latest/download/appcast.xml`. The repository has to be public (or the feed hosted elsewhere, via `SUFeedURL` in `project.yml`) for users to receive updates.

`SKIP_SPARKLE=1 scripts/release.sh` builds without the update key and appcast.

## Shortcuts

Glimmer adds Shortcuts actions that work on files without opening a window: Auto Enhance Image and Remove Background (both on-device), Apply Glimmer Preset, Apply Glimmer Filter, Run Glimmer Action (an action saved from the assistant, for editing many photos the same way) and Export Glimmer Document (PNG, JPEG, HEIC, TIFF or WebP).

In the app, **File › Batch Process…** runs the same recipes (Auto Enhance, Remove Background, a preset or a saved action) over many images or folders and writes the results to a folder you choose.

## Projects from Glimmer for the web

File › Open reads `.aips` projects from the web app, with layers, masks, effects, editable text, paths, guides and the grid. File › Export Web Project (.aips)… writes one. The web app has no fill layers, shapes, smart filters or perspective transforms, so those layers are written as pixels.

## WebP

ImageIO can't write WebP, so Glimmer has its own encoders in `GlimmerRender`: lossless (VP8L) at 100 % quality and lossy (VP8 key frames) below. The constant tables in `VP8Tables.swift` come from the VP8 specification (RFC 6386).

## License

MIT, see `LICENSE`. Third-party code and models, all permissively licensed, are listed in `THIRD_PARTY_NOTICES.md`.

## Third-party code

Real-ESRGAN (BSD-3-Clause) and Sparkle (MIT); see `App/Credits.html`, shown in the About panel. `scripts/convert-models/realesrgan.py` rebuilds the bundled model from the official weights.

## Localization

English and Swedish via String Catalogs (`App/Localizable.xcstrings`). Strings shown through runtime values (menu titles from the command registry, tool, filter and adjustment names, undo action names) are catalog entries marked "manual".
