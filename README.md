# Steady Up

A local-first **iPhone strength tracker** built for consistency and steady, form-first progress. You log weight, reps, tempo, and difficulty per set; a rule-based engine drives conservative "double progression" so the weight only goes up when your form has earned it.

SwiftUI + SwiftData, iOS 17+. No accounts, no ads, no AI — your data stays on your device (iCloud-sync-ready) and is fully exportable.

## Features

- Structured routines with a preloaded exercise library and weekly template
- Per-set logging: weight, reps, tempo, difficulty rating
- Rule-based **progression engine** (tempo gate + consolidation before any weight increase)
- **Guided sets** — a beep timer paces you through each rep with the screen off
- **Live Activity / Dynamic Island** for the active workout
- **HealthKit**: saves strength workouts to your rings; reads Apple Watch heart rate
- Swift Charts progress, full history, and export + local backup

## Screenshots

<p align="center">
  <img src="docs/screenshots/01-today.png" width="270" alt="Today's workout plan">
  &nbsp;&nbsp;
  <img src="docs/screenshots/02-progress.png" width="270" alt="Progress charts">
</p>

## Build

Uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) — the `.xcodeproj` is generated, not committed.

```bash
brew install xcodegen
xcodegen generate
open WorkoutTracker.xcodeproj   # internal target name — see note below
```

Set your own signing team in Xcode (**Signing & Capabilities → Team**) on both the `WorkoutTracker` and `WorkitWidgets` targets, then build. If installing to a physical device, also change `bundleIdPrefix` in `project.yml` (and regenerate) to a bundle identifier prefix unique to your Apple Developer account. Requires iOS 17+.

> **Note on naming:** the app is **Steady Up** everywhere you see it, but the Xcode targets, module, and bundle id keep their original internal names (`WorkoutTracker` / `WorkitWidgets`, `com.pargee.WorkoutTracker`). That's deliberate — the bundle id is tied to existing on-device training history, and changing it would orphan that data.

## Support

Like this project? [Toss me a tip over at Ko-fi](https://ko-fi.com/pargee) — any support is appreciated! ☕

## License

[AGPL-3.0](LICENSE) © 2026 Pargee. Free to use, modify, and self-host; derivative or hosted versions must also be open-sourced under the AGPL.
