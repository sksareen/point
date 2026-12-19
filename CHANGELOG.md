# Changelog

All notable changes to Point. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Full notes for each
version are on the [releases page](https://github.com/sksareen/point/releases).

## [Unreleased]

## [0.1.7] - 2026-12-06

### Changed
- Fn is the default key for new installs: hold to talk and circle, double-tap for
  the sticky pad. Existing installs keep their key.

### Fixed
- A fresh install that never picked a key no longer moves from Left Control to
  Right Option on its second launch.

## [0.1.6] - 2026-12-06

### Added
- Fix it once: correct a transcript and Point learns the swap. *Fix misheard
  words…* finds likely mistakes for you.
- Mute while talking (on by default) and a microphone picker.
- *Reflect…*, timer and stopwatch, optional clean-up of old recordings, resizable
  sticky pad.
- Experimental: companion dot, focus sessions, *What do you see?*

### Fixed
- New installs open the welcome again.
- A second dictation right after a capture is no longer dropped.
- Shortcuts that use the trigger key (⌃C with Left Control) no longer open the mic.
- Hands-free mode no longer swallows the next Space.
- Dev builds and copies run from the disk image no longer repoint connected agents.

## [0.1.5] - 2026-11-24

### Added
- Connect Claude Code, Claude Desktop, Cursor, Codex, Gemini CLI and opencode, so
  agents can fetch your latest capture themselves.
- Click a capture in the timeline to copy it. *Mark with* in the menu bar.

## [0.1.4] - 2026-11-22

### Added
- *Send feedback…* from inside Point, optionally with your last capture.
- Show the welcome walkthrough again from Settings.

## [0.1.3] - 2026-11-22

### Added
- A welcome walkthrough on first launch.
- Hands-free mode: tap Space while holding the key.

### Changed
- Left Control is the default key for new installs.

## [0.1.2] - 2026-11-18

### Added
- Rectangle mode, a new app icon, and the Claude Code plugin (`/point:last`).

## [0.1.1] - 2026-11-16

### Added
- The screenshot itself is pasted into chat apps and browsers; terminals and code
  editors keep getting the file path.

## [0.1.0] - 2026-11-14

First preview: hold a key to dictate, circle to attach a marked screenshot, a
floating sticky pad, and a searchable timeline of captures.

[Unreleased]: https://github.com/sksareen/point/compare/v0.1.7...HEAD
[0.1.7]: https://github.com/sksareen/point/releases/tag/v0.1.7
[0.1.6]: https://github.com/sksareen/point/releases/tag/v0.1.6
[0.1.5]: https://github.com/sksareen/point/releases/tag/v0.1.5
[0.1.4]: https://github.com/sksareen/point/releases/tag/v0.1.4
[0.1.3]: https://github.com/sksareen/point/releases/tag/v0.1.3
[0.1.2]: https://github.com/sksareen/point/releases/tag/v0.1.2
[0.1.1]: https://github.com/sksareen/point/releases/tag/v0.1.1
[0.1.0]: https://github.com/sksareen/point/releases/tag/v0.1.0
