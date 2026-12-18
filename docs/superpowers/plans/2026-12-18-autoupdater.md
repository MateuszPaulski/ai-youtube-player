# Autoupdater Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An installed YT Player learns of a published GitHub release and installs it in place through Sparkle. Each update is EdDSA-signed in the release workflow with a key that only an approved `v*` tag run can read.

**Architecture:** The app links Sparkle 2.11.0 and runs `SPUStandardUpdaterController` only when its build has a feed address and it is not a smoke run. `scripts/release.sh` gains the nested-code rules, a bundle id filled into the entitlements, feed and key checks in `package`, and a new `appcast` command. That command checks the re-signed zip, signs it with `sign_update` (key on standard input), verifies the signature with a CryptoKit file against the app's own public key, and writes and signs `appcast.xml`. Both release jobs run `appcast` inside the `release` environment. Pull-request CI runs it with a throwaway key.

**Tech Stack:** Swift 6 / SwiftUI / AppKit, Sparkle 2.11.0 (Swift Package Manager, binary), XcodeGen, bash, GitHub Actions, CryptoKit via `xcrun swift`.

**Spec:** `docs/superpowers/specs/2026-12-18-autoupdater-design.md` (approved 2026-12-18). Read it before any task; this plan argues from it and does not repeat its reasons.

## Global Constraints

- Sparkle: `https://github.com/sparkle-project/Sparkle`, `revision: bef2743ccad93e1c04e70c44cd80252d90d2637f`, comment `# Tag 2.11.0.`. Tools tarball: `https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz`, 16,349,972 bytes, digest reported by GitHub `34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e`.
- Feed address of real releases: `https://github.com/MateuszPaulski/ai-youtube-player/releases/latest/download/appcast.xml`. Enclosure: `https://github.com/MateuszPaulski/ai-youtube-player/releases/download/vX.Y/YTPlayer-X.Y.zip`. Release page: `https://github.com/MateuszPaulski/ai-youtube-player/releases/tag/vX.Y`.
- `YTP_ED_PUBLIC_KEY` stays `""` in `project.yml` in this whole PR. Nothing may need the owner's real key. Use throwaway keys only, made as `head -c 32 /dev/urandom | base64`. Never run `generate_keys`, which writes to the login keychain. Never print, log or commit a private key, throwaway ones included.
- Local builds use a test identity only, never the real one: `PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg`, plus `YTP_FEED_URL=` on `release.sh package`. This worktree (`.claude/worktrees/autoupdater`) is not the main checkout, so test builds may be made here. Never build the plain configuration locally; CI does that. Never touch `/Applications/YTPlayer.app`.
- The five Sparkle Mach-O files, relative to the app. Call this list **SPARKLE_CODE**:
  `Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle`, `…/Versions/B/Autoupdate`, `…/Versions/B/Updater.app/Contents/MacOS/Updater`, `…/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader`, `…/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer`.
- Never sign with `codesign --deep` (verifying with `--deep` stays). The shipped Info.plist has no `NSAppTransportSecurity`. The real app's bundle id (`pl.com.c1.ytplayer`), scheme (`aiytplayer`) and container do not change.
- No file listed under the `YTPlayerTests` target in `project.yml` may `import Sparkle`.
- Swift: Swift 6 strict concurrency; `SPUStandardUpdaterController`, `SPUUpdater` and their delegates are `@MainActor`. Log through `Log.event` with codes and short reasons, as the app does elsewhere.
- Shell: match `scripts/release.sh`. That means bash, `set -euo pipefail`, `cd "$(dirname "$0")/.."` where paths are repo-relative, errors through `fail()` as `release: …` (other scripts use their own prefix), and a comment only for what the code cannot show. Do not add a shell test framework.
- Unit tests: `xcodegen generate && xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test`, expecting `** TEST SUCCEEDED **`.
- ADR number 0012. 0009 stays unused. Records use the repo format: `# ADR-NNNN — Title`, `Date:`, `Status:`, `## Context`, `## Decision`, `## Consequences`, plus one row appended to `ADR.md`.
- `ci.yml` must be green after every commit. Before Task 1, the orchestrator pushes `autoupdater` and opens a **draft** PR against `main`, so CI runs on every push. Implementers commit; the orchestrator pushes after each task. A task is done only when CI on its commit is green.

## Review Focus

1. **A test copy made with `release.sh package … YTP_FEED_URL=`** must get no feed, or it replaces itself with the real release. Tested in Task 4, Step 6.
2. **A build with a blank, whitespace-only, missing or non-string `SUFeedURL`, or a smoke run,** must have no updater and no menu item. Tested in Task 3, Step 1 (`testDecide…`).
3. **The secret pasted with a trailing newline** must be accepted. A malformed secret must never appear in any output. Tested in Task 4, Step 6 (newline and echo cases).
4. **Sparkle errors with an underlying error** (offline at launch, a 404 feed before the first updater release) must give one `update failed …` line with both codes, not a crash or an alert. Tested in Task 3, Step 1 (`testCycleLine…`) and Task 6 (scenarios S1–S3).
5. **An Always on Top player window over Sparkle's windows**: the update window must stay reachable. Tested in Task 3, Step 1 (`testWindowFloats…`), plus the owner's manual check (spec, Verification 4).

## File Structure

| File | Task | Responsibility |
| --- | --- | --- |
| `scripts/install-sparkle-tools.sh` (new) | 1 | Download the pinned tarball, check its SHA-256 and put `bin/` on the PATH |
| `scripts/ed25519.swift` (new) | 1 | CryptoKit: a public key from a private key, and checking a signature against a given public key |
| `project.yml` | 2, 3 | Sparkle package and dependency, `YTP_FEED_URL`/`YTP_ED_PUBLIC_KEY` settings; test source list |
| `scripts/check-packages.sh` | 2 | Also checks Sparkle's checkout commit |
| `scripts/build-app.sh` | 2 | Also prints the built app's feed |
| `Sources/YTPlayer/Info.plist`, `YTPlayer.entitlements` | 2 | Sparkle keys, the mach-lookup exception, disabled library validation |
| `scripts/release.sh` | 2, 4, 5 | `check()`, `sign`, `package`, `appcast` (new), `draft`, notes, usage |
| `THIRD_PARTY_NOTICES.md`, `docs/adr/0012-updates-through-sparkle-signed-in-ci.md` (new), `ADR.md` | 2 | Licence, decision record |
| `Sources/YTPlayer/UpdaterRules.swift` (new) | 3 | Sparkle-free: whether to start, log lines, the window-level rule |
| `Sources/YTPlayer/AppUpdater.swift` (new) | 3 | Owns the Sparkle controller and delegates; menu state |
| `Tests/UpdaterRulesTests.swift` (new) | 3 | Unit tests for `UpdaterRules` |
| `Sources/YTPlayer/YTPlayerApp.swift`, `PlayerModel.swift`, `ContentView.swift` | 3 | Start the updater, menu items, window level |
| `scripts/write-appcast.sh` (new) | 4 | The one appcast template, used by `appcast` and the end-to-end test |
| `.github/workflows/ci.yml` | 4 | Throwaway key, tools, `appcast` |
| `.github/workflows/release.yml` | 5 | Environment check in both modes, signing steps |
| `scripts/e2e-update.sh` (new) | 6 | The end-to-end update test on a developer Mac |
| `README.md`, `docs/development.md` | 2–6 | Each task updates the sections its change touches |

---

### Task 1: Signing tools: tarball installer and CryptoKit key file

**Files:**
- Create: `scripts/install-sparkle-tools.sh`, `scripts/ed25519.swift`

**Interfaces:**
- Produces: `scripts/install-sparkle-tools.sh` takes no arguments. It downloads the tarball into `${RUNNER_TEMP:-$(mktemp -d)}/sparkle-2.11.0/`, checks it with `shasum -a 256 -c` against the pinned digest, and unpacks only the archive's `bin/` folder there. It appends that `bin` path to `${GITHUB_PATH:-/dev/null}` and prints it as its last line. It exits non-zero if the digest differs or `bin/sign_update` is missing. Pattern: `scripts/install-xcodegen.sh`.
- Produces: `scripts/ed25519.swift`, run as `xcrun swift scripts/ed25519.swift <command>`:
  - `public-key`: reads one line from stdin and drops a trailing `\r`/`\n`. That line must be base64 of exactly 32 bytes (an Ed25519 seed). Prints the base64 public key (44 characters) and a newline, then exits 0. Otherwise it prints `ed25519: the key is not base64 of 32 bytes` to stderr and exits 1.
  - `verify <public key base64> <signature base64> <file>`: exits 0 silently when the signature (64 bytes) verifies over the file's bytes with that key. It prints `ed25519: the signature does not verify` and exits 1 on failure, and prints `ed25519: usage: …` and exits 2 on bad arguments.
  - It never prints the key it read, in any case. It uses `Curve25519.Signing.PrivateKey(rawRepresentation:)` / `PublicKey(rawRepresentation:).isValidSignature(_:for:)`.

- [ ] **Step 1: Pin the digest.** Download the tarball by hand into a new, empty scratch folder. Run `shasum -a 256` on it and `stat -f %z` on it. Expected: digest `34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e` and size `16349972`. **If either differs, stop and report; do not pin another value.** Then list the archive with `tar -tJf … | grep '^\(\./\)\?bin/'` to find where `bin/` sits and confirm `bin/sign_update` is there. Write the script with that digest and a one-line source comment (the URL, "recomputed from a download on 2026-12-18, equals GitHub's reported digest").
- [ ] **Step 2: Run the installer.** Run `bin=$(scripts/install-sparkle-tools.sh | tail -1); lipo -archs "$bin/sign_update"`. Expected: `…: OK` from shasum, then `x86_64 arm64` (order may vary).
- [ ] **Step 3: Refuse a wrong digest.** Run it with the digest's last character changed in a scratch copy of the script. Expected: `shasum` prints `FAILED`, and the script exits non-zero before unpacking.
- [ ] **Step 4: Write `scripts/ed25519.swift`.** Then check it against RFC 8032 §7.1 TEST 1. Copy the hex values from https://www.rfc-editor.org/rfc/rfc8032#section-7.1 (do not type them from memory) and convert them to base64. `public-key` on the secret key must print the RFC's public key. `verify` with the RFC's public key and signature over an empty file must exit 0.
- [ ] **Step 5: Cross-check with Sparkle's tool.**
  ```bash
  key=$(head -c 32 /dev/urandom | base64); f=$(mktemp); head -c 100000 /dev/urandom > "$f"
  pub=$(printf '%s\n' "$key" | xcrun swift scripts/ed25519.swift public-key)
  sig=$(printf '%s\n' "$key" | "$bin/sign_update" --ed-key-file - -p "$f")
  xcrun swift scripts/ed25519.swift verify "$pub" "$sig" "$f"; echo "exit $?"     # exit 0
  printf x >> "$f"; xcrun swift scripts/ed25519.swift verify "$pub" "$sig" "$f"; echo "exit $?"   # ed25519: the signature does not verify / exit 1
  ```
- [ ] **Step 6: Refuse bad keys.** Run `head -c 31 /dev/urandom | base64 | xcrun swift scripts/ed25519.swift public-key`, the same with 33 bytes, and `echo 'not-base64-SECRETXYZ' | …`. Expected each time: `ed25519: the key is not base64 of 32 bytes`, exit 1, and `SECRETXYZ` nowhere in stdout or stderr.
- [ ] **Step 7: Commit.** `git add scripts/install-sparkle-tools.sh scripts/ed25519.swift && git commit -m "Add the pinned Sparkle tools installer and a CryptoKit Ed25519 helper"`. CI stays green (nothing calls them yet).

---

### Task 2: Sparkle in the bundle, signed and checked

One commit. `ci.yml` runs `package` and then `sign --adhoc`, so the package, the entitlements and the new `check()` must land together.

**Files:**
- Modify: `project.yml`, `scripts/check-packages.sh`, `scripts/build-app.sh`, `Sources/YTPlayer/Info.plist`, `Sources/YTPlayer/YTPlayer.entitlements`, `scripts/release.sh` (`check`, `sign`, new helper), `THIRD_PARTY_NOTICES.md`, `ADR.md`, `README.md`, `docs/development.md`
- Create: `docs/adr/0012-updates-through-sparkle-signed-in-ci.md`

**Interfaces:**
- Produces in `project.yml`:
  - Under `packages:`: `Sparkle` with the URL and revision from Global Constraints and the comment `# Tag 2.11.0.`.
  - Under the `YTPlayer` target: `- package: Sparkle` in `dependencies`, and `YTP_FEED_URL: ""` and `YTP_ED_PUBLIC_KEY: ""` next to `YTP_URL_SCHEME`.
  - In `release.sh`, `package` reads the key with `sed -n 's/^ *YTP_ED_PUBLIC_KEY: *"\(.*\)"$/\1/p' project.yml`, so keep that exact line shape.
- Produces in `Info.plist` (exact keys; keep `CFBundleURLTypes`):
  ```xml
  <key>SUFeedURL</key><string>$(YTP_FEED_URL)</string>
  <key>SUPublicEDKey</key><string>$(YTP_ED_PUBLIC_KEY)</string>
  <key>SUEnableInstallerLauncherService</key><true/>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SUSignedFeedFailureExpirationInterval</key><integer>0</integer>
  <key>SUAllowsPackageUpdates</key><false/>
  ```
  Leave these out: `SUAutomaticallyUpdate`, `SUEnableSystemProfiling`, `SUEnableDownloaderService`, `NSAppTransportSecurity`.
- Produces in `YTPlayer.entitlements`: the existing two keys, plus `com.apple.security.cs.disable-library-validation` = `<true/>`, plus `com.apple.security.temporary-exception.mach-lookup.global-name` = an array of `$(PRODUCT_BUNDLE_IDENTIFIER)-spks` and `$(PRODUCT_BUNDLE_IDENTIFIER)-spki`.
- Produces in `scripts/release.sh`:
  - `filled_entitlements <app> <out>`: writes the entitlements file with `$(PRODUCT_BUNDLE_IDENTIFIER)` replaced by the app's `CFBundleIdentifier`. It fails if that id is not `^[A-Za-z0-9.-]+$` or if `$(` remains in the output.
  - `check <app> --adhoc|--developer-id`, used by `sign` (Task 2) and `appcast` (Task 4), with these rules in order:
    1. The existing `codesign --verify --deep --strict`.
    2. The app has hardened runtime.
    3. The app's entitlements equal `filled_entitlements` (compared with `plutil -p`).
    4. The set of Mach-O files in the bundle (each path once; universal files list once) is exactly `Contents/MacOS/YTPlayer` plus SPARKLE_CODE.
    5. For each SPARKLE_CODE path: hardened runtime on; in `--adhoc` mode `Signature=adhoc`; in `--developer-id` mode `TeamIdentifier=$APPLE_TEAM_ID`; no entitlement key that the app's filled entitlements also have.
  - Exact failure texts, which the steps below grep for:
    - `release: unexpected code in the bundle: <path> …`
    - `release: missing code in the bundle: <path> …`
    - `release: hardened runtime is off: <path>`
    - `release: <path> is not signed ad hoc`
    - `release: <path> is not signed by team $APPLE_TEAM_ID`
    - `release: <path> has the app's entitlement <key>`
    - `release: entitlements differ from Sources/YTPlayer/YTPlayer.entitlements with the bundle id filled in`
  - `sign --adhoc`: one `codesign --force --sign - --options runtime --entitlements <filled file> "$app"`, nothing else signed.
  - `sign --developer-id` (**untested**; say so in a comment and in the docs): signs inside-out with `--force --sign "$identity" --keychain "$YTP_KEYCHAIN" --timestamp --options runtime`, in this order: `Installer.xpc`, `Downloader.xpc` (adds `--preserve-metadata=entitlements`), `Autoupdate`, `Updater.app`, `Sparkle.framework`, and then the app with `--entitlements <filled file>`. Then `check "$app" --developer-id`, then the existing team and authority checks.
- Produces in `scripts/build-app.sh`: after the scheme line, `update feed: <SUFeedURL>`, or `update feed: none` when it is empty.

- [ ] **Step 1: Add the package and app settings.** Make the `project.yml`, `Info.plist`, entitlements and `check-packages.sh` changes. `check-packages.sh` gains a second expected commit for `build/SourcePackages/checkouts/Sparkle`, with the same message shape as YouTubeKit's. Add the `build-app.sh` feed line.
- [ ] **Step 2: Build a test identity.** Run `scripts/build-app.sh PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg`. Expected: the build succeeds and prints `claims scheme: aiytplayer-dbg` and `update feed: none`. `git -C build/SourcePackages/checkouts/Sparkle rev-parse HEAD` equals the pin. Then `find build/Build/Products/Release/YTPlayer.app -type f -exec file {} + | grep Mach-O | grep -v 'for architecture'` lists exactly the app's executable plus SPARKLE_CODE. For each SPARKLE_CODE path, `codesign -dvv` shows `Signature=adhoc` and `runtime` in `flags=`. **If Xcode's copy step stripped runtime from `Versions/B/Sparkle`, stop and report**: the spec allows only one non-deep `codesign` on the app.
- [ ] **Step 3: Rewrite `check()` and `sign`** to the Interfaces above. Update the usage comment lines at the top of `release.sh` for `sign`.
- [ ] **Step 4: Package and sign the test identity.** Run `scripts/release.sh package PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg && scripts/release.sh sign --adhoc`. Expected: it prints `dist/YTPlayer-1.1.zip` and exits 0. Unzip into a scratch folder. `codesign -d --entitlements - --xml YTPlayer.app | plutil -p -` shows `"pl.com.c1.ytplayer.dbg8-spks"` and `"pl.com.c1.ytplayer.dbg8-spki"`, with no literal `$(`.
- [ ] **Step 5: Launch the re-signed copy** (library validation, sandbox). From that scratch folder, run `YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -smokeTest YES`. Expected: the documented lines, ending in `smoke ok`, exit 0. A `Library Validation failed` crash means the entitlement is missing.
- [ ] **Step 6: Negative runs.** For each case, start from the signed `dist/YTPlayer-1.1.zip` (keep a copy). Unzip it to a scratch folder, change it as described, re-zip with `ditto -c -k --keepParent YTPlayer.app dist/YTPlayer-1.1.zip`, and run `scripts/release.sh sign --adhoc`. Each must exit 1 with the given text:
  - (a) `cp /usr/bin/true YTPlayer.app/Contents/Resources/extra-tool` gives `release: unexpected code in the bundle: Contents/Resources/extra-tool`.
  - (b) Delete `…/Versions/B/XPCServices/Downloader.xpc`, then `codesign -f -s - -o runtime YTPlayer.app/Contents/Frameworks/Sparkle.framework` to re-seal the framework. This gives `release: missing code in the bundle: …/Downloader.xpc/Contents/MacOS/Downloader`.
  - (c) `codesign -f -s - -o runtime --entitlements <filled entitlements of .dbg8> …/XPCServices/Installer.xpc`, then re-seal the framework. This gives `release: …/Installer.xpc/Contents/MacOS/Installer has the app's entitlement com.apple.security.app-sandbox` (or another app key).
  - (d) `codesign -f -s - …/Versions/B/Updater.app` (no `-o runtime`), then re-seal the framework. This gives `release: hardened runtime is off: …/Updater.app/Contents/MacOS/Updater`.
  - Also run `bash -n scripts/release.sh`. It must print nothing.
- [ ] **Step 7: Records and docs.**
  - **`THIRD_PARTY_NOTICES.md`:** change the intro to "links two packages". Add `## Sparkle 2.11.0` with the URL, `(commit bef2743ccad93e1c04e70c44cd80252d90d2637f), file LICENSE`, and the text of `git -C build/SourcePackages/checkouts/Sparkle show bef2743ccad93e1c04e70c44cd80252d90d2637f:LICENSE` in a fenced block, unchanged. The file includes bsdiff, sais-lite, orlp/ed25519 and `SUSignatureVerifier.m`; check that `diff` against that output is empty.
  - **ADR-0012:** "Updates through Sparkle, signed in CI", Date 2026-12-18, Status proposed. Context and Decision come from the spec's Intent, Approach A and Design. It amends ADR-0008 (ad hoc releases now use the `release` environment, one secret and an approval; the environment check runs in both modes) and ADR-0007 (nested code, signed inside-out). Consequences: the six bullets of the spec's "Docs and records". Do not edit ADR-0007 or ADR-0008.
  - **`ADR.md`:** append `| [ADR-0012](docs/adr/0012-updates-through-sparkle-signed-in-ci.md) | 2026-12-18 | proposed | Updates through Sparkle, signed in CI |`.
  - **`README.md`:** the build sentence says it fetches two packages.
  - **`docs/development.md`:**
    - Requirements: two packages, YouTubeKit and Sparkle.
    - The `build-app.sh` paragraph: it checks both pins and prints the feed.
    - Package pin: Sparkle's pin and its check. The commit's `Package.swift` fixes the binary's checksum.
    - Checking a download: a loop over SPARKLE_CODE with `codesign -dv --verbose=4`, expecting `Signature=adhoc` and `runtime`.
- [ ] **Step 8: Run the unit tests.** Expected: `** TEST SUCCEEDED **`.
- [ ] **Step 9: Commit.** Use `git add project.yml scripts/check-packages.sh scripts/build-app.sh scripts/release.sh Sources/YTPlayer/Info.plist Sources/YTPlayer/YTPlayer.entitlements THIRD_PARTY_NOTICES.md ADR.md docs/adr/0012-updates-through-sparkle-signed-in-ci.md docs/development.md README.md`, then `git commit -m "Ship Sparkle 2.11.0 in the bundle; check nested code and fill the bundle id into the entitlements"`. CI must be green: "Re-sign the downloaded package (ad hoc)" passes the new `check()`.

---

### Task 3: The updater in the app

**Files:**
- Create: `Sources/YTPlayer/UpdaterRules.swift`, `Sources/YTPlayer/AppUpdater.swift`, `Tests/UpdaterRulesTests.swift`
- Modify: `project.yml` (add `Sources/YTPlayer/UpdaterRules.swift` to `YTPlayerTests` sources; never `AppUpdater.swift`), `Sources/YTPlayer/YTPlayerApp.swift`, `Sources/YTPlayer/PlayerModel.swift`, `Sources/YTPlayer/ContentView.swift`, `README.md`, `docs/development.md`

**Interfaces:**
- Produces (Sparkle-free, `UpdaterRules.swift`, imports Foundation only):
  ```swift
  enum UpdaterRules {
      enum Decision: Equatable { case start, skip(reason: String) }   // reasons: "smoke", "nofeed"
      static func decide(smokeTest: Bool, feedURL: Any?) -> Decision    // smoke wins; a feed that is not a String or is blank after trimming whitespace is "nofeed"
      static func skipLine(_ reason: String) -> String                  // "updater skipped reason=<reason>"
      static func startFailedLine(_ error: NSError) -> String           // "updater start failed error=<domain>:<code> <localizedDescription>"
      static func cycleLine(_ error: NSError?) -> String                // see tests
      static func windowFloats(alwaysOnTop: Bool, sparkleWindowShown: Bool) -> Bool
  }
  ```
  The other log line is `updater started`. Task 6 greps `updater started`, `updater skipped reason=`, `update check done`, `update failed error=` and `store saved`/`store loaded`.
- Produces (`AppUpdater.swift`, imports Sparkle): `@MainActor @Observable final class AppUpdater: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate`. If the macro clashes with `NSObject`, keep the two properties in a small `@Observable` object that it owns, and say so in the report. Its state:
  - `private(set) var isAvailable: Bool`: true from `init` when `decide` gives `.start`; false after a start failure.
  - `private(set) var canCheckForUpdates: Bool`: mirrors `SPUUpdater.canCheckForUpdates`.
  - `init(model: PlayerModel)`: decides only and creates nothing.
  - `func start()`: called from `AppDelegate.applicationDidFinishLaunching`. It logs the skip line, or creates `SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)` and calls `try controller.updater.start()`. That throwing call is what the spec requires instead of the controller's own `startUpdater()`. It logs `updater started` or the start-failed line. On failure it drops the controller and sets `isAvailable = false`.
  - `func checkForUpdates()`: calls `controller?.checkForUpdates(nil)`.
  - Delegate: `updater(_:didFinishUpdateCycleFor:error:)` logs `UpdaterRules.cycleLine(error as NSError?)`. Do not implement the abort hook.
- Produces in `PlayerModel`: `var sparkleWindowShown = false`. `AppUpdater` sets it to `sessionShown || alertShown`:
  - `sessionShown`: true from `standardUserDriverWillHandleShowingUpdate(_:forUpdate:state:)` when its first argument is true; false at `standardUserDriverWillFinishUpdateSession()`.
  - `alertShown`: true between `standardUserDriverWillShowModalAlert()` and `standardUserDriverDidShowModalAlert()`.
  - `ContentView` passes `alwaysOnTop: UpdaterRules.windowFloats(alwaysOnTop: alwaysOnTop, sparkleWindowShown: model.sparkleWindowShown)` to `WindowAccessor`.
- Produces in `YTPlayerApp.swift`:
  - `AppDelegate.updater: AppUpdater`, made in `AppDelegate` with its `model`.
  - Menu item "Check for Updates…" in `CommandGroup(after: .appInfo)`.
  - The same item in `MenuBarExtra` after "Allow Links from Other Apps" and before its `Divider()`.
  - Both items exist only `if delegate.updater.isAvailable` and use `.disabled(!delegate.updater.canCheckForUpdates)`.
  - How `canCheckForUpdates` is observed under Swift 6 is the builder's choice (spec, Left to the builder). Sparkle changes it on the main thread.

- [ ] **Step 1: Write the failing tests** in `Tests/UpdaterRulesTests.swift` (XCTest, the style of `PlayerKindTests`). `feed` is the real feed address.
  ```swift
  func testDecideStartsOnlyWithAFeedOutsideSmokeRuns() {
      XCTAssertEqual(UpdaterRules.decide(smokeTest: false, feedURL: feed), .start)
      XCTAssertEqual(UpdaterRules.decide(smokeTest: true, feedURL: feed), .skip(reason: "smoke"))
      XCTAssertEqual(UpdaterRules.decide(smokeTest: true, feedURL: nil), .skip(reason: "smoke"))
      for blank: Any? in [nil, "", "  \n", 42] { XCTAssertEqual(UpdaterRules.decide(smokeTest: false, feedURL: blank), .skip(reason: "nofeed")) }
      XCTAssertEqual(UpdaterRules.skipLine("nofeed"), "updater skipped reason=nofeed")
  }
  func testCycleLineNamesNoUpdateCancelAndFailures() {
      XCTAssertEqual(UpdaterRules.cycleLine(nil), "update check done")
      XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 1001)), "update none")
      XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 4007)), "update cancelled")
      XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 1000)), "update failed error=SUSparkleErrorDomain:1000")
      XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: NSURLErrorDomain, code: 1001)), "update failed error=NSURLErrorDomain:1001")
      let offline = NSError(domain: NSURLErrorDomain, code: -1009)
      XCTAssertEqual(UpdaterRules.cycleLine(NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSUnderlyingErrorKey: offline])),
                     "update failed error=SUSparkleErrorDomain:2001 underlying=NSURLErrorDomain:-1009")
  }
  func testStartFailedLineCarriesTheReason() {
      let error = NSError(domain: "SUSparkleErrorDomain", code: 5, userInfo: [NSLocalizedDescriptionKey: "bad key"])
      XCTAssertEqual(UpdaterRules.startFailedLine(error), "updater start failed error=SUSparkleErrorDomain:5 bad key")
  }
  func testWindowFloatsOnlyWhileNoSparkleWindowShows() {
      XCTAssertTrue(UpdaterRules.windowFloats(alwaysOnTop: true, sparkleWindowShown: false))
      XCTAssertFalse(UpdaterRules.windowFloats(alwaysOnTop: true, sparkleWindowShown: true))
      XCTAssertFalse(UpdaterRules.windowFloats(alwaysOnTop: false, sparkleWindowShown: false))
  }
  ```
- [ ] **Step 2: Confirm they fail.** Add the file to `project.yml`'s test sources and run the unit tests. Expected: they fail to compile, `cannot find 'UpdaterRules' in scope`.
- [ ] **Step 3: Implement `UpdaterRules.swift`.** Run the tests. Expected: `** TEST SUCCEEDED **`. Then run `{ ls Tests/*.swift; sed -n '/^  YTPlayerTests:/,$p' project.yml | sed -n 's/^ *- \(Sources\/.*\.swift\)$/\1/p'; } | xargs grep -l 'import Sparkle'`. Expected: no output.
- [ ] **Step 4: Implement `AppUpdater.swift` and wire it in.** Add `AppDelegate.applicationDidFinishLaunching` (calls `updater.start()`), the menu items, `sparkleWindowShown` and the `ContentView` change.
- [ ] **Step 5: Check the skip paths in a test build.** Run `scripts/build-app.sh PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg`. Expected: `update feed: none`.
  - Run `…/YTPlayer.app/Contents/MacOS/YTPlayer > "$log" 2>&1 &`, wait 5 s, then `kill` it. Expected: `$log` has `updater skipped reason=nofeed`.
  - Smoke run (`-url "https://youtu.be/aqz-KE-bpKQ" -smokeTest YES`). Expected: `updater skipped reason=smoke` and `smoke ok`.
- [ ] **Step 6: Check a started updater.** Build again with the extra settings `YTP_FEED_URL=https://127.0.0.1:9/appcast.xml "YTP_ED_PUBLIC_KEY=<throwaway public key made with Task 1's file>"`. Run the executable as above with `-SULastCheckTime none` (this forces a check; see Task 6), wait 20 s, then `kill` it. Nothing listens on port 9. Expected: `updater started`, then one `update failed error=SUSparkleErrorDomain:…` line, with no crash. An `http://` feed would only log Sparkle's ATS warning at start (`SPUUpdater.m`, `checkIfConfiguredProperly…`); https keeps this run about the connection. Commit no throwaway feed or key.
  - **Manual check for the orchestrator or owner** (not possible from a shell): in this build "Check for Updates…" shows after "About YT Player" and in the menu-bar icon's menu, and is enabled once the cycle has ended. In the Step 5 build it is absent from both.
- [ ] **Step 7: Docs.**
  - **README "No telemetry":** the spec's sentence (feed fetched from github.com at launch when a day has passed and once a day while running, no parameters or identifiers beyond the app's and Sparkle's names and versions; the zip only when the user installs).
  - **README "Install the app":** from the first version with the updater, new versions are offered in the app and install in place. Keep the app in Applications or another folder you can write to. Copies of 1.1 need one more manual download.
  - **`docs/development.md`:** an "Updates" section. When the updater exists (a feed address and not a smoke run), the menu items, and the log lines (`updater started`, `updater skipped reason=smoke|nofeed`, `updater start failed …`, `update check done|none|cancelled|failed error=…`). Add `updater skipped reason=smoke` to the smoke-run line list where it actually appears. List the new test file's subject in Tests.
- [ ] **Step 8: Commit.** `git commit -m "Start Sparkle's standard updater when the build has a feed; Check for Updates… in both menus"`. CI green.

---

### Task 4: `package` feed/key checks, `release.sh appcast`, and pull-request CI

One commit: `package`'s empty-key refusal turns CI red unless `ci.yml` passes a throwaway key in the same commit.

**Files:**
- Create: `scripts/write-appcast.sh`
- Modify: `scripts/release.sh` (`package`, new `appcast`, usage), `.github/workflows/ci.yml`, `docs/development.md`

**Interfaces:**
- Consumes: `check <app> --adhoc|--developer-id` and `filled_entitlements` (Task 2), `scripts/ed25519.swift` and `scripts/install-sparkle-tools.sh` (Task 1).
- Produces: `scripts/write-appcast.sh <short version> <build> <enclosure url> <length> <ed signature> <release page url>` prints this to stdout:
  ```xml
  <?xml version="1.0" encoding="utf-8"?>
  <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
      <title>YT Player</title>
      <item>
        <title>YT Player $1</title>
        <link>$6</link>
        <sparkle:version>$2</sparkle:version>
        <sparkle:shortVersionString>$1</sparkle:shortVersionString>
        <sparkle:fullReleaseNotesLink>$6</sparkle:fullReleaseNotesLink>
        <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
        <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
        <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
        <enclosure url="$3" length="$4" type="application/octet-stream" sparkle:edSignature="$5"/>
      </item>
    </channel>
  </rss>
  ```
  It has no `<description>`. It fails unless it gets exactly 6 arguments, `$2` and `$4` are digits only, and `$5` is base64. Task 6 uses it too.
- Produces in `release.sh package`:
  - Calls `scripts/build-app.sh CURRENT_PROJECT_VERSION=… YTP_FEED_URL=<real feed> "$@"`.
  - The expected key is the last `YTP_ED_PUBLIC_KEY=` among `"$@"`, otherwise `project.yml`'s. If it is empty, the command fails before building with `release: no EdDSA public key: set YTP_ED_PUBLIC_KEY in project.yml or pass YTP_ED_PUBLIC_KEY=`.
  - After the build, `SUFeedURL` must equal the last `YTP_FEED_URL=` among `"$@"` (otherwise the real feed), and `SUPublicEDKey` must equal the expected key. Otherwise it fails with `release: the built app's SUFeedURL is "<v>", not "<expected>"` (likewise `SUPublicEDKey`).
- Produces `release.sh appcast --adhoc|--developer-id vX.Y [YTP_ED_PUBLIC_KEY=<base64>]`. The key comes on stdin and is read once with `IFS= read -r`. A trailing `\r` is dropped and extra lines are ignored. The command writes `dist/appcast.xml`. `--developer-id` needs `APPLE_TEAM_ID` in the environment (for `check`). Steps in order, stopping at the first failure:
  1. The key is non-empty (`release: no key on standard input`). Read it as `IFS= read -r key || true`, because `read` returns non-zero at end of input and `set -e` would otherwise exit before this message. It matches `^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$` and decodes to 32 bytes (`release: the key on standard input is not base64 of 32 bytes`). Never echo it.
  2. The tag is `v$version` (`release: the tag must be v$version`) and `$zip` exists (`release: $zip is missing; run sign first`).
  3. Unpack into `mktemp -d` and run `check <app> <mode>`. Then:
     - `CFBundleIdentifier` = `project.yml`'s (`release: a test build cannot be released`).
     - `CFBundleShortVersionString` = `$version` (`release: the app's version is <v>, not $version`).
     - `SUPublicEDKey` = the expected key: the `YTP_ED_PUBLIC_KEY=` argument, or else `project.yml`'s, or else `release: no EdDSA public key …` as in `package`. A mismatch fails with `release: the app's SUPublicEDKey is not the expected key`.
     - `SUFeedURL` = the real feed (`release: the app's SUFeedURL is not <real feed>`).
     - No `NSAppTransportSecurity` key (`release: the app has an NSAppTransportSecurity key`).
     - `CFBundleVersion` is digits only.
  4. `sig=$(printf '%s\n' "$key" | sign_update --ed-key-file - -p "$zip" 2>/dev/null)`, or else `release: sign_update could not sign $zip`. Its output is never shown. `sign_update` is taken from `PATH`; when it is missing, fail with `release: sign_update not found; run scripts/install-sparkle-tools.sh`.
  5. `xcrun swift scripts/ed25519.swift verify "<app's SUPublicEDKey>" "$sig" "$zip"`, or else `release: the zip's signature does not verify with the app's SUPublicEDKey; SPARKLE_ED_PRIVATE_KEY is not the key for YTP_ED_PUBLIC_KEY`.
  6. Write `dist/appcast.xml` with `write-appcast.sh "$version" <CFBundleVersion> <enclosure url> $(stat -f %z "$zip") "$sig" <release page url>`. Sign it in place with `printf '%s\n' "$key" | sign_update --ed-key-file - dist/appcast.xml`, output discarded. Then run `printf '%s\n' "$key" | sign_update --verify --ed-key-file - dist/appcast.xml`, or else `release: appcast.xml's signature does not verify`. Delete `dist/appcast.xml` on any failure after it is written.
  7. Print `dist/appcast.xml`.

  The key never touches the disk.
- Produces in `ci.yml` (after "Generate the Xcode project", before packaging):
  - A step "Make a throwaway update key". It writes `head -c 32 /dev/urandom | base64` to `$RUNNER_TEMP/throwaway-ed25519.key` and a second one to `$RUNNER_TEMP/wrong-ed25519.key`, and puts the first one's public key into `$GITHUB_ENV` as `THROWAWAY_ED_PUBLIC_KEY` (via `xcrun swift scripts/ed25519.swift public-key`).
  - Packaging becomes `scripts/release.sh package "YTP_ED_PUBLIC_KEY=$THROWAWAY_ED_PUBLIC_KEY"`.
  - After "Re-sign the downloaded package (ad hoc)": "Install the Sparkle tools" (`scripts/install-sparkle-tools.sh`).
  - Then "Refuse a key that does not match". Run `appcast` with `wrong-ed25519.key`; the step fails if that run succeeds or if `dist/appcast.xml` exists afterwards. This is the only place step 5 can be exercised, because it needs the plain build.
  - Then "Sign the update with the throwaway key": `scripts/release.sh appcast --adhoc "v${{ steps.version.outputs.version }}" "YTP_ED_PUBLIC_KEY=$THROWAWAY_ED_PUBLIC_KEY" < "$RUNNER_TEMP/throwaway-ed25519.key"`.

- [ ] **Step 1: Write `write-appcast.sh`.** Check it: `scripts/write-appcast.sh 1.2 345 https://x/y.zip 10 AAAA https://x/p | xmllint --noout -` exits 0. `scripts/write-appcast.sh 1.2 34a …` exits 1. Then check the feed-signing round trip that `appcast` step 6 relies on, with Task 1's `bin` and a throwaway `$key`:
  - Write a feed to a scratch `a.xml` and run `printf '%s\n' "$key" | sign_update --ed-key-file - a.xml`. Expected: `a.xml` gains a `<!-- sparkle-signatures:` comment.
  - `printf '%s\n' "$key" | sign_update --verify --ed-key-file - a.xml` exits 0.
  - Change one character of the `<title>` and run it again. It exits non-zero.
- [ ] **Step 2: Implement `package`'s feed and key handling, `appcast`, and the usage lines.** Add `appcast` to the header comment and `$usage`.
- [ ] **Step 3: An empty key is refused before building.** Run `scripts/release.sh package PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg YTP_FEED_URL=` with `project.yml`'s key empty. Expected: `release: no EdDSA public key: …`, exit 1, and no `xcodebuild` output.
- [ ] **Step 4: Make a throwaway key.** `key=$(head -c 32 /dev/urandom | base64); pub=$(printf '%s\n' "$key" | xcrun swift scripts/ed25519.swift public-key)`.
- [ ] **Step 5: Package and sign a test build.** `scripts/release.sh package PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg YTP_FEED_URL= "YTP_ED_PUBLIC_KEY=$pub" && scripts/release.sh sign --adhoc`. Expected: `update feed: none`, then the zip path.
- [ ] **Step 6: Negative runs with that test build.** Put `bin` from Task 1 on `PATH`. Each run must exit 1 and leave no `dist/appcast.xml`:
  - (Review Focus 1) `plutil -extract SUFeedURL raw` on the packaged app prints an empty line. A test copy never gets the real feed.
  - `head -c 31 /dev/urandom | base64 | scripts/release.sh appcast --adhoc v1.1` gives `release: the key on standard input is not base64 of 32 bytes`. So do the 33-byte case and `echo 'SECRETXYZ' | …`. Run that last one with `2>&1 | grep -c SECRETXYZ`; it must print `0`.
  - `: | scripts/release.sh appcast --adhoc v1.1` gives `release: no key on standard input`.
  - (Review Focus 3) `printf '%s\n\n' "$key" | scripts/release.sh appcast --adhoc v1.1 "YTP_ED_PUBLIC_KEY=$pub"` gets past the key check and stops at `release: a test build cannot be released`.
  - `printf '%s\n' "$key" | scripts/release.sh appcast --adhoc v9.9` gives `release: the tag must be v1.1`.
  - Entitlements: unzip `dist/YTPlayer-1.1.zip`, run `codesign -f -s - -o runtime --entitlements Sources/YTPlayer/YTPlayer.entitlements YTPlayer.app` (the raw file, with `$(`), and re-zip. `appcast` then gives `release: entitlements differ from … with the bundle id filled in`. Restore the signed zip afterwards.
  - Also `bash -n scripts/release.sh`.
- [ ] **Step 7: Edit `ci.yml` and the docs.**
  - **CI paragraph:** throwaway key, tools from the pinned tarball, `appcast` on every pull request, the wrong-key refusal.
  - **"Packaging without a certificate":** the override line gains `YTP_FEED_URL=` and `"YTP_ED_PUBLIC_KEY=$pub"`, with the two-line throwaway-key recipe from Step 4. It never uses `generate_keys`.
- [ ] **Step 8: Commit.** `git commit -m "release.sh appcast signs the zip and the feed; package refuses a build without a key; CI signs with a throwaway key"`. Expected CI: "Refuse a key that does not match" passes (the run failed as it should) and "Sign the update with the throwaway key" prints `dist/appcast.xml`. **This is the positive run of `appcast`.** A plain build may not be made locally, so the loop is: the orchestrator pushes this commit, and if CI fails, gives the failing step's log back to this task's implementer, who fixes it in a follow-up commit. Task 5 starts only after CI is green.

---

### Task 5: Release workflow, `draft`, and release docs

**Files:**
- Modify: `.github/workflows/release.yml`, `scripts/release.sh` (`draft`, `adhoc_notes`, usage), `docs/development.md` (Releasing and its subsections)

**Interfaces:**
- Consumes: `release.sh appcast` (Task 4), `scripts/install-sparkle-tools.sh` (Task 1).
- Produces in `release.sh draft`:
  - After the tag and `.sha256` checks and before any `gh` call: `[ -f dist/appcast.xml ] || fail "dist/appcast.xml is missing; run appcast first"`.
  - Both `gh release upload … --clobber` and `gh release create …` take `"$zip" "$zip.sha256" dist/appcast.xml`.
  - It still prints the zip's SHA-256 first.
  - `adhoc_notes` gains one line, worded by the implementer: copies with the updater (from this version on) offer the next versions themselves; copies of 1.1 must be replaced by hand.
- Produces in `release.yml`:
  - `build`: "Refuse unless the release environment is protected" loses its `if:`, so it runs in both modes.
  - `release-adhoc`:
    - Gains `environment: release`.
    - Its comment drops "no environment, no secrets, no approval" and says that the job holds the EdDSA key.
    - After "Re-sign ad hoc and check": "Select Xcode 27.2" (same command as the `release` job), then "Install the Sparkle tools" (`scripts/install-sparkle-tools.sh`).
    - Then "Sign the update (EdDSA)". Its `env:` holds only `SPARKLE_ED_PRIVATE_KEY: ${{ secrets.SPARKLE_ED_PRIVATE_KEY }}`. It runs `[ -n "$SPARKLE_ED_PRIVATE_KEY" ] || { echo "::error::SPARKLE_ED_PRIVATE_KEY is missing in the release environment"; exit 1; }` and then `printf '%s\n' "$SPARKLE_ED_PRIVATE_KEY" | scripts/release.sh appcast --adhoc "$GITHUB_REF_NAME"`.
    - Then the existing upload.
  - `release` (Developer ID): after "Delete the keychain and key files", the same two steps with `appcast --developer-id`. The signing step's `env:` also holds `APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}`, which `check()` needs.
  - Every step that reads `SPARKLE_ED_PRIVATE_KEY` lists it in its own `env:` only, never at job or workflow level.

- [ ] **Step 1: Edit `draft` and `adhoc_notes`.** Run `rm -f dist/appcast.xml; touch dist/YTPlayer-1.1.zip.sha256; scripts/release.sh draft --adhoc v1.1`. Expected: `release: dist/appcast.xml is missing; run appcast first`, exit 1, no `gh` call. The `.sha256` check comes first, so make it exist. Delete the touched file afterwards.
- [ ] **Step 2: Edit `release.yml`.** Check it with `actionlint .github/workflows/release.yml` if `actionlint` is installed; otherwise run `ruby -ryaml -e 'YAML.load_file(".github/workflows/release.yml")'`. Expected: no output. Then confirm `grep -n 'SPARKLE_ED_PRIVATE_KEY' .github/workflows/release.yml` shows only the two steps' `env:` lines and their `run:` bodies.
- [ ] **Step 3: Update `docs/development.md` Releasing** from the spec's "In the release pipeline", "Publishing", "Owner's one-time setup", "Switching to Developer ID later" and "Who can release":
  - The `release` environment is now needed and checked in both modes; ad hoc runs need the owner's approval. The `SPARKLE_ED_PRIVATE_KEY` secret.
  - The one-time key setup (spec steps 1–4, verbatim commands; `--body` never), and the offline backup.
  - The pre-publish check: the three files, `shasum -a 256 -c`, the appcast's version, URL and length, and the existing checks. The owner's manual verification against the public key.
  - Publishing with `--latest`, then `curl -fsSL <feed> | cmp - appcast.xml`.
  - What a lost or leaked key means, switching to Developer ID, adding a colleague, and re-runs.
  - In the Secrets table, add `SPARKLE_ED_PRIVATE_KEY`. Its heading becomes "Secrets" with the Developer ID rows marked.
  - Mark `sign --developer-id`'s nested signing as untested.
- [ ] **Step 4: Commit.** `git commit -m "Release jobs sign the update in the release environment; drafts carry appcast.xml"`. CI green (it does not run `release.yml`).

---

### Task 6: End-to-end update test

**Files:**
- Create: `scripts/e2e-update.sh`
- Modify: `docs/development.md` (new section "End-to-end update test"). Nothing else. Under the stop rules (Steps 2 and 5), report instead of changing `Info.plist` or ADR-0012.

**Interfaces:**
- Consumes:
  - `release.sh package|sign --adhoc` (Tasks 2 and 4).
  - `scripts/write-appcast.sh` and `scripts/ed25519.swift` (Tasks 1 and 4).
  - `sign_update` from `<worktree>/build/SourcePackages/artifacts/sparkle/Sparkle/bin/`.
  - The log lines of Task 3 and `store saved|loaded queue=… played=… history=…`.
  - `release.sh appcast` is **not** used: it refuses a test bundle id and a non-real feed by design. The script signs its own feeds with `sign_update` and builds them with `write-appcast.sh`, so the shipped template is what Sparkle parses.
- Produces: `scripts/e2e-update.sh`, no arguments, run from a clean checkout on an Apple-silicon Mac. It tests the committed `HEAD`. It prints `e2e: <check> ok` per check, ends with `e2e: all checks passed` and exits 0. On failure it prints `e2e: <check> failed: <reason>` and exits 1. It always cleans up through `trap … EXIT`.

**Design decisions (read in Sparkle 2.11.0's source, expected to hold, confirmed only by Step 2's run; state them in the script's header comment):**
- **Driving without clicks:** the test copy's Info.plist gets `SUAutomaticallyUpdate` = YES. A background check with automatic downloads uses `SPUAutomaticUpdateDriver` (`SPUUpdater.m`, `_checkForUpdatesInBackground`). That driver applies when `SUAutomaticallyUpdate` is on and `SUAllowsAutomaticUpdates` is not NO (`SPUUpdaterSettings.m`, `currentAutomaticallyDownloadsUpdates`). It downloads, verifies, extracts and prepares the update. It then ends the cycle with no error (`SPUAutomaticUpdateDriver.m`, `installerDidFinishPreparation…` → `abortUpdate`), logged as `update check done`. Autoupdate finishes the install once the app's process exits (`AppInstaller.m`, `listenForTerminationWithCompletion` → `finishInstallationAfterHostTermination`). It relaunches only if `_shouldRelaunch` was set by a user's Install and Relaunch (`SPUResumeInstallationToStage2`), so here it does not. So the script quits the app with `kill -TERM`, which avoids the Automation prompt an AppleScript quit would raise. It then polls the installed `CFBundleVersion` and launches the new build itself. Sparkle's own Install and Relaunch path is left to the owner's manual check (spec, Verification 4).
- **A check on every launch:** launch with `-SULastCheckTime none`. Sparkle reads `SULastCheckTime` through `NSUserDefaults.standardUserDefaults`, which includes the argument domain, and accepts only an `NSDate` (`SPUUpdater.m`, `lastUpdateCheckDate`; `SUHost.m`, `objectForUserDefaultsKey:ofClass:`). The string `none` reads as no date, so the check is overdue and runs at once. This touches no container. If it proves not to work, give each scenario its own test bundle id patched into the test copy, and say so in the report.
- **Other test-copy patches:** `NSAppTransportSecurity` = {`NSAllowsLocalNetworking` = YES}. The feed address and the public key are passed at build time (`YTP_FEED_URL=http://127.0.0.1:8766/appcast.xml "YTP_ED_PUBLIC_KEY=$pub"`).
- **Fixed values:**
  - Bundle id `pl.com.c1.ytplayer.dbg8`, scheme `aiytplayer-dbg`, port `8766` (fail at once if it is in use).
  - The server is `python3 -I -m http.server 8766 --bind 127.0.0.1 --directory "$work/feed"`.
  - The install folder is `mktemp -d /Applications/YTPlayer-e2e.XXXXXX`. Hard-fail if the app path is `/Applications/YTPlayer.app`.
  - The sources are a detached `git worktree add` of `HEAD` under `mktemp -d`.
  - The app is launched with `open -g -n -a "$app" --stdout "$log" --stderr "$log" --args -SULastCheckTime none`. If `--stdout` captures nothing, switch to `log show --predicate 'subsystem == "pl.com.c1.ytplayer.dbg8"'`.
- **Cleanup:** kill the test app's processes (`pgrep -f "$install/YTPlayer.app/Contents/MacOS/YTPlayer"`) and the server. Remove the install folder, the worktree (`git worktree remove --force`) and the temp folder. Never `rm` anything outside those paths. Print that `~/Library/Containers/pl.com.c1.ytplayer.dbg8` is left in place.

**Flow and checks** (each wait has a timeout; 90 s for a check cycle, 60 s for the install):
1. **Build.**
   - Throwaway key and its public key (Task 1's file).
   - Build 1001: `release.sh package CURRENT_PROJECT_VERSION=1001 PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg8 YTP_URL_SCHEME=aiytplayer-dbg YTP_FEED_URL=http://127.0.0.1:8766/appcast.xml "YTP_ED_PUBLIC_KEY=$pub"`.
   - Unzip it, patch the two keys, re-zip, run `release.sh sign --adhoc`, and keep the zip.
   - The same for 1002.
2. **Install.** Unzip 1001 into the install folder.
3. **Signed-feed scenarios.** The feed folder holds `YTPlayer-1.1.zip` (1002). Each scenario rewrites `appcast.xml`, launches 1001 with the argument, waits for the cycle line, then kills the app. S1's launch is the first one:
   - **(A)** It logs `updater started`.
   - **G seed:** `open -g -a "$app" 'aiytplayer-dbg://add?url=aqz-KE-bpKQ'`, then wait for a `store saved` line. Keep the last `store saved queue=… played=… history=…` line of 1001 for G.
   - **S1, unsigned feed:** valid enclosure signature, `sign_update` not run on the feed. Expect `update failed error=SUSparkleErrorDomain:1000`.
   - **S2, altered feed:** signed, then `<title>` changed. Expect the same.
   - **S3, altered archive signature (H):** a signed feed whose `sparkle:edSignature` is the 1001 zip's signature. Expect a `update failed error=` line that is not `update none`. Do not hard-code a code; record the one seen in the docs. The running process stays alive until killed.
   - After each scenario, the installed `CFBundleVersion` is still `1001`.
4. **S4, good update.** Write a correct signed feed. Relaunch 1001 and wait for `update check done`, then `kill -TERM` it.
   - **(B)** The installed `CFBundleVersion` becomes `1002` within 60 s.
   - **(C)** This happens with no prompt. An authorisation or App Management prompt blocks the install, and the timeout reports `B failed … (a prompt may be waiting)`.
   - **(D)** `xattr -r "$app" | grep -c com.apple.quarantine` prints `0`.
   - **(E)** `codesign --verify --deep --strict "$app"` passes and `codesign -dv` shows `Signature=adhoc`.
   - **(F)** Launch it without the argument. It logs `updater started` and its running executable path is the install folder's.
   - **(G)** Its `store loaded queue=… played=… history=…` counts equal 1001's last `store saved` counts.

- [ ] **Step 1: Write `scripts/e2e-update.sh`** as above. Check `bash -n scripts/e2e-update.sh`.
- [ ] **Step 2: Run it.** Expected output: `e2e: A ok` … `e2e: G ok`, the S1–S3 lines, and `e2e: all checks passed`. Afterwards `ls -d /Applications/YTPlayer-e2e.*` finds nothing, `git worktree list` shows no extra worktree, and `/Applications/YTPlayer.app` (if present) has an unchanged modification time.
  - **Stop rule:** stop and report the app log and `log show --last 5m --predicate 'process == "Autoupdate" OR process == "Installer"'` if any of these happens:
    - `update check done` never comes in S4.
    - 1002 is not installed after the kill.
    - `-SULastCheckTime none` does not force a check, and per-scenario bundle ids do not help either.
  - Do not add a test hook to the app or click automation.
- [ ] **Step 3: Check that it fails when it should.** Run again with the S4 feed's signature replaced by S3's (a scratch copy of the script, or a temporary env switch removed afterwards). Expected: `e2e: B failed: …` and exit 1, with the cleanup still done.
- [ ] **Step 4: Docs.** Add "End-to-end update test" to `docs/development.md`:
  - What the script does and that it tests the committed `HEAD`.
  - The two Info.plist patches and why.
  - That F is the script's own launch, not Sparkle's relaunch.
  - The S3 error code actually seen.
  - That Sparkle upgrades re-run it (ADR-0012).
  - That it is not run in CI.
  - The one container it leaves.
- [ ] **Step 5: Stop rule.** If S4 fails only because of `SUVerifyUpdateBeforeExtraction` or `SURequireSignedFeed`, do not change anything. Confirm it by re-running with the key removed in the **test copy** only. Then stop and report the log lines. Dropping a key is the owner's decision (spec, "must pass the end-to-end test, or be dropped with the reason recorded in the ADR").
- [ ] **Step 6: Commit.** `git commit -m "Add the end-to-end update test"`. CI green.

---

## Finish (orchestrator)

1. Confirm CI is green on the PR's last commit and that `project.yml` still has `YTP_ED_PUBLIC_KEY: ""`.
2. Mark the draft PR ready, then run the global review steps (security review is warranted: CI/CD, secrets, signing).

The owner's one-time key setup and first tag are outside this plan (spec, Sequencing).

## Self-review notes

- **Spec coverage:**
  - In the app: Tasks 2 and 3.
  - `check`/`sign`: Task 2. `package`/`appcast`/CI: Task 4. `draft`/`release.yml`: Task 5.
  - Install script and CryptoKit file: Task 1.
  - Appcast template: Task 4. Publishing and the owner's setup as docs: Task 5. Verification 1: Task 3. Verification 2: Task 4. Verification 3: Task 6. Verification 4 is the owner's.
  - Records: ADR and notices in Task 2. README in Tasks 2 and 3. `development.md` in Tasks 2–6.
- **Deviations to know:**
  - F is checked on the script's own relaunch.
  - CI gains a wrong-key refusal step, the only place `appcast` step 5 can run.
  - `write-appcast.sh` is a separate file, so the end-to-end test parses the shipped template.
