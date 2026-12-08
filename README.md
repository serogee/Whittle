# Whittle

Offline Android file manager built with Flutter and Dart, focused on calm, reversible file cleanup.

## Highlights

- **Offline-First & Private**: No accounts, no cloud sync, no telemetry, and no background network traffic. Internet is only used if you manually tap **Check for updates** in Settings.
- **Safe Until Final Review**: Every `Move`, `Discard`, and `Keep` decision is queued in local SQLite until confirmed via **Apply changes**.
- **Files & Explicit Workspace Tabs**: Browse full Internal Storage, MediaStore collections, and Storage Access Framework (SAF) folders with search, sort, list/detailed/grid/gallery views, rename, new folders, multi-select copy/move, and **Clean**. Normal navigation reuses a single working tab with per-tab back history; extra tabs are created explicitly from the tab bar menu.
- **Fast Cleanup & Exact Duplicate Images**: Filter by folder (this folder only or recursive), file type (Simple categories & Advanced formats), modified date range, or newest-first item limit. Includes byte-identical duplicate image detection (`size → SHA-256 → byte-by-byte`).
- **Interchangeable Gallery & Individual Review**: Tap tiles in a grid to cycle marks, long-press to inspect one file at a time with swipe gestures, full-screen preview, 1-tap Move preset chips, and unified persistent Undo.
- **Streamlined Onboarding & Rive Motion**: Single storage permission onboarding step followed by an initial file scan, with lightweight Rive animations in `assets/rive/`.

## Requirements

- Flutter SDK `3.47+` (Dart `3.13+`)
- Android SDK (API 24+ / Android 7.0+) & JDK 17+

## Run Locally

```bash
flutter pub get
flutter test
flutter run --release
```

### Developer & Release Commands

```bash
dart run :check                     # Run flutter analyze and flutter test (--format, --check-format, --integration)
dart run :build                     # Run checks and build a debug APK (--release, --skip-check)
dart run :release --setup-key       # One-time setup for the release signing key (android/key.properties)
dart run :release 1.0.0 --offline   # Build a signed release APK locally (build/release/whittle-v1.0.0.apk)
dart run :release 1.0.0             # Verify notes in releases/v1.0.0.md, tag v1.0.0, and publish on GitHub
```

## Project Structure

```text
bin/           # Thin Dart CLI forwarders (`dart run :check`, `:build`, `:release`)
lib/
  domain/      # File classifier, filter engine, duplicate scanner, session engine
  data/        # SQLite persistence (sqflite) and Android storage gateway
  features/    # Onboarding, Files, Fast Cleanup, Duplicates, Sessions, Review, Settings
  theme/       # Adaptive Light/Dark design tokens and motion curves
  widgets/     # Reusable UI primitives, previews, and Rive animation wrappers
android/       # Kotlin MediaStore + SAF platform channel bridge & adaptive icons
assets/        # Compiled .riv animations and brand logo SVG/PNG
rive_src/      # Source RML files for all Rive animations
test/          # Unit and widget test suite
tool/          # Implementation of check, build, and release CLI scripts
```
