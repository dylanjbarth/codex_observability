#!/usr/bin/env python3
"""Capture UI screenshots for SwiftUI/macOS/iOS workflows and emit Codex-ready output."""

from __future__ import annotations

import argparse
import datetime as dt
import shutil
import subprocess
import sys
from pathlib import Path


def run(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Capture UI screenshots and print an absolute image path for Codex.",
    )
    parser.add_argument(
        "--mode",
        choices=("mac-window", "display", "simulator"),
        default="mac-window",
        help="Capture mode. mac-window captures a specific app window; display captures the active display; simulator captures a booted iOS simulator.",
    )
    parser.add_argument(
        "--app-name",
        default="",
        help="mac-window only: macOS process name (example: CodexInspector). Defaults to frontmost app.",
    )
    parser.add_argument(
        "--window-index",
        type=int,
        default=1,
        help="mac-window only: 1-based window index inside the target app process.",
    )
    parser.add_argument(
        "--simulator-udid",
        default="booted",
        help="simulator only: simulator UDID or 'booted'.",
    )
    parser.add_argument(
        "--out",
        default="",
        help="Optional explicit output file path. If omitted, a timestamped file is created in --out-dir.",
    )
    parser.add_argument(
        "--out-dir",
        default="artifacts/ui-shots",
        help="Directory for output screenshots (default: artifacts/ui-shots).",
    )
    parser.add_argument(
        "--prefix",
        default="ui-shot",
        help="Filename prefix used for generated files.",
    )
    parser.add_argument(
        "--open",
        action="store_true",
        help="Open the captured screenshot after capture.",
    )
    return parser.parse_args()


def frontmost_app_name() -> str:
    script = 'tell application "System Events" to get name of first process whose frontmost is true'
    proc = run(["osascript", "-e", script])
    if proc.returncode != 0:
        stderr = proc.stderr.strip() or "unknown osascript error"
        raise RuntimeError(f"Could not resolve frontmost app name: {stderr}")
    name = proc.stdout.strip()
    if not name:
        raise RuntimeError("Could not resolve frontmost app name: empty response")
    return name


def mac_window_id(app_name: str, window_index: int) -> str:
    script = f'''
    tell application "System Events"
        if not (exists process "{app_name}") then error "Process '{app_name}' not found"
        tell process "{app_name}"
            if (count of windows) < {window_index} then error "Window index {window_index} does not exist"
            return value of attribute "AXWindowNumber" of window {window_index}
        end tell
    end tell
    '''
    proc = run(["osascript", "-e", script])
    if proc.returncode != 0:
        stderr = proc.stderr.strip() or "unknown osascript error"
        hint = ""
        if "Not authorized" in stderr or "not allowed" in stderr:
            hint = (
                " Grant Terminal (or your shell app) Accessibility permission in "
                "System Settings -> Privacy & Security -> Accessibility."
            )
        raise RuntimeError(f"Could not resolve window id: {stderr}.{hint}")

    window_id = proc.stdout.strip()
    if not window_id.isdigit():
        raise RuntimeError(f"Invalid window id returned: '{window_id}'")
    return window_id


def parse_pair(raw: str) -> tuple[int, int]:
    parts = [part.strip() for part in raw.split(",")]
    if len(parts) != 2:
        raise RuntimeError(f"Could not parse coordinate pair from '{raw}'")
    return int(float(parts[0])), int(float(parts[1]))


def mac_window_rect(app_name: str, window_index: int) -> tuple[int, int, int, int]:
    pos_script = f'''
    tell application "System Events"
        if not (exists process "{app_name}") then error "Process '{app_name}' not found"
        tell process "{app_name}"
            if (count of windows) < {window_index} then error "Window index {window_index} does not exist"
            return position of window {window_index}
        end tell
    end tell
    '''
    size_script = f'''
    tell application "System Events"
        if not (exists process "{app_name}") then error "Process '{app_name}' not found"
        tell process "{app_name}"
            if (count of windows) < {window_index} then error "Window index {window_index} does not exist"
            return size of window {window_index}
        end tell
    end tell
    '''

    pos_proc = run(["osascript", "-e", pos_script])
    if pos_proc.returncode != 0:
        raise RuntimeError(pos_proc.stderr.strip() or "Could not read window position")

    size_proc = run(["osascript", "-e", size_script])
    if size_proc.returncode != 0:
        raise RuntimeError(size_proc.stderr.strip() or "Could not read window size")

    x, y = parse_pair(pos_proc.stdout.strip())
    w, h = parse_pair(size_proc.stdout.strip())
    return x, y, w, h


def ensure_output_path(args: argparse.Namespace) -> Path:
    if args.out:
        output = Path(args.out).expanduser().resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        return output

    out_dir = Path(args.out_dir).expanduser().resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    return out_dir / f"{args.prefix}-{stamp}.png"


def capture_mac_window(path: Path, app_name: str, window_index: int) -> None:
    target_app = app_name.strip() or frontmost_app_name()
    try:
        window_id = mac_window_id(target_app, window_index)
        proc = run(["screencapture", "-x", "-l", window_id, str(path)])
    except RuntimeError as exc:
        # Some windows do not expose AXWindowNumber; capture by window bounds instead.
        if "AXWindowNumber" not in str(exc) and "(-1728)" not in str(exc):
            raise
        x, y, w, h = mac_window_rect(target_app, window_index)
        proc = run(["screencapture", "-x", f"-R{x},{y},{w},{h}", str(path)])

    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "screencapture failed")


def capture_display(path: Path) -> None:
    proc = run(["screencapture", "-x", str(path)])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "screencapture failed")


def capture_simulator(path: Path, udid: str) -> None:
    proc = run(["xcrun", "simctl", "io", udid, "screenshot", str(path)])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "simctl screenshot failed")


def write_latest_files(path: Path, out_dir: Path) -> None:
    latest_img = out_dir / "latest.png"
    latest_md = out_dir / "latest.md"

    shutil.copy2(path, latest_img)
    markdown = f"![UI shot]({path})"
    latest_md.write_text(markdown + "\n", encoding="utf-8")


def main() -> int:
    args = parse_args()

    try:
        target = ensure_output_path(args)
        if args.mode == "mac-window":
            capture_mac_window(target, args.app_name, args.window_index)
        elif args.mode == "display":
            capture_display(target)
        else:
            capture_simulator(target, args.simulator_udid)

        if not target.exists() or target.stat().st_size == 0:
            raise RuntimeError(f"Screenshot not created at {target}")

        out_dir = Path(args.out_dir).expanduser().resolve()
        out_dir.mkdir(parents=True, exist_ok=True)
        write_latest_files(target, out_dir)

        if args.open:
            run(["open", str(target)])

        print(f"SHOT_PATH={target}")
        print(f"MARKDOWN=![UI shot]({target})")
        print(f"LATEST_MARKDOWN_FILE={out_dir / 'latest.md'}")
        return 0
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
