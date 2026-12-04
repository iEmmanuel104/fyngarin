# Fyngarin — Architecture

Everything is a command. Gestures, voice, the assistant and external callers all produce `Command`s, and one executor
carries them out. This is the "one core" idea from the JARVIS roadmap, built natively for macOS.

```
 Camera (built-in / iPhone / USB) ─► LumaSampler ─► LightingAnalyzer ─► FrameEnhancer ─► VisionHandTracker
   AVFoundation, Center Stage off       64×36 grid      5 states +           Core Image,       21 joints × 2 hands
   30 or 60 fps, FrameScheduler         hysteresis      EdgeLight (opt-in)   poor light only   (Neural Engine, ~3 ms)
                                                                                   │ mirrored
                                                                                   ▼
                                                     GestureEngine ── pinch tap / hold / drag, scroll, two-hand zoom,
                                                     (One Euro)       swipes, palm hold, fist (clutch or bindable)
                                                                                   │ GestureEvent (camera space)
                                                                                   ▼
 Mic ─► push-to-talk (⌃⌥Space) ─► SpeechTranscriber or VoiceStudio* ─► VoiceGrammar ─┐
 Mic ─► wake word ─► SpeechTranscriber ─────────────────────────────────┘
                                                                    │ unknown     │
                                                                    ▼             │
                                                    Assistant (Foundation Models: │
                                                    Apple on-device or Claude) ── tools
                                                                                  │
 fyngarin:// URL scheme (safe subset) ───────────────────────────────────────────┤
                                                                                  ▼
                        ScreenMapper (per camera × display) ─► CommandRouter (BindingSet: preset + per-app)
                                                                                  │ Command
                                                                                  ▼
                        CommandExecutor ─► PointerOutput (CursorSmoother @ display refresh, 60/120 Hz)
                                       ─► EventInjector (CGEvent mouse / scroll / keys, tagged, rate-limited)
                                       ─► CommandHost (app: media keys, open app/URL, Shortcuts, speech, Fyngarin actions)
```

\* VoiceStudio is an optional, separately installed app (AGPL-3.0). Fyngarin calls its local API on
`127.0.0.1:3900`: live recognition over `WS /v1/audio/transcriptions/stream` (16 kHz Int16 PCM) and streamed speech
from `POST /v1/audio/speech` (24 kHz Int16 PCM, played as it arrives). Replies are spoken by VoiceStudio or
`AVSpeechSynthesizer`. Every VoiceStudio path falls back to Apple's speech: when it isn't reachable (detected in
~10 ms), when no audio arrives within 6 s, or when recognition fails after you spoke, in which case the captured
audio is re-recognized on device so you don't have to repeat yourself.

## Modules
| Module | Contents |
|---|---|
| `FyngarinCore` (Swift package) | Model, Capture (CameraManager, video effects), Lighting, Tracking, Filtering, Gestures, Mapping, Devices (DisplayProfile/DisplayTarget), Commands (Command, bindings, presets, router, executor, KeyComboParser, URLCommand), Output (EventInjector, CursorSmoother, PointerOutput), Voice (VoiceGrammar), Pipeline (TrackingPipeline, FrameScheduler), Recording (SessionRecorder, ClipRecorder, VideoReplay), Log |
| `FyngarinVoice` (Swift package) | SpeechListener / TranscriptionSession (SpeechAnalyzer), WakeWordDetector, Assistant + tools, KeychainStore, VoiceStudio (client, live transcriber, streamed speaker, PCM player) |
| `App/` (Xcode, from `project.yml`) | AppCoordinator, AppModel, AppSettings (versioned), VoiceStudioBridge (start, speak with fallback, status), StatusMenu, HUDPanel / EdgeLight, VoiceController / VoiceHUD, Settings (SwiftUI), Onboarding, Calibration, Debug view, Target test, SystemHost, Updater (Sparkle), hotkeys, SelfTest modes |

## Threads
- **Camera queue:** pipeline → router → executor (pointer targets, clicks, keys).
- **Main thread:** display link tick (smoothed pointer at the display's refresh, HUD, stuck-button watchdog), UI,
  AppKit command host, voice controller.
- **Shared state:** behind locks (`Shared` in the coordinator, `PointerOutput`, `EventInjector`, `CommandExecutor`).

## Gesture state machine
```
 hovering ──pinch<enter──► pinchPending ──moved>slop (drag on)──► dragging ──release──► hovering   [down…drag…up]
    │                         │  │ held ≥ 0.6 s                                         [pinchHold binding]
    │                         │  └──────────────► longPressed ──release──► hovering
    │                         └──release──► hovering                                    [pinchTap binding]
    ├──two-finger ×2 frames──► scrolling ──3 frames off──► hovering                     [scroll + momentum]
    ├──both hands pinched──► zooming ──a hand opens──► hovering (await release)          [zoom ±1 per 18 %]
    ├──open palm fast flick──► swipe ←→↑↓ (when bound)        open palm still 1 s ──► palmHold (when bound)
    └──fist 1 s──► clutch (pause/resume) or fistHold binding
 no hand > lostGrace → idle (drag ends with up) · keyboard/trackpad → suppressed · paused → only fist works
```

## Safety
- Event posting needs Accessibility. Every event is tagged, so Fyngarin ignores its own input.
- Clicks are rate-limited to 8/s. The watchdog releases a held button if frames stall for more than 250 ms.
- Fyngarin pauses on lock, sleep, screen saver and user switch. The kill switch is ⌃⌥⌘F.
- Voice and the assistant confirm risky commands (typing, Shortcuts, ⌘Q/⌘W/⌘⌫) and never type into secure fields.
- The URL scheme only accepts Fyngarin and system/media actions.

## Settings
- `AppSettings` is versioned. v1→v2 turned the Edge Light off. v2→v3 added bindings, sensitivity and the display
  target, and keyed calibrations per camera × display.
- Unreadable settings are kept aside and replaced with defaults.

## Testing
See [QA.md](QA.md). Unit tests cover the engine with synthetic hands. Self-test modes (`--selftest`, `--voicetest`,
`--soak`, `--replay`) exercise the real frameworks. Camera fixtures (`Tests/Fixtures`) replay real clips through the
real pipeline.

## Next
- Phase 5 (on-glass touch): mirror clip + `TouchModeDetector`, emitting the same `GestureEvent`s.
- Phase 6 (hardware): see [HARDWARE.md](HARDWARE.md).
- App Intents (Shortcuts/Siri) and a local MCP server for a JARVIS core.
