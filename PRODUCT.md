# Product

<!-- impeccable:product-schema 1 -->

> Source: written from the approved rework plan (Dec 2026) and the repository. No separate init interview was run; the plan's decisions were confirmed with the owner in the planning session. Facts marked *(inferred)* come from the code, not a confirmed answer.

## Platform

android

## Users

People with an Android phone that has filled up with screenshots, downloads, duplicate photos, videos and old installers. They want space back without the fear of deleting something they need. They use Whittle in short sittings, one-handed, often in a spare minute, and come back later to finish a batch.

The project is also a class demo: a reviewer will install it on an emulator, run it in sample-file mode and judge whether it feels like a finished, trustworthy app.

## Product Purpose

Whittle helps someone review a batch of files and decide, file by file or in a grid, whether to Discard, Keep or Move each one, then apply every decision at once. Success is "I got 1.2 GB back and I know exactly what happened to each file."

## Positioning

Every decision is safe until Final Review. Whittle queues Discard, Keep and Move in a local database, lets the user undo any of them, and only touches storage when they press the final button. It is fully offline: no account, no internet, nothing uploaded. A cloud cleaner cannot truthfully claim either.

## Operating Context

- Core loop: pick a batch (a suggested cleanup, a grouped or filtered set, or a folder), review it in Grid or Individual mode, check Final Review, apply, see what was freed.
- Sessions persist; the user resumes a half-finished batch later.
- Quick Move presets organize user-saved destination folders into named groups, with 4 pinned slots per preset for one-tap Move.
- Duplicate scanning supports Photos (default), Videos, Documents, Archives, and All files with head-and-tail pre-hashing and byte-for-byte verification.
- Files come from Android MediaStore (photos, videos) and Storage Access Framework folders the user grants.
- Sample-file (demo) mode runs every flow on bundled files without touching real storage.

## Capabilities and Constraints

- Offline only. The app has no `INTERNET` permission, so every font, icon and asset is bundled.
- Flutter + Kotlin, Android 7.0+ (API 24). Material 3 is the structural rulebook; system dynamic colour is off so the brand stays consistent.
- Terminology: **Discard**, **Keep**, **Move** (the three decisions), **session** (a saved batch), **Final Review**, **Quick Move folders**, **sample files** (demo mode). "Apply" is what Final Review does.
- Spec capabilities that must stay reachable: folder tabs in the file browser, simple/advanced type filters, exact duplicate-image detection, undo, per-file failure resolution.
- The Rive bird mascot appears only in empty states, scanning and success, never in routine controls.
- Open: final names for suggested-cleanup categories; whether tablets are a target *(inferred: phone only)*.

## Brand Commitments

- Name: **Whittle** (shaving away what you don't need).
- Voice: plain, calm, concrete. Buttons are verb + object ("Free 340 MB", "Add folder"). No system-speak ("MediaStore", "persisted grants", "combined known size").
- Assets: Rive bird animations in `assets/rive/`, logo in `assets/branding/`.
- Binding visual constraints from the owner: not an iOS clone; colour means a decision; no violet.

## Evidence on Hand

- Spec: `Whittle.pdf` (10 pages).
- Rive animations: `assets/rive/*.riv`, sources in `rive_src/`.
- No real user testimonials, usage numbers or benchmarks exist. Do not invent any. Sizes shown in demo mode come from the sample files and are labelled as sample files.

## Product Principles

1. **Nothing is final until Final Review.** Every action is reversible up to the one place that says so.
2. **Colour means a decision.** Red, green and blue belong to Discard, Keep and Move and to nothing else.
3. **Show the payoff.** Always say how many files and how much space a choice involves.
4. **One main action per screen.** Power features stay reachable but behind progressive disclosure.
5. **Offline and honest.** Never claim access, results or sizes the app does not actually have.

## Accessibility & Inclusion

- 48 dp minimum touch targets; text in sp so it follows the system font size, tested at 200%.
- AA contrast for text and for each decision colour against its tint.
- Every animation collapses to a short fade when the system "Remove animations" setting is on.
- Decisions are never told by colour alone: each carries an icon and a word.
