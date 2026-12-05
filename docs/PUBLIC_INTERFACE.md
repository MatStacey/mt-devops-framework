# Public Interface

The framework follows [Semantic Versioning](https://semver.org). From 1.0.0, a breaking change to anything listed as public needs a major release.

## Public

| Item | What is covered |
|---|---|
| Commands | Every function and alias whose name doesn't start with `_`, defined in tracked `.bash.d` files outside `40-private/` and `lib/private/`. Deprecated names count until a major release removes them. |
| Flags and arguments | Those documented under `Options:` or `Arguments:` in a command's docstring (`mt-help <command>`). |
| Exit codes | Those documented under `Returns:`. |
| Configuration | The keys in the shipped `config.yaml` template, `.bash.d/lib/templates/config.yaml.tpl`. |
| Environment variables | Those documented in the README. |
| Tab-separated output | Formats documented under `Outputs:`. Columns are only ever appended, never reordered or removed. |
| JSON output | Fields of `--json` output. Fields are only ever added. |

## Not public

- Functions and aliases starting with `_` or `__`
- Wrappers that shadow another program or a shell builtin, such as `cat`, `cd`, `ls`, `node` or `terraform`. They're listed in `tests/bash/fixtures/public_interface_shadows.txt`; a new one goes there, not in the snapshot.
- Human-readable messages, colours and emoji
- Menu layout
- File paths under `lib/`
- Cache and log file formats
- Output that isn't documented

## Breaking changes

- Removing or renaming a public item without a deprecation shim
- Changing what a flag means
- Reordering or removing output columns, or removing a JSON field
- Changing the meaning of an exit code
- Renaming or removing a `config.yaml` key without an `mt-migrate-config` migration

Renames and removals follow [Deprecation and removal](../CONTRIBUTING.md#deprecation-and-removal).

## Compatibility test

`tests/bash/test_public_interface.bats` compares the framework with two snapshots:

| Snapshot | Contents |
|---|---|
| `tests/bash/fixtures/public_commands.txt` | Every public command |
| `tests/bash/fixtures/public_config_keys.txt` | Every leaf key of the `config.yaml` template |

The test fails, naming the entry, when something in a snapshot is gone or something new isn't listed. Flags, exit codes and output formats aren't checked automatically; review them in the pull request.

After an intended change, regenerate both snapshots and commit them with the change:

```bash
UPDATE_PUBLIC_INTERFACE=1 bats tests/bash/test_public_interface.bats
```

A line removed from a snapshot is a breaking change unless it is part of a major release.
