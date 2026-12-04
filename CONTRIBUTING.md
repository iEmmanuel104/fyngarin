# Contributing

## Setup
```bash
brew install xcodegen
scripts/make-dev-cert.sh     # optional: stable local signing so permissions survive rebuilds
xcodegen generate            # creates Fyngarin.xcodeproj (not committed)
open Fyngarin.xcodeproj
```

## Layout
- `Sources/FyngarinCore` — the engine (Swift package): capture, lighting, tracking, gestures, mapping, commands, output.
- `Tests/FyngarinCoreTests` — unit and replay tests (`swift test`).
- `App/` — the macOS menu-bar app (AppKit + SwiftUI), built from `project.yml`.
- `scripts/` — build, install, release helpers. `docs/` — research, architecture, hardware, QA.

## Before you open a pull request
```bash
swift test
scripts/lint.sh
scripts/bundle.sh && build/Fyngarin.app/Contents/MacOS/Fyngarin --selftest
```
Gesture changes need a test in `GestureEngineTests` (synthetic hands) and, where possible, a replay fixture.
Keep the engine free of AppKit so it stays testable.
