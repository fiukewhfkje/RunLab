# RunLab

A private iPhone project for comparing Apple Watch indoor runs with treadmill records. The first research question is how consistently Watch distance agrees with the console across speeds, and whether that disagreement changes the interpretation of a workout.

**Status** — Feasibility study and buildable SwiftUI shell only. No permissions, network calls, data collection, signing team or analytics yet.

Open RunLab.xcodeproj in Xcode. The iPhone target uses Swift 6 and iOS 17+. Select your own team and an available bundle ID before device testing. The checked-in project builds without extra dependencies. If changing target settings, edit project.yml and regenerate with XcodeGen 2.46 using `xcodegen generate`.

- [Feasibility, device checks and roadmap](docs/Feasibility.md)
- [Proposed architecture and data handling](docs/Architecture.md)
- [Scientific methods and validation](docs/Methods.md)

First milestone — take one already completed run from HealthKit to a heart-rate chart with a manually entered console distance. Separately verify live Bluetooth support before building a recorder. Keep private records outside Git.
