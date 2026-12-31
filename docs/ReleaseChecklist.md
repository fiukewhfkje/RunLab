# RunLab TestFlight checklist

## Build checks

Use a personal Debug build for Preview Onboarding and BLE Diagnostics, including treadmill replay. Release omits these controls for everyone, including the developer. Preview choices are simulated. Only the system Health Access sheet can change real permissions.

1. Run `swift test --package-path Packages/RunLabCore --jobs 2`.
2. Select the intended Apple Developer team locally and archive the Release scheme for iOS.
3. Run `python3 scripts/check-release.py "/path/to/RunLab.xcarchive/Products/Applications/RunLab.app"`. It checks the signature, HealthKit and background delivery entitlements, privacy strings and known developer labels. The Debug build should fail the label check.
4. Validate the archive in Xcode Organizer. Confirm the bundle identifier, unique build number, distribution team, privacy disclosures and tester group before uploading. A locally signed Release build alone does not verify distribution.

## Physical device checks before inviting testers

- Use a clean test device for onboarding. Try limited Health access, then expanded access. Check that the same workout appears once after refreshing.
- Save a Watch workout with a pause while RunLab is in the background. Check delivery after the phone unlocks, then try Sync Now. Compare active time and the pause against Fitness.
- Check a known treadmill distance and grade. Inspect a mile and a kilometer split across a pause. Verify missing segments stay marked and a total alone produces no splits.
- With a disposable test workout, verify local deletion survives sync and relaunch. Restore Hidden Workouts imports accessible Health records. It cannot recover deleted local treadmill traces or manual notes.
- On a test account, check denied Cardio Fitness write access, restore access, retry the export and check for a single sample in Health. Verify developer controls are absent in Release, including at large text sizes.
