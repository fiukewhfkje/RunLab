# Ashton’s guide to the science inside RunLab

Suppose your Watch says **4.8 km** and the BowFlex says **5.0 km**. You can already make one defensible claim. Over the same stretch of running, the Watch reported **4% less distance**. To say which device was wrong, you’d need a third, independently calibrated measurement.

That distinction carries through the whole app. Start by asking what the sensor actually captured, then trace what the calculation added. The [15-minute device check](DeviceVerificationChecklist.md) gets you to your first real recording.

## 1. How RunLab reads your devices honestly

**One bit can move every number.** The BowFlex sends Bluetooth Fitness Machine Service (FTMS) notifications. The first two bytes of Treadmill Data (`0x2ACD`) form a little-endian set of flags. Most set bits mean a field is present. Bit 0 means “More Data” and works backwards for instantaneous speed. When it’s **clear**, read speed. When it’s **set**, skip speed.

Try decoding `00 00 E8 03`. The flags are zero, so the next two bytes represent 0x03E8, or 1,000 hundredths of a km/h. That’s **10 km/h**. If you read a speed from a packet that omitted it, you could mistake the first two bytes of distance for speed and misread everything after it.

In the archived FTMS implementation (git tag `pre-bluetooth-removal`), `FTMSParser.swift` decodes each packet, `FTMSSessionAssembler.swift` can join complementary fields received within 0.4 seconds without a gap, and `FTMSTreadmillManager.swift` reads capabilities (`0x2ACC`) and listens for data without ever writing to the Fitness Machine Control Point (`0x2AD9`). Repeated fields indicate a new sample. When distance is missing, integrating speed over continuous time gives a **derived** distance. A dropout leaves a hole. The console stays in charge of the belt.

**One runner can look like two.** If your Watch records 160 steps and your pocketed phone records 154 in the same minute, adding them yields an implausible 314 steps/min. [Source selection](../Packages/RunLabCore/Sources/RunLabCore/Health/SourceDeduplicator.swift) prefers the workout’s Watch, then a single Watch with the best coverage, then a single alternative. The [HealthKit client](../RunLab/Services/HealthKitService.swift) requests read access during onboarding, and write access for Workouts and Walking + Running Distance only on demand when saving the first standalone manual workout.

**Keep the original timestamps.** Your pulse can keep rising after the belt slows. The optical sensor may also smooth the signal. Sliding the heart-rate (HR) curve until the peaks line up would erase the very delay you want to study and could change a recovery score. Check clock and pause boundaries in the [session matcher](../Packages/RunLabCore/Sources/RunLabCore/Health/SessionMatcher.swift). A good match can still have offset peaks.

## 2. The VO₂ max story — what worked, what failed, and the ML trap

A lab measures oxygen uptake from breath samples. RunLab has speed, grade and pulse. It has to estimate **the cost of each workload** and then **how far that cost might rise at maximum HR**. Those are two separate opportunities for error.

### What does 12 km/h cost?

Running economy describes how much oxygen you use at a given speed. Lower oxygen use at the same workload means better economy. The equations below give mL of oxygen per kilogram per minute.

- **ACSM** uses `3.5 + 0.2v + 0.9vg`. The first term approximates resting cost, the second pays for forward motion, and the last adds climbing cost. Here v is metres/min and g is grade divided by 100. At 12 km/h, v is 200. On the flat that gives **43.5**.
- **Léger–Mercier** uses `2.209 + 3.1633 × speed in km/h` on the flat. The same stage costs **40.17**. Its coefficients come from a different fitted line. It has no climbing term.

Across **2,087 adult lab stages**, mean signed error was **+3.96 for ACSM** and **+0.09 for Léger–Mercier**. The latter still missed by 3.38 on average when we ignored the sign. Dublin’s treadmill was flat, so these results tell us little about the climbing term. Compare the [Swift cost model](../Packages/RunLabCore/Sources/RunLabCore/Analytics/ACSMMetabolicModel.swift) with the [Python model exploration](../research/explore_vo2_models.py).

### Why a worse endpoint can improve the answer

M1 fits a straight line through oxygen cost versus HR. Ordinary least squares (OLS) picks the line with the smallest sum of squared vertical misses. It needs at least three eligible stages spanning 20 bpm. A tight cluster lets a tiny HR change swing the slope wildly when you extend the line beyond your data.

At age 30, Fox predicts `220 − age = 190` bpm. Tanaka predicts `208 − 0.7 × age = 187`. On a rising line, stopping three beats earlier lowers the oxygen estimate. Across 266 adult tests, Fox’s average HR error was closer to zero (+0.62 versus −2.40 bpm). Yet on the same 141 eligible adult tests, Tanaka reduced VO₂ mean absolute error (MAE) from **5.89 to 5.33**. Its lower endpoint partly offset ACSM’s high stage costs. Engineers call this **compensating error**. Swapping one part for a better one can break that cancellation.

![Seven models compared by mean absolute error and width of agreement limits](../research/figures/vo2_model_comparison.svg)

Read the left bars as typical miss size. The right bars span the lower to upper Bland–Altman limits, calculated as mean error ±1.96 sample standard deviations. M1’s limits run from **−11.99 to +14.92**. A small average bias can hide a large individual miss. The 141 tests represent about 100 distinct runners by proxy. See the [benchmark evaluator](../research/evaluate_dublin.py) and [methods](Methods.md) for grouping and exclusions.

### The big BME lesson from Ridge regression

M7b scored **4.57 MAE** even when repeat tests from the same proxy runner stayed together in validation. Ridge penalizes large coefficients. Here the fitted model pulled predictions toward a highly trained group averaging **65.7**. Holding out other Dublin runners still tests people drawn from much the same population.

Now change the population. On synthetic recreational profiles where M1 predicted 38 and 45, M7b returned **47.29 and 57.21**. That’s **+9.29 and +12.21** above M1. Across the two Ridge variants, the warning reaches roughly **+9.3 to +12.3** (M7a reached +12.32). This is **domain shift**. The inputs resemble a different group from the training sample. These probes compare models. They cannot measure real recreational or teen error without lab references. That’s a strong reason to keep Ridge out of personal estimates.

![Age-specific error and bias by adult fitness third](../research/figures/age_fitness_stratification.svg)

Even M1 overestimated the lowest adult fitness third by **3.68**, then **2.06** in the middle, and underestimated the highest by **1.34**. For under-18s, only **10 of 17** tests cleared the other gates. Their mean signed error was almost zero (−0.08), yet **MAE was 8.82** and only three landed within ±5. That’s why your estimate stays **Exploratory**. Ten tests cannot establish a correction for teens.

### The Apple Watch SE lesson

An optical sensor can mistake arm rhythm for pulse, called *cadence lock*. We simulated ordinary random HR noise with standard deviation σ, then shifted one random stage by ±10 bpm. Dublin used lab telemetry, so this experiment measures model sensitivity. It cannot tell us how often your SE makes that mistake.

![Simulated HR noise with and without one shifted stage](../research/figures/optical_hr_noise_robustness.svg)

Huber iteratively reweighted least squares (IRLS) reduces the influence of points far from the fitted line. Imagine three dots. Move the rightmost dot sideways and the line pivots toward it. That dot now looks close to the line it helped bend. This is **leverage masking**. With only three or four stages, there’s little independent evidence left. With the outlier alone, MAE moved from **6.57 to 6.48**. At σ = 6, Huber was slightly worse. M5 steadied the slope using information learned from other runners, which brings its own population assumptions.

The [Swift estimator](../Packages/RunLabCore/Sources/RunLabCore/Analytics/VO2MaxEstimator.swift) can pool comparable workloads across runs so one odd reading has less influence. With at least four stages, its optional screen fits without each point in turn and can remove at most one clear outlier while retaining enough HR spread. Repetition helps random noise average out. A consistently wrong sensor can fool every run. The chart tests M1, M4 and M5 directly. A real Watch study would still need to quantify the benefit of pooling and screening.

## 3. Flat-equivalent time and race prediction

The [Minetti 2002 calculation](../Packages/RunLabCore/Sources/RunLabCore/Analytics/FlatEquivalentPaceEngine.swift) asks how long the same distance might take on flat ground at the same modeled energy use per second. Divide the fitted cost per metre at each grade by the flat cost of 3.6 J/kg/m. Divide each segment’s time by that ratio. An uphill kilometre costs more energy, so its flat equivalent takes less time.

Here’s a hypothetical rolling 5K at 6:00/km. The downhill is illustrative and doesn’t assume your T6 supports decline.

| Segment | Actual seconds | Cost ratio | Flat seconds |
|---|---:|---:|---:|
| 2 km flat | 720 | 1.0000 | 720.0 |
| 1 km at +4% | 360 | 1.2365 | 291.2 |
| 1 km at −2% | 360 | 0.8969 | 401.4 |
| 1 km flat | 360 | 1.0000 | 360.0 |

Using unrounded ratios gives **1,772.5 seconds, or about 29:33**, versus 30:00 recorded. Averaging grades first loses the curve’s asymmetry. RunLab requires grade for at least 80% of moving time and uses only covered time, or accepts a manual average as a coarser approximation. See [the full polynomial and limits](Methods.md).

The [race predictor](../Packages/RunLabCore/Sources/RunLabCore/Analytics/RaceTimePredictor.swift) starts with an eligible sustained effort. Riegel’s rule is `T₂ = T₁ × (D₂/D₁)^k`. An exponent above one allows for slowing over longer distances. With no effort adjustment, doubling a 30-minute 5K gives `30 × 2^1.06 ≈ 62.55 minutes`, about **1:02:33**. RunLab uses 1.08 for a half marathon and caps the estimated speed reserve for submaximal efforts at 10%.

Why keep VO₂ max out? Two people can use the same maximum oxygen but spend different amounts per kilometre. An observed effort already reflects your economy. Feeding a noisy VO₂ estimate back into that time adds another source of error. HR still informs effort, so this remains experimental.

## 4. Cardiac drift, automatic intervals and lactate threshold

**Drift asks what changed while the belt stayed steady.** The [drift analyzer](../Packages/RunLabCore/Sources/RunLabCore/Analytics/CardiacDriftAnalyzer.swift) uses 30-second HR medians to soften spikes, then compares the two halves of a steady segment of at least 20 minutes. Going from 140 to 147 bpm gives `100 × (147/140 − 1) = 5%`. Heat, hydration and fatigue could all contribute. HR alone can’t separate them.

**Recovery asks what happened after the work ended.** The [interval detector](../Packages/RunLabCore/Sources/RunLabCore/Analytics/IntervalDetector.swift) enters a work interval at a higher speed than it uses to exit. This prevents small speed fluctuations from splitting one effort. It looks for repeated work periods of at least 30 seconds and a sustained slowdown. If HR at the end was 168, then 154 and 146 after 30 and 60 seconds, HRR-30 and HRR-60 are **14 and 22 bpm**. Another effort or missing samples can invalidate a window.

**Does a bend in HR reveal blood chemistry?** The [HR deflection estimator](../Packages/RunLabCore/Sources/RunLabCore/Analytics/LactateThresholdEstimator.swift) fits two connected lines to HR versus speed and looks for a shallower second slope. A bend was detectable in **256 of 281** tests. The lab references ask different questions. OBLA finds a fixed 4 mmol/L crossing, modified Dmax uses the shape of the lactate curve, and Dublin’s Tlac uses a fitted breakpoint.

![Speed errors against three blood lactate references](../research/figures/lactate_threshold_benchmark.svg)

HRDP reached **r ≈ 0.82**, yet it came **2.23, 1.56 and 1.23 km/h early** on average, respectively. Imagine subtracting 2 km/h from everyone’s true threshold. The ranking stays perfect and every estimate is wrong. Faster runners can reach both landmarks at higher speeds even when the landmarks occur at different times. The simple 85% proxy came earlier still. Dublin’s median Tlac occurred near 93% of observed maximum HR.

That result belongs in a BME portfolio. You tested a plausible shortcut against blood samples, counted the failures, and found exactly where the shortcut breaks down. It supports keeping the estimate out of training-zone decisions.

## 5. Your first real-world BME experiment

**Question — Does the Watch report a larger distance shortfall on my faster runs?**

1. Before collecting data, pick two familiar, sustainable speeds from your usual runs. Plan **three easy and three faster runs** on separate days, alternating conditions. Keep the same duration, grade, machine and Watch placement. Record fan use, rail contact, pauses and calibration changes. No maximal test is needed.
2. Follow the [device checklist](DeviceVerificationChecklist.md). Record Watch Indoor Run and foreground FTMS together. Save console distance and time. Match the same moving interval. Flag mismatched boundaries or dropouts before looking at the disagreement.
3. For each run compute `100 × (Watch − treadmill) / treadmill`. The opening example gives −4%. Keep the sign to study direction and the absolute value to study size. Label manual totals and integrated speed separately.
4. Open **Lab → Agree** in the archived `pre-bluetooth-removal` build after two matched runs (the current consumer app uses the 3-tab **Progress** view without live Bluetooth or manual matching UI). Check the [agreement calculation](../Packages/RunLabCore/Sources/RunLabCore/Analytics/DeviceAgreementAnalyzer.swift). It bins mean speed as Easy below 6 mph, Moderate from 6 through 7.5, and Fast above 7.5. Those are display bins. If your usual speeds fall in one bin, use your planned groups in the export. Keep your normal pace.
5. Use **Export BME Report** when available. Save Markdown for editing or HTML for viewing. If the control is missing in your build, use **Settings → Export Summary CSV** and copy the six disagreement values from workout detail. Check dates, source labels and run counts against your six entries. The [exporter](../Packages/RunLabCore/Sources/RunLabCore/Storage/BMEReportExporter.swift) can summarize more than your study runs. Keep unrelated sessions out of your comparison and review private details before sharing.
6. Show the six points, both group means and the difference **faster mean minus easy mean**, in percentage points. If the means are −5% and −2%, the faster group reads 3 points lower. Each day contributes one observation. With only three days per condition, describe the pattern and any exceptions. A seventh run could change the conclusion.

To reproduce the figures from the repository root, run `python3 research/generate_figures.py`. It reads the [benchmark summary](../research/dublin_benchmark_summary.json) and [model exploration summary](../research/vo2_model_exploration_summary.json). The underlying [Trinity College Dublin dataset](https://doi.org/10.5281/zenodo.10841412) is credited in [Methods](Methods.md).
