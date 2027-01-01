# Grade Uncertainty & Incline Safeguards in Submaximal Treadmill VO₂max

Brief evidence review for RunLab's GymKit / Health-only incline gate in [`VO2MaxEstimator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/VO2MaxEstimator.swift) and [`Methods.md`](Methods.md).

> **Update (2027-01-01):** Dynamic running cost in [`VO2MaxEstimator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/VO2MaxEstimator.swift) switched from ACSM to Léger–Mercier flat cost with the smooth `terrain` uphill/downhill transition (`vo2_dynamic_kinetics_v4` / `vo2_steady_hrr_v3`); progressive-stage tests remain ACSM. Because Léger–Mercier has a lower flat cost, the retained `grade ≤ 1.5%` and `≤ 5%` rule now crosses at **~1.07–1.10%** steady uniform grade rather than ~1.19–1.20% (see synthetic simulation results in [`Methods.md`](Methods.md)). The ACSM math below illustrates the historical baseline sensitivity mechanism.

## Bottom Line

- **There is no published "5% flat-vs-average" rule** for submaximal treadmill VO₂max estimation. RunLab's current check (`|VO₂max(ḡ) − VO₂max(0)| ≤ 5%` with `ḡ ≤ 1.5%`) is an internal sensitivity heuristic, not a validated error bound.
- Mathematically, comparing uniform average grade `ḡ` against `0%` under the ACSM running equation mostly acts as a **~1.1–1.2% average-grade cap** when the same seconds qualify.
- Even **±1% absolute grade calibration error** (the CDC/NHANES weekly QC tolerance) shifts net running oxygen cost (`VO₂R`) by **±4.5%** near flat—nearly the entire width of the 5% gate—before accounting for ACSM bias, running economy, heart-rate error, or unobserved hills and descents.
- **Strongest safeguard:** require time-synced grade telemetry for incline-adjusted estimates (or withhold point estimates when positive climb lacks a grade history). If an ascent-only fallback stays in beta, express the gate directly in physical grade, show the sensitivity range rather than a single adjusted number, and validate against paired FTMS + GymKit runs kept separate from threshold selection.

## 1. Sources of Grade Uncertainty in Submaximal Treadmill VO₂max

### ACSM Linear Grade Term & Model Bias

For running (`v` in m/min, fractional grade `g ≥ 0`), RunLab uses the ACSM metabolic equation:

$$\dot{V}\text{O}_2 = 3.5 + 0.2v + 0.9vg$$

Validation studies consistently show large systematic and individual errors relative to indirect calorimetry:

| Source | Finding Verified in Published Record |
|---|---|
| [Kokkinos et al. (2017)](https://pubmed.ncbi.nlm.nih.gov/28676154/) (*Am J Cardiol*, FRIEND registry) | Traditional ACSM treadmill equation error was **21.4 ± 24.9%**, over 4× higher than the generalized FRIEND equation (**5.1 ± 18.3%**), with heavy overestimation at higher work rates. |
| [Koutlianos et al. (2013)](https://pubmed.ncbi.nlm.nih.gov/23930051/) (*Hippokratia*, PMC3743617) | On the Bruce treadmill protocol in athletes (ages 18–37), the ACSM running equation overestimated measured VO₂max by **14.6%** (*p* < 0.05). |
| [Hall et al. (2004)](https://pubmed.ncbi.nlm.nih.gov/15570150/) (*Med Sci Sports Exerc*) | Compared measured 1,600 m walking/running energy expenditure against prediction equations; ACSM and Léger running equations aligned reasonably on average at level workloads, though individual running economy varies widely. |
| [Minetti et al. (2002)](https://pubmed.ncbi.nlm.nih.gov/12183501/) (*J Appl Physiol*) | Measured 10 runners across **−45% to +45%** slopes; gradient cost is strongly nonlinear and asymmetric (downhill cost reaches a minimum near −20% before rising due to eccentric braking). |
| [Brill & Kram (2021)](https://doi.org/10.1242/jeb.233056) (*J Exp Biol*, PMID 33408254) | Measured walking and running cost and HR across **0°, 5°, 10°, and 15°** inclines; steep grades shift walk–run transitions and complicate linear running-only assumptions. |
| [Jones & Doust (1996)](https://pubmed.ncbi.nlm.nih.gov/8887211/) (*J Sports Sci*) | A **1% treadmill grade** approximated the energy cost of outdoor level running across 2.92–5.0 m/s in 9 trained male runners by compensating for missing air resistance (0% closely matched slower speeds; 2–3% overestimated). |

Even between ACSM and Minetti (2002) at **small positive grades**, predicted relative cost diverges:

| Fractional Grade `g` | ACSM `ΔVO₂R` (`4.5g`) | ACSM `ΔVO₂max` (at 50 mL/kg/min) | Minetti `ΔCᵣ` (`Cᵣ(g)/3.6 − 1`) |
|---:|---:|---:|---:|
| +0.50% | +2.25% | +2.09% | +2.74% |
| +1.00% | +4.50% | +4.18% | +5.54% |
| +1.11% | +5.00% | +4.65% | +6.17% |
| +1.20% | +5.40% | +5.02% | +6.68% |
| +1.50% | +6.75% | +6.28% | +8.41% |
| +2.00% | +9.00% | +8.37% | +11.34% |
| +5.00% | +22.50% | +20.93% | +30.14% |

*(Values computed directly from ACSM `3.5 + 0.2v + 0.9vg` and Minetti's polynomial `Cᵣ(i)` with fixed qualifying seconds.)*

### Mechanical Calibration, Kinetics & Missing Grade History

- **Treadmill grade calibration tolerance:** Peer-reviewed surveys quantifying commercial treadmill incline drift in the wild are sparse, but laboratory standards require direct verification. CDC/NHANES treadmill examination manuals specify weekly grade checks with an acceptable tolerance of **±1% grade** ([NNYFS Manuals](https://www.cdc.gov/nchs/nhanes/nnyfs/manuals.htm); [NHANES CVX docs](https://wwwn.cdc.gov/nchs/nhanes/search/datapage.aspx?Component=Examination&CycleBeginYear=2003)). Standards such as **ISO 20957-6** (referencing ISO 20957-1 accuracy classes A–C) and **ASTM F2115 / F2106** govern display accuracy and power-incline performance testing without fixing a universal metabolic-error bound. Under ACSM, a ±1% absolute grade error shifts `VO₂R` by **±4.5%** at 0–1% grade (and **±3.7%** at 5% grade).
- **Biomechanical comparability:** [Van Hooren et al. (2020)](https://pubmed.ncbi.nlm.nih.gov/31802384/) (*Sports Med*) note treadmill–overground differences depend on belt mechanics and stiffness; AHA/ACSM exercise testing standards emphasize calibration and prohibit handrail support because unloading alters actual vertical work ([Balady et al., 2010](https://pubmed.ncbi.nlm.nih.gov/20585013/)).
- **Cardiorespiratory kinetics:** Changing grade produces transient lag before VO₂ and HR reach steady state ([Poole & Jones, 2012](https://pubmed.ncbi.nlm.nih.gov/23798293/), *Compr Physiol*). When only total ascent is known, transient mismatches cannot be separated or weighted out.

## 2. Applicability of the 5% Flat-vs-Average Rule

### What "5%" Actually Means in the Literature

The number **5%** appears in published VO₂max references, but for **different quantities**:

- **Apple Watch Cardio Fitness ([May 2021 white paper](https://www.apple.com/healthcare/docs/site/Using_Apple_Watch_to_Estimate_Cardio_Fitness_with_VO2_max.pdf)):** restricts outdoor walk/run/hike estimates to ground with **< 5% instantaneous grade** (incline or decline), and **excludes indoor treadmill runs entirely**. It does not compare flat vs. average-grade estimates.
- **Firstbeat white paper (2017):** reports ~**5% MAPE** vs. laboratory VO₂max across 2,690 runs in 79 runners (a validation accuracy metric, not an incline-sensitivity gate), while filtering erratic/non-steady segments.
- **Consumer wearable & submaximal error floors:** [Molina-Garcia et al. (2022)](https://pubmed.ncbi.nlm.nih.gov/35072942/) (*Sports Med*, INTERLIVE) report pooled mean bias of **−0.09 mL/kg/min** but **95% LoA of [−9.92, +9.74] mL/kg/min** for exercise-based wearable algorithms. [Sartor et al. (2013)](https://pubmed.ncbi.nlm.nih.gov/23821468/) (*Sports Med*) emphasize that submaximal tests trade maximal-effort risk for larger individual estimation error from HR–workload assumptions. Typical test-retest CV and MDC on submaximal treadmill protocols sit near or above 5–10%—meaning a 5% sensitivity cutoff is **tighter than total estimation error**, yet **not a bound on true grade error**.

### Why Comparing Flat (`0%`) vs. Uniform Average (`ascent / distance`) Fails

In RunLab's dynamic model (`VO₂max = 3.5 + mean(VO₂R) / mean(HRR)`), if qualifying seconds and weights stay identical, the relative change from `0%` to `g` is approximately `4.5g × (1 − 3.5 / VO₂max₀)`. Therefore:

1. **Redundant with a ~1.1–1.2% grade cap under fixed gating:** `5%` is passed up to `ḡ ≈ 1.11%` (in `VO₂R`) or `~1.20%` (in `VO₂max` at 50 mL/kg/min). It only diverges from a simple grade cap when changing `g` alters which seconds pass `minimumAerobicVO2`, `transientGap ≤ 14`, or Huber weights—which can mask larger climbs by cancellation (already observed in [`Methods.md`](Methods.md)).
2. **Blind to unobserved descents (positive-ascent bias):** HealthKit `elevationAscendedMeters` sums *positive* climb only. A rolling run of 50% `+4%` and 50% `−4%` has `ascent / distance = +2.0%` (rejected at `> 1.5%`), yet its mean Minetti cost is only **+2.06%** above flat—much smaller than uniform `+2%` (**+11.34%**).
3. **Blind to steep short hills (Jensen's inequality & kinetics):** A run with 10% of distance at `+10%` grade and 90% at `0%` yields the same `ascent / distance = +1.0%` as a flat 1% incline, yet Minetti cost rises **+6.58%** (vs. **+5.54%** uniform) while inducing transient HR/VO₂ lag and speed–grade covariance.
4. **Conflates model sensitivity with real-world error:** Passing `≤ 5%` shows that changing one assumption (`0% → ḡ`) moved the *formula* little; it does not establish that `ḡ` matches the treadmill deck, the runner's gait economy, or the actual elevation profile.

## 3. Alternative Safeguards

| Option | Tradeoff | Evidence Alignment |
|---|---|---|
| **A. Require time-synced grade telemetry (strict)** | Withholds Health-only runs whenever `elevationAscendedMeters > 0` without FTMS/time-stamped grade (only explicit `0` uses level proxy). Lowest false confidence, lowest coverage. | Matches Apple's refusal on unobserved indoor grades and Firstbeat's reliance on known steady segments. |
| **B. Physical average-grade cap + numerical guard (minimal change)** | Replace "5% flat-vs-average" as the headline rationale with an explicit `ḡ` cap (e.g., `≤ 1.0–1.2%` for ascent-only beta runs). Keep the `0%` vs `ḡ` check solely to catch gating discontinuities where qualifying seconds flip. | Cleaner and harder to fool via cancellation; still vulnerable to hidden hills, descents, and ±1% calibration error. |
| **C. Interval / bound reporting instead of a point estimate** | Display the flat (`0%`) and uniform-adjusted (`ḡ`) results as an explicit assumption range (plus an optional `±1%` grade-calibration note), never a single grade-adjusted number. | Directly communicates assumption sensitivity rather than hiding it behind a binary pass/fail gate. |
| **D. Steady-state grade gating (when telemetry exists)** | Filter out walk–run crossover speeds, steep transient segments, and post-grade-change settling windows before aggregating HR–VO₂R pairs. | Aligns with [Poole & Jones (2012)](https://pubmed.ncbi.nlm.nih.gov/23798293/) and [Brill & Kram (2021)](https://doi.org/10.1242/jeb.233056). |
| **E. Paired empirical validation before keeping fallback** | Log simultaneous FTMS speed/grade traces and GymKit `elevationAscendedMeters` on held-out runs (flat, steady incline, rolling, interval). Measure actual error from `ascent / distance` vs. true time-synced grade before setting any beta threshold. | Prevents overfitting thresholds to the same runs used to inspect them, and pairs naturally with external incline data already cataloged in [`DatasetCatalogAndErrorFloor.md`](DatasetCatalogAndErrorFloor.md). |

## Verified References

- Balady GJ, Arena R, Sietsema K, et al. (2010). Clinician's Guide to Cardiopulmonary Exercise Testing in Adults. *Circulation*, 122(2): 191–225. [PMID: 20585013](https://pubmed.ncbi.nlm.nih.gov/20585013/)
- Brill JW, Kram R (2021). Does the preferred walk–run transition speed on steep inclines minimize energetic cost, heart rate or neither? *J Exp Biol*, 224(3): jeb233056. [DOI](https://doi.org/10.1242/jeb.233056) · [PMID: 33408254](https://pubmed.ncbi.nlm.nih.gov/33408254/)
- CDC / NHANES. Cardiovascular Fitness / NNYFS Treadmill Examination Procedures Manuals (±1% weekly grade tolerance). [NNYFS Manuals](https://www.cdc.gov/nchs/nhanes/nnyfs/manuals.htm) · [NHANES CVX docs](https://wwwn.cdc.gov/nchs/nhanes/search/datapage.aspx?Component=Examination&CycleBeginYear=2003)
- Hall C, Figueroa A, Fernhall B, Kanaley JA (2004). Energy expenditure of walking and running: comparison with prediction equations. *Med Sci Sports Exerc*, 36(12): 2128–2134. [PMID: 15570150](https://pubmed.ncbi.nlm.nih.gov/15570150/)
- Jones AM, Doust JH (1996). A 1% treadmill grade most accurately reflects the energetic cost of outdoor running. *J Sports Sci*, 14(4): 321–327. [PMID: 8887211](https://pubmed.ncbi.nlm.nih.gov/8887211/)
- Kokkinos P, Kaminsky LA, Arena R, Zhang J, Myers J (2017). New Generalized Equation for Predicting Maximal Oxygen Uptake (FRIEND). *Am J Cardiol*, 120(4): 688–692. [PMID: 28676154](https://pubmed.ncbi.nlm.nih.gov/28676154/)
- Koutlianos N, Dimitros E, Metaxas T, et al. (2013). Indirect estimation of VO₂max in athletes by ACSM's equation: valid or not? *Hippokratia*, 17(2): 136–140. [PMID: 23930051](https://pubmed.ncbi.nlm.nih.gov/23930051/)
- Minetti AE, Moia C, Roi GS, Susta D, Ferretti G (2002). Energy cost of walking and running at extreme uphill and downhill slopes. *J Appl Physiol*, 93(3): 1039–1046. [PMID: 12183501](https://pubmed.ncbi.nlm.nih.gov/12183501/)
- Molina-Garcia P, Notbohm HL, Schumann M, et al. (2022). Validity of Estimating Maximal Oxygen Consumption by Consumer Wearables (INTERLIVE). *Sports Med*, 52(7): 1577–1597. [PMID: 35072942](https://pubmed.ncbi.nlm.nih.gov/35072942/)
- Poole DC, Jones AM (2012). Oxygen uptake kinetics. *Compr Physiol*, 2(2): 933–996. [PMID: 23798293](https://pubmed.ncbi.nlm.nih.gov/23798293/)
- Sartor F, Vernillo G, de Morree HM, et al. (2013). Estimation of Maximal Oxygen Uptake via Submaximal Exercise Testing in Sports, Clinical, and Home Settings. *Sports Med*, 43(9): 865–873. [PMID: 23821468](https://pubmed.ncbi.nlm.nih.gov/23821468/)
- Van Hooren B, Fuller JT, Buckley JD, et al. (2020). Is Motorized Treadmill Running Biomechanically Comparable to Overground Running? *Sports Med*, 50(4): 785–813. [PMID: 31802384](https://pubmed.ncbi.nlm.nih.gov/31802384/)
- Apple Inc. (2021). *Using Apple Watch to Estimate Cardio Fitness with VO₂ max*. [PDF](https://www.apple.com/healthcare/docs/site/Using_Apple_Watch_to_Estimate_Cardio_Fitness_with_VO2_max.pdf)
- Firstbeat Technologies (2017). *Automated Fitness Level (VO₂max) Estimation with Heart Rate and Speed Data* (referenced in [`DatasetCatalogAndErrorFloor.md`](DatasetCatalogAndErrorFloor.md)).
