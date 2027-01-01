# RunLab iPhone & Apple Watch Verification Checklist

Use an unlocked iPhone and paired Apple Watch to verify the **Apple Health-first** 3-tab app (**Overview**, **Workouts**, **Progress**). The old Bluetooth FTMS probe and manual Watch-to-treadmill matching checks are archived at git tag `pre-bluetooth-removal`.

## 1. Install & Launch

- [ ] Open [RunLab.xcodeproj](../RunLab.xcodeproj) in Xcode, select the **RunLab** target → **Signing & Capabilities**.
- [ ] Enable automatic signing with your team and a unique bundle ID. Keep **HealthKit**, background delivery, and [RunLab.entitlements](../RunLab/RunLab.entitlements) intact.
- [ ] Run on your paired iPhone (**⌘R**). Confirm the app launches cleanly into onboarding (or the 3-tab shell if already onboarded).
- [ ] Confirm **no Bluetooth permission prompt** appears and no **Treadmill / Capture** tab or **Match with Watch / Match with Treadmill** action is present.

## 2. Apple Health Onboarding

- [ ] On a fresh install, tap **Connect Apple Health** and verify the system Health sheet lists read types only (no write permissions during onboarding).
- [ ] On an empty Health account, check that completing onboarding leads to an empty history without a permission error. With reads denied, use **Open Apple Health**, grant workout reads and return. Confirm available workouts appear without a relaunch.
- [ ] On your first standalone manual workout save, confirm the system Health write sheet requests only Workouts and Walking + Running Distance. Test denying writes (verify **Saved in RunLab Only** with **Open Health** recovery), then granting both. Log disposable indoor and outdoor entries. Verify each appears once after sync and relaunch. Check distance and location in Health. Test both deletion choices and verify only **Delete from RunLab & Health** removes the Health workout and its distance.
- [ ] Test **limited Health access** first, then expand access in Apple Health and tap **Settings → Sync Now**. Confirm each workout appears once (no Watch/iPhone duplicates).

## 3. Background Delivery, Pauses & Sync

- [ ] Record or save a short Watch workout containing a pause while RunLab is in the background.
- [ ] Unlock the phone, open RunLab, and verify the workout appears (or arrives via **Settings → Sync Now**). Check **Settings → Last Sync** updates.
- [ ] Compare elapsed time, active time, and pause placement against Apple Fitness.

## 4. Workouts, Manual Console & Legacy Sessions

- [ ] In **Workouts**, confirm the activity filter and calendar view work when multiple workout types exist.
- [ ] Open a run and drag across the chart; confirm HR and available speed/grade curves share one time cursor and preserve gaps without fabricating missing incline as `0%`.
- [ ] Check mile/km splits across a pause. Confirm a distance total alone produces no fabricated split series.
- [ ] Tap **Log Workout** (manual console entry) and save a treadmill entry with console distance, duration, grade, and notes. Verify it is labeled **Manual** and persists after relaunch.
- [ ] Open an imported Watch run, add/edit incline or console notes via **Add Incline** / **Edit Run**, and confirm manual edits stay distinguished from Watch data.
- [ ] If testing on an upgrade device with treadmill sessions saved prior to `pre-bluetooth-removal`, confirm legacy sessions still open with their original timestamps, telemetry, provenance labels, and any previously saved match metadata.

## 5. Overview, Progress & Comparisons

- [ ] In **Overview**, check the all-time distance summary, recent workouts, running filter (**All** / **Indoor** / **Outdoor**), and decoupled indoor race predictions (when eligible).
- [ ] In **Progress**, switch between **Trends** and **PRs**. Confirm VO₂ max displays one chronological history combining Apple Health and eligible RunLab indoor estimates, and that one-minute recovery appears only when enough runs in the filter have readings.
- [ ] Tap **Compare Runs** (from **Progress** or a run's menu), pick two runs, inspect overlays, and swap A/B. A nonzero signed difference should reverse sign.

## 6. Local Deletion, Restore & Exports

- [ ] On a disposable test workout, delete it inside RunLab. Verify it stays gone after **Sync Now** and relaunch, and remains untouched in Apple Health.
- [ ] Tap **Settings → Storage → Restore Hidden Workouts** and confirm accessible Apple Health workouts reimport. Confirm the UI makes clear that deleted local treadmill traces, manual entries, and notes cannot be restored from Apple Health.
- [ ] Export a workout **CSV** and open **Share Card**; cancel sharing and confirm no crash or stray sensitive metadata appears.

**Record the outcome** — Build ___ · Health permissions verified ___ · No BT prompt/UI ___ · Pause/sync match Fitness ___ · Manual console & legacy session check ___ · Delete & restore verified ___ · Notes ___

A passing device check confirms app behavior and data flow. It does not validate the physiological accuracy of experimental indoor estimates against laboratory testing.
