# RunLab TestFlight Checklist

## Build Checks

Use a personal Debug build for **Preview Onboarding**. Release builds omit developer preview controls for everyone, including the developer. Preview choices are simulated; only the system Health access sheet changes real permissions.

Live Bluetooth FTMS acquisition and manual matching UI have been removed (archived at git tag `pre-bluetooth-removal`).

1. Run `swift test --package-path Packages/RunLabCore --jobs 2`.
2. Select the intended Apple Developer team locally and archive the **Release** scheme for iOS.
3. Run `python3 scripts/check-release.py "/path/to/RunLab.xcarchive/Products/Applications/RunLab.app"`. It checks the signature, HealthKit and background delivery entitlements, privacy strings, and known developer labels. The Debug build should fail the developer-label check.
4. Validate the archive in Xcode Organizer. Confirm the bundle identifier, unique build number, distribution team, App Privacy disclosures, and tester group before uploading.

## Physical Device Checks Before Inviting Testers

- Confirm the **3-tab shell** (**Overview**, **Workouts**, **Progress**) launches with no Bluetooth prompt, no Capture/Treadmill tab, and no manual Watch/treadmill matching UI.
- On a clean test device, walk through onboarding with limited Health access, then expand access and refresh. Verify each workout appears once.
- Save a Watch workout containing a pause while RunLab is in the background. Confirm delivery after unlock and via **Settings → Sync Now**, and compare active time and pause placement against Apple Fitness.
- Verify manual console entry (standalone workout logging and editing incline/notes on a Watch run) persists across relaunch with manual provenance intact.
- On an upgraded store containing pre-`pre-bluetooth-removal` treadmill sessions, confirm legacy sessions decode and display with their original traces and provenance.
- Inspect a mile/km split across a pause and confirm missing segments stay marked and a distance total alone produces no splits.
- With a disposable test workout, verify local deletion survives sync and relaunch. Confirm **Restore Hidden Workouts** reimports accessible Health records only (not deleted local treadmill traces, manual entries, or notes).
- On a test account, verify **Sync Indoor VO₂ to Health** while off, denied, and after enabling Cardio Fitness write access + **Retry VO₂ Export**; confirm a single Health sample is written for an eligible indoor run.
- Confirm Debug-only controls (`Preview Onboarding`) are absent in Release, including at large Dynamic Type sizes.
