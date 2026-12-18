# Autoupdater: updates through Sparkle, signed in CI — design

Date: 2026-12-18
Status: awaiting owner's approval (revised: CI signs)

Choices made by the orchestrator, not asked for by the owner, are marked **Call:**. Each one is listed at the end with its alternative, so the owner can overrule it.

## Intent and why

The owner asked: "Let's add an autoupdater. It should update the player after a GitHub release." Offered a small "new version available" notice or Sparkle, the owner chose Sparkle: the app installs the new version in place.

Today every new version means a manual download, a drag to Applications and Open Anyway again. With an updater, a copy that is already installed learns of a published release and replaces itself, with no Gatekeeper step.

The owner also decided (2026-12-18): CI signs the update, inside the release workflow; releases stay ad hoc with the Open Anyway step for now; the Developer ID path stays ready in CI to be switched on later.

## What exists today

- A `v*` tag on `main` runs `release.yml`. It builds an ad hoc signed zip and its `.sha256`, prints the SHA-256 in the run log and puts both on a **draft** release. The owner checks the draft and publishes it by hand: `gh release edit vX.Y --draft=false`.
- The ad hoc path holds no secrets and needs no approval (ADR-0008). This design amends that. Developer ID signing (ADR-0007) exists in the scripts and the workflow, behind `RELEASE_SIGNING=developer-id`, but has never run.
- Published releases are immutable: their files can never change.
- The app is sandboxed (`app-sandbox`, `network.client`), has the hardened runtime and is one executable. `release.sh check()` refuses any other Mach-O file in the bundle.
- Users download the zip, drag the app to Applications and allow it once per downloaded copy with Open Anyway.
- There is no Developer ID. So Sparkle's EdDSA key is the **only** thing that tells an installed copy that an update comes from the owner. Without the old key, Sparkle moves an app to a new key only through a Developer ID signature, which this app lacks. A **lost** key means installed copies can never update themselves again; users must download by hand. A **leaked** key means that anyone holding it, plus a way to serve the feed, can run code on every installed copy. Treat both as permanent (Risks has the one untested way out while the old key is still held).

## What was verified (and what was not)

On 2026-12-18, with macOS 27.0.1, Xcode 27.2 and Sparkle 2.11.0, a throwaway spike (branch `spike/sparkle-adhoc`, never merged) showed: a sandboxed, ad hoc, hardened-runtime build 1001 updated itself to build 1002 through Sparkle, from a local feed signed with a throwaway key. There was no authorisation, App Management or Gatekeeper prompt. The installed bundle had no quarantine attribute (the downloaded archive had one; Sparkle's installer strips it). Build 1002 read the saved queue file unchanged. An update whose signature was altered was refused (Sparkle error 4005) and 1001 kept running.

Findings that shape the design:

1. Without the entitlement `com.apple.security.cs.disable-library-validation`, the app does not launch at all with Sparkle inside (kernel: "Library Validation failed … Team ID: none"). With it, it works. It is required while the app is signed ad hoc.
2. The sandboxed app needs `SUEnableInstallerLauncherService` = YES in Info.plist and the entitlement `com.apple.security.temporary-exception.mach-lookup.global-name` = [`<bundle id>-spks`, `<bundle id>-spki`]. Sparkle's Downloader service stays off, because the app already has `network.client`.
3. Xcode fills `$(PRODUCT_BUNDLE_IDENTIFIER)` into the entitlements file. `release.sh sign` passes the raw file to `codesign`, which does not, and `check()` compares against the same raw file, so it would pass wrongly.
4. Sparkle's nested code is exactly five Mach-O files, relative to the app:
   - `Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle`
   - `Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate`
   - `Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app/Contents/MacOS/Updater`
   - `Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader`
   - `Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer`

   They ship ad hoc, with hardened runtime, as universal binaries (arm64 and x86_64; the app itself is arm64). They must keep their own signatures and must never get the app's entitlements: a sandboxed installer fails. Autoupdate carries one entitlement of its own (`com.apple.application-identifier` = `org.sparkle-project.Sparkle.Autoupdate`); the others carry none. Sparkle skips its XPC peer checks when its helpers have no Team ID, which is what makes the all-ad-hoc case work.
5. Sparkle accepts an update when the archive's EdDSA signature verifies with the installed app's `SUPublicEDKey`, the new app has a valid signature (ad hoc counts) and still carries an `SUPublicEDKey`. It logs "Code signature of the new version doesn't match the old version" on every ad hoc update; that is expected.
6. `https://github.com/<owner>/<repo>/releases/latest/download/<asset>` redirects (302, 302, 200) to that asset of the newest **published** release (checked against v1.1); drafts and pre-releases are skipped. Sparkle follows redirects and does not check the content type.
7. Sparkle refuses to update an app that runs from a read-only volume or an App Translocation path (a downloaded copy opened without moving it). Background checks then fail silently; a manual check shows Sparkle's "move it into your Applications folder" error.
8. Sparkle 2.11.0 is a binary package: `https://github.com/sparkle-project/Sparkle`, tag 2.11.0 = commit `bef2743ccad93e1c04e70c44cd80252d90d2637f`, minimum macOS 12. That commit's `Package.swift` fixes the binary's checksum (`f5328479…6c15`). Swift Package Manager still checks out the package repository under `build/SourcePackages/checkouts/Sparkle`; the spike's `workspace-state.json` records that revision and checksum. The command-line tools come in the same download, at `build/SourcePackages/artifacts/sparkle/Sparkle/bin/` (`sign_update`, `generate_keys`, `generate_appcast`); `sign_update` is universal. Sparkle's GitHub release 2.11.0 also has `Sparkle-2.11.0.tar.xz` (16,349,972 bytes), which by Sparkle's packaging script holds the same `bin/` (not downloaded yet). GitHub's asset API (`gh api repos/sparkle-project/Sparkle/releases/tags/2.11.0`, read 2026-12-18) reports its digest as `sha256:34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e`, and the package zip's as `f5328479…6c15`, equal to the checksum in `Package.swift`.
9. `sign_update <file>` reads the private key from the login keychain (service `https://sparkle-project.org`, account `ed25519`); `--ed-key-file <file>` or `--ed-key-file -` (one line from standard input) takes it from elsewhere; `-p` prints only the signature. `sign_update appcast.xml` signs a feed in place (an XML comment `<!-- sparkle-signatures: … -->`). `sign_update --verify` checks a signature against the public half of the key it loaded, **not** against a key you give it. When the key it is given is not valid base64, `sign_update` prints the whole string in its error. `generate_keys` creates the key in the login keychain and prints the public key; `-p` prints the public key of the key already there; `-x <file>` exports the private key (base64 of a 32-byte seed); `-f <file>` imports one into the keychain. So neither tool shows the public half of a key file without the keychain, and macOS's own `openssl` (LibreSSL 3.3.6) has no Ed25519. CryptoKit does: on 2026-12-18 `Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey` gave the same public key as OpenSSL 4.1.1 for a random seed.
10. `SPUStandardUpdaterController` and `SPUUpdater` are `@MainActor` in Swift 6.
11. Sparkle's maintainers call the ad hoc allowances (no peer checks without a Team ID, since 2.7.2; no path restriction for an ad hoc installer, 2.11.0) development conveniences. A later Sparkle could tighten them.
12. With `SUVerifyUpdateBeforeExtraction`, 2.11.0's validator (`SUUpdateValidator.m`) checks, after the archive's EdDSA signature: the new app still has an EdDSA key, is code signed and its signature is valid. It does not compare the old and new signers. So a Developer ID build whose archive verifies with the same EdDSA key is accepted by an ad hoc copy. The installer then runs from the old, ad hoc copy's Sparkle: no path restriction (`InstallerLauncher/main.m`), and, because its Team ID (none) differs from the update's, it skips the atomic swap and the Gatekeeper pre-scan and moves the new app in place instead (`SUPlainInstaller.m`, logged as "Skipping atomic rename/swap and gatekeeper scan"). Read in the source; untested.

Not verified:

- Starting from a copy that was quarantined and approved with Open Anyway, which is the real state of every user's copy.
- A copy directly in `/Applications/` on other Macs, and on macOS 14 and 15.
- `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` (the spike ran without them).
- The real feed over HTTPS from GitHub.
- The Developer ID path, and the ad hoc to Developer ID hand-over.
- The `build` job's check that the `release` environment is protected: it exists in `release.yml` but has only ever been skipped, because no Developer ID run happened.
- The contents of `Sparkle-2.11.0.tar.xz` (that it holds `bin/sign_update`) and its digest beyond GitHub's report.

## Goals, non-goals, anti-goals

Goals:

- An installed copy learns of a published release within a day of running, and installs it in place with one click.
- Only archives signed with the owner's key are ever installed.
- Only a `v*` tag run that a required reviewer of the `release` environment approved can read the key. Collaborators with write access, pull requests and branch runs cannot.
- The release routine stays one tag, one approval, one publish.

Non-goals: delta updates; beta channels; release notes inside the app; updating copies of 1.1 (they have no updater); Intel Macs; silent installs by default; a Developer ID now (ADR-0007 stays opt-in); checking in CI that a published release has an appcast.

Anti-goals:

- The private key anywhere but the `release` environment secret, the owner's Mac (optional) and the owner's offline backup. Never a repository secret, never a pull-request run, never a log.
- An updater that runs in a test build, a build from source, an Xcode run or a smoke run.
- An App Transport Security exception in the shipped app.
- Signing with `codesign --deep` (verifying with `--deep`, as `check()` does today, stays).
- Any change to the real app's bundle id, URL scheme or container.

## Approaches

Sparkle itself is settled. The open question was **where the private key lives and who signs**.

**A. CI signs. (Picked by the owner.)** The key is a secret in the protected `release` environment (`v*` tags only, owner approval). The job that makes the draft signs the zip and puts `appcast.xml` beside it. The flow stays tag, approve, check the draft, publish.
Costs: ad hoc releases gain an environment, a secret and an approval, which amends ADR-0008's "no secrets, no approval". The one key that can never be changed sits on GitHub, so the security of the GitHub accounts that can tag and approve (two-factor authentication, the `v*` tag ruleset that keeps tags to admins, the required reviewer) now guards every installed copy. The signing machine downloads `sign_update`.

**B. The owner signs on their Mac.** Rejected by the owner: the release flow stays in CI.

**C. A repository-level secret, no environment.** Rejected: any workflow run from any branch in the repository can read it. ADR-0007 rejected repository secrets for the same reason.

Also rejected:

- A home-made updater: a sandboxed app cannot replace itself; it would need its own unsandboxed helper and its own signature scheme.
- A notice that only opens the release page: the owner chose installing in place.
- Sparkle's `generate_appcast`: it wants a folder of archives and keeps history. One hand-written item is simpler, and the release is the only archive.
- Hosting the appcast on GitHub Pages or in the repository: a second thing to publish and keep in step. A release file is published with the release and covered by immutable releases.

## Design

### In the app

- **Package.** Sparkle 2.11.0 through Swift Package Manager, pinned by commit in `project.yml` like YouTubeKit (`revision: bef2743ccad93e1c04e70c44cd80252d90d2637f`, comment `# Tag 2.11.0.`). `scripts/check-packages.sh` also checks that `build/SourcePackages/checkouts/Sparkle` is at that commit. That is enough: the commit's `Package.swift` fixes the binary's checksum, and the package manager refuses a download that does not match it.
- **Updater.** `SPUStandardUpdaterController` with Sparkle's standard windows. **Call:** standard UI, nothing custom. The updater is created only when both hold: this is not a smoke run (`PlayerModel.smokeTestRequested` is false), and the bundle's `SUFeedURL` is not empty. Otherwise no updater exists and the menu items are absent.
- **Starting it.** A start failure must reach `Log.event` with its reason. The controller's own start only writes to Sparkle's log and shows Sparkle's "The updater failed to start" alert, so create the controller without starting it and start its `SPUUpdater` with the throwing call. Also log when the updater is skipped, and why (smoke run, no feed).
- **Feed address and public key** are build settings, in the pattern of `YTP_URL_SCHEME`:
  - `YTP_FEED_URL`, empty by default in `project.yml`.
  - `YTP_ED_PUBLIC_KEY`, the owner's real public key, committed in `project.yml` (it is public).
  - Info.plist: `SUFeedURL` = `$(YTP_FEED_URL)`, `SUPublicEDKey` = `$(YTP_ED_PUBLIC_KEY)`.

  Only `scripts/release.sh package` passes the real address, `https://github.com/MateuszPaulski/ai-youtube-player/releases/latest/download/appcast.xml`. So:
  - A plain `scripts/build-app.sh` build has no updater. It has `CFBundleVersion` 1, so with a feed it would see every release as newer and replace the developer's own build.
  - Xcode runs have no updater, for the same reason.
  - Test builds made with `release.sh package` add `YTP_FEED_URL=` to the documented override line (a later setting wins), so a `.dbg` copy never replaces itself with the release app.
- **Info.plist settings:**

  | Key | Value | Why |
  | --- | --- | --- |
  | `SUEnableInstallerLauncherService` | YES | Required for a sandboxed app. |
  | `SUEnableAutomaticChecks` | YES | **Call:** checks start without Sparkle's "check automatically?" question, because the owner asked for an app that updates itself. |
  | `SUAutomaticallyUpdate` | not set (NO) | **Call:** Sparkle asks before installing (window below). Its own checkbox lets each user choose silent installs. Silent by default is one key; the owner's to decide. |
  | `SUVerifyUpdateBeforeExtraction` | YES | **Call:** the key is the only trust anchor, so the archive is verified before it is unpacked. |
  | `SURequireSignedFeed` | YES | **Call:** the feed itself must be signed. Sparkle refuses to start with this on and the line above off. |
  | `SUSignedFeedFailureExpirationInterval` | 0 | **Call** (added while checking the source): by default, after a feed has failed its signature check for 20 days, Sparkle uses it again in a reduced mode (archives must still verify). 0 means a bad feed is never used. That default exists for key rotation, which this app cannot do, so 0 costs nothing. |
  | `SUAllowsPackageUpdates` | NO | Only an `.app` is ever shipped (key exists in 2.11.0). |
  | `SUEnableSystemProfiling` | not set (NO) | No system profile is ever sent. |

  Both `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` are untested by the spike. They must pass the end-to-end test, or be dropped with the reason recorded in the ADR.
- **Check timing (Sparkle's defaults).** The first launch with the updater checks at once. After that, a check is due 24 hours after the last one: at launch if one is overdue, otherwise while the app runs. A check is one GET of the feed address with no parameters. It sends a User-Agent with the app's name and version and Sparkle's version.
- **Sparkle's standard update window**, roughly:

  ```
  [app icon]  A new version of YT Player is available!
              YT Player 1.3 is now available—you have 1.2. Would you like to download it now?

              [ ] Automatically download and install updates in the future

  [Skip This Version]                     [Remind Me Later]  [Install Update]
  ```

  Install Update shows a small progress window ("Downloading update…", "Extracting update…", then "Ready to Install" with **Install and Relaunch**). The app quits, is replaced and opens again. A manual check with nothing newer says "You're up to date!" and "YT Player 1.3 is currently the newest version available."
- **Menus.** "Check for Updates…" in the app menu right after "About YT Player" (`CommandGroup(after: .appInfo)`), and in the menu-bar icon's menu. Disabled while Sparkle's `canCheckForUpdates` is false. Absent when there is no updater.
- **Entitlements.** `YTPlayer.entitlements` gains:
  - `com.apple.security.temporary-exception.mach-lookup.global-name` = [`$(PRODUCT_BUNDLE_IDENTIFIER)-spks`, `$(PRODUCT_BUNDLE_IDENTIFIER)-spki`];
  - `com.apple.security.cs.disable-library-validation` = true. What it gives up: the hardened runtime no longer refuses libraries that are neither Apple's nor signed by the same team. An ad hoc app has no team, so the check could only ever admit Apple's own libraries, and it must be off for Sparkle to load at all. The app stays sandboxed, and the sandbox still limits what loaded code can reach.
- **Tests target.** No file listed in the `YTPlayerTests` target in `project.yml` may import Sparkle: those sources are compiled into the test bundle without the package. Logic worth a unit test (for example "should the updater exist") goes in a small Sparkle-free file added to that list.
- **Windows.** The player window can be Always on Top (`.floating` level) and can go full screen. Requirement: Sparkle's update window and its progress window are visible and usable while Always on Top is on. How is left to the builder (Sparkle's user-driver delegate is told when it shows an update and when the session ends). Checked by hand.
- **Log.** Updater start, skip and the reason, and Sparkle errors go through `Log.event`, like the rest of the app. One delegate hook is enough: the end of each update cycle, `updater(_:didFinishUpdateCycleFor:error:)`, which carries any error from the feed, download, verification or install. Sparkle's abort hook reports the same errors, so it is not needed. In that hook, `SUNoUpdateError` means "no update" and `SUInstallationCanceledError` means the user cancelled; log those as such, not as failures. Log codes and short reasons, as the app does elsewhere.

### In the release pipeline

Both signing modes stay. Ad hoc is the default; Developer ID stays behind the repository variable `RELEASE_SIGNING=developer-id`, as ADR-0007 and ADR-0008 set it up. Both modes' draft jobs do the EdDSA signing and attach `appcast.xml`.

- **`release.sh check()`:**
  - The "no other code" rule becomes an exact allowlist: the main executable plus the five Sparkle paths above. Anything else, or any of the five missing, fails.
  - Each of the five must still be signed ad hoc with hardened runtime, must not have the app-sandbox entitlement, and must carry none of the app's entitlement keys. "No entitlements at all" would be wrong: Autoupdate has its own.
  - The app's own entitlements must equal the entitlements file with the bundle id filled in (read from the built app's Info.plist).
  - In Developer ID mode the helper rule is the Developer ID one below, not "ad hoc".
- **`release.sh sign --adhoc`:** fill the bundle id into a temporary copy of the entitlements file, then one non-deep `codesign --force --sign - --options runtime --entitlements <that file>` on the app only. Never `--deep`.
- **`release.sh sign --developer-id`** (ADR-0007's opt-in path, never run): with Sparkle inside, nested code must be signed inside-out with the Developer ID, `--options runtime --timestamp`, never `--deep`: `Installer.xpc`, `Downloader.xpc` (with `--preserve-metadata=entitlements`), `Autoupdate`, `Updater.app`, then `Sparkle.framework`, then the app. This follows Sparkle's sandboxing guide. Otherwise notarisation fails, and Sparkle's peer checks, which switch on once the helpers have a Team ID, reject the app. The app is signed with the same filled-in entitlements file as ad hoc. The script already picks the identity of team `APPLE_TEAM_ID` from the release keychain and checks `TeamIdentifier=$APPLE_TEAM_ID` after signing; the same check now covers the five helpers. This change updates the path and marks it **untested**: it cannot be run without a certificate.
- **`release.sh package`:**
  - Passes `YTP_FEED_URL=<the real address>` before the caller's settings, so a test build's `YTP_FEED_URL=` wins.
  - Fails if the key it builds with is empty: the last `YTP_ED_PUBLIC_KEY=` among the arguments, otherwise the one in `project.yml`.
  - Fails if the built app's `SUFeedURL` or `SUPublicEDKey` is not what was asked for: the last `YTP_FEED_URL=` or `YTP_ED_PUBLIC_KEY=` among the arguments, otherwise the real address and the `project.yml` key. A release without the key could never be updated.
  - `scripts/build-app.sh` also prints the feed address the built app has (or "none"), as it already prints the scheme, so a wrong build is visible.
- **`release.sh appcast --adhoc|--developer-id vX.Y`** (new; the seam both CI workflows run). Takes the re-signed zip in `dist/`, the mode (for `check()`'s helper rule, as `sign` and `draft` take it), the tag, and a key on standard input. In order, stopping at the first failure, before anything is uploaded:
  1. Refuse unless the key is non-empty and is base64 of exactly 32 bytes, checked by the script itself, so `sign_update` never sees a malformed key and never prints it.
  2. Unpack the app into a temporary folder and check it: `check()`; bundle id = `project.yml`'s; `CFBundleShortVersionString` = the tag's version; `SUPublicEDKey` = the expected key (`YTP_ED_PUBLIC_KEY` in `project.yml`, or the key given with `YTP_ED_PUBLIC_KEY=` for a pull-request run); `SUFeedURL` = the real address; no `NSAppTransportSecurity` key. Read `CFBundleVersion`.
  3. Sign the zip: `sign_update --ed-key-file - -p <zip>`, key on standard input. Its output is captured, never echoed on failure.
  4. Refuse unless that signature verifies against the app's own `SUPublicEDKey`, which is what every installed copy will do. Neither Sparkle tool can check against a given public key (finding 9), so a small Swift file using CryptoKit does it, run with `xcrun swift`. **Call:** CryptoKit, not Homebrew's OpenSSL (third-party code on the signing machine) and not `generate_keys -f` (it writes the key into the runner's keychain). A wrong secret fails the run here; it never ships a release that no copy accepts.
  5. Write `appcast.xml` with one item (below). Sign it in place with `sign_update --ed-key-file -`. Verify it with `sign_update --verify --ed-key-file - appcast.xml` (the key is now known to be the right one).

  The key never touches the disk, so there is no key file to delete. `xcrun swift` compiles one file from the tagged commit with Apple's toolchain; the job still resolves no packages and runs no XcodeGen or build, so ADR-0008's "runs no build tools" holds in that sense.
- **`scripts/install-sparkle-tools.sh`** (new, in the pattern of `scripts/install-xcodegen.sh`). Downloads `Sparkle-2.11.0.tar.xz` from Sparkle's GitHub release 2.11.0, checks it against a pinned SHA-256, unpacks `bin/` into `$RUNNER_TEMP` and puts it on the `PATH` of later steps. **Call:** the signing job takes `sign_update` from this pinned tarball, because it must not resolve packages. The builder downloads the tarball, recomputes the digest, records where it came from (GitHub reports `34940e60…b89e`, finding 8) and confirms that `bin/sign_update` is there. Local tools keep coming from the package's `bin/`.
- **`release.sh draft`:** refuses unless `appcast.xml` is in `dist/` next to the zip and `.sha256`, uploads all three (`--clobber` on a re-run, as today) and still prints the zip's SHA-256 in the run log. The ad hoc draft's notes gain one line: copies that are already installed update themselves.
- **`release.yml`:**
  - `build`: "Refuse unless the release environment is protected" now runs in both modes, not only `developer-id`. Reason: both jobs that may follow now name the `release` environment, and a job naming a missing environment creates it unprotected (`docs/development.md`, One-time setup). Whether its token (`actions: read`, `contents: read`) can read the environment endpoints has never been tested. The check fails closed: at worst the first tag is blocked and the builder adjusts it; it never lets a run through unprotected.
  - `release-adhoc`: gains `environment: release`. After "Re-sign ad hoc and check": "Select Xcode 27.2" (for `xcrun swift`; the job has no such step today); install the Sparkle tools; a step with `SPARKLE_ED_PRIVATE_KEY: ${{ secrets.SPARKLE_ED_PRIVATE_KEY }}` in its own `env:` only, which fails with a clear error when it is empty and otherwise runs `printf '%s\n' "$SPARKLE_ED_PRIVATE_KEY" | scripts/release.sh appcast --adhoc "$GITHUB_REF_NAME"`; then the draft upload. Its comment ("no environment, no secrets, no approval") changes.
  - `release` (Developer ID): the same two steps (with `appcast --developer-id`) after "Delete the keychain and key files" and before the upload, so the EdDSA signature covers the notarised, stapled zip.
  - **Call:** signing happens inside the job that makes the draft. The zip that is EdDSA-signed must be the exact final zip, taken from the job's own disk; a separate job reading the zip back from the draft would sign whatever someone with write access put there.
  - The package artifact is kept for 30 days: approve within that time in both modes, otherwise tag a new version.
- **`ci.yml`:** keeps packaging and re-signing every pull request, which now exercises the nested-code rules. It makes a throwaway key in the run (32 random bytes, no keychain), derives its public half with the same CryptoKit file and packages with `YTP_ED_PUBLIC_KEY=<that public half>`, so pull requests pass whether or not `project.yml` holds the real key yet. After `sign --adhoc` it installs the tools with `scripts/install-sparkle-tools.sh` and runs `release.sh appcast --adhoc` with the throwaway key on standard input. **Call:** pull-request CI uses the download script too, not the package's `bin/`, so the pinned digest and the exact signing path run on every pull request before they run on a tag.

### The appcast

One `<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">` with one `<channel>` and one `<item>`:

- `<title>`: `YT Player X.Y`.
- `<sparkle:version>`: the built app's `CFBundleVersion` (the commit count; it only grows, because the `main` ruleset forbids force pushes).
- `<sparkle:shortVersionString>`: `X.Y`.
- `<pubDate>`: now, RFC 822.
- `<sparkle:minimumSystemVersion>`: `14.0`.
- `<sparkle:hardwareRequirements>`: `arm64`. The name and value are right for 2.11.0. Sparkle only evaluates it in an Intel process, so it does nothing for an arm64-only app; it states the fact.
- `<link>` and `<sparkle:fullReleaseNotesLink>`: the release page, `https://github.com/MateuszPaulski/ai-youtube-player/releases/tag/vX.Y`.
- `<enclosure>`: `url` = the absolute **published** address `https://github.com/MateuszPaulski/ai-youtube-player/releases/download/vX.Y/YTPlayer-X.Y.zip` (built from the tag: a draft's download address differs, and relative links would resolve against GitHub's download servers), `length`, `type="application/octet-stream"`, `sparkle:edSignature`.

No release notes. **Call:** the update window shows the versions only. What 2.11.0 actually does with links: the update window shows no link to a release page. `sparkle:fullReleaseNotesLink` becomes a "Version History" button only on the "You're up to date!" alert. `<link>` is used only for an item without a download ("Learn More…"). An inline `<description>` would be covered by the feed's own signature (only separate notes files need signing of their own), so a one-line text pointing at the release page is the cheap alternative if the owner wants one.

Only the newest version is in the feed. A copy several versions behind goes straight to the newest.

### Publishing

Stays `gh release edit vX.Y --draft=false --latest`, by the owner, after checking the draft. No script. Publishing in the web UI is fine too, with "Set as the latest release" ticked: the appcast is already in every draft. Before publishing, in an empty folder (`gh release download vX.Y`):

- the draft holds exactly the zip, its `.sha256` and `appcast.xml`;
- `shasum -a 256 -c` passes, and the zip's digest equals the line in the run log;
- the appcast's `sparkle:shortVersionString` is the tag's version, its enclosure `url` names this tag's zip, and its `length` is the zip's size;
- the existing "Checking a download" steps.

After publishing: `curl -fsSL` of the feed address returns the same `appcast.xml` (`cmp`; allow a minute for GitHub's caches).

The EdDSA signature covers the exact zip, so a zip swapped in the draft after the run is refused by every installed copy. The run-log digest check is no longer what keeps the appcast safe. It stays because a swapped zip would still reach first-time downloaders, and once published it would be an immutable release that no copy can update to.

With the key still in the login keychain, and once `generate_keys -p` has shown it equals `YTP_ED_PUBLIC_KEY`, the owner can also check a draft by hand: `sign_update --verify <zip> <signature from the appcast>` and `sign_update --verify appcast.xml`.

### Owner's one-time setup

Only the owner can do these. They go in `docs/development.md`, Releasing.

1. Create and protect the `release` environment, the `v*` tag ruleset, the `main` ruleset and immutable releases (ADR-0007's one-time setup). Ad hoc releases did not need the environment until now; it must exist and be protected before any secret is set, and the `build` job now refuses to run without it.
2. Run `generate_keys` on the Mac (from the package's `bin/` after a build). It creates the key in the login keychain and prints the public key.
3. Put the public key in `project.yml` (`YTP_ED_PUBLIC_KEY`) and commit it. It is public; it may be pasted anywhere.
4. `generate_keys -x <file>`, then `gh secret set SPARKLE_ED_PRIVATE_KEY --env release < <file>` (never `--body`: it would land in the shell history). Store the file offline as the backup (password manager or encrypted disk) and delete the loose copy.

**Call:** the key may stay in the login keychain. It is harmless there, and it lets the owner check a draft or sign by hand in an emergency. The private key never goes into the repository, a repository secret, a pull-request run, a log, a chat or an agent session.

Sequencing: pull-request CI packages with its own throwaway key, so the implementation pull request can merge with `YTP_ED_PUBLIC_KEY` still empty in `project.yml`. A tag build packages without an override, so `package` refuses to build a release until the owner has committed the real key, and the signing step fails while `SPARKLE_ED_PRIVATE_KEY` is missing or does not match it. A missing secret fails the run; it never produces a release without an appcast. The builder never commits a key.

### Switching to Developer ID later

- **What the owner does:** ADR-0007's secrets in the `release` environment and `gh variable set RELEASE_SIGNING --body developer-id`. The environment and the Sparkle key secret are already there; the Sparkle key stays the same. Nothing changes in the app.
- **The hand-over:** installed ad hoc copies accept the first Developer ID build, because its archive verifies with the same EdDSA key and Sparkle does not compare the old and new signers. That one install is not an atomic swap (finding 12). macOS may ask once about the new signature (ADR-0008). A later change of team (another holder's certificate) is the same kind of hand-over.
- **After the switch:** the helpers get a Team ID, so Sparkle's XPC peer checks and 2.11's installer path restriction switch on. `disable-library-validation` can then be dropped, in a later version, not in the switching one.
- Whose certificate it is: the switch works with whichever team's certificate is in the environment's secrets, because nothing in the app is tied to a team, and `sign --developer-id` follows `APPLE_TEAM_ID`. Whose certificate may be used is its holder's decision, recorded in an ADR at switch time (ADR-0007 rejected using a company certificate without its holder's say).
- It all stays untested until a certificate exists.

### Who can release

Because the key lives in the `release` environment, whoever releases never handles it. A colleague can make releases once the owner makes them a repository admin (to push `v*` tags under the ruleset) and a required reviewer of `release`. Nothing in the app or the scripts changes. It widens the circle that can ship a signed update to every installed copy (Risks).

## What users see

- First install is unchanged: download, Applications, Open Anyway.
- From the first version that contains the updater, new versions are offered inside the app and install in place, with no Gatekeeper step. This was verified for a copy that was never quarantined; the quarantined-then-approved copy is the owner's manual check below.
- Copies of 1.1 have no updater: one more manual download.
- The app must be in Applications, or any folder the user can write to, not run from the unzipped download in place. A copy installed by another admin account may ask for an administrator password.
- README's "No telemetry" paragraph gains: at launch when a day has passed since the last check, and once a day while it runs, the app fetches the update feed from github.com. The request has no parameters and no identifiers beyond the app's and Sparkle's names and versions. When the user installs an update, it downloads the zip.
- `THIRD_PARTY_NOTICES.md` gains Sparkle 2.11.0's licence and the licences it bundles, all in Sparkle's `LICENSE` at that commit: bsdiff, sais-lite, orlp/ed25519 and Mark Hamlin's `SUSignatureVerifier.m`.

## Docs and records

- **ADR-0012** (the next free number; 0009 is unused and stays unused), "Updates through Sparkle, signed in CI", and a row in `ADR.md`. It amends ADR-0008 (ad hoc releases now use the `release` environment, one secret and the owner's approval; the environment check runs in both modes) and ADR-0007 (the bundle no longer holds one executable; nested code is signed inside-out). Consequences to record:
  - without the old key, the key cannot be changed without a Developer ID; with it, possibly (Risks), untested;
  - a lost key means a manual reinstall for everyone;
  - the key lives on GitHub: the accounts that can tag and approve `release` guard every installed copy;
  - `disable-library-validation`;
  - dependence on Sparkle's ad hoc allowances, so Sparkle upgrades are deliberate and re-run the end-to-end test;
  - how to remove it all: the package, the plist keys and entitlements, the menu items, `appcast`, the download script, the workflow steps, the `SPARKLE_ED_PRIVATE_KEY` secret and the docs; installed copies then stop being offered updates.
- **`docs/development.md`:** Requirements and the README build line (two packages, not one); Package pin; CI; Releasing (the `release` environment now needed in both modes, the `SPARKLE_ED_PRIVATE_KEY` secret, the one-time key setup, the backup, the pre-publish check, what to do if the key is lost or leaked, switching to Developer ID, adding a colleague); "Checking a download" gains the nested signatures; the test-build override line gains `YTP_FEED_URL=`; the end-to-end update test.
- **`README.md`:** install section, "No telemetry", the one-package sentence.
- **`release.sh`:** the ad hoc release notes text and the usage lines (`appcast`).

## Verification

1. Unit tests for any Sparkle-free logic (at least the rule for whether the updater exists).
2. CI runs the download script and `release.sh appcast` with a throwaway key on every pull request, and the new `check()` on every re-signed package.
3. A repeatable end-to-end test, documented in `docs/development.md` and scripted as far as is sensible, modelled on the spike. It needs no source edits (the spike edited `LinkCommand.schemes`; use `YTP_URL_SCHEME=aiytplayer-dbg`, which the app already accepts):
   - two test builds with a test bundle id (`.dbgN`) and consecutive build numbers (`CURRENT_PROJECT_VERSION=1001`, then `1002`);
   - a throwaway key made without the keychain: 32 random bytes, public key derived with CryptoKit;
   - a local feed; install in a scratch folder under `/Applications`; update;
   - the test may patch the built test app's Info.plist (local networking, the test feed address, the test public key) and re-sign it ad hoc with the filled-in entitlements, since it is a test copy. The shipped Info.plist has no ATS exception;
   - the spike's checks A–H: (A) the app launches; (B) check, download, verify and install run; (C) no prompts; (D) the installed copy has no quarantine attribute; (E) its signature is valid; (F) it relaunches as the new build; (G) the queue and History are kept; (H) an archive with an altered signature is refused and the old build keeps running;
   - now **with** the signed feed and verification before extraction on, plus: an unsigned feed is refused, and an altered feed is refused.
4. By the owner, by hand, before the updater is relied on:
   - the first tag run with the secret: download the draft's `appcast.xml` and zip and verify both against the public key before publishing: `sign_update --verify` with the key in the keychain (after `generate_keys -p` shows it equals `YTP_ED_PUBLIC_KEY`), or the CryptoKit file against `YTP_ED_PUBLIC_KEY`;
   - the real path once: a browser-downloaded, Open-Anyway-approved copy in `/Applications` updating from a real published release. In practice that is the second release that contains the updater;
   - Always on Top on, with the update window and the progress window.

## Risks

- **The key.** Lost: no installed copy can ever update itself again. Leaked: anyone who also controls what the feed address serves can run code on every copy. A leaked secret is permanent (no rotation). Anyone who can run a workflow in the `release` environment can read it: an admin who pushes a `v*` tag with a changed workflow, once a reviewer approves. That is why the tag ruleset and the required reviewer matter, and why the diff since the previous tag, workflows included, is read before approving in both modes. Reading 2.11.0's source, an update signed with the old key may carry a new public key (the validator checks the archive against the old key and does not compare keys), so after a leak the owner might move copies to a new key while still holding the old one. This is untested, not a documented Sparkle method, and an attacker with the key can do the same. `appcast` as designed would refuse such a release (it requires one key throughout), so it would need its own procedure. Treat a leak as permanent.
- **The GitHub accounts.** Whoever controls an account that can push `v*` tags and approve `release` can ship a signed update to every installed copy, by approving a run or by changing the workflow on a tag. Today that is the owner's account; the owner confirmed on 2026-12-18 that two-factor authentication is on (a fact on that date, not a guarantee). The tag ruleset keeps `v*` tags to admins, and the owner is the required reviewer. Adding a colleague widens that circle, and their account security (two-factor authentication) then matters as much.
- **Sparkle tightens its ad hoc allowances.** Upgrades are deliberate, pinned, and re-run the end-to-end test.
- **`disable-library-validation`.** Code that can write into the bundle could get a library loaded. The sandbox remains.
- **"Latest" can move.** If an older version's draft is ever published after a newer one and GitHub marks it "latest", the feed offers nothing new (Sparkle never installs a lower build). Publish with `--latest` and check the feed address afterwards.
- **Re-runs.** Re-running only the signing job signs the same build artifact again and replaces the zip, `.sha256` and `appcast.xml` together. A run that fails partway through the upload can leave a mixed draft; the pre-publish check (`length`, `.sha256`) catches it, and a re-run fixes it.
- **Interrupted playback.** Install and Relaunch quits the app; the user chooses when.
- **Unverified paths** listed above: the approved-quarantined copy, macOS 14 and 15, other Macs, the real HTTPS feed, the environment check, Developer ID and the hand-over to it.

## Left to the builder

- File and type names in Swift.
- How the menu items observe `canCheckForUpdates` under Swift 6.
- How the update and progress windows stay visible with Always on Top.
- The internal shape of `release.sh appcast`, of the CryptoKit file (derive a public key; verify a signature against a public key) and of `scripts/install-sparkle-tools.sh`, and the end-to-end script.
- The tarball's SHA-256, recomputed from a download and recorded with its source.
- Exact wording of the README, `docs/development.md` and the release notes, in the repository's existing tone.

## Owner's calls to confirm

1. **CI signs** (chosen by the owner; no longer a call).
2. **Sparkle's standard windows.** Alternative: a custom update UI.
3. **Automatic checks on, without asking** (`SUEnableAutomaticChecks` YES). Alternative: Sparkle asks on the second launch.
4. **Ask before installing** (`SUAutomaticallyUpdate` not set). Alternative: silent installs by default.
5. **Verify before extraction and a signed feed** (`SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`). Alternative: neither, as in the spike.
6. **Never use a feed that fails its signature** (`SUSignedFeedFailureExpirationInterval` 0). Alternative: Sparkle's 20-day fallback.
7. **No release notes in the update window.** Alternative: a one-line inline `<description>` pointing at the release page.
8. **Reuse the `release` environment for the key.** One approval per release, one place to protect. Alternative: a second environment for the key alone.
9. **Signing inside the job that makes the draft**, after re-signing (and notarising) and before the upload. Alternative: a separate signing job, which would have to read the zip back from the draft.
10. **`sign_update` from Sparkle's release tarball, pinned by SHA-256**, in both the release jobs and pull-request CI. Alternative: the package zip (`Sparkle-for-Swift-Package-Manager.zip`), whose digest the package pin already fixes, downloaded the same way.
11. **The key check with a CryptoKit file run by `xcrun swift`.** Alternative: Homebrew's OpenSSL on the signing machine, or importing the key into the runner's keychain.
12. **The key may stay in the owner's login keychain.** Alternative: delete it after the export, keeping only the secret and the offline backup.
