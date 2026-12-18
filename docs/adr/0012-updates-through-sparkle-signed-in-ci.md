# ADR-0012 — Updates through Sparkle, signed in CI

Date: 2026-12-18
Status: proposed

## Context

Every new version meant a manual download, a drag to Applications and Open Anyway again (ADR-0008). The owner asked for an updater that installs a published release in place, and chose Sparkle over a notice that only opens the release page. Releases stay ad hoc for now, with the Developer ID path kept ready (ADR-0007). A throwaway spike showed that a sandboxed, ad hoc, hardened-runtime build updates itself through Sparkle 2.11.0 from a feed signed with a throwaway key, without any authorisation or Gatekeeper prompt.

## Decision

- Sparkle 2.11.0 comes through Swift Package Manager, pinned by commit like YouTubeKit; `scripts/check-packages.sh` checks both pins. The commit's `Package.swift` fixes the binary's checksum.
- The feed address and the EdDSA public key are build settings (`YTP_FEED_URL`, `YTP_ED_PUBLIC_KEY`) read into Info.plist. Only `release.sh package` passes the real address, so plain and Xcode builds have no updater and cannot replace a developer's own build. The updater is also off in smoke runs.
- Info.plist verifies the archive before extraction, requires a signed feed, never falls back to an unsigned one (`SUSignedFeedFailureExpirationInterval` 0) and refuses package updates.
- The entitlements gain `com.apple.security.cs.disable-library-validation` (the app does not launch with Sparkle inside without it, while it is ad hoc) and the mach-lookup exception for `<bundle id>-spks` and `-spki`, which the sandboxed app needs for Sparkle's installer service. The bundle id is filled into the entitlements before `codesign`, which does not do it.
- The bundle now holds code besides the app: five Mach-O files of Sparkle, as universal binaries. `release.sh check` allows exactly those and the app's executable, requires hardened runtime and the mode's signature on each, and refuses any helper that carries one of the app's entitlement keys. `sign --adhoc` is still one non-deep `codesign` on the app; Sparkle's code keeps its own ad hoc signatures. `sign --developer-id` signs inside-out (Installer, Downloader, Autoupdate, Updater, the framework, the app), never `--deep`; this path is untested.
- CI signs the update. The private key is a secret of the protected `release` environment, and the job that makes the draft signs the final zip and the appcast with it, so the flow stays: tag, approve, check the draft, publish.

This amends ADR-0008: ad hoc releases now use the `release` environment, one secret and the owner's approval, and the environment check runs in both modes. It amends ADR-0007: the bundle no longer holds one executable, and nested code is signed inside-out.

Rejected: signing on the owner's Mac (the release flow stays in CI); a repository-level secret (any workflow in the repository could read it); a home-made updater (a sandboxed app cannot replace itself); a notice that only opens the release page; Sparkle's `generate_appcast` (one hand-written item is enough); hosting the appcast on Pages or in the repository (a second thing to publish).

## Consequences

- Without the old private key, the public key in installed copies cannot be changed without a Developer ID; with it, possibly (an update signed with the old key may carry a new public key), untested.
- A lost key means a manual reinstall for everyone.
- The key lives on GitHub: the accounts that can tag and approve `release` guard every installed copy.
- `disable-library-validation` lets the app load libraries signed by anyone; the sandbox still limits what loaded code can reach. It can go once the helpers have a Team ID.
- The ad hoc path depends on Sparkle's own allowances for helpers without a Team ID, which its maintainers call development conveniences. Sparkle upgrades are deliberate and re-run the end-to-end update test.
- Removing it means deleting the package, the plist keys and entitlements, the menu items, `appcast`, the download script, the workflow steps, the `SPARKLE_ED_PRIVATE_KEY` secret and the docs. Installed copies are then offered no more updates.
