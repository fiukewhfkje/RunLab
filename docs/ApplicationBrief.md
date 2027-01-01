# RunLab application writing brief

Ashton built an iPhone prototype for indoor running. The public build reads Apple Health workouts. A separate private build records treadmill Bluetooth data for experiments. Keep personal health measurements, identity, and workout logs out of public writing unless Ashton chooses to share them.

## How it works

Imagine two runners moving at the same speed up the same hill. One runner's heart is working closer to its maximum. RunLab uses that difference as a clue about aerobic fitness. It estimates how much oxygen the pace and slope demand, then uses how far heart rate has risen from resting toward maximum to estimate the runner's capacity. Both the oxygen cost and the heart rate relationship can be wrong.

The dynamic model (`vo2_dynamic_kinetics_v4`, or `vo2_steady_hrr_v3` for totals-only replay) estimates running oxygen cost using the Léger–Mercier flat equation with a smooth uphill/downhill terrain transition into Minetti scaling, lets oxygen demand catch up gradually after a speed change, skips warmup and gives less weight to abrupt changes and unusual readings. A synchronized belt recording with well-separated ascending stages can use a different progressive-stage method (ACSM equation) that fits a line through stage heart rates and estimated oxygen costs. RunLab picks one result.

Imagine climbing 10 meters in a kilometer. That could be a gentle 1% hill throughout or a short 10% hill followed by flat running. Total climb alone cannot recover the sequence. For eligible GymKit runs RunLab tries the average hill and flat ground. If they differ by more than 5% or average incline exceeds 1.5%, it withholds the estimate. Published evidence confirms there is no universal "5% rule" ([InclineEvidence](InclineEvidence.md)), and synthetic sensitivity simulations (1,073 dynamic runs) showed `≤ 1.5%` and `≤ 5%` kept all passing cases within 5% of an oracle time-resolved grade estimate while guarding against unrecorded hills and steeper walking costs ([Methods](Methods.md)). These limits screen fragile guesses. They cannot establish physiological accuracy. Missing ascent, inadequate heart rate or speed coverage, and Watch-only distance also block the estimate. Manual totals can support flat pace.

## Evidence and limits

- One paired hardware experiment exposed a large, speed-dependent disagreement between Watch and console. Neither was independently calibrated. A single distance multiplier helped some intervals and hurt others. No personal correction was shipped.
- Two prior GymKit runs were replayed in software across model versions: both passed under ACSM, and after switching the dynamic model to Léger–Mercier + terrain one moved just past the 5% sensitivity cutoff and was withheld while the flatter run remained eligible. A walk and a Watch-only recording were rejected. This establishes software behavior only.
- Paired Watch vs. treadmill testing also illustrated **canceling error**: missing incline pulls estimates downward while Watch distance overestimation pushes them upward, so an inaccurate Watch-only estimate can look deceptively plausible on a hilly run by accident (keep personal distances and heart-rate logs private).
- The public Dublin archive contained 284 treadmill tests. The stage baseline averaged 5.33 points of absolute error on 141 eligible adult tests. The [dynamic replay](../research/README.md#dynamic-replay) used simulated heart-rate histories. In a simulated replay of 141 adult tests with heart rate held constant within each stage, switching to Léger–Mercier reduced average absolute error from 7.83 to 5.97 points; independent treadmill datasets ([research](../research/README.md)) favored Léger–Mercier on flat running and Minetti scaling on steep grades. Because the dynamic model uses simulated HR histories and remains unvalidated against lab gas exchange with inclines, no lab accuracy claim is justified for real GymKit runs, teenagers, or personal accuracy.
- Ashton directed the project, tested hardware and made design decisions with AI coding assistance. Describe the role accurately. Avoid claims of clinical validation, automatic correction of every Watch, recruiting lab participants, release or user counts without new evidence.

## Why RunLab withholds Watch-only indoor estimates

Some third-party apps still estimate indoor VO₂ max from Watch-only runs using wrist speed, optional single-number distance calibration, and closed-source formulas, and may export those estimates into Apple Health. Watch-only estimation is not impossible — on a flat belt at a familiar calibrated pace it can produce a rough trend — but it trades away reliability for coverage: wrist speed error changes with pace, incline is completely unobserved, and users cannot inspect the assumptions. RunLab instead uses open equations, keeps experimental estimates out of Apple Health, and hides the number whenever missing belt speed or incline makes the estimate too fragile (showing a short plain-language reason behind `ⓘ` rather than bluffing). In writing, frame this as a principled engineering tradeoff rather than claiming other apps fabricate data or that RunLab is clinically validated.

## Possible activity description

Built an iOS app to estimate indoor running fitness, tested Watch and treadmill disagreement, and used public lab data to evaluate when estimates fail.

## Strongest technical stories to pull from

1. **Two distances on one run:** discovering speed-dependent Watch vs. treadmill disagreement and refusing to ship a single calibration multiplier.
2. **Smooth crossfade across terrain (`3%–8.75%`):** blending Léger–Mercier (flat) into Minetti (steep uphill/downhill) continuously after checking independent treadmill datasets.
3. **Catching the ML trap & compensating error:** on 284 Dublin lab tests ([PortfolioSummary](PortfolioSummary.md)), Ridge regression beat physics models in cross-validation yet badly inflated synthetic recreational runners due to elite cohort shift, while ACSM + Tanaka masked economy error.
4. **Leverage masking & negative lactate result:** Huber IRLS failed on 3–4 stage runs because an endpoint outlier bent the line toward itself; HR-only lactate threshold correlated strongly (`r ≈ 0.82`) yet systematically underestimated OBLA 4.0 by `~2.2 km/h`, so it stayed experimental.
5. **Honest omission over fake precision:** separating the public Health-only app from the private Bluetooth recorder, never writing guesses into Apple Health, and explaining skipped runs cleanly behind `ⓘ` (plus fixed partial step-coverage cadence bias and birthday age rollover).

## Essay angle

A single run produced two distances. The interesting choice was deciding when the app had enough evidence to show a number. Explain one decision that changed after testing, using Ashton's own recollection. For implementation and research details see [Methods](Methods.md) and [dataset review](DynamicDatasets.md).
