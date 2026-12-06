# Point plugin for Claude Code

[Point](https://github.com/sksareen/point) is a free, open-source macOS app: hold a key, talk, and circle something on your screen. Your agent gets your words plus a screenshot with your mark on it.

This plugin makes Claude Code better at using those captures.

```
/plugin install point --marketplace sksareen/point
```

- **`captures` skill:** Claude opens the screenshot first, treats your red loop or rectangle as "this", and allows for dictation mishearings.
- **`/point:last`:** pulls in your most recent capture without pasting. `/point:last fix this`, or `/point:last 3` for the last three, or `/point:last all` to include plain dictations.

- **`/point:reflect`:** reads your recent captures, finds what you keep having to tell your agents ("make it smaller", "no emojis"), and proposes a few standing preferences. The ones you approve are saved to `~/Library/Application Support/Point/traits.md`, a plain text file you can edit. `/point:reflect 500` reads the last 500.
- **`/point:focus`:** answers how long you stay on one thing, from the times and words of your captures. It reads only; nothing is saved. `/point:focus 90` looks back 90 days.

Requires the Point app (macOS 26, Apple Silicon). The plugin only reads files Point already saved on your Mac, and writes one file there (`traits.md`) when you approve it; it sends nothing anywhere.

Privacy: [PRIVACY.md](https://github.com/sksareen/point/blob/master/PRIVACY.md)
