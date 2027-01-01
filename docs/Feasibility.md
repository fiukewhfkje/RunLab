# Feasibility and Roadmap

Research reviewed December 29, 2026. Software architecture, analytics, Demo Mode, and computational validation are complete (**v0.2 prototype**). Physical device verification with the BowFlex T6 and Apple Watch SE is the next execution phase.

## Status Summary: Software-Verified vs. Pending Hardware

| Area | Status | Notes |
| --- | --- | --- |
| Core package & iOS 17+ SwiftUI app (`RunLabCore` + `RunLab`) | **Implemented & Software-Verified** | 3-tab shell (`Overview`, `Workouts`, `Progress`), zero BT in public build, `ObservedMaxHeartRateDetector` / `New Max HR` alert, `ITSAppUsesNonExemptEncryption = NO`, `scripts/check-release.py` |
| HealthKit client (`HealthKitService`) | **Implemented & Software-Verified** | Read-only onboarding, on-demand manual workout/distance writes with `Open Health` recovery and full refresh on return, anchored/observer sync, `restingHeartRate`, `.motionPaused` handling; **real Watch SE sync pending** |
| Read-only FTMS stack (`FTMSParser`, `FTMSSessionAssembler`, `FTMSTreadmillManager`, `BLERawLogExporter`) | **Archived (`pre-bluetooth-removal`)** | Removed from consumer `RunLab` build; private `RunLabPersonal` (`research/Recorder/`) provides a pure Start/Finish toggle (quiet 2-min pre-movement reset, no 90s pause timeout, auto-save on disconnect) |
| Atomic backup-excluded storage & `.syntheticDemo` quarantine | **Implemented & Software-Verified** | Legacy session decoding retained, 30-operation concurrency stress test passing, 15-run Demo Mode isolated in memory |
| Analytics & exporters (`WorkoutAnalyzer`, `CSVExporter`, `BMEReportExporter`, `RunComparisonEngine`) | **Implemented & Software-Verified** | `179 tests in 23 suites`, 3-hour stress test, 13 Python-to-Swift parity vectors (`< 1e-6`) |
| Computational validation (Trinity College Dublin, CC BY 4.0) | **Completed** | Reproducible Python suite + 4 SVG figures; see [Methods.md](Methods.md) and [PortfolioSummary.md](PortfolioSummary.md) |
| BowFlex T6 live FTMS verification | **Pending Physical Device Testing** | Exact frame/firmware, `0x1826`/`0x2ACC`/`0x2ACD` live delivery, reconnects, screen lock |
| Apple Watch SE real HealthKit sync | **Pending Physical Device Testing** | SE generation/OS, optical HR/distance/step/pause coverage, calibration state |
| Personal repeatability pilot (`3× Easy` / `3× Fast`) | **Pending Physical Device Testing** | Multi-day protocol in [ScienceWalkthrough.md](ScienceWalkthrough.md#5-your-first-real-world-bme-experiment) |
| Signing & TestFlight distribution | **Open Decision** | Personal Team 7-day profile vs. $99/yr Program enrollment / adult account holder |

## Verify the actual devices first

Follow the timed walkthrough in [DeviceVerificationChecklist.md](DeviceVerificationChecklist.md) to execute these checks:

1. **Confirm exact treadmill model & firmware.** Read the model on the frame label without recording the serial number. The [BowFlex T6](https://www.bowflex.com/products/t6-treadmill) has Quick Dial controls and [explicit FTMS support](https://help.bowflex.com/hc/en-us/articles/53711182655380-BowFlex-T6-Treadmill-General-Information). The [European T6 disclosure](https://www.johnsonfitness-shop.eu/assets/img/T6-EU-DA-vernetzte-Produkte_DE_EN_FR_NE.pdf) lists distance but does not establish speed and incline availability on this particular unit. The older [BXT6 manual](https://download.bowflex.com/supportdocs/AM_OM/Bowflex/BFX.BXT6.BXT028.AM.OM.global.EN.pdf) shows a different button console and app connectivity. Treat standard telemetry on that model as unknown.
2. **Probe BLE characteristics safely.** Close other connected fitness apps. In **Capture → BLE Probe** (archived at git tag `pre-bluetooth-removal`) or with a BLE inspector, check both idle and active workout modes. Discover services after connecting even if the advertisement omits them. Look for [Fitness Machine Service](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/) `0x1826`, feature flags `0x2ACC`, and Treadmill Data notifications `0x2ACD`. Subscribe only. Never issue belt or incline commands (`0x2AD9`). Audio pairing alone proves nothing.
3. **Compare live packets against console readings.** Have a helper record console readings during ordinary use. Check two steady speeds, a grade change, pause, resume, and disconnect. Compare timestamps, units, changing fields, and cumulative distance against the console. Repeat after reconnecting. Export any anomalies via **Export Raw BLE Log** (archived at `pre-bluetooth-removal`) or private `RunLabPersonal` JSONL traces. If speed alone works, archived replay logic integrates contiguous intervals and labels the distance `derived`. If no usable data arrive, use **Manual Log** and user-marked steady sections — do not spend break decoding a proprietary protocol.
4. **Verify Apple Watch SE HealthKit sync.** Identify the SE generation and installed OS. Record Indoor Run with Apple's Workout app. Confirm heart-rate samples, timestamps, distance, pauses, and step coverage on the paired iPhone after sync. [Watch calibration](https://support.apple.com/en-us/105048) matters for indoor pace and distance. Heart rate is an optical sensor estimate. Apple documents [SE stride samples](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/runningstridelength) for outdoor runs; do not depend on indoor stride, ground contact time, or vertical oscillation. [Apple cardio fitness](https://support.apple.com/en-us/108790) excludes indoor workouts and currently lists classifications for ages 18+. Missing scores must remain acceptable.

## Budget in focused hours (Remaining vs. Completed)

Original planning estimates for one student with working Xcode, real devices, and time for repeated runs:

| Milestone | Est. Hours | Status | Done when |
| --- | ---: | --- | --- |
| Minimum manual workflow | 10–18 | **Software Complete** | Select a run, chart HR with gaps, enter console total, compare distances, export CSV |
| Connected prototype & analytics | 20–35 | **Software Complete** | 3-tab Apple Health-first build, full analytics & Demo Mode (foreground FTMS capture/replay & matching UI archived at `pre-bluetooth-removal`) |
| Hardware and signing check | 2–5 | **Pending** | BLE fields documented on BowFlex T6 and a signed iPhone build queries a real Watch SE workout |
| Personal repeatability pilot | 4–6 | **Pending** | `3× Easy` / `3× Fast` runs across separate days exported via BME Report |
| Private beta (TestFlight) | 15–30 rem. | **Pending** | Real-device edge cases, interrupted capture, accessibility pass, privacy disclosures, and beta review |

Note: AI assistance accelerated code, fixtures, and computational validation. It cannot supply physical runs, fix treadmill firmware, or establish real-world measurement validity.

## Distribution and open decisions

[Free personal signing](https://developer.apple.com/support/compare-memberships/) has seven-day profiles and capability limits — verify HealthKit provisioning immediately on the iPhone 15. [Program enrollment](https://developer.apple.com/help/account/membership/program-enrollment) generally costs US$99/year and requires legal majority for individual enrollment. If underage, arrange an eligible adult account holder or an enrolled school team before promising distribution. Never share credentials. For 10–15 friends, use an invitation-only external [TestFlight group](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/), expecting first-build review and 90-day build expiry. Local analysis needs no paid API or server, though Apple still handles beta distribution and diagnostics.

Open decisions to resolve next:
- Exact treadmill model/firmware and which FTMS fields (`speed`, `incline`, `distance`, `elapsedTime`) update live.
- Apple Watch SE generation/OS and actual indoor HealthKit sample density/pause events.
- Signing team (personal vs. adult/school enrolled team) for ongoing device installs or TestFlight.
- Before collecting participant data from others for research, obtain school-mentor guidance on review, consent, and protections for minors. See [Apple guidelines §5.1.3](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research).
