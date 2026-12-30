---
name: RunLab
description: An instrument-grade personal running physiology lab for native iOS—dark carbon-obsidian surfaces, one electric-volt tint, honest provenance badges, and synchronized multi-channel telemetry.
colors:
  canvas-bg: "#0B0D11"
  surface-primary: "#141821"
  surface-elevated: "#1B212E"
  hairline-border: "rgba(255, 255, 255, 0.09)"
  tint: "#C8FF2E"
  on-tint: "#0B0D11"
  heart-rate: "#FF4D6D"
  speed: "#38BDF8"
  incline: "#F59E0B"
  vo2: "#A78BFA"
  positive-delta: "#34D399"
  warning: "#FBBF24"
  critical: "#F87171"
  provenance-watch: "#93C5FD"
  provenance-treadmill: "#6EE7B7"
  provenance-manual: "#FCD34D"
  provenance-derived: "#CBD5E1"
  demo-banner-bg: "rgba(251, 191, 36, 0.12)"
typography:
  display:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "34pt (.largeTitle)"
    fontWeight: 700
    lineHeight: 1.21
    letterSpacing: "0em"
    fontFeature: "tnum"
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "17pt (.headline)"
    fontWeight: 600
    lineHeight: 1.29
    letterSpacing: "0em"
  title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "22pt (.title2)"
    fontWeight: 600
    lineHeight: 1.27
    letterSpacing: "0em"
    fontFeature: "tnum"
  body:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "15pt (.subheadline)"
    fontWeight: 400
    lineHeight: 1.33
    letterSpacing: "0em"
  footnote:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "13pt (.footnote)"
    fontWeight: 400
    lineHeight: 1.38
    letterSpacing: "0em"
    fontFeature: "tnum"
  label:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "11pt (.caption2)"
    fontWeight: 500
    lineHeight: 1.18
    letterSpacing: "0.01em"
  method-code:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "11pt (.caption2.monospaced)"
    fontWeight: 400
    lineHeight: 1.18
    letterSpacing: "0em"
rounded:
  compact: "12pt"
  card: "16pt"
  pill: "9999pt"
spacing:
  xs: "4pt"
  sm: "8pt"
  md: "12pt"
  lg: "16pt"
  xl: "24pt"
  xxl: "32pt"
components:
  button-primary:
    backgroundColor: "{colors.tint}"
    textColor: "{colors.on-tint}"
    typography: "{typography.body}"
    rounded: "{rounded.compact}"
    padding: "0pt 16pt"
    height: "44pt"
  button-secondary:
    backgroundColor: "{colors.surface-elevated}"
    rounded: "{rounded.compact}"
    padding: "0pt 16pt"
    height: "44pt"
  provenance-badge:
    textColor: "{colors.provenance-watch}"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "3pt 8pt"
  metric-card:
    backgroundColor: "{colors.surface-primary}"
    rounded: "{rounded.card}"
    padding: "16pt"
    height: "44pt"
  withheld-row:
    backgroundColor: "{colors.surface-primary}"
    rounded: "{rounded.card}"
    padding: "16pt"
  delta-banner:
    backgroundColor: "{colors.surface-primary}"
    rounded: "{rounded.card}"
    padding: "16pt"
    height: "44pt"
  demo-banner:
    backgroundColor: "{colors.demo-banner-bg}"
    rounded: "{rounded.compact}"
    padding: "4pt 4pt 4pt 12pt"
    height: "44pt"
---

# Design System: RunLab

## Overview

**Creative North Star: "The Calibration Bench"**

RunLab looks and behaves like a quiet, dark biomedical calibration bench inside native iOS. Carbon-obsidian backgrounds recede completely so synchronized physiological traces, flat-equivalent pace comparisons, and compact provenance badges carry every visual decision. Every surface earns its pixel by answering a question Apple Fitness and Strava leave unanswered for indoor treadmill runners—without coaching prompts, workout ratings, activity rings, streaks, or motivational copy.

Density is deliberate and scannable rather than airy or decorative. Data tables and readout cards rely on crisp hairline borders, flat tonal steps between canvas and surface, native SF Pro typography scaled with Dynamic Type, and tabular monospaced digits so numbers never jitter while scrubbing multi-channel telemetry charts. Where evidence is missing or eligibility criteria are unmet, the interface refuses to guess and displays an explicit `Withheld` explanation instead of a placeholder zero.

The visual system is dark-mode-first (defaulting to Dark in `AppearancePreference`) while providing dedicated, high-contrast light-mode adaptive pairs for every tint, telemetry channel, semantic status, and provenance pill. It uses SwiftUI native navigation chrome, standard SF Symbols, and zero custom drop shadows across interactive screens.

**Key Characteristics:**
- Carbon-obsidian dark canvas with two restrained graphite surface tiers and 1pt hairline borders.
- One committed electric-volt tint reserved strictly for primary actions, active tabs, and selection state.
- Four disciplined, color-distinct telemetry channels paired with matching provenance tags and SF Symbol icons.
- Native SF Pro / Dynamic Type hierarchy with tabular numerals (`monospacedDigit`) on every changing readout.
- Zero nested cards, zero coaching or gamification tropes, and explicit `Withheld` states whenever inputs fall short.
- Isolated `Demo Mode` amber ribbon that visibly separates synthetic demonstration workouts from real Apple Health records.

## Colors

A dark-first, low-glare neutral chassis paired with one high-visibility action tint and disciplined semantic hues for physiology channels and data provenance. All dark-primary tokens live normatively in the frontmatter above and originate in `RunLab/Theme/RunLabTheme.swift`.

### Primary
- **Electric Volt (`tint`)**: Primary action fill (`RunLabPrimaryButtonStyle`), active `TabView` selection tint, syncing progress indicator, and inline primary links such as `Explore Demo Mode`. Always paired with **Obsidian Ink (`on-tint`)** foreground text (`16.48:1` contrast in dark mode).

### Telemetry Channels
- **Heart Rate Crimson (`heart-rate`)**: Dedicated strictly to heart rate traces, HR summary accents, and the Apple Health permission heart icon (`5.53:1` on `surface-primary`).
- **Belt Speed Cyan (`speed`)**: Dedicated to treadmill/Watch speed curves, informational sync banners, and speed metrics (`8.29:1` on `surface-primary`).
- **Incline Amber (`incline`)**: Dedicated to treadmill grade/incline curves and the equivalent elevation gain mountain icon (`8.27:1` on `surface-primary`).
- **Estimated VO₂ Violet (`vo2`)**: Dedicated to submaximal VO₂ max curves and estimates; `RunLabTheme.provenanceExperimental` directly aliases `vo2` so experimental provenance always reads as the same violet (`6.53:1` on `surface-primary`).

### Semantic Status & Provenance
- **Positive Delta Emerald (`positive-delta`)**: Faster flat-equivalent time deltas, successful sync notices, and `.good` quality indicators (`9.24:1` on `surface-primary`).
- **Caution Amber (`warning`)**: Slower flat-equivalent deltas, `Demo Mode` ribbon text/icon/border, and warning quality flags (`exploratoryTeen`, `partial`, `syntheticDemo`, `stale`, `interpolated`, `ambiguous`, `insufficientData`).
- **Signal Gap Coral (`critical`)**: Sync error banners and `.gap` telemetry dropout pills (`6.42:1` on `surface-primary`).
- **Watch Sky (`provenance-watch`)**: Direct Apple Watch HealthKit measurements (`applewatch` icon, `9.85:1` on `surface-primary`).
- **Treadmill Mint (`provenance-treadmill`)**: Direct Bluetooth FTMS treadmill telemetry (`figure.indoor.run` icon, `11.65:1` on `surface-primary`).
- **Manual Gold (`provenance-manual`)**: User-entered treadmill console values (`pencil.line` icon, `12.32:1` on `surface-primary`).
- **Derived Slate (`provenance-derived`)**: Pure deterministic calculations from measured inputs (`function` icon, `11.96:1` on `surface-primary`).
- **Demo Ribbon Wash (`demo-banner-bg`)**: Subtle translucent amber fill used solely behind `DemoModeBanner`.

### Neutral
- **Carbon Obsidian (`canvas-bg`)**: Primary app background canvas behind scroll views and lists.
- **Graphite Primary (`surface-primary`)**: Default card and banner fill applied by `.runLabSurface()`.
- **Graphite Elevated (`surface-elevated`)**: Elevated hero card fill (`.runLabSurface(elevated: true)`) and secondary button fill (`RunLabSecondaryButtonStyle`).
- **Hairline Border (`hairline-border`)**: 1pt crisp stroke around cards, secondary buttons, and internal horizontal dividers.

### Light-Mode Adaptive Variants (`RunLabTheme.swift`)

RunLab supports `Light` and `System` appearance modes via `UIColor` trait providers in `RunLabTheme.swift`. Foreground colors shift to deeper hues so every token clears WCAG AA (`≥ 4.5:1`) on the white card surface (`#FFFFFF`, `secondarySystemGroupedBackground`).

| Token | Light Adaptive Value | Contrast vs `#FFFFFF` Card | Contrast vs `#F2F2F7` Grouped Canvas |
| --- | --- | --- | --- |
| `canvasBackground` | `systemGroupedBackground` (`#F2F2F7`) | — | — |
| `surfacePrimary` | `secondarySystemGroupedBackground` (`#FFFFFF`) | — | — |
| `surfaceElevated` | `tertiarySystemGroupedBackground` (`#F2F2F7`) | — | — |
| `hairlineBorder` | `rgba(0, 0, 0, 0.08)` | — | — |
| `tint` (Deep Olive-Volt) | `#3D7A00` | `5.27:1` | `4.73:1` |
| `onTint` | `#FFFFFF` | `5.27:1` vs `#3D7A00` | — |
| `heartRate` | `#D92344` | `4.91:1` | `4.40:1` (use on `#FFFFFF` card) |
| `speed` | `#0369A1` | `5.93:1` | `5.32:1` |
| `incline` | `#92400E` | `7.09:1` | `6.35:1` |
| `vo2` / `provenanceExperimental` | `#6D28D9` | `7.10:1` | `6.37:1` |
| `positiveDelta` | `#047857` | `5.48:1` | `4.91:1` |
| `warning` / `provenanceManual` | `#92400E` | `7.09:1` | `6.35:1` |
| `critical` | `#B91C1C` | `6.47:1` | `5.80:1` |
| `provenanceWatch` | `#1D4ED8` | `6.70:1` | `6.01:1` |
| `provenanceTreadmill` | `#065F46` | `7.68:1` | `6.89:1` |
| `provenanceDerived` | `#475569` | `7.58:1` | `6.79:1` |
| `demoBannerBackground` | `rgba(146, 64, 14, 0.08)` | — | — |

### Named Rules

**The One-Tint Rule.** Electric Volt (`tint`) appears strictly on primary action buttons, the active tab item, syncing progress spinners, and key inline call-to-action links—never as card backgrounds, decorative accents, or chart series fills. Its rarity makes interactive intent unmistakable across dense telemetry screens.

## Typography

**Display & Body Font:** SF Pro (native iOS system font via SwiftUI text styles)
**Label / Method Code Font:** SF Mono (native iOS `.monospaced()` design for method version identifiers such as `vo2_submax_leger_mercier_nes_v1`)

**Character:** Unadorned, instrument-grade native iOS typography. RunLab relies entirely on semantic Dynamic Type text styles so every interactive view scales seamlessly from `xSmall` through accessibility sizes without hardcoded point sizes.

### Hierarchy
- **Display (`.largeTitle`, Bold `700`, `34pt` default, `monospacedDigit`)**: Hero numerical readouts on Overview cards (flat-equivalent summary and primary VO₂ max figure) and native large navigation titles.
- **Title (`.title2`, Semibold `600`, `22pt` default, `monospacedDigit`)**: Primary value readout inside `MetricReadoutCard` and the side-by-side Actual / Flat-Equiv. times in `FlatEquivalentDeltaBanner`. Allows `lineLimit(2)` and `minimumScaleFactor(0.8)` only to avoid truncating wide formatted numbers at large text sizes.
- **Headline (`.headline`, Semibold `600`, `17pt` default)**: Card headers, banner titles (`Flat-Equivalent Time`), and permission guidance headings.
- **Body (`.subheadline`, Regular `400` / Medium `500` / Semibold `600`, `15pt` default)**: Button labels (`RunLabPrimaryButtonStyle` semibold, `RunLabSecondaryButtonStyle` medium), card titles, units beside values, and withheld metric titles.
- **Footnote (`.footnote`, Regular `400` / Medium `500`, `13pt` default, `monospacedDigit` when numeric)**: Supporting subtitles, withheld metric reasons and actionable guidance, `DemoModeBanner` message, and `SyncStatusBanner` headlines.
- **Label (`.caption2`, Medium `500`, `11pt` default)**: Compact `ProvenanceBadge` pills, warning quality pills, and `Withheld` capsules.
- **Method Code (`.caption2.monospaced()`, Regular `400`, `11pt` default)**: Reproducible algorithm version tags shown beneath `UnavailableMetricRow` explanations.

### Exceptions Grounded in Implementation
- **Calendar Day-Number Cap:** `RunCalendarView.swift` caps calendar grid day numerals at `.dynamicTypeSize(...DynamicTypeSize.xxxLarge)` so 7-column month grids stay aligned and legible on compact phones.
- **Export-Only Share Poster:** `RunShareCardPoster` (`RunLab/Views/Workouts/RunShareCardView.swift`) is the sole surface permitted to use explicit `.system(size:)` point values (ranging `8.5pt`–`40pt`), because it renders a fixed `390pt`-wide image export via `ImageRenderer`. No interactive screen may copy this pattern.

### Named Rules

**The Tabular-Telemetry Rule.** Every live, historical, comparison, pace, duration, distance, elevation, grade, or physiological figure uses `.monospacedDigit()` (`font-variant-numeric: tabular-nums` on web) so columns align vertically and scrubbable readouts never shift horizontally as values change.

## Layout

RunLab follows a native iOS **Operate 4-tab shell** (`RootTabView.swift`): `Overview`, `Workouts`, `Capture`, and `Lab`, with a persistent toolbar `Settings` gear button opening `SettingsSheetView` as a modal sheet. Manual console logging (`ManualConsoleEntrySheet`) and first-run onboarding (`OnboardingSheetView`) also present as native sheets.

- **Spacing Scale (`RunLabSpacing`):** Built on a strict 4pt base unit—`xs` (`4pt`), `sm` (`8pt`), `md` (`12pt`), `lg` (`16pt`), `xl` (`24pt`), and `xxl` (`32pt`).
- **Page & Section Rhythm:** Primary scroll containers (such as `OverviewTabView`) use `16pt` (`lg`) horizontal outer padding, `8pt` (`sm`) top padding, `32pt` (`xxl`) bottom padding, and `24pt` (`xl`) vertical spacing between major sections.
- **Card Grid & Padding:** Cards pad internally by `16pt` (`lg`). Two-column summary grids use flexible columns with `12pt` (`md`) spacing (`LazyVGrid`). Internal element stacks tighten to `12pt` (`md`) between blocks, `8pt` (`sm`) between rows, and `4pt` (`xs`) within label/value pairs.
- **Adaptive Dynamic Type Reflow:** Horizontal clusters—`ProvenanceBadge` pairs, `MetricReadoutCard` value+unit rows, `FlatEquivalentDeltaBanner` header/comparison/footer rows, `DemoModeBanner`, and permission button bars—wrap in `ViewThatFits(in: .horizontal)` and explicitly switch to vertical `VStack` stacks when `dynamicTypeSize.isAccessibilitySize` is true.
- **Touch Targets:** Every interactive control—buttons, dismiss icons, `Exit Demo`, tappable cards, and banner actions—enforces a minimum `44×44pt` hit target (`minHeight: 44` / `minWidth: 44` with explicit `.contentShape(...)`).
- **Mobile-Only Scope:** RunLab targets iPhone (iOS 17.0+) portrait layout natively without fixed desktop breakpoints; `390pt` is reserved exclusively for the exported `RunShareCardPoster` width.

## Elevation & Depth

**Zero shadows on interactive UI.** RunLab separates hierarchy purely through flat tonal stepping and crisp 1pt hairline borders—never drop shadows, blurred glows, or frosted glass stacks inside content cards.

- **Base Canvas (Level 0):** `canvas-bg` (`#0B0D11` dark / `systemGroupedBackground` light).
- **Primary Surface (Level 1):** `surface-primary` (`#141821` dark / `#FFFFFF` light) bordered by a `1pt` inner `hairline-border` stroke via `.runLabSurface()`.
- **Elevated Surface (Level 2):** `surface-elevated` (`#1B212E` dark / `tertiarySystemGroupedBackground` light) bordered by the same `1pt` `hairline-border`, reserved for top-priority hero cards (`.runLabSurface(elevated: true)`) and secondary buttons.
- **Banners & Tinted Chips:** Use translucent tinted washes (`0.10`–`0.14` opacity of the semantic hue) paired with matching `0.28`–`0.35` opacity hairline strokes (`0.75pt` on compact pills, `1pt` on banners).
- **Sole Shadow Exception:** `RunShareCardView.swift` applies a soft ambient shadow (`rgba(0, 0, 0, 0.32)`, radius `18pt`, offset `0, 10pt`) exclusively to the previewed share-card poster inside its modal export sheet so the exported image reads as a distinct artifact floating over the sheet canvas.

### Motion Notes
Motion is minimal and functional, respecting iOS Reduce Motion defaults. Onboarding step transitions use `.easeInOut(duration: 0.25)` (`OnboardingSheetView.swift`); button press feedback uses direct opacity shifts (`0.82` on `RunLabPrimaryButtonStyle`, `0.72` on `RunLabSecondaryButtonStyle`) rather than bouncy scale transforms.

### Named Rules

**The Flat-Hairline Rule.** Interactive surfaces never cast drop shadows and never nest inside another `.runLabSurface()`. Establish containment using a single surface tier, a crisp `1pt` `hairline-border`, internal `1pt` horizontal hairline rules, and spacing—never card-inside-card stacks.

## Shapes

Every interactive container uses **continuous-corner squircles** (`RoundedRectangle(..., style: .continuous)`) matched to native iOS hardware geometry, paired with full capsules for metadata pills.

- **Card Containers (`card`, `16pt`):** All `.runLabSurface()` cards, `MetricReadoutCard`, `UnavailableMetricRow`, `FlatEquivalentDeltaBanner`, and `HealthPermissionGuidanceCard`.
- **Compact Controls & Banners (`compact`, `12pt`):** `RunLabPrimaryButtonStyle`, `RunLabSecondaryButtonStyle`, `DemoModeBanner`, `SyncStatusBanner`, and inset tile sub-surfaces inside grids (tinted background fills without outer `.runLabSurface()` borders).
- **Capsules (`pill`, `9999pt`):** `ProvenanceBadge` pills, `QualityFlag` warning pills, `Withheld` badges, and signed delta capsules inside `FlatEquivalentDeltaBanner`.
- **Strokes:** `1pt` `strokeBorder` on cards, secondary buttons, and banners; `0.75pt` `strokeBorder` on compact provenance and quality capsules so tiny pills stay crisp without heavy outlines.

## Components

Every component is built from SwiftUI primitives with native accessibility labels that combine title, value, unit, provenance, and quality flags into a single coherent VoiceOver utterance.

### Primary & Secondary Buttons
Tactile, flat, full-height controls built for confident thumb taps after a run.
- **Shape:** Continuous rounded rectangle (`12pt` radius), minimum height `44pt`, horizontal padding `16pt`.
- **Primary (`RunLabPrimaryButtonStyle`):** `tint` background, `on-tint` foreground, `.subheadline.weight(.semibold)`. Opacity `0.82` when pressed; `0.40` when disabled.
- **Secondary (`RunLabSecondaryButtonStyle`):** `surface-elevated` background, `1pt` `hairline-border`, `.primary` foreground (`.secondary` when disabled), `.subheadline.weight(.medium)`. Opacity `0.72` when pressed.

### Provenance Badge (`ProvenanceBadge.swift`)
Compact, color-independent pill pair identifying data origin and optional caution flags.
- **Shape:** Full capsule (`9999pt`), padding `3pt` vertical × `8pt` horizontal, `0.75pt` border at `0.28`–`0.32` opacity of the pill tint, background wash at `0.13`–`0.14` opacity.
- **Origin Labels & Icons:** `Watch` (`applewatch`), `Treadmill` (`figure.indoor.run`), `Manual` (`pencil.line`), `Derived` (`function`), `Experimental` (`flask`). Uses `shortBadge` in compact card contexts and `displayName` when expanded.
- **Optional Warning Pill:** Shown only when `quality.showsWarningPill` is true (`exploratoryTeen`, `partial`, `gap`, `syntheticDemo`). Always pairs an SF Symbol icon with text label so color is never the sole indicator.
- **Reflow:** `ViewThatFits(in: .horizontal)` pairs pills horizontally when room permits and stacks vertically when constrained or at accessibility Dynamic Type sizes.

### Metric Readout Card (`MetricCard.swift` — `MetricReadoutCard`)
The core instrument tile for displaying a single physiological or performance figure.
- **Container:** `surface-primary`, `16pt` continuous radius, `16pt` internal padding, `1pt` `hairline-border`, minimum height `44pt`.
- **Anatomy:** Top row with `.subheadline.weight(.medium)` secondary title and optional `chevron.right` disclosure indicator when tappable; `.title2.weight(.semibold).monospacedDigit()` value + `.subheadline.weight(.medium)` secondary unit (vertical stack at accessibility sizes); optional `.footnote.monospacedDigit()` subtitle; trailing `ProvenanceBadge(compact: true)`.
- **Interaction:** Tappable cards wrap in `.buttonStyle(.plain)` with `.isButton` trait and `"Opens metric details."` hint.

### Withheld Metric Row (`MetricCard.swift` — `UnavailableMetricRow`)
Explicit scientific refusal replacing fabricated estimates when data are missing or ineligible.
- **Container:** `surface-primary` card (`16pt` radius, `16pt` padding) by default, or borderless inline row when `showsSurface: false` inside an existing card.
- **Anatomy:** Leading `info.circle` icon, bold `.subheadline` title paired with a neutral `Withheld` capsule (`Color.secondary.opacity(0.14)`), `.footnote` reason explaining why it was withheld, optional actionable guidance, and optional `.caption2.monospaced()` method version identifier.

### Flat-Equivalent Delta Banner (`FlatEquivalentDeltaBanner.swift`)
RunLab's flagship comparison strip contrasting actual hilly treadmill duration against estimated flat-equivalent finishing time.
- **Container:** `surface-primary`, `16pt` continuous radius, `16pt` internal padding, `1pt` `hairline-border`.
- **Anatomy:** Header (`Flat-Equivalent Time` + compact `Experimental` `ProvenanceBadge` + optional chevron); side-by-side `Actual` and `Flat-Equiv.` `.title2.monospacedDigit()` columns joined by `arrow.right` (collapsing to vertical `arrow.down` stack at accessibility sizes); `1pt` horizontal `hairline-border` divider; footer showing a semantic delta capsule (`positive-delta` if faster, `warning` if slower, `.secondary` if within `0.5s`) paired with equivalent elevation gain (`mountain.2` in `incline` amber).

### Demo Mode Ribbon (`DemoModeBanner.swift`)
Persistent caution bar visible exclusively when synthetic demo workouts are active.
- **Container:** `demo-banner-bg` translucent amber fill, `12pt` continuous radius, `1pt` `warning` stroke at `0.35` opacity, minimum height `44pt`.
- **Anatomy:** `testtube.2` icon in `warning` amber, concise copy (`"Demo Mode — Synthetic Data (Isolated from Apple Health)"`), and a `44×44pt`-minimum `Exit Demo` text button on the trailing edge (stacks vertically at accessibility sizes).

### Sync Status Banner & Empty State (`StateBannerViews.swift`)
Operational chrome for HealthKit/BLE state, import progress, and zero-workout guidance.
- **SyncStatusBanner:** `12pt` radius, `0.10` opacity semantic tint wash + `0.28` opacity `1pt` border (`info` cyan, `syncing` volt spinner, `warning` amber, `error` coral, `success` emerald), optional `44×44pt` dismiss `xmark`, optional inline action button.
- **HealthPermissionGuidanceCard:** `16pt` `.runLabSurface()` card detailing read-only HealthKit scope (`"Path: Health app → Sharing → Apps → RunLab"`) with `RunLabPrimaryButtonStyle` and optional `RunLabSecondaryButtonStyle` actions.
- **RunLabEmptyStateView:** Native `ContentUnavailableView` with primary `Connect Treadmill` button, secondary `Log Manual Console Run` button, and plain volt `Explore Demo Mode` action.

### Navigation (`RootTabView.swift`)
Standard iOS 4-tab `TabView` tinted with `RunLabTheme.tint`: `Overview` (`gauge.with.dots.needle.33percent`), `Workouts` (`figure.indoor.run`), `Capture` (`dot.radiowaves.left.and.right`), and `Lab` (`waveform.path.ecg`). Settings lives in a toolbar gear icon on each tab.

### Named Rules

**The Provenance-Always Rule.** Every displayed physiological or performance figure carries a `ProvenanceBadge` (Watch, Treadmill, Manual, Derived, or Experimental) combining an SF Symbol icon, short label, and role tint so origin and uncertainty remain readable without relying on color alone.

**The Honest-Withholding Rule.** Missing inputs (such as absent incline), insufficient duration, or unmet physiological criteria never trigger fabricated defaults or `0%` substitutions; render `UnavailableMetricRow` with a clear `Withheld` capsule, plain-language reason, guidance, and method version instead.

## Do's and Don'ts

### Do:
- **Do** use `RunLabTheme` adaptive tokens so every screen preserves contrast across Dark (default), Light, and System appearance preferences.
- **Do** enforce `The One-Tint Rule`—keep Electric Volt (`tint`) exclusively on primary buttons, active tabs, sync spinners, and key inline CTAs.
- **Do** enforce `The Provenance-Always Rule`—attach a `ProvenanceBadge` with both SF Symbol icon and text label to every displayed metric, alongside `QualityFlag` warning pills whenever `showsWarningPill` is true.
- **Do** enforce `The Honest-Withholding Rule`—display `UnavailableMetricRow` with reason, guidance, and method version when data are missing or ineligible.
- **Do** apply `.monospacedDigit()` (`font-variant-numeric: tabular-nums`) to every changing or aligned numeric readout and pair `ViewThatFits` with `dynamicTypeSize.isAccessibilitySize` fallbacks.
- **Do** enforce minimum `44×44pt` touch targets on every interactive control, card, icon button, and banner action.
- **Do** keep `DemoModeBanner` visibly anchored whenever synthetic demo data are active so synthetic metrics are never mistaken for real Apple Health records.
- **Do** keep interactive UI flat with `1pt` `hairline-border` separation and zero nested `.runLabSurface()` cards (`The Flat-Hairline Rule`).

### Don't:
- **Don't** add coaching prompts, target HR zones, personalized training speeds, workout ratings, RPE questionnaires, activity rings, streaks, or gamification badges.
- **Don't** write synthetic, derived, or experimental estimates to Apple HealthKit, and never send belt speed or incline control commands (`0x2AD9`) over Bluetooth FTMS.
- **Don't** hardcode `.font(.system(size: ...))` point sizes on interactive screens (the sole permitted exceptions are `RunShareCardPoster`'s fixed `390pt` `ImageRenderer` export and `RunCalendarView`'s `.xxxLarge` day-number cap).
- **Don't** nest one `.runLabSurface()` card inside another; use spacing, `1pt` hairline rules, or borderless `UnavailableMetricRow(showsSurface: false)` rows inside cards.
- **Don't** apply drop shadows or glowing effects to interactive cards, buttons, or charts; the preview shadow in `RunShareCardView.swift` is export-sheet-only.
- **Don't** rely on color alone to communicate provenance, warning state, or faster/slower deltas—always include the paired SF Symbol icon and descriptive label.
- **Don't** substitute `0%` incline or fabricated placeholder numbers when treadmill grade or Watch telemetry is missing; withhold the metric honestly.
- **Don't** reuse `heart-rate`, `speed`, `incline`, or `vo2` channel hues for decorative backgrounds or unrelated UI chrome.
