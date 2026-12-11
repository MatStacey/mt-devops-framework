#!/usr/bin/env bats
# ------------------------------------------
# Bats: the .bash.d module loader in .bashrc
# ------------------------------------------
# Each case sources the repo's .bashrc in a clean shell with a fake HOME whose
# modules append their name to $LOADED.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$BATS_TEST_DIRNAME/../.."
  fake_home="$BATS_TEST_TMPDIR/home"
  mkdir -p "$fake_home/.bash.d"
}

# Create module <relative path> that records its name, then runs [body]
module() {
  mkdir -p "$(dirname "$fake_home/.bash.d/$1")"
  # shellcheck disable=SC2016
  printf 'LOADED="${LOADED:+$LOADED }%s"\n%s\n' "$1" "${2:-}" > "$fake_home/.bash.d/$1"
}

# Source .bashrc under locale [1] and print the modules that loaded
loaded() {
  # shellcheck disable=SC2016
  env -i HOME="$fake_home" PATH="$PATH" LC_ALL="${1:-C}" bash --noprofile --norc -c \
    'source "$1"; echo "$LOADED"' _ "$repo_root/.bashrc"
}

@test "scripts in hidden folders are never sourced, in any locale" {
  local locale
  module 00-a.sh
  module 10-b.sh
  module .hidden/zz.sh 'cat > /dev/null'
  module .github/tool/.runtime/hook.sh 'exit 3'
  module 10-dir/.cache/nested.sh

  for locale in C en_US.UTF-8; do
    run --separate-stderr loaded "$locale"
    [ "$status" -eq 0 ]
    [ "$output" = "00-a.sh 10-b.sh" ]
  done
}

@test "a module that reads stdin does not stop later modules loading" {
  module 00-greedy.sh 'cat > /dev/null'
  module 10-b.sh 'read -r _ || true'
  module 20-c.sh

  run loaded

  [ "$output" = "00-greedy.sh 10-b.sh 20-c.sh" ]
}

@test "a module that reads stdin does not consume the shell's input" {
  module 00-greedy.sh 'cat > /dev/null'

  # shellcheck disable=SC2016
  run bash -c 'echo caller-input | env -i HOME="$1" PATH="$PATH" bash --noprofile --norc -c "source \"\$1\"; cat" _ "$2"' \
    _ "$fake_home" "$repo_root/.bashrc"

  [ "$output" = "caller-input" ]
}

@test "load order is byte order whatever the locale" {
  local locale
  module 10-a.sh
  module 10-Z.sh

  for locale in C en_US.UTF-8; do
    run --separate-stderr loaded "$locale"
    [ "$output" = "10-Z.sh 10-a.sh" ]
  done
}

@test "a symlinked .bash.d under a hidden path still loads" {
  module 00-a.sh
  mkdir -p "$BATS_TEST_TMPDIR/.checkout"
  mv "$fake_home/.bash.d" "$BATS_TEST_TMPDIR/.checkout/.bash.d"
  ln -s "$BATS_TEST_TMPDIR/.checkout/.bash.d" "$fake_home/.bash.d"

  run loaded

  [ "$output" = "00-a.sh" ]
}

@test "install-wizard.sh finds modules the same way as .bashrc" {
  # shellcheck disable=SC2016
  local pattern='find -L "$HOME/.bash.d".*sort -z'

  [ "$(grep -o "$pattern" "$repo_root/install-wizard.sh")" = "$(grep -o "$pattern" "$repo_root/.bashrc")" ]
}
