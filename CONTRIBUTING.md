# Contributing to Point

Thanks for helping. Point is an early preview, so issues with a clear "I did X,
expected Y, got Z" are as useful as code.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Report
security problems privately, as described in [SECURITY.md](SECURITY.md).

## Build and run

You need macOS 26 on Apple Silicon and the Xcode command-line tools.

```sh
./make-signing-cert.sh   # once: a stable signature so macOS keeps Point's permissions
./build.sh               # builds build/Point.app
./install.sh             # builds, installs to /Applications, launches
```

To try a change without replacing your installed copy, build only and run
`build/Point.app` directly. CI builds every pull request on macOS 26.

## Where things are

The layout is in the [README](README.md#layout). Point is plain Swift compiled with
`swiftc` (no Xcode project). The Claude Code plugin is in `plugin/`.

## Pull requests

- Keep a PR to one change, and say how you tested it (what you held, said and
  circled, in which app).
- Point stays on-device. No new network calls, analytics or accounts; the only
  network call is *Send feedback…*, which the user starts.
- Don't change what connecting an agent writes to its config without saying so in
  the PR: people's agent configs are theirs.
- Add a line to [CHANGELOG.md](CHANGELOG.md) under *Unreleased* for anything a
  user would notice.

## Releasing (maintainer)

1. Move *Unreleased* in `CHANGELOG.md` to the new version.
2. Bump `CFBundleShortVersionString` in `Info.plist`.
3. Build the DMG with `./make-dmg.sh`, tag `vX.Y.Z`, and attach `Point.dmg` and
   `Point.zip` to the GitHub release.
