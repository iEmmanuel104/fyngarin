# Fyngarin QA

Automated checks run on every change. The manual checklist runs before each release, on real hardware.

## Automated
| Check | Command | Gate |
|---|---|---|
| Unit tests: gestures, filters, mapping, lighting, bindings, router, executor, displays, voice grammar, wake phrase, replay | `swift test` | all pass |
| Runtime self-test: Vision, Core Image, cameras, Accessibility | `Fyngarin --selftest` | PASS |
| Voice: synthesized speech → on-device recognition → grammar; on-device assistant tool call | `Fyngarin --voicetest` | PASS |
| Soak: full pipeline at 30 fps with scripted gestures, event posting off | `Fyngarin --soak 600` | memory growth < 20 MB |
| Camera replay fixtures | `scripts/replay-tests.sh` | every `.expect.json` met |
| Lint | `scripts/lint.sh` | clean |

## Results log
| Date | Build | Check | Result |
|---|---|---|---|
| 2026-11-30 | 0.2.0 dev | `swift test` | 70 tests (66 engine + 4 voice), 0 failures |
| 2026-11-30 | 0.2.0 dev | `--selftest` | PASS; Vision ≈2.5–3.4 ms/frame at 720p (M5) |
| 2026-11-30 | 0.2.0 dev | `--voicetest` | PASS; "Hey Jarvis, open Safari." → open Safari, 0.9 s incl. synthesis. On-device assistant picked open_app("Notes") in 3.0 s |
| 2026-11-30 | 0.2.0 | `scripts/release.sh 0.2.0` | DMG built (3.2 MB), checksum valid, app inside passes `--selftest`; notarization skipped (no Developer ID yet) |
| 2026-11-30 | 0.3.0 dev | `--voicetest` with VoiceStudio 0.5.7 running | PASS. Fallback detection 0.01 s. VoiceStudio API reached (voicestudio.speech.v1); TTS and STT skipped until the OmniVoice licence is accepted and an STT model is downloaded in VoiceStudio |
| 2026-11-30 | 0.2.0 | `--soak 600` | PASS: 18,000 frames / 18,000 commands; memory 32–56 MB with no upward trend (end 36.7 MB vs 53.3 MB baseline); pipeline avg 4.1 ms, one 101 ms peak while other tests ran |

## Manual release checklist
Run on the MacBook Pro (built-in 120 Hz XDR), with and without an external display, and with the iPhone camera.

**Install and permissions**
- [ ] Fresh user account: install from the DMG, open, onboarding appears
- [ ] Camera and Accessibility requests behave; status updates live
- [ ] Rebuild/update keeps permissions (signed build)

**Pointer and touch**
- [ ] Target test after calibration: ≥ 95% hits on 44 pt targets, ≥ 90% on 24 pt (record the numbers)
- [ ] Drag a Finder window; scroll in Safari; long-press opens a context menu; double-pinch double-clicks
- [ ] Two-hand zoom in Preview/Safari; zoom never leaves a stray click
- [ ] Ring follows smoothly at 120 Hz (no stepping); never covers the screen
- [ ] Hovering 2 minutes with natural hand movement: 0 unintended clicks

**Light** (repeat the target test in each)
- [ ] Bright room · desk lamp only · dark room (edge light off, then on) · backlit by a window
- [ ] Same four with the iPhone camera

**Devices**
- [ ] External display: "Display under the pointer" follows; calibration is per display
- [ ] Unplug and replug the iPhone or USB camera: falls back, then switches back
- [ ] Camera effects on (Center Stage, Reactions): Center Stage is turned off; warnings appear for the others

**Safety**
- [ ] ⌃⌥⌘F pauses and resumes from any app; holding a fist does the same
- [ ] Typing on the keyboard yields; trackpad use yields
- [ ] Lock screen, sleep and wake, fast user switching: camera stops, resumes, no stuck buttons
- [ ] Kill the camera mid-drag (unplug): the button is released within 250 ms

**Voice**
- [ ] ⌃⌥Space → "open Safari", "scroll down", "new tab", "next song", "pause tracking"
- [ ] "type hello" asks for confirmation; refused in a password field
- [ ] Wake word on: "Hey Jarvis, open Notes" in one breath; false triggers during 30 minutes of normal talk/TV: ≤ 1
- [ ] Assistant (on-device): "I need to write something, bring up Notes"
- [ ] Assistant (Claude, with your key): same request and one multi-step request

**VoiceStudio** (optional)
- [ ] Settings ▸ Voice ▸ VoiceStudio shows Running; voice list loads; Test voice plays and reports first-audio time
- [ ] Speak replies with VoiceStudio; quit VoiceStudio; next reply uses the macOS voice and shows one notice
- [ ] Recognize with VoiceStudio: ⌃⌥Space "open Safari"; with no STT model installed the same audio is recognized by Apple
- [ ] `--voicetest` passes with VoiceStudio running and set up (TTS + STT rows filled in below)

**Energy**
- [ ] Activity Monitor ▸ Energy: "Low" with no hand visible; record % CPU while tracking at 30 and 60 fps
