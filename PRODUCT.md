# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Stack

Swift 6, SwiftUI, Swift Charts, HealthKit (read-only), CoreBluetooth (FTMS read-only), and a local cross-platform Swift Package (`RunLabCore`, iOS 17+ / macOS 14+) for deterministic native unit testing without requiring an iOS Simulator. Project generated via XcodeGen (`project.yml`).

## Users

Primary user: a high-school junior interested in biomedical engineering who runs indoors on a Bluetooth-capable treadmill (BowFlex T6 / FTMS-class) while recording workouts with an Apple Watch SE and iPhone 15, plus 10–15 private TestFlight testers (friends/family).

## Product Purpose

RunLab is a private, local-only native iOS application that closes documented gaps in Apple Fitness and Strava for indoor treadmill runners: estimating indoor cardiovascular fitness (VO₂ max), flat-equivalent finishing times on hilly treadmill runs, indoor race-time predictions, automatic running records with indoor and outdoor filters, synchronized multi-channel workout charts, automatic interval detection, and Watch-vs-treadmill measurement agreement analysis.

## Positioning

Apple Fitness excludes indoor treadmill workouts from Cardio Fitness (VO₂ max), and Strava excludes indoor treadmill workouts from Performance Predictions. RunLab combines read-only Apple HealthKit data with direct Bluetooth FTMS treadmill telemetry (or manual console entries) on-device to deliver transparent, provenance-labeled indoor running analytics backed by open laboratory validation (Trinity College Dublin dataset, CC BY 4.0).

## Operating Context

- Workouts are recorded with Apple's built-in Apple Watch Workout app (Indoor Run) while the iPhone optionally captures live read-only FTMS treadmill telemetry in the foreground, or the runner logs console totals afterward.
- Everything runs locally on the iPhone with zero accounts, servers, CloudKit sync, or third-party analytics.
- Users open the app after a run to learn what Apple and Strava could not tell them—without coaching prompts, workout ratings, or training plans.
- Demo Mode (strictly isolated synthetic workouts) lets the user explore every feature and demonstrate the app for friends or college admissions without polluting real data or Apple Health.

## Capabilities and Constraints

- **Read-only Apple HealthKit:** never writes experimental estimates or synthetic data to HealthKit.
- **Read-only Bluetooth FTMS (`0x1826` / `0x2ACC` / `0x2ACD`):** subscribe-only; never issues belt speed or incline commands (`0x2AD9`).
- **No coaching bloat:** personalized training speeds, target HR zones, workout effort/RPE scores, and training load are explicitly out of scope.
- **Scientific honesty:** strictly separate Measured (Watch / Treadmill), Manual Input, Derived, and Experimental Estimate values; never fabricate missing data (e.g., never substitute 0% incline when incline is missing); explicitly withhold estimates with clear explanations when eligibility criteria are unmet.
- **Decoupled race prediction:** race time predictions must not depend on estimated VO₂ max so VO₂ max estimation error does not contaminate race predictions.
- **Units & appearance (inferred default confirmed in thread):** miles/mph default (switchable to metric km/km/h); dark appearance initially (switchable to System/Light); minimum OS iOS 17.0.
- **Autonomous overnight assumptions:** tab organization (Overview, Workouts, Capture, Lab + Settings toolbar), visual tint selection, and default synthetic demo scenarios were chosen autonomously per user authorization ("just use your and the subagents' best judgement without me").

## Brand Commitments

- Name: **RunLab**
- Tone: precise, clear, honest sports physiology lab—approachable for an indoor runner, transparent about uncertainty, never preachy or gamified.

## Evidence on Hand

- Trinity College Dublin Human Performance Laboratory Graded Incremental Test Data (`doi:10.5281/zenodo.10841412`, CC BY 4.0) evaluated via reproducible Python validation script for VO₂ max and experimental lactate threshold models.
- Existing project documentation in `docs/Feasibility.md`, `docs/Architecture.md`, `docs/Methods.md`, and `AGENTS.md`.
- Physical BowFlex treadmill FTMS behavior and real Apple Watch SE HealthKit imports are unverified until physical device testing by the user.

## Product Principles

1. **Provenance is first-class:** every displayed figure tells the user whether it was directly measured, manually entered, derived, or experimentally estimated.
2. **Withhold rather than hallucinate:** missing incline, short duration, or low HR span produces a clear explanation instead of a fabricated number.
3. **Insight without obligation:** present post-run discoveries cleanly without nagging, coaching zones, or extra questionnaires.
4. **Native iOS craft:** respect iOS navigation, Dynamic Type, semantic dark/light surfaces, and Swift Charts legibility.
5. **Reproducible biomedical rigor:** calculations are pure, deterministic, unit-tested, and exportable to clean CSV for external analysis.

## Accessibility & Inclusion

- Dynamic Type across all screens with tabular monospaced digits for live and historical telemetry.
- Minimum 44×44 pt touch targets, VoiceOver labels carrying provenance and units, Reduce Motion respect, and color-independent provenance/quality indicators (text/icons alongside color).
