# CI/CD Setup Guide for Whispera

Two GitHub Actions workflows run the pipeline:

- `.github/workflows/build-app.yml`: on every pull request and push to `main`/`develop`, builds the app unsigned and runs the `WhisperaUnitTests` target.
- `.github/workflows/release.yml`: on a `vX.Y.Z` tag, builds, signs, notarizes, Sparkle-signs and publishes a release. The job-by-job release flow is in [`scripts/README.md`](../scripts/README.md#release-flow).

`.github/workflows/repo-checks.yml` runs the repository checks (commit message rules, this secrets table, SwiftLint).

## Required GitHub repository secrets

`scripts/check-cicd-secrets.sh` (run in CI) fails when this table and the `secrets.*` names the workflows read drift apart, so update both together.

| Secret Name | Description | Example |
|-------------|-------------|---------|
| `APPLE_ID` | Apple ID email used for notarization | `developer@example.com` |
| `APP_SPECIFIC_PASSWORD` | App-specific password for that Apple ID | `abcd-efgh-ijkl-mnop` |
| `TEAM_ID` | Apple Developer Team ID | `NK28QT38A3` |
| `DEVELOPER_ID_P12` | Base64-encoded Developer ID Application certificate with its private key | `MIIKs...` (very long) |
| `DEVELOPER_ID_PASSWORD` | Password of that `.p12` | `your-cert-password` |
| `SPARKLE_PRIVATE_KEY` | Sparkle EdDSA private key that signs updates (see [`sparkle-keys.md`](sparkle-keys.md)) | exported by `generate_keys -x` |

The signing keychain password is generated on the runner for each release; it is not a secret.

### Exporting the Developer ID certificate

1. Open **Keychain Access**, find your "Developer ID Application" certificate, right-click and choose "Export...".
2. Save it as a `.p12` with a password.
3. Set the secrets:

```bash
gh secret set APPLE_ID --body "your-apple-id@example.com"
gh secret set APP_SPECIFIC_PASSWORD   # prompts for the value
gh secret set TEAM_ID --body "YOUR_TEAM_ID"
gh secret set DEVELOPER_ID_P12 --body "$(base64 -i YourCert.p12)"
gh secret set DEVELOPER_ID_PASSWORD   # prompts for the value
gh secret set SPARKLE_PRIVATE_KEY < sparkle_key.txt
gh secret list
```

Generate the app-specific password at [appleid.apple.com](https://appleid.apple.com). Rotating a secret takes effect on the next release.

## Creating a release

```bash
git tag v1.0.3
git push origin v1.0.3
```

A manual run (Actions, "Release Whispera", "Run workflow" with a version) only publishes when it is started on a tag ref; the `build` job skips any other ref.

## Troubleshooting

- **"No Developer ID certificate found"**: check `DEVELOPER_ID_P12` holds the certificate with its private key and that it has not expired.
- **Notarization failed**: check the Apple ID credentials and the entitlements in `Whispera.entitlements`.
- **Build failed**: run the unit tests locally (`xcodebuild test -scheme Whispera -project Whispera.xcodeproj -only-testing:WhisperaUnitTests`) and read the logs with `gh run view --log-failed`.
