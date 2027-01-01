# RunLab TestFlight Submission Kit

Use this copy-paste reference when creating the external email-only TestFlight beta in App Store Connect (archive only the public `RunLab.xcodeproj`, never `RunLabPersonal.xcodeproj`).

## Beta Information

- **App Name:** RunLab
- **Version / Build:** `0.2.0` (`2`) — bump `CURRENT_PROJECT_VERSION` before each new upload
- **Bundle ID:** `com.ashtonchang.RunLab`
- **Export Compliance:** `ITSAppUsesNonExemptEncryption = NO` (standard HTTPS / system frameworks only; no custom encryption)
- **Distribution:** Invite-only email external TestFlight group (no public invitation link)

## Beta App Description

RunLab analyzes your Apple Watch runs and walks directly on your iPhone using Apple Health—both indoors and outdoors. It combines workouts, heart rate, pauses, splits, running metrics, and cardio fitness history into unified charts, run comparisons, trends, and personal records. You can also log manual treadmill or outdoor runs/walks (which save automatically to Apple Health once write access is allowed) and add console distance, incline and notes to imported Watch treadmill runs. All data stays on your device with no account or cloud backend.

Indoor VO₂ max depends on treadmill measurements and heart rate. A Watch-only workout can still show pace, splits and heart rate.

## What to Test

1. Connect Apple Health on launch (read-only permission sheet) and verify existing Apple Watch runs and walks import once with no duplicates.
2. Check **Overview**, **Workouts**, and **Progress**—including switching between **Imperial | Metric** in **Settings**.
3. Open a workout with pauses and compare elapsed time, active time, pause placement, and mile/km splits against Apple Fitness.
4. Open **Progress → Compare Runs**, compare two runs, and try swapping A/B.
5. Tap **Log Workout** to save a disposable manual run or walk: verify the Apple Health write prompt appears on the first standalone manual save, allowing it saves to Health automatically, and denying it keeps the workout in RunLab with an **Open Health** option. After granting access, retry from the saved workout’s **Save to Apple Health** menu and verify one copy.
6. Test adding console distance and incline to an imported Watch indoor run and deleting a disposable test workout (both **RunLab only** and **RunLab & Health** choices).

## Beta App Review Notes

RunLab is a privacy-focused, on-device running and walking analysis app powered by Apple HealthKit. No account, login, or external server is required.

- **HealthKit Read Access (Onboarding):** Requested upfront so users can import and analyze their Apple Watch workouts, heart rate, cardio recovery, active/resting energy, distance, steps, running metrics, date of birth, and cardio fitness locally on their iPhone.
- **HealthKit Write Access (On-Demand):** Requested only when a user saves their first standalone manual run or walk. RunLab requests write access solely for Workouts and Walking + Running Distance. Users who only analyze Apple Watch workouts never see a write-permission prompt, and declining write access keeps manual workouts stored locally in RunLab.
- **No Bluetooth / Research Hardware:** This consumer build contains no CoreBluetooth framework, Bluetooth permissions, or treadmill-recording features.
- **Indoor estimates.** Verify a Watch-only run has no calculated VO₂ max. Adding console distance and incline should enable flat pace without enabling VO₂ max.

*(If testing on a simulator or device without workout history, RunLab still loads cleanly into an empty state and allows manual workout entry.)*

## App Privacy Questionnaire Answers

- **Data Collection:** **No, we do not collect data from this app.**
  - RunLab has no backend server, analytics SDK, ad SDK, crash reporter, or account system.
  - All Apple Health data and local workout logs stay strictly on the user's device.
  - Required-reason APIs declared in [PrivacyInfo.xcprivacy](../RunLab/PrivacyInfo.xcprivacy): `UserDefaults` (`CA92.1`) and `FileTimestamp` (`C617.1`).
- **HealthKit Policy Check:** No HealthKit data is sold, shared with third parties, or used for advertising or marketing.

## Before Uploading

See [ReleaseChecklist.md](ReleaseChecklist.md) and run:

1. `swift test --package-path Packages/RunLabCore --jobs 2`
2. Archive `RunLab.xcodeproj` (**Release**, iOS) with your Apple Developer team selected.
3. `python3 scripts/check-release.py "/path/to/RunLab.xcarchive/Products/Applications/RunLab.app"`
4. Validate in Xcode Organizer, verify `ITSAppUsesNonExemptEncryption` is `NO` in the archive's `Info.plist`, then upload.
