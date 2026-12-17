# ADR-0008 — Releases are signed ad hoc until a Developer ID exists

Date: 2026-12-17
Status: proposed

## Context

ADR-0007 planned releases signed with the owner's Developer ID and notarised. The owner has decided not to join the paid Apple Developer Program for now, so there is no certificate and there are no signing secrets. Without a release the app can only be built from source, which needs Xcode and XcodeGen.

## Decision

- A `v*` tag puts the ad hoc signed zip and its SHA-256 on a draft release, with no environment, no secrets and no approval. The `build` job only reads the mode and skips the environment check in ad hoc mode; a separate job with `contents: write` and nothing else re-signs ad hoc, checks the signature and entitlements and uploads the draft. The owner publishes it.
- The repository variable `RELEASE_SIGNING`, read once in `build`, picks the path: unset or `adhoc` signs ad hoc; `developer-id` runs ADR-0007's job, unchanged (environment check, approval, secrets, notarisation); any other value stops the run. A missing secret fails a Developer ID release and never turns it into an ad hoc one.
- Two jobs with opposite conditions, so the job that holds the secrets stays as ADR-0007 made it. The draft upload is one script command that both call.
- Ad hoc drafts are titled "YT Player X.Y (not notarised)" and their notes say how to open the app; the zip keeps its name, `YTPlayer-X.Y.zip`.
- The README leads with the download and the Open Anyway step; building from source is the second route.

This amends ADR-0007, which rejected ad hoc downloads because users would have to override Gatekeeper. That is accepted until a Developer ID exists; the rest of ADR-0007 stays and is switched on by the variable.

Rejected: telling the modes apart by the secrets (a job sees them only inside the environment, and a missing one would quietly downgrade a release meant to be signed); a computed `environment:` that can be empty (not documented); a signing job feeding one publishing job (its conditions would decide between signed and ad hoc after a failure); a different zip name for ad hoc builds; telling users to remove the quarantine attribute.

## Consequences

- Users allow the app once per downloaded copy in System Settings, Privacy & Security, Open Anyway; since macOS 15 Control-click and Open no longer does this.
- Apple has not scanned the app and macOS shows no developer: the app is known only by its code hash, and there is no certificate to revoke. The `.sha256` and GitHub's release attestation show that a file matches the release, not what the code does.
- Every version has a new code hash; macOS may ask again, also before the app reads its saved lists.
- Anyone who can create `v*` tags (repository admins) causes a draft; anyone with write access can publish or change a draft, as before this change.
- Switching to Developer ID later: join the program, create the certificate and API key, set the secrets, `gh variable set RELEASE_SIGNING --body developer-id`, reword the README and record it. The first signed version has a new signature, which macOS may ask about once.
- Removing it means deleting the `release-adhoc` job and `draft --adhoc`.
