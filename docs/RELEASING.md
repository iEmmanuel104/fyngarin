# Releasing Fyngarin

Fyngarin ships as a DMG on GitHub Releases. It can't go on the Mac App Store: sandboxed apps may not post
synthetic mouse events, which is the core of what Fyngarin does.

## Local build
```bash
scripts/release.sh 0.3.0        # → dist/Fyngarin-0.3.0.dmg (+ .sha256)
```
Without the variables below you get a "Fyngarin Dev" or ad-hoc build. Gatekeeper will warn users; they open it
with **System Settings ▸ Privacy & Security ▸ Open Anyway**.

## Signed and notarized (no Gatekeeper warning)
Requires an Apple Developer Program membership ($99/year).
1. Create a **Developer ID Application** certificate (Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates).
2. Store notary credentials once:
   `xcrun notarytool store-credentials fyngarin-notary --apple-id you@example.com --team-id TEAMID --password <app-specific password>`
3. Build:
   ```bash
   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" TEAM_ID=TEAMID NOTARY_PROFILE=fyngarin-notary \
     scripts/release.sh 0.3.0
   ```
The script archives with hardened runtime and a secure timestamp, notarizes and staples the app, builds the DMG,
then signs, notarizes and staples the DMG.

## Auto-updates (Sparkle 2)
1. Generate the EdDSA key pair once: run `generate_keys` from Sparkle's `bin` folder (inside
   `.build/release/SourcePackages/artifacts/…/Sparkle/bin`). It stores the private key in your keychain and prints
   the public key.
2. Set `SPARKLE_PUBLIC_KEY` (public) and `APPCAST_URL`
   (`https://github.com/iEmmanuel104/fyngarin/releases/latest/download/appcast.xml`) when building.
3. After building, run `generate_appcast dist` to produce `appcast.xml`, then upload it with the DMG.

Builds without both values have no updater (the "Check for Updates…" item is hidden).

## GitHub Actions
- `ci.yml` runs on pushes and PRs: lint, unit tests, app build, self-test, replay fixtures.
- `release.yml` runs on `v*` tags and publishes the DMG (+ appcast) to a GitHub Release.

| Secret / variable | Purpose |
|---|---|
| `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD` | base64 .p12 of the Developer ID certificate |
| `DEVELOPER_ID`, `TEAM_ID` | signing identity name, team ID |
| `NOTARY_APPLE_ID`, `NOTARY_APP_PASSWORD` | notarization |
| `SPARKLE_PRIVATE_KEY` (secret), `SPARKLE_PUBLIC_KEY` (variable) | update signing |

Release: bump `MARKETING_VERSION` in `project.yml`, complete `docs/QA.md`, then `git tag v0.3.0 && git push --tags`.
