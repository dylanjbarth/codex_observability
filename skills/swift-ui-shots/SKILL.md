---
name: swift-ui-shots
description: Capture deterministic UI screenshots from macOS SwiftUI windows, full displays, or iOS Simulator and return absolute image paths for Codex visual debugging. Use when users ask to inspect UI state, verify layout changes, compare regressions, or "show what the app looks like" for Swift/macOS/iOS apps.
---

# Swift UI Shots

## Overview

Capture a fresh screenshot with the bundled script, then hand the absolute path back to Codex as markdown image syntax so the UI can be reviewed in-chat.

## Quick Workflow

1. Capture a screenshot.
2. Return the generated `SHOT_PATH` and `MARKDOWN` values to Codex.
3. When responding in Codex desktop, include `![UI shot](/absolute/path.png)`.

## Capture Commands

Run from the workspace root:

```bash
python3 skills/swift-ui-shots/scripts/capture_ui_shot.py --mode mac-window --app-name CodexInspector
```

Fallback when window automation is blocked or app name is unknown:

```bash
python3 skills/swift-ui-shots/scripts/capture_ui_shot.py --mode display
```

iOS Simulator capture:

```bash
python3 skills/swift-ui-shots/scripts/capture_ui_shot.py --mode simulator --simulator-udid booted
```

Useful options:

- `--window-index <n>`: pick a non-primary window for `mac-window` mode.
- `--out /absolute/path.png`: force output file location.
- `--out-dir artifacts/ui-shots`: default output folder.
- `--open`: open the image after capture.

## Script Output Contract

The script prints:

- `SHOT_PATH=/absolute/path/to/image.png`
- `MARKDOWN=![UI shot](/absolute/path/to/image.png)`
- `LATEST_MARKDOWN_FILE=/.../artifacts/ui-shots/latest.md`

It also writes:

- `artifacts/ui-shots/latest.png`
- `artifacts/ui-shots/latest.md`

Use `MARKDOWN` directly in the Codex response when you need the image rendered.

## Troubleshooting

- If `mac-window` mode fails with authorization errors, grant Accessibility permission to Terminal (or the shell app) in `System Settings -> Privacy & Security -> Accessibility`.
- If the app has no visible window (menu-bar-only), use `--mode display`.
- If simulator capture fails, boot a simulator first (`open -a Simulator`) and retry.
