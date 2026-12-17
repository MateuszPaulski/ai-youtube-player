# ADR-0007 — Releases signed with the owner's Developer ID and notarised in CI on a version tag

Date: 2026-12-17
Status: proposed

## Context

The app could only be built from source and was signed ad hoc; a downloaded ad hoc app is blocked by Gatekeeper. The bundle id `local.yt-player.YTPlayer` was a placeholder, and the sandbox container, the URL-scheme registration and the embed's origin all derive from it, so it had to change before the first public build.

## Decision

- The bundle id is `pl.com.c1.ytplayer`, set once in `project.yml`; code reads `Bundle.main`. Test builds use `.dbg`, `.dbg2`, ….
- Local and pull-request builds stay ad hoc; CI packages every pull request with `scripts/release.sh` in ad hoc mode.
- Pushing a tag `vX.Y[.Z]` that is on `main` and equals `MARKETING_VERSION` runs `release.yml`. A job without secrets tests and builds ad hoc; a second job, on a fresh machine in the `release` environment (tags `v*` only, owner approval), re-signs the app with the owner's own Developer ID Application certificate, notarises it with an App Store Connect team API key, staples it, and uploads a zip and its SHA-256 to a draft release that the owner publishes.
- The `release` environment (the owner as required reviewer, `v*` tags only), a ruleset on `v*` tags, a ruleset on `main` and immutable releases are repository settings that the owner creates once, before the first tag and any secret; the `build` job refuses to run unless the environment is protected. XcodeGen is installed from a release zip checked against a pinned SHA-256, not from Homebrew.
- Zip, not dmg: one `ditto`, nothing else to sign; the app inside is stapled.

Rejected: a company's Developer ID certificate (not the owner's to use); ad hoc downloads (users would have to override Gatekeeper); signing on every push (secrets in more runs, nothing to download); building and signing in one job (Homebrew and build tools would run where the keys are); a self-hosted runner (a long-lived machine holding the keys); `pull_request_target` and repository-level secrets (pull-request code could reach them); third-party release actions (`gh` does it); a `workflow_dispatch` dry run (the environment admits tags only; the draft is the dry run); moving the saved lists in the app (the sandbox cannot read the old container).

## Consequences

- Notarisation is Apple's automated malware scan, not a review or approval of the app.
- The native and music players go against YouTube's Terms of Service. A build signed with the owner's Developer ID carries that risk under the owner's own name; Apple can revoke the certificate, after which downloaded copies may stop opening.
- Owner's data under the old id stays in the old container; it is not migrated. The embed's origin is now `https://pl.com.c1.ytplayer/`.
- Releases need a paid Apple Developer Program membership; when it lapses or the certificate expires, new releases stop.
- The signing secrets live only in the `release` environment; rotation is in `docs/development.md`.
- Removing it means deleting `release.yml`, `scripts/release.sh`, the CI packaging step, the `release` environment, its secrets and the rulesets.
