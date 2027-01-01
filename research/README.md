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

### RunLab Trace

The separate personal recorder keeps Bluetooth and its permissions out of the consumer target. In `research/Recorder`, run `xcodegen generate` and supply the local signing team and `TREADMILL_NAME` build setting for the exact advertised T6 name. The app reads only the observed 28-byte 0x07FE layout. It never sends treadmill control commands.

Tap **Record T6** with the console awake. Allow Bluetooth, wait for **Start the belt**, then begin normally. The initial timeout is two minutes. Disconnect or 90 seconds without movement ends capture. A longer pause can split a run. iOS suspension can delay finalization until wake. Each notification is appended to a new per-run file in the app's backup-excluded `Library/Application Support/Traces` folder. Files can contain heart rate. Copy them locally from the unlocked phone using the RunLabRecorder app data container. Retain originals until copies are verified. No upload or automatic deletion occurs.

For the first hardware check, confirm the count increases, lock and unlock during recording, then verify the saved file and a fresh session on the next start. Inspect gaps and verify the Watch connection separately. The Python T6 replay accepts uninterrupted moving traces from second one. The Swift comparison above requires legacy session records, not raw JSONL.
