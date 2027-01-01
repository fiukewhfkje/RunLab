# RunLab Biomedical Validation Suite

Reproducible, zero-dependency Python validation suite for RunLab's submaximal VO₂max and experimental HR-only lactate threshold estimators.

## Dataset Attribution (CC BY 4.0)

- **Title:** Graded Incremental Test Data (Cycling, Running, Kayaking, Rowing): an open access dataset
- **Authors:** Donne, Bernard; Fleming, Neil; Campbell, Garry; Ward, Tomás; Crampton, David; Mahony, Nick (Human Performance Laboratory, School of Medicine, Trinity College Dublin)
- **DOI:** [`10.5281/zenodo.10841412`](https://doi.org/10.5281/zenodo.10841412)
- **License:** Creative Commons Attribution 4.0 International (**CC BY 4.0**)
- **Archive:** `data_v2.zip` (6,736,548 bytes, MD5 `f64cb1bf4d66129daed6c1954ea6ca9f`)
- **Publication date:** 2024-03-19

> **Attribution notice:** Results in `dublin_benchmark_summary.json` and `docs/Methods.md` are derived aggregate statistics computed from the dataset above under CC BY 4.0. RunLab is an independent educational/portfolio project and is not endorsed by Trinity College Dublin.

## Data Governance

- Raw downloaded files (`data_v2.zip` and `zenodo_10841412_metadata.json`) are stored **only** in `research/cache/`, which is gitignored.
- No raw `.zip` or `.xlsx` files, participant rows, names, DOBs, or identifiers may ever be committed or placed outside `research/cache/`.
- `dublin_benchmark_summary.json` contains **aggregate summary metrics only**.
- `Packages/RunLabCore/Tests/RunLabCoreTests/Fixtures/dublin_math_parity_vectors.json` contains **strictly synthetic/constructed mathematical verification vectors** for `< 1e-6` Swift/Python numerical parity testing.

## Reproduction

Requires Python 3.10+ (standard library only — no `pip` dependencies):

```bash
python3 research/evaluate_dublin.py
```

The script:

1. Downloads `data_v2.zip` from the Zenodo API (`https://zenodo.org/api/records/10841412`) into `research/cache/` (or reuses the cached file if present) and verifies its MD5 checksum against the Zenodo record metadata.
2. Inspects the full workbook schema across all 284 running tests (`Sheet1` metadata labels, `Sheet2` stage telemetry including `Bla` blood lactate in mmol/L, `Sheet3` summary metrics including `Tlac`).
3. Evaluates three submaximal VO₂max models:
   - **Model A (Primary):** Multi-stage ACSM linear extrapolation + Tanaka HRmax (`208 - 0.7 × age`)
   - **Model B (Comparison):** Multi-stage ACSM linear extrapolation + Fox HRmax (`220 - age`)
   - **Model C (Comparison):** Single-stage ACSM + Swain et al. (1994) using Tanaka HRmax
4. Computes subject-grouped error metrics (using de-identified DOB + gender and DOB + gender + height proxies), sensitivity ablations (HR span, min stages, HR ceiling), age-band stratification (including `<18` exploratory), fitness-tertile stratification, and Tanaka vs Fox checks against observed `HRmax`.
5. Evaluates two zero-lactate HR-only lactate threshold estimators (**HR-Speed Deflection Point** piecewise 2-segment OLS and **85% Tanaka HRmax speed proxy**) against **OBLA 4.0 mmol/L**, **Modified Dmax** (Bishop et al., 1998), and Dublin's lab-reported **`Tlac`** (Raleigh et al., 2018).
6. Writes:
   - `research/dublin_benchmark_summary.json`
   - `Packages/RunLabCore/Tests/RunLabCoreTests/Fixtures/dublin_math_parity_vectors.json`

## Key Findings (Summary)

- **VO₂max (identical `n = 141` eligible adult tests, 100 unique proxy subjects):**
  - Model A (Tanaka multi-stage): bias `+1.47`, MAE `5.33` mL/kg/min, MAPE `8.20%`, 95% LoA `[-11.99, +14.92]`, within ±5: `55.3%`, `r = 0.620`.
  - Model B (Fox multi-stage): bias `+2.87`, MAE `5.89` mL/kg/min, MAPE `9.12%`, 95% LoA `[-10.67, +16.42]`, within ±5: `50.4%`, `r = 0.627`.
  - Model C (Swain single-stage): bias `+10.06`, MAE `10.76` mL/kg/min, MAPE `16.97%`, 95% LoA `[-3.96, +24.07]`, within ±5: `18.4%`, `r = 0.613`.
- **Lactate threshold (`n = 281` tests with ≥ 5 monotonic stages):**
  - HRDP detected in `256/281` (`91.1%`), systematically underestimating OBLA 4.0 (`−2.23 km/h`, MAE `2.28 km/h`, `−12.3 bpm`), modified Dmax (`−1.56 km/h`, MAE `1.76 km/h`, `−8.7 bpm`), and lab `Tlac` (`−1.23 km/h`, MAE `1.58 km/h`, `−6.3 bpm`).
  - **Verdict:** Experimental only; not accurate enough for individual training prescription.

See [`docs/Methods.md`](../docs/Methods.md) for full tables, formulas, and limitations.

### Replaying the archived T6 experiment

Run `python3 research/compare_treadmill.py /private/path/probe.jsonl --seconds N` with the last second verified against the paired Watch distance samples. Keep personal exports outside Git. The script accepts the original T6 0x07FE layout and checks for continuous one-second counters. Use only a continuous moving trial.

Each packet represents the preceding second. The script compares rolling distance differences with mean belt speed over the same window. Both come from the console. The distance series can stand in for GymKit only where the paired increments were verified. Longer windows smooth whole-meter rounding and can hide transitions.

The pace comparison holds distance and duration fixed and changes only the incline input to the RunLab Minetti formula. It compares recorded grade, a uniform grade inferred from total ascent, and an assumed flat belt. This isolates input sensitivity. It cannot validate oxygen uptake or reconstruct when a hill occurred.

### Comparing model inputs locally

For a continuous indoor run with separate legacy treadmill and Watch session JSON files, run these commands from the repository root after building RunLabCore with SwiftPM on macOS.

```sh
b=Packages/RunLabCore/.build/debug
swiftc -j 1 -I "$b" -L "$b" -lRunLabCore research/ReplayModels.swift -o "$b/replay-models"
"$b/replay-models" "$watch_file" "$belt_file"
```

Use only verified pairs with matching distance increments. The replay clips the workout to the shared distance window and groups consecutive Watch distance samples into nonoverlapping blocks. It holds resting HR at 60 and varies hypothetical maximum HR to expose changes in model selection. Compare like methods only. These are sensitivity tests on the same heart rate observations, with no laboratory reference. Leave production smoothing unchanged pending independent runs.

### Personal RunLab build

From the repo root run `xcodegen generate --spec personal.yml` and build RunLabPersonal.xcodeproj with local signing and `TREADMILL_NAME` set to the exact advertised T6 name. This replaces the public build on the phone and uses the same workout store. Settings → Mode remembers Standard or T6 Recorder across launches. Standard hides capture and saved indicators while keeping the files. The public project excludes Bluetooth entirely.

Tap **Record T6** on Overview with the console awake. Allow Bluetooth and wait for **Start the belt** or **Connected · belt stopped**. Only **Recording** with a speed confirms moving data. If startup times out after two minutes, the status distinguishes a connection timeout, missing readings and zero speed. Tap **Record T6** to retry. Once recording starts, capture continues until you tap **Finish** or Bluetooth disconnects (for example, when the treadmill goes to sleep). iOS suspension can delay finalization until wake. Traces are separate from workouts and may include heart rate. The badge uses the single local trace with the most overlap divided by the full elapsed Watch workout, including pauses. At least 90% shows **T6 trace saved**, smaller overlaps show **Partial T6 trace** with the percentage, and no overlap shows nothing. File timestamps measure time overlap only. Check packet gaps separately before analysis. Deleting a workout leaves the research copy in place.

Copy files locally from the unlocked phone’s RunLab container under `Library/Application Support/Traces` (or run `scripts/backup-personal-data.sh <device-udid>` to snapshot `RealData/` and `Traces/` into `~/RunLab-Private-Data/` outside Git). This directory is excluded from backup. No uploads or automatic deletion. Check recording through lock, disconnect, next start and Watch pairing on hardware. When analyzing paired runs, check Apple Health `elevationAscendedMeters` and belt-speed residuals to separate GymKit-linked runs from Watch-only runs before pooling Watch-only error stats. The Python replay expects continuous movement from second one. Swift replay uses legacy session records.

## Dynamic replay

Run `swift test --package-path Packages/RunLabCore -j 2` then `python3 research/replay_dynamic.py` on the development Mac with Xcode's SwiftPM debug library. Uses the same verified Dublin archive and submaximal eligibility as the stage baseline, including the exploratory youth subset. [Source and attribution](../docs/Methods.md) · [Dublin dataset](https://doi.org/10.5281/zenodo.10841412).

We fed the production Swift analyzer simulated GymKit records using each selected three-minute stage's speed, zero ascent, age in completed years and default resting HR. Five-second heart rate samples either hold the stage reading or transition linearly from the previous reading over 60 seconds. Both start at the first selected reading. Peak oxygen measurements are used for scoring and prior cohort quality checks only.

| Scenario | Returned / eligible tests | Mean absolute error | Mean estimate minus peak | Within 5 |
|---|---:|---:|---:|---:|
| Adults, held | 141/141 | 7.83 | +5.74 | 47 |
| Adults, transition | 138/141 | 8.48 | +6.76 | 45 |
| Under 18, held | 10/10 | 6.17 | +5.15 | 5 |
| Under 18, transition | 10/10 | 6.89 | +6.09 | 5 |

Errors in mL/kg/min are per returned test. Some runners appear multiple times. This is a stress test with invented within-stage timing and idealized distances. It cannot validate real Watch signals, incline timing or individual uncertainty. The scenarios even differ in who qualifies. Do not subtract the average bias from new workouts. A stronger test needs synchronized raw streams and measured peaks in independent runners, with all tests from each runner kept together.

### Alternate running cost experiment

Run `python3 research/replay_dynamic.py --leger`. In a temporary build only, substitute the Léger–Mercier flat cost (2.209 + 3.1633 × km/h) for the flat portion of ACSM running cost. Keep the same heart rate assumptions and dynamic estimator. All replay stages are level.

| Scenario | Returned / eligible | Mean absolute error | Mean estimate minus peak | Within 5 |
|---|---:|---:|---:|---:|
| Adults, held | 141/141 | 5.97 | +0.42 | 70 |
| Adults, transition | 141/141 | 6.32 | +1.54 | 64 |
| Under 18, held | 10/10 | 4.91 | −0.31 | 6 |
| Under 18, transition | 10/10 | 4.62 | +0.61 | 6 |

The held adult comparison uses the same 141 tests, with a 24% reduction in average absolute error. The transition comparison has different return counts. The candidate was chosen after examining Dublin results, so the improvement needs replication elsewhere. *(Historical snapshot: at the time of this replay the app still used ACSM; on 2027-01-01 dynamic running cost moved to Léger–Mercier + `terrain` uphill/downhill transition — see below and [`docs/Methods.md`](../docs/Methods.md).)*

### Independent running cost check

Run `python3 research/check_running_cost.py`. [Brill and Kram (2020), CC BY 4.0](https://zenodo.org/records/4397482) measured oxygen use around the walk–run transition. Compare only running trials at or above RunLab's unambiguous running threshold (1.8 m/s). Convert angles to fractional grades and cap at 25% as in the app. Both equations use the same uphill term. No coefficients were fitted.

| Incline | Runners | Trials | Current absolute error | Alternate absolute error |
|---|---:|---:|---:|---:|
| Level | 10 | 30 | 3.86 | 1.69 |
| 5° (8.75% grade) | 10 | 29 | 1.71 | 2.74 |
| 10° | 9 | 15 | 8.06 | 10.48 |
| 15° | 1 | 1 | 16.09 | 18.48 |

Errors are trial means in mL/kg/min for oxygen use at the recorded workload. The ten trained male runners contributed multiple trials. Flat speeds were 1.9–2.3 m/s. This checks one part of the model, with no measured maximum or mild inclines between level and 8.75%. It gives no switching threshold for GymKit. Keep both sides of any incline sensitivity check on the same base equation. Switching formulas only at exactly zero would count the equation change itself as an incline effect.

The same script checks [Lanferdini et al. (2020), supplemental workbook](https://doi.org/10.3389/fphys.2020.00979.s001), CC BY 4.0. All 20 participant records have both fixed-speed oxygen measurements. The exact grade was unclear in the [protocol](https://doi.org/10.3389/fphys.2020.00979), so we tested two assumptions. At 12 km/h current vs alternate errors were 3.72 vs 1.99 assuming level and 4.94 vs 2.80 assuming 1%. At 16 km/h they were 4.91 vs 2.44 and 7.03 vs 3.68 respectively. These are the same observations under two assumptions. The file includes peak oxygen uptake but lacks corresponding steady-stage heart rates for the app's full calculation.

### Smooth uphill experiments

Run `python3 research/check_running_cost.py` and `python3 research/replay_dynamic.py --blend terrain`. The latter builds a disposable Swift package. The app is unchanged. The replay changes only the dynamic running equation at nonnegative grades. Do not apply these prototypes to downhill transitions.

- `current` and `leger` use the same uphill addition with different flat costs. `acsm_ratio` and `leger_ratio` instead multiply the cost above resting by RunLab's Minetti ratio.
- `smooth` fades from leger to current from 0% to 8.75%. `delayed` starts at 3%. `terrain` fades from leger to leger_ratio over 3–8.75%. The weight is t²(3−2t), where t is the fraction of that interval traversed, clipped to [0,1]. All retain an uphill adjustment throughout. The endpoints are study grades chosen for exploration. They are not physiological thresholds.
- The script checks increasing cost without abrupt jumps every 0.01 percentage point up to 25% for five speeds. The flat Dublin replay cannot distinguish blends sharing the same flat equation.

Additional group averages come from [Jones & Doust, Table 1](https://www.czech-kt.cz/wp-content/uploads/2016/03/avaliacao_03.pdf#page=3) and [Lemire et al., supplementary tables, CC BY 4.0](https://doi.org/10.3389/fphys.2021.697315.s001). The latter reports corrected oxygen use. Each speed receives equal weight. Errors against group averages cannot measure individual accuracy. Do not pool them with individual trials.

| Mean absolute oxygen cost error (mL/kg/min) | Current | Smooth | Delayed | Terrain |
|---|---:|---:|---:|---:|
| Jones & Doust, 1% | 8.00 | 4.43 | 4.29 | 4.29 |
| Jones & Doust, 3% | 7.50 | 4.79 | 3.78 | 3.78 |
| Lemire, level | 0.51 | 3.67 | 3.67 | 3.67 |
| Lemire, 5% | 0.91 | 2.00 | 3.04 | 3.40 |
| Lemire, 10% | 5.23 | 5.23 | 5.23 | 3.26 |
| Brill & Kram, 8.75% | 1.71 | 1.71 | 1.71 | 1.71 |
| Brill & Kram, 17.63% | 8.06 | 8.06 | 8.06 | 2.62 |

*(Initial recommendation superseded 2027-01-01)*: After reviewing published ACSM overestimation evidence (including Léger & Mercier 1984 and the 2023 validation study) and running synthetic sensitivity simulations on the retained `grade ≤ 1.5%` and `≤ 5%` rule, RunLab switched the **dynamic** estimator (`vo2_dynamic_kinetics_v4` / `vo2_steady_hrr_v3`) to Léger–Mercier flat + the `terrain` smooth uphill transition (with continuous Minetti-ratio scaling for `grade < 0`). Progressive-stage tests remain ACSM. Note that `patch_estimator` in `research/running_cost.py` targets the pre-switch ACSM line and reflects the historical replay experiment. See [`docs/Methods.md`](../docs/Methods.md) and [`docs/InclineEvidence.md`](../docs/InclineEvidence.md).
