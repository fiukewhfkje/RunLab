# Measurement and validation plan

## First experiment

How does Watch distance disagreement with the treadmill vary across easy and faster steady runs? Use existing comfortable workouts. Record calibration status, machine, pace, grade, pauses, fan, arm movement and rail use. Compare matched moving intervals only. If only totals exist, compare entire runs with matching boundaries. Do not assign a total to individual segments.

Start with three repeats at each of two familiar paces on different days where practical. Plot each run, report signed and absolute differences and show the spread within each pace. Define signed disagreement as 100 × (Watch distance − console distance) / console distance for positive console distance. A 4.8 km Watch run against 5.0 km on the console gives −4%. This small personal pilot describes repeatability and agreement only. Belt speed under load may differ from console settings. Neither source is a calibrated reference. Do not count thousands of samples from one run as independent trials.

Report a reproducible design decision, a failure case, the change made and a repeat test. A short methods report with a plot and limitations demonstrates more biomedical engineering judgment than a long feature list. Keep personal data private.

## Outputs and exclusions

- **Reported** — Watch HR, Watch distance and steps, treadmill speed, grade and distance. Preserve device provenance. Manual console entries stay labeled manual. None are laboratory measurements.
- **Derived** — Cadence = steps / active minutes. Mean step length = matched treadmill metres / steps. Require positive denominators, a single defensible step source and the same interval. Suppress when coalesced counts straddle boundaries. A step is one footfall. A full gait cycle has two steps.
- **Heart-rate drift proxy** — For an uninterrupted, user-confirmed constant speed and grade section after warm-up, compare equal halves. Use median HR within each 30-second bin, then the mean of valid bin medians per half. Report 100 × (late HR / early HR − 1). For 150 and 156 bpm this is +4%. Start with at least 20 minutes, 90% populated bins in each half and no empty consecutive bins. These are provisional software choices. Test sensitivity to bin width and exclusions. Reject changes in workload or uncertain coverage. HR alone cannot establish a fall in stroke volume. [Heat affects drift](https://pubmed.ncbi.nlm.nih.gov/32102057/), as can hydration and fatigue.
- **Efficiency proxy** — Matched metres per minute divided by average beats per minute yields metres per beat. Compare within one person at similar grade and effort. This is neither stroke volume nor metabolic running economy. Start trends with HR at a fixed workload. Separate outdoor records by terrain and conditions. Never treat an Apple outdoor estimate as laboratory truth.

## Why defer VO₂max

The [ACSM running equation and its evaluation](https://pmc.ncbi.nlm.nih.gov/articles/PMC10747607/) estimate gross oxygen demand at a workload. For steady running above roughly 134 m/min, use 3.5 + 0.2v + 0.9vg in mL/kg/min, with v in m/min and g as fractional grade. At 10 km/h and 1% grade, v = 166.67 and g = 0.01, giving about 38.3 mL/kg/min. This is predicted oxygen cost at that speed. It does not identify maximal capacity. Omit for missing incline, downhill, walking, transitions or nonsteady efforts. Never silently substitute zero grade.

Two possible research baselines have distinct assumptions.

1. [Multi-stage submaximal extrapolation](https://pubmed.ncbi.nlm.nih.gov/22262016/) relates steady HR to estimated stage costs and extrapolates to maximal HR. Errors in assumed maximal HR, linearity, running economy and wrist sensing compound. One evaluation found roughly 3% average overestimation but underestimation in 30% of observations. Small group bias can hide large individual errors.
2. [Single-stage treadmill jogging regression](https://pubmed.ncbi.nlm.nih.gov/8492693/) used 129 relatively fit participants aged 18–29 with specific speed and HR criteria. Applying it to arbitrary teen workouts exceeds that evidence.

Do not prompt maximal exercise, collect maximal effort data from classmates or publish a personal VO₂max score from these models. Keep experimental outputs out of HealthKit.

## Independent evaluation

[PhysioNet Málaga v1.0.0](https://physionet.org/content/treadmill-exercise-cardioresp/1.0.0/) lists 992 graded treadmill tests in 857 participants aged 10–63, with ECG HR, breath-by-breath gas exchange, body mass and speed. The [data agreement](https://physionet.org/content/treadmill-exercise-cardioresp/view-dua/1.0.0/) requires research-only use, current GCP training, no sharing of access and public code for associated publications. Confirm eligibility and license before use. No data downloaded or bundled.

The published columns omit incline. Verify protocol grade independently or skip grade-dependent validation. Ramps may lack steady stages. Check units, stage duration, age representation and exclusions first. If unsuitable, report that result. ECG and laboratory instruments cannot validate optical Watch HR or treadmill packet timing.

Predefine a reference such as highest valid 30-second mean relative oxygen uptake, labeled VO₂peak unless maximal criteria are verified. Only use eligible submaximal data available at prediction time. Never feed observed peak HR into a model intended to run without it. Group all tests from each person together when splitting development and held-out sets. Freeze methods before evaluation. Report participant counts, exclusion rate, mean absolute error, signed bias and agreement limits with participant-level uncertainty. Inspect error by age and fitness where supported. Correlation alone cannot establish agreement. A teen subgroup with sparse data stays exploratory. Budget several weeks separately for access and analysis, with no guarantee of a usable model.
