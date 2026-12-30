# RunLab TestFlight & Release Checklist

## Developer Tools & Onboarding Preview Gating
- **Current behavior:** `Settings → Developer → Preview Onboarding` is compiled inside `#if DEBUG` ([RootTabView.swift](../RunLab/Views/Root/RootTabView.swift)), so Release / TestFlight / App Store archives automatically hide it from all testers.
- **TestFlight requirement (Ashton only):** When shipping to TestFlight for friends, keep **Preview Onboarding** (and any future developer tools) unavailable to external/friend testers and accessible **only** to Ashton's own account/device:
  - **Option A (Simplest):** Keep `#if DEBUG` for Ashton's USB-installed build while distributing Release builds to TestFlight (friends never see Developer tools).
  - **Option B (Inside TestFlight):** If Ashton also runs the TestFlight build on his own phone and wants Preview Onboarding there without exposing it to friends, gate it either via an **Internal-only build configuration** (`INTERNAL_DEV_TOOLS` Swift flag uploaded only to Ashton's internal TestFlight group, omitted from external/friend builds) or via a **discreet developer unlock** (e.g. an unlisted toggle unlocked only on Ashton's device, never visible by default in Settings).
- **Important iOS HealthKit behavior:** iOS never re-shows Apple's real Health Access modal after the user has answered it once (unless the app is deleted & reinstalled or a brand-new HealthKit type is added). `OnboardingSheetView`'s preview mode detects `.shouldRequest` vs `.alreadyRequested` and displays `HealthAccessPreviewSheet` — an interactive replica listing the exact 1 Write + 10 Read HealthKit types and `Info.plist` descriptions from [HealthKitService.swift](../RunLab/Services/HealthKitService.swift).

## Pre-TestFlight Checks
1. Remove/verify personal signing overrides (`DEVELOPMENT_TEAM`) match the paid Apple Developer Program team before archiving.
2. Confirm `NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`, and `NSBluetoothAlwaysUsageDescription` accurately describe current read-only BLE + HealthKit behavior.
3. Verify on a fresh uninstall + reinstall that first-launch onboarding triggers Apple's real Health Access modal cleanly and syncs indoor workouts + outdoor VO₂ max history.
4. Keep `Preview Onboarding` / `Developer` section hidden from external TestFlight testers.
