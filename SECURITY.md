# Security policy

Point hears your microphone, sees your screen and can type into your apps, so
security reports get priority.

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Use GitHub's
[private vulnerability reporting](https://github.com/sksareen/point/security/advisories/new)
instead. You should get a first reply within a few days.

Helpful details: the Point version (menu bar icon → About), your macOS version,
what you did, and what happened.

## What counts

- Audio, screenshots, transcripts or captures leaving your Mac in any way other
  than *Send feedback…*, which you start yourself (see [PRIVACY.md](PRIVACY.md)).
- The local MCP server or agent control accepting requests from anything other
  than the agents you connected.
- Point pasting or typing into an app you didn't point it at.
- Problems in `get.sh`, `install.sh`, the DMG or release downloads.
- Connecting an agent changing more than the one `point` entry it adds.

## Supported versions

Point is an early preview. Fixes ship in the next release; please update to the
[latest release](https://github.com/sksareen/point/releases/latest) before
reporting.
