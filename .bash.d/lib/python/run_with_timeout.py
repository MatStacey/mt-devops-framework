#!/usr/bin/env python3
"""
Run a command with a time limit, for systems without GNU timeout.

Used by __mt_run_with_timeout (02-utilities/99-utils.sh).

Usage:
    run_with_timeout.py <seconds> <command> [args...]

Returns:
    The command's exit code (128 + the signal number if a signal ended it),
    124 if it ran out of time, 127 if it could not be started.
"""

import subprocess
import sys

TIMED_OUT = 124
NOT_STARTED = 127
SIGNAL_BASE = 128


def main(argv: list[str]) -> int:
    """Run argv[1:] for at most argv[0] seconds and return its exit code."""
    try:
        code = subprocess.run(argv[1:], timeout=float(argv[0]), check=False).returncode
    except subprocess.TimeoutExpired:
        return TIMED_OUT
    except OSError as error:
        print(f"{argv[1]}: {error.strerror}", file=sys.stderr)
        return NOT_STARTED
    return code if code >= 0 else SIGNAL_BASE - code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
