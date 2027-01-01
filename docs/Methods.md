# Measurement, Modeling, and Validation Methods

RunLab separates every figure by provenance: **Measured** (Apple Watch / HealthKit or live FTMS treadmill telemetry), **Manual Input** (user-entered console totals), **Derived** (deterministic calculations from measured inputs), and **Experimental Estimate** (statistical/physiological models with explicit uncertainty and withheld-output gates). No experimental estimates or synthetic demo records are ever written to Apple HealthKit.

## Which results appear

RunLab keeps imported time, distance, pace, splits, heart rate and cadence independently when available. A disagreement between wrist and belt speed can change across the same run. A single multiplier fitted to one runner would transfer that runner’s errors to everyone. The app leaves the original Health data intact.

- **Flat pace** uses measured grade coverage or manual console distance and average incline. For a Health-only import, require a matching [GymKit duration](https://developer.apple.com/documentation/healthkit/hkmetadatakeyfitnessmachineduration), positive distance and usable positive ascent. This gives an average grade approximation. It cannot locate hills in time.
- **Indoor VO₂ max** uses one result per run. A qualifying progressive test with a synchronized belt trace takes priority (ACSM running equation). Otherwise the dynamic model (`vo2_dynamic_kinetics_v4`, or `vo2_steady_hrr_v3` for totals-only replay) needs a speed history, grade information, heart rate and a usable maximum heart rate. Manual totals alone cannot qualify. A Health-only import requires matching machine duration, recorded ascent, speed or distance intervals no longer than 30 seconds and integrated distance within 5% of the workout total.
- **Dynamic running oxygen cost (2027-01-01).** Dynamic running demand switched from ACSM to the Léger–Mercier flat equation ($\dot{V}\text{O}_{2,\text{flat}} = 2.209 + 3.1633 \cdot v_{\text{km/h}}$) with the smooth `terrain` uphill transition from `research/running_cost.py`: below 3% grade it adds the ACSM climb term ($0.9\,v_{\text{m/min}}\,g$, $g$ capped at $0.25$); between 3% and $\tan(5^\circ) \approx 8.75\%$ it blends via the cubic smoothstep $w(t) = t^2(3 - 2t)$ into net Léger–Mercier demand scaled by RunLab's Minetti ratio ($3.5 + (\dot{V}\text{O}_{2,\text{flat}} - 3.5)\,r(i)$); above $\tan(5^\circ)$ it uses that ratio form directly. Negative grades use the same ratio form continuously through 0% (no jump between downhill and level running; `walkingCost`, `ACSMMetabolicModel`, and stage-based progressive tests remain ACSM).
- **GymKit incline sensitivity.** Missing ascent withholds VO₂ max. Explicit zero serves as a proxy for level running. With positive ascent, estimate a uniform grade from ascent and distance and repeat the same dynamic calculation at zero grade. Both results must qualify, the average grade must be at most 1.5%, and the difference must be at most 5% of the level estimate. Display the grade-adjusted result. The grade cap guards against larger climbs even when changes in which seconds qualify happen to cancel out.
  - **5% cutoff sensitivity simulation (2027-01-01, synthetic only):** Because Léger–Mercier has a lower flat cost than ACSM, the same uphill climb represents a larger *fractional* change in demand. Across steady uniform running ($v \in [2.0, 5.0]\;\text{m/s}$, $\text{HRR} \in [0.40, 0.90]$), the 5% cutoff shifts from roughly **1.19–1.20%** grade (ACSM) to **1.07–1.10%** grade (Léger–Mercier + terrain): at 1.0% uniform grade sensitivity is **4.38%–4.73%** (all pass), at 1.1% it is **4.82%–5.20%**, and at 1.5% it is **6.58%–7.09%** (none pass). Across 1,073 randomized submaximal aerobic dynamic simulations (600–2400 s, ages 18–60, flat HRR 0.45–0.80, average positive grade 0.1–2.0% spanning uniform climbs, single hills, steep late climbs, symmetric/asymmetric rolling hills with unrecorded descents, and walk/run intervals), keeping **`grade <= 1.5%` and `sensitivity <= 5%`** passes **545/1,073 (50.8%)** with **0/545** errors exceeding 5% relative to the oracle time-resolved grade estimate (MAE **0.52**, P95 **1.98 mL/kg/min / 3.3%**, max **3.41 mL/kg/min**). Relaxing to 7% passes 751/1,073 (70.0%) but introduces **34/751 (4.5%)** masked errors above 5% (P95 **2.85 mL/kg/min / 4.9%**, max **5.23 mL/kg/min**). A grade-only 1.0% rule misses walk/run cases whose steeper walking incline term ($1.8\,v\,g$) pushes sensitivity above 5% below 1.0% grade. **Decision:** retain **`grade <= 1.5%` and `<= 5%`** independent of any personal workouts to keep unknown incline-assumption error fixed inside the model error budget without loosening gates after switching equations. The comparison measures sensitivity to the assumed incline; it cannot bound actual physiological error, recover hill timing or account for descents.
- **Coverage** for the dynamic result requires at least 90% active speed coverage with no more than 30 consecutive seconds of missing active speed, 60% heart rate coverage and 180 usable aerobic seconds after warmup. Machine duration must match active time within the larger of 10 seconds and 5%. These are conservative engineering choices. Agreement between two fields from one source cannot establish external accuracy.
- **Overview** uses the latest eligible reading, including outdoor Health readings. Run comparisons show shared metrics. The research replay can still evaluate Watch-only and totals-only candidates through `estimateSingleRun`. The app uses `WorkoutAnalyzer.analyze` and omits unsupported results, including from shares and trends.

## 1. Core Measurements and Device Agreement

### Watch vs. Treadmill Disagreement

To characterize indoor treadmill agreement across easy and faster steady runs, compare matched moving intervals only (or whole runs with identical start/stop boundaries when only totals exist). Record calibration status, machine, pace, grade, pauses, fan, arm movement, and rail use. Define signed disagreement as:

$$\text{Disagreement (\%)} = 100 \times \frac{d_{\text{watch}} - d_{\text{treadmill}}}{d_{\text{treadmill}}}$$

for positive treadmill distance ($d_{\text{treadmill}} > 0$). For example, a 4.8 km Watch record against a 5.0 km console total gives −4.0%. Because belt speed under load can differ from console settings and Watch distance relies on arm-swing modeling, **neither device is a calibrated laboratory reference**. Treat repeated runs on different days as the unit of repeatability analysis; do not treat thousands of telemetry samples from one run as independent trials.

### Derived Metrics

- **Cadence** = steps / active minutes (one footfall = one step; one full gait cycle = two steps).
- **Mean step length** = matched treadmill metres / steps. Requires positive denominators, a single defensible step source, and aligned interval boundaries; suppress when coalesced counts straddle boundaries.
- **Heart-rate drift proxy** = $100 \times (\overline{\text{HR}}_{\text{late}} / \overline{\text{HR}}_{\text{early}} - 1)$ across equal halves of an uninterrupted, constant-speed/grade segment after warm-up, taking median HR within 30-second bins and averaging valid bin medians per half (provisional gates: ≥ 20 min steady segment, ≥ 90% populated bins per half, no consecutive empty bins). Heat, hydration, and fatigue all influence drift; HR alone cannot establish stroke-volume decline ([PMID 32102057](https://pubmed.ncbi.nlm.nih.gov/32102057/)).
- **Efficiency proxy** = matched metres per minute / mean beats per minute (m/beat). Track within one runner at comparable grade and effort. This is neither stroke volume nor metabolic running economy.

## 2. Flat-Equivalent Treadmill Time (Minetti Cost Model)

To compare hilly treadmill runs against flat running without introducing VO₂max estimation error, RunLab computes flat-equivalent duration from the polynomial energy cost of running on gradients from [Minetti et al. (2002)](https://pubmed.ncbi.nlm.nih.gov/12183501/):

$$C_r(i) = 155.4\,i^5 - 30.4\,i^4 - 43.3\,i^3 + 46.3\,i^2 + 19.5\,i + 3.6 \quad [\text{J}\cdot\text{kg}^{-1}\cdot\text{m}^{-1}]$$

where $i$ is fractional grade ($\text{incline\%} / 100$), clamped to RunLab's practical indoor treadmill domain $[-0.15, +0.30]$ (within Minetti's wider empirically measured slope range $[-0.45, +0.45]$). Flat-level cost is $C_r(0) = 3.6\;\text{J}\cdot\text{kg}^{-1}\cdot\text{m}^{-1}$, giving a dimensionless cost ratio $r(i) = \max(0.70, C_r(i) / 3.6)$. For each valid contiguous moving segment with duration $\Delta t$ (s) and known grade $i$, the estimated flat-equivalent time for the same distance is $\Delta t_{\text{flat}} = \Delta t / r(i)$, summed across the run:

$$t_{\text{flat}} = \sum \frac{\Delta t}{r(i)}, \qquad v_{\text{flat}} = \frac{d_{\text{actual}}}{t_{\text{flat}}}$$

**Gating and limits:** Incline must be explicitly measured for at least 80% of moving time (or entered as a manual console average); RunLab **never silently substitutes 0% grade** when incline is missing. Minetti's equation was derived from steady slopes across trained runners and does not model treadmill belt compliance, handrail support, or rapid transient grade changes. Equivalent elevation gain sums positive vertical climb $\sum \max(0, \Delta d \cdot \sin(\arctan(i)))$ and is labeled Derived.

**Recording and coverage decision (2026-12-31)**

- A live recording starts at its first distance counter. A change from 500 to 700 m counts as 200 m. We subtract movement during explicit RunLab pauses, prorating any counter interval that straddles a pause boundary. That approximation assumes constant speed within each interval. The BLE diagnostic trace retains the original packets.
- A lost signal can occur while the runner keeps moving. The workout clock uses Watch active time when available, subtracting only additional explicit RunLab pauses. Otherwise it uses the treadmill recording window less explicit pauses. Older treadmill-only recordings cannot distinguish pauses from outages, so their interruptions count as unobserved time.
- For flat pace, unobserved active time counts against the 80% coverage requirement. Recorded stationary time does not. When a partial trace qualifies, the adjusted pace covers only the measured moving segments. A whole-workout elevation estimate requires matching machine duration and no usable moving grade. Before expanding that fallback, compare Watch climb with the sum of vertical distances from the Bluetooth segments over the same run. A time-weighted mean can mislead if belt speed changes with grade.
- For single-run VO₂ estimates, crossing six minutes used to discard another minute of observations at once. The dynamic model now skips 60 seconds through minute five, increases the skip one second per additional second through minute six, then holds at 120 seconds. It still needs four active minutes and 180 usable seconds after warm-up. In the offline totals-only experiment, a run needs five minutes and the heart-rate exclusion grows from zero to 60 seconds over the same interval. These are eligibility rules for experimental estimates.


## 3. Decoupled Indoor Race-Time Prediction (Riegel)

Apple Fitness excludes indoor treadmill runs from Cardio Fitness, and Strava excludes indoor treadmill runs from Performance Predictions. RunLab estimates indoor race times (1 Mile, 5K, 10K, Half Marathon) using the empirical [Riegel (1981)](https://en.wikipedia.org/wiki/Peter_Riegel) power law:

$$T_2 = T_1 \left(\frac{D_2}{D_1}\right)^{k}, \qquad k = 1.06\;\text{(1 Mi, 5K, 10K)}, \quad k = 1.08\;\text{(Half Marathon)}$$

using conservative submaximal effort scaling (requiring sustained effort ≥ 12 min, ≥ 2 km, and ≥ 65% of assumed $\text{HR}_{\max}$, with speed adjustment capped at 10%) and widening optimistic/conservative uncertainty bands as extrapolation distance grows. The steeper half-marathon exponent reflects recreational-runner endurance decay reported by [Vickers & Vertosick (2016)](https://pubmed.ncbi.nlm.nih.gov/27570626/).

**Status (removed):** RunLab previously prototyped Riegel (1981) race predictions anchored on indoor-only efforts with a capped 10% submaximal effort-reserve heuristic and removed the feature after audit because extrapolating race times from casual indoor jogs while ignoring outdoor runs was not consistent or standard enough to ship.

## 4. Submaximal VO₂max Validation (Trinity College Dublin Dataset)

### Dataset & Schema Inspection

RunLab's VO₂max and lactate threshold models are benchmarked reproducibly using [`research/evaluate_dublin.py`](../research/evaluate_dublin.py) against the **Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset** ([`doi:10.5281/zenodo.10841412`](https://doi.org/10.5281/zenodo.10841412), CC BY 4.0; Donne, Fleming, Campbell, Ward, Crampton, & Mahony, 2024; `data_v2.zip`, MD5 `f64cb1bf4d66129daed6c1954ea6ca9f`). Aggregate metrics are stored in [`research/dublin_benchmark_summary.json`](../research/dublin_benchmark_summary.json); raw archives stay strictly inside gitignored `research/cache/`.

- **Total archive:** 835 graded incremental tests (`Cycling`: 285, `Running`: 284, `Rowing`: 212, `Kayak`: 54).
- **Running protocol (Section 2.2 of dataset metadata):** Continuous graded incremental test to volitional exhaustion on a motorized Powerjog treadmill at **0% gradient**, 3-minute stages starting submaximally and increasing ≥ 1 km/h (most common step: +1.0 km/h, 1,722 transitions; +2.0 km/h, 232; +1.5 km/h, 58). Heart rate recorded continuously via Cosmed radio-telemetry. `VO2peak` reported as highest 10-consecutive-breath mean in the final minute.
- **Workbook structure across all 284 running tests (`Sheet1`, `Sheet2`, `Sheet3`):**
  - `Sheet1`: 16 standardized anthropometric/hematological metadata labels (`Name:`, `Gender:`, `Event:`, `Test:`, `Test Date:`, `DOB:`, `Height`, `Weight`, `BMI`, `Sum of skinfolds`, `Fat`, `LBM`, `Hb`, `Hct`, `RBC`, `WBC`). Normalized genders: 188 M, 96 F.
  - `Sheet2`: 5 columns — `A` (`Actual Power` in 266 files / `Velocity` in 18 files — treadmill speed in **km/h**, 8.0–24.0 km/h active; row 1 is a 0 km/h resting stage), `B` (`HR`, 44–211 bpm), `C` (`VO2`, 2.5–85.8 mL/kg/min), `D` (`Bla`, capillary fingertip blood lactate in **mmol/L**, 0.4–20.0 mmol/L, median 1.3 mmol/L, sampled at minute 2 of each stage), `E` (`SR/Cadence`, 0 populated cells in running tests). Stage row counts range from 6 to 11 (mode: 9 rows = 1 rest + 8 active stages). Zero tests had non-monotonic active speeds.
  - `Sheet3`: Derived lab summary indices including `VO2max`, `Hrmax`, and segmental-regression lactate threshold (`Load`/`Velocity @ Tlac`, `HR @ Tlac`, `%HRmax @ Tlac` median 93.2%, `Bla @ Tlac` median 2.4 mmol/L).
- **Repeated subjects:** `Data_Summary.xlsx` leaves `name` blank; using de-identified `(DOB, stripped gender)` identifies **179** unique keys across 284 running tests (**46** repeated keys, up to 8 tests per key; `(DOB, gender, height)` yields 183 unique keys).

### ACSM Energy Equation & Model Definitions

For steady running above 8.04 km/h (≈ 134 m/min), the [ACSM running equation](https://pmc.ncbi.nlm.nih.gov/articles/PMC10747607/) estimates gross oxygen demand (mL/kg/min) with $v$ in m/min and $g$ as fractional grade:

$$\dot{V}\text{O}_2 = 3.5 + 0.2v + 0.9vg$$

At 0% incline (Dublin running protocol), $\dot{V}\text{O}_2 = 3.5 + \text{speed}_{\text{km/h}} \times 10/3$.

All three evaluated models use speed, HR, and age only (no gas exchange, no observed peak HR):

- **Model A (Primary — Multi-Stage ACSM + Tanaka HRmax):** Ordinary least-squares (OLS) regression of estimated stage $\dot{V}\text{O}_2$ on steady-stage HR, extrapolated to $\text{HR}_{\max} = 208 - 0.7 \times \text{age}$ ([Tanaka et al., 2001](https://pubmed.ncbi.nlm.nih.gov/11153730/)). Adapted from [PMID 22262016](https://pubmed.ncbi.nlm.nih.gov/22262016/).
- **Model B (Comparison — Multi-Stage ACSM + Fox HRmax):** Identical OLS extrapolation to $\text{HR}_{\max} = 220 - \text{age}$.
- **Model C (Comparison — Single-Stage ACSM + Swain et al., 1994):** Evaluates the highest eligible submaximal stage ($\le 0.85 \times \text{HR}_{\max,\text{Tanaka}}$) via $\%\dot{V}\text{O}_{2\max} = (\%\text{HR}_{\max} - 37.182) / 0.6463$, then $\dot{V}\text{O}_{2\max} = \text{stage\_VO}_2 / (\%\dot{V}\text{O}_{2\max} / 100)$.

### Primary Adult Cohort & Exclusions (Model A)

Eligibility gates: `speed > 8.04 km/h`, `HR ≥ 110 bpm`, `HR ≤ 0.85 × HRmax`, strictly increasing speeds, ≥ 3 eligible stages, HR span ≥ 20 bpm, positive OLS slope, adult age ≥ 18, and retrospective reference QC (`max stage VO2 ≤ 1.1 × ref` and `|Sheet3 VO2max − ref| ≤ 0.1`).

- Total running tests: **284**
- Excluded before eligibility gates: 7 invalid ref / < 3 valid stages, 1 missing/out-of-range age, 17 minors (`age < 18`), 1 corrupt reference (summary `6.50` vs. max stage `66.50` mL/kg/min) → **258 QC-valid adult tests**
- Excluded by submaximal eligibility gates: 85 `< 3` eligible stages below 85% HRmax, 32 HR span `< 20` bpm, 0 non-monotonic, 0 non-positive slope
- **Primary eligible cohort: `n = 141` adult tests** (mean age **29.2 yr**, range **18.5–44.0 yr**; mean reference $\dot{V}\text{O}_{2\text{peak}}$ **65.68 mL/kg/min**)

### Model Comparison (Identical `n = 141` Eligible Adult Cohort)

| Model | $n$ | Bias (mL/kg/min) | MAE | MAPE (%) | Median AE | RMSE | 95% Bland-Altman LoA | Within ±5 | Overest. | Pearson $r$ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **A: Multi-stage ACSM + Tanaka** (Primary) | 141 | **+1.47** | **5.33** | **8.20%** | **4.01** | **7.00** | **[−11.99, +14.92]** | **78/141 (55.3%)** | **63.1%** | 0.620 |
| B: Multi-stage ACSM + Fox (common cohort) | 141 | +2.87 | 5.89 | 9.12% | 4.88 | 7.46 | [−10.67, +16.42] | 71/141 (50.4%) | 70.9% | 0.627 |
| B: Multi-stage ACSM + Fox (own cohort) | 170 | +2.71 | 5.98 | 9.35% | 4.95 | 7.70 | [−11.47, +16.88] | 85/170 (50.0%) | 68.2% | 0.625 |
| C: Single-stage ACSM + Swain (Tanaka) | 141 | +10.06 | 10.76 | 16.97% | 10.43 | 12.33 | [−3.96, +24.07] | 26/141 (18.4%) | 90.8% | 0.613 |

**Why Tanaka beats Fox here (compensating error):** Across 266 adult running tests with measured $\text{HR}_{\max}$ (ages 18.3–45.7 yr, mean 29.9 yr), Fox actually has smaller $\text{HR}_{\max}$ bias (`+0.62 bpm`, MAE `6.29`, SD `7.62`) than Tanaka (`−2.40 bpm`, MAE `6.03`, SD `7.01`). However, because the ACSM running equation overestimates gross oxygen cost in well-trained runners with superior running economy, Tanaka's slightly lower predicted $\text{HR}_{\max}$ partially cancels that economy offset. Model C (single-stage Swain) compounds single-stage economy error directly into the denominator and massively overestimates (+10.06 mL/kg/min, 90.8% overestimated).

### Subject-Grouped Validation (Model A)

Grouping repeated tests by de-identified `(DOB, gender)` (and identically by `(DOB, gender, height)`) yields **100 unique proxy subjects** (23 with repeated tests, max 6 tests per subject in the eligible set):

- Subject-level bias: **+1.26 mL/kg/min**, MAE: **5.10 mL/kg/min**, MAPE: **7.93%**, RMSE: **6.66**, SD: **6.57**, 95% LoA: **[−11.62, +14.15]**, within ±5: **59/100 (59.0%)**, $r = 0.611$.
- Mean within-subject error SD across the 23 repeated subjects: **3.23 mL/kg/min**. Test-level and subject-level results agree closely.

### Sensitivity Ablations (Model A, One-Factor-at-a-Time)

| Parameter | Setting | $n$ | Bias | MAE | MAPE (%) | RMSE | 95% LoA | Within ±5 | $r$ |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| HR span (bpm) | 10 | 173 | +1.52 | 5.51 | 8.54% | 7.24 | [−12.38, +15.43] | 55.5% | 0.620 |
| HR span (bpm) | **20** | **141** | **+1.47** | **5.33** | **8.20%** | **7.00** | **[−11.99, +14.92]** | **55.3%** | **0.620** |
| HR span (bpm) | 25 | 114 | +1.81 | 5.33 | 8.25% | 7.01 | [−11.52, +15.15] | 56.1% | 0.608 |
| Min stages | **3** | **141** | **+1.47** | **5.33** | **8.20%** | **7.00** | **[−11.99, +14.92]** | **55.3%** | **0.620** |
| Min stages | 4 | 87 | +2.89 | 5.34 | 8.39% | 6.98 | [−9.64, +15.42] | 55.2% | 0.619 |
| HR ceiling | 0.80 | 65 | +3.86 | 6.32 | 9.78% | 7.90 | [−9.76, +17.47] | 44.6% | 0.642 |
| HR ceiling | **0.85** | **141** | **+1.47** | **5.33** | **8.20%** | **7.00** | **[−11.99, +14.92]** | **55.3%** | **0.620** |
| HR ceiling | 0.90 | 213 | +0.18 | 5.58 | 8.68% | 7.01 | [−13.59, +13.95] | 51.6% | 0.649 |

### Age-Band and Fitness-Tertile Stratification (Model A)

| Stratum | $n$ | Mean Ref | Bias | MAE | MAPE (%) | 95% LoA | Within ±5 | Overest. | $r$ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Age 18–29 | 85 | 66.65 | +1.66 | 5.62 | 8.35% | [−12.45, +15.76] | 52.9% | 67.1% | 0.557 |
| Age 30–44 | 56 | 64.22 | +1.18 | 4.90 | 7.97% | [−11.33, +13.68] | 58.9% | 57.1% | 0.709 |
| Age 45+ | **0** | — | — | — | — | — | — | — | — |
| `< 18` *(excluded; exploratory)* | 10 (of 17) | 66.08 | −0.08 | **8.82** | **13.45%** | **[−21.59, +21.43]** | **30.0%** | 50.0% | **−0.651** |
| Fitness T1 (`< 61.5`) | 47 | 57.52 | **+3.68** | 5.07 | 8.99% | [−7.20, +14.55] | 55.3% | 76.6% | 0.244 |
| Fitness T2 (`61.5 to < 68.4`) | 47 | 64.81 | +2.06 | 4.41 | 6.85% | [−8.45, +12.58] | 68.1% | 66.0% | 0.271 |
| Fitness T3 (`≥ 68.4`) | 47 | 74.73 | **−1.34** | 6.52 | 8.77% | [−17.79, +15.10] | 42.6% | 46.8% | 0.056 |

The `< 18` subgroup (17 running tests total; 10 passing submaximal gates if the adult gate is removed) shows dramatically worse agreement (MAE `8.82 mL/kg/min`, 95% LoA `±21.5`, negative $r = -0.651$), directly justifying RunLab's mandatory **Teen Exploratory** flag whenever `age < 18`. Across fitness tertiles, Model A exhibits classic bias inversion: overestimating lower-fitness adults (`+3.68`) and slightly underestimating elite runners (`−1.34`).

## 5. Experimental Lactate Threshold Evaluation

Because Dublin `Sheet2` column `D` (`Bla`) contains stage-by-stage capillary blood lactate (mmol/L), two **zero-lactate HR-only estimators** (inputs: treadmill speed + HR only) were tested across all **281** running tests with ≥ 5 strictly increasing active stages (3 excluded; adult-only `n = 263` gave nearly identical results, see JSON):

- **Lab references:**
  - **OBLA 4.0 mmol/L** (`n = 275`): linearly interpolated first upward crossing of 4.0 mmol/L.
  - **Modified Dmax** (`n = 281`, [Bishop et al., 1998](https://pubmed.ncbi.nlm.nih.gov/9710868/)): 3rd-order polynomial fit of `Bla(speed)`, chord from the stage preceding the first ≥ 0.4 mmol/L rise to the final stage.
  - **Lab `Tlac`** (`n = 277` valid after QC): Trinity College Dublin's own `Sheet3` segmental regression breakpoint ([Raleigh et al., 2018](https://pubmed.ncbi.nlm.nih.gov/29541332/); 1 speed outlier `159.0 km/h` and 2 HR outliers outside 80–220 bpm excluded).
- **HR-only estimators:**
  - **HR-Speed Deflection Point (HRDP, interior knots):** continuous piecewise 2-segment OLS hinge regression $\text{HR}(s) = a + b_1 s + (b_2 - b_1)\max(0, s - c)$ over interior observed stage speeds, requiring $b_1 > 0$ and downward deflection $b_2 < b_1$. Detected in **256/281 (91.1%)** tests (25 showed no downward deflection).
  - **85% Tanaka HRmax speed proxy:** linearly interpolated speed at `0.85 × (208 − 0.7 × age)`. Detected in **279/281 (99.3%)** tests.

| Estimator vs. Reference | $n$ | Speed Bias (km/h) | Speed MAE (km/h) | Speed 95% LoA | Speed $r$ | HR Bias (bpm) | HR MAE (bpm) |
|---|---:|---:|---:|---:|---:|---:|---:|
| HRDP (knots) vs. OBLA 4.0 | 251 | −2.23 | 2.28 | [−5.25, +0.79] | 0.824 | −12.3 | 13.5 |
| HRDP (knots) vs. Modified Dmax | 256 | −1.56 | 1.76 | [−4.61, +1.49] | 0.820 | −8.7 | 10.7 |
| HRDP (knots) vs. Lab `Tlac` | 254 | −1.23 | 1.58 | [−4.31, +1.86] | 0.815 | −6.3 | 9.4 |
| 85% Tanaka vs. OBLA 4.0 | 273 | −3.47 | 3.47 | [−5.66, −1.29] | 0.877 | −23.4 | 24.1 |
| 85% Tanaka vs. Modified Dmax | 279 | −2.79 | 2.79 | [−4.94, −0.63] | 0.882 | −19.7 | 20.0 |
| 85% Tanaka vs. Lab `Tlac` | 275 | −2.48 | 2.49 | [−4.67, −0.29] | 0.879 | −17.4 | 17.4 |

A 101-point continuous grid search sensitivity check for HRDP produced virtually identical accuracy (e.g., vs. OBLA 4.0: bias `−2.21 km/h`, MAE `2.25 km/h`, `r = 0.812`).

**Scientific verdict — EXPERIMENTAL ONLY:** Although both HR-only estimators correlate strongly with lactate threshold speed across athletes of differing fitness ($r = 0.80\text{–}0.88$), that correlation reflects shared aerobic pace scaling rather than accurate individual threshold detection. HRDP systematically underestimates OBLA 4.0 by **~2.2 km/h (~12 bpm)**, modified Dmax by **~1.6 km/h (~9 bpm)**, and lab `Tlac` by **~1.2 km/h (~6 bpm)**, and fails to detect a downward deflection in **~9%** of tests. Because trained runners in this cohort reach `Tlac` at a median **93.2%** of observed $\text{HR}_{\max}$, the naive 85% Tanaka proxy underestimates OBLA 4.0 by **~3.5 km/h (~23 bpm)**. RunLab displays HRDP strictly as an **Experimental Estimate** and never uses it for training zones or coaching advice.

## 6. Numerical Parity & Limitations

- **Cross-language numerical parity:** [`Packages/RunLabCore/Tests/RunLabCoreTests/Fixtures/dublin_math_parity_vectors.json`](../Packages/RunLabCore/Tests/RunLabCoreTests/Fixtures/dublin_math_parity_vectors.json) supplies 10 strictly synthetic VO₂ stage-list vectors and 3 strictly synthetic HR-speed deflection vectors with Python-computed reference outputs so `RunLabCoreTests` verifies `< 1e-6` agreement between Swift and Python.
- **Key limitations:**
  1. **Sensor mismatch:** Dublin used Cosmed radio-telemetry HR and calibrated laboratory treadmills. Consumer optical wrist HR (Apple Watch SE) and home treadmill belt speed under load introduce additional error not captured here.
  2. **Zero-incline reference only:** All Dublin running tests ran at 0% incline. The ACSM grade term (`0.9vg`), the dynamic Léger–Mercier + terrain uphill/downhill transition (`vo2_dynamic_kinetics_v4`), and the Minetti flat-equivalent model are not externally validated against gas exchange inside this benchmark.
  3. **Cohort generalizability:** Dublin participants are predominantly well-trained young adults (primary cohort mean $\dot{V}\text{O}_{2\text{peak}} = 65.7$ mL/kg/min, age 18.5–44.0 yr). Zero adults aged 45+ are represented, and the `< 18` subgroup is sparse ($n = 10$ eligible) with poor agreement.
  4. **Individual error spread:** Even for Model A, 95% Bland-Altman LoA span **26.9 mL/kg/min** (`[−11.99, +14.92]`) and **44.7%** of estimates miss by more than ±5 mL/kg/min. Small group bias (`+1.47`) can conceal large individual errors; treat single-run estimates with caution.
  5. **Retrospective QC:** One corrupt Dublin reference record (`6.5` vs. `66.5`) was excluded retrospectively; production software cannot inspect lab references.
  6. **No maximal exercise prompts:** RunLab never asks runners (especially minors) to perform maximal tests and keeps all experimental estimates out of HealthKit.

## 7. Optional Future Validation

See [`DatasetCatalogAndErrorFloor.md`](DatasetCatalogAndErrorFloor.md) for the full verified catalog of external datasets, published wearable/CPET benchmarks, and the Dublin oracle ablation quantifying the straight-line extrapolation bias.

- **University of Málaga (PhysioNet v1.0.1, [`10.13026/7ezk-j442`](https://doi.org/10.13026/7ezk-j442)):** 992 graded treadmill tests across 857 participants (ages 10–63, including 737 adults / 847 adult tests). Unlike v1.0.0, v1.0.1 downloads publicly, **but** carries a license discrepancy between its bundled `LICENSE.txt` (CC BY-NC-SA 4.0) and PhysioNet's catalog page (Contributor Review Health Data License 1.5.0: research-only, human-subjects/HIPAA training, no raw redistribution, open-source arising code) and lacks an incline/grade column. Clarify licensing before redistributing data or derived models.
- **Youth economy & steep incline checks:** McMurray et al. (2015, CC0, `N = 947`, ages 5–18, submaximal VO₂ only) and Brill & Kram (2020, CC BY 4.0 / CC0, `N = 10` male mountain runners, 0°–15° incline VO₂/HR) can test youth running-economy scaling and ACSM/Minetti grade math independently.

No PhysioNet or external catalog data listed above have been downloaded or bundled into the repository.

## Workout energy, recovery and pauses

Run detail shows only Active Calories in kcal to isolate the energy attributed to exercise. The import retains total calories when both active and resting energy are available. It never adds a treadmill estimate to the Watch’s calories.

[One-minute Cardio Recovery](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartraterecoveryoneminute) uses peak exercise heart rate as its reference. RunLab displays a single positive HealthKit sample linked to the workout. Missing or ambiguous samples leave the row hidden. Subtracting two readings from the post-workout graph would instead use the finishing heart rate, which can be lower than the peak after a cooldown. Within-run interval recovery stays separate.

The chart preserves elapsed time so a break remains visible. Only recorded Watch pause intervals receive the Paused label. Segment duration and coverage exclude the union of these pauses. Treadmill interruptions still reduce coverage because the runner may have kept moving. A fully paused selection has zero active time and no pace.
