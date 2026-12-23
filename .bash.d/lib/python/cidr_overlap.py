#!/usr/bin/env python3
"""
CIDR overlap finder for the MT DevOps Framework.

Compares two lists of ranges with exact network arithmetic (stdlib
``ipaddress``), so IPv4 and IPv6 are handled alike and an IPv4 range is never
compared with an IPv6 one. Backs gcl-peering-preflight
(10-infra/51-gcp-peering-preflight.sh).

Usage:
    cidr_overlap.py <left.jsonl> <right.jsonl>

Arguments:
    left.jsonl, right.jsonl   One JSON object per line; each needs a "cidr"
                              field, any other fields are passed through.

Outputs:
    A JSON array on stdout of {"left": <record>, "right": <record>,
    "relation": "equal" | "contains" | "within"} for every overlapping pair,
    "contains" meaning the left range holds the right one. A record whose
    cidr is not a valid network is reported on stderr and skipped.

Returns:
    Exit code 0 on success, 2 if a file could not be read.
"""

import ipaddress
import json
import sys

RELATION_EQUAL = "equal"
RELATION_CONTAINS = "contains"
RELATION_WITHIN = "within"
EXIT_UNREADABLE = 2


def relation(left_net, right_net):
    """Return how two networks overlap, or None when they do not.

    Args:
        left_net: An ipaddress network.
        right_net: An ipaddress network.

    Returns:
        "equal", "contains" (left holds right), "within" (left is inside
        right), or None for disjoint networks and for mixed IP versions.
    """
    if left_net.version != right_net.version:
        return None
    if left_net == right_net:
        return RELATION_EQUAL
    if left_net.supernet_of(right_net):
        return RELATION_CONTAINS
    if left_net.subnet_of(right_net):
        return RELATION_WITHIN
    return None


def load_records(path):
    """Read a JSON-lines file into (record, network) pairs.

    Args:
        path: Path of the file; each line is a JSON object with a "cidr" field.

    Returns:
        A list of (record, ipaddress network) pairs; records with an invalid
        cidr are reported on stderr and left out.
    """
    pairs = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if not line.strip():
                continue
            record = json.loads(line)
            try:
                pairs.append(
                    (record, ipaddress.ip_network(record["cidr"], strict=False))
                )
            except (KeyError, ValueError):
                print(f"skipped invalid range: {record.get('cidr')!r}", file=sys.stderr)
    return pairs


def find_overlaps(lefts, rights):
    """Find every overlapping pair between two lists of (record, network).

    Args:
        lefts: (record, network) pairs of the left side.
        rights: (record, network) pairs of the right side.

    Returns:
        A list of {"left", "right", "relation"} dicts.
    """
    overlaps = []
    for left_record, left_net in lefts:
        for right_record, right_net in rights:
            found = relation(left_net, right_net)
            if found:
                overlaps.append(
                    {"left": left_record, "right": right_record, "relation": found}
                )
    return overlaps


def main(argv):
    """Entry point: print the overlaps of two JSON-lines files as a JSON array."""
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return EXIT_UNREADABLE
    try:
        lefts = load_records(argv[1])
        rights = load_records(argv[2])
    except (OSError, json.JSONDecodeError) as error:
        print(f"cannot read ranges: {error}", file=sys.stderr)
        return EXIT_UNREADABLE
    print(json.dumps(find_overlaps(lefts, rights)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
