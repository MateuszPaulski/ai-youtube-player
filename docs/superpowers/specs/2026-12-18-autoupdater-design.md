# Autoupdater: updates through Sparkle, signed on the owner's Mac — design

Date: 2026-12-18
Status: awaiting owner's approval

Choices made by the orchestrator, not asked for by the owner, are marked **Call:**. Each one is listed at the end with its alternative, so the owner can overrule it.

## Intent and why

The owner asked: "Let's add an autoupdater. It should update the player after a GitHub release." Offered a small "new version available" notice or Sparkle, the owner chose Sparkle: the app installs the new version in place.

Today every new version means a manual download, a drag to Applications and Open Anyway again. With an updater, a copy that is already installed learns of a published release and replaces itself, with no Gatekeeper step.

## What exists today

- A `v*` tag on `main` runs `release.yml`. It builds an ad hoc signed zip and its `.sha256`, prints the SHA-256 in the run log and puts both on a **draft** release. The owner checks the draft and publishes it by hand: `gh release edit vX.Y --draft=false`.
- The ad hoc path holds no secrets (ADR-0008). Developer ID signing (ADR-0007) exists in the scripts but has never run.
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
8. Sparkle 2.11.0 is a binary package: `https://github.com/sparkle-project/Sparkle`, tag 2.11.0 = commit `bef2743ccad93e1c04e70c44cd80252d90d2637f`, minimum macOS 12. That commit's `Package.swift` fixes the binary's checksum (`f5328479…6c15`). Swift Package Manager still checks out the package repository under `build/SourcePackages/checkouts/Sparkle`; the spike's `workspace-state.json` records that revision and checksum. The command-line tools come in the same download, at `build/SourcePackages/artifacts/sparkle/Sparkle/bin/` (`sign_update`, `generate_keys`, `generate_appcast`); `sign_update` is universal.
9. `sign_update <file>` reads the private key from the login keychain (service `https://sparkle-project.org`, account `ed25519`); `--ed-key-file <file>` or `--ed-key-file -` (standard input) takes it from elsewhere; `-p` prints only the signature. `sign_update appcast.xml` signs a feed in place (an XML comment `<!-- sparkle-signatures: … -->`). `sign_update --verify` checks a signature against the public half of the key it loaded, **not** against a key you give it. `generate_keys` creates the key in the login keychain and prints the public key; `-p` prints the public key of the key already there; `-x <file>` exports the private key (base64 of a 32-byte seed); `-f <file>` imports one.
10. `SPUStandardUpdaterController` and `SPUUpdater` are `@MainActor` in Swift 6.
11. Sparkle's maintainers call the ad hoc allowances (no peer checks without a Team ID, since 2.7.2; no path restriction for an ad hoc installer, 2.11.0) development conveniences. A later Sparkle could tighten them.

Not verified:

- Starting from a copy that was quarantined and approved with Open Anyway, which is the real state of every user's copy.
- A copy directly in `/Applications/` on other Macs, and on macOS 14 and 15.
- `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` (the spike ran without them).
- The real feed over HTTPS from GitHub.
- The Developer ID path.

## Goals, non-goals, anti-goals

Goals:

- An installed copy learns of a published release within a day of running, and installs it in place with one click.
- Only archives signed with the owner's key are ever installed.
- A stolen GitHub account alone cannot push code to users.
- The release routine stays one tag plus one local command.

Non-goals: delta updates; beta channels; release notes inside the app; updating copies of 1.1 (they have no updater); Intel Macs; silent installs by default; a Developer ID (ADR-0007 stays opt-in); checking in CI that a published release has an appcast.

Anti-goals:

- The private key anywhere but the owner's Mac and the owner's offline backup.
- An updater that runs in a test build, a build from source, an Xcode run or a smoke run.
- An App Transport Security exception in the shipped app.
- Signing with `codesign --deep` (verifying with `--deep`, as `check()` does today, stays).
- Any change to the real app's bundle id, URL scheme or container.

## Approaches

Sparkle itself is settled. The open question is **where the private key lives and who signs**.

**A. CI signs.** The key is a secret in a protected GitHub environment (`v*` tags only, owner approval). A job signs the zip and writes the appcast into the draft. The flow stays tag, approve, check the draft, publish.
Costs: ad hoc releases gain an environment, a secret and an approval, which amends ADR-0008's "no secrets". The one key that can never be changed sits on GitHub, so whoever takes over the owner's GitHub account can ship a signed update to every installed copy. CI must also fetch `sign_update` on the signing machine.

**B. The owner signs on their Mac. (Picked. Orchestrator's recommendation; needs the owner's approval.)** The key stays in the owner's login keychain, plus an offline backup. CI holds nothing new: it still only makes the draft with the zip and `.sha256`. Publishing becomes one local command, `scripts/release.sh publish vX.Y`, in place of `gh release edit vX.Y --draft=false`. It fetches the draft's zip, checks it, signs it, writes and signs `appcast.xml`, uploads it to the draft and publishes.
Gains: a stolen GitHub account alone cannot ship an update.
Costs: a release needs the owner's Mac. A release published any other way (web UI, plain `gh release edit`) has no `appcast.xml`. The feed address then returns 404, and nobody is offered an update until the next properly published version, because an immutable release cannot be fixed afterwards.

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

- **`release.sh check()`:**
  - The "no other code" rule becomes an exact allowlist: the main executable plus the five Sparkle paths above. Anything else, or any of the five missing, fails.
  - Each of the five must still be signed ad hoc with hardened runtime, must not have the app-sandbox entitlement, and must carry none of the app's entitlement keys. "No entitlements at all" would be wrong: Autoupdate has its own.
  - The app's own entitlements must equal the entitlements file with the bundle id filled in (read from the built app's Info.plist).
  - In Developer ID mode the helper rule is the Developer ID one below, not "ad hoc".
- **`release.sh sign --adhoc`:** fill the bundle id into a temporary copy of the entitlements file, then one non-deep `codesign --force --sign - --options runtime --entitlements <that file>` on the app only. Never `--deep`.
- **`release.sh sign --developer-id`** (ADR-0007's opt-in path, never run): with Sparkle inside, nested code must be signed inside-out with the Developer ID, `--options runtime --timestamp`, never `--deep`: `Installer.xpc`, `Downloader.xpc` (with `--preserve-metadata=entitlements`), `Autoupdate`, `Updater.app`, then `Sparkle.framework`, then the app. This follows Sparkle's sandboxing guide. Otherwise notarisation fails, and Sparkle's peer checks, which switch on once the helpers have a Team ID, reject the app. The app is signed with the same filled-in entitlements file as ad hoc. `disable-library-validation` would no longer be needed there; dropping it is part of making that path real, not of this change. This change updates the path to match and marks it **untested**: it cannot be run without a certificate.
- **`release.sh package`:**
  - Passes `YTP_FEED_URL=<the real address>` before the caller's settings, so a test build's `YTP_FEED_URL=` wins.
  - Fails if the key it builds with is empty: the last `YTP_ED_PUBLIC_KEY=` among the arguments, otherwise the one in `project.yml`.
  - Fails if the built app's `SUFeedURL` or `SUPublicEDKey` is not what was asked for: the last `YTP_FEED_URL=` or `YTP_ED_PUBLIC_KEY=` among the arguments, otherwise the real address and the `project.yml` key. A release without the key could never be updated.
  - `scripts/build-app.sh` also prints the feed address the built app has (or "none"), as it already prints the scheme, so a wrong build is visible.
- **`release.yml`:** the file does not change and gains no secrets. Its behaviour changes through the scripts: `build-app.sh` checks both packages, `package` sets and checks the feed and key, `sign --adhoc` uses the new `check()`. The ad hoc draft's notes (in `release.sh`) gain one line: copies that are already installed update themselves.
- **`ci.yml`:** keeps packaging and re-signing every pull request, which now exercises the nested-code rules. It generates a throwaway key in the run (no keychain) and packages with `YTP_ED_PUBLIC_KEY=<its public half>`, so pull requests pass whether or not `project.yml` holds the real key yet. After `sign --adhoc`, in the same job (the tools live in `build/`), it runs the appcast step with that key (`--ed-key-file`) on the re-signed zip and verifies the result against the key inside the app. So the part of `publish` that needs neither GitHub nor the keychain is tested end to end on every pull request.
- **The seam.** `publish` is two parts. An internal `appcast` step takes a zip, a version tag and a key source (keychain or key file); it unpacks and checks the app, signs the zip, writes and signs `appcast.xml`, and verifies both signatures with the key it was given and that this key's public half equals the app's `SUPublicEDKey`. `publish` wraps it with the GitHub steps and with the comparisons against `YTP_ED_PUBLIC_KEY` in `project.yml` (steps 5 and 6 below). The exact shape is the builder's.

### Publishing: `scripts/release.sh publish vX.Y`

Runs on the owner's Mac. Needs `gh` signed in and the key in the login keychain. Every check that fails stops the command before anything is uploaded.

1. Refuse unless the working tree is clean, the tag is `v$version` (`MARKETING_VERSION`), as `draft` requires, and `HEAD` is the commit that the tag names on GitHub (`git ls-remote`). Resolve packages and run `scripts/check-packages.sh`. Take `sign_update` and `generate_keys` from `build/SourcePackages/artifacts/sparkle/Sparkle/bin/`. **Call:** the tools come from the pinned package, not from a second pinned download; the package pin already fixes them by checksum.
2. Refuse unless the tag's release exists, is a draft and holds exactly the zip and its `.sha256`, or those two plus an `appcast.xml` from an earlier interrupted run (which it replaces).
3. Download both into a new temporary folder. Check the `.sha256`.
4. Refuse unless the zip's SHA-256 also equals the digest that the release workflow printed in its run log for that tag. The log is the copy that someone with write access cannot change by editing the draft. This was checked by hand for v1.1: `gh run view <run id> --log` shows, in job `release-adhoc`, the line `<64 hex digits>  YTPlayer-1.1.zip`, which equals the published zip's digest (the earlier "Expected Digest" line is the build artifact's, before re-signing; ignore it). Use the newest run of `release.yml` for that tag and its latest attempt, and refuse unless that run's head commit is `HEAD`: otherwise a moved tag could have built other code whose digest matches the draft. Logs expire after the repository's retention period, so publish soon after the run. If this proves impractical with `gh`, the builder stops and says so rather than dropping the check.
5. Unpack the app and check it: `check()`; bundle id = `project.yml`'s; `CFBundleShortVersionString` = the tag's version; `SUPublicEDKey` = `YTP_ED_PUBLIC_KEY`; `SUFeedURL` = the real address; no `NSAppTransportSecurity` key. Read `CFBundleVersion`.
6. Refuse unless the keychain key's public half (`generate_keys -p`) equals `YTP_ED_PUBLIC_KEY`. Without this a wrong keychain key would publish a release that no installed copy accepts, and that release can never be changed.
7. Sign the zip with `sign_update`. Write `appcast.xml` with one item (below). Sign it with `sign_update appcast.xml`.
8. Verify before uploading: the zip's signature and the feed's signature both verify with `sign_update --verify`, and the key it used is the one checked in step 6.
9. Upload `appcast.xml` to the draft. Publish (`gh release edit vX.Y --draft=false`, marked as latest).
10. Confirm that the feed address now serves the same `appcast.xml` (byte for byte), and that the enclosure address answers with the zip's length. Allow a short retry for GitHub's caches. If this fails, the release is already published: say so plainly and what to check.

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

### Owner's one-time setup

Only the owner can do these. They go in `docs/development.md`, Releasing.

1. Run `generate_keys` (from the package's `bin/` after a build). It creates the key in the login keychain and prints the public key.
2. Put the public key in `project.yml` (`YTP_ED_PUBLIC_KEY`) and commit it. It is public; it may be pasted anywhere.
3. Export a backup with `generate_keys -x <file>`, store it offline (password manager or encrypted disk) and delete the loose file.

The private key never goes into the repository, CI, a chat or an agent session.

Sequencing: pull-request CI packages with its own throwaway key, so the implementation pull request can merge with `YTP_ED_PUBLIC_KEY` still empty in `project.yml`. A tag build packages without an override, so `package` refuses to build a release until the owner has committed the real key: no version can ship without one. The builder never commits a key: a throwaway public key in `project.yml` would pass `package`, and only `publish` step 6 would catch it.

## What users see

- First install is unchanged: download, Applications, Open Anyway.
- From the first version that contains the updater, new versions are offered inside the app and install in place, with no Gatekeeper step. This was verified for a copy that was never quarantined; the quarantined-then-approved copy is the owner's manual check below.
- Copies of 1.1 have no updater: one more manual download.
- The app must be in Applications, or any folder the user can write to, not run from the unzipped download in place. A copy installed by another admin account may ask for an administrator password.
- README's "No telemetry" paragraph gains: at launch when a day has passed since the last check, and once a day while it runs, the app fetches the update feed from github.com. The request has no parameters and no identifiers beyond the app's and Sparkle's names and versions. When the user installs an update, it downloads the zip.
- `THIRD_PARTY_NOTICES.md` gains Sparkle 2.11.0's licence and the licences it bundles, all in Sparkle's `LICENSE` at that commit: bsdiff, sais-lite, orlp/ed25519 and Mark Hamlin's `SUSignatureVerifier.m`.

## Docs and records

- **ADR-0012** (the next free number; 0009 is unused and stays unused), "Updates through Sparkle, signed on the owner's Mac", and a row in `ADR.md`. It amends ADR-0007 and ADR-0008 where the bundle no longer holds one executable and where publishing becomes a script. ADR-0008's "no secrets" stays true. Consequences to record:
  - without the old key, the key cannot be changed without a Developer ID; with it, possibly (Risks), untested;
  - a lost key means a manual reinstall for everyone;
  - `disable-library-validation`;
  - dependence on Sparkle's ad hoc allowances, so Sparkle upgrades are deliberate and re-run the end-to-end test;
  - publishing any other way breaks the feed until the next version;
  - how to remove it all: the package, the plist keys and entitlements, the menu items, `publish`, the CI step and the docs; installed copies then stop being offered updates.
- **`docs/development.md`:** Requirements and the README build line (two packages, not one); Package pin; CI; Releasing (the `publish` command, the one-time key setup, the backup, what to do if the key is lost or leaked); "Checking a download" gains the nested signatures; the test-build override line gains `YTP_FEED_URL=`; the end-to-end update test.
- **`README.md`:** install section, "No telemetry", the one-package sentence.
- **`release.sh`:** the ad hoc release notes text and the usage lines.

## Verification

1. Unit tests for any Sparkle-free logic (at least the rule for whether the updater exists).
2. CI runs the appcast step with a throwaway key on every pull request, and the new `check()` on every re-signed package.
3. A repeatable end-to-end test, documented in `docs/development.md` and scripted as far as is sensible, modelled on the spike. It needs no source edits (the spike edited `LinkCommand.schemes`; use `YTP_URL_SCHEME=aiytplayer-dbg`, which the app already accepts):
   - two test builds with a test bundle id (`.dbgN`) and consecutive build numbers (`CURRENT_PROJECT_VERSION=1001`, then `1002`);
   - a throwaway key made without the keychain: 32 random bytes, public key derived with CryptoKit;
   - a local feed; install in a scratch folder under `/Applications`; update;
   - the test may patch the built test app's Info.plist (local networking, the test feed address, the test public key) and re-sign it ad hoc with the filled-in entitlements, since it is a test copy. The shipped Info.plist has no ATS exception;
   - the spike's checks A–H: (A) the app launches; (B) check, download, verify and install run; (C) no prompts; (D) the installed copy has no quarantine attribute; (E) its signature is valid; (F) it relaunches as the new build; (G) the queue and History are kept; (H) an archive with an altered signature is refused and the old build keeps running;
   - now **with** the signed feed and verification before extraction on, plus: an unsigned feed is refused, and an altered feed is refused.
4. By the owner, by hand, before the updater is relied on:
   - the real path once: a browser-downloaded, Open-Anyway-approved copy in `/Applications` updating from a real published release. In practice that is the second release that contains the updater;
   - Always on Top on, with the update window and the progress window.

## Risks

- **The key.** Lost: no installed copy can ever update itself again. Leaked: anyone who also controls what the feed address serves can run code on every copy. Reading 2.11.0's source, an update signed with the old key may carry a new public key (the validator checks the archive against the old key and does not compare keys), so after a leak the owner might move copies to a new key while still holding the old one. This is untested, not a documented Sparkle method, and an attacker with the key can do the same. `publish` as designed would refuse such a release (steps 5 and 6 require one key throughout), so it would need its own procedure. Treat a leak as permanent.
- **Sparkle tightens its ad hoc allowances.** Upgrades are deliberate, pinned, and re-run the end-to-end test.
- **`disable-library-validation`.** Code that can write into the bundle could get a library loaded. The sandbox remains.
- **Publishing another way** leaves the feed at 404 until the next properly published version. Copies keep working; they are just not offered updates.
- **"Latest" can move.** If an older version's draft is ever published after a newer one and GitHub marks it "latest", the feed offers nothing new (Sparkle never installs a lower build). `publish` marks its release as latest and confirms the feed.
- **Run-log expiry.** A draft older than the log retention cannot pass `publish` step 4: tag a new version.
- **Interrupted playback.** Install and Relaunch quits the app; the user chooses when.
- **Unverified paths** listed above: the approved-quarantined copy, macOS 14 and 15, other Macs, the real HTTPS feed, Developer ID.

## Left to the builder

- File and type names in Swift.
- How the menu items observe `canCheckForUpdates` under Swift 6.
- How the update and progress windows stay visible with Always on Top.
- The internal shape of the `appcast` and `publish` steps and of the end-to-end script.
- Exact wording of the README, `docs/development.md` and the release notes, in the repository's existing tone.

## Owner's calls to confirm

1. **Approach B, the owner signs on their Mac.** Alternative: A, CI signs with a secret in a protected environment.
2. **Sparkle's standard windows.** Alternative: a custom update UI.
3. **Automatic checks on, without asking** (`SUEnableAutomaticChecks` YES). Alternative: Sparkle asks on the second launch.
4. **Ask before installing** (`SUAutomaticallyUpdate` not set). Alternative: silent installs by default.
5. **Verify before extraction and a signed feed** (`SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`). Alternative: neither, as in the spike.
6. **Never use a feed that fails its signature** (`SUSignedFeedFailureExpirationInterval` 0). Alternative: Sparkle's 20-day fallback.
7. **No release notes in the update window.** Alternative: a one-line inline `<description>` pointing at the release page.
8. **`sign_update` from the pinned package.** Alternative: a second, separately pinned download of Sparkle's tools.
