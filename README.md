# RunLab

A private, local-only native iOS application (`Swift 6` / `iOS 17+`) for indoor treadmill runners comparing Apple Watch SE workouts against Bluetooth FTMS treadmill telemetry or manual console entries. RunLab closes documented exclusions in Apple Fitness (no indoor VO₂ max) and Strava (no indoor race-time predictions) without coaching bloat, accounts, servers, or cloud sync.

**Status — v0.2 Prototype (Software-Verified, Physical Device Verification Pending).** The core package, iOS app shell, analytics engines, exporters, 14-run synthetic Demo Mode, and reproducible Trinity College Dublin validation suite are complete and verified by **95 Swift tests across 18 suites** (zero simulator required). Live BowFlex T6 Bluetooth capture, real Apple Watch SE HealthKit imports, and the personal repeatability pilot remain pending physical device testing.

## Quick Start

### 1. Run the app on iPhone (or inspect Demo Mode)
1. Open [RunLab.xcodeproj](RunLab.xcodeproj) in Xcode.
2. Select the **RunLab** project → **RunLab** target → **Signing & Capabilities**.
3. Enable automatic signing, choose your **Signing Team**, and set a unique bundle ID (keeping `RunLab/RunLab.entitlements` and the HealthKit capability intact).
4. Select your paired iPhone as the destination and press **⌘R**.
5. Launch into **Explore 14-Run Demo Mode** (or toggle **Settings → Enable Demo Mode**) to inspect realistic rolling hills, progression, interval, dropout, missing-incline, and agreement-pilot workouts without touching Apple Health or real local storage.

If you change target settings, edit [project.yml](project.yml) and regenerate with XcodeGen.

### 2. Run the deterministic core test suite (no simulator needed)
```bash
cd Packages/RunLabCore && swift test
```
Runs **95 tests across 18 suites**, covering FTMS binary parsing & 500-payload fuzzing, Watch/phone deduplication, non-auto-shifted matching, 3-hour end-to-end stress, 30-operation concurrent storage stress, privacy sanitization, CSV/BME/BLE log export, and **13 Python-to-Swift numerical parity checks** (`< 1e-6` tolerance).

### 3. Reproduce the biomedical validation & figures
```bash
python3 research/evaluate_dublin.py
python3 research/explore_vo2_models.py
python3 research/generate_figures.py
```

## Architecture Overview

- **`Packages/RunLabCore`** — Cross-platform Swift 6 package (iOS 17+ / macOS 14+) holding domain models, provenance types, FTMS parser/assembler/replay client, HealthKit coordinator/deduplicator/matcher, pure analytics engines, atomic backup-excluded `LocalSessionStore`, exporters (`CSVExporter`, `BMEReportExporter`, `BLERawLogExporter`), 14-run `DemoDatasetGenerator`, and `@Observable` ViewModels (`RunLabAppStore`, `TreadmillCaptureViewModel`).
- **`RunLab`** — Native SwiftUI + Swift Charts iOS target implementing the 4-tab shell (**Overview**, **Workouts**, **Capture**, **Lab**), Settings & Methodology sheets, Onboarding, Segment Inspector, Share Summary Card, BLE Probe, and `HealthKitService` and read-only `FTMSTreadmillManager` hardware adapters.

See [docs/Architecture.md](docs/Architecture.md) for the full component map.

## Key Features & Safeguards

- **Strict Provenance Tracking:** Every displayed metric carries an explicit label: **Measured** (Watch / Treadmill), **Manual Input**, **Derived**, or **Experimental Estimate** — missing data triggers a clear explanation instead of a fabricated fallback (never silently assuming 0% incline).
- **Apple Health.** Workouts imports the available history across activities. RunLab uses existing read permissions for workout data and writes eligible indoor run estimates to Cardio Fitness only with permission and sync enabled. Demo workouts stay local.
- **Read-Only Bluetooth FTMS (`0x1826` / `0x2ACC` / `0x2ACD`):** Subscribe-only live treadmill telemetry with split-packet assembly, counter-reset handling, stale-data warnings, and raw JSONL diagnostics. Zero writes to the Fitness Machine Control Point (`0x2AD9`).
- **Isolated Demo Mode (`.syntheticDemo`):** 18 deterministic synthetic workouts live purely in memory and are quarantined if ever introduced into the real `LocalSessionStore`.
- **Zero Coaching Bloat:** No target HR zones, personalized training speeds, RPE/effort prompts, streaks, or training-load scores. Race predictions (Riegel) stay architecturally decoupled from estimated VO₂ max.
- **On-Device Exports:** Privacy-sanitized CSV, Markdown/HTML BME study reports, and JSONL raw BLE probe logs with temporary-file cleanup and backup exclusion.

## Documentation & Research

| Document | Description |
| --- | --- |
| [Portfolio Summary](docs/PortfolioSummary.md) | Admissions-ready ~2-page BME technical brief with key validation results & figures |
| [Science Walkthrough](docs/ScienceWalkthrough.md) | Plain-language guide to FTMS decoding, VO₂ max modeling, compensating error, HRDP, and the 6-run pilot |
| [Device Verification Checklist](docs/DeviceVerificationChecklist.md) | 15-minute hands-on checklist for iPhone 15, Apple Watch SE, and BowFlex T6 |
| [Methods & Validation](docs/Methods.md) | Formal equations, eligibility gates, Trinity College Dublin tables, and limitations |
| [Architecture](docs/Architecture.md) | Actual implemented Swift 6 architecture, services, storage, and UI modules |
| [Feasibility & Roadmap](docs/Feasibility.md) | Software-verified milestones vs. pending physical hardware checks & distribution decisions |
| [Design System](DESIGN.md) | Visual language, tokens, typography, provenance badges, and accessibility conventions |
| [Product Definition](PRODUCT.md) | Target users, scope, constraints, and non-goals |
| [Research Suite](research/README.md) | Reproducible zero-dependency Python validation scripts & CC BY 4.0 dataset governance |
| [Validation Figures](research/figures/) | Generated SVG plots (`vo2_model_comparison.svg`, `optical_hr_noise_robustness.svg`, `lactate_threshold_benchmark.svg`, `age_fitness_stratification.svg`) |

> Keep private workout records, exported CSVs, and raw BLE probe logs outside Git. Raw Trinity College Dublin downloads stay inside gitignored `research/cache/`.
