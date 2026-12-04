# Security

Fyngarin holds powerful permissions (Camera, Microphone, Accessibility). Please report vulnerabilities privately
through GitHub Security Advisories ("Report a vulnerability" on the repository) rather than a public issue.

Design rules we hold ourselves to:
- No network access except the update feed and, only if you configure it, your chosen assistant provider.
- Synthetic input is tagged and rate-limited; a global kill switch (⌃⌥⌘F) always stops control.
- The assistant cannot type into secure (password) fields and asks before risky actions.
- API keys live in the Keychain, never in files or logs.
