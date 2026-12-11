#!/usr/bin/env bats
# ------------------------------------------
# Bats: the public interface defined in docs/PUBLIC_INTERFACE.md
# ------------------------------------------
# The framework is loaded from a copy of this checkout (without private
# folders) in a clean shell and fake HOME. Its public commands and the leaf
# keys of the shipped config.yaml template must match the snapshots in
# tests/bash/fixtures; the wrappers listed in
# fixtures/public_interface_shadows.txt are not public. Regenerate with:
#   UPDATE_PUBLIC_INTERFACE=1 bats tests/bash/test_public_interface.bats

bats_require_minimum_version 1.5.0

COMMANDS_SNAPSHOT="fixtures/public_commands.txt"
CONFIG_KEYS_SNAPSHOT="fixtures/public_config_keys.txt"
SHADOWS="fixtures/public_interface_shadows.txt"
CONFIG_TEMPLATE=".bash.d/lib/templates/config.yaml.tpl"
REGENERATE="UPDATE_PUBLIC_INTERFACE=1 bats tests/bash/test_public_interface.bats"

# Copy the framework into <dir> as a fake HOME
copy_framework() {
  local dest="$1" repo_root="$BATS_TEST_DIRNAME/../.."
  mkdir -p "$dest"
  # Filtered in the shell: BSD grep and tar lack the GNU options for this
  (cd "$repo_root" && git ls-files -z --cached --others --exclude-standard .bash.d .bashrc |
    while IFS= read -r -d '' file; do
      case "$file" in .bash.d/40-private/* | .bash.d/lib/private/*) continue ;; esac
      [ -e "$file" ] && printf '%s\0' "$file"
    done | tar --null -T - -cf -) | tar -xf - -C "$dest"
}

# Print the commands the framework in fake HOME <dir> defines. Tools that
# commands are defined conditionally on are stubbed so every host agrees.
loaded_commands() {
  local home="$1" stubs="$1/stubs"
  mkdir -p "$stubs" "$home/.nvm" "$home/.cache/mt-devops-framework"
  echo ':' > "$home/.nvm/nvm.sh"
  printf '#!/bin/sh\necho "z() { :; }"\n' > "$stubs/zoxide"
  printf '#!/bin/sh\nexit 1\n' > "$stubs/gh"
  cp "$stubs/gh" "$stubs/curl"
  chmod +x "$stubs"/*
  env -i HOME="$home" PATH="$stubs:$PATH" TERM=dumb \
    bash --noprofile --norc "$BATS_TEST_DIRNAME/helpers/list_public_commands.sh" < /dev/null 2> "$home/load.err"
}

# Print the public commands: those loaded, without the shadowing wrappers
public_commands() {
  loaded_commands "$1" | grep -vxFf <(grep -v '^#' "$BATS_TEST_DIRNAME/$SHADOWS")
}

config_keys() {
  python3 "$BATS_TEST_DIRNAME/helpers/yaml_leaf_keys.py" "$1/$CONFIG_TEMPLATE" | LC_ALL=C sort
}

# Compare current names (file <current>) with a snapshot, naming differences
matches_snapshot() {
  local snapshot="$1" current="$2" removed added
  removed=$(LC_ALL=C comm -23 <(grep -v '^#' "$snapshot") "$current")
  added=$(LC_ALL=C comm -13 <(grep -v '^#' "$snapshot") "$current")
  [ -z "$removed" ] || printf 'Removed from the public interface (keep it, or add a deprecation shim):\n%s\n' "$removed"
  [ -z "$added" ] || printf 'Not in the snapshot (if intended, run: %s):\n%s\n' "$REGENERATE" "$added"
  [ -z "$removed$added" ]
}

write_snapshot() {
  local snapshot="$1" current="$2" title="$3"
  {
    printf '# %s covered by SemVer, see docs/PUBLIC_INTERFACE.md.\n' "$title"
    printf '# Regenerate: %s\n' "$REGENERATE"
    cat "$current"
  } > "$snapshot"
}

setup_file() {
  export FRAMEWORK_HOME="$BATS_FILE_TMPDIR/home"
  copy_framework "$FRAMEWORK_HOME"
  public_commands "$FRAMEWORK_HOME" > "$BATS_FILE_TMPDIR/commands" || {
    cat "$FRAMEWORK_HOME/load.err" >&2
    return 1
  }
  config_keys "$FRAMEWORK_HOME" > "$BATS_FILE_TMPDIR/config_keys"
  if [ -n "${UPDATE_PUBLIC_INTERFACE:-}" ]; then
    write_snapshot "$BATS_TEST_DIRNAME/$COMMANDS_SNAPSHOT" "$BATS_FILE_TMPDIR/commands" "Public commands"
    write_snapshot "$BATS_TEST_DIRNAME/$CONFIG_KEYS_SNAPSHOT" "$BATS_FILE_TMPDIR/config_keys" "config.yaml template keys"
  fi
}

@test "public commands match the snapshot" {
  [ -s "$BATS_FILE_TMPDIR/commands" ]
  matches_snapshot "$BATS_TEST_DIRNAME/$COMMANDS_SNAPSHOT" "$BATS_FILE_TMPDIR/commands"
}

@test "config.yaml template keys match the snapshot" {
  [ -s "$BATS_FILE_TMPDIR/config_keys" ]
  matches_snapshot "$BATS_TEST_DIRNAME/$CONFIG_KEYS_SNAPSHOT" "$BATS_FILE_TMPDIR/config_keys"
}

@test "a removed command and an unlisted new command are both named" {
  local home="$BATS_TEST_TMPDIR/home"
  copy_framework "$home"
  sed -i.bak 's/^mt-hub() {$/__mt_hub_gone() {/' "$home/.bash.d/20-vcs/53-vcs-insight.sh"
  printf 'mt-brand-new() { :; }\n' >> "$home/.bash.d/02-utilities/99-utils.sh"
  public_commands "$home" > "$BATS_TEST_TMPDIR/commands"

  run matches_snapshot "$BATS_TEST_DIRNAME/$COMMANDS_SNAPSHOT" "$BATS_TEST_TMPDIR/commands"

  [ "$status" -eq 1 ]
  [[ "$output" == *$'Removed from the public interface'*$'\nmt-hub\n'* ]]
  [[ "$output" == *$'Not in the snapshot'*$'\nmt-brand-new'* ]]
}

@test "a removed config.yaml template key is named" {
  grep -v '^#' "$BATS_TEST_DIRNAME/$CONFIG_KEYS_SNAPSHOT" | tail -n +2 > "$BATS_TEST_TMPDIR/keys"
  local first
  first=$(grep -v '^#' "$BATS_TEST_DIRNAME/$CONFIG_KEYS_SNAPSHOT" | head -n 1)

  run matches_snapshot "$BATS_TEST_DIRNAME/$CONFIG_KEYS_SNAPSHOT" "$BATS_TEST_TMPDIR/keys"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Removed from the public interface"*"$first"* ]]
}

@test "shadowing wrappers are defined but never public" {
  loaded_commands "$FRAMEWORK_HOME" > "$BATS_TEST_TMPDIR/loaded"

  local name
  while IFS= read -r name; do
    grep -qxF "$name" "$BATS_TEST_TMPDIR/loaded"
    run ! grep -qxF "$name" "$BATS_FILE_TMPDIR/commands"
    run ! grep -qxF "$name" "$BATS_TEST_DIRNAME/$COMMANDS_SNAPSHOT"
  done < <(grep -v '^#' "$BATS_TEST_DIRNAME/$SHADOWS")
}

@test "private folders are not part of the public interface" {
  [ ! -e "$FRAMEWORK_HOME/.bash.d/40-private" ]
  [ ! -e "$FRAMEWORK_HOME/.bash.d/lib/private" ]
}
