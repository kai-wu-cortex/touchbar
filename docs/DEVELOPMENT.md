# Development

[Project overview](../README.md) · [English overview](../README.en.md)

Use Xcode with the macOS 26 SDK or later and an Apple Development signing identity.
Build the Mac app with `./script/build_and_run.sh --build-only`.

## Host checks

Run from the repository root. These exercise protocol, compaction, layout and
geometry calculations; they do not establish sustained device frame rates.


```sh
./script/test.sh
```

## Manual validation

Check native clicks and slider drags, horizontal and vertical layouts, both Dock
windows, both notch edges and Reduce Motion. For USB work, test the receiver
firmware separately, including touch mapping and acknowledged frame updates.
Do not treat a successful desktop build as a flashed-device test.

## Documentation and assets

The public README describes the committed main branch. Keep unreleased local
features explicitly separated from published behavior. Do not claim universal
DFR compatibility or guaranteed frame rates.

The video cover is an AI-generated illustration, not a screenshot. Product logos
are project-provided assets: AirSIM's Icon Composer export and RemotePilot's
application icon. Public contact URLs are author-supplied.

## Preview DMG

Commit all app, resource and script inputs, then run `./script/package_dmg.sh`.
The script builds a separate bundle under ignored `dist/app`, validates its
signature, creates a compressed DMG with an Applications link and install notes,
and writes `dist/SHA256SUMS.txt`. It refuses to overwrite an existing image.
The bundle records its Git source revision. The current signing path uses Apple
Development, not Developer ID, and does not perform or imply notarization.
Public packages must state that limitation. Keep the running development app's
signing identity and path unchanged.

## In-app updates (build 83 onward)

See [UPDATES.md](UPDATES.md) for Sparkle signing keys, channel selection and the
GitHub Release appcast workflow. Older published build 82 needs a manual upgrade
to receive this feature. The installer is never run silently.
