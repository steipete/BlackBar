# Releasing BlackBar

GitHub Actions owns publication in [`.github/workflows/release.yml`](.github/workflows/release.yml). Local packaging remains available for development; the former local release command has been removed.

## Prepare

Update `version.env` with the next marketing version and a strictly increasing build number.  Add a nonempty, dated `## X.Y.Z - YYYY-MM-DD` section to `CHANGELOG.md`, merge the release preparation, and wait for the **push CI run on that exact main commit** to succeed. A PR's checks alone do not qualify.

The release workflow accepts only signed annotated `vX.Y.Z` tags whose commit belongs to main. It verifies the SSH signature against `.github/release-allowed-signers`, the version metadata, release notes, increasing Sparkle build number, and absence of an existing release (drafts included). It never creates, moves, or replaces a tag.

Create a tag using the release SSH signing key after the preparation commit is green:

```sh
git tag -s vX.Y.Z <full-main-commit> -m 'BlackBar X.Y.Z'
git push origin refs/tags/vX.Y.Z
```

Alternatively, dispatch **Release** on main with `dry_run=false` and `tag=vX.Y.Z` to publish an already-existing signed tag. This does not create a tag.

## Prove without publishing

Dispatch **Release** on main with `dry_run=true` (the default) and leave `tag` empty. The workflow checks the current version's dated notes and exact-commit push CI, builds and tests, imports the Developer ID into an ephemeral keychain, signs, notarizes, staples, extracts the archive, verifies metadata and every Mach-O deployment target, and launches the app. It also signs the candidate Sparkle feed with the matching private key and checks the complete artifact inventory and SHA-256 sums.

This path uploads the `verified-release-<commit>` Actions artifact only. It creates no tags, GitHub Releases, appcast commits, or Homebrew tap commits. It can verify the current version even when that version has already shipped. The artifact is retained for 14 days.

## Published channels

BlackBar ships a universal macOS ZIP and dSYM ZIP.

Publication first uploads every file to a draft and downloads them again to compare exact bytes. Only then does it publish the GitHub Release with the dated changelog notes and `SHA256SUMS`. The signed `appcast.xml` is included in the release and committed to main, preserving the feed URL used by existing installations.

The workflow commits `Casks/blackbar.rb` directly to `main` in `steipete/homebrew-tap` through the GitHub Contents API. The cask uses the version and SHA-256 of the verified macOS ZIP. The cask push triggers the tap's `update-cask-api.yml` automatically.

The handoff checks the current blob SHA on each write and reads the file back to verify the result. On a conflict it reloads the cask and retries up to twice. It refuses downgrades and skips a cask whose version and checksum already match.

The workflow refuses an existing release, including an existing draft. If a publication step fails, preserve the tag and draft, inspect the failed run and verified artifact, and repair the failed channel deliberately. Do not delete or move tags to restart publication. A failure after GitHub publication can leave the appcast or Homebrew handoff pending; finish those channels from the verified release bytes.

## Repository secrets

All credentials are repository secrets; do not add them to source or use the login keychain on hosted runners.

- `MACOS_SIGNING_P12`, `MACOS_SIGNING_P12_PASSWORD`: Peter Steinberger's Developer ID Application certificate (team `Y5PE65HELJ`).
- `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY_P8`: App Store Connect notarization credentials.
- `SPARKLE_PRIVATE_KEY`: BlackBar's EdDSA key, matching `.github/release.json` and the app's `SUPublicEDKey`.
- `HOMEBREW_TAP_TOKEN` needs Contents read/write on `steipete/homebrew-tap` only.

The workflow token needs contents write to publish the release and update main's appcast; actions read checks the source CI run. No npm package is shipped, so there is no npm token or trusted publisher to configure.

`Scripts/mac-release` now permits only read-only status, notes, appcast, asset, and key verification commands through the shared release-mac-app helper. It cannot publish.
