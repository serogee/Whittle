---
version: 1
slug: "lib-design"
primary_target: "lib/design"
related_targets: []
---

# Surface: Whittle design kit (`lib/design/`)

Scope: the token set, Material 3 theme and component kit every Whittle screen migrates onto (Phase 2 of the rework). Mode: Operate. Platform: android. No screen is migrated in this phase.

Audience and job: Whittle users reviewing a batch of files one-handed; the kit must make Discard / Keep / Move legible at a glance and make every other control recede.

Constraints: offline (fonts bundled), Material 3 structure, dynamic colour off, 48dp targets, reduced-motion fade, no violet, no ALL-CAPS, Material Symbols Rounded only.

## Direction contract

THESIS: A workbench, not a phone settings page. Chrome is ink on paper and stays quiet; the only saturated colour on any screen is a decision the user made. Refuses the iOS-grey list with a blue accent and the M3 tonal-purple default.

OWN-WORLD: Warm off-white paper ground (#F6F3EE), white work surfaces, deep warm-neutral ink (#1F1C19) for text and primary buttons. Clay-red Discard, moss-green Keep, ink-blue Move, each with a soft tint; muted amber only for warnings. Geist for words, Geist Mono tabular for sizes and counts. Radii 8/12/20/pill. Hairline borders over shadows.

STORY: The user sees what a batch holds, marks each file, and always knows the running total and that nothing is final until Final Review.

FIRST VIEWPORT: Kit level: the gallery shows the decision badges first (the signature move: a decision is a coloured tag with an icon and a word, plus a destination label for Move), then buttons, rows, chips and sheets in ink.

FORM: Material 3 components themed through tokens; pinned direction. seed: none (pinned) — world: "Visual world 'workbench': a warm off-white paper canvas, warm near-black in dark mode, and deep neutral ink. Primary buttons are ink, not blue. Colour means a decision." First surface (the kit itself): "One radius scale (8/12/20/pill). One card, one chip, one primary/secondary button pair. 48dp minimum targets." and the component list "WButton, WCard, WListRow, WChip, WSegmented, WBottomSheet helper, WBanner, WSnackbar helper with an Undo action, WEmptyState, WProgressBar, WDecisionBadge, WSectionHeader, WIconButton."

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
