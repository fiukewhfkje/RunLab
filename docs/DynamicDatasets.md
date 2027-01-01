# Public Continuous Treadmill Datasets for Dynamic Model Validation

Verified on 2027-01-01 via live API queries, HTML checks, HTTP `HEAD`/`Range` requests, and in-memory file header/schema inspection. No raw external datasets were saved into the repository. For static/submaximal VO₂max benchmarks and optical PPG datasets, see [DatasetCatalogAndErrorFloor.md](DatasetCatalogAndErrorFloor.md).

## Bottom Line

**This search found no single openly downloadable dataset providing continuous time-series `HR + speed + incline + VO2` during healthy running.** Pick a validation split across three complementary datasets:

1. **Strongest overall for dynamic running (`time, Speed, HR, VO2`, no incline):** **University of Málaga v1.0.1** (PhysioNet / AWS S3) — 992 breath-by-breath maximal tests, instant 23.1 MB CSV download.
2. **Only dataset in this review verified with continuous `Time, HR, Speed, Elev (%), VO2` in the same rows:** **UVA CPET** (`suchethassharma/CPET`, GitHub) — 30 breath-by-breath tests (15 HFrEF, 15 Metabolic Syndrome), **walking-only clinical cohort** (`≤ 3.5 mph`), **no repo license**.
3. **Best open check for running incline scaling (`HR + VO2` at `0°–15°`, non-continuous):** **Brill & Kram (2020)** (Zenodo / Dryad) — tiny CC BY 4.0 / CC0 steady-state table.

---

## Verified Accessible Datasets

| Dataset | Link / DOI | Access & License | N & Modality | Time Resolution | Verified Fields | Incline? | Main Limits |
|---|---|---|---|---|---|---|---|
| **University of Málaga Treadmill Tests (v1.0.1)** | [PhysioNet](https://physionet.org/content/treadmill-exercise-cardioresp/1.0.1/) · [`10.13026/7ezk-j442`](https://doi.org/10.13026/7ezk-j442) · [AWS S3](https://physionet-open.s3.amazonaws.com/?list-type=2&prefix=treadmill-exercise-cardioresp/) | **Open anonymous HTTP 200** (`test_measure.csv` 23.1 MB, `subject-info.csv` 33 KB). **License discrepancy:** bundled `LICENSE.txt` is **CC BY-NC-SA 4.0**; PhysioNet page references Contributor Review Health Data License 1.5.0. | 857 athletes, 992 maximal GETs (ages 10–63, ~15% F); running + walking warmup (`5 km/h`), ramp or `0.5–1 km/h` step increments | Continuous **breath-by-breath** (`time` in s) | `test_measure.csv`: `time, Speed, HR, VO2, VCO2, RR, VE, ID_test, ID`; `subject-info.csv`: `Age, Weight, Height, Humidity, Temperature, Sex, ID, ID_test` | **No** (not recorded; protocol varied speed) | Missing incline column; license mismatch to clarify before redistributing derived weights; athletic/male skew; 30 tests lack gas data. |
| **UVA CPET (`HF.zip` + `MetSyn.zip`)** | [GitHub `suchethassharma/CPET`](https://github.com/suchethassharma/CPET) · Paper: [Brown et al. (2022), *BioData Mining*](https://doi.org/10.1186/s13040-022-00299-6) (paper is CC BY 4.0) | **Open anonymous HTTP 200** (`HF.zip` 567 KB, `MetSyn.zip` 746 KB). **No LICENSE file** in GitHub repo (default all-rights-reserved risk). | 30 adults: **15 HFrEF** (ages 54–85, 11M/4F, max speed `0.0–3.0 mph`, max elev `0–14%`, 5,080 breath rows) + **15 MetSyn** (ages 45–69, 1M/14F, max speed `1.7–3.5 mph`, max elev `5–15%`, 6,564 breath rows) | Continuous **breath-by-breath** (`Rest`, `Warmup` [MetSyn], `Test`, `Recovery`) | Sheet 1: `Gender, Age, Height (cm), Weight (kg), BMI, Condition`; Sheet 2: `Time (min), METS, HR, V'O2 (L/min), V'O2/kg, V'CO2, RER, V'E, VE/VO2, VE/VCO2, RR, VTex, VTin, Speed (mph), Elev (%)` | **Yes** (`Elev %`, step-increasing) | **Walking only** (no running); older/clinical physiology (beta-blockers/HF chronotropic incompetence likely — unverified in files); zero-HR dropout rows (19 HF, 16 MetSyn); 1 HF file has `0` max speed/elev; unset repo license. |
| **Ingraham, Ferris, & Remy (2019)** | [Figshare `7473191.v4`](https://doi.org/10.6084/m9.figshare.7473191.v4) · Paper: [`10.1152/japplphysiol.00714.2018`](https://doi.org/10.1152/japplphysiol.00714.2018) | **Open anonymous GET/Range (`206`)** (`HEAD` returns `403`). **8.59 GB** (`Subject01–10.mat`, HDF5 / MATLAB v7.3 + 795 KB PDF). **License unset** in Figshare API. | 10 healthy adults (8M/2F, ages 24–37); 21 conditions incl. flat walk (`0.6, 0.9, 1.2 m/s`), **incline walk** (`4°, 9°` at `0.6, 1.2 m/s`), backwards walk, **flat run** (`1.8, 2.2, 2.7 m/s`), cycling, stairs | Continuous time-series with discrete `Activity Code` label per sample (not continuous belt telemetry) | `Metabolics System`: `VO2 (mL/s), VCO2 (mL/s), RER, Breath Frequency, Minute Ventilation, SpO2, HR`; plus 16-ch EMG, 54-ch APDM IMUs, Empatica accel/EDA/temp | **Yes, coded** (`0°, 4°, 9°` walk only) | **No inclined running**; small `N = 10`; submaximal only (no VO₂max); discrete condition labels only; 8.59 GB download; unset license. |
| **Brill & Kram (2020)** | [Zenodo `4397482`](https://doi.org/10.5281/zenodo.4397482) · [Dryad](https://doi.org/10.5061/dryad.00000002r) | **Open anonymous HTTP 200** (`data.xlsx`, 33.7 KB). **CC BY 4.0** (Zenodo) / **CC0** (Dryad). | 10 male mountain runners; 120 running + 120 walking trials across `0°, 5°, 10°, 15°` (`0–26.8%` grade) | **Steady-state averages** (242 rows; NOT continuous) | `Subject, Incline (°), Gait, Velocity (m/s), Pmet (W/kg), HR (bpm), VO2 (ml/min/kg), RER` | **Yes** (`0°–15°`, run + walk) | Not continuous / no transient kinetics; no VO₂max; small male-only sample; transition speeds only. |
| **Walk–Run Variable-Speed (LIBiAM, 2022/2023)** | [Zenodo `6403278`](https://doi.org/10.5281/zenodo.6403278) (`k5_Anonymous.rar`, 19.8 MB) · [Zenodo `7872393`](https://doi.org/10.5281/zenodo.7872393) (`Datos Zenodo.xlsx`, 165 KB) | **Open anonymous HTTP 200**. **CC BY 4.0**. | 28 males (age `32.5 ± 11.0`); COSMED K5 staircase (`3.0 km/h + 0.5 km/h` every `15 s`) around walk–run transition | `6403278`: raw `.rar` (contents **not extracted/verified**); `7872393`: summary sheets only | `7872393`: `Vo2 Basal, VO2/kg/min`, mechanics (`Wext, Wint`, stride); `6403278`: raw COSMED K5 exports | **No** | Flat only; male only; walk–run transition range; `.rar` interior schema and HR presence unverified here. |
| **Dublin Graded Incremental (RunLab baseline)** | [Zenodo `10841412`](https://doi.org/10.5281/zenodo.10841412) | **Open anonymous HTTP 200** (`data_v2.zip`, 6.7 MB, already cached in `research/cache/`). **CC BY 4.0**. | 284 running tests (among 835 total across 4 sports) | **Stage-averaged** (6–11 rows/test; NOT continuous) | `Sheet2`: `Actual Power` (speed km/h), `HR, VO2, Bla, SR/Cadence`; `Sheet3`: `VO2max, Hrmax, Tlac` | **Protocol fixed at 0%** | Stage averages hide transient ODE dynamics; no incline column. |

---

## Checked & Excluded (Summary-Only, No VO₂, Restricted, or Unusable)

- **Eskişehir Modified Bruce (`10.5281/zenodo.24190482`)** — Open HTTP 200, CC BY 4.0 (`DATA_SET.xls`, 139 KB, `N = 25`), summary endpoints only.
- **Dryad `10.5061/dryad.443m08h` / Zenodo `4946585`** — Open CC0 (19 KB `.xlsx`, `N = 12`), HR exponential-kinetics summary parameters, no continuous VO₂/incline.
- **Posture CPET (`10.5281/zenodo.19330868`)** — Open CC BY 4.0 (119 KB `.xlsx`), posture comparison summary data, not running.
- **Figshare `7390625`** — CC BY 4.0, four 5.6 KB summary tables + figures only.
- **OLOS Wang & Hunt (2023)** ([`10.34914/olos:szica6xuenc23pe4ft6smihktq`](https://doi.org/10.34914/olos:szica6xuenc23pe4ft6smihktq)) — 20 subjects, 35-min dynamic treadmill HR-control trials (`HR target, HR, commanded speed`), **no VO₂** and **request-gated** (`olos.swiss` also failed TLS hostname validation on `2027-01-01`).
- **MPMRD (`10.5281/zenodo.23098209`)** — `N = 30`, COSMED K5 + wearables + instrumented treadmill; **restricted** (0 public files).
- **Alfaro et al. (`10.5281/zenodo.23208045`)** — `N = 6`, treadmill ramp to exhaustion + Polar H10; **embargoed until 2027-04-07**.
- **`pslade2/EnergyExpenditureEstimation`** (GitHub) — no license file, walking only, EMG/GRF gait-cycle bins (no continuous HR/speed running).
- **`SKATElin215/DynamicTreadmillMetabolics`** (GitHub, MIT) — walking gait-asymmetry summary CSVs only.
- **`oxynet-cpet/pyoxynet`** (GitHub) — synthetic cGAN CPET generator (no human validation ground truth, no incline input).
- **Mendeley "6 healthy young subjects" (COSMED K5)** — flat walking/running/skipping, `N = 6`, no incline (Mendeley API returns `401` without auth; page metadata only).

---

## Recommendations for RunLab Dynamic Model Validation

1. **Primary dynamic benchmark (speed + HR + VO₂ kinetics):** First resolve access and licensing terms. Then consider **University of Málaga v1.0.1** (via AWS S3 or PhysioNet) to fit and validate continuous time-constant / state-space / ODE dynamics across `992` ramp and step transitions (subject-grouped split by `ID`). Treat incline as **unobserved** (do not hardcode `0%` as ground truth). Clarify the `CC BY-NC-SA 4.0` vs PhysioNet `1.5.0` license discrepancy before publishing derived weights or redistributing data.
2. **Incline-response sanity check (two-part, clearly labeled):**
   - Use **Brill & Kram (2020)** (`CC BY 4.0` / `CC0`) to validate **steady-state running + walking grade sensitivity** (`0°–15°`) for Minetti/ACSM-like terms.
   - Use **UVA CPET** *only* as an **out-of-distribution structural/pipeline smoke test** for time-varying `(speed, grade) → (HR, VO2)` dynamic code (including rest → step-up → recovery transitions). Do **not** fit healthy-runner parameters or report healthy-runner accuracy on UVA CPET, and resolve the missing repo license before committing any derived artifacts.
3. **Optional wearable + incline check:** Only pull **Ingraham et al. (2019)** if you specifically need continuous IMU/HR + metabolic data during flat running vs inclined walking (`4°`, `9°`); plan for `8.59 GB` HDF5 storage and note the unset Figshare license.
4. **Close the real gap locally:** For true healthy **running** with continuous `speed + incline + HR`, RunLab's own T6 recorder traces (paired with lab testing if ever performed) remain the cleanest way to verify incline-transition dynamics without clinical confounders. Watch **Alfaro et al.** (`2027-04-07`) and consider requesting **MPMRD** (`zenodo.23098209`) or **OLOS Wang & Hunt** if dynamic PRBS/control benchmarks become a priority.
