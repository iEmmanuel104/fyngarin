# Privacy

Fyngarin is designed to keep everything on your Mac.

- **Camera:** frames are processed in memory to find your hand and are discarded immediately. Fyngarin never saves
  or uploads video. The only exception is *Record Session*, which you start yourself: it saves hand-landmark
  coordinates (numbers, no images) to `~/Library/Application Support/Fyngarin/recordings`.
- **Microphone:** only used while you are talking to Fyngarin (push-to-talk) or, if you turn it on, to listen for
  the wake word. Wake-word detection and speech recognition run on your Mac. Audio is never stored.
- **VoiceStudio (optional):** if you choose VoiceStudio for speech, Fyngarin sends the reply text, or your
  push-to-talk audio, to the VoiceStudio app on this Mac over a local connection (`127.0.0.1`). Nothing goes over the
  network unless you enter a remote VoiceStudio address yourself; a key for a remote backend is stored in the
  Keychain and only ever sent over https.
- **Assistant:** by default requests go to Apple's on-device model and never leave your Mac. If you choose Claude
  and enter your own Anthropic API key, the text of your request (not audio, not video) is sent to Anthropic under
  your account. The key is stored in your macOS Keychain.
- **No telemetry:** Fyngarin collects no analytics and has no servers. Update checks (when enabled) download a
  public release feed from GitHub.
- **Accessibility permission** is used only to move the pointer, click, scroll and press shortcuts you asked for.
