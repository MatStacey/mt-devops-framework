#!/usr/bin/env bats
# ------------------------------------------
# Bats: loading the framework into an empty HOME
# ------------------------------------------
# The framework is loaded from a copy of this checkout (without private
# folders) in a clean non-interactive shell whose HOME has no cache, config or
# state directories. zoxide and kubectl are stubbed so the load-time writes
# into CACHE_DIR run on every host.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$BATS_TEST_DIRNAME/../.."
  fresh_home="$BATS_TEST_TMPDIR/home"
  stubs="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$fresh_home" "$stubs"
  # Filtered in the shell: BSD grep and tar lack the GNU options for this
  (cd "$repo_root" && git ls-files -z --cached --others --exclude-standard .bash.d .bashrc |
    while IFS= read -r -d '' file; do
      case "$file" in .bash.d/40-private/* | .bash.d/lib/private/*) continue ;; esac
      [ -e "$file" ] && printf '%s\0' "$file"
    done | tar --null -T - -cf -) | tar -xf - -C "$fresh_home"
  printf '#!/bin/sh\necho "z() { :; }"\n' > "$stubs/zoxide"
  printf '#!/bin/sh\necho ":"\n' > "$stubs/kubectl"
  printf '#!/bin/sh\nexit 1\n' > "$stubs/gh"
  cp "$stubs/gh" "$stubs/curl"
  chmod +x "$stubs"/*
}

# Load the framework in the fake HOME and print the resulting CACHE_DIR
load_framework() {
  # shellcheck disable=SC2016
  env -i HOME="$fresh_home" PATH="$stubs:$PATH" TERM=dumb \
    bash --noprofile --norc -c 'source "$HOME/.bashrc" > /dev/null; printf "%s\n" "$CACHE_DIR"' < /dev/null
}

@test "the first load in an empty HOME is clean and creates the config cache" {
  run --separate-stderr load_framework

  [ "$status" -eq 0 ]
  [ -z "$stderr" ] || {
    echo "$stderr"
    false
  }
  [ "$output" = "$fresh_home/.cache/mt-devops-framework" ]
  [ -s "$fresh_home/.cache/mt-devops-framework/.env.cache" ]
}

@test "a second load in the same HOME is clean" {
  load_framework > /dev/null 2>&1

  run --separate-stderr load_framework

  [ "$status" -eq 0 ]
  [ -z "$stderr" ] || {
    echo "$stderr"
    false
  }
  [ "$output" = "$fresh_home/.cache/mt-devops-framework" ]
}
