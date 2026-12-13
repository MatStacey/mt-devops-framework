#!/usr/bin/env python3
"""
Print a host's addresses, for systems without getent.

Used by __mt_gcl_resolve_host (10-infra/36-gcp-network.sh).

Usage:
    resolve_host.py <host>

Outputs:
    One address per line. Nothing if the host does not resolve.

Returns:
    Exit code 0 if it resolved, 1 if not.
"""

import socket
import sys


def main(host: str) -> int:
    """Print the addresses of host."""
    try:
        found = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    except (OSError, UnicodeError):
        return 1
    for address in sorted({entry[4][0] for entry in found}):
        print(address)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
