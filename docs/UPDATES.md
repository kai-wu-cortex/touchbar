# In-app updates

Touch Bar Lab uses Sparkle 2.10.1 for signed archive verification, installation
and relaunch. **This integration is new in build 83; the published build 82 has
no updater and needs one manual upgrade.** This is desktop-app OTA, not firmware
flashing. Receiver firmware is unchanged.

## User experience

Open **About → Software Update**, or **Check for Updates…** in the application
or menu-bar menu. Automatic checks are opt-in, at most once per day following a
successful release discovery. Preview releases are enabled by default while the
app is in preview; switching them off restricts discovery to stable releases.
Downloads and installation require the standard Sparkle confirmation. No silent
installation, GitHub login, analytics or device identifiers are sent.

Discovery uses the public GitHub Releases API, then an architecture-specific
`appcast-arm64.xml` (or `appcast-x86_64.xml`) attached to the newest eligible
release. If that release has no matching feed, the app reports that OTA is not
available instead of claiming it is current or using an older release. GitHub
rate limits and network failures are reported separately. Sparkle compares
`CFBundleVersion` (the integer build), not the marketing version or release title.

## Keys and build

`Resources/Updates/sparkle-public-key.txt` contains only the public Ed25519 key.
The signing private key is in the macOS login Keychain, account
`local.phosphor.TouchBarLab`. Do not export it into the repository. Back up or
transfer keys securely following Sparkle's documentation before changing Macs.
Do not regenerate a new key for each release: existing installations trust the
embedded public key. Builds only need the public key; publishing needs the
matching private key.

`script/fetch_sparkle.sh` pins and SHA-256 verifies the upstream distribution.
`script/build_and_run.sh` embeds Sparkle, signs nested helpers inside-out with the
existing app identity, includes its license, and verifies the bundle. The public
archive is verified before extraction (`SUVerifyUpdateBeforeExtraction`). Keep
both signing identity and bundle identifier stable to preserve input permission.

## Publishing an update

1. Increment `TOUCH_BAR_LAB_BUILD_NUMBER` for **every** released binary, even when
   its marketing version is unchanged. Commit release inputs before packaging.
2. Build the DMG with `script/package_dmg.sh` as usual. Use a unique DMG filename
   per build; the script refuses to overwrite an older package.
3. Run `./script/prepare_update.sh /absolute/path/to/package.dmg v1.1.0-beta.2`.
   It verifies the app, generates an Ed25519-signed appcast with Sparkle's tooling,
   and prints the output path. Keep the DMG unchanged after signing.
4. Attach the **same DMG**, `SHA256SUMS.txt` and `appcast-arm64.xml` to the matching
   GitHub Release. Upload all assets while the release is a draft, then publish.
   Verify that the appcast enclosure URL downloads the exact signed DMG.
5. Test from an earlier OTA-capable build before announcing distribution.

Do not edit a signed archive, reuse a build number, silently replace an existing
release binary, or include a feed for an architecture you did not build/test.
An existing pre-OTA release can carry a signed baseline feed for checking current
versions, but that does not add OTA to its old executable.

## Distribution limitations

The current local identity is Apple Development, not Developer ID; packages are
not notarized. OTA does not waive macOS trust checks. Do not bypass Gatekeeper.
Production notarization needs a Developer ID identity and Apple credentials.
Validate on a separate installation; a successful build or feed check alone is
not an end-to-end installation test.

References: [Sparkle setup](https://sparkle-project.org/documentation/),
[programmatic integration](https://sparkle-project.org/documentation/programmatic-setup/).

## Validation on 2026-11-28

- Build 83 compiled; nested framework and app signatures passed verification.
- Ten host suites passed, including channel/architecture selection, newest-release
  behavior, malformed feed metadata and the repository URL allowlist.
- The production UI discovered the signed build-82 baseline feed on GitHub and
  correctly reported no newer build. That feed was added to the existing
  `v1.1.0-beta.1` Release; its DMG was not changed.
- An isolated Sparkle test host (build 82, same bundle/signing identity and OTA
  public key) downloaded the build-83 DMG over loopback, verified it, installed
  it and relaunched the real build-83 application. Its final code signature passed.
  The working app was restored afterward; no synthetic higher version was published.
- The embedded public key independently verified the archive signature through
  CryptoKit; changing one byte made validation fail.
- This validates local installation and online discovery separately. An upgrade
  downloaded from a future public Release on another Mac, Developer ID notarization,
  Intel hardware and admin-protected install locations remain unverified.
- Build 83 is packaged for `v1.1.0-beta.2`; the release includes the DMG,
  `SHA256SUMS.txt` and architecture-specific signed update metadata.
