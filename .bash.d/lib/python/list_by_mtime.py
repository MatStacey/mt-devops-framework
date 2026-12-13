#!/usr/bin/env python3
"""
List Claude Code session files, newest first.

Used by ai-session (30-ai/61-ai-sessions.sh); stat and find differ too much
between Linux and macOS to do this in the shell.

Usage:
    list_by_mtime.py <projects-directory>

Outputs:
    "YYYY-MM-DD HH:MM<TAB>path" for each <project>/<session>.jsonl.

Returns:
    Exit code 0.
"""

import sys
import time
from pathlib import Path

TIME_FORMAT = "%Y-%m-%d %H:%M"


def main(root: str) -> int:
    """Print the session files below root, newest first."""
    found = []
    for path in Path(root).glob("*/*.jsonl"):
        try:
            found.append((path.stat().st_mtime, path))
        except OSError:
            continue
    for modified, path in sorted(found, reverse=True):
        print(f"{time.strftime(TIME_FORMAT, time.localtime(modified))}\t{path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
