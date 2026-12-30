# Feasibility and roadmap

Research reviewed December 29, 2026. Proceed with post-run analysis. Live Watch streaming and estimating maximal oxygen uptake would each add a separate project.

## Verify the actual devices first

1. Read the model on the frame label without recording the serial number. The [BowFlex T6](https://www.bowflex.com/products/t6-treadmill) has Quick Dial controls and [explicit FTMS support](https://help.bowflex.com/hc/en-us/articles/53711182655380-BowFlex-T6-Treadmill-General-Information). The [European T6 disclosure](https://www.johnsonfitness-shop.eu/assets/img/T6-EU-DA-vernetzte-Produkte_DE_EN_FR_NE.pdf) lists distance but does not establish speed and incline availability on this particular unit. The older [BXT6 manual](https://download.bowflex.com/supportdocs/AM_OM/Bowflex/BFX.BXT6.BXT028.AM.OM.global.EN.pdf) shows a different button console and app connectivity. Treat standard telemetry on that model as unknown.
2. Close other connected fitness apps. With a BLE inspector on the phone, check both idle and active workout modes. Discover services after connecting even if the advertisement omits them. Look for [Fitness Machine Service](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/) 0x1826, feature flags 0x2ACC and Treadmill Data notifications 0x2ACD. Subscribe only. Never issue belt or incline commands. Audio pairing alone proves nothing.
3. Have a helper record console readings during ordinary use. Check two steady speeds, a grade change, pause, resume and disconnect. Compare timestamps, units, changing fields and cumulative distance against the console. Repeat after reconnecting. Record which fields actually work. If speed alone works, integrate only contiguous intervals and label the result derived. If no usable data arrive, use manual totals and user-marked steady sections. Do not spend break decoding a proprietary protocol.
4. Identify the SE generation and installed OS. Record Indoor Run with Apple's Workout app. Confirm heart-rate samples, timestamps, distance, pauses and step coverage on the paired iPhone after sync. [Watch calibration](https://support.apple.com/en-us/105048) matters for indoor pace and distance. Heart rate is an optical sensor estimate. Apple documents [SE stride samples](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/runningstridelength) for outdoor runs. Do not depend on indoor stride, ground contact time or vertical oscillation. [Apple cardio fitness](https://support.apple.com/en-us/108790) excludes indoor workouts and currently lists classifications for ages 18+. A missing score must be acceptable.

## Budget in focused hours

Planning estimates for one student using coding assistance, with working Xcode, real devices and time for repeated runs. These are cumulative and exclude enrollment, review queues and scientific validation.

| Milestone | Hours | Done when |
| --- | ---: | --- |
| Hardware and signing check | 2–5 | BLE fields documented and a signed phone build can query a saved workout |
| Winter break minimum | 10–18 | Select one run, chart HR with gaps, enter console total, compare distances and export CSV |
| Connected prototype | 20–35 | Capture foreground FTMS, review time overlap, replay a dropout, compute one eligible steady section |
| Private beta | 45–80 | Repeated imports, missing permissions, interrupted capture, deletion, export, accessible labels, device tests, privacy disclosures and beta submission are covered |

At two hours a day for a week, aim for the manual version. At five hours a week the beta is roughly 9–16 weeks. Defer automatic background capture, trends, watchOS, write-back and prediction. AI can speed up code and fixtures. It cannot supply runs, fix firmware or establish measurement validity.

## Distribution and open decisions

[Free personal signing](https://developer.apple.com/support/compare-memberships/) has seven-day profiles and capability limits. Check HealthKit provisioning immediately. [Program enrollment](https://developer.apple.com/help/account/membership/program-enrollment) generally costs US$99/year and requires legal majority for individual enrollment. If underage, arrange an eligible adult account holder or an enrolled school team before promising distribution. Never share credentials. For 10–15 friends use an invitation-only external [TestFlight group](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/). Expect first-build review and 90-day build expiry. Local analysis needs no paid API or server. Apple still handles beta distribution and can receive beta diagnostics.

Resolve the exact treadmill and firmware, SE generation, HealthKit sample coverage, signing team, available break hours and whether testers have compatible machines. Keep a manual mode for everyone. Ask testers for usability feedback only. Before collecting participant data for research, get guidance from a school mentor on review, consent and protections for minors. See [Apple guidelines §5.1.3](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research).
