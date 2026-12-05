# Contributing

This covers contributing a change back upstream via a Pull Request. If you're
looking to keep your *own* fork in sync instead, see the README's
["Contributing / Becoming a Collaborator"](README.md#6-contributing--becoming-a-collaborator)
section -- that's about `mt-become-collaborator` and one-way profile syncing,
a different concept from what's on this page.

## Getting a change into a PR

If you already have the framework installed, the fastest path is its own
tooling. On a machine cut over with `mt-migrate-symlink`, `~/.bash.d` *is* the
repo checkout's `.bash.d/`, so edit there and run `mt-push-update`. On an older
machine where `~/.bash.d` is a separate deployed copy, edit `~/.bash.d/` (not the
repo clone) and `mt-push-update` syncs it across. Either way it formats, lints,
commits, pushes to your fork, and opens the PR for you -- see the README section
linked above if you haven't run `mt-become-collaborator` yet.

If you don't have the framework installed, or you're changing something
outside `.bash.d/` (`install.sh`, `.github/workflows/`, this file), just use
a normal git workflow: fork, branch, commit, push, open a PR against `main`.

## Repository layout

| Path | Purpose |
| --- | --- |
| `.bash.d/` | The framework itself -- everything here is deployed to `~/.bash.d`. |
| `docs/` | Longer-form documentation (`TEAM_INTEGRATION.md`, `PUBLIC_INTERFACE.md`) and the generated `TECHNICAL_REFERENCE.md`. |
| `tests/` | `bats` suites for bash (`tests/bash/`) and `pytest` for Python (`tests/python/`). |
| `COMMANDS.md` | Generated command index; kept at the repo root because the VS Code extension pack reads it from there. |
| `install.sh`, `install-wizard.sh`, `.bashrc` | Installation entry points. |
| `Dockerfile`, `.devcontainer/` | The Dev Container image and configuration. |

`COMMANDS.md` and `docs/TECHNICAL_REFERENCE.md` are generated (`mt-push-update`
and `mt-dump`) -- never edit them by hand.

## Module load order

`.bashrc` sources every `.sh` file under `~/.bash.d/` in a single pass:

```bash
find -L "$HOME/.bash.d" -type f -name "*.sh" ... | sort
```

Since `find | sort` is plain lexical ordering, the numbered directory
prefixes (`00-system/`, `01-ui/`, `02-utilities/`, `03-mytools/`, `10-infra/`,
`20-vcs/`, `25-atlassian/`, `30-ai/`, `40-private/`) *are* the load order, not just a
naming
convention. `00-system/00-config.sh` runs first and exports the globals
(`CONFIG_FILE`, `SECRETS_DIR`, colors aren't loaded yet at that point, etc.)
that later files depend on -- if you add a new module, pick a number that
reflects what it depends on already being loaded, not just where it feels
thematically closest.

## No inline code blocks

Multi-line Python, AWK, or template content never lives inside a bash
function as a heredoc or inline string -- it's extracted into its own file
under `lib/` (`lib/python/`, `lib/awk/`, `lib/templates/`) and invoked from
bash. This keeps each language's own tooling (`ruff`, `shellcheck`) actually
able to lint it, and keeps bash functions short enough to read. Look at any
existing function that shells out to `lib/python/*.py` or `lib/awk/*.awk` for
the pattern before adding a new one.

## Running the checks locally

CI (`.github/workflows/release.yml`) runs these on every PR; running them
yourself first saves a round trip:

```bash
# Bash lint -- same suppressions CI uses
find .bash.d -type f -name "*.sh" -print0 \
  | xargs -0 shellcheck -e SC1090,SC1091,SC2119,SC2120,SC2207,SC2015,SC2317,SC2016,SC2129,SC2028,SC1003
shellcheck -e SC1090,SC1091,SC2119,SC2120,SC2207,SC2015,SC2317,SC2016,SC2129,SC2028,SC1003 install.sh .bashrc

# Bash formatting -- Google Shell Style
shfmt -d -i 2 -ci -sr .

# Python lint
ruff check .

# Python tests
python3 -m pytest tests/python/ -v

# Bash tests
bats tests/bash/
```

`mt-test-all` runs the pytest and bats suites together (add `--lint` for
`shellcheck`/`shfmt`/`ruff`) and prints one summary.

`shellcheck`, `shfmt`, `ruff`, and `bats` are all in `dependencies.sh` --
run `bootstrap` to install anything missing. If your platform's package
manager doesn't ship a recent enough `bats`, vendor it locally instead of
skipping the check: `git clone https://github.com/bats-core/bats-core.git
&& bats-core/install.sh /some/local/dir`.

## Releases

Every merge to `main` is released automatically: `release.yml` reads the
Conventional Commit messages since the last tag and bumps the version
(`fix:` -> patch, `feat:` -> minor, anything else -> patch).

A commit marked as breaking -- a `!` after the type (`feat!:`) or a
`BREAKING CHANGE:` footer -- would bump the **major** version, so from `v0.x`
it would release `v1.0.0`. The `Block Unintended Major Release` step stops
that before any tag is pushed, unless the `ALLOW_MAJOR_RELEASE` repository
variable is `true`.

**Cutting an intended major release:**

```bash
gh variable set ALLOW_MAJOR_RELEASE --body true
# merge the PR whose commit carries the BREAKING CHANGE: footer, and wait for the release
gh variable delete ALLOW_MAJOR_RELEASE
```

**If an unintended breaking marker is already on `main`:** the release job
fails on that merge, and on every later merge too, because the marked commit
stays in the history since the last tag. Recover in one of two ways:

- If the major release was intended after all, set `ALLOW_MAJOR_RELEASE`
  as above and re-run the failed `Build and Release` job, then delete the
  variable.
- Otherwise, tag the offending merge commit with the next patch version, so
  later releases are calculated from after it. The guard's error message
  prints the exact command, for example:

  ```bash
  git tag v0.148.1 <merge-commit-sha> && git push origin v0.148.1
  ```

  That tag has no GitHub Release of its own; the next merge releases as
  normal.

## Deprecation and removal

A renamed command or flag keeps working until the next major release, and warns once. What counts as public, and so needs this, is defined in [`docs/PUBLIC_INTERFACE.md`](docs/PUBLIC_INTERFACE.md); `tests/bash/test_public_interface.bats` fails when a public command or `config.yaml` key disappears or a new one isn't in its snapshot.

- **Renaming a command:** keep the old name as a forwarding function. Its docstring description starts `Deprecated: use <new>`, and its body is two lines:

  ```bash
  #######################################
  # Deprecated: use mt-radar. Forwards every argument to mt-radar.
  # Usage: mt-hub [any mt-radar argument]
  #######################################
  mt-hub() {
    __mt_deprecated mt-hub mt-radar
    mt-radar "$@"
  }
  ```

  Use a function, never an alias. An alias can't warn and doesn't work in scripts. If the old name was an alias, `unalias` it before defining the function, or a shell that loaded the old version hits a parse error on reload.
- **Renaming a flag:** where the old flag is parsed, call `__mt_deprecated <old-flag> <new-flag>` and then behave as the new flag. Drop the old flag from tab completion.
- **The warning:** `__mt_deprecated` prints `⚠️  '<old>' is deprecated; use '<new>'. It will be removed in the next major release.` to stderr, once per shell per name. It never writes to stdout, so `--json` output stays identical, and there is no setting to silence it. `-h` on a deprecated command shows the replacement's help.
- **Hidden from listings:** the command index skips any `Deprecated:` docstring, so old names are absent from `mt-list`, `mt-search`, `mt-run`, tab completion, `COMMANDS.md` and `mt-dump`. `mt-help <old>` still works.
- **Removal:** only in a major release, and that release's notes list every removed name. Add each new shim to the table in `tests/bash/test_deprecation.bats`, which fails if a `Deprecated:` function is missing from it.
- **Never change what a flag means.** If a flag's behaviour changes, it gets a new name, and the old one is deprecated.

## Backlog: capturing workflow gaps

The goal is for this framework to be the default way anyone on the team runs
commands and performs actions in a terminal -- not just a grab-bag of
scripts, but something continuously enriched by whoever's actually using it
on real implementation work. That only happens if friction gets captured
the moment it's noticed, not silently worked around and forgotten.

When you (or an agent working on your behalf) reach for a raw shell command
because there's no `mt-` equivalent yet, or notice an existing one could be
smoother, run:

```bash
mt-suggest "short description of the gap or idea"
```

from wherever you actually are -- it doesn't need to be run from inside this
repo. It files a lightweight issue against this repo, labeled
`workflow-gap`, capturing what you were doing and your framework version
along with it. Omit the description and it'll prompt for one; see
`mt-suggest -h` for the `--bug`/`--context` options.

This is meant to be near-zero-friction: don't stop to write a full feature
request in the moment (that's what the issue templates are for later, during
triage) -- just capture that the gap exists before you lose the thought and
keep working.

File gaps that are likely to come up again, and skip one-offs tied to a
single investigation's data or project; the
[team instruction block](docs/TEAM_INTEGRATION.md#the-instruction-block)
has the exact checks agents use. Issues are public, so keep project names,
IDs and data out of the description and context. `mt-suggest` records only
whether you were in a work or personal repository, not the path.

## Recurring self-audit

This project's found its highest-value bugs by periodically auditing its own
codebase rather than waiting for issues to arrive -- worth repeating roughly
quarterly rather than treating it as a one-off. Use the same pass to triage
the `workflow-gap` label (`gh issue list --label workflow-gap` or the
[issue list itself](https://github.com/MatStacey/mt-devops-framework/issues?q=is%3Aopen+label%3Aworkflow-gap)):
close anything already solved, promote real ones into properly scoped
feature/bug issues, and fold the rest into whatever comes out of the audit.

Keep the triage in the issue tracker itself (labels and milestones) rather than
in a checked-in plan file -- a document that mirrors the issue list goes stale
the moment an issue changes.
