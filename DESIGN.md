---
name: Whittle
description: An offline Android cleaner where colour means a decision. Ink on paper, and the only saturated hues are Discard, Keep and Move.
colors:
  paper: "#F6F3EE"
  surface: "#FFFDF9"
  sunken: "#EDE9E2"
  ink: "#1F1C19"
  ink-muted: "#5F5953"
  ink-subtle: "#6F6862"
  on-ink: "#FAF8F5"
  hairline: "#E4DFD7"
  border: "#CFC8BE"
  scrim: "#1F1C1966"
  discard: "#A8402C"
  discard-tint: "#F5E2DC"
  on-discard: "#FAF8F5"
  keep: "#3D6B31"
  keep-tint: "#E3EDDC"
  on-keep: "#FAF8F5"
  move: "#2D5786"
  move-tint: "#DFE8F2"
  on-move: "#FAF8F5"
  warning: "#7D5A10"
  warning-tint: "#F4EAD2"
  paper-dark: "#161412"
  surface-dark: "#201D1A"
  sunken-dark: "#2A2622"
  ink-dark: "#EEE9E2"
  ink-muted-dark: "#ADA59C"
  ink-subtle-dark: "#948C83"
  on-ink-dark: "#161412"
  hairline-dark: "#332F2A"
  border-dark: "#4A443E"
  scrim-dark: "#00000099"
  discard-dark: "#EC8C78"
  discard-tint-dark: "#3B231E"
  on-discard-dark: "#161412"
  keep-dark: "#97C283"
  keep-tint-dark: "#243020"
  on-keep-dark: "#161412"
  move-dark: "#8DB2DE"
  move-tint-dark: "#1E2937"
  on-move-dark: "#161412"
  warning-dark: "#DDB563"
  warning-tint-dark: "#342A19"
typography:
  display:
    fontFamily: "Geist, sans-serif"
    fontSize: "28px"
    fontWeight: 600
    lineHeight: 1.214
    letterSpacing: "-0.6px"
  title:
    fontFamily: "Geist, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: "-0.3px"
  body:
    fontFamily: "Geist, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: "-0.1px"
  label:
    fontFamily: "Geist, sans-serif"
    fontSize: "14px"
    fontWeight: 500
    lineHeight: 1.429
    letterSpacing: "0px"
  caption:
    fontFamily: "Geist, sans-serif"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.333
    letterSpacing: "0.1px"
  figures-body:
    fontFamily: "Geist Mono, monospace"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: "0px"
    fontFeature: "tnum"
  figures-label:
    fontFamily: "Geist Mono, monospace"
    fontSize: "14px"
    fontWeight: 500
    lineHeight: 1.429
    letterSpacing: "0px"
    fontFeature: "tnum"
rounded:
  sm: "8px"
  md: "12px"
  lg: "20px"
  pill: "999px"
spacing:
  xxs: "4px"
  xs: "8px"
  sm: "12px"
  md: "16px"
  lg: "24px"
  xl: "32px"
  xxl: "48px"
  gutter: "16px"
components:
  button-primary:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
    padding: "12px 24px"
    height: "48px"
  button-primary-disabled:
    backgroundColor: "{colors.sunken}"
    textColor: "{colors.ink-subtle}"
  button-secondary:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
    padding: "12px 24px"
    height: "48px"
  button-text:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
    padding: "12px 12px"
    height: "48px"
  button-destructive:
    backgroundColor: "{colors.discard}"
    textColor: "{colors.on-discard}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
    padding: "12px 24px"
    height: "48px"
  icon-button:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    rounded: "{rounded.pill}"
    size: "48px"
  icon-button-selected:
    backgroundColor: "{colors.sunken}"
    textColor: "{colors.ink}"
    rounded: "{rounded.pill}"
    size: "40px"
  card:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.md}"
    padding: "16px"
  list-row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    padding: "8px 16px"
    height: "56px"
  list-row-leading:
    backgroundColor: "{colors.sunken}"
    rounded: "{rounded.sm}"
    size: "40px"
  chip:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "0 12px"
    height: "36px"
  chip-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
  chip-partial:
    backgroundColor: "{colors.sunken}"
    textColor: "{colors.ink}"
  segmented-track:
    backgroundColor: "{colors.sunken}"
    rounded: "{rounded.pill}"
    height: "36px"
  segmented-thumb:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
  decision-badge-discard:
    backgroundColor: "{colors.discard-tint}"
    textColor: "{colors.discard}"
    typography: "{typography.caption}"
    rounded: "{rounded.sm}"
    padding: "0 8px"
    height: "28px"
  decision-badge-keep:
    backgroundColor: "{colors.keep-tint}"
    textColor: "{colors.keep}"
    typography: "{typography.caption}"
    rounded: "{rounded.sm}"
    padding: "0 8px"
    height: "28px"
  decision-badge-move:
    backgroundColor: "{colors.move-tint}"
    textColor: "{colors.move}"
    typography: "{typography.caption}"
    rounded: "{rounded.sm}"
    padding: "0 8px"
    height: "28px"
  banner-info:
    backgroundColor: "{colors.sunken}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
  banner-warning:
    backgroundColor: "{colors.warning-tint}"
    textColor: "{colors.warning}"
    typography: "{typography.label}"
    rounded: "{rounded.md}"
  snackbar:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-ink}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
  bottom-sheet:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.lg}"
  progress-bar:
    backgroundColor: "{colors.sunken}"
    rounded: "{rounded.pill}"
    height: "6px"
---

# Design System: Whittle

## Overview

**Creative North Star: "The Workbench"**

Whittle is a workbench, not a phone settings page. The chrome is ink on warm paper and stays quiet so that the one thing with colour on any screen is a decision the user made about a file: clay-red Discard, moss-green Keep, ink-blue Move. Everything else (navigation, buttons, chips, progress, banners) is drawn in a single warm-neutral ink family, so a glance at a batch tells you what you have decided and nothing else competes for it.

The density is one-handed phone density: 48dp targets everywhere, 16dp gutters, rows of 56/72dp, and type that steps in only five sizes. Depth comes from tone and hairlines: white work surfaces sit on paper, recessed fills sit below them, and a 1dp hairline outlines what needs a boundary. Numbers (sizes, counts, "142 of 380") are set in a tabular monospace so they line up and read as measurements.

The system of record is `lib/design/` (`tokens.dart` is normative, `theme.dart` maps it onto Material 3, `components/` is the kit). Material 3 supplies structure; dynamic colour is off and every M3 role is set by hand. The legacy `lib/theme/*` and `lib/widgets/whittle_primitives.dart` still serve unmigrated screens and are not the system of record: migrate away from them, never extend them.

**Key Characteristics:**
- Warm paper ground, white work surfaces, warm near-black ink; a warm near-black ground in dark mode.
- Three decision hues and one muted warning amber are the only saturated colours.
- Primary actions are ink fills, never a brand blue; the destructive action is clay.
- Geist for words, Geist Mono tabular figures for numbers, sentence case throughout.
- Hairlines and tone instead of shadows.
- Short, strong ease-out motion that collapses to a 140ms fade when animations are removed.

## Colors

A warm-neutral ink-and-paper palette with exactly three saturated decision hues and one muted amber; every value exists as a light and a dark pair (the `-dark` keys).

### Primary
- **Workbench Ink** (`ink` / `ink-dark`): primary text, icons, the primary button fill, the selected chip and segmented thumb, the snackbar, the default progress fill, focus borders. M3 `primary` and `tertiary` both map to it.
- **Ink Paper Text** (`on-ink` / `on-ink-dark`): text and icons on any ink fill.

### Decision hues (the only saturated colours)
- **Clay Discard** (`discard`, tint `discard-tint`, on `on-discard`): Discard only, plus the destructive button that applies discards.
- **Moss Keep** (`keep`, tint `keep-tint`, on `on-keep`): Keep only.
- **Ink-Blue Move** (`move`, tint `move-tint`, on `on-move`): Move only, including the destination label on a Move badge.

### Warning
- **Muted Amber** (`warning`, tint `warning-tint`): warnings only, never a decision. M3 `error` and `errorContainer` map to it, so stock error states render amber rather than red.

### Neutral
- **Warm Paper** (`paper` / `paper-dark`): the screen ground, app bars and scaffold.
- **Work Surface** (`surface` / `surface-dark`): cards, sheets, dialogs, filled inputs, the off chip.
- **Sunken** (`sunken` / `sunken-dark`): recessed fills: row icon tiles, thumbnail placeholders, progress and segmented tracks, info banners, the partial chip, disabled fills.
- **Muted Ink** (`ink-muted` / `ink-muted-dark`): subtitles, helper text, section headers, trailing figures.
- **Subtle Ink** (`ink-subtle` / `ink-subtle-dark`): placeholders, disabled labels, chevrons.
- **Hairline** (`hairline` / `hairline-dark`): 1dp dividers and card outlines.
- **Border** (`border` / `border-dark`): secondary buttons, unselected chips, inputs, checkbox outlines.
- **Scrim** (`scrim` / `scrim-dark`): the modal barrier behind sheets and overlay pills (ink at 40% light, black at 60% dark).
- **On-scrim** (`onScrim`): high-contrast light ink (`#FAF8F5`) for text and icons drawn over `scrim` in both light and dark themes.

### Named Rules
**The Colour Means a Decision Rule.** Red, green and blue belong to Discard, Keep and Move and to nothing else. A chrome control that wants emphasis gets ink, not a hue. Components accept a decision colour (`WIconButton.color`, `WRowIcon.color`, `WProgressBar.decision`) only when the thing they show is a decision.

**The No Leak Rule.** Dynamic colour stays off and every M3 role is assigned in `theme.dart`; `tertiary` is ink and `error` is amber, so no seeded tonal palette, no violet and no decision hue can reach chrome through a stock widget.

**The Never By Colour Alone Rule.** A decision always carries its icon and its word (or a semantic label when compact, including the icon-only Keep and Discard buttons in the Individual Review dock). Colour reinforces; it never carries the meaning alone.

## Typography

**Display Font:** Geist (bundled, OFL)
**Body Font:** Geist (400/500/600 bundled)
**Label/Mono Font:** Geist Mono (400/500 bundled) with tabular figures

**Character:** A plain, contemporary grotesque that reads as calm instructions, paired with its own monospace so sizes and counts read as measurements and align in columns. All fonts ship in `assets/fonts`; the app has no network access.

### Hierarchy
- **Display** (600, 28/34, -0.6): screen heroes such as "340 MB will be freed".
- **Title** (600, 20/26, -0.3): app bar titles, sheet and dialog titles, card headings.
- **Body** (400, 16/24, -0.1): row titles, body copy, snackbar text, empty-state lines.
- **Label** (500, 14/20): buttons, chips, section headers, segmented labels, banner text.
- **Caption** (400, 12/16, +0.1): row subtitles, helper text, badge text, tooltips.
- **Figures** (`WType.figures(step)`): any step re-set in Geist Mono with tabular figures; a 600 step drops to 500. Use it for every size, count and "n of m".

`theme.dart` maps these five steps onto all fifteen M3 text roles so stock widgets stay on the scale.

### Named Rules
**The Five Steps Rule.** There are five sizes (28, 20, 16, 14, 12). A new size is a system change, not a screen decision.

**The Sentence Case Rule.** Every label, header and button is in sentence case. No step is upper-cased or letter-spaced out as a label.

**The Figures Are Mono Rule.** Numbers a user compares (sizes, counts, progress) use `WType.figures`; prose numbers inside a sentence may stay in Geist.

## Layout

A single-column phone layout on a 4dp grid: 4, 8, 12, 16, 24, 32, 48. The page gutter is 16dp. Rows are 56dp (one line) or 72dp (with subtitle), padded 8dp vertically and 16dp horizontally with a 12dp gap after the leading tile. Section headers sit 24dp below the previous block. Sheets grow with content up to 90% of the screen height, with the body scrolling and the footer pinned above the system navigation bar. Every tappable thing has a 48dp minimum target; chips and the segmented control draw at 36dp inside that target. Text is sized in sp and must survive the system font at 200%.

## Elevation & Depth

Depth is tone and hairlines. Paper is the ground, white surfaces sit on it with a 1dp hairline outline, and sunken fills sit below the surface. Material elevation and surface tint are zeroed on every themed component (app bar, card, sheet, dialog, snackbar), so nothing picks up a tonal overlay. Floating layers are separated from the page by the scrim (sheets) or by an ink fill (snackbar), not by shadow. The kit uses no shadows at all; `WElevation.flat` is the only elevation token.

### Shadow Vocabulary
- **Flat** (none): cards, rows, chips, buttons, banners.
- **Floating** (`0 -2px 24px` ink at 10% light, black at 50% dark): reserved for layers that float above the page (sheets, snackbars). Never on a resting surface.

### Named Rules
**The Hairline Over Shadow Rule.** A resting surface gets a 1dp hairline, never a shadow. If a surface needs more separation, change its tone.

## Shapes

One radius scale: 8dp for small inset things (thumbnails, row icon tiles, decision badges, checkboxes, tooltips), 12dp for controls and containers (buttons, cards, banners, inputs, snackbar), 20dp for large layers (bottom sheet top corners, dialogs), and a full pill for chips, the segmented control, icon-button highlights and progress tracks. Strokes are 1dp (hairline or border); the focused input, checkbox outline, and Individual Review dock button outlines go to 1.5dp. Icons are Material Symbols Rounded only, at 24dp (18dp inside controls), filled when selected.

## Components

The kit is exported from `lib/design/design.dart`. Every component reads `WColors.of(context)` and the token classes; never hard-code a colour, size or duration in a screen.

### Buttons (`WButton`)
- **Character:** solid, quiet and unmistakable; one main action per screen.
- **Shape:** gently rounded (12dp), at least 48dp tall, 24dp horizontal padding (12dp for text).
- **Primary:** ink fill with on-ink label. The one main action.
- **Secondary:** transparent with a 1dp border outline; the alternative beside a primary.
- **Text:** bare ink label for low-stakes actions ("Keep reviewing", "See all").
- **Destructive:** clay fill. Only for the action that discards files ("Free 340 MB").
- **Disabled:** sunken fill, subtle-ink label (secondary keeps a hairline outline).
- **States:** press scales to 0.97 with a ripple in the foreground colour; `loading` keeps the label, swaps the icon for a spinner and ignores taps.
- **Rule:** labels are verb + object in sentence case; an optional leading icon is a Material Symbol.

### Icon buttons (`WIconButton`)
48dp target with a 40dp pill highlight. `tooltip` is required (it is the accessible name). `selected` adds a sunken fill and fills the symbol, for toggles. `badge` shows a mono count on an ink dot. Stays ink; pass `color` only for a decision control.

### Pressable (`WPressable`)
The shared press feedback under every tappable kit component: scale to 0.97 over 120ms on the standard curve, plus a clipped ripple. `scale: false` for full-width blocks (cards, rows). Under reduced motion there is no scale; the ripple confirms the tap. Build new tappables on it rather than a bare `InkWell`.

### Cards (`WCard`)
- **Corner Style:** 12dp.
- **Background:** surface, with a 1dp hairline outline.
- **Shadow Strategy:** none (see Elevation).
- **Internal Padding:** 16dp; use zero when the card holds `WListRow`s.
- **Rule:** the one card. Never nest a card in a card. With `onTap` the whole card is one target with a ripple and no scale.

### List rows (`WListRow`, `WRowIcon`, `WRowThumbnail`)
Leading tile, body-size title, optional caption subtitle in muted ink, and a trailing mono figure in muted ink and/or a subtle chevron. `trailing` replaces the value and chevron (a switch, a decision badge). `WRowIcon` is a 40dp sunken tile with an ink symbol at 8dp radius; `WRowThumbnail` clips an image to the same frame on a sunken placeholder. Rows are full-width targets with a ripple and no scale; group them inside a `WCard` with hairline dividers.

### Chips (`WChip`)
- **Style:** 36dp pill on a 48dp target, label step.
- **Off:** surface fill with a border outline, optional leading symbol.
- **Selected:** ink fill, on-ink label, leading check.
- **Partial:** sunken fill, muted-ink outline, leading dash (some of a category's formats are on).
- **Extras:** `count` adds a mono figure; `onRemove` adds a close control with its own 48dp target.
- **Rule:** the one chip, used for filters, categories and Quick Move destinations. It never takes a decision hue.

### Segmented control (`WSegmented`)
Two to four mutually exclusive views (for example, Statistics time ranges "7 days | 30 days | All time"). Sunken pill track, ink thumb that slides in 150ms, equal-width segments, 36dp visual height inside a 48dp target. Under reduced motion the thumb jumps and only the label colours fade. Review mode switching uses a fixed-width top-right swap pill (`Symbols.swap_horiz_rounded` plus "Grid" or "Individual") that keeps the same size and position across both views.

### Bottom sheets (`showWBottomSheet`, `WBottomSheet`)
Surface background, 20dp top corners, 36 x 4 drag handle in a 24dp band, title step heading, scrolling body and an optional pinned footer (usually one expanded `WButton`) separated by a hairline. Enters on the drawer curve in 280ms, leaves in 200ms; under reduced motion it fades in 140ms with drag-to-dismiss off. Use `showWBottomSheet`, not `showModalBottomSheet` directly.

### Banners (`WBanner`)
In-flow message, one sentence, full tint, leading symbol, 12dp radius, no side stripe. `info` tone is sunken with ink text; `warning` tone is amber tint with amber text. An optional verb action ("Manage", "Fix") recolours to the tone; optional dismiss. Announce to TalkBack only when shown in response to a user action.

### Snackbar (`showWSnackbar`)
Floating ink snackbar, 12dp radius, body text in on-ink, replaces any current snackbar. Pass `onUndo` for anything reversible ("12 files marked Discard"); it stays 6s with Undo, 4s without, and persists until dismissed when TalkBack is on.

### Empty state (`WEmptyState`)
An art slot, one short sentence and one button ("All caught up" + "View Trash"). The art slot is where the Rive bird belongs; `WEmptyState.icon` is the fallback, an ink symbol on a 96dp sunken disc.

### Progress (`WProgressBar`)
6dp bar on a sunken pill track; values animate in 150ms (instant under reduced motion); null is indeterminate. Ink by default; pass a `decision` only when the bar measures one (the Discard share of a batch).

### Progress outline (`WProgressOutline`)
A 3dp rounded outline around a thumbnail, with a 2dp gap, for a list of cleanups. It fills from the bottom centre along both sides at once, and both ends meet at the top centre. Ink on `border` while unfinished; `keep` only at 100%, when every file has a decision. The outside is 48dp in list rows and 64dp on group cards. Screen readers hear the percentage.

### Decision badge (`WDecisionBadge`) — signature
The signature mark: a decision as a 28dp tag on its tint at 8dp radius, with a filled symbol (delete, check, drive-file-move) and its word in caption 500. Move carries its destination ("Move to Screenshots"). `compact` drops the word for grid tiles but keeps it as the semantic label. A change settles in from 0.9 scale with a fade over 150ms; under reduced motion it crossfades in 140ms. Use `wDecisionIcon` and `wDecisionLabel` wherever a decision is shown so the icon and word never drift. Never use middle-dot (`·`) separators in UI copy; use spacing, pills, or commas instead.

### Optional top-bar Proceed control
In Individual Review, users may optionally enable a compact green arrow-only Proceed circle in the top bar (using `c.keep` fill and `c.onKeep` icon) to move the Proceed control out of the bottom dock.

### Section header (`WSectionHeader`)
Sentence-case label step in muted ink, 48dp minimum height, optional mono figure and optional text-button action ("See all"). Never upper-cased.

### Motion
- **Press:** scale 0.97 over 120ms.
- **State change:** 150ms on the standard curve `Cubic(0.23, 1, 0.32, 1)` (selection, marks, badges, progress).
- **On-screen movement:** ease-in-out `Cubic(0.4, 0, 0.2, 1)` for elements that travel.
- **Sheets:** drawer curve `Cubic(0.32, 0.72, 0, 1)`, 280ms in, 200ms out.
- **Pages:** horizontal shared axis, 250ms, 30dp travel with a fade-through; while a predictive back gesture is in progress the transition delegates to the system predictive-back preview.
- **Reduced motion & Swipe animations setting:** under `MediaQuery.disableAnimations` (or when **Settings -> Swipe animations** is turned off for review card decisions) everything collapses to a 140ms fade with no travel or scale. Use `WMotion.duration(context, …)` for any new animation.

### Mascot
The Rive bird is not part of the kit. It appears only in empty states, scanning and success, never in routine controls.

## Tabs & Back Navigation

- **Single working tab by default:** `Home` stays pinned on the far left of the workspace tab bar. After one working tab is open, normal navigation from Home, the sidebar, Files, or Group Cleanup reuses and overwrites the current tab (or the last opened tab when launching from Home) instead of stacking extra tabs.
- **Explicit multi-tab creation:** Additional tabs are created only from the right-hand tab menu (`New folder tab`, `Clone current folder tab`).
- **Per-tab back history:** Overwriting a non-Home tab pushes its previous page onto that tab's back stack. Pressing Back pops the previous page (so sessions launched from Files return to that exact folder and sessions from Group Cleanup return to Group Cleanup). When the stack is empty, Back closes the tab and returns to `Home` (saved sessions stay in local SQLite).
- **Home in the sidebar vs Home in the tab bar:** Selecting `Home` in the navigation drawer closes the active tab and goes to `Home`. Tapping the pinned `Home` icon in the tab bar switches to `Home` without closing open tabs.
- **Review immersion:** The workspace tab strip stays hidden across both Individual and Grid review views, and modal sheets such as File Info never bring it back.

## Do's and Don'ts

### Do:
- **Do** read every colour from `WColors.of(context)` and every size, radius and duration from `WSpace`, `WRadius`, `WSize`, `WDurations` and `WCurves`.
- **Do** make the one main action of a screen a primary `WButton` (ink fill), and reserve the destructive (clay) variant for the action that discards files.
- **Do** show every decision with `WDecisionBadge` or with `wDecisionIcon` plus `wDecisionLabel`: icon and word, coloured by its hue on its tint.
- **Do** set sizes, counts and progress in `WType.figures` (Geist Mono, tabular).
- **Do** give every tappable thing a 48dp target and every icon-only control a tooltip.
- **Do** route new animations through `WMotion.duration` so they fall back to the 140ms fade.

### Don't:
- **Don't** use red, green or blue for anything but Discard, Keep and Move, and don't use amber for anything but warnings.
- **Don't** introduce violet, a brand blue accent, or any seed-generated M3 tonal palette; dynamic colour stays off.
- **Don't** upper-case or letter-space any text; sentence case only.
- **Don't** put a shadow on a resting surface; use a hairline or a tone change.
- **Don't** nest a `WCard` inside a `WCard`.
- **Don't** use `Icons.*`, Cupertino icons or other icon sets; Material Symbols Rounded only.
- **Don't** add a sixth type size or a radius outside 8/12/20/pill.
- **Don't** build new screens on `lib/theme/*` or `lib/widgets/whittle_primitives.dart`; they exist only until their screens migrate.
- **Don't** put the Rive bird in routine controls.
