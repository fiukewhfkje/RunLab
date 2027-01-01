---
name: RunLab
description: An instrument-grade personal running physiology lab for native iOS—dark carbon-obsidian surfaces, one electric-volt tint, clear flat-pace comparisons, and synchronized multi-channel telemetry.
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
    typography: "{typography.headline}"
    rounded: "{rounded.pill}"
    padding: "8pt 16pt"
    height: "50pt"
  button-secondary:
    backgroundColor: "{colors.surface-elevated}"
    rounded: "{rounded.pill}"
    padding: "8pt 16pt"
    height: "50pt"
  delta-banner:
    backgroundColor: "{colors.surface-primary}"
    rounded: "{rounded.card}"
    padding: "16pt"
  sync-banner:
    rounded: "{rounded.compact}"
    padding: "8pt 12pt"
    height: "44pt"
---

# Design System: RunLab

## Overview

**Creative North Star: "The Calibration Bench"**

RunLab looks and behaves like a quiet, dark biomedical calibration bench inside native iOS. Carbon-obsidian backgrounds recede completely so synchronized physiological traces, flat-pace comparisons, and crisp telemetry rows carry every visual decision. Every surface earns its pixel by answering a question Apple Fitness and Strava leave unanswered for indoor treadmill runners—without coaching prompts, workout ratings, activity rings, streaks, or motivational copy.

Density is deliberate and scannable rather than airy or decorative. Data tables and readout cards rely on flat tonal steps between canvas and surface, native SF Pro typography scaled with Dynamic Type, and tabular monospaced digits so numbers never jitter while scrubbing multi-channel telemetry charts. Where evidence is missing or eligibility criteria are unmet, the interface refuses to guess and withholds the estimate with a plain-language reason instead of a placeholder zero.

The visual system is dark-mode-first (defaulting to Dark in `AppearancePreference`) while providing dedicated, high-contrast light-mode adaptive pairs for tint, telemetry channels, and semantic status colors. It uses SwiftUI native navigation chrome and standard SF Symbols.

**Key Characteristics:**
- Dark canvas with restrained graphite surface tiers and a subtle light-mode-only shadow on elevated surfaces.
- One committed electric-volt tint reserved strictly for primary actions, active tabs, and selection state.
- Four disciplined, color-distinct telemetry channels paired with SF Symbol icons and concise labels.
- Native SF Pro / Dynamic Type hierarchy with tabular numerals (`monospacedDigit`) on every changing readout.
- Zero nested cards, zero coaching or gamification tropes, and explicit withholding whenever inputs fall short.
- Isolated `Overview` skeleton loading state (`OverviewSkeleton`) respecting Reduce Motion.

## Colors

A dark-first, low-glare neutral chassis paired with one high-visibility action tint and disciplined semantic hues for physiology channels and data provenance. All dark-primary tokens live normatively in the frontmatter above and originate in `RunLab/Theme/RunLabTheme.swift`.

### Primary
- **Primary (`tint`)**: Primary action fill (`RunLabPrimaryButtonStyle`), active `TabView` selection tint, syncing progress indicator, and key accents. Always paired with **`on-tint`** foreground text.

### Telemetry Channels
- **Heart Rate Crimson (`heart-rate`)**: Dedicated strictly to heart rate traces, HR summary accents, and the Apple Health heart icon.
- **Belt Speed Cyan (`speed`)**: Dedicated to speed/pace curves, informational sync banners, and speed metrics.
- **Incline Amber (`incline`)**: Dedicated to treadmill grade/incline curves and the equivalent elevation gain mountain icon.
- **Estimated VO₂ Violet (`vo2`)**: Dedicated to indoor submaximal VO₂ max curves and estimates.

### Semantic Status & Provenance
- **Positive Delta Emerald (`positive-delta`)**: Faster flat-pace deltas, successful sync notices, and `.good` quality indicators.
- **Caution Amber (`warning`)**: Slower flat-pace deltas and warning quality flags (`exploratoryTeen`, `partial`, `syntheticDemo`, `stale`, `interpolated`, `ambiguous`, `insufficientData`).
- **Signal Gap Coral (`critical`)**: Sync error banners and `.gap` telemetry dropout pills.
- **Watch Sky (`provenance-watch`)**: Direct Apple Watch HealthKit measurements and Apple Health VO₂ max series (`applewatch` icon).
- **Treadmill Mint (`provenance-treadmill`)**: Retained as a token in `RunLabTheme.swift` (`figure.run` symbol mapping in `MeasurementProvenance`); not currently referenced in active consumer UI views after Bluetooth removal.

### Neutral
- **Canvas (`canvasBackground`)**: Primary app background canvas behind scroll views and lists.
- **Primary Surface (`surfacePrimary`)**: Default card fill applied by `.runLabSurface()`.
- **Elevated Surface (`surfaceElevated`)**: Elevated card fill (`.runLabSurface(elevated: true)`).
- **Inset Surface (`surfaceInset`)**: Secondary capsule button fill (`RunLabSecondaryButtonStyle`) and inset controls.
- **Hairline Border (`hairlineBorder`)**: Subtle stroke token available for hairline dividers and rules.

### Light-Mode Adaptive Variants (`RunLabTheme.swift`)

RunLab supports `Light` and `System` (`Auto`) appearance modes via `UIColor` trait providers in `RunLabTheme.swift`. Foreground colors shift to deeper hues in light mode to preserve contrast on light grouped card surfaces.

| Token | Light Adaptive Role (`RunLabTheme.swift`) |
| --- | --- |
| `canvasBackground` | `systemGroupedBackground` |
| `surfacePrimary` | `secondarySystemGroupedBackground` |
| `surfaceElevated` | `secondarySystemGroupedBackground` |
| `surfaceInset` | `#EFEFF4` |
| `hairlineBorder` | `rgba(0, 0, 0, 0.08)` |
| `tint` (Deep Olive-Volt) | `#356B00` |
| `onTint` | `#FFFFFF` |
| `heartRate` | `#BE123C` |
| `speed` | `#0369A1` |
| `incline` | `#9A3412` |
| `vo2` | `#6D28D9` |
| `positiveDelta` | `#065F46` |
| `warning` | `#92400E` |
| `critical` | `#B91C1C` |
| `provenanceWatch` | `#1D4ED8` |
| `provenanceTreadmill` | `#065F46` (defined in theme; unused in current UI) |

### Named Rules

**The One-Tint Rule.** Electric Volt (`tint`) appears strictly on primary action buttons, the active tab item, syncing progress spinners, and key inline call-to-action links—never as card backgrounds, decorative accents, or chart series fills. Its rarity makes interactive intent unmistakable across dense telemetry screens.

## Typography

**Display & Body Font:** SF Pro (native iOS system font via SwiftUI text styles)
**Label / Method Code Font:** SF Mono (native iOS `.monospaced()` design for method version identifiers such as `vo2_submax_leger_mercier_nes_v1`)

**Character:** Unadorned, instrument-grade native iOS typography. RunLab relies entirely on semantic Dynamic Type text styles so every interactive view scales seamlessly from `xSmall` through accessibility sizes without hardcoded point sizes.

### Hierarchy
- **Display (`.largeTitle`, Bold `700`, `34pt` default, `monospacedDigit`)**: Hero numerical readouts on Overview cards (flat-equivalent summary and primary VO₂ max figure) and native large navigation titles.
- **Title (`.title2`, Bold/Semibold, `monospacedDigit`)**: Hero card headlines and primary `Flat Pace` value inside `FlatEquivalentDeltaBanner`. Allows `lineLimit(2)` and `minimumScaleFactor(0.8)` only to avoid truncating wide formatted numbers at large text sizes.
- **Headline (`.headline`, Semibold `600`, `17pt` default)**: Card headers, button labels (`RunLabPrimaryButtonStyle`, `RunLabSecondaryButtonStyle`), and empty-state guidance headings.
- **Body (`.subheadline`, Regular `400` / Medium `500` / Semibold `600`, `15pt` default)**: Row labels, subtitles, units beside values, and card titles.
- **Footnote (`.footnote`, Regular `400` / Medium `500`, `13pt` default, `monospacedDigit` when numeric)**: Supporting subtitles, delta pills, elevation callouts, and `SyncStatusBanner` headlines.
- **Label (`.caption` / `.caption2`, Medium `500`)**: Compact warning quality labels, chart legends, and grade/comparison captions.
- **Method Code (`.caption2.monospaced()`, Regular `400`, `11pt` default)**: Reproducible algorithm version tags where shown.

### Exceptions Grounded in Implementation
- **Calendar Day-Number Cap:** `RunCalendarView.swift` caps calendar grid day numerals at `.dynamicTypeSize(...DynamicTypeSize.xxxLarge)` so 7-column month grids stay aligned and legible on compact phones.
- **Export-Only Share Poster:** `RunShareCardPoster` (`RunLab/Views/Workouts/RunShareCardView.swift`) is the sole surface permitted to use explicit `.system(size:)` point values (ranging `8.5pt`–`40pt`), because it renders a fixed `390pt`-wide image export via `ImageRenderer`. No interactive screen may copy this pattern.

### Named Rules

**The Tabular-Telemetry Rule.** Every live, historical, comparison, pace, duration, distance, elevation, grade, or physiological figure uses `.monospacedDigit()` (`font-variant-numeric: tabular-nums` on web) so columns align vertically and scrubbable readouts never shift horizontally as values change.

## Layout

RunLab follows a native iOS **3-tab shell** (`RootTabView.swift`): `Overview`, `Workouts`, and `Progress`, with a persistent toolbar `Settings` gear button opening `SettingsSheetView` as a modal sheet. Manual console logging (`ManualConsoleEntrySheet`) and first-run onboarding (`OnboardingSheetView`) also present as native sheets. (The earlier 4-tab layout with `Capture` and `Lab` is archived at git tag `pre-bluetooth-removal`.)

- **Spacing Scale (`RunLabSpacing`):** Built on a strict 4pt base unit—`xs` (`4pt`), `sm` (`8pt`), `md` (`12pt`), `lg` (`16pt`), `xl` (`24pt`), and `xxl` (`32pt`).
- **Page & Section Rhythm:** Primary scroll containers (such as `OverviewTabView`) use `16pt` (`lg`) horizontal outer padding, `8pt` (`sm`) top padding, `32pt` (`xxl`) bottom padding, and `24pt` (`xl`) vertical spacing between major sections.
- **Card Grid & Padding:** Cards pad internally by `16pt` (`lg`). Two-column summary grids use flexible columns with `12pt` (`md`) spacing (`LazyVGrid`). Internal element stacks tighten to `12pt` (`md`) between blocks, `8pt` (`sm`) between rows, and `4pt` (`xs`) within label/value pairs.
- **Adaptive Dynamic Type Reflow:** Horizontal clusters—`FlatEquivalentDeltaBanner` rows, `OverviewTabView` compact metrics/trend rows, `OverviewSkeleton` trend columns, and `SettingsSheetView` profile rows—wrap in `ViewThatFits(in: .horizontal)` or switch to vertical stacks when `dynamicTypeSize.isAccessibilitySize` is true.
- **Touch Targets:** Every interactive control—buttons, dismiss icons, `Exit Demo`, tappable cards, and banner actions—enforces a minimum `44×44pt` hit target (`minHeight: 44` / `minWidth: 44` with explicit `.contentShape(...)`).
- **Mobile-Only Scope:** RunLab targets iPhone (iOS 17.0+) portrait layout natively without fixed desktop breakpoints; `390pt` is reserved exclusively for the exported `RunShareCardPoster` width.

## Elevation & Depth

RunLab separates hierarchy primarily through flat tonal stepping—adding only a restrained light-mode shadow on elevated cards and a subtle dot shadow on the race-prediction range indicator.

- **Base Canvas (Level 0):** `canvasBackground`.
- **Primary Surface (Level 1):** `surfacePrimary` via `.runLabSurface()`.
- **Elevated Surface (Level 2):** `surfaceElevated` via `.runLabSurface(elevated: true)` (adds a subtle light-mode-only shadow: `Color.black.opacity(0.05)`, radius `10`, y `3`).
- **Inset Surface:** `surfaceInset` for `RunLabSecondaryButtonStyle` capsules and inset controls.
- **Banners & Tinted Chips:** Use translucent tinted washes (`0.10`–`0.14` opacity of the semantic hue) paired with matching `0.28` opacity `1pt` stroke borders on `SyncStatusBanner`.
- **Export Preview & Range Marker:** `RunShareCardView.swift` applies an ambient shadow (`rgba(0, 0, 0, 0.32)`, radius `18pt`, offset `0, 10pt`) to the exported poster preview; `RacePredictionDetailSheet.swift` adds a small `3pt` tinted shadow under the range marker dot.

### Motion Notes
Motion is minimal and functional, respecting `accessibilityReduceMotion`. `RunLabPrimaryButtonStyle` and `RunLabSecondaryButtonStyle` use subtle press scale (`0.98`) and opacity shifts (`0.85`) when Reduce Motion is off. `OverviewSkeleton` uses a gentle pulsing opacity animation disabled when Reduce Motion is on.

### Named Rules

**The Flat-Surface Rule.** Interactive cards never nest inside another `.runLabSurface()`. Establish containment using a single surface tier, internal `Divider()` rules, and spacing—never card-inside-card stacks.

## Shapes

Every interactive container uses **continuous-corner squircles** (`RoundedRectangle(..., style: .continuous)`) matched to native iOS hardware geometry, paired with full capsules for primary/secondary buttons and delta pills.

- **Card Containers (`RunLabRadius.card`, `20pt`):** All `.runLabSurface()` cards, `FlatEquivalentDeltaBanner`, and the `OverviewTabView` `"Missing workouts?"` Health access hint card.
- **Compact Banners (`RunLabRadius.compact`, `14pt`):** `SyncStatusBanner`.
- **Capsules (`9999pt`):** `RunLabPrimaryButtonStyle`, `RunLabSecondaryButtonStyle`, and delta capsules inside `FlatEquivalentDeltaBanner`.

## Components

Every component is built from SwiftUI primitives with native accessibility labels combining values, units, and context into coherent VoiceOver utterances.

### Primary & Secondary Buttons (`RunLabTheme.swift`)
Tactile, capsule controls built for confident thumb taps after a run.
- **Shape:** Full `Capsule()`, minimum height `50pt`, horizontal padding `16pt`, vertical padding `8pt`.
- **Primary (`RunLabPrimaryButtonStyle`):** `tint` fill, `onTint` foreground, `.headline.weight(.semibold)`. Disabled opacity `0.40`; pressed scale `0.98` (when Reduce Motion is off) and opacity `0.85`.
- **Secondary (`RunLabSecondaryButtonStyle`):** `surfaceInset` fill, `.primary` foreground (`.secondary` when disabled), `.headline.weight(.semibold)`.

### Flat-Equivalent Pace Banner (`FlatEquivalentDeltaBanner.swift`)
RunLab's comparison strip contrasting flat-equivalent pace against actual pace and average grade.
- **Container:** `.runLabSurface()`, `16pt` padding, full-width leading alignment.
- **Anatomy:** `Flat Pace` title, `.title2.bold().monospacedDigit()` flat pace readout, `"vs <actual> · <grade> grade"` caption, trailing signed pace delta pill (`positiveDelta` when faster, `warning` when slower, `.secondary` near zero), and climb readout (`mountain.2` in `incline` amber) with optional disclosure chevron. Reflows vertically via `ViewThatFits(in: .horizontal)`. Displays a `Label` warning line only when `quality.showsWarningPill` is true (`exploratoryTeen`, `partial`, `gap`).

### Sync Status Banner & Empty State (`StateBannerViews.swift`)
Operational chrome for HealthKit sync state and zero-workout guidance.
- **SyncStatusBanner:** `RunLabRadius.compact` radius, `0.10` opacity semantic tint wash + `0.28` opacity `1pt` border (`info` cyan, `syncing` volt spinner, `warning` amber, `error` coral, `success` emerald), optional `44×44pt` dismiss `xmark`, optional inline action button.
- **RunLabEmptyStateView:** Native `ContentUnavailableView` with an optional secondary `Log a Run` button (`RunLabSecondaryButtonStyle`).

### Core Screens & Flows
- **`OverviewTabView` (`Overview` tab):** Displays `OverviewSkeleton` during launch/initial empty sync, `"Missing workouts?"` Health access hint card (with `Open Health` and `Don’t show again` after an empty full sync), `Latest Workout` hero card with optional flat-pace footer, running trends, indoor race predictions (`RacePredictionDetailSheet`), and recent workouts.
- **`WorkoutsTabView` (`Workouts` tab):** Segmented `List | Calendar` toggle (`RunCalendarView`), activity and `Review` filter chips, month-grouped workout rows, `WorkoutDetailView` (with `SynchronizedChartsView`, `SegmentInspectorView`, `RunShareCardView`), and delete dialogs distinguishing RunLab-only vs. RunLab & Health removal for exported manual runs/walks.
- **`LabTabView` (`Progress` tab):** Segmented `Trends | PRs` picker (`TrendsAndComparisonSectionView`, `PersonalRecordsSectionView`) plus toolbar `Compare runs` sheet (`RunCompareView`).
- **`OnboardingSheetView`:** Single-purpose first-run Apple Health read-only connection screen (`Connect Apple Health` / `Try Again`).
- **`ManualConsoleEntrySheet`:** Log standalone indoor/outdoor runs or walks or edit console distance, duration, grade/incline, and notes on existing runs. On Health write denial/failure for a first standalone manual save, preserves the local record and presents a `"Saved in RunLab Only"` alert with an `Open Health` recovery button.
- **`SettingsSheetView`:** Segmented `Imperial | Metric` units picker, `Dark | Light | Auto` appearance picker, `Age` (stepper + field) and `Max HR` profile fields (no redundant observed-Max-HR row), Apple Health `Last Sync` / `Sync Now` / `Open Apple Health`, and Storage summary with `Restore Hidden Workouts` and `Delete All Saved Workouts`.
- **`New Max HR` alert (`RootTabView.swift`):** Presented after launch/sync/sheet dismissal when `ObservedMaxHeartRateDetector` finds a qualifying sustained (`15s+`) non-cadence-locked heart rate at least `+3 bpm` above baseline (and above any dismissed value). Offers `Use <bpm> bpm` and `Cancel`.

### Navigation (`RootTabView.swift`)
Standard iOS 3-tab `TabView` tinted with `RunLabTheme.tint`: `Overview` (`gauge.with.dots.needle.33percent`), `Workouts` (`list.bullet`), and `Progress` (`chart.line.uptrend.xyaxis`). Settings lives in a toolbar gear icon on each tab; `Overview` and `Workouts` also include a `+` button for manual workout logging.

### Named Rules

**The Honest-Withholding Rule.** Missing inputs (such as absent incline), insufficient duration, or unmet physiological criteria never trigger fabricated defaults or `0%` substitutions; withhold the estimate with a plain-language reason instead.

## Do's and Don'ts

### Do:
- **Do** use `RunLabTheme` adaptive tokens so every screen preserves contrast across Dark (default), Light, and System (`Auto`) appearance preferences.
- **Do** enforce `The One-Tint Rule`—keep Electric Volt (`tint`) exclusively on primary buttons, active tabs, sync spinners, and key accents.
- **Do** pair warning states and faster/slower deltas with text labels or SF Symbols so color is never the sole indicator.
- **Do** enforce `The Honest-Withholding Rule`—withhold estimates when data are missing or ineligible rather than substituting placeholder values.
- **Do** apply `.monospacedDigit()` to every changing or aligned numeric readout and pair `ViewThatFits` with `dynamicTypeSize.isAccessibilitySize` fallbacks.
- **Do** enforce minimum `44×44pt` touch targets on every interactive control, card, icon button, and banner action.
- **Do** keep cards flat with zero nested `.runLabSurface()` cards (`The Flat-Surface Rule`).

### Don't:
- **Don't** add coaching prompts, target HR zones, personalized training speeds, workout ratings, RPE questionnaires, activity rings, streaks, or gamification badges.
- **Don't** write synthetic, derived, or experimental estimates to Apple HealthKit, and never include Bluetooth in the consumer `RunLab` build.
- **Don't** hardcode `.font(.system(size: ...))` point sizes on interactive screens except `@ScaledMetric`-backed hero/icon sizes and the export/calendar exceptions (`RunShareCardPoster`, `RunCalendarView`).
- **Don't** nest one `.runLabSurface()` card inside another; use spacing and `Divider()` rules inside cards.
- **Don't** rely on color alone to communicate warning states or faster/slower deltas—always include text labels or SF Symbol icons.
- **Don't** substitute `0%` incline or fabricated placeholder numbers when treadmill grade or Watch telemetry is missing; withhold the metric honestly.
- **Don't** reuse `heart-rate`, `speed`, `incline`, or `vo2` channel hues for decorative backgrounds or unrelated UI chrome.
