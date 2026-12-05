#!/usr/bin/env python3
"""Print the dotted path of every leaf key in a YAML mapping.

Usage: yaml_leaf_keys.py <file.yaml>

A list, a scalar or an empty mapping ends a path.
"""

import sys
from collections.abc import Iterator

import yaml


def leaf_keys(node: object, path: str = "") -> Iterator[str]:
    """Yield the dotted path of each leaf below node.

    Args:
        node: Parsed YAML value.
        path: Dotted path of node.

    Yields:
        Dotted leaf paths.
    """
    if not isinstance(node, dict) or not node:
        yield path
        return
    for key, value in node.items():
        yield from leaf_keys(value, f"{path}.{key}" if path else str(key))


def main() -> None:
    """Print the leaf keys of the file named on the command line."""
    with open(sys.argv[1], encoding="utf-8") as handle:
        for key in leaf_keys(yaml.safe_load(handle)):
            print(key)


if __name__ == "__main__":
    main()
