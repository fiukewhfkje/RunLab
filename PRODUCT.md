# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Stack

Swift 6, SwiftUI, Swift Charts, HealthKit (imports and optional manual workout saves), and a local cross-platform Swift Package (`RunLabCore`, iOS 17+ / macOS 14+) for deterministic native unit testing without requiring an iOS Simulator. Project generated via XcodeGen (`project.yml`).

> Live Bluetooth FTMS acquisition (CoreBluetooth) and manual Watch-to-treadmill matching UI have been removed from the public consumer app (zero Bluetooth in `RunLab`) and archived at git tag `pre-bluetooth-removal`. A separate private `RunLabPersonal` target (`research/Recorder/`) provides a Start/Finish T6 trace recorder with a quiet 2-minute pre-movement reset, no 90s pause timeout, and auto-save on disconnect.

## Users

Primary user: a student interested in biomedical engineering who runs indoors on a treadmill while recording workouts with an Apple Watch and iPhone, plus a small group of private TestFlight testers (friends/family).

## Product Purpose

RunLab is a private, local-only native iOS application for post-run analysis of Apple Watch workouts with a focus on indoor treadmill running: importing workouts across activities from Apple Health, logging manual console details (distance, duration, grade/incline, notes), preserving legacy saved treadmill sessions, and presenting transparent, provenance-labeled analytics including experimental indoor VO₂ max estimates, flat-equivalent pace when incline data exists, running records, synchronized workout charts, and run comparisons.

## Positioning

Apple Health and Fitness focus on outdoor runs for Cardio Fitness (VO₂ max) and provide limited post-run treadmill analytics. RunLab takes an **Apple Health-first** approach—reading existing Apple Watch workouts and optionally accepting manual console entries—to surface provenance-labeled summaries and experimental indoor models grounded in reproducible offline research (`research/`, Trinity College Dublin dataset, CC BY 4.0) without pretending consumer estimates match laboratory gas exchange.

## Operating Context

- Workouts are recorded with Apple's built-in Apple Watch Workout app and imported automatically via Apple Health (foreground sync and background delivery).
- Runners can optionally log standalone treadmill workouts or add/edit console distance, duration, grade/incline, and notes afterward via manual console entry.
- Previously saved local treadmill sessions (from before `pre-bluetooth-removal`) remain readable and preserved with their original telemetry and provenance.
- Everything runs locally on the iPhone with zero accounts, servers, CloudKit sync, or third-party analytics.
- Users open the app after a run to learn what their recorded data supports—without coaching prompts, workout ratings, or training plans.

## Capabilities and Constraints

- **Apple Health-first:** read-only onboarding for workouts, heart rate, cardio recovery, energy, distance, steps, running metrics, date of birth, and Cardio Fitness. Write permission for workouts and walking/running distance is requested on demand on the first standalone manual workout save (with an **Open Health** recovery button and full refresh on return).
- **Observed Max HR prompt:** `ObservedMaxHeartRateDetector` triggers a `New Max HR` alert after workout sync when a sustained `15s+`, non-cadence-locked heart rate exceeds baseline by `+3 bpm` (offering `Use` / `Cancel`, persisting dismissals in `dismissedObservedMaxHRBPM` with no lingering workout tags or redundant Settings row).
- **3-tab navigation:** **Overview**, **Workouts**, and **Progress** (plus **Settings** toolbar sheet). Zero Bluetooth in the public consumer build; no live capture tab or manual Watch-to-treadmill matching UI.
- **Legacy saved session support & manual console:** locally stored treadmill sessions saved before `pre-bluetooth-removal` continue to decode and display accurately. Manual console entries remain available and explicitly labeled as manual inputs.
- **No coaching bloat:** personalized training speeds, target HR zones, workout effort/RPE scores, streaks, and training load are explicitly out of scope.
- **Scientific honesty:** strictly separate Measured (Watch / legacy treadmill), Manual Input, Derived, and Experimental Estimate values; never fabricate missing data (e.g., never substitute `0%` incline when incline is missing); explicitly withhold estimates with clear explanations when eligibility criteria are unmet; do not claim experimental indoor VO₂ max or threshold models are clinically validated or equivalent to laboratory testing.
- **Removed heuristic race predictions:** indoor-only Riegel predictions with hand-tuned submaximal effort scaling were removed rather than extrapolate race times from easy treadmill jogs while ignoring outdoor runs.
- **Units & appearance:** miles/mph default (switchable to metric km/km/h); dark appearance default (switchable to Light/Auto); minimum OS iOS 17.0.

## Brand Commitments

- Name: **RunLab**
- Tone: precise, clear, honest sports physiology lab—approachable for an indoor runner, transparent about uncertainty, never preachy or gamified.

## Evidence on Hand

- Trinity College Dublin Human Performance Laboratory Graded Incremental Test Data (`doi:10.5281/zenodo.10841412`, CC BY 4.0) evaluated via reproducible offline Python scripts under `research/` for VO₂ max and experimental lactate threshold benchmarking.
- Offline benchmark metrics characterize model behavior on laboratory graded tests; they do **not** validate individual accuracy on uncalibrated consumer wrist heart-rate sensors or home treadmills.
- Existing project documentation in `docs/Architecture.md`, `docs/Methods.md`, `docs/Feasibility.md`, and `AGENTS.md`.
- Archived pre-removal Bluetooth FTMS acquisition and manual matching code remains available at git tag `pre-bluetooth-removal`.

## Product Principles

1. **Provenance is first-class:** every displayed figure tells the user whether it was directly measured, manually entered, derived, or experimentally estimated.
2. **Withhold rather than hallucinate:** missing incline, short duration, or low HR span produces a clear explanation instead of a fabricated number.
3. **Insight without obligation:** present post-run discoveries cleanly without nagging, coaching zones, or extra questionnaires.
4. **Native iOS craft:** respect iOS navigation, Dynamic Type, semantic dark/light surfaces, and Swift Charts legibility.
5. **Reproducible biomedical rigor:** calculations are pure, deterministic, unit-tested, and exportable to clean CSV for external analysis.

## Accessibility & Inclusion

- Dynamic Type across all screens with tabular monospaced digits for telemetry and summaries.
- Minimum 44×44 pt touch targets, VoiceOver labels carrying provenance and units, Reduce Motion respect, and color-independent provenance/quality indicators (text/icons alongside color).
