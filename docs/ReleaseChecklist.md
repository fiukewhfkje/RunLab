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
