---
version: 1
slug: "runlab-runlabapp-swift"
primary_target: "RunLab/RunLabApp.swift"
related_targets: []
---

# RunLab iOS App Surface Brief

- **Scope:** Native iOS SwiftUI application (`RunLab/`), 4-tab Operate architecture (`Overview`, `Workouts`, `Capture`, `Lab`) plus toolbar `Settings`.
- **Visitor Mode:** Operate (code-led native iOS build).
- **Audience & Job:** High school BME student and private TestFlight indoor runners inspecting treadmill + Apple Watch runs to understand fitness (VO₂ max), flat-equivalent finishing times, race predictions, automatic intervals, and Watch-vs-treadmill measurement agreement without coaching bloat.
- **Constraints:** Native iOS HIG controls, Dynamic Type, dark-mode-first with clean light-mode support, SF Symbols, 44pt targets, zero HealthKit writes, zero BLE treadmill control commands, explicit provenance tagging on every figure, Demo Mode strictly isolated from real data.

## Direction contract

THESIS: RunLab is a dark, instrument-grade personal physiology lab inside native iOS—refusing generic fitness-ring gamification and coaching cards by foregrounding real synchronized multi-channel traces, honest provenance tags, and explicit scientific refusal when data are insufficient.

OWN-WORLD: Deep carbon-obsidian dark ground (`#0B0D11`), elevated graphite surfaces (`#141821` / `#1B212E`), crisp hairline separators, one committed electric-volt tint (`#C8FF2E` in dark / `#3D7A00` in light) strictly for primary actions and active selection, paired with disciplined telemetry channel hues: Heart Rate crimson (`#FF4D6D`), Speed cyan (`#38BDF8`), Incline amber (`#F59E0B`), and Estimated VO₂ violet (`#A78BFA`). Every figure carries a compact, color-independent provenance pill (Watch / Treadmill / Manual / Derived / Experimental) and tabular numerals (`monospacedDigit`).

STORY: Opening the app after a treadmill run immediately shows what Apple and Strava missed—actual vs flat-equivalent finishing time, indoor VO₂ max with uncertainty bounds, decoupled race predictions, and Watch-vs-treadmill agreement—letting the runner scrub synchronized charts, confirm matches, or export clean CSV for research.

FIRST VIEWPORT: Standard iOS `TabView` (`Overview`, `Workouts`, `Capture`, `Lab`) with large navigation title and Settings gear button. Overview opens directly on the latest run's flat-equivalent time comparison strip and primary metrics, followed by the experimental VO₂ max summary with eligibility/uncertainty disclosure, decoupled race predictions, and weekly indoor volume—with a clear non-intrusive Demo Mode ribbon only when synthetic data are active. Signature interaction: synchronized multi-channel Swift Charts telemetry inspector with drag-to-scrub vertical hairline reading out aligned HR, Speed, Incline, and Estimated VO₂ at the exact second while shading dropouts and bracketing auto-detected intervals.

FORM: Native iOS Operate 4-tab shell + synchronized multi-channel telemetry inspector; code-led native HIG architecture; seed: none (pinned) "Premium, dark, Apple Fitness-inspired; native SwiftUI, iPhone-only; no coaching prompts or effort ratings".

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
