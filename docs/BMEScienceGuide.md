# The BME Science & Engineering Guide to RunLab

> **Who this is for:** A bite-sized, plain-language mini-book for **Ashton Chang** (and anyone curious about the biomedical engineering inside RunLab). Every number, formula, dataset citation, and engineering bug story below comes straight from RunLab’s code and reproducible benchmarks — **zero guessed stats, zero fluff, zero private workout data.**

Think of this guide as your **interview prep companion**. You don’t need to memorize every line in one sitting. Read one chapter at a time (each takes ~3–5 minutes), try tracing one tiny worked example, and keep the **BME Interview** callouts in your back pocket.

---

### Quick Map (Read in Bite-Sized Pieces)

1. [The Problem & Product Scope](#1-the-problem--product-scope) — Why RunLab exists & what it refuses to build
2. [Estimating VO₂ Max Without a Metabolic Mask](#2-estimating-vo₂-max-without-a-metabolic-mask) — Submax physics & *compensating errors*
3. [The Machine Learning Trap We Caught & Rejected](#3-the-machine-learning-trap-we-caught--rejected) — Why a *worse* leaderboard score won
4. [Wrist Optical Heart Rate Noise & Cadence Lock](#4-wrist-optical-heart-rate-noise--cadence-lock) — Monte Carlo stress tests & *leverage masking*
5. [Uphill Running Physics & Decoupled Race Predictions](#5-uphill-running-physics--decoupled-race-predictions) — Minetti curves & keeping error quarantined
6. [Experimental Lactate Threshold (`HRDP`)](#6-experimental-lactate-threshold-hrdp) — Why `r = 0.82` can still be wrong
7. [Real-World Sensor & Signal Processing Engineering](#7-real-world-sensor--signal-processing-engineering) — HealthKit, quantization, Nyquist intuition & BLE bytes
8. [Hardware Validation Roadmap & 30-Second Interview Points](#8-hardware-validation-roadmap--30-second-interview-points) — What’s next & 5 crisp answers

---

## 1. The Problem & Product Scope

Imagine you run 5 km on a treadmill. Afterward, your **Apple Watch** says **4.8 km**, and your **treadmill console** says **5.0 km**.

Which one is right? **Trick question: you can’t tell.** Without a third, independently calibrated lab standard (like a surveyor’s wheel on the belt under load), the only honest claim you can make is:

$$\text{Signed Disagreement (\%)} = 100 \times \frac{d_{\text{watch}} - d_{\text{treadmill}}}{d_{\text{treadmill}}} = 100 \times \frac{4.8 - 5.0}{5.0} = -4.0\%$$

Over the same stretch of running, the Watch reported **4.0% less distance**. Watch indoor distance relies on arm-swing modeling, while a treadmill console reports commanded motor/belt speed (which can sag slightly under footstrikes). Neither device is a gold-standard lab instrument.

### The Three Real Gaps RunLab Targets

Instead of rebuilding Apple Fitness, RunLab starts from three specific gaps for indoor runners:

| Platform | What It Does Well | What’s Missing for Indoor Runners |
| --- | --- | --- |
| **Apple Fitness / Health** | Great outdoor GPS Cardio Fitness (VO₂ max), active energy, HR, workouts | **Excludes indoor treadmill runs** from Cardio Fitness (and restricts classifications to ages 18+) |
| **Strava** | Social feed, outdoor segments, outdoor Performance Predictions | **Excludes indoor treadmill runs** from Performance Predictions |
| **Watch + Treadmill separately** | Two separate summaries on two screens | No matched-interval way to measure **Watch-vs-treadmill disagreement** (or see whether it shifts with speed) |

### Why RunLab Stays Measurement-First

Most fitness apps bury weak math under confident badges (“Recovery Score: 84! Push Tempo Today!”). RunLab does the opposite. Every single number carries an explicit **provenance label**:

- **Measured** — Came directly from a sensor (Apple Watch / HealthKit or legacy saved FTMS treadmill telemetry from before `pre-bluetooth-removal`).
- **Manual Input** — Typed in by the runner from the treadmill console.
- **Derived** — Deterministic math from measured inputs (e.g., cadence = steps ÷ active minutes).
- **Experimental Estimate** — A statistical or physiological model with uncertainty bands and strict refusal gates (when data aren’t good enough, **RunLab says “unavailable” rather than guessing**).

And what does RunLab deliberately **leave out**? No coaching prompts, no target HR zones, no personalized training speeds, no RPE/effort quizzes, no separate training-load score, and **zero Bluetooth in the consumer `RunLab` build** (archived FTMS code never wrote belt-control commands `0x2AD9`, and T6 trace recording now lives separately in private `RunLabPersonal`). On Apple Health, onboarding requests read access only; write access (solely for Workouts and Walking + Running Distance) is requested on demand when saving a first standalone manual run or walk (with an **Open Health** recovery button and full refresh on return). **Cardio Fitness (VO₂ max) and experimental estimates are never written back to Apple Health** (demo workouts never touch HealthKit).

> **Why this matters / How to explain this in a BME interview:**
> “Good biomedical instrumentation starts with *epistemic honesty* — separating raw measurements from model guesses, flagging uncertainty, and knowing when to withhold an output. When two consumer sensors disagree by 4%, I don’t pretend one is ground truth; I report signed disagreement and design a repeatability test to see if the gap grows with speed.”

---

## 2. Estimating VO₂ Max Without a Metabolic Mask

### The Plain-Language Analogy

In an exercise physiology lab, you wear a rubber mask wired to a gas analyzer that measures oxygen in and carbon dioxide out while the treadmill ramps up until exhaustion. That directly measures **VO₂ max** — your engine’s maximum oxygen-burning rate, in **mL of oxygen per kg of body weight per minute (mL/kg/min)**.

At home, you don’t have a metabolic mask — and RunLab *never* asks you (especially teenagers!) to sprint to exhaustion. Instead, it uses a clever shortcut from physiology: **submaximal linear extrapolation**.

Picture checking a car’s top speed without flooring the gas pedal:
1. Measure its speed at 30%, 50%, and 70% throttle.
2. Draw a straight line through those points.
3. Follow that line up to your *estimated* redline (maximum heart rate, $\text{HR}_{\max}$).

RunLab has two separate math steps — and **two separate places where error sneaks in**:
1. **Workload → Oxygen Cost** (Running economy equation)
2. **Maximum Heart Rate** (Age-based $\text{HR}_{\max}$ equation)

### Step 1: What Does 12 km/h “Cost” in Oxygen?

Running economy is how much oxygen your body burns at a given speed. Lower cost at the same pace means better economy. RunLab tested two famous flat-ground cost equations against **2,087 adult lab stages** from the **Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset** ([`doi:10.5281/zenodo.10841412`](https://doi.org/10.5281/zenodo.10841412), CC BY 4.0; Donne et al., 2024; 284 continuous 0%-incline Powerjog treadmill running tests with Cosmed radio-telemetry HR and fingertip capillary blood lactate):

| Equation | Formula (flat, 0% grade) | Cost at 12 km/h (`v = 200 m/min`) | Mean Signed Error (2,087 stages) | Stage MAE |
| --- | --- | ---: | ---: | ---: |
| **ACSM** (handles incline!) | `3.5 + 0.2v + 0.9vg` (`v` in m/min, `g` = grade/100) | **43.50** mL/kg/min | **+3.96** mL/kg/min | 5.04 |
| **Léger–Mercier (1984)** (flat only) | `2.209 + 3.1633 × speed_kmh` | **40.17** mL/kg/min | **+0.09** mL/kg/min | **3.38** |

*Notice the tradeoff:* **ACSM** handles hills via its `0.9vg` climbing term, while **Léger–Mercier** is far less biased on flat ground — but has **no incline term**. (Dublin’s treadmill was 0% flat, so this benchmark cannot validate ACSM’s climbing term.)

### Step 2: A Concrete Worked Example (Synthetic 30-Year-Old Runner)

Suppose a healthy **30-year-old** runs three steady flat stages (all below 85% of predicted $\text{HR}_{\max}$):

| Stage | Speed | ACSM Oxygen Cost | Steady HR | % of Tanaka HRmax (`187 bpm`) |
| --- | ---: | ---: | ---: | ---: |
| 1 | 9.0 km/h (150 m/min) | `3.5 + 30.0 = 33.5` | 125 bpm | 66.8% |
| 2 | 10.5 km/h (175 m/min) | `3.5 + 35.0 = 38.5` | 140 bpm | 74.9% |
| 3 | 12.0 km/h (200 m/min) | `3.5 + 40.0 = 43.5` | 155 bpm | 82.9% (≤ 85% ✓) |

- **Gates check:** 3 stages (≥ 3 ✓), HR span `155 − 125 = 30 bpm` (≥ 20 bpm ✓), all speeds `> 8.04 km/h` ✓, all HRs `≥ 110 bpm` and `≤ 85%` of predicted $\text{HR}_{\max}$ ✓.
- **OLS Slope:** `(43.5 − 33.5) / (155 − 125) = 10 / 30 = 0.333 mL/kg/min per bpm`.
- **Extrapolate to Tanaka (`208 − 0.7 × 30 = 187 bpm`):** `43.5 + (187 − 155) × (1/3) =` **54.17 mL/kg/min**.
- **Extrapolate to Fox (`220 − 30 = 190 bpm`):** `43.5 + (190 − 155) × (1/3) =` **55.17 mL/kg/min**.

Just 3 extra beats on the horizontal axis adds **+1.0 mL/kg/min** (and even more when the slope is steeper!).

### The *Compensating Errors* Discovery (Why Tanaka Beat Fox!)

This is one of the coolest discoveries in RunLab’s entire research phase.

First, we checked four age-based $\text{HR}_{\max}$ formulas against **266 adult Dublin tests** with measured lab peak HR:

| HRmax Formula | Formula | Bias (`pred − obs`) | MAE (bpm) | SD (bpm) |
| --- | --- | ---: | ---: | ---: |
| **Fox** | `220 − age` | **+0.62 bpm** | 6.29 | 7.62 |
| **Tanaka** | `208 − 0.7 × age` | **−2.40 bpm** | **6.03** | 7.01 |
| **Gellish** | `207 − 0.7 × age` | −3.40 bpm | 6.34 | 7.01 |
| **Nes** | `211 − 0.64 × age` | +2.39 bpm | 6.05 | **6.95** |

Wait a second! **Fox was closer to zero bias on actual $\text{HR}_{\max}$ (+0.62 vs. −2.40 bpm).** So Fox should give a better VO₂ max estimate — *right?*

**Wrong.** On the exact same **`n = 141` eligible adult tests** (mean age **29.2 yr**, range 18.5–44.0 yr, mean lab VO₂peak **65.68 mL/kg/min**, representing **100 unique proxy subjects**):

| Model (Identical `n = 141` Adult Cohort) | Bias | MAE | MAPE | 95% Bland–Altman LoA | Within ±5 |
| --- | ---: | ---: | ---: | ---: | ---: |
| **M1:** ACSM + OLS + Tanaka (RunLab baseline) | +1.47 | **5.33** | 8.20% | [−11.99, +14.92] | 78/141 (55.3%) |
| **B:** ACSM + OLS + Fox | +2.87 | 5.89 | 9.12% | [−10.67, +16.42] | 71/141 (50.4%) |
| **C:** Single-stage ACSM + Swain (Tanaka) | +10.06 | 10.76 | 16.97% | [−3.96, +24.07] | 26/141 (18.4%) |
| **M3a:** Léger–Mercier + OLS + Tanaka | −3.07 | 5.61 | 8.37% | [−16.19, +10.04] | 78/141 (55.3%) |
| **S3:** Léger–Mercier + OLS + Nes (flat only) | **−1.18** | **5.22** | **7.89%** | [−14.60, +12.24] | **84/141 (59.6%)** |

*(Subject-grouped M1 across the 100 unique proxy subjects gives bias `+1.26`, MAE `5.10`, MAPE `7.93%`, and within-subject error SD `3.23 mL/kg/min`.)*

**Why did a “worse” HRmax formula produce a “better” VO₂ max?** Because of **compensating errors**:
- ACSM **overestimates** running oxygen cost by **`+3.96 mL/kg/min`** in trained runners (who have better running economy than average).
- Tanaka **underestimates** their $\text{HR}_{\max}$ by **`−2.40 bpm`**, stopping the extrapolation line slightly *early*.
- Those two errors push in **opposite directions** and partially cancel out!
- Proof? When we swapped ACSM for the *more accurate* Léger–Mercier economy equation **while keeping Tanaka (`M3a`)**, we *broke* the cancellation — bias flipped to **−3.07** and MAE got **worse** (5.33 → 5.61)! Only when we paired **both** less-biased pieces together (**Léger–Mercier + Nes, `S3`**) did MAPE drop to **7.89%** and ±5 agreement jump to **59.6%**.

![Comparison of VO2max models by mean absolute error and Bland-Altman agreement width](../research/figures/vo2_model_comparison.svg)

### Why Ages `< 18` Stay Labeled “Exploratory”

Of **17** running tests in Dublin from runners under age 18, only **`n = 10`** cleared the submaximal stage gates:

| Subgroup | `n` | Bias | MAE | MAPE | 95% LoA | Within ±5 | Pearson `r` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Adults 18–29 | 85 | +1.66 | 5.62 | 8.35% | [−12.45, +15.76] | 52.9% | 0.557 |
| Adults 30–44 | 56 | +1.18 | 4.90 | 7.97% | [−11.33, +13.68] | 58.9% | 0.709 |
| Adults 45+ | **0** | — | — | — | — | — | — |
| **Teens `< 18` (excluded; exploratory)** | **10** (of 17) | −0.08 | **8.82** | **13.45%** | **[−21.59, +21.43]** | **30.0%** | **−0.651** |

Look at that trap: the teen **average error** was basically zero (`−0.08`) — yet **only 3 out of 10** landed within ±5 mL/kg/min, and the **95% error band spanned 43 mL/kg/min**! Ten tests cannot validate an adult formula for teenagers, so RunLab flags every under-18 estimate as **Teen Exploratory**.

Even among adults, M1 shows **bias inversion** across fitness thirds: it **overestimates** the lowest third (`< 61.5`, mean ref `57.52`) by **`+3.68`**, is closer in the middle third (`+2.06`), and **underestimates** the fittest third (`≥ 68.4`, mean ref `74.73`) by **`−1.34`**.

![Age-band error and bias inversion across adult fitness tertiles](../research/figures/age_fitness_stratification.svg)

> **Why this matters / How to explain this in a BME interview:**
> “In a multi-stage physiological model, improving one sub-equation can actually make the final answer *worse* if two opposite biases were secretly cancelling each other out. Decomposing the pipeline into stage economy and HRmax exposed that compensating error — so instead of blindly swapping parts, we matched unbiased economy (Léger–Mercier) with higher HRmax (Nes) on flat runs and kept teens flagged Exploratory because `n = 10` with MAE `8.82` can’t justify adult claims.”

---

## 3. The Machine Learning Trap We Caught & Rejected

When we ran a fair **5-fold subject-grouped cross-validation** (keeping all repeat tests from the same proxy runner together in the same fold so the model couldn’t memorize a person), **machine learning crushed the leaderboard**:

| Model (Same `n = 141`, 5-Fold Subject-Grouped CV) | OOF MAE (mL/kg/min) | OOF MAPE | 95% LoA Width | Within ±5 | Verdict |
| --- | ---: | ---: | ---: | ---: | --- |
| **`M7b` Ridge (Full Apple Health features)** | **4.57** | **6.94%** | **23.05** | **63.8%** | **REJECTED** |
| **`M7` Ridge Control (`M1` output only)** | 4.81 | 7.36% | 24.92 | 62.4% | **REJECTED** |
| **`M7a` Ridge (Minimal Watch + Treadmill)** | 4.93 | 7.54% | 25.56 | 58.9% | **REJECTED** |
| **`M1` Mechanistic (ACSM + OLS + Tanaka)** | 5.33 | 8.20% | 26.91 | 55.3% | **KEPT** |

At first glance, dropping MAE from **5.33 → 4.57 mL/kg/min** looks like a slam-dunk headline for a college application (“I used ML to beat classical physiology by 14%!”).

**Except there was a massive catch.**

### The Plain-Language Analogy: Guessing Everyone’s Height at a Basketball Camp

Suppose you train an AI to predict adult height — using only data from a pro basketball camp where the average player is 6'7". On *other players at that same camp*, guessing closer to 6'7" cuts your average error dramatically!

Now take that exact same model into a normal high school hallway and scan a 5'5" student. Your model says: **“6'2"!”** It never lied on the test set — the test set just lived in the wrong universe. That failure is called **domain shift**.

### How Synthetic Recreational Probes Caught It Red-Handed

The Trinity College Dublin cohort is *extremely* fit — average lab VO₂peak is **65.68 mL/kg/min** (roughly competitive endurance-athlete territory). Regular recreational runners often fall around 38–50 mL/kg/min. So we built **synthetic probe profiles** representing runners outside Dublin’s elite bubble and compared what Ridge predicted versus mechanistic `M1`:

| Synthetic Profile (`M1` Baseline VO₂) | `M7a` Minimal Ridge | `M7b` Full Ridge | Inflation vs. `M1` |
| --- | ---: | ---: | ---: |
| Recreational beginner (`38.0`) | `50.32` | `47.29` | **+12.32** (`M7a`) / **+9.29** (`M7b`) |
| Recreational novice (`45.0`) | `54.60` | `57.21` | **+9.60** (`M7a`) / **+12.21** (`M7b`) |
| Trained amateur (`55.0`) | `60.31` | `62.71` | +5.31 (`M7a`) / +7.71 (`M7b`) |
| Dublin-mean trained (`67.0`) | `65.94` | `67.69` | −1.06 (`M7a`) / +0.69 (`M7b`) |

Look at that table. Ridge wasn’t discovering deeper physiology — **it was shrinking every runner toward ~65.7 mL/kg/min** (even `M7` control, which only received `M1` as input, jumped a 38.0 beginner up to `48.28`!). Put that in a consumer app and a beginner runner gets told they’re `+9` to `+12 mL/kg/min` fitter than the physics supports.

> *Caveat:* These synthetic probes compare *models against each other*; they cannot measure real recreational error without real recreational lab VO₂ tests.

> **Why this matters / How to explain this in a BME interview:**
> “Our Ridge regression model actually beat mechanistic physics on 5-fold subject-grouped CV (`4.57` vs `5.33` MAE). A naive engineer would have shipped it. Instead, we ran domain-shift probes because Dublin’s cohort averages `65.7 mL/kg/min` — and caught **+9 to +12 mL/kg/min** upward inflation on recreational profiles. Rejecting a flashier ML model for an honest, interpretable mechanistic model is real biomedical engineering.”

---

## 4. Wrist Optical Heart Rate Noise & Cadence Lock

Dublin used research-grade **Cosmed radio-telemetry HR** (chest-strap electrical sensing). An Apple Watch SE uses **optical photoplethysmography (PPG)** — shining LEDs into wrist skin to detect tiny pulses in blood flow. When your arm swings steadily, the LED can accidentally lock onto your *stride rhythm* instead of your heartbeat: **cadence lock**.

We couldn’t tell how often a real Watch SE makes that mistake without hardware logs, so we asked a different, testable question: **“If a runner’s wrist HR gets noisy — or one stage jumps ±10 bpm from cadence lock — how badly does our math blow up?”**

### The 50-Trial Monte Carlo Noise Experiment

Using `seed = 20261230` (`50 trials × 141 eligible tests`), we added random Gaussian HR noise (`σ = 0, 2, 4, 6 bpm`) and also tested a second regime where **one random eligible stage was shifted by `±10 bpm`** (50/50 chance of up or down):

| Noise Regime | `M1` Classic OLS MAE | `M4` Huber IRLS MAE | `M5` Empirical Bayes MAE | Rejected/Unstable (`M1` / `M4` / `M5`) |
| --- | ---: | ---: | ---: | --- |
| Clean (`σ = 0`, no spike) | 5.33 | 5.34 | **5.27** | 0.0% / 0.0% / 0.0% |
| `σ = 6 bpm` only | 6.63 | 6.63 | **5.34** | 0.33% / 0.35% / 0.0% |
| **`±10 bpm` outlier only (`σ = 0`)** | 6.57 | **6.48** | **5.36** | 0.0% / 0.0% / 0.0% |
| **`σ = 6 bpm` + `±10 bpm` outlier** | **7.22** | **7.27** (worse!) | **5.42** | 1.11% / 1.08% / 0.0% |

![Monte Carlo optical HR noise robustness comparing OLS, Huber IRLS, and Empirical Bayes](../research/figures/optical_hr_noise_robustness.svg)

### Why Huber IRLS Barely Helped: *Leverage Masking*

**Huber IRLS** (`M4`) is the textbook trick for ignoring outliers: points far from the fitted line get down-weighted so they can’t wreck the fit. So why did it move MAE from **6.57 to only 6.48** with a huge ±10 bpm glitch — and actually do *slightly worse* at `σ = 6 bpm` (`7.27` vs `7.22`)?

**Plain-language analogy (the seesaw):** Picture **three dots** in a row forming a line. Now grab the rightmost dot and shove it sideways by 10 bpm. Because it sits at the end of the seesaw, it has huge **leverage** — it *pulls the fitted line right toward itself*. Now when Huber checks “how far is this dot from the line?”, the bad dot *looks completely normal* because it bent the line to match its own lie! Engineers call that **leverage masking**. With only 3–4 stages, there aren’t enough honest votes to outvote one bad endpoint.

### What RunLab Actually Does Instead

- **Empirical Bayes slope shrinkage (`M5`)** stabilized the slope (`5.36 → 5.42` MAE, `0.0%` rejected) by gently pulling wildly steep/flat slopes toward a sensible physiological slope prior (with **no** elite VO₂ intercept). Still, any population prior carries its own assumptions.
- **In [`VO2MaxEstimator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/VO2MaxEstimator.swift):**
  1. **Longitudinal multi-session pooling** (`estimateLongitudinal`, default 28-day window) groups comparable workloads across *multiple* runs so one glitchy Watch reading gets averaged down by real runs.
  2. **Leave-one-out outlier screening** (`screenOpticalHROutlier`) — when you have **≥ 4 stages**, it temporarily drops each stage one at a time, fits the remaining line, and removes *at most one* glaring outlier (`|residual| > 4.5 mL/kg/min` AND `> 3.0 × median(|remaining residuals|)`) — **only if** dropping it still leaves ≥ 3 stages, ≥ 20 bpm HR span, and a positive slope.
  3. **Single-run dynamic kinetics fallback** (`estimateSingleRun`, `vo2_dynamic_kinetics_v3`) applies weighted median + Huber reweighting across *hundreds* of 1-second aerobic samples (where leverage masking can’t happen because `n ≥ 180`!).

> **Why this matters / How to explain this in a BME interview:**
> “Textbook robust regression (Huber IRLS) sounds great on paper, but our 50-trial Monte Carlo test exposed why it fails on 3–4 stage runs: *leverage masking* lets an endpoint cadence-lock spike bend the line toward itself. That pushed us toward multi-session pooling, leave-one-out screening on ≥ 4 stages, and testing random noise vs. systematic bias separately — because pooling averages out random glitches, though a consistently biased sensor will still fool every run.”

---

## 5. Uphill Running Physics & Decoupled Race Predictions

### Minetti (2002): Why Averaging Grades Fails

Running uphill costs disproportionately more energy per metre than running flat, while running gently downhill saves *some* energy (not all of it — your quads still brake!). In 2002, **Minetti et al.** measured metabolic running cost $C_r(i)$ across steep treadmill grades $i = \text{incline\%} / 100$ and fit a **5th-order polynomial**:

$$C_r(i) = 155.4\,i^5 - 30.4\,i^4 - 43.3\,i^3 + 46.3\,i^2 + 19.5\,i + 3.6 \quad [\text{J}\cdot\text{kg}^{-1}\cdot\text{m}^{-1}]$$

Flat ground ($i = 0$) costs **$3.6\;\text{J/kg/m}$**. RunLab clamps fractional grade to $[-0.15, +0.30]$ and floors the dimensionless cost ratio at `0.70`:

$$r(i) = \max\!\left(0.70,\; \frac{C_r(i)}{3.6}\right), \qquad t_{\text{flat}} = \sum \frac{\Delta t}{r(i)}$$

Here is the intuition behind dividing by $r(i)$ (implemented in [`FlatEquivalentPaceEngine.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/FlatEquivalentPaceEngine.swift)): **at constant metabolic power (same energy per second), flat running moves faster than uphill running.** At `+4%` incline, `r = 1.2365` — so spending `360 s` climbing 1 km at 6:00/km burns energy at a pace that would finish a *flat* 1 km in **`360 / 1.2365 = 291.2 s`** (`4:51/km`)! That’s why uphill segments shrink flat-equivalent time ($t_{\text{flat}}$) and speed up flat-equivalent pace ($v_{\text{flat}} = d / t_{\text{flat}}$).

#### Worked Rolling 5K Example (All 5 km run at 6:00/km = 360 s/km; illustrative downhill)

| Segment | Actual Time | Minetti $C_r(i)$ | Cost Ratio $r(i)$ | Flat-Equivalent Time ($\Delta t / r$) |
| --- | ---: | ---: | ---: | ---: |
| 2 km flat (0%) | 720.0 s | 3.6000 | 1.0000 | 720.0 s |
| 1 km uphill (+4%) | 360.0 s | 4.4512 | 1.2365 | 291.2 s |
| 1 km downhill (−2%) | 360.0 s | 3.2289 | 0.8969 | 401.4 s |
| 1 km flat (0%) | 360.0 s | 3.6000 | 1.0000 | 360.0 s |
| **Total (5 km)** | **1,800.0 s (30:00)** | — | — | **1,772.5 s (~29:33)** |

Look! Even though `+4%` and `−2%` have a positive average grade of **`+0.4%`**, summing segment-by-segment preserves the curve’s asymmetry. And RunLab’s strict rule: **incline must be explicitly measured for ≥ 80% of moving time** (or supplied as a manual console average / Watch treadmill elevation). **RunLab never silently fakes missing incline as `0%`.**

### Decoupled Race Predictions (Riegel, 1981)

Most running apps chain predictions together: *HR → VO₂ max → race time*. That’s dangerous — a ±5–12 mL/kg/min VO₂ max error would silently corrupt every race prediction!

[`RaceTimePredictor.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/RaceTimePredictor.swift) **architecturally decouples** race times from VO₂ max. It grabs your best eligible sustained effort from the last **56 days** (`≥ 12 min`, `≥ 2 km`, `≥ 70%` HR coverage, `65%–100%` of assumed HRmax), uses **flat-equivalent time** when full grade exists, and applies **Riegel’s power law**:

$$T_2 = \frac{T_1}{1 + \text{reserve}} \left(\frac{D_2}{D_1}\right)^{k}, \qquad \text{reserve} = \min\!\big(0.10,\; \max(0,\; 0.94 - \text{effort}) \times 0.35\big)$$

- **`k = 1.06`** for 1 Mile, 5K, and 10K.
- **`k = 1.08`** for Half Marathon (reflecting steeper endurance decay in recreational runners, Vickers & Vertosick 2016).
- **10% cap on reserve scaling:** Keeps an easy jog from claiming an absurd marathon prediction.

#### Worked Riegel Example (30:00 5K Anchor)

- **At hard race effort (`effort ≥ 0.94`, `reserve = 0%`):**
  - Predicted **10K:** `30 × (10 / 5)^1.06 = 62.55 min` → **`1:02:33`**
  - Predicted **Half Marathon:** `30 × (21.0975 / 5)^1.08 = 142.04 min` → **`2:22:02`**
- **At submaximal steady effort (`effort = 0.80`):**
  - `reserve = min(0.10, (0.94 − 0.80) × 0.35) = 0.049` (**4.90%**) → effective 5K base `30 / 1.049 = 28.60 min`.
- **At easy threshold (`effort = 0.65`):**
  - Uncapped formula gives `0.1015` (10.15%) → **clamped to `10.00%`**.

> **Why this matters / How to explain this in a BME interview:**
> “Two runners with the exact same VO₂ max can finish a 5K minutes apart because of running economy. By anchoring Riegel directly to observed flat-equivalent pace — and strictly decoupling it from VO₂ max — we prevent VO₂ estimation errors from propagating downstream. Plus, refusing to assume `0%` when incline is missing avoids silently underestimating hilly treadmill work.”

---

## 6. Experimental Lactate Threshold (`HRDP`)

Your **lactate threshold** is roughly the fastest pace you can hold before lactic acid (blood lactate) starts piling up faster than your body can clear it. Gold-standard testing pricks your finger at the end of every treadmill stage to measure capillary blood lactate in mmol/L.

Can we spot that threshold *without drawing blood*, just by looking for a downward bend (deflection point) in the **Heart Rate vs. Speed** curve? That’s called the **Heart Rate Deflection Point (`HRDP`)** — sometimes known as the Conconi shortcut.

Because Trinity College Dublin `Sheet2` actually measured fingertip blood lactate (`Bla`) at minute 2 of each 3-minute stage, we tested **two zero-lactate HR-only estimators** across **281 tests** (`≥ 5` strictly increasing stages) against **three real blood lactate references**:

- **OBLA 4.0 mmol/L** (`n = 275`): Fixed 4.0 mmol/L crossing.
- **Modified Dmax** (`n = 281`): Geometric curve landmark (Bishop et al., 1998).
- **Lab `Tlac`** (`n = 277`): Dublin’s own segmental-regression breakpoint (Raleigh et al., 2018; **median `Tlac` occurred at `93.2%` of observed HRmax**!).

[`LactateThresholdEstimator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/LactateThresholdEstimator.swift) fits a continuous **two-segment hinge regression** ($\text{HR}(s) = a + b_1 s + (b_2 - b_1)\max(0, s - c)$) and requires at least a **15% SSE reduction** over a straight line. On Dublin’s interior-knot benchmark, HRDP detected a downward bend in **`256 / 281` (`91.1%`)** tests — and `25` showed none at all.

| Estimator vs. Blood Lactate Reference | `n` | Speed Bias (km/h) | Speed MAE (km/h) | Speed 95% LoA | Speed `r` | HR Bias (bpm) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **HRDP vs. OBLA 4.0 mmol/L** | 251 | **−2.23** | 2.28 | [−5.25, +0.79] | **0.824** | −12.3 |
| **HRDP vs. Modified Dmax** | 256 | **−1.56** | 1.76 | [−4.61, +1.49] | **0.820** | −8.7 |
| **HRDP vs. Lab `Tlac`** | 254 | **−1.23** | 1.58 | [−4.31, +1.86] | **0.815** | −6.3 |
| **85% Tanaka proxy vs. OBLA 4.0** | 273 | **−3.47** | 3.47 | [−5.66, −1.29] | **0.877** | −23.4 |
| **85% Tanaka proxy vs. Modified Dmax** | 279 | −2.79 | 2.79 | [−4.94, −0.63] | 0.882 | −19.7 |
| **85% Tanaka proxy vs. Lab `Tlac`** | 275 | −2.48 | 2.49 | [−4.67, −0.29] | 0.879 | −17.4 |

![HRDP speed error distributions against three blood lactate references](../research/figures/lactate_threshold_benchmark.svg)

### Why High Correlation (`r ≈ 0.82`) Does NOT Mean Accurate!

Imagine subtracting **2.0 km/h** from every single runner’s real threshold speed:
- Runner A true `16 km/h` → predicted `14 km/h`
- Runner B true `14 km/h` → predicted `12 km/h`
- Runner C true `12 km/h` → predicted `10 km/h`

**What is Pearson `r` between true and predicted?** Literally **`1.000` (perfect!)** — *and every single runner gets the wrong number by 2 km/h!*

Faster athletes simply hit *all* physiological landmarks at higher speeds, inflating correlation across a mixed cohort. That’s why the 85% Tanaka rule scored an even higher **`r = 0.88`** while missing OBLA 4.0 by **`−3.47 km/h` (`−23.4 bpm`)**! RunLab keeps HRDP strictly labeled **Experimental** and never builds training zones from it.

> **Why this matters / How to explain this in a BME interview:**
> “Many student projects only report correlation `r` and declare victory. On `n = 281` blood-lactate tests, our HR deflection point hit `r ≈ 0.82` — yet Bland–Altman analysis revealed systematic underestimation of `−1.2` to `−2.2 km/h` and ~9% non-detection. Publishing a negative validation result and fencing the feature off as Experimental is real scientific rigor.”

---

## 7. Real-World Sensor & Signal Processing Engineering

Lab spreadsheets are clean. Real consumer hardware (Apple Watch + iOS HealthKit + archived/private Bluetooth treadmill telemetry) is *messy*. Here are the six hardest real-world signal problems RunLab solved in production code:

### 7.1 HealthKit `HKQuantitySeriesSample` Compaction & Unpacking

When Apple Health stores dense or older workout data (Apple compacts older high-frequency series — commonly beyond ~90 days — into multi-entry container objects), a normal `HKSampleQuery` returns **one summary object with `sample.count > 1`** instead of hundreds of individual timestamps. If you only map `HKSampleQuery` results directly, older workouts silently lose their fine-grained curves!

- **Fix in [`HealthKitService.swift`](../RunLab/Services/HealthKitService.swift):** Keep direct readings where `count == 1`, collect every `count > 1` UUID into `seriesIDs`, and unpack every nested timestamped entry with `HKQuantitySeriesSampleQueryDescriptor(..., options: [.includeSample])`. RunLab does this for **heart rate** *and* all interval series (**distance**, **steps**, **running speed**, **stride length**, and **ground contact time**).

### 7.2 Whole-Second ISO8601 Quantization Noise on ~2.56 s Watch Intervals

[`LocalSessionStore.swift`](../Packages/RunLabCore/Sources/RunLabCore/Storage/LocalSessionStore.swift) originally encoded timestamps with Swift’s default `.iso8601` strategy — **whole-second precision** (fractional seconds got truncated; current builds encode fractional seconds while decoding both formats). When an Apple Watch emits high-frequency step or distance intervals roughly **~2.56 seconds** wide, rounding `start` and `end` to whole seconds turns the denominator into either **2 s** or **3 s**!

Watch what happens to **7 steps** recorded in **2.56 seconds** (true cadence **`164.1 spm`**):
- Rounded to **`dt = 2 s`** → `7 / 2 × 60 =` **`210.0 spm`** (+28% error!)
- Rounded to **`dt = 3 s`** → `7 / 3 × 60 =` **`140.0 spm`** (−14.7% error!)
- That’s a wild **70 spm swing** on a rock-steady run — pure quantization noise!

Now pool **10 intervals (~25.6 s, 73 steps, true `171.1 spm`)**:
- Rounded total span lands between **25–27 s** → **`162.2–175.2 spm`** (~5× tighter!).

- **Fix in [`SynchronizedChartsView.swift`](../RunLab/Views/Workouts/SynchronizedChartsView.swift):**
  - `watchCadenceSamples` detects fine intervals (`medianDuration < 10.0 s`) and computes cadence over a **26.0 s active rolling window** (`minSpan = 14.0 s`).
  - `watchSpeedSamples` detects fine distance intervals (`medianDuration < 6.0 s`) and computes speed over a **14.0 s active rolling window** (`minSpan = 6.0 s`).
  - Both **break cleanly at pauses and gaps `≥ 10.0 s`**, so smoothing never smears stopped time into running speed.

### 7.3 Adaptive Range-Capsule Binning & Sampling Cadence (Nyquist Intuition)

Drawing 600 jittery dots on a 350-point phone screen creates visual mush — while aggressive curve fitting invents fake wiggles between samples. In [`SynchronizedChartsView.swift`](../RunLab/Views/Workouts/SynchronizedChartsView.swift), `TelemetryTrack` uses **`maxTargetBins = 80`** slim columns, capped adaptively by each channel’s real non-paused median sample spacing (`minBinWidth = max(1.0, medianSpacing × 1.15)`, `effectiveBins = min(80, max(12, floor(totalDuration / minBinWidth)))`):

- On a **35-minute Watch run** (`2,100 s`) with ~5 s HR samples (`minBinWidth ≈ 5.75 s`), `2,100 / 5.75 ≈ 365` → capped cleanly at **80 slim columns** (`2.3 pt` wide, `~26.3 s` / ~5 HR readings per column). Each column renders as an Apple-Fitness-style **range capsule** (`low...high`), with mild trimming (`trim = 1` when `smooth && count ≥ 6`) and midpoint bridging between **adjacent active columns only** so climbs look cohesive while real pauses stay blank.
- On a **4-minute Watch run** (`240 s`) with ~5 s HR samples, forcing 80 bins would shrink each bin to `3.0 s` — *shorter* than the Watch’s 5 s sampling interval, creating alternating empty comb gaps! Applying the **Nyquist–Shannon intuition** (don’t bin finer than your sensor actually fires), `effectiveBins` automatically steps down to **`41` columns** (`~5.8 s` wide, `3.2 pt` capsules) so every active bin catches real samples without fabricating phantom values — while a 4-minute 1 Hz Bluetooth treadmill speed channel (`minBinWidth ≈ 1.15 s`) still gets the full **80 slim columns**.

### 7.4 Watch-First Single-Source Deduplication

Suppose your Apple Watch records **160 steps** and your pocketed iPhone records **154 steps** during the same minute. Naive summing reports **314 steps/min** — superhuman nonsense!

- **Fix in [`SourceDeduplicator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Health/SourceDeduplicator.swift):** Never sum across devices. Pick **one** defensible source in strict priority order:
  1. Exact **Watch** source matching the workout’s own bundle ID (`isWatch == true`).
  2. Best-coverage **Watch** source (`isWatch == true`).
  3. Best-coverage single non-Watch fallback.
- For heart rate, `deduplicateHeartRateSamples` drops physiologically impossible values (`< 25` or `> 240 bpm`) and breaks exact-timestamp ties in favor of the Watch.

### 7.5 Apple Fitness Pause Semantics (Active Time vs. Wall-Clock Timeline)

A workout actually lives on **two clocks**:
- **Wall-clock (elapsed) timeline** — Shows the whole story from Start to Finish, *including* a 3-minute water break so the break stays visible on the chart.
- **Active moving time** — Excludes the union of recorded Watch `.pause` and `.motionPaused` windows (and drives pace, active duration, and splits).

Notice the subtle distinction enforced by [`HealthKitService.swift`](../RunLab/Services/HealthKitService.swift) and [`SplitCalculator.swift`](../Packages/RunLabCore/Sources/RunLabCore/Analytics/SplitCalculator.swift):
- **Recorded Watch pauses** get labeled **Paused** and excluded from active duration.
- **Treadmill Bluetooth dropouts** reduce coverage instead of getting labeled Paused — because the runner may have kept running while the radio dropped!
- **One-minute Cardio Recovery** displays Apple’s single positive workout-linked `heartRateRecoveryOneMinute` sample (referenced to *peak* exercise HR), never guessed by subtracting two post-workout dots.

### 7.6 Bluetooth FTMS (`0x1826` / `0x2ACC` / `0x2ACD`) Binary Protocol Quirks

Bluetooth treadmills broadcast raw little-endian bytes under **Fitness Machine Service (`0x1826`)**, reporting capabilities on **`0x2ACC`** and streaming live data on **`0x2ACD`**. RunLab **never** writes to the **Fitness Machine Control Point (`0x2AD9`)** — the console stays safely in charge of the belt.

`FTMSParser.swift` (archived at git tag `pre-bluetooth-removal`) handles several classic embedded-systems gotchas:

| FTMS Quirk | What It Does | Why Naive Parsers Break |
| --- | --- | --- |
| **Inverted Bit 0 (“More Data”)** | Every other flag bit = `1` means field *present*. **Bit 0 = `0`** means speed *present*; **Bit 0 = `1`** means **skip speed**! | Reading speed on a continuation packet shifts every remaining byte and turns distance into gibberish |
| **`uint24` Distance** | 3-byte little-endian integer (metres) | Most languages only have `uint16` / `uint32` helpers |
| **`sint16` + `0x7FFF` Sentinel** | Incline & ramp angle are signed 16-bit ints scaled by `10`; **`0x7FFF` (`Int16.max`) means *missing*** | Reading `0x7FFF` literally reports **`3,276.7%` incline**! |
| **16-bit Pace Ambiguity** | Spec uses 8-bit pace, but some treadmills emit 16-bit pace | `FTMSParser` checks remaining byte length against suffix size and warns when decoding 16-bit pace |
| **Split Packets (`0.4 s` merge)** | `FTMSSessionAssembler.swift` (archived at `pre-bluetooth-removal`) joins complementary frames within `0.4 s` with no overlapping fields | Treating continuation frames as full samples creates half-empty rows |
| **Counter Resets & Dropouts** | Detects > 5 m backward jumps (confirming resets past 20 m before adding offset); integrates speed via trapezoid rule *only* when distance is missing and `dt ≤ 5 s` | A console reset would look like running backwards; bridging a dropout fabricates fake distance |

**Try decoding two real-format packets right now:**
- **`00 00 E8 03`** → Flags `0x0000` (Bit 0 is `0`, so speed IS present) → `0x03E8 = 1,000` → `1,000 / 360 = 2.78 m/s` (**10.0 km/h**).
- **`0D 00 DC 05 00 FF 7F 00 00`** → Flags `0x000D` (Bits 0, 2, 3 set → *skip* speed, read `uint24` distance `0x0005DC` = **1,500 m**, read `sint16` incline `0x7FFF` = **`nil` / missing**, ramp angle = **`0.0°`**).

> **Why this matters / How to explain this in a BME interview:**
> “Real biomedical engineering isn’t just equations — it’s wrestling with messy sensors: unpacking compacted HealthKit series, noticing that whole-second ISO8601 rounding causes a 70 spm jitter on 2.56 s Watch intervals, respecting sampling cadence on charts, preventing Watch+iPhone double counting, and decoding little-endian Bluetooth packets with inverted flag bits and `0x7FFF` missing-data sentinels.”

---

## 8. Hardware Validation Roadmap & 30-Second Interview Points

Everything above is **software-verified** (`Packages/RunLabCore` runs `179 tests in 23 suites`, including a 3-hour end-to-end stress test, concurrent actor storage stress tests, and 13 Python-to-Swift `< 1e-6` numerical parity vectors; 500-payload FTMS fuzzing ran in the archived `pre-bluetooth-removal` build) and **computationally benchmarked** on open lab data. **Physical consumer-hardware validation is the next phase** — never overclaim it as already finished!

### Next Phase: Live Hardware Pilot

Follow [`DeviceVerificationChecklist.md`](DeviceVerificationChecklist.md) with an iPhone 15, Apple Watch SE, and BowFlex T6:

1. **60-Second BowFlex T6 BLE Probe:** Via the archived `pre-bluetooth-removal` build or private `RunLabPersonal` (`research/Recorder/`), confirm frame/firmware, live `0x2ACC` feature flags, and actual `0x2ACD` delivery (`speed`, `incline`, `distance`, `elapsedTime`) — capabilities alone don’t guarantee delivery! Export raw JSONL logs if anything looks weird.
2. **3× Easy / 3× Fast Repeatability Pilot:** Alternate **3 easy** and **3 faster** steady runs across **6 separate days** on the same machine, same duration, same grade, and same Watch placement (logging fan use, rail touch, pauses, calibration). **Each day = 1 independent observation** (don’t treat 1,000 telemetry rows from one run as 1,000 trials!). Compute `100 × (Watch − treadmill) / treadmill` and compare **faster mean minus easy mean** in percentage points.
3. **Ethics & Distribution:** Any future study involving friends or other minors needs school-mentor review, informed consent, and a distribution path (free 7-day signing vs. enrolled team/TestFlight).

### Five Crisp 30-Second BME Interview Talking Points

1. **Measurement Honesty Over Coaching Hype:**
   > “Apple Fitness skips indoor VO₂ max and Strava skips indoor race predictions. I built RunLab to show where each figure comes from (`Measured`, `Manual`, `Derived`, `Experimental`), withholds outputs when gates fail, and refuses to pretend Watch or treadmill distance is ground truth — reporting signed disagreement instead.”

2. **The Compensating Error Catch:**
   > “On 141 eligible adult lab tests from Trinity College Dublin (`doi:10.5281/zenodo.10841412`), Fox predicted peak HR *closer* to zero bias (`+0.62` vs `−2.40 bpm`), yet Tanaka beat Fox on VO₂ max MAE (`5.33` vs `5.89`). Why? ACSM overestimated running cost (`+3.96`), and Tanaka’s lower HRmax accidentally cancelled it. Pairing unbiased Léger–Mercier economy (`+0.09`) with Nes HRmax cut MAPE to `7.89%`.”

3. **Why I Rejected My Best Machine Learning Model:**
   > “Under 5-fold subject-grouped CV, Ridge regression beat physics (`4.57` vs `5.33` MAE). I still rejected it. Because Dublin averages `65.7 mL/kg/min`, synthetic recreational probes revealed **`+9` to `+12 mL/kg/min` domain-shift inflation** on beginners. Knowing *not* to ship a winning CV model is one of the best BME lessons I’ve learned.”

4. **Knowing When High `r` Lies (`HRDP` & Teens):**
   > “My blood-lactate validation (`n = 281`) caught a classic trap: heart-rate deflection correlated strongly (`r ≈ 0.82`), yet underestimated OBLA 4.0 by **`2.23 km/h`**, Modified Dmax by **`1.56 km/h`**, and lab `Tlac` by **`1.23 km/h`**. Same story for teens (`n = 10`): mean bias was `−0.08`, yet MAE hit `8.82`. Average error and `r` can both hide bad individual predictions.”

5. **Real Signal Engineering & Hardware Discipline:**
   > “Beyond modeling, I debugged real consumer telemetry: unpacking HealthKit `HKQuantitySeriesSample` containers, fixing a 70 spm cadence-scatter artifact caused by whole-second `.iso8601` rounding on ~2.56 s Watch intervals using a 26 s active rolling window, decoding Bluetooth FTMS (`0x1826`/`0x2ACD`) inverted flag bits and `0x7FFF` sentinels without writing to `0x2AD9` (now archived at `pre-bluetooth-removal`), and testing 500 fuzzed packets (archived build) plus 13 Python-to-Swift parity vectors.”

---

### Verified Sources & Reproducibility

- **Repo docs:** [Methods.md](Methods.md) · [PortfolioSummary.md](PortfolioSummary.md) · [ScienceWalkthrough.md](ScienceWalkthrough.md) · [DeviceVerificationChecklist.md](DeviceVerificationChecklist.md)
- **Key Swift files:** [VO2MaxEstimator.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/VO2MaxEstimator.swift) · [FlatEquivalentPaceEngine.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/FlatEquivalentPaceEngine.swift) · [RaceTimePredictor.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/RaceTimePredictor.swift) · [LactateThresholdEstimator.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/LactateThresholdEstimator.swift) · [SplitCalculator.swift](../Packages/RunLabCore/Sources/RunLabCore/Analytics/SplitCalculator.swift) · [SourceDeduplicator.swift](../Packages/RunLabCore/Sources/RunLabCore/Health/SourceDeduplicator.swift) · `FTMSParser.swift` & `FTMSSessionAssembler.swift` (archived at `pre-bluetooth-removal`) · [LocalSessionStore.swift](../Packages/RunLabCore/Sources/RunLabCore/Storage/LocalSessionStore.swift) · [HealthKitService.swift](../RunLab/Services/HealthKitService.swift) · [SynchronizedChartsView.swift](../RunLab/Views/Workouts/SynchronizedChartsView.swift)
- **Reproducible benchmarks:** [dublin_benchmark_summary.json](../research/dublin_benchmark_summary.json) · [vo2_model_exploration_summary.json](../research/vo2_model_exploration_summary.json) · [evaluate_dublin.py](../research/evaluate_dublin.py) · [explore_vo2_models.py](../research/explore_vo2_models.py) · [generate_figures.py](../research/generate_figures.py)
- **External lab dataset:** Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset, [`doi:10.5281/zenodo.10841412`](https://doi.org/10.5281/zenodo.10841412) (CC BY 4.0, Donne et al., 2024).
