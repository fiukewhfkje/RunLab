# RunLab

RunLab is a native iPhone app for runners who want clearer post-run analysis of their Apple Watch workouts, with a focus on indoor treadmill running. It is **Apple Health-first**: workouts, heart rate, and running metrics import from Apple Health, manual console entries fill in treadmill details that a watch cannot observe directly, and previously saved local treadmill sessions remain viewable with their original data.

**Prototype for iOS 17+** · SwiftUI, Swift Charts, and HealthKit. Workout data stays on your device unless you choose to share it. Indoor fitness estimates are experimental and are **not** lab-validated measurements. See [methods and limitations](docs/Methods.md).

> **Archive note:** Live Bluetooth FTMS treadmill acquisition and manual Watch-to-treadmill matching UI have been removed from the public consumer app (zero Bluetooth in `RunLab`). That earlier implementation is archived at git tag `pre-bluetooth-removal`. Private `RunLabPersonal` (`research/Recorder/`) provides a pure Start/Finish T6 trace toggle (quiet 2-minute pre-movement reset, no 90s pause timeout, auto-save on disconnect).

### Inside RunLab

<p>
  <img src="docs/screenshots/history.png" width="30%" alt="Workout history with activity filters">
  <img src="docs/screenshots/walk.png" width="30%" alt="Indoor walk with treadmill and heart rate data">
  <img src="docs/screenshots/cycle.png" width="30%" alt="Cycling workout summary">
</p>

These screenshots use synthetic workouts. The [science walkthrough](docs/ScienceWalkthrough.md) explains the models (including archived FTMS notes), and the [core package](Packages/RunLabCore) contains the calculations and tests.

## App Structure (3 Tabs)

- **Overview** — Recent workout history across activities, running filter, all-time distance summary, trend previews, decoupled indoor race-time predictions, and quick manual logging.
- **Workouts** — Activity-filtered workout list and calendar, per-workout charts and splits, custom segment inspection, manual console logging and editing (distance, duration, grade/incline, notes), CSV export, and shareable summary cards.
- **Progress** — **Trends** (distance/climb volume, unified chronological VO₂ max history, and one-minute cardio recovery when enough runs have readings), **PRs** (running records), and **Compare Runs** (two-run overlay by elapsed percentage).

## Quick Start

### 1. Run the app on iPhone
1. Open [RunLab.xcodeproj](RunLab.xcodeproj) in Xcode.
2. Select the **RunLab** project → **RunLab** target → **Signing & Capabilities**.
3. Enable automatic signing, choose your **Signing Team**, and set a unique bundle ID (keeping `RunLab/RunLab.entitlements` and the HealthKit and background delivery capabilities intact).
4. Select your paired iPhone as the destination and press **⌘R**.
5. Choose which Apple Health data to share.

If you change target settings, edit [project.yml](project.yml) and regenerate with XcodeGen.

### 2. Run the deterministic core test suite (no simulator needed)
```bash
swift test --package-path Packages/RunLabCore --jobs 2
```
The suite prints `179 tests in 23 suites` and covers HealthKit sync/deduplication, hidden-workout deletion/restore, local storage integrity and legacy session decoding, manual workout export, observed max HR detection, analytics engines, privacy-sanitized CSV/report exports, ViewModel state, and Python-to-Swift numerical parity checks (`< 1e-6` tolerance).

Release verification sets `ITSAppUsesNonExemptEncryption = NO` and runs `python3 scripts/check-release.py <path-to-app>` to enforce signatures, HealthKit entitlements, privacy descriptions/manifest, zero Bluetooth, and absence of personal recorder/developer symbols (`CoreBluetooth.framework/`, `RecorderModePicker`, `TraceControl`, `SavedTraceLabel`, `T6 trace saved`).

### 3. Reproduce the offline biomedical benchmarks & figures
```bash
python3 research/evaluate_dublin.py
python3 research/explore_vo2_models.py
python3 research/generate_figures.py
```

## Architecture Overview

- **`Packages/RunLabCore`** — Cross-platform Swift 6 package (iOS 17+ / macOS 14+) holding domain models (including legacy saved treadmill session and match metadata decoding), provenance types, HealthKit sync coordination and source deduplication, pure analytics engines, atomic backup-excluded `LocalSessionStore`, privacy-sanitized exporters, and `RunLabAppStore`.
- **`RunLab`** — Native SwiftUI + Swift Charts iOS target implementing the **3-tab shell** (`Overview`, `Workouts`, `Progress`), `HealthKitService`, background `WorkoutDelivery`, manual console entry, settings, and workout detail/comparison views.

See [docs/Architecture.md](docs/Architecture.md) for the full component map.

## Key Features & Safeguards

- **Apple Health-first with background delivery.** Read-only onboarding requests access to available workout history across activities, avoids Watch/iPhone double-counting, and registers an observer for background updates afterward.
- **Observed Max HR prompt.** After workout sync, `ObservedMaxHeartRateDetector` surfaces a `New Max HR` alert (`Use` / `Cancel`) for a sustained `15s+`, non-cadence-locked heart rate at least `+3 bpm` above baseline. Dismissals persist in `dismissedObservedMaxHRBPM` with no lingering workout tags or redundant Settings row.

- **Legacy sessions & manual console.** Existing locally saved treadmill sessions stay readable with their original timestamps, traces, and provenance. Manual console entry lets you log a treadmill workout or add/edit console distance, duration, grade/incline, and notes without overwriting measured Watch data.
- **Provenance & withholding.** Sensor readings, manual entries, derived metrics, and experimental estimates are distinguished explicitly. Missing incline is never assumed to be `0%`, and estimates are withheld with explanations when eligibility gates fail.
- **Scientific honesty & no coaching bloat.** No target HR zones, personalized training speeds, RPE/effort prompts, streaks, or training-load scores. Race predictions (Riegel) stay decoupled from estimated VO₂ max. Offline benchmark error on laboratory data does not guarantee individual accuracy on consumer wrist sensors or home treadmills.
- **Manual logging.** Choose Indoor or Outdoor for a run or walk. Manual runs count toward mileage and stay out of PRs. Write permissions are requested on demand on the first standalone manual workout save; if denied or saving to Health fails, RunLab keeps the local entry and shows an **Open Health** recovery button (returning performs a full refresh). Existing local entries stay local. Edits stay local.
- **Deletion safety.** Imported workouts and bulk deletions affect RunLab only. For a manual workout saved to Health, choose **Delete from RunLab Only** or **Delete from RunLab & Health**. **Settings → Storage → Restore Hidden Workouts** reimports accessible Health records only; it cannot restore deleted local treadmill traces, manual entries, or notes.
- **On-device privacy.** Local storage is excluded from backups and protected on iOS; exports strip identifying hardware details and clean up temporary files after sharing.

## Documentation & Research

| Document | Description |
| --- | --- |
| [Architecture](docs/Architecture.md) | Live Swift 6 architecture, HealthKit sync, legacy session support, and 3-tab UI |
| [Product Definition](PRODUCT.md) | Target users, scope, constraints, and non-goals |
| [Device Verification Checklist](docs/DeviceVerificationChecklist.md) | Hands-on iPhone + Apple Watch verification checklist for the Apple Health-first app |
| [Release Checklist](docs/ReleaseChecklist.md) | TestFlight build, entitlement, and pre-invite checks |
| [Methods & Validation](docs/Methods.md) | Formal equations, eligibility gates, Trinity College Dublin benchmark tables, and limitations |
| [BME Science & Engineering Guide](docs/BMEScienceGuide.md) | Plain-language science guide & background (includes historical FTMS context from `pre-bluetooth-removal`) |
| [Portfolio Summary](docs/PortfolioSummary.md) | Technical brief summarizing offline validation results & figures |
| [Science Walkthrough](docs/ScienceWalkthrough.md) | Plain-language walkthrough of models, compensating error, and experimental design |
| [Feasibility & Roadmap](docs/Feasibility.md) | Software milestones, historical planning notes, and distribution decisions |
| [Design System](DESIGN.md) | Visual language, tokens, typography, provenance badges, and accessibility conventions |
| [Research Suite](research/README.md) | Reproducible zero-dependency Python validation scripts & CC BY 4.0 dataset governance |
| [Validation Figures](research/figures/) | Generated SVG plots (`vo2_model_comparison.svg`, `optical_hr_noise_robustness.svg`, `lactate_threshold_benchmark.svg`, `age_fitness_stratification.svg`) |

> Keep private workout records, exported CSVs, and any personal logs outside Git. Raw Trinity College Dublin downloads stay inside gitignored `research/cache/`.
