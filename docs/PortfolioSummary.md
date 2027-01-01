# RunLab — Biomedical Engineering Portfolio Summary
For applications, start with the [current evidence and plain-language brief](ApplicationBrief.md). Historical benchmark results below apply to the named models only.

**Author:** Ashton Chang · **Version:** v0.2 Prototype (`Swift 6` / `iOS 17+` / Python 3) · **Status:** Software-verified & computationally benchmarked; paired hardware pilot completed, dynamic accuracy unvalidated

> **Core engineering thesis:** Consumer wearables omit indoor running from key physiological estimates, while naive data-driven models fail silently under population shift and optical heart-rate noise. RunLab pairs provenance-labeled iOS telemetry engineering with open laboratory validation to quantify what indoor sensors *can* and *cannot* tell a runner.

---

## 1. Problem Statement & Market Gap

Indoor treadmill runners using consumer hardware face three documented gaps:

1. **Missing cardio-fitness estimates:** Apple Fitness excludes indoor treadmill workouts from Cardio Fitness (VO₂ max) and limits classifications to ages 18+.
2. **Three-rung indoor sensor gap:** Running data degrades from full live Bluetooth telemetry (exact speed + second-by-second incline) → GymKit/NFC (exact speed + total climb only, losing *when* hills occurred) → Watch-only (wrist-estimated speed + zero incline). Pairing `Record T6` with a **Watch-only** (non-NFC) run captures all three levels from one session by summing the T6 incline trace to simulate GymKit offline.
3. **Uncharacterized sensor disagreement:** Apple Watch indoor distance relies on arm-swing modeling, while treadmill consoles reflect motor/belt speed settings. Without matched-interval logging, runners cannot even measure signed Watch-vs-treadmill disagreement (`100 × (Watch − treadmill) / treadmill`) — let alone tell whether disagreement grows with speed.

RunLab treats **measurement honesty** as a primary systems constraint: it distinguishes **Measured**, **Manual Input**, **Derived**, and **Experimental Estimate** figures, withholds estimates when physiological or coverage gates fail (surfacing short plain-language reasons behind `ⓘ`), and omits coaching bloat (no training zones, target paces, or RPE prompts). Unlike closed-source Watch-only indoor apps that trade reliability for coverage via single-number distance calibration and may write estimates into Apple Health, RunLab keeps its equations open, never exports unvalidated estimates to HealthKit, and refuses indoor estimates when belt speed or incline uncertainty makes the result too fragile.

---

## 2. System Architecture & Engineering Safeguards

RunLab separates pure computational logic from Apple hardware APIs via a cross-platform Swift Package ([`Packages/RunLabCore`](../Packages/RunLabCore)) embedded in a native 3-tab SwiftUI iOS target (**Overview**, **Workouts**, **Progress**) with zero Bluetooth. The earlier 4-tab Bluetooth FTMS capture and manual matching build is archived at git tag `pre-bluetooth-removal`; private `RunLabPersonal` (`research/Recorder/`) provides a separate Start/Finish T6 trace recorder (quiet 2-min pre-movement reset, no 90s pause timeout, auto-save on disconnect). Everything runs locally on-device with zero accounts, servers, or analytics.

| Safeguard | Implementation | Why It Matters |
| --- | --- | --- |
| **HealthKit permissions** | Read-only onboarding; write access (workouts and walking/running distance only) requested on demand on the first standalone manual save (with **Open Health** recovery and full refresh on return) | Experimental estimates and synthetic demo runs can never pollute Apple Health |
| **Observed Max HR prompt** | `ObservedMaxHeartRateDetector` alerts `New Max HR` (`Use` / `Cancel`, `dismissedObservedMaxHRBPM`) on sustained `15s+` non-cadence-locked HR `≥ +3 bpm` above baseline (no lingering workout tags or redundant Settings row) | Avoids silent HRmax overrides or cadence-lock spikes |
| **Read-only FTMS BLE *(archived)*** | Archived `FTMSTreadmillManager` (`pre-bluetooth-removal`) read `0x1826` / `0x2ACC` and subscribed to `0x2ACD` only — zero `0x2AD9` writes (removed from consumer build) | Console retains sole control of belt speed and incline; honors inverted Bit 0 ("More Data") |
| **Single-source deduplication** | `SourceDeduplicator` picks owning Watch → best-coverage Watch → single fallback | Prevents Watch + pocketed iPhone step counts from doubling cadence |
| **Physiological timestamp fidelity** | `SessionMatcher` (core package; legacy UI archived at `pre-bluetooth-removal`) matches absolute overlap with user confirmation; **zero auto-shifting** | Aligning HR peaks to belt changes erases true physiological lag and corrupts HRR |
| **Removed heuristic race predictor** | Removed `RaceTimePredictor` (archived in Git history) | Avoided shipping inconsistent submaximal Riegel effort-reserve predictions from indoor-only jogs while ignoring outdoor runs |
| **Local isolation & privacy** | `LocalSessionStore` uses atomic writes, `isExcludedFromBackup`, `completeUnlessOpen`, and `.syntheticDemo` quarantine; `scripts/check-release.py` verifies `ITSAppUsesNonExemptEncryption = NO` and absence of `CoreBluetooth` / `SavedTraceLabel` / `T6 trace saved` | Demo Mode runs stay strictly in memory; `ExportPrivacySanitizer` scrubs MACs, UUIDs, and serials |

**Software Verification:** `swift test --package-path Packages/RunLabCore --jobs 2` prints **`194 tests in 23 suites`** without a simulator, including:
- **3-hour end-to-end matched-run stress test** (full analysis + strict-width CSV export)
- **30-operation concurrent actor storage stress test** (race-free persistence & backup exclusion)
- **13 Python-to-Swift numerical parity vectors** (`10` VO₂ stage lists + `3` HR-deflection curves, tolerance `< 1e-6`)
- *(500-payload deterministic FTMS binary fuzzing ran in the archived `pre-bluetooth-removal` build.)*

---

## 3. Quantitative Biomedical Validation (Trinity College Dublin Dataset)

Models were benchmarked reproducibly using zero-dependency Python scripts ([`research/evaluate_dublin.py`](../research/evaluate_dublin.py), [`research/explore_vo2_models.py`](../research/explore_vo2_models.py)) against the **Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset** ([`doi:10.5281/zenodo.10841412`](https://doi.org/10.5281/zenodo.10841412), CC BY 4.0; `data_v2.zip`, MD5 `f64cb1bf4d66129daed6c1954ea6ca9f`). Only aggregate statistics are committed (`research/dublin_benchmark_summary.json`, `research/vo2_model_exploration_summary.json`); raw downloads remain gitignored.

- **Cohort:** 284 continuous 0%-incline Powerjog treadmill tests (Cosmed radio-telemetry HR + capillary blood lactate `Bla` in mmol/L) → 258 QC-valid adults → **`n = 141` eligible submaximal adult tests** across **100 unique proxy subjects** (`DOB, gender`), mean age **29.2 yr** (18.5–44.0 yr), mean reference VO₂peak **65.68 mL/kg/min**.

### Finding 1 — Compensating Error & Mechanistic Economy

![Seven VO2max models compared by MAE and Bland-Altman 95% LoA width](../research/figures/vo2_model_comparison.svg)

Decomposing submaximal extrapolation into *stage energy cost* and *predicted HRmax* uncovered classic **compensating error**:

| Model (Identical `n = 141` Adult Cohort) | Bias (mL/kg/min) | MAE | MAPE | 95% LoA | Within ±5 |
| --- | ---: | ---: | ---: | ---: | ---: |
| **M1:** ACSM + OLS + Tanaka (Baseline) | +1.47 | 5.33 | 8.20% | [−11.99, +14.92] | 78/141 (55.3%) |
| **B:** ACSM + OLS + Fox | +2.87 | 5.89 | 9.12% | [−10.67, +16.42] | 71/141 (50.4%) |
| **C:** Single-stage ACSM + Swain | +10.06 | 10.76 | 16.97% | [−3.96, +24.07] | 26/141 (18.4%) |
| **S3:** Léger–Mercier + OLS + Nes | −1.18 | 5.22 | **7.89%** | [−14.60, +12.24] | **84/141 (59.6%)** |

Across **2,087 adult lab stages**, ACSM (`3.5 + 0.2v`) overestimated stage VO₂ by **`+3.96 mL/kg/min`**, while Léger–Mercier (`2.209 + 3.1633 × speed_kmh`) was nearly unbiased (**`+0.09 mL/kg/min`**, MAE `3.38`). Conversely, across **266 adult tests**, Fox (`220 − age`) beat Tanaka (`208 − 0.7×age`) on raw HRmax bias (`+0.62` vs. **`−2.40 bpm`**). Yet Tanaka beat Fox on VO₂max MAE (`5.33` vs. `5.89`) solely because its lower HRmax endpoint partially cancelled ACSM's overestimate of running cost in well-trained runners. Pairing the less-biased Léger–Mercier economy equation with Nes HRmax (`211 − 0.64×age`) reduced MAPE to **`7.89%`** and improved ±5 agreement to **`59.6%`**. (Subject-grouped M1: `n = 100`, bias `+1.26`, MAE `5.10`, MAPE `7.93%`, within-subject error SD `3.23 mL/kg/min`.)

### Finding 2 — Catching the ML Domain-Shift Trap

![Age-band error and bias inversion across adult fitness tertiles](../research/figures/age_fitness_stratification.svg)

Under deterministic 5-fold subject-grouped CV, learned Ridge regression models topped the leaderboard: `M7a` (minimal Watch + Treadmill features) reached **4.93 MAE**, and `M7b` (full Apple Health features) reached **4.57 MAE** (`r = 0.658`). **Both were rejected for deployment.**

Because Dublin averages `65.7 mL/kg/min`, Ridge shrunk predictions aggressively toward the elite cohort mean. Synthetic recreational domain-shift probes exposed severe upward inflation relative to mechanistic M1:

| Synthetic Profile (M1 Baseline VO₂) | `M7a` Minimal Ridge | `M7b` Full Ridge |
| --- | ---: | ---: |
| Recreational beginner (`38.0 mL/kg/min`) | `50.32` (**`+12.32`**) | `47.29` (**`+9.29`**) |
| Recreational novice (`45.0 mL/kg/min`) | `54.60` (`+9.60`) | `57.21` (**`+12.21`**) |
| Trained amateur (`55.0 mL/kg/min`) | `60.31` (`+5.31`) | `62.71` (`+7.71`) |
| Dublin-mean trained (`67.0 mL/kg/min`) | `65.94` (`−1.06`) | `67.69` (`+0.69`) |

Even mechanistic M1 showed bias inversion across adult fitness tertiles (`+3.68` in T1 `< 61.5` vs. `−1.34` in T3 `≥ 68.4`) and high error in the sparse `< 18` subgroup (`n = 10` of 17 eligible: bias `−0.08`, **MAE `8.82`**, 95% LoA `[−21.59, +21.43]`, `r = −0.651`), directly justifying RunLab's mandatory **Teen Exploratory** flag. *Key BME takeaway:* low in-distribution CV error on an elite-biased lab dataset can hide catastrophic consumer error; mechanistic models with explicit uncertainty beat naive ML here.

### Finding 3 — Optical Wrist-HR Robustness & Negative Lactate Threshold Result

![Monte Carlo optical HR noise robustness with and without ±10 bpm outlier](../research/figures/optical_hr_noise_robustness.svg)

- **Why Huber IRLS underperformed on 3–4 stages:** In 50-trial Monte Carlo simulations (`seed = 20261230`) adding Gaussian wrist-HR noise (`σ = 0–6 bpm`) plus a single random `±10 bpm` cadence-lock-style outlier, Huber IRLS (`M4`) suffered **leverage masking** — with only 3–4 stages, a shifted endpoint bends the fitted line toward itself and looks like an inlier (`6.57 → 6.48` MAE at `σ = 0`; **`7.27` vs. `7.22` OLS** at `σ = 6`, `1.1%` rejected). Empirical Bayes slope shrinkage (`M5`, no elite intercept) resisted both regimes (**`5.36 → 5.42` MAE**, `0.0%` rejected), while noting it carries its own slope-prior assumption.

![HR-only deflection point speed errors against three blood lactate references](../research/figures/lactate_threshold_benchmark.svg)

- **Negative blood-lactate threshold result (`n = 281` tests, ≥ 5 stages):** Zero-lactate HR-Speed Deflection Point (HRDP) detected a downward bend in **`256/281` (`91.1%`)** tests and correlated well across athletes (`r = 0.815–0.824`). However, correlation masked systematic underestimation against every capillary blood reference: **`−2.23 km/h` (`−12.3 bpm`)** vs. OBLA 4.0 mmol/L, **`−1.56 km/h` (`−8.7 bpm`)** vs. modified Dmax, and **`−1.23 km/h` (`−6.3 bpm`)** vs. lab `Tlac` (median `Tlac` occurred at **`93.2%`** of observed HRmax). The 85% Tanaka proxy fared worse (`−3.47 km/h` vs. OBLA 4.0). RunLab keeps HRDP strictly **Experimental** and never uses it for training zones.

---

## 4. Honest Limitations & Next Hardware Phase

**Completed work is strictly software and computational.** The claims below have *not* yet been verified on physical consumer hardware:

1. **Sensor & protocol gap:** Dublin used Cosmed radio-telemetry HR and calibrated 0%-incline laboratory treadmills. Neither the ACSM grade term (`0.9vg`) nor Minetti (2002) flat-equivalent time is validated against gas exchange here.
2. **Population coverage:** Dublin contains **0 adults aged 45+** and only **10 eligible `< 18` tests**; individual Model A 95% LoA span **26.9 mL/kg/min**, with **44.7%** missing by more than ±5 mL/kg/min.
3. **Upcoming physical execution (see [DeviceVerificationChecklist.md](DeviceVerificationChecklist.md)):**
   - **BowFlex T6 live FTMS verification:** Confirm frame/firmware, live `0x2ACC` capabilities and `0x2ACD` delivery (`speed`, `incline`, `distance`, `elapsedTime`), reconnects, and screen-lock behavior; archive sanitized raw JSONL logs if anomalies appear.
   - **Apple Watch SE real HealthKit sync:** Confirm SE generation/OS, read-only onboarding, on-demand manual workout writes, sample density, optical HR noise/gaps, and `.motionPaused` events.
   - **Personal repeatability pilot (`3× Easy` / `3× Fast`):** Run six alternating, steady sessions across separate days on the same machine with fixed Watch placement and calibration; analyze one observation per day and export via `BMEReportExporter` / `CSVExporter`.
   - **Distribution & ethics:** Decide between 7-day personal signing and enrolled team/TestFlight; obtain school-mentor review, consent, and protections for minors before collecting any external participant data.

*Reproducibility:* `python3 research/evaluate_dublin.py && python3 research/explore_vo2_models.py && python3 research/generate_figures.py` · Full details in [Methods.md](Methods.md) and [ScienceWalkthrough.md](ScienceWalkthrough.md).
