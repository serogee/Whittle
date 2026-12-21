<h1 align="center">
  <img src=".github/assets/whittle-header.svg" alt="Whittle" width="264" height="80" />
</h1>

<p align="center">
  <a href="#tools-used">
    <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&amp;logo=flutter&amp;logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&amp;logo=dart&amp;logoColor=white" alt="Dart" />
    <img src="https://img.shields.io/badge/Kotlin-7F52FF?style=for-the-badge&amp;logo=kotlin&amp;logoColor=white" alt="Kotlin" />
    <img src="https://img.shields.io/badge/SQLite-003B57?style=for-the-badge&amp;logo=sqlite&amp;logoColor=white" alt="SQLite" />
    <img src="https://img.shields.io/badge/Rive-1D1D1D?style=for-the-badge&amp;logo=rive&amp;logoColor=white" alt="Rive" />
    <img src="https://img.shields.io/badge/Android_7.0%2B-3DDC84?style=for-the-badge&amp;logo=android&amp;logoColor=20251C" alt="Android 7.0 and later" />
  </a>
</p>

> [!WARNING]
> Yahallow! Whittle is still in active development and may contain bugs. Back up important files before cleaning, check [known issues](https://github.com/serogee/Whittle/issues), and [open an issue](https://github.com/serogee/Whittle/issues/new) if anything breaks or feels off. Haven't defined a contribution convention yet, but feel free to do so.

Whittle is an offline Android file manager for clearing out a full phone a few files at a time. Mark each file Discard, Keep, or Move, and nothing changes until you confirm.

**[Download the latest release](https://github.com/serogee/Whittle/releases/latest)** · [Release notes](releases) · [Development setup](#development)

This README describes the current source. Check each release's notes for the features included in its APK.

## 📑 Contents

- [🎯 1. Objectives](#objectives)
- [🌍 2. UN Sustainable Development Goals](#sdgs)
- [📖 3. Description](#description)
- [✨ 4. Features](#features)
- [📱 5. Screenshots](#screenshots)
- [🧰 6. Tools used](#tools-used)
- [🚀 7. Quick start](#quick-start)
- [🔒 8. Privacy and permissions](#privacy)
- [🛠️ 9. Development](#development)
- [📜 10. License](#license)
- [💬 11. Contact and support](#contact-and-support)

<a id="objectives"></a>

## 🎯 1. Objectives

Whittle aims to:

1. **Help people free up phone storage** by breaking a large cleanup into small batches they can pause and resume.
2. **Prevent accidental deletion** by saving every decision as pending, with full undo, until the user confirms it in Final Review.
3. **Make files easier to judge** with previews, file details, and exact duplicate detection in one review screen.
4. **Keep files private** by doing all scanning, reviewing, and file operations on the phone, without an account.
5. **Show the result of each cleanup** through clear per-file outcomes, statistics, and history.

<a id="sdgs"></a>

## 🌍 2. UN Sustainable Development Goals

|                                                         Icon                                                         | Goal                                                                                   | How Whittle supports it                                                                                                                                                                                                                                                     |
| :------------------------------------------------------------------------------------------------------------------: | -------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <a href="https://sdgs.un.org/goals/goal12"><img src=".github/assets/sdg-12.png" alt="SDG 12 icon" width="110" /></a> | **[SDG 12: Responsible Consumption and Production](https://sdgs.un.org/goals/goal12)** | A full phone can feel like one that needs replacing. Whittle helps people recover space on the phone they already own, which can delay a replacement and the electronic waste that comes with it. This relates to target 12.5, reducing waste through prevention and reuse. |
|  <a href="https://sdgs.un.org/goals/goal9"><img src=".github/assets/sdg-09.png" alt="SDG 9 icon" width="110" /></a>  | **[SDG 9: Industry, Innovation and Infrastructure](https://sdgs.un.org/goals/goal9)**  | Whittle works on Android 7.0 and later and needs no account, cloud storage, or constant connection. People with older phones or limited internet access can still use it. This relates to target 9.c, wider access to information and communications technology.            |

The icons are from the [United Nations Sustainable Development Goals](https://www.un.org/sustainabledevelopment/). The content of this project has not been approved by the United Nations and does not reflect the views of the United Nations or its officials or Member States.

<a id="description"></a>

## 📖 3. Description

Phones fill up with screenshots, downloads, repeated photos, videos, and old installers. Finding those files is often easier than deciding what to do with them, and a wrong tap in an ordinary file manager can remove something important.

Whittle separates deciding from deleting:

1. **Pick a batch.** Start from a suggested cleanup, a group of files, a folder, or a duplicate scan.
2. **Review it.** Mark each file **Discard**, **Keep**, or **Move**, one at a time or in a grid. Stop whenever you like and continue later.
3. **Check it.** Final Review lists every pending change and the space it will free.
4. **Apply it.** Only now does Whittle touch the files. It reports anything that could not be completed and lets you resolve it.

Whittle is made for Android phone users who want space back without worrying about what they might lose.

<a id="features"></a>

## ✨ 4. Features

### Safe, resumable cleanups

- Every decision is saved on the phone straight away, so a half-finished cleanup survives closing the app.
- Undo steps back through pending decisions, all the way to the start of the cleanup.
- Discards go to Android's Trash where it is supported. Whittle asks separately before permanently deleting files that Trash cannot hold.
- A file that appears in several cleanups has one shared mark, and files you already kept are left out of new cleanups unless they change.

### Individual and Grid review

- **Individual** shows one file at a time. Swipe left to discard or right to keep, or use the buttons for Discard, Undo, Skip, and Keep.
- **Grid** shows the whole batch. Tap a tile to change its mark, or long-press to open that file in Individual.
- **Quick Move** presets send a file to one of your saved folders with one tap.
- Preview images, animated GIFs, videos, and text files in the app. Open other formats in a compatible app.

### Suggested and grouped cleanups

- Home suggests screenshots, files over 50 MB, downloads untouched for six months, videos, and app installers.
- Group cleanup sorts files by folder, type, or month, with filters for file type, size, and item count.

### Exact duplicate finder

- Scan photos, videos, documents, archives, or all files.
- Whittle compares size, a quick hash, a SHA-256 hash, and then every byte, so only identical files are listed.
- It warns you before a selection would remove the last copy of a file.

### File browser

- Browse internal storage, media collections, and folders you add, in closable tabs.
- Choose from Compact, Detailed, Grid, and Gallery views. Copy, move, and rename files, or create folders.
- Search by words, wildcards such as `*.pdf`, or regular expressions, then clean the results.

### Statistics and history

- See the space freed, files sorted, and decisions made over 7 days, 30 days, or all time.
- Search the history of applied cleanups and individual files.

### In-app updates

- Check GitHub Releases from **Settings > Check for updates**, read the notes, and download the new APK. Whittle never checks on its own.

<a id="screenshots"></a>

## 📱 5. Screenshots

|                                                            Home                                                             |                                                                    Individual review                                                                     |                                                         Grid review                                                          |                                                               Final Review                                                               |
| :-------------------------------------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------------------------------------------------------------------------------------: | :--------------------------------------------------------------------------------------------------------------------------: | :--------------------------------------------------------------------------------------------------------------------------------------: |
| <img src=".github/assets/demo-home.png" alt="Whittle Home with a cleanup in progress and suggested cleanups" width="200" /> | <img src=".github/assets/demo-individual-review.png" alt="Individual review showing one photo with Discard, Undo, Skip, and Keep buttons" width="200" /> | <img src=".github/assets/demo-grid-review.png" alt="Grid review with Discard, Keep, and Move marks on photos" width="200" /> | <img src=".github/assets/demo-final-review.png" alt="Final Review listing the files to discard and the space to be freed" width="200" /> |
|                                         Resume a cleanup or start a suggested one.                                          |                                               Decide on one file at a time, with Quick Move folders below.                                               |                                     Mark many files at once and see the space they free.                                     |                                                 Check every change before it is applied.                                                 |

|                                                Group cleanup                                                |                                                Duplicate files                                                |                                                         Files                                                         |                                                         Statistics                                                          |
| :---------------------------------------------------------------------------------------------------------: | :-----------------------------------------------------------------------------------------------------------: | :-------------------------------------------------------------------------------------------------------------------: | :-------------------------------------------------------------------------------------------------------------------------: |
| <img src=".github/assets/demo-group-cleanup.png" alt="Group cleanup listing folders by size" width="200" /> | <img src=".github/assets/demo-duplicates.png" alt="Duplicate files grouped by identical photo" width="200" /> | <img src=".github/assets/demo-files.png" alt="File browser showing folders with sizes and file counts" width="200" /> | <img src=".github/assets/demo-statistics.png" alt="Statistics with space freed and a breakdown of decisions" width="200" /> |
|                                   Review files by folder, type, or month.                                   |                               Find identical copies and choose which to remove.                               |                                   Browse folders with their sizes and file counts.                                    |                                              See what your cleanups achieved.                                               |

The screenshots show sample files.

<a id="tools-used"></a>

## 🧰 6. Tools used

| Tool                                                                                                                | Purpose                                                                         |
| ------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| [Flutter](https://flutter.dev) and [Dart](https://dart.dev)                                                         | App screens, gestures, cleanup rules, and command-line scripts                  |
| [Kotlin](https://kotlinlang.org)                                                                                    | Native Android code for storage access, file operations, and installing updates |
| Android MediaStore and Storage Access Framework                                                                     | Access to shared media and to folders the user picks                            |
| [SQLite](https://sqlite.org) through [`sqflite`](https://pub.dev/packages/sqflite)                                  | Saved cleanups, decisions, undo steps, file index, and history                  |
| [`crypto`](https://pub.dev/packages/crypto)                                                                         | SHA-256 hashes for duplicate detection                                          |
| [`video_player`](https://pub.dev/packages/video_player)                                                             | Video playback during review                                                    |
| [Rive](https://rive.app)                                                                                            | Animated bird mascot                                                            |
| [Geist](https://vercel.com/font) and [Material Symbols](https://fonts.google.com/icons)                             | Typefaces and icons, bundled with the app                                       |
| [Gradle](https://gradle.org)                                                                                        | Android builds                                                                  |
| `flutter_test`, `integration_test`, and `flutter_lints`                                                             | Automated tests and code checks                                                 |
| [Git](https://git-scm.com), [GitHub](https://github.com), and [GitHub Actions](https://github.com/features/actions) | Version control, releases, and continuous integration                           |

Package versions are managed in [pubspec.yaml](pubspec.yaml).

<a id="quick-start"></a>

## 🚀 7. Quick start

1. Download and install the APK from [GitHub Releases](https://github.com/serogee/Whittle/releases).
2. Open Whittle, tap **Get started**, then **Allow storage access**. You can choose **Or allow photos & videos only** instead.
3. On Home, pick a suggested cleanup, or open **Browse files**, **Group cleanup**, or **Duplicate files**.
4. Mark some files, tap **Proceed**, check the list, and confirm.

Whittle requires Android 7.0 (API 24) or later.

<a id="privacy"></a>

## 🔒 8. Privacy and permissions

- **Your files stay on your phone.** Whittle has no accounts, ads, analytics, or cloud sync.
- **The internet is used only for updates.** Whittle contacts GitHub when you tap **Check for updates** or download a release.

| Permission                                                      | Purpose                                                                                   |
| --------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `MANAGE_EXTERNAL_STORAGE`                                       | Browse and clean all shared storage on Android 11 and later.                              |
| `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, and `READ_MEDIA_AUDIO` | Read media files on Android 13 and later.                                                 |
| `READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE`            | Read files on Android 12L and earlier, and change them on Android 10 and earlier.         |
| `INTERNET`                                                      | Check GitHub Releases and download an update when you ask for it.                         |
| `REQUEST_INSTALL_PACKAGES`                                      | Open Android's installer for an update you downloaded. Android still asks you to confirm. |

<a id="development"></a>

## 🛠️ 9. Development

### Repository layout

| Directory                                       | Contents                                                                           |
| ----------------------------------------------- | ---------------------------------------------------------------------------------- |
| `lib/domain/`                                   | Cleanup sessions, file types, filters, search, duplicate detection, and statistics |
| `lib/data/`                                     | SQLite database, Android storage gateway, and app updater                          |
| `lib/state/`                                    | App state, library index, and review controller                                    |
| `lib/features/`                                 | Screens, grouped by feature                                                        |
| `lib/design/`, `lib/theme/`, and `lib/widgets/` | Design tokens, components, motion, and shared widgets                              |
| `android/`                                      | Android project and the Kotlin storage and update bridges                          |
| `assets/` and `rive_src/`                       | Fonts, logo, compiled Rive animation, and its source                               |
| `test/` and `integration_test/`                 | Unit, widget, and on-device tests                                                  |
| `bin/` and `tool/`                              | The `check`, `build`, and `release` commands                                       |
| `releases/`                                     | Release notes for each version                                                     |

See [PRODUCT.md](PRODUCT.md) for the product principles and [DESIGN.md](DESIGN.md) for the design system.

### Requirements

- Git.
- Flutter 3.47.1, the version used in CI, which includes Dart 3.13.1.
- Android Studio or the Android command-line tools, with the Android SDK.
- JDK 17 or later.
- An Android phone with USB debugging on, or an emulator, running Android 7.0 or later.
- [GitHub CLI (`gh`)](https://cli.github.com), only for publishing releases.

Run `flutter doctor` to check your setup. The Gradle wrapper is included. Gradle may use up to 8 GB of memory, so lower `-Xmx8G` in [android/gradle.properties](android/gradle.properties) if a build crashes on a computer with less.

### Build and run locally

```powershell
git clone https://github.com/serogee/Whittle.git
cd Whittle
flutter pub get
flutter run
```

Use `flutter run --release` to judge scrolling and animation, since debug builds are slower.

### Checks and builds

```powershell
dart run :check                  # Analyze the code and run all unit and widget tests
dart run :check --format         # Format Dart files first
dart run :check --check-format   # Verify formatting without changing files
dart run :check --integration    # Also run the on-device test (needs a phone or emulator)
dart run :build                  # Run checks, then build a debug APK
dart run :build --release        # Run checks, then build a release APK
dart run :build --skip-check     # Build without running checks
```

APKs are written to `build/app/outputs/flutter-apk/`. To run one test file, use `flutter test test/domain/filter_engine_test.dart`.

[GitHub Actions](.github/workflows/ci.yml) runs the checks and builds a debug APK for every pull request and push to `main` or `dev`.

### Contributing

1. Create a branch from the latest `dev`.
2. Make your change, add or update tests, and run `dart run :check`.
3. Open a pull request into `dev`. Releases are merged from `dev` into `main`.

### Build and publish a release

1. Create the signing key once:

    ```powershell
    dart run :release --setup-key
    ```

    This creates `whittle-release.jks` in the `.android` folder of your user directory, and `android/key.properties` in the project.

2. Set `version` in `pubspec.yaml` and write the notes in `releases/v<version>.md`. The build number is `major * 1000000 + minor * 1000 + patch`, so version `1.2.3` is `1.2.3+1002003`.
3. Build a signed APK to test. It is saved as `build/release/whittle-v<version>.apk`:

    ```powershell
    dart run :release <version> --offline
    ```

4. Switch to a clean `main` that matches `origin/main`, sign in with `gh auth login`, and publish:

    ```powershell
    dart run :release <version>
    ```

    The command runs the checks, builds the signed APK, and asks for confirmation. It then pushes the tag `v<version>` and creates the GitHub release.

Without `android/key.properties`, release builds are signed with the debug key. Do not publish those APKs.

> [!CAUTION]
> Back up `whittle-release.jks` and `android/key.properties` somewhere private, and never commit them. Without the same key, new releases cannot update installed copies of Whittle.

<a id="license"></a>

## 📜 10. License

Copyright (C) 2026 [serogee](https://github.com/serogee), [owendenied](https://github.com/owendenied), [minillyy](https://github.com/minillyy), and Whittle contributors.

Whittle is free software. You can redistribute it and modify it under the GNU General Public License, as published by the Free Software Foundation, either version 3 of the License or, at your option, any later version.

See [LICENSE](LICENSE) for the full terms. SPDX identifier: `GPL-3.0-or-later`.

Whittle is distributed without any warranty. Third-party components, the Geist fonts, and the Sustainable Development Goals icons keep their own licenses and terms.

<a id="contact-and-support"></a>

## 💬 11. Contact and support

For bug reports, feature requests, or questions, [open a GitHub issue](https://github.com/serogee/Whittle/issues).

For a bug, include your Whittle version, phone model, Android version, and the steps to reproduce it. Describe what you expected and what happened.
