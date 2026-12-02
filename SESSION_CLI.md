# Session CLI

RoundedStone gives every split a **session ID** and ships a small CLI,
`ghostty +session`, so a program running in a split (typically a coding
agent) can find out which split it's in and label it. Labels appear in the
[adaptive layout](ADAPTIVE_LAYOUT.md) tile labels for unfocused splits.

## Environment

Every split's processes get these environment variables:

| Variable                  | Value                                                                        |
| ------------------------- | ---------------------------------------------------------------------------- |
| `ROUNDEDSTONE_SESSION_ID` | This split's session ID (a UUID, unique per split across all windows/tabs). |
| `ROUNDEDSTONE_CLI`        | Absolute path of the app binary that implements `+session`.                  |
| `ROUNDEDSTONE_BUNDLE_ID`  | Bundle ID of the app instance that owns the split (used to talk back to it). |

`ghostty` is often not on `PATH` inside shells (and may resolve to a
stock Ghostty install), so call the CLI through `$ROUNDEDSTONE_CLI`:

```sh
"$ROUNDEDSTONE_CLI" +session whoami
```

The session ID is the split's surface UUID, the same value AppleScript
reports as a `terminal`'s `id`. It lasts as long as the split does. A new
split always gets a new ID; it never inherits its parent's.

## Commands

```
"$ROUNDEDSTONE_CLI" +session whoami              # which split am I in? (default)
"$ROUNDEDSTONE_CLI" +session list                # every split in every window
"$ROUNDEDSTONE_CLI" +session set-tag "build agent"
"$ROUNDEDSTONE_CLI" +session set-color orange    # or #FF8800
"$ROUNDEDSTONE_CLI" +session clear               # remove tag text and color
```

Flags:

- `--id=<session-id>` targets another split instead of `$ROUNDEDSTONE_SESSION_ID`.
- `--json` prints `whoami` and `list` as JSON.
- `--` ends flag parsing, e.g. `set-tag -- --weird-text`.

`whoami` reports the window, tab, and split position (1-based; window 1
is the frontmost window, splits are in tree order). These positions are
live and change as windows are reordered or splits are moved, so use the
session ID, not the position, to refer to a split later. `list` marks the
calling split with `*`.

```
$ "$ROUNDEDSTONE_CLI" +session whoami --json
{
  "id": "616978F9-0AD5-4BAF-8F7A-0D2D62D1FEF8",
  "window": 1,
  "window_id": "tab-group-9eb47da40",
  "window_title": "…",
  "tab": 1,
  "tab_selected": true,
  "split": 2,
  "split_focused": true,
  "title": "…",
  "tag_text": "build agent",
  "tag_color": "orange",
  "working_directory": "/Users/me/project"
}
```

`tag_color` is empty when the split uses its default color.

### Tag text

Shown in the tile label in place of the terminal title. Unlike the title
override (`set_surface_title`/AppleScript `name override`), it doesn't
change the window title and isn't replaced when the shell sets a title.
Newlines and other control characters become spaces. `set-tag ""` clears it.

### Tag color

The color of the tile label's dot: one of `red`, `orange`, `yellow`,
`green`, `mint`, `teal`, `cyan`, `blue`, `indigo`, `purple`, `pink`, or a
hex color (`#RRGGBB`). `set-color default` restores the default color,
which is derived from the session ID so it stays stable. An invalid color
exits non-zero with an error.

## Exit codes

`0` on success, `1` on any error (unknown command, unknown session ID,
invalid color, app not reachable). Errors go to stderr.

## How it works

The CLI is a Ghostty CLI action (`src/cli/session.zig`) built into the app
binary. It runs short AppleScripts via `/usr/bin/osascript` against the
owning app (`ROUNDEDSTONE_BUNDLE_ID`). User-supplied values are passed as
script arguments and never spliced into script source. The app side adds
`tag text` and `tag color` properties to the AppleScript `terminal` class
(`macos/Ghostty.sdef`, `ScriptTerminal.swift`), stored on the
`SurfaceView` (`tagText`/`tagColor`). Because it's plain AppleScript, the
same properties also work from your own scripts:

```applescript
tell application id "com.roundedstone.terminal"
  set tag text of terminal id "616978F9-…" to "deploy"
end tell
```

## Limitations

- Requires `macos-applescript = true` (the default). With it off, the
  app reports no terminals, so every command fails with "no session with
  that id".
- Local only: processes over SSH (or anywhere the env vars don't reach)
  can't use it.
- Tags are visible only in adaptive layout, and only on unfocused tiles.
  The focused split and manual split mode show no tile labels.
- Tags aren't saved with window state, so they're gone after a restart.
- Tag text can't start with `+` or be exactly `--version`. Ghostty's own
  argument handling claims those before `+session` sees them.
