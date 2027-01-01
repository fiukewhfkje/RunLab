# RunLab TestFlight Checklist

## Build Checks

Archive only the public RunLab.xcodeproj. RunLabPersonal.xcodeproj compiles in local T6 recording even when Standard is selected in Settings. Both builds use the same bundle ID so installing one replaces the other.

1. Run `swift test --package-path Packages/RunLabCore --jobs 2`.
2. Select the intended Apple Developer team locally and archive the **Release** scheme for iOS.
3. Run `python3 scripts/check-release.py "/path/to/RunLab.xcarchive/Products/Applications/RunLab.app"`. It checks the signature, HealthKit and background delivery entitlements, privacy strings and manifest, export compliance, absence of Bluetooth/personal-recorder markers, and known developer labels.
4. Validate the archive in Xcode Organizer. Confirm the bundle identifier, unique build number, distribution team, App Privacy disclosures, and tester group before uploading.

## Physical Device Checks Before Inviting Testers

- Confirm the **3-tab shell** (**Overview**, **Workouts**, **Progress**) launches with no Bluetooth prompt, no Capture/Treadmill tab, and no manual Watch/treadmill matching UI.
- On a clean test device, walk through read-only onboarding with limited read access, expand read access and refresh, and verify each workout appears once. Then log a first manual workout to verify the write-permission prompt appears only at save time.
- Save a Watch workout containing a pause while RunLab is in the background. Confirm delivery after unlock and via **Settings → Sync Now**, and compare active time and pause placement against Apple Fitness.
- Verify manual console entry (standalone workout logging and editing incline/notes on a Watch run) persists across relaunch with manual provenance intact.
- On an upgraded store containing treadmill sessions saved prior to `pre-bluetooth-removal`, confirm legacy sessions decode and display with their original traces and provenance.
- Inspect a mile/km split across a pause and confirm missing segments stay marked and a distance total alone produces no splits.
- With a disposable test workout, verify local deletion survives sync and relaunch. Confirm **Restore Hidden Workouts** reimports accessible Health records only (not deleted local treadmill traces, manual entries, or notes).

- Confirm personal recorder controls and onboarding previews are absent in Release, including at large Dynamic Type sizes.

## January 1 beta audit

A clean simulator build opened onboarding and the iOS Health sheet with 13 read topics. The system read sheet's bottom button was partly clipped on iOS 27 in the simulator. After selecting only Workouts, the app opened Overview. Saving a 1-mile, 12-minute manual run opened a separate two-topic write sheet. Denial left the workout visible locally. No real Health data was used. An earlier simulator build crashed during onboarding while its source was changing. The clean build with native icon sizing launched twice.

A follow-up audit pass the same day shipped:
- Dynamic running oxygen cost switched to Léger–Mercier flat + smooth `terrain` uphill/downhill transition (`vo2_dynamic_kinetics_v4` / `vo2_steady_hrr_v3`); `grade ≤ 1.5%` and `≤ 5%` sensitivity gate retained after synthetic simulation (`1,073` dynamic runs, [Methods](Methods.md), [InclineEvidence](InclineEvidence.md)).
- HealthKit/store concurrency hardening: per-`syncID` coalescing for manual saves, `HKError.errorNoData` handling on deletion, `realDataRevision` reload retry protection, `didHide` delete-failure rollback guard, deferred-read restore guard, `realSessions` isolation, and consistent `.failed` auth state.
- UI/UX & accessibility fixes across 9 views (including `RunShareCardView` scaling below `422 pt`, onboarding error scroll/VoiceOver announcement, Settings connect loading/dismiss guard, manual save `Cancel` lock, and Dynamic Type stacking) plus dark-mode `heartRate` pill contrast (`4.65:1`).
- Biomechanics partial-coverage fix: cadence uses covered step duration and step length requires `≥ 95%` aligned coverage.

Before inviting testers, check these paths on a clean physical test device. Avoid replacing the personal recorder without a backup.

- Decline read access. If the request fails, verify the error scrolls into view and choose **Continue Without Importing**, relaunch, then connect through Settings (confirm loading/dismiss guard).
- Check that Apple's buttons fit. Allow write access to both types and verify one saved workout with the right distance in Health. Repeat after denying one type, restoring permission and choosing **Save to Apple Health** on the local workout. Confirm one copy after relaunch and sync.
- Run the physical checks above and validate a distribution archive under the intended team. No TestFlight submission has been made by this audit.
