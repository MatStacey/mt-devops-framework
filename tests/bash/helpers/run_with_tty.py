#!/usr/bin/env python3
"""
Run a test command with or without a controlling terminal, the same way on
Linux and macOS (macOS has no setsid and its script takes other arguments).

Usage:
    run_with_tty.py none <command> [args...]   In a new session, with no terminal
    run_with_tty.py pty <command> [args...]    On a new pseudo-terminal
    run_with_tty.py type <line> <command> ...  As pty, typing <line> into it

Outputs:
    The command's output. With pty, stdout and stderr arrive together.

Returns:
    The command's exit code.
"""

import os
import pty
import sys

CHUNK_BYTES = 4096


def run_without_terminal(command: list[str]) -> int:
    """Run command as the leader of a new session."""
    pid = os.fork()
    if pid == 0:
        os.setsid()
        os.execvp(command[0], command)
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])


def run_on_terminal(command: list[str], typed: str = "") -> int:
    """Run command on a pseudo-terminal and copy what it prints to stdout."""
    pid, terminal = pty.fork()
    if pid == 0:
        os.execvp(command[0], command)
    if typed:
        os.write(terminal, f"{typed}\n".encode())
    while True:
        try:
            chunk = os.read(terminal, CHUNK_BYTES)
        except OSError:  # Linux reports the closed terminal as an I/O error
            break
        if not chunk:
            break
        sys.stdout.buffer.write(chunk)
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])


if __name__ == "__main__":
    mode, rest = sys.argv[1], sys.argv[2:]
    if mode == "type":
        sys.exit(run_on_terminal(rest[1:], rest[0]))
    runner = {"none": run_without_terminal, "pty": run_on_terminal}[mode]
    sys.exit(runner(rest))
