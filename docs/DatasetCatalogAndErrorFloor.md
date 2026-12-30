# External Dataset Catalog & VO₂ Max Error Floor

Research notes recorded on 2026-12-30 (no model code or shipped estimates changed). All dataset metadata, DOIs, licenses, and file headers were inspected without downloading large experimental archives or committing raw data.

## 1. Key Takeaway: Where the Error Actually Comes From

RunLab's current shipped baseline (**M1: ACSM + OLS + Tanaka**, `5.334` MAE on Dublin) is unchanged by this study. The diagnostic ablation below tested what happens on the exact same 141 primary adult Dublin tests (`100` proxy subjects, keeping the original submaximal stage selection and 85% Tanaka ceiling) if we magically replace RunLab's formulas with **true laboratory measurements**:

| Model / Ablation | N | MAE | RMSE | MAPE | Bias |
|---|---:|---:|---:|---:|---:|
| M1 — ACSM + Tanaka *(shipped baseline)* | 141 | 5.334 | 6.995 | 8.202% | +1.466 |
| S3 — Léger–Mercier + Nes *(flat cross-check)* | 141 | 5.222 | 6.923 | 7.895% | −1.179 |
| ACSM + observed lab HRmax | 141 | 4.790 | 6.335 | 7.282% | +1.272 |
| Léger–Mercier + observed lab HRmax | 141 | 5.134 | 6.858 | 7.621% | −3.255 |
| Measured stage VO₂ + Tanaka | 139 | 5.437 | 6.613 | 8.224% | −4.529 |
| Measured stage VO₂ + Fox | 139 | 4.779 | 5.877 | 7.270% | −3.232 |
| Measured stage VO₂ + Nes | 139 | 4.619 | 5.690 | 7.028% | −2.630 |
| **Double oracle** *(measured stage VO₂ + observed HRmax)* | **139** | **5.443** | **6.530** | **8.255%** | **−4.708** |
| **Double oracle + held-out-subject mean offset** | **139** | **3.528** | **4.566** | **5.335%** | **+0.005** |

*Units: mL/kg/min except MAPE. Bias = estimate − measured VO₂max. Two tests lacked one of three selected stage VO₂ readings and were excluded to keep the 3-stage requirement (retaining their two available stages yields double-oracle MAE `5.452`).*

### What this proves

1. **Systematic straight-line underestimation:** Even with true lab stage VO₂ *and* true observed HRmax, linear extrapolation underestimates **121 of 139** tests (`−4.708` bias). Adding only a constant offset learned from *other* proxy subjects cuts MAE by **35.2%** (`5.443 → 3.528`).
2. **HRmax is only part of the gap:** Plugging in true observed HRmax improves M1 by `0.544` MAE (`10.2%`) and S3 by only `0.088` MAE (`1.7%`).
3. **Compensating errors hide model misspecification:** Replacing ACSM with true stage VO₂ actually *worsens* error slightly with Tanaka (`5.307 → 5.437` on the matched `n = 139` set) because ACSM's `+3.96` upward bias was partially masking the straight line's downward bias.
4. **Dublin cannot establish short-term lab repeatability:** Among primary adults (`23` repeat proxy subjects, `69` chronological pairs), the median gap between tests is **441 days** (range `56–1,826`, **zero** pairs within 30 days). The observed mean absolute difference (`3.645` mL/kg/min; `3.267` for the 6 pairs within 56–85 days) reflects real training/detraining changes as well as lab noise.

---

## 2. Realistic Error Floor & Published Benchmarks

| Source / Study | N | MAE | RMSE | MAPE | Bias | Notes |
|---|---:|---:|---:|---:|---:|---|
| [Firstbeat white paper (2017)](https://www.firstbeat.com/wp-content/uploads/2017/06/white_paper_VO2max_30.6.2017.pdf) | 79 runners, 2,690 runs | — | — | ≈5% | — | Vendor white paper |
| [Parak et al. (2017)](https://mhealth.jmir.org/2017/7/e97/), predicted HRmax | 24 | 2.76 | ≈3.25 | 5.9% | −1.49 | Small cohort, manufacturer involvement |
| [Parak et al. (2017)](https://mhealth.jmir.org/2017/7/e97/), measured HRmax | 24 | 2.39 | ≈2.90 | 5.2% | −1.07 | Small cohort, manufacturer involvement |
| [Apple Watch white paper (2021)](https://www.apple.com/au/healthcare/docs/site/Using_Apple_Watch_to_Estimate_Cardio_Fitness_with_VO2_max.pdf) | 221 | — | ≈4.89 | — | +1.40 | Projected submax reference, **not** direct max CPET |
| [Apple Watch Series 7 (Caserman 2024)](https://biomedeng.jmir.org/2024/1/e59459/) | 19 | — | ≈8.85 | 15.79% | −4.51 | Cycle ergometer CPET |
| [Apple Watch S9/Ultra (Lambe 2025)](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0323741) | 28 | 6.92 | ≈8.61 | 13.31% | −6.07 | Modified Åstrand treadmill CPET |
| [Garmin Forerunner 245 (2025)](https://link.springer.com/article/10.1007/s00421-025-05923-x) | 35 | — | ≈5.70 | 7.2% | −4.05 | 2.8% moderate (`n = 17`), 9.4% highly trained (`n = 18`) |
| [Molina-Garcia et al. (2022) review](https://link.springer.com/article/10.1007/s40279-021-01639-y) | Pooled | — | — | 8–10.2% | −0.09 | Exercise wearables; 95% LoA `[−9.92, +9.74]` |
| [Wearable ML cross-cohort (2022)](https://www.nature.com/articles/s41746-022-00719-1) | 181 | — | 9.00 | — | — | Drops to `5.19` after matching fitness distribution |
| Lab CPET repeatability floor | — | ≈2.06* | ≈2.58 | ~4.9% CV | — | *Expected MAE of a perfect predictor vs. 1 noisy test (SD `2.58`, [PMC5221270](https://pmc.ncbi.nlm.nih.gov/articles/PMC5221270/), [PubMed 29189667](https://pubmed.ncbi.nlm.nih.gov/29189667/)) |

**Defensible aspirational target:** **`3–4 mL/kg/min` MAE (`5–7%` MAPE)** on genuinely unseen runners across mixed fitness levels.

---

## 3. Open External Datasets (Verified Metadata)

### Priority Tier — Ready to Evaluate

| Dataset | DOI / URL | License & Access | Sample & Ages | Signals & Fit for RunLab | Caveats |
|---|---|---|---|---|---|
| **University of Málaga Treadmill Tests (PhysioNet v1.0.1)** | [`10.13026/7ezk-j442`](https://doi.org/10.13026/7ezk-j442) | Public download (**license discrepancy — see below**) | 857 people, 992 tests (737 adults / 847 adult tests, ages **10–63 yr**, 15% female) | Breath-by-breath `time, Speed, HR (12-lead ECG), VO2, VCO2, RR, VE` + demographics. Best external VO₂max + youth bridge. | **No incline column** — do not assume 0%. 30 tests lack gas data. Still skews athletic & male. |
| **McMurray et al. (2015) Youth Energy Expenditure (`S1 Data`)** | [`10.1371/journal.pone.0130869`](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0130869) | **CC0** (open; download manually if scripted `HEAD` hits 403) | 947 youth, ages **5–18 yr** | Direct lab-measured submaximal VO₂ at treadmill walking/running speeds + anthropometrics. Ideal for testing youth running-economy scaling vs. adult ACSM. | **No HR** and **no VO₂max** — cannot train/validate full VO₂max. |
| **Brill & Kram (2020) Steep Incline Running** | [`10.5281/zenodo.4397482`](https://doi.org/10.5281/zenodo.4397482) / [Dryad](https://doi.org/10.5061/dryad.00000002r) | **CC BY 4.0** (Zenodo) / **CC0** (Dryad) | 10 male mountain runners, 120 running + 120 walking trials | Steady-state `~30 KB` Excel: `0°, 5°, 10°, 15°` (`0%, 8.75%, 17.63%, 26.79%` grade), speed, HR, VO₂, Pmet, RER. Best open ACSM-grade & Minetti sanity check. | Positive grades only, slow transition speeds, no maximal endpoint, small male-only sample. |
| **Lambe et al. (2025/2026) Apple Watch Validation** | [GitHub](https://github.com/rorylambe/applewatch-validation) · S9: `10.1371/journal.pone.0323741` · S10: `10.1016/j.mcpdig.2026.100357` | **CC BY 4.0** (data) / MIT (code) | S9: 28 analyzed; S10: 35 analyzed | Summary CSVs comparing Apple Watch VO₂max vs. COSMED Quark treadmill CPET (`cosmed_vo2max, applewatch_vo2max`, S10 adds `sex, cosmed_crf_percentile_friend`). | Summary-level only (no HR/speed time-series). |

> **PhysioNet Málaga v1.0.1 license discrepancy:** Unlike v1.0.0, v1.0.1 downloads anonymously. However, its bundled `LICENSE.txt` says **CC BY-NC-SA 4.0**, while the current PhysioNet catalog page lists **PhysioNet Contributor Review Health Data License 1.5.0** (research-only, human-subjects/HIPAA training, no raw redistribution, open-source arising code). Clarify before redistributing raw data or releasing trained weights.

### Optical Wrist-HR Artifact Benchmarks (No VO₂)

| Dataset | DOI / URL | License | Scope |
|---|---|---|---|
| **GalaxyPPG (Park et al., 2025)** | [`10.5281/zenodo.14635823`](https://doi.org/10.5281/zenodo.14635823) | CC BY 4.0 | `N = 24`, Galaxy Watch 5 + Empatica E4 + Polar H10 ECG across rest, stress, cycling, and **treadmill walk/jog/run** (`481.6 MB`). |
| **Neudorfer et al. (2024)** | [`10.5281/zenodo.13767292`](https://doi.org/10.5281/zenodo.13767292) | CC BY 4.0 | 24-h 1 Hz paired HR: Garmin Venu 2S, Polar Vantage M2, Verity Sense, Scosche Rhythm24 vs. ECG (SPSS `.sav`). |
| **IEEEPPG / TROIKA (2015)** | [`10.5281/zenodo.3902710`](https://doi.org/10.5281/zenodo.3902710) | CC BY 4.0 | `N = 12` treadmill running up to 15 km/h; classic wrist PPG + ACC + chest ECG cadence-lock benchmark. |
| **PhysioNet Wrist PPG (2017)** | [`10.13026/C2PQ1X`](https://doi.org/10.13026/C2PQ1X) | ODC-By 1.0 | 5 treadmill runs (`s3,s4,s5,s6,s8_run`) + walk/bike, Shimmer 3 wrist PPG/ACC vs. annotated chest ECG. |
| **WildPPG (NeurIPS 2024)** | [Hugging Face](https://huggingface.co/datasets/eth-siplab/WildPPG/tree/main) | Custom (check card) | `N = 16`, 216 h unscripted daily life (no treadmill), multi-site PPG + ACC + ECG. |

### Secondary / Partial Open Datasets

- **Modified Bruce (Eskişehir, 2026)** — [`10.5281/zenodo.24190482`](https://doi.org/10.5281/zenodo.24190482), CC BY 4.0, `N = 25` (18–25 yr); summary endpoints only (`DATA_SET.xls`, substrate crossover is **not** blood lactate threshold).
- **COSMED K5 Variable-Speed Locomotion (2022)** — [`10.5281/zenodo.6403278`](https://doi.org/10.5281/zenodo.6403278), CC BY 4.0, `N = 28` males; breath-by-breath walk-run transitions, no VO₂max.
- **Koelewijn et al. (2018)** — [`10.5281/zenodo.3726551`](https://doi.org/10.5281/zenodo.3726551), CC BY 4.0, `N = 12`; `-8%, 0%, +8%` slopes, **walking only**.
- **PLOS ONE FFR Modified Bruce (2024)** — [`10.1371/journal.pone.0309403`](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0309403), CC BY 4.0, `N = 28` across children/young/older adults; small respirator-comparison set.
- **PLOS ONE Clinical Norway (2026)** — [`10.1371/journal.pone.0348707`](https://doi.org/10.1371/journal.pone.0348707), CC BY 4.0, `N = 179` (20–59 yr); substance-use-disorder clinical cohort, summary `.sav`.
- **Volunteer Firefighters (2026)** — [`10.5281/zenodo.19240351`](https://doi.org/10.5281/zenodo.19240351), CC BY 4.0, `N = 31`; modality unconfirmed in metadata.
- **Ingraham et al. (2019)** — [`10.6084/m9.figshare.7473191.v4`](https://doi.org/10.6084/m9.figshare.7473191.v4), `N = 10`, submax flat/incline + wearables (huge `.mat` files; license unset in API).

---

## 4. Gated Cohorts & Non-Gold-Standard Traps

### Application-Gated Gold-Standard Cohorts (Not Openly Downloadable)
- **Young-HUNT** (`N = 570`, ages 13–18, direct treadmill VO₂peak) and **HUNT3** (`N = 4,631`, ages 20–90) — require NTNU HUNT DAC + REK ethics + DTA.
- **FRIEND Registry** (`N = 7,783` core treadmill cohort, ages 20–79) — steering committee proposal only; percentile tables are public.
- **MPMRD** ([`10.5281/zenodo.23098209`](https://doi.org/10.5281/zenodo.23098209), `N = 30`, COSMED K5 + Polar Verity Sense + Huawei GT Runner + Stryd Duo) — restricted access (request from authors).
- **BigIdeasLab_STEP** ([`10.13026/cqfy-d860`](https://doi.org/10.13026/cqfy-d860), `N = 53`, Apple Watch 4 vs. ECG, walking only) — PhysioNet credentialed DUA 1.5.0.
- **Alfaro et al.** ([`10.5281/zenodo.23208045`](https://doi.org/10.5281/zenodo.23208045), `N = 6` ramp + Polar H10) — embargoed until `2027-04-07` (CC BY 4.0 afterward).
- **BLSA**, **MoTrPAC** (dbGaP), **HF-ACTION** (BioLINCC, clinical HF), **ACLS/CCLS** (Cooper Institute) — all formal approvals.

### DO NOT Use as VO₂max Ground Truth
- **NHANES 1999–2004 `CVX`** (ages 12–49) & **NNYFS 2012 `Y_CVX`** (ages 12–15) — public domain US datasets, **but VO₂max is estimated via linear HR extrapolation to `220 − age`**, not measured by a metabolic mask. Training on them only teaches a model to mimic their formula. *(Valid solely for sanity-checking submaximal teen/adult HR responses to speed & grade.)*
- **Child Mind Institute HBN / Kaggle CMI-PIU** — field/estimated fitness only.
- **UK Biobank exercise test** — submaximal cycle ergometer, estimated VO₂max.
- **Zenodo `15485834`** (New Caledonia youth field MAS only), **Zenodo `15835167`** (teen 3-min step test HR only).

### Dead Ends Checked (Do Not Re-Search)
- PhysioNet ACTES (cycle only); Zenodo `6325735` (earlier Dublin release); GitHub `mrosol/VO2peak-prediction` (Málaga analysis code only); `LaserHu/PPG-Sport` (404); Mendeley `vmwrtj29kr.1` (`N = 6` submax); Figshare `9599321`, `10026191`, `9599165`, `26804362` (figures/summaries/no license); `PLOS ONE 0213674` (z-score calculator only); `Lemire 2021` & `Minetti 2002` (no raw data deposited); biomechanics-only incline sets (`zenodo.17076278`, `dryad.ns1rn8pqc`, `zenodo.5224624`, `zenodo.2394032`, `zenodo.51900`).
