# RunLab

RunLab is a native iPhone app for runners who want to understand their treadmill workouts. It combines Apple Watch workouts with Bluetooth treadmill readings or manual console entries to estimate flat-equivalent pace, explore indoor VO₂ max, and compare runs.

**Prototype for iOS 17+** · SwiftUI, Swift Charts, HealthKit and Core Bluetooth. Workout data stays on your device unless you choose to share it. Indoor fitness estimates are experimental. See [methods and limitations](docs/Methods.md).

### Inside RunLab

<p>
  <img src="docs/screenshots/history.png" width="30%" alt="Workout history with activity filters">
  <img src="docs/screenshots/walk.png" width="30%" alt="Indoor walk with treadmill and heart rate data">
  <img src="docs/screenshots/cycle.png" width="30%" alt="Cycling workout summary">
</p>

These screenshots use synthetic workouts. The [science walkthrough](docs/ScienceWalkthrough.md) explains the models, and the [core package](Packages/RunLabCore) contains the calculations and tests.

## Explore a workout

- Tap a metric to see what it means and where it came from. Tap a split or detected interval to inspect that part of a workout. Mile and kilometer splits require a recorded distance or speed series.
- Choose **Compare Runs** from a run’s menu to line up two runs by elapsed percentage. The chart offers heart rate, speed and grade when both runs have samples. Lab shows one-minute recovery when at least two runs in the selected filter have readings.
- Settings shows the indoor VO₂ export result and offers retry when appropriate. Deleting a workout in RunLab leaves Apple Health unchanged. **Settings → Storage → Restore Hidden Workouts** reimports accessible Health workouts only. Local notes, manual entries and treadmill traces are not backed up there.

## Quick Start

### 1. Run the app on iPhone
1. Open [RunLab.xcodeproj](RunLab.xcodeproj) in Xcode.
2. Select the **RunLab** project → **RunLab** target → **Signing & Capabilities**.
3. Enable automatic signing, choose your **Signing Team**, and set a unique bundle ID (keeping `RunLab/RunLab.entitlements` and the HealthKit capability intact).
4. Select your paired iPhone as the destination and press **⌘R**.
5. Choose which Health data to share. To keep indoor VO₂ max estimates out of Apple Health, leave Cardio Fitness write access off.

If you change target settings, edit [project.yml](project.yml) and regenerate with XcodeGen.

### 2. Run the deterministic core test suite (no simulator needed)
```bash
cd Packages/RunLabCore && swift test
```
The suite covers FTMS binary parsing & 500-payload fuzzing, Watch/phone deduplication, non-auto-shifted matching, 3-hour end-to-end stress, 30-operation concurrent storage stress, privacy sanitization, CSV/BME/BLE log export, and **13 Python-to-Swift numerical parity checks** (`< 1e-6` tolerance).

### 3. Reproduce the biomedical validation & figures
```bash
python3 research/evaluate_dublin.py
python3 research/explore_vo2_models.py
python3 research/generate_figures.py
```

## Architecture Overview

- **`Packages/RunLabCore`** — Cross-platform Swift 6 package (iOS 17+ / macOS 14+) holding domain models, provenance types, FTMS parser/assembler/replay client, HealthKit coordinator/deduplicator/matcher, pure analytics engines, atomic backup-excluded `LocalSessionStore`, exporters (`CSVExporter`, `BMEReportExporter`, `BLERawLogExporter`), 14-run `DemoDatasetGenerator`, and `@Observable` ViewModels (`RunLabAppStore`, `TreadmillCaptureViewModel`).
- **RunLab** uses four tabs for Overview, Workouts, Treadmill and Lab. The app supports workout comparisons, segment inspection and interactive charts.

See [docs/Architecture.md](docs/Architecture.md) for the full component map.

## Key Features & Safeguards

- **Data sources.** RunLab distinguishes sensor readings, manual entries and model estimates in its data model.
- **Apple Health.** Workouts imports the available history across activities. RunLab uses existing read permissions for workout data and writes eligible indoor run estimates to Cardio Fitness only with permission and sync enabled. Demo workouts stay local.
- **Read-Only Bluetooth FTMS (`0x1826` / `0x2ACC` / `0x2ACD`):** Subscribe-only live treadmill telemetry with split-packet assembly, counter-reset handling, stale-data warnings, and raw JSONL diagnostics. Zero writes to the Fitness Machine Control Point (`0x2AD9`).
- **Isolated Demo Mode (`.syntheticDemo`):** 18 deterministic synthetic workouts live purely in memory and are quarantined if ever introduced into the real `LocalSessionStore`.
- **Zero Coaching Bloat:** No target HR zones, personalized training speeds, RPE/effort prompts, streaks, or training-load scores. Race predictions (Riegel) stay architecturally decoupled from estimated VO₂ max.
- **On-Device Exports:** Privacy-sanitized CSV, Markdown/HTML BME study reports, and JSONL raw BLE probe logs with temporary-file cleanup and backup exclusion.

## Documentation & Research

| Document | Description |
| --- | --- |
| [BME Science & Engineering Guide](docs/BMEScienceGuide.md) | Engaging, plain-language mini-book & interview prep guide with analogies, worked examples, verified benchmarks, and real sensor/signal engineering stories |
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
