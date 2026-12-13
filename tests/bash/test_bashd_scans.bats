#!/usr/bin/env bats
# ------------------------------------------
# Bats: the mt-help indexer and push-time ShellCheck skip hidden folders
# ------------------------------------------
# A fake ~/.bash.d holds one framework module and, in hidden folders, scripts
# such as another tool might write, each with a documented function and a
# ShellCheck error.

# shellcheck disable=SC2016,SC2034  # literal module bodies; globals for sourced code
setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  CACHE_DIR="$BATS_TEST_TMPDIR/cache"
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  write_module 10-ok.sh ours 'echo ok'
  write_module .tool/hook.sh theirs 'echo $('
  write_module 20-dir/.runtime/nested.sh theirs_nested 'echo $('

  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" CB_CYAN="" C_DIM="" C_WHITE="" C_RESET=""
  OS_FAMILY="linux"
  [ "$(uname)" = "Darwin" ] && OS_FAMILY="macos"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/03-mytools/05-mytools.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/52-git-sync.sh"
}

# Create <relative path> defining a documented function <name> with <body>
write_module() {
  mkdir -p "$(dirname "$HOME/.bash.d/$1")"
  printf '# shellcheck shell=bash\n\n#######################################\n# Demo: %s\n#######################################\n%s() {\n  %s\n}\n' \
    "$2" "$2" "$3" > "$HOME/.bash.d/$1"
}

@test "the command index leaves out functions from hidden folders" {
  __rebuild_mytools_cache

  grep -qw ours "$CACHE_DIR/.mt_data.tsv"
  run grep -c theirs "$CACHE_DIR/.mt_data.tsv"
  [ "$output" = "0" ]
}

@test "a newer file in a hidden folder does not make the index stale" {
  touch -t 202001010000 "$HOME/.bash.d/10-ok.sh"
  local before
  before=$(__bashd_latest_mod "$HOME/.bash.d")

  touch "$HOME/.bash.d/.tool/hook.sh"

  [ "$(__bashd_latest_mod "$HOME/.bash.d")" = "$before" ]
}

@test "push-time ShellCheck ignores hidden folders but still checks the rest" {
  command -v shellcheck > /dev/null || skip "shellcheck not installed"
  rm "$HOME/.bash.d/lib"

  run __mt_push_update_run_shellcheck
  [ "$status" -eq 0 ]
  [[ "$output" != *hook.sh* && "$output" != *nested.sh* ]]

  write_module 30-bad.sh ours_broken 'echo $('
  run __mt_push_update_run_shellcheck
  [ "$status" -eq 1 ]
  [[ "$output" == *30-bad.sh* ]]
}
