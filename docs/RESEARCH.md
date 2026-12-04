# Fyngarin — Research Notes

Goal: make a non-touch MacBook (MacBook Pro M5, 14" XDR, macOS 27) *feel* like a touchscreen using a camera,
robust across bright, dim, dark and backlit rooms, then design hardware that makes it better.

_Compiled 2026-11-27._

## 1. Prior art — software

### 1.1 Webcam "virtual mouse" projects (Python + MediaPipe)
By far the most common pattern: OpenCV capture → MediaPipe Hands (21 landmarks) → PyAutoGUI.

| Project | Notes worth borrowing |
|---|---|
| [mctrl](https://pypi.org/project/mctrl/) | macOS on Apple silicon; scrolling, desktop switching, Mission Control gestures |
| [Handroller](https://github.com/ozankaraali/Handroller) | Cross-platform, author tested on macOS |
| [LyraPointer](https://github.com/petehsu/LyraPointer) | Linux/Windows/macOS; pins Python 3.11/3.12 for MediaPipe |
| [openpalm](https://github.com/adiarora7/openpalm) | Supports iPhone via Continuity Camera |
| [hamoco](https://pypi.org/project/hamoco/) | pip-installable, gesture-to-mouse |
| [DedoMouse](https://achimmihca.github.io/DedoMouse) | Packaged desktop app |
| small-cactus/handTrack, zunza5/handpointer, HerbSek/HandSync | Typical pinch/two-finger gesture maps |

Common lessons: pinch (thumb–index) beats "finger fold" for clicking; you need hysteresis or clicks chatter;
map a smaller *active zone* in the camera to the whole screen; smooth the cursor or it jitters.
Common weaknesses: relative/laggy cursor, PyAutoGUI latency, no visual feedback, poor low-light behaviour,
macOS permissions granted to Terminal/Python instead of an app.

### 1.2 Native macOS projects (Swift + Apple Vision)
| Project | Notes |
|---|---|
| [Glide](https://github.com/euphoriawolf/glide) | Hand + voice control; brightens frames in low light before Vision |
| [AirMac](https://github.com/NeeliSaiHakesh/AirMac) | Vision + Neural Engine; One Euro filter; space switching, 2D scroll |
| [Gstrl](https://tomyang-tz.github.io/Gstrl) | Right-hand pinch moves cursor, left pinch clicks, hold = right-click; pinch → CGEvents |
| [airmouse](https://github.com/harshoutoftokens/airmouse), [AirOS](https://github.com/Actuallyanonymous/AirOS) | Similar pipelines |

These projects report **~3–7 ms per frame** for Vision hand pose on Apple silicon and use the **One Euro filter**
for jitter. Our own measurement on this M5: **≈2.5–3.0 ms per 1280×720 frame** (`Fyngarin --selftest`).

### 1.3 Project Sistine — real touch on a MacBook for $1
[Write-up](https://anishathalye.com/macbook-touchscreen/) · [code (MIT)](https://github.com/sinvtech/sistine) —
Anish Athalye, Kevin Kwok, Guillermo Webster, Logan Engstrom (2018).
A small mirror on a hinge in front of the webcam makes it look down at the screen at a grazing angle.
Glossy screens viewed at a grazing angle are reflective, so **a finger is touching when it meets its own reflection**.
Classical CV (no neural net), homography calibration camera→screen, hover + touch become mouse events.
Limitations they noted: 480p webcam, flat mirror didn't cover the whole screen — suggested a higher-res camera and a
curved mirror. → This is the basis for Fyngarin's phase-5 on-glass touch mode.

## 2. Prior art — hardware
| Approach | How it works | Mac fit |
|---|---|---|
| **Ultraleap Leap Motion Controller 2** ([downloads](https://www.ultraleap.com/downloads/leap-motion-controller-2)) | Stereo IR cameras + 850 nm IR LEDs; works in the dark; full 3D hand skeleton | macOS 11+, Apple silicon build v6.2 (Sept 2025) |
| **Luxonis OAK-D Lite** + [geaxgx/depthai_hand_tracker](https://awesome.ecosyste.ms/projects/github.com%2Fgeaxgx%2Fdepthai_hand_tracker) | MediaPipe hand models run *on the camera*; stereo depth | Python/DepthAI; M1 reports OK, occasional XLink/USB issues |
| **IR touch frame overlay** ([guide](https://electronics.alibaba.com/buyingguides/ir-touch-screen-conversion-frame-guide)) | LED/photodiode grid around the bezel | Needs a macOS HID driver; reports of drift and short lifespan; awkward on a laptop lid |
| **Laser light plane (LLP)** (NUI Group era) | IR line laser makes a 1 mm sheet over the surface; touches scatter light to an IR camera | DIY; precise multitouch; laser eye safety matters |
| **LED flash/no-flash differencing** ([Echtler et al., TUM 2009](https://www.campar.in.tum.de/pub/echtler2009ledflash/echtler2009ledflash.pdf)) | Alternate lit/unlit frames and subtract → ambient light cancels | Core idea for the Fyngarin Bar |
| **Adaptive visible→IR switching** ([Snap patent US 12,494,078](https://patentsgazette.uspto.gov/week49/OG/html/1541-2/US12494078-20251209.html)) | Use RGB normally; switch on IR illuminators/cameras when tracking confidence drops | Same strategy as our lighting states |

IR notes: Ultraleap tracks at ~850 nm with its own illumination ([blog](https://ultraleap.com/company/news/blog/best-hand-tracking-camera)) —
that's why it doesn't care about room lighting. Normal webcams have an IR-cut filter; a no-IR-filter mono sensor
(e.g. [OV9281 USB, ~100–120 fps, global shutter](https://www.waveshare.com/product/ov9281-1mp-usb-camera-a.htm)) plus an
IR-pass filter gives an image that is lit only by *your* LEDs.

## 3. Stack decision

**Chosen: native Swift + Apple Vision (`VNDetectHumanHandPoseRequest`) behind a `HandTracker` protocol.**

| Criterion | Swift + Vision | Python + MediaPipe | Swift + MediaPipe Tasks |
|---|---|---|---|
| Ships with macOS / no dependency rot | ✅ | ❌ (version churn; 3.13/3.14 wheel support lagged) | ❌ |
| Officially supported on macOS | ✅ (macOS 11+) | ✅ | ❌ (Swift Tasks target iOS; [setup guide](https://developers.google.com/edge/mediapipe/solutions/setup_ios)) |
| Latency on Apple silicon | ~3 ms/frame (Neural Engine) | ~10–20 ms CPU | n/a |
| Event injection | CGEvent, native | PyAutoGUI / pyobjc | CGEvent |
| Permissions (TCC) bound to the app | ✅ | ❌ (bound to Terminal/python) | ✅ |
| Native overlay / menu bar | ✅ | ❌ | ✅ |
| Landmark quality | Good; 2D only | Good; has relative z | Good |

No rigorous head-to-head benchmark of Vision vs MediaPipe hand landmarks was found, so the app records landmark
sessions (JSONL) for A/B testing. If Vision struggles (e.g. on IR mono frames from the Fyngarin Bar), the planned
fallback backend is the community Core ML conversion of MediaPipe's hand models
([hugging-mac/mediapipe-hand-coreml](https://huggingface.co/hugging-mac/mediapipe-hand-coreml), unverified third-party).

## 4. Interaction design decisions
- **Absolute mapping** (camera active zone → full screen), like a touchscreen, not relative mouse deltas.
- **Cursor = thumb–index midpoint**: it barely moves as the pinch closes (both fingertips converge on it),
  unlike the index tip. Plus a 80 ms look-back so the click lands where you aimed.
- **Deferred mouse-down**: a pinch only becomes left-down once it resolves into a drag (movement > slop);
  release first = click; hold first = right-click. Long-press therefore never leaks a left-click.
- **Hysteresis** on pinch (enter 0.22, exit 0.32 of palm length; wider in poor light).
- **One Euro filter** (minCutoff 1.0, β 6 in normalized units): heavy smoothing at rest, low lag when moving.
- **Clutch = fist held 1 s** (not open palm — people hover with an open palm).
- **Yield** to the real keyboard (1.5 s) and trackpad (1 s); synthetic events are tagged so we ignore our own.
- **Kill switch** ⌃⌥⌘F (Carbon hotkey, no permission needed).

## 5. Light & dark strategy
1. Classify every frame from a 64×36 luma grid: bright / normal / dim / dark / backlit, with hysteresis + 12-frame debounce.
2. Enhance before tracking only when needed (Core Image): dim → +0.7 EV & gamma 0.85; dark → +1.6 EV, gamma 0.7,
   noise reduction; backlit → shadow lift + highlight recovery.
3. Backlit → meter camera exposure on the hand (`exposurePointOfInterest`) instead of the window behind you.
4. Dark → **Edge Light**: an on-screen warm-white frame lights your hand. It learns how much it brightens the scene
   and only turns off once ambient light alone would be adequate (no on/off oscillation).
5. Lighting-adaptive gesture profiles (more smoothing, wider hysteresis, bigger drag slop in dim/dark).
6. Recommend the iPhone (Continuity Camera) in low light — larger sensor, much better noise.
7. Long term: active IR illumination (Fyngarin Bar) makes lighting irrelevant.

## 6. Production decisions (2026-11-30)
- **Minimum macOS 27, Apple silicon.** Required by Anthropic's ClaudeForFoundationModels package; also gives the
  macOS 26+ speech and Foundation Models APIs without fallbacks.
- **Distribution:** GitHub Releases DMG with Developer ID notarization and Sparkle 2. The Mac App Store isn't
  viable: sandboxed apps may not post synthetic mouse events
  ([DTS](https://developer.apple.com/forums/thread/28605)).
- **Speech:** Apple SpeechAnalyzer/SpeechTranscriber, on-device. Measured: synthesized "Hey Jarvis, open Safari"
  transcribed correctly, 0.9 s including synthesis.
- **Wake word:** first planned on livekit-wakeword (pretrained "hey jarvis"), but its ONNX Runtime Swift package
  (`microsoft/onnxruntime-swift-package-manager`) now returns 404 on GitHub and the Swift Package Index. Replaced with
  continuous on-device SpeechTranscriber keyword spotting. No third-party runtime; the phrase is configurable, and
  "Hey Jarvis, open Safari" works in one breath. Trade-off: more energy than a tiny keyword model, so it's opt-in.
- **Assistant:** Apple Foundation Models with `Tool`s that emit Fyngarin `Command`s. The on-device model is the
  default (measured: picked `open_app("Notes")` from a free-form request in 3.0 s). Claude is optional via
  ClaudeForFoundationModels with the user's own key (Opus 5.5, low effort, server-default fallbacks).
- **VoiceStudio (optional voice engine):** [debpalash/VoiceStudio](https://github.com/debpalash/VoiceStudio)
  0.5.7, installed with its official Homebrew tap (Developer ID signed and notarized). Integrated **only through its
  local API** (OpenAI-compatible `/v1/audio/speech` and `/v1/audio/transcriptions`, plus its versioned
  transcription WebSocket), because VoiceStudio is AGPL-3.0 and Fyngarin is MIT; no VoiceStudio code is bundled
  or linked. Model licences are separate: OmniVoice (the default voice) is CC-BY-NC, and VoiceStudio asks the user
  to accept it in its Model Catalogue. Apple speech stays the default and the fallback; the wake word stays on Apple
  because continuous Whisper would cost far more energy.
- **Camera video effects:** Center Stage is turned off programmatically. Reactions, Portrait, Studio Light and
  Background Replacement are detected and the user is pointed to Video Effects.
- **Leap Motion** dropped from recommendations (Ultraleap administration, Oct 2026).

## 7. Measurements log
| Date | Setup | Result |
|---|---|---|
| 2026-11-27 | M5, synthetic 1280×720 frames (`--selftest`) | Vision 2.3–3.0 ms/frame; dark enhancement path +~3 ms; lighting classification correct |
| _todo_ | Built-in camera, bright room, target test | |
| _todo_ | Built-in camera, desk lamp only | |
| _todo_ | Built-in camera, dark + edge light | |
| _todo_ | Built-in camera, backlit by window | |
| _todo_ | iPhone camera, same four conditions | |
