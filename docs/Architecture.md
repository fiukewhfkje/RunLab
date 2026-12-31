# Implemented Architecture

RunLab v0.2 is split into two layers: a cross-platform Swift 6 package (**`RunLabCore`**, iOS 17+ / macOS 14+) containing all models, parsing, matching, storage, analytics, exporters, and state management, and a native SwiftUI + Swift Charts iOS target (**`RunLab`**) providing hardware adapters and UI views. Project generation is declared in [project.yml](../project.yml).

```text
Apple Watch / HealthKit             ──► HealthKitService ──┐
BowFlex T6 / FTMS BLE (read-only)   ──► FTMSTreadmillManager├──► RunLabAppStore / TreadmillCaptureViewModel
Synthetic Replay / Demo Fixtures    ──► FTMSReplayClient ───┘              │
                                                                           ▼
    ┌──────────────────────┬───────────────────────────┬──────────────────────────┐
    │   LocalSessionStore  │     Analytics Engines     │        Exporters         │
    │ (atomic, no backup,  │ (pure Swift, provenance-  │ (CSVExporter,            │
    │  .syntheticDemo      │  typed, withholding gates)│  BMEReportExporter,      │
    │  quarantine)         │                           │  BLERawLogExporter)      │
    └──────────────────────┴───────────────────────────┴──────────────────────────┘
                                           │
                                           ▼
                   4-Tab SwiftUI Shell (Overview, Workouts, Capture, Lab)
```

## 1. Hardware & Import Layer (`RunLab/Services/` + `RunLabCore/BLE/` + `RunLabCore/Health/`)

- **`HealthKitService`** ([HealthKitService.swift](../RunLab/Services/HealthKitService.swift)) — Imports all accessible workout types using a versioned HealthKit anchor. On upgrade it backfills history and checks the old running anchor for pending deletions. Only eligible indoor runs can write Cardio Fitness estimates, with permission and sync enabled.
- **`SourceDeduplicator`** ([SourceDeduplicator.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/SourceDeduplicator.swift)) — Prevents Watch + iPhone double-counting by preferring the workout's owning Watch source, then a single Watch with highest coverage, then a single fallback source.
- **`HealthSyncCoordinator`** ([HealthSyncCoordinator.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/HealthSyncCoordinator.swift)) — Coordinates delta imports, sample refreshes for delayed Watch data, deleted-workout reconciliation, and anchor persistence only after successful local writes.
- **`FTMSTreadmillManager`** ([FTMSTreadmillManager.swift](../RunLab/Services/FTMSTreadmillManager.swift)) — `@MainActor` CoreBluetooth client implementing `TreadmillBLEClientProtocol`. Discovers Fitness Machine Service (`0x1826`), reads feature flags (`0x2ACC`), and subscribes to Treadmill Data notifications (`0x2ACD`). Never references or writes to the Fitness Machine Control Point (`0x2AD9`). Subscribes once per connection. To limit Bluetooth traffic, only a recording that has received telemetry can trigger an automatic reconnect after a disconnect. RunLab waits three seconds and retries once per device selection. Ending the recording cancels pending recovery. Outside a recording, five minutes without reported movement releases the connection to avoid holding an idle treadmill.
- **`FTMSParser` & `FTMSSessionAssembler`** ([FTMSParser.swift](../Packages/RunLabCore/Sources/RunLabCore/BLE/FTMSParser.swift), [FTMSSessionAssembler.swift](../Packages/RunLabCore/Sources/RunLabCore/BLE/FTMSSessionAssembler.swift)) — Length-checked little-endian decoder honoring inverted Bit 0 ("More Data") for instantaneous speed, joining split complementary packets received within 0.4 s, handling counter jitter/resets, and integrating speed over contiguous intervals only when distance is absent (labeled `derived`).
- **`FTMSReplayClient` & `BLERawLogExporter`** ([FTMSReplayClient.swift](../Packages/RunLabCore/Sources/RunLabCore/BLE/FTMSReplayClient.swift), [BLERawLogExporter.swift](../Packages/RunLabCore/Sources/RunLabCore/BLE/BLERawLogExporter.swift)) — Replays deterministic synthetic packet scenarios (`captureMode: .syntheticDemo`) through the same parser/assembler path and exports sanitized JSONL diagnostics (`runlab_ble_probe_v1`).
- **`SessionMatcher`** ([SessionMatcher.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/SessionMatcher.swift)) — Matches HealthKit workouts to treadmill sessions by absolute timestamp overlap. Unambiguous indoor walks can link automatically. Retains original timestamps and never auto-shifts HR peaks to align with belt speed changes.

## 2. Persistence, Privacy & Export Layer (`RunLabCore/Storage/`)

- **`LocalSessionStore`** ([LocalSessionStore.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/LocalSessionStore.swift)) — Actor persisting sessions, preferences, HealthKit anchor, and outdoor VO₂ max history under `Application Support/RunLab/RealData/`. Uses temp-file **atomic writes**, sets `isExcludedFromBackup = true`, and applies `FileProtectionType.completeUnlessOpen` on iOS. Rejects demo saves (`demoSessionRejected`) and automatically moves corrupted or `.syntheticDemo`-flagged files into `quarantine/`.
- **`DemoDatasetGenerator`** ([DemoDatasetGenerator.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/DemoDatasetGenerator.swift)) — Generates 18 deterministic in-memory workouts including an incline walk, cycling, strength training, an outdoor run and 14 treadmill runs covering rolling hills, progression, intervals, steady base, ramp test, long endurance, tempo, BLE dropout/counter reset, missing incline, and the Easy/Moderate/Fast agreement pilot.
- **`CSVExporter` & `BMEReportExporter`** ([CSVExporter.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/CSVExporter.swift), [BMEReportExporter.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/BMEReportExporter.swift)) — Produces schema-versioned RFC 4180 CSVs (session, time-series, and longitudinal summaries) and Markdown/HTML BME pilot reports. `ExportPrivacySanitizer` strips MAC addresses, UUIDs, control characters, and labeled serial numbers; temp files are backup-excluded, protected on iOS, and cleaned up after sharing.

## 3. Pure Analytics Layer (`RunLabCore/Analytics/` & `RunLabCore/Models/`)

Every analyzer returns typed results wrapped with `MeasurementProvenance`, `QualityFlag`, and `MethodVersion` (see [Provenance.swift](../Packages/RunLabCore/Sources/RunLabCore/Models/Provenance.swift)), withholding outputs with explicit reasons when gates fail.

- **`WorkoutAnalyzer`** — Orchestrates synchronized per-second traces (preserving gaps), coverage metrics, splits, and session-level summaries.
- **`RunComparisonEngine`** — Computes overlay curves and signed deltas between any two runs (swapping A/B reverses signed differences).
- **`ACSMMetabolicModel` & `VO2MaxEstimator`** — Multi-stage submaximal OLS extrapolation with Tanaka HRmax (plus `exploratoryTeen` flag for ages `< 18`), optional cross-run workload pooling, and single-outlier leave-one-out screening.
- **`FlatEquivalentPaceEngine`** — Minetti (2002) 5th-order polynomial gradient cost model requiring ≥ 80% explicit incline coverage (never defaults missing incline to 0%).
- **`RaceTimePredictor`** — Decoupled Riegel (1981) predictions (1 Mi, 5K, 10K at `k = 1.06`; Half Marathon at `k = 1.08`) using measured/flat-equivalent efforts only — **never reads estimated VO₂ max**.
- **`CardiacDriftAnalyzer`, `EfficiencyAnalyzer`, `BiomechanicsAnalyzer`** — 30-second binned steady-state HR drift, `m/beat` efficiency proxy, cadence, and boundary-aligned mean step length.
- **`IntervalDetector`** — Hysteresis-based work-interval detection with HRR-30 and HRR-60 recovery windows.
- **`LactateThresholdEstimator`** — Experimental HR-speed deflection point (2-segment hinge OLS, zero lactate input).
- **`DeviceAgreementAnalyzer` & `RecordsAndStatsEngine`** — Signed Watch-vs-treadmill disagreement (`100 × (Watch − treadmill) / treadmill`), Easy/Moderate/Fast binning, and automatic running records.
- **`DublinBenchmarkReference`** — Embedded aggregate-only benchmark summary and model-exploration metrics for on-device display in **Lab → Bench**.

## 4. State Management & SwiftUI Presentation (`RunLabCore/ViewModels/` + `RunLab/Views/`)

- **ViewModels:** `RunLabAppStore` (`@Observable`) owns real vs. in-memory demo session isolation, HealthKit sync, preferences, and matching actions. `TreadmillCaptureViewModel` manages BLE scanning, live/replay recording, stale/pause states, and diagnostic packet logging.
- **4-Tab Shell** ([RootTabView.swift](../RunLab/Views/Root/RootTabView.swift)):
  - **Overview** (`OverviewTabView`, `RacePredictionDetailSheet`) — Mixed workout history and running trends, decoupled race predictions, quick actions.
  - **Workouts** (`WorkoutsTabView`, `RunCalendarView`, `WorkoutDetailView`, `SynchronizedChartsView`, `SegmentInspectorView`, `RunShareCardView`, `SessionMatchSheet`, `ManualConsoleEntrySheet`) — History list/calendar, synchronized multi-channel Swift Charts cursor, custom boundary segment inspector, shareable PNG summary card (demo-watermarked when synthetic), manual console entry, and match confirmation.
  - **Capture** (`CaptureTabView`, `BLEProbeSheet`) — Foreground live FTMS recording, synthetic replay, capability inspection (`0x2ACC`), raw `0x2ACD` frame log, and `Export Raw BLE Log`.
  - **Lab** (`LabTabView`, `DeviceAgreementSectionView`, `IndoorRecapCardView`, `PersonalRecordsSectionView`, `RunCompareView`, `TrendsAndComparisonSectionView`) — Watch-vs-treadmill agreement pilot, Dublin validation benchmark explorer, A/B run comparison, trends, running PRs, and BME report export.
- **Global Sheets:** `OnboardingSheetView`, `SettingsSheetView`, and `MethodologyView`.
- **Shared Components & Theme:** `RunLabTheme`, `MetricCard`, `ProvenanceBadge`, `DemoModeBanner`, `FlatEquivalentDeltaBanner`, and `StateBannerViews`.

## 5. Verification Strategy

`cd Packages/RunLabCore && swift test` executes **95 tests across 18 suites** covering unit behavior, parser fuzzing (500 deterministic payloads), 3-hour end-to-end stress, 30 concurrent actor storage operations, adversarial physiology boundaries, demo/real isolation, export schema/privacy sanitization, and 13 Python-to-Swift numerical parity vectors (`< 1e-6` tolerance from `dublin_math_parity_vectors.json`). Hardware-level checks remain tracked in [DeviceVerificationChecklist.md](DeviceVerificationChecklist.md).

## Activity boundaries

Workouts and its calendar include all available activities. Overview shows the latest and recent workouts across all activities. Overview and Lab share a running filter that starts at All on each launch. The Overview distance card uses all-time distance and run count in every filter so switching changes only the selected runs. All includes runs awaiting classification. Indoor and Outdoor require a known setting. The filter scopes distance, counts, time and PRs. VO₂ max always shows one chronological history with both RunLab and Apple Health readings. The latest individual reading supplies the headline. The chart fits short histories and opens longer ones near the latest twelve readings, keeping earlier readings accessible by horizontal scrolling. Distance and climb bars group runs by day, week or month. RunLab estimates, Health writes, treadmill climb and race predictions remain indoor only. Outdoor Cardio Fitness comes from Health. Compare accepts indoor and outdoor runs. Walking breaks remain part of their recorded run. Older records without an activity type retain their original running behavior.

Watch activity takes precedence over a treadmill selection. A live belt recording and an indoor walk can link automatically if each has exactly one overlapping candidate, both last at least a minute, overlap covers at least 95% of the longer interval, both endpoints differ by at most 30 seconds and shared active time remains. This conservative matching rule avoids guessing between competing workouts. Other pairs remain available for manual review.

Startup and sync rebuild all three summaries from local sessions without resetting the Health anchor. A total supports longest run. Timed PRs prefer continuous belt telemetry and otherwise use one source of stored distance intervals. Each interval must fit entirely inside active time. Missing time, pauses and interruptions split efforts. We interpolate within an interval at its average speed, so a boundary is approximate. The 60-second interval limit and 12 m/s ceiling are conservative screening choices. Coarser data or unexplained active-time discrepancies can leave a PR blank. Outdoor distance never implies treadmill grade.

Workout symbols follow the recorded sport. Distance sports show pace on foot, splits per 100 m or yd in the pool and per 500 m rowing, and speed for rides and similar activities. Other workouts lead with time, heart rate or active energy.

Heart rate charts expand bundled HealthKit samples at their original timestamps. Older low-coverage sessions get a refresh on sync. For non-running activities, HealthKit workout average and maximum heart rates take precedence over summaries recalculated from the visible samples. Elliptical uses a single activity label regardless of location metadata. A distance total alone supports average speed but cannot establish a speed trace. Extra sports use existing permissions. No new sport-specific model feeds the running estimates.

The [history](screenshots/history.png), [walk](screenshots/walk.png), [cycling](screenshots/cycle.png) and [strength](screenshots/strength.png) screenshots show synthetic data on iPhone 15.

## Workout delivery

After onboarding, RunLab registers a workout observer at launch and requests immediate HealthKit background delivery. iOS schedules these updates after the phone receives the workout. The observer waits for pending sync work before acknowledging delivery. When protected data is inaccessible, RunLab defers access until unlock or the next foreground sync. Routine successful updates stay quiet. Settings shows the last sync time.
