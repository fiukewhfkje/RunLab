# Ashton’s 15-minute RunLab device check

Have your unlocked iPhone 15, paired Apple Watch SE, Mac and BowFlex T6 ready. Start with the belt stopped. The clock assumes Xcode is installed and signing, device pairing and Health sync don’t need extra setup.

## 0:00–3:00 · Install on the phone

- [ ] Open [RunLab.xcodeproj](../RunLab.xcodeproj) in Xcode. Select the blue **RunLab** project → **RunLab** app target → **Signing & Capabilities**.
- [ ] Enable automatic signing, select your **Personal Team**, and use a unique bundle ID such as `com.yourname.RunLab.private1`. Keep **HealthKit** and [RunLab.entitlements](../RunLab/RunLab.entitlements) intact with `com.apple.developer.healthkit` set to true.
- [ ] Choose **RunLab** and your **iPhone 15** as the destination. Press **⌘R**. Complete any device trust or Developer Mode prompts. Confirm the app launches on the phone.
- [ ] If provisioning rejects HealthKit, record the exact error. Use a team that supports the capability before testing Health. Keep the entitlement in place. See [signing notes](Feasibility.md).

## 3:00–6:00 · Try the 14 synthetic runs

- [ ] **0–45 s** — Choose **Explore 14-Run Demo Mode** or switch on **Settings → Enable Demo Mode**. Open **Workouts → Rolling Hills 5K**. Drag across a chart. Check that HR, speed and incline follow the same time cursor.
- [ ] **45–80 s** — Tap **Inspect Custom Segment → Middle 50%**. Move a boundary. Check that duration, distance and signal coverage update.
- [ ] **80–105 s** — Open **… → Share Summary Card → Share PNG Summary**. Check the demo label and cancel the share sheet.
- [ ] **105–145 s** — In **Lab**, tap the opposing arrows for **Compare Runs**. Pick two different runs, check the HR overlay, then swap A and B. A nonzero signed difference should reverse.
- [ ] **145–180 s** — Open **Lab → Bench** for Dublin validation. In **Optical Wrist-HR Noise Robustness**, switch **Gaussian Only** to **+ ±10 bpm Outlier**. Look for higher M1 error at zero Gaussian noise.

## 6:00–7:00 · Switch to real, read-only Health data

- [ ] Turn **Settings → Enable Demo Mode** off. Check that the synthetic banner and demo workouts disappear.
- [ ] Under **Apple Health**, tap **Request Read Access**. Verify **zero write toggles** in the iOS permission sheet. If a write request appears, cancel and record it. Allow reads for workouts, HR, walking/running distance and steps. Review other requested reads individually.
- [ ] If already authorized, review RunLab’s access in Health and tap **Sync Now**. Missing workouts may mean delayed sync or limited read access.

## 7:00–8:00 · 60-second BowFlex T6 BLE probe

- [ ] **0–20 s** — Confirm the frame says **T6**. Close competing fitness apps. In **Capture**, allow Bluetooth, tap **Scan**, then **Connect** to the T6. Check that the scan also lists devices without FTMS advertisements. Likely treadmill names should sort first. A name alone cannot confirm support for treadmill data.
- [ ] **20–40 s** — Open **Capture → BLE Probe**. Leave replay off. Check for Fitness Machine Service `0x1826`. Note what `0x2ACC` advertises for distance, incline and elapsed time. A missing feature read is unknown.
- [ ] **40–60 s** — Check **Live Raw Frame Log** for fresh `0x2ACD` notifications. If idle frames are absent, recheck during the active test with a helper. Compare actual speed, grade and distance fields with the console. Capabilities alone don’t prove delivery.
- [ ] For unexpected values, missing fields or parser warnings, tap **Export Raw BLE Log** before clearing or disconnecting. Save privately and note the console state and units. If the control is absent, record the build and warning text. If no usable telemetry arrives, use **Manual Log** and mark BLE unverified.

## 8:00–15:00 · Record 3–5 minutes and match

- [ ] Mount the phone with RunLab in the foreground and screen awake. Start **Indoor Run** in Watch Workout and **Capture → Start Recording** as close together as possible. Use the console for belt controls. Have a helper observe the phone while you move.
- [ ] At a familiar easy pace, check that frames advance and distance increases. Finish with the belt stopped. End and save the Watch workout and tap **Stop & Save** in RunLab. Note console time, distance and units.
- [ ] Tap **Sync Now** after the Watch syncs. In **Workouts**, open the capture → **… → Match with Watch** (or the Watch run → **Match with Treadmill**). Select the same run, check overlap, pauses and start/end differences, then **Confirm Match**. Leave the offset at zero unless you know the clocks differed.
- [ ] Check the matched workout’s distances. Verify `100 × (Watch − treadmill) / treadmill`. For example, 0.48 versus 0.50 km gives **−4%**. If coverage differs, record the gap and leave agreement unavailable. **Lab → Agree** needs two distinct matched runs for the summary.

**Record the outcome** — Build ___ · Health read only ___ · T6 features ___ · live fields ___ · Watch ___ km · treadmill ___ km · disagreement ___% · issue/log location ___

A successful short test verifies the recording path. It won’t establish device accuracy or qualify every physiology estimate. Continue with the [six-run study](ScienceWalkthrough.md#5-your-first-real-world-bme-experiment).
