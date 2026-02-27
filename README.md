# CodexTokenBar

A native macOS menu bar app that reads local Codex session logs and shows live token usage with charts.

## What it shows

- Active session tokens (live from the most recently updated session)
- Aggregated tokens for:
  - last hour
  - today
  - all time
- Charts:
  - by session
  - over time (hour, day, week buckets)
- Recent sessions list with per-session totals

## Data source

The app reads local JSONL files from:

- `~/.codex/sessions/**/*.jsonl`
- optional: `~/.codex/archived_sessions/*.jsonl`

It parses `event_msg` records where `payload.type == "token_count"` and uses `info.total_token_usage` snapshots.

## Run

```bash
swift build
swift run
```

The app launches as a menu bar utility (no dock icon).

## Troubleshooting

- If you do not see the item immediately, check macOS menu bar overflow or Control Center (your menu bar may be full).
- Quit old instances before relaunching:
  ```bash
  pkill -f CodexTokenBar || true
  swift run
  ```

## Settings (inside the menu bar panel)

- Codex home path (default `~/.codex`)
- Include archived sessions toggle
- Refresh interval (2 to 30 seconds)

## Project layout

- `Sources/CodexTokenBar/CodexTokenBarApp.swift`: app entry + menu bar scene
- `Sources/CodexTokenBar/DashboardView.swift`: UI and charts
- `Sources/CodexTokenBar/TokenUsageStore.swift`: refresh loop, aggregation, view state
- `Sources/CodexTokenBar/TokenUsageService.swift`: JSONL discovery, parsing, file cache
- `Sources/CodexTokenBar/Models.swift`: shared models and bucket metadata
- `Sources/CodexTokenBar/Formatters.swift`: token formatting helpers
