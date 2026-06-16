# Auto-Resume Dashboard

Native SwiftUI macOS app that auto-detects every Claude Code session running in
Terminal tabs and lets you toggle keystroke "auto-resume" pings on a per-session
basis, with editable interval / keystroke text + a recent-fires log.

Solves the everyday annoyance of Claude Code sessions sitting idle (`✳` glyph)
waiting for input while you're in another window. The dashboard owns the
per-session policy; a small `launchd` worker does the typing, but only when the
tab is actually idle.

## Why it exists

If you run multiple Claude Code sessions across Terminal tabs, you've hit this:
you start a long-running session, switch context, and come back hours later to
find it stalled at a prompt. A blanket "always type continue every 10 min" cron
is dangerous, it will spam input into busy sessions. This app gives you
**per-session** control with a hard "only type when idle" gate.

## Features

- **Auto-detect Claude sessions** in Terminal tabs (matches the `✳` idle glyph
  and U+2800-U+28FF braille spinner used by Claude Code, then confirms via
  `ps -t <tty>`).
- **Per-session toggle** for keystroke auto-resume.
- **Editable** keystroke text and fire interval (default: type `continue` every
  10 min).
- **Idle gate**, the worker only types into a tab whose title currently shows
  `✳`. If the title shows the braille spinner (busy), it skips and logs `BUSY:`.
- **Recent-fires log rail** with per-session sparkline of last fires.
- **Engine status banner** with one-click `launchctl load` install.
- **Multiple kill switches**, global STOP file, per-session STOP file, and the
  per-session enable flag in JSON.

## Architecture

```
   App (UI)                       Engine (invisible, does the work)
  ┌─────────────┐  writes        ┌──────────────────────────────────────┐
  │ SwiftUI     │ ─JSON/STOP──►  │ launchd                              │
  │ Dashboard   │                │  └─ com.autoresume.keystroke         │
  │             │                │       (StartInterval = 600)          │
  │ • Toggles   │                │       └─ auto_resume.sh              │
  │ • Slider    │                │            └─ AppleScript: types     │
  │ • Add       │                │               keystroke into the     │
  │   session   │                │               tab whose title shows  │
  │ • Engine    │                │               ✳ (idle), skips when   │
  │   banner    │                │               title shows braille    │
  │             │                │               spinner (busy)         │
  └─────────────┘                └──────────────────────────────────────┘
```

## Project layout

```
Sources/AutoResumeDashboard/
├── AutoResumeDashboardApp.swift   @main entry, environment objects
├── DashboardView.swift            UI: metric tiles, session grid, log rail
├── SessionStore.swift             JSON config, launchd install, sentinels
├── TerminalEnumerator.swift       osascript poll of Terminal tabs + Claude detection
└── LogTail.swift                  parses worker log into per-session events
Package.swift                      SwiftPM manifest
build_app.sh                       wraps swift build → .app bundle
make_icon.swift                    generates the dock icon
```

## Files it expects on disk

| File | Purpose |
|---|---|
| `~/.claude/auto_resume_sessions.json` | Source of truth, array of `{id, tab_marker, keystroke_enabled, keystroke_text, keystroke_interval_min}` |
| `~/.claude/scripts/auto_resume.sh` | The keystroke worker (not included; see below) |
| `~/Library/LaunchAgents/com.autoresume.keystroke.plist` | launchd job, `StartInterval` = 600 |
| `~/.claude/logs/auto_resume.log` | Worker fire log (TYPED / BUSY / NO_MATCH / interval gate) |
| `~/.claude/STOP_AUTO_RESUME` | Global kill switch |
| `~/.claude/STOP_AUTO_RESUME.<id>` | Per-session kill switch |

The keystroke worker shell script and launchd plist are kept separate from this
repo (they're trivially small and easy to write to your own conventions).
The app's "Install" button generates a working plist for you.

## Behavior contract

| Tab title contains | Worker action |
|---|---|
| `✳` (idle marker) | TYPES keystroke + Return |
| braille spinner glyph | logs `BUSY:`, skips |
| no marker | `NO_MATCH`, skips |
| Interval gate not elapsed | logs `interval gate: Xs remain`, skips |

## Build

Requires macOS 13+ and Swift 5.9+.

```bash
swift build -c release
./build_app.sh   # produces AutoResumeDashboard.app
open AutoResumeDashboard.app
```

The first launch will prompt for Accessibility permissions (needed by
AppleScript to type into Terminal). Grant it under
System Settings → Privacy & Security → Accessibility.

## Four gates (all must be green for a fire)

1. **Engine loaded**: `launchctl list | grep com.autoresume.keystroke` returns a line
2. **Global STOP absent**: `~/.claude/STOP_AUTO_RESUME` does NOT exist
3. **Per-session STOP absent**: `~/.claude/STOP_AUTO_RESUME.<id>` does NOT exist
4. **Session enabled in JSON**: `keystroke_enabled: true` for that id

The app's "Install" banner button covers #1. "Resume all" covers #2 + #4 +
sweeps #3. Per-row Keystroke toggle covers #3 + #4 for that session.

## Status

Active. Idle RSS sits around ~155 MB; idle CPU 0.0%. A "cap-window resume"
feature was prototyped and disabled after a runaway-spawn bug crashed the
host; it's tracked in the issue tracker for a single-poller rewrite.

## License

MIT, see [LICENSE](LICENSE).
