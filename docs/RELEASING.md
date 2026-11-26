# Releasing

How `build/DailyWorkspace.app` is signed, notarized and versioned. The scripts are `scripts/bundle.sh` (build, version stamp, signing), `scripts/notarize.sh` (notarize and staple) and `scripts/install_app.sh` (install into `/Applications`; it quits the running app, so only the owner runs it).

## Why the signature matters

macOS privacy settings (TCC) record each grant, such as Calendar, Reminders, microphone, speech recognition and Automation, against the app's *designated requirement*. You can see it with:

```sh
codesign -d -r- build/DailyWorkspace.app
```

- **Ad-hoc** (`codesign --sign -`): `designated => cdhash H"…"`, a hash of this exact code. Any code change gives a new hash, so after each update macOS treats the app as new and Calendar permission resets.
- **Self-signed certificate:** `identifier "app.dailyworkspace.mac" and certificate leaf = H"…"`.
- **Developer ID:** `identifier "app.dailyworkspace.mac" and anchor apple generic and … certificate leaf[subject.OU] = <TEAMID>`.

The two certificate forms name the bundle identifier and the certificate, not the build, so grants survive updates as long as the same certificate signs every build.

On 2026-11-26, `security find-identity -v -p codesigning` reported 0 valid identities on the owner's Mac, so builds there are ad-hoc. `bundle.sh` then warns that macOS will reset Calendar permission on each install.

## Choose a signing identity

| | Developer ID Application | Self-signed local certificate |
| --- | --- | --- |
| Cost | Apple Developer Program membership | Free |
| Keeps permissions across installs | Yes | Yes |
| Hardened runtime | Yes | Yes |
| Secure timestamp | Yes for a release (`--timestamp`); a debug build uses `--timestamp=none` | No (`--timestamp=none`) |
| Notarization, Gatekeeper on other Macs | Yes | No: this Mac only |

### Developer ID Application

1. In Xcode › Settings › Accounts, select the team, then Manage Certificates… › + › Developer ID Application. Creating Developer ID certificates needs the Account Holder role (or developer.apple.com › Certificates).
2. `security find-identity -v -p codesigning` lists `"Developer ID Application: <Name> (<TEAMID>)"`.
3. `scripts/bundle.sh release` uses the first valid Developer ID Application identity it finds. If you have more than one, set `DW_SIGN_IDENTITY` to the full name or its SHA-1.

### Self-signed local certificate

1. Open Keychain Access › Certificate Assistant › Create a Certificate…
2. Name: for example `Daily Workspace Local Signing`. Identity Type: Self Signed Root. Certificate Type: Code Signing. The default validity is 365 days. To extend it, tick "Let me override defaults" and enter a longer validity period (for example 3650 days). A replacement certificate has a new hash, so changing certificates resets permissions one more time.
3. Create it. It is stored in your login keychain.
4. `security find-identity -p codesigning` should list it. A self-signed root may show `CSSMERR_TP_NOT_TRUSTED`. `bundle.sh` warns about this and still passes the certificate to codesign. If codesign refuses it, open the certificate in Keychain Access, then in Trust set Code Signing to Always Trust. That trusts it only for code signing on this Mac.
5. Export the name in your shell profile so every script that calls `bundle.sh` (`install_app.sh`, `build_and_run.sh`) uses it:

   ```sh
   export DW_SIGN_IDENTITY="Daily Workspace Local Signing"
   ```

6. The first time codesign uses the key, macOS asks whether codesign may access it. Choose Always Allow.

### After switching away from ad-hoc

- **Permissions:** the first install with the new identity asks once more for Calendar and any other permission you use, because the requirement changes from a cdhash to a certificate. Later updates keep the grants.
- **API keys:** API keys saved by an ad-hoc build list that build as a trusted app. The newly signed app may ask once for your login keychain password: choose Always Allow, or re-enter the key in Settings.
- **Debug and release builds:** both use the same bundle identifier, so when one identity signs both they share grants.

## What `bundle.sh` does

```sh
scripts/bundle.sh [debug|release]
```

1. Builds and assembles the app. It copies `Resources/Info.plist`, which already holds the marketing version, then stamps `CFBundleVersion` (see [Versions](#versions)).
2. Picks the identity: `DW_SIGN_IDENTITY` (a name, a unique part of a name, or a SHA-1; `-` forces ad-hoc), else the first valid `Developer ID Application` identity, else ad-hoc. If `DW_SIGN_IDENTITY` names nothing in your keychains, the script stops before building.
3. Signs.
   - **With an identity:** it signs from the inside out and never uses `--deep`. First the nested CLI, which needs no entitlements, then the app:

     ```sh
     codesign --force --sign <SHA-1> --identifier app.dailyworkspace.mac.daily --options runtime <ts> build/DailyWorkspace.app/Contents/MacOS/daily
     codesign --force --sign <SHA-1> --options runtime <ts> --entitlements Resources/DailyWorkspace.entitlements build/DailyWorkspace.app
     ```

     `<ts>` is `--timestamp` for a Developer ID release build and `--timestamp=none` otherwise (a debug build is never notarized, so it builds offline). A self-signed identity cannot get a secure timestamp. A **debug** build adds `com.apple.security.get-task-allow` (written to `build/DailyWorkspace-debug.entitlements`) so `build_and_run.sh --debug` can attach lldb to the hardened process. Notarization rejects that entitlement, and `notarize.sh` refuses such a build.
   - **Ad-hoc:** `codesign --force --sign - build/DailyWorkspace.app`, as before, with no hardened runtime. The script prints the permission-reset warning.
4. Runs `codesign --verify --deep --strict` and prints the version, the signer, whether the hardened runtime is on, the timestamp and the designated requirement.

Check the identity path without a certificate, or before using a new one. A dry run prints the identity it chose, the version and the exact PlistBuddy and codesign commands. It builds, signs and writes nothing:

```sh
DW_SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" DW_SIGN_DRY_RUN=1 scripts/bundle.sh release
```

`install_app.sh` reports the identity of the installed copy. It prints the Calendar reset note only when that copy is ad-hoc signed.

## Entitlements

`Resources/DailyWorkspace.entitlements` applies only when a real identity signs the app, which turns on the hardened runtime. Under the hardened runtime, macOS denies a protected resource unless the signature carries its entitlement. The usage strings in `Info.plist` are not enough. The app is not sandboxed: it runs user tools and reads the vault through its bookmark, so `com.apple.security.app-sandbox` is absent.

| Entitlement | Why Daily Workspace needs it |
| --- | --- |
| `com.apple.security.personal-information.calendars` | EventKit. `CalendarStore` calls `requestFullAccessToEvents` and `ReminderStore` calls `requestFullAccessToReminders`. The hardened runtime has no separate Reminders entitlement: EventKit serves both through the calendar service, which this key opens. |
| `com.apple.security.automation.apple-events` | Sending Apple events to other apps. `MailOpenLoopReader` runs `NSAppleScript` against Mail in-process. Music (`osascript -l JavaScript Resources/music.js`) and the restart request (`osascript` to System Events) run as child processes, and macOS attributes their Automation requests to Daily Workspace. Apple: the entitlement is unnecessary only for events sent to the app itself or to processes signed by the same team. |
| `com.apple.security.device.audio-input` | Microphone. `AssistantVoiceService` records dictation with `AVAudioEngine`. |

Deliberately absent:

- **Speech recognition** (`SFSpeechRecognizer`, on-device): no entitlement exists. The prompt comes from `NSSpeechRecognitionUsageDescription`, and the audio is covered by `audio-input`.
- **Bluetooth:** BT Restart runs Homebrew's `blueutil` as a separate process. The hardened runtime has no Bluetooth entitlement; `com.apple.security.device.bluetooth` belongs to the App Sandbox.
- **Subprocesses** (`/usr/bin/git`, `~/.local/bin/lu`, `osascript`, `kitty`, `pmset`, `blueutil`, `/usr/bin/open`): the hardened runtime does not restrict launching programs, and each runs under its own signature.
- **JIT and executable memory:** `music.js` runs inside `/usr/bin/osascript`, not in JavaScriptCore in the app, so `com.apple.security.cs.allow-jit` and `allow-unsigned-executable-memory` are not needed.
- **Other runtime exceptions:** none. The app loads no third-party libraries or plug-ins (`disable-library-validation`), uses no `DYLD_*` variables (`allow-dyld-environment-variables`) and is not a debugger (`debugger`).
- **Features that need no entitlement outside the App Sandbox:** Accessibility (`AXIsProcessTrusted`), the Carbon global hotkey, the `SMAppService` login item, API keys in the login keychain (no access group), HTTPS to Anthropic and OpenRouter, and the same-user Unix control socket.
- **Unused resources:** camera, location, contacts and the photo library.

Sources: Apple's [Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime) page, which lists the resource-access entitlements (audio input, camera, location, address book, calendars, photos library, Apple Events) and the runtime exceptions, and the individual entitlement pages: [Apple Events](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events), [Audio Input](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input) and [Calendars](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.calendars).

To inspect a signed build:

```sh
codesign -dvv build/DailyWorkspace.app                      # signer, flags=0x10000(runtime), Timestamp=
codesign -d --entitlements - --xml build/DailyWorkspace.app # the entitlements
```

## Notarization

Notarization needs a Developer ID build. It is for copies that are downloaded or moved to another Mac; Gatekeeper does not check an app built and installed on this Mac, because it carries no quarantine flag.

1. Store the notary credentials once, in your login keychain. With an app-specific password (create one under your Apple Account › Sign-In and Security › App-Specific Passwords):

   ```sh
   xcrun notarytool store-credentials daily-workspace-notary --apple-id <you@example.com> --team-id <TEAMID>
   ```

   The tool prompts for the password. With an App Store Connect API key, use `--key AuthKey_<ID>.p8 --key-id <ID> --issuer <issuer UUID>` instead.
2. `export DW_NOTARY_PROFILE=daily-workspace-notary`
3. `scripts/bundle.sh release`. It must report a Developer ID signer, the hardened runtime on and a secure timestamp.
4. `scripts/notarize.sh --dry-run` checks the preconditions and prints every step. Then run `scripts/notarize.sh`, or `scripts/notarize.sh --dmg` to also build a DMG.

`notarize.sh` refuses, and says why, when the app is missing, fails `codesign --verify --deep --strict`, is not signed by a Developer ID Application identity, lacks the hardened runtime or a secure timestamp, is a debug build, or when `DW_NOTARY_PROFILE` is unset. Otherwise it:

1. zips the app (`ditto -c -k --keepParent`) to `build/DailyWorkspace-<version>-<build>.zip`
2. submits it (`xcrun notarytool submit --keychain-profile "$DW_NOTARY_PROFILE" --wait`). If Apple does not return Accepted, it prints `xcrun notarytool log <id>` and stops
3. staples the app (`xcrun stapler staple`) and validates it (`stapler validate`, then `spctl --assess --type execute`, which should report `source=Notarized Developer ID`)
4. re-zips the stapled app, because a zip cannot carry a ticket
5. with `--dmg`: builds `build/DailyWorkspace-<version>-<build>.dmg` (the app plus an Applications link) with `hdiutil`, signs it with the same identity and `--timestamp`, notarizes, staples and validates it

`install_app.sh` rebuilds and re-signs, so it installs an unstapled copy. That is fine on this Mac.

## Versions

There is exactly one source for each number:

- **Marketing version:** `CFBundleShortVersionString` in `Resources/Info.plist`. `Package.swift` embeds the same file into the executable, so `swift run` and `daily status` report it too. `bundle.sh` copies it into the app.
- **Build number:** `CFBundleVersion`. `bundle.sh` stamps it with PlistBuddy as `git rev-list --count HEAD`, the number of commits reachable from HEAD. Release from `main` so the number only rises. `DW_BUILD_NUMBER=<n>` overrides it, for example when building outside a git checkout. A release from a shallow clone or outside git is refused because its count would be wrong; a debug build there warns and is stamped build 1. CI checks out with `fetch-depth: 0`. Merge the UI overhaul branches into `main` without squashing (they count more commits than `main` today, and builds from them may already be installed), or move to a date-based build number, so `CFBundleVersion` never goes down. `Resources/Info.plist` must not contain `CFBundleVersion`, and both `bundle.sh` and CI refuse it.

To bump the version, edit `CFBundleShortVersionString` (for example `0.2.0`), move the `CHANGELOG.md` **Unreleased** entries under a new `## [0.2.0] - <date>` heading, commit, then bundle. CI checks that the bundled `CFBundleShortVersionString` equals `Resources/Info.plist` and that `CFBundleVersion` equals the commit count.

## Why Sparkle is not added

Sparkle's automatic updates need an appcast feed at a stable HTTPS host and an EdDSA (Ed25519) key pair to sign every update. The owner has not chosen either. Until then, update by rebuilding (`install_app.sh`) or by installing a notarized zip or DMG. Adding Sparkle later means a package dependency, `SUFeedURL` and `SUPublicEDKey` in `Info.plist`, `sign_update` in this release flow, and signing Sparkle's nested helpers with the same identity in `bundle.sh`.
