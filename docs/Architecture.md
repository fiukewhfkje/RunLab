# Implemented Architecture

RunLab is split into two layers: a cross-platform Swift 6 package (**`RunLabCore`**, iOS 17+ / macOS 14+) containing domain models, Health sync coordination, deduplication, persistence, analytics, exporters, and state management, and a native SwiftUI + Swift Charts iOS target (**`RunLab`**) providing Apple Health integration and UI views. Project generation is declared in [project.yml](../project.yml).

> **Archive note:** Live Bluetooth FTMS acquisition (`Capture`/`Treadmill` tab, scanning, BLE Probe, raw BLE logging) and manual Watch-to-treadmill matching UI (`SessionMatchSheet`) are removed from the public consumer build (zero Bluetooth in `RunLab`) and archived at git tag `pre-bluetooth-removal`. Private `RunLabPersonal` (`research/Recorder/`) compiles separately with a pure Start/Finish toggle (`TraceControl`: quiet 2-minute pre-movement reset, no 90s pause timeout, auto-save on disconnect).

```text
Apple Watch / Apple Health    ──► HealthKitService + WorkoutDelivery ──┐
Manual Console Entry          ──► ManualConsoleEntrySheet            ──┼──► RunLabAppStore
Legacy Saved Local Sessions   ──► LocalSessionStore (read/preserve)  ──┘          │
                                                                                  ▼
    ┌──────────────────────┬───────────────────────────┬──────────────────────────┐
    │   LocalSessionStore  │     Analytics Engines     │        Exporters         │
    │ (atomic, no backup,  │ (pure Swift, provenance-  │ (CSVExporter,            │
    │  legacy decode,      │  typed, withholding gates)│  BMEReportExporter)      │
    │  quarantine)         │                           │                          │
    └──────────────────────┴───────────────────────────┴──────────────────────────┘
                                           │
                                           ▼
                   3-Tab SwiftUI Shell (Overview, Workouts, Progress)
```

## 1. Data Import, Legacy Sessions & Persistence (`RunLab/Services/` + `RunLabCore/Health/` + `RunLabCore/Storage/`)

- **`HealthKitService`** ([HealthKitService.swift](../RunLab/Services/HealthKitService.swift)) — Apple Health-first adapter importing all accessible workout types using a versioned HealthKit anchor. On upgrade it backfills history and checks the legacy running anchor for pending deletions. Requests read access for workouts, heart rate, cardio recovery, energy, distance, steps, running metrics, date of birth, and Cardio Fitness.
- **Health access.** Onboarding requests read access only. HealthKit hides read denials, so Overview suggests checking access only after a successful full sync finds no workouts. Dismissing the hint or having any real workout (including hidden or manually logged entries) permanently retires it in local preferences. Returning from that link reloads history even if the last sync was recent. A temporarily inaccessible Health database or interrupted connection gets one retry before any local writes. Diagnostics contain the sync step and error codes, with no workout contents.
- **Manual workouts.** Write permission for workouts and walking/running distance is requested on demand when saving the first standalone manual workout (not during onboarding). New standalone entries save locally first, then automatically to Health once both write permissions are granted. If permission is denied or a write fails, the app keeps the local save and offers an **Open Health** recovery button (returning from Apple Health triggers a full refresh). Existing entries are never backfilled. The app stores the returned workout ID and filters its own exports during import to avoid double counting. Edits stay local. Only an explicit deletion from both stores can remove an exported workout and its associated RunLab distance. Demo sessions, Watch corrections and VO₂ estimates stay local.
- **`WorkoutDelivery`** ([RunLabApp.swift](../RunLab/RunLabApp.swift)) — After onboarding, registers a HealthKit workout observer at launch and requests immediate background delivery. Waits for pending sync work before acknowledging delivery, defers protected-data reads until unlock or the next foreground sync, and records the last sync time shown in Settings.
- **`SourceDeduplicator`** ([SourceDeduplicator.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/SourceDeduplicator.swift)) — Prevents Watch + iPhone double-counting by preferring the workout's owning Watch source, then a single Watch with highest coverage, then a single fallback source.
- **`HealthSyncCoordinator`** ([HealthSyncCoordinator.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/HealthSyncCoordinator.swift)) — Coordinates delta imports, sample refreshes for delayed Watch data, deleted-workout reconciliation, and anchor persistence only after successful local writes.
- **`ManualConsoleEntrySheet`** ([ManualConsoleEntrySheet.swift](../RunLab/Views/Workouts/ManualConsoleEntrySheet.swift)) — Lets runners log a standalone treadmill workout or add/edit manual console distance, duration, grade/incline, and notes on an existing workout while keeping manual inputs distinctly labeled.
- **Legacy saved session support** — `MatchedRunSession` ([WorkoutModels.swift](../Packages/RunLabCore/Sources/RunLabCore/Models/WorkoutModels.swift)) retains optional `treadmillSession` and `matchMetadata` fields so treadmill sessions saved before `pre-bluetooth-removal` continue to decode, display, and feed analytics with their original timestamps, telemetry, and provenance intact. No live Bluetooth acquisition or manual matching UI runs in the app.
- **`LocalSessionStore`** ([LocalSessionStore.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/LocalSessionStore.swift)) — Actor persisting sessions, preferences, HealthKit anchor, hidden-workout IDs, and outdoor VO₂ max history under `Application Support/RunLab/RealData/`. Uses temp-file **atomic writes**, sets `isExcludedFromBackup = true`, and applies `FileProtectionType.completeUnlessOpen` on iOS. Rejects `.syntheticDemo` saves (`demoSessionRejected`) and moves corrupted or synthetic-flagged files into `quarantine/`.
- **`CSVExporter` & `BMEReportExporter`** ([CSVExporter.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/CSVExporter.swift), [BMEReportExporter.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/BMEReportExporter.swift)) — Produces schema-versioned RFC 4180 CSVs (session, time-series, and longitudinal summaries) and Markdown/HTML study reports. `ExportPrivacySanitizer` strips identifying hardware details and control characters; temporary export files are backup-excluded, protected on iOS, and cleaned up after sharing.

## 2. Pure Analytics Layer (`RunLabCore/Analytics/` & `RunLabCore/Models/`)

Every analyzer returns typed results wrapped with `MeasurementProvenance`, `QualityFlag`, and `MethodVersion` (see [Provenance.swift](../Packages/RunLabCore/Sources/RunLabCore/Models/Provenance.swift)), withholding outputs with explicit reasons when eligibility gates fail. Experimental estimates are not lab-validated equivalents to gas-exchange testing.

- **`WorkoutAnalyzer`** — Orchestrates synchronized per-second traces (preserving gaps), coverage metrics, splits, and session-level summaries.
- **`RunComparisonEngine`** — Computes overlay curves and signed deltas between any two runs (swapping A/B reverses signed differences).
- **`ACSMMetabolicModel` & `VO2MaxEstimator`** — Submaximal OLS extrapolation using Tanaka HRmax (or custom Max HR, with `exploratoryTeen` flag for ages `< 18`), optional cross-run workload pooling, and outlier screening. Requires qualifying indoor running inputs and does not establish individual laboratory accuracy.
- **`FlatEquivalentPaceEngine`** — Minetti (2002) 5th-order polynomial gradient cost model requiring ≥ 80% explicit incline coverage (never defaults missing incline to `0%`).
- **`RaceTimePredictor`** — Decoupled Riegel (1981) predictions (1 Mi, 5K, 10K at `k = 1.06`; Half Marathon at `k = 1.08`) using measured/flat-equivalent efforts only — **never reads estimated VO₂ max**.
- **`CardiacDriftAnalyzer`, `EfficiencyAnalyzer`, `BiomechanicsAnalyzer`** — 30-second binned steady-state HR drift, `m/beat` efficiency proxy, cadence, and boundary-aligned mean step length.
- **`IntervalDetector`** — Hysteresis-based work-interval detection with HRR-30 and HRR-60 recovery windows.
- **`RecordsAndStatsEngine`** — Automatic running records with source screening and gap/pause handling.
- **`ObservedMaxHeartRateDetector`** ([ObservedMaxHeartRateDetector.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/ObservedMaxHeartRateDetector.swift)) — Detects sustained (`15s+`, max `10s` gap, `≥ 3` active-window samples) non-cadence-locked heart rates at least `+3 bpm` above baseline (and above `dismissedObservedMaxHRBPM`). Surfaces a `New Max HR` workout-sync alert (`Use` / `Cancel`) in `RootTabView` with no lingering workout tags and no redundant Settings row.
- **`DublinBenchmarkReference` / `LactateThresholdEstimator` / `DeviceAgreementAnalyzer`** — Core research/reference analyzers supporting offline benchmarking and legacy matched-session records; experimental threshold outputs use zero blood-lactate input and are not validated clinical measurements.

## 3. State Management & SwiftUI Presentation (`RunLabCore/ViewModels/` + `RunLab/Views/`)

- **ViewModel:** `RunLabAppStore` (`@Observable`) owns local session state, Apple Health sync, preferences, hidden-workout deletion/restore, and running filter state.
- **3-Tab Shell** ([RootTabView.swift](../RunLab/Views/Root/RootTabView.swift)):
  - **Overview** (`OverviewTabView`, `RacePredictionDetailSheet`) — All-time distance summary, running filter, recent workouts across activities, trend previews, decoupled indoor race predictions, and quick manual logging.
  - **Workouts** (`WorkoutsTabView`, `RunCalendarView`, `WorkoutDetailView`, `SynchronizedChartsView`, `SegmentInspectorView`, `RunShareCardView`, `ManualConsoleEntrySheet`) — Mixed-activity history list and calendar, synchronized multi-channel Swift Charts cursor, custom segment inspector, CSV export, shareable summary card, manual console entry, and incline editing.
  - **Progress** (`LabTabView`, `TrendsAndComparisonSectionView`, `PersonalRecordsSectionView`, `RunCompareView`) — Segmented **Trends** and **PRs** views, unified chronological VO₂ max history, one-minute cardio recovery (when at least two runs in the filter have readings), and A/B **Compare Runs** sheet.
- **Global Sheets & Alerts:** `OnboardingSheetView` (read-only Apple Health connection), `SettingsSheetView` (units, appearance, Age/Max HR profile, **Last Sync**, **Sync Now**, **Open Apple Health**, local storage summary, **Restore Hidden Workouts**, and **Delete All Saved Workouts**), and the `New Max HR` alert in `RootTabView`.
- **Shared Components & Theme:** `RunLabTheme`, `FlatEquivalentDeltaBanner`, and `StateBannerViews`.

## 4. Verification Strategy

```bash
swift test --package-path Packages/RunLabCore --jobs 2
```

The deterministic native test suite runs without a simulator (`179 tests in 23 suites`) and covers HealthKit sync coordination, Watch/iPhone deduplication, hidden-workout deletion/restore, manual workout export, observed max HR detection, local storage atomicity/quarantine and legacy session decoding, analytics edge cases, privacy-sanitized exports, ViewModel behavior, and 13 Python-to-Swift numerical parity vectors (`< 1e-6` tolerance from `dublin_math_parity_vectors.json`).

Consumer release verification uses `ITSAppUsesNonExemptEncryption = NO` (`project.yml`) and `python3 scripts/check-release.py <path-to-app>`, checking strict code signature, privacy manifest/descriptions, HealthKit entitlements, zero Bluetooth, and absence of `CoreBluetooth.framework/`, `RecorderModePicker`, `TraceControl`, `SavedTraceLabel`, `T6 trace saved`, and other developer/personal labels. Hardware-level checks are tracked in [DeviceVerificationChecklist.md](DeviceVerificationChecklist.md) and [ReleaseChecklist.md](ReleaseChecklist.md).

## Activity Boundaries & Data Rules

- **Filters & scope:** Workouts and its calendar include all available activities. Overview shows the latest and recent workouts across all activities. Overview and Progress share a running filter that starts at **All** on each launch (**All** includes runs awaiting classification; **Indoor** and **Outdoor** require a known setting). The Overview distance card always shows all-time distance and run count.
- **VO₂ max & outdoor separation:** VO₂ max shows one chronological history combining RunLab indoor estimates and Apple Health readings; the latest individual reading supplies the headline. RunLab estimates, treadmill climb, and race predictions stay indoor only. Outdoor Cardio Fitness comes from Apple Health. **Compare Runs** accepts both indoor and outdoor runs. Walking breaks stay part of their recorded run.
- **Timed PRs:** Prefer continuous saved belt telemetry (from legacy sessions) when present; otherwise use one source of stored distance intervals fitted inside active time, splitting across pauses/gaps. Interpolation within an interval is approximate; coarse data or active-time discrepancies can leave a PR blank. Outdoor distance never implies treadmill grade.
- **Sport-appropriate metrics:** Distance sports show pace on foot, splits per 100 m or yd in the pool and per 500 m rowing, and speed for rides and similar activities. Other workouts lead with time, heart rate, or active energy. Elliptical uses one label regardless of location metadata. A distance total alone supports average speed, not a speed trace.
- **Heart rate charts:** Expand bundled HealthKit samples at their original timestamps. For non-running activities, HealthKit workout average and maximum heart rates take precedence over summaries recalculated from visible samples.
- **Legacy screenshots:** The [history](screenshots/history.png), [walk](screenshots/walk.png), [cycling](screenshots/cycle.png), and [strength](screenshots/strength.png) screenshots show synthetic data on iPhone 15.

## Workout Delivery

After onboarding, RunLab registers a workout observer at launch and requests immediate HealthKit background delivery. iOS schedules updates after the phone receives a workout from Apple Watch. The observer waits for pending sync work before acknowledging delivery. When protected data is unavailable, RunLab defers access until unlock or the next foreground sync. Routine background updates stay quiet; Settings displays the last sync time.
