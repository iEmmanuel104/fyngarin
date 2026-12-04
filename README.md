# Fyngarin

Use your Mac like a touchscreen with nothing but the camera, and talk to it.

Point to move a touch ring, pinch to click, pinch-and-move to drag, hold to right-click, two fingers to scroll and two
hands to zoom. Say "Hey Jarvis, open Safari". Everything runs on your Mac: free, open source (MIT), no accounts, no
telemetry.

- **Hands:** Apple Vision hand pose (~3 ms/frame on Apple silicon). The pointer is smoothed at your display's refresh
  rate (120 Hz on ProMotion).
- **Configurable:** presets (Touch, Presenter, Media), any gesture → any action, per-app bindings, sensitivity levels.
- **Any light:** adapts to bright, dim, dark and backlit rooms. An optional edge light helps in the dark.
- **Device-aware:** multiple displays, notch, Retina scale, built-in / iPhone / USB cameras. Center Stage is turned
  off automatically.
- **Voice:**
  - push-to-talk (⌃⌥Space) or an opt-in "Hey Jarvis";
  - 40+ instant commands;
  - an assistant on Apple's on-device model, or Claude with your own key.
- **Safe:**
  - ⌃⌥⌘F kill switch;
  - yields while you type or use the trackpad;
  - asks before risky actions;
  - pauses on lock and sleep.

Requires macOS 27 on Apple silicon.

## Install
Download the DMG from Releases, drag Fyngarin to Applications and open it. The setup guide walks you through:
1. Camera permission.
2. Accessibility permission.
3. A quick setup check.
4. Calibration.
5. Practice.

### Build from source
```bash
brew install xcodegen
scripts/make-dev-cert.sh      # once: stable local signing so macOS remembers permissions
scripts/install.sh            # build, install to /Applications and launch (re-run to update)
scripts/uninstall.sh          # remove the app, settings, recordings and permissions
```

## Gestures (Touch preset)
| Gesture | Action |
|---|---|
| Move your hand | Pointer follows the thumb–index midpoint |
| Pinch + release | Click (pinch twice = double-click) |
| Pinch + move | Drag |
| Pinch + hold | Right-click |
| Index + middle together, move | Scroll with momentum |
| Both hands pinch, spread / close | Zoom in / out |
| Hold a fist 1 s | Pause / resume |

The Presenter and Media presets add open-hand swipes and a palm hold. Change anything in **Settings ▸ Gestures**.

## Voice
Press ⌃⌥Space and say a command, or turn on "Hey Jarvis" in **Settings ▸ Voice & Assistant**.
- **Instant commands:** "open Safari", "go to apple.com", "scroll down", "new tab", "next song", "volume up",
  "mission control", "press command shift t", "type hello", "pause tracking".
- **Anything else** goes to the assistant: Apple's on-device model by default, or Claude with your own Anthropic API
  key (stored in the Keychain).

### Natural voices with VoiceStudio (optional)
[VoiceStudio](https://github.com/debpalash/VoiceStudio) is a separate open-source app that runs voice models on
your Mac. With it installed, Fyngarin can speak replies in a natural or cloned voice and use Whisper-class models
for push-to-talk.
```sh
brew tap debpalash/tap
brew trust --cask debpalash/tap/voicestudio
brew install --cask debpalash/tap/voicestudio
```
Open VoiceStudio once and, in **Model Catalogue**, accept the licence for its voice model and download a
speech-to-text model (Whisper large-v3 MLX is recommended on Apple silicon). Then choose it in
**Settings ▸ Voice & Assistant ▸ VoiceStudio**. Fyngarin starts VoiceStudio in the background when needed and falls
back to Apple's speech whenever VoiceStudio is closed, still loading or not set up.

VoiceStudio is AGPL-3.0 and its default voice model (OmniVoice) is licensed for non-commercial use only. Fyngarin
doesn't include any VoiceStudio code; it talks to the app you installed over its local API.

## Development
```bash
swift test                    # engine + voice unit tests
scripts/lint.sh               # swift-format
scripts/bundle.sh             # build/Fyngarin.app (Release)
build/Fyngarin.app/Contents/MacOS/Fyngarin --selftest     # Vision, Core Image, cameras
build/Fyngarin.app/Contents/MacOS/Fyngarin --voicetest    # speech → command, assistant tool call
build/Fyngarin.app/Contents/MacOS/Fyngarin --soak 600     # stability/memory
scripts/replay-tests.sh       # real camera clips in Tests/Fixtures
scripts/release.sh 0.3.0      # DMG (signed + notarized when credentials are set)
```

## Docs
- [Architecture](docs/ARCHITECTURE.md)
- [QA](docs/QA.md)
- [Releasing](docs/RELEASING.md)
- [Research](docs/RESEARCH.md)
- [Hardware roadmap](docs/HARDWARE.md)
- [Privacy](PRIVACY.md)
- [Contributing](CONTRIBUTING.md)
- [Security](SECURITY.md)
