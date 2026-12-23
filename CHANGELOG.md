# Changelog

## Unreleased

- Update Sparkle to 2.11.1 for safer handling of macOS delta updates and signature data.

## 0.4.1 - 2026-12-22

**Highlights:** Blacksmith status is back in the menu bar. Blacksmith moved its status feed, which stopped updates in BlackBar 0.4.0.

- Restore public service health using Blacksmith’s current status feed and reject blank organizations and whitespace-only repository filters before requesting dashboard metrics.
- Keep navigation, commands and copy buttons visible on narrow screens at black.bar.
- Fix Homebrew releases by updating the cask directly with the existing Contents-only tap token.

## 0.4.0 - 2026-12-21

**Highlights:** Blacksmith status now updates even when you’re signed out or the dashboard is down. Security fixes isolate each login and prevent late requests from restoring a signed-out account.

- Refresh public service status independently of dashboard requests. Sign-out clears local usage history and preserves public status.
- Discard usage, viewer, and login results from before sign-out or credential replacement so delayed requests cannot restore a stale account. Thanks @SebTardif. #27
- Use an isolated web login and clear legacy Blacksmith cookies on sign-out without removing unrelated domains. Thanks @SebTardif. #24
- Encode login redirects as a single query value and reject blank organization names before opening the window. Thanks @SebTardif. #28
- Wait for incidents and active maintenance to clear before announcing recovery, and recognize both spellings of canceled jobs.
- Update Sparkle to 2.11.0.

## 0.3.5 - 2026-11-15

**Highlights:** Sparkle 2.10.1 brings upstream updater fixes.

- Update Sparkle to 2.10.1 for upstream updater fixes.

## 0.3.4 - 2026-10-23

**Highlights:** Notify only for observed job completions and keep dashboard links inside their intended organization and repository.

- Only notify when a previously active job is observed in a finished state, and preserve the last good usage snapshot when the jobs request fails. Thanks @SebTardif.
- Keep the organization and repository inside the dashboard and GitHub Actions paths, so `#`, `?`, and `/` in that text cannot open a different page. Thanks @SebTardif.
- Move CI and release builds to `xcode-27`, retain macOS 14 support, and verify the signed universal app under both native arm64 and Rosetta x86_64.

## 0.3.3 - 2026-09-30

**Highlights:** Fixes the 0.3.2 launch crash and updates Sparkle to 2.10.0.

- Fix the launch crash caused by a missing Sparkle runtime search path, and verify embedded frameworks in both architectures before packaging (#13). Thanks @yashiels.
- Update Sparkle to 2.10.0 for updater fixes, including macOS 27 delta-update compression handling.

## 0.3.2 - 2026-09-13

**Highlights:** Sparkle 2.9.6 brings installer security fixes and more reliable update-window focus.

- Update Sparkle to 2.9.6 for installer security fixes and reliable update-window focus in the menu bar app.
- Keep app packaging compatible with Swift 6.4 build output paths.

## 0.3.1 - 2026-07-06

- Flatten the menu styling to look native: the stats card loses its rounded border and background, legend chips drop their capsule pills in favor of plain dot + text, and the workflow section divider uses the standard system separator.

## 0.3.0 - 2026-07-06

- Menu facelift: the vCPU history renders as layered gradient areas instead of dense bars, legends become chip pills that only list statuses present in the window, and the raw Active/Queued/API/Updated text rows are replaced by a stats card with per-status history chips. The full API debug summary moves into the card's tooltip.
- Avoid rebuilding the SwiftUI status menu after background polling while the menu is closed, reducing idle CPU use.
- Reuse ISO 8601 parsing styles while processing job history instead of rebuilding formatters for every timestamp.

## 0.2.5 - 2026-07-02

- Treat an in-progress maintenance window as not operational, so the status stops reading "All systems operational" while the badge shows "MAINT". Planned maintenance announced ahead of time stays operational until it actually starts. Thanks @devYRPauli.
- Keep the website download buttons pointed at the latest GitHub release instead of a hard-coded older version.

## 0.2.4 - 2026-06-12

- Show active status details below the Blacksmith Status action, wrapping across up to four lines.

## 0.2.3 - 2026-06-11

- Remove temporary App Store Connect key material when notarization key conversion fails.

## 0.2.2 - 2026-05-22

- Add right-click PNG export from the menu graphs, including labeled vCPU and workflow-run snapshots (#2). Thanks @mvanhorn.
- Clarify Sparkle signing key ownership and validate release signing keys against the embedded public key.

## 0.2.1 - 2026-05-21

- Add a General setting to launch BlackBar automatically at login.
- Move Blacksmith account status, login actions, and account links into a dedicated Account settings tab.
- Store the launch-at-login preference and apply it at startup instead of showing a false unavailable state in local builds.
- Show the app version from bundle metadata in the About settings pane.
- Document the Homebrew cask install command in the README.

## 0.2.0 - 2026-05-16

- Add opt-in macOS notifications for Blacksmith status changes, new incidents, and finished jobs (#1). Thanks @mvanhorn.
- Add a menu link to the public Blacksmith status page.
- Treat empty or null Blacksmith core-usage API responses as zero usage instead of showing a decode error.
- Show a stacked 24-hour vCPU usage chart with platform buckets and peak/average stats in the menu.
- Show a separate Blacksmith workflow run distribution chart with hover details below the vCPU chart.
- Show richer SwiftUI Blacksmith job rows with branch, actor, PR, runner, commit, and timing details.
- Move the Blacksmith status indicator into a compact status-page menu badge unless there is an active notice.
- Keep the menu bar title compact while including active job count in the tooltip and menu.
- Only show the menu update action once a Sparkle update is ready to install.

## 0.1.3 - 2026-05-10

- Move GitHub release, appcast, documentation, and update-feed references to `steipete/BlackBar`.

## 0.1.2 - 2026-05-10

- Restore native macOS status item tinting by using a template graph image and plain status button title, so menu bar text and graph adapt correctly across light, dark, and tinted backgrounds.

## 0.1.1 - 2026-05-10

- Use high-contrast menu bar text and graph rendering for bright Blacksmith-style desktop backgrounds.
- Remove the duplicate status line from the menu details.
- Replace the app icon artwork with a full-bleed Blacksmith-style neon tile that avoids the white inset gap in Finder and Launchpad.

## 0.1.0 - 2026-05-10

- Add the initial native macOS menu bar app for Blacksmith CI status and live vCPU usage.
- Show current Blacksmith vCPU and active job totals in the menu bar with a compact history graph.
- Add an AppKit-native menu with public Blacksmith status, active and queued counts, API diagnostics, manual refresh, and direct links to Blacksmith and GitHub Actions.
- Show live platform buckets for `amd64`, `arm64`, and `macos` usage when per-job details are not available.
- Add GitHub login through Blacksmith's OAuth flow in a native WebKit window.
- Store the Blacksmith session cookie in Keychain and cache it in memory after launch to avoid repeated Keychain prompts.
- Add a native Settings window for organization, repository filter, and polling interval.
- Add dynamic menu bar sizing for large vCPU counts and fixed-width wrapped diagnostics in the menu.
- Add a Blacksmith-inspired macOS app icon with neon yellow, blocky black glyphs, and vCPU activity bars.
- Add Sparkle-based automatic updates for signed release builds.
- Add release packaging, codesigning, notarization, appcast, release-note helpers, live-update testing, and macOS CI.
