#!/usr/bin/env bats
# ------------------------------------------
# Bats: keeping ~/.bashrc in step with the repo's copy
# (00-system/06-bashrc.sh and its callers in push, update and mt-doctor)
# ------------------------------------------
# Everything runs against a fake HOME and a fake checkout in the test's tmpdir.

# shellcheck disable=SC2317,SC2034  # stubs and globals used by sourced code
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  repo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$HOME" "$repo/.bash.d/lib/registry"
  ln -s "$repo/.bash.d" "$HOME/.bash.d"

  # shellcheck disable=SC2016
  printf 'PS1=$(__cloud_ps1)\n# version 2\n' > "$repo/.bashrc"
  # shellcheck disable=SC2016
  printf 'PS1=$(__cloud_ps1)\n# version 1\n' > "$BATS_TEST_TMPDIR/old_bashrc"
  cksum < "$BATS_TEST_TMPDIR/old_bashrc" > "$repo/.bash.d/lib/registry/bashrc_versions.txt"
  cksum < "$repo/.bashrc" >> "$repo/.bash.d/lib/registry/bashrc_versions.txt"

  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET="" C_DIM=""
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/00-system/06-bashrc.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/52-git-sync.sh"
}

use_old_bashrc() { cp "$BATS_TEST_TMPDIR/old_bashrc" "$HOME/.bashrc"; }
use_edited_bashrc() {
  use_old_bashrc
  echo 'export MY_LOCAL=1' >> "$HOME/.bashrc"
}

# Run mt-get-update's git-pull path with the network and git stubbed out
git_pull_update() {
  __mt_push_update_reconcile_branch() { :; }
  git() { echo "abc123"; }
  gh() { echo "v9.9.9"; }
  VERSION_FILE="$BATS_TEST_TMPDIR/version" CONFIG_MANAGER="" UPSTREAM_REPO_PATH="o/r"
  DOTFILES_DIR="$repo" __mt_get_update_git_pull "" false
}

@test "the repo's .bashrc is in the version list" {
  grep -qxF "$(cksum < "$repo_root/.bashrc")" "$repo_root/$MT_BASHRC_VERSIONS" || {
    echo "Add it: cksum < .bashrc >> $MT_BASHRC_VERSIONS"
    return 1
  }
}

@test "bashrc state tells missing, current, stale and edited apart" {
  [ "$(__mt_bashrc_state "$repo/.bashrc")" = "missing" ]
  cp "$repo/.bashrc" "$HOME/.bashrc"
  [ "$(__mt_bashrc_state "$repo/.bashrc")" = "current" ]
  use_old_bashrc
  [ "$(__mt_bashrc_state "$repo/.bashrc")" = "stale" ]
  use_edited_bashrc
  [ "$(__mt_bashrc_state "$repo/.bashrc")" = "edited" ]
}

@test "a symlink to someone's own file is treated as edited" {
  ln -s "$BATS_TEST_TMPDIR/old_bashrc" "$HOME/.bashrc"

  [ "$(__mt_bashrc_state "$repo/.bashrc")" = "edited" ]
}

@test "push leaves the repo's .bashrc alone when ~/.bashrc differs, and warns" {
  use_edited_bashrc
  cp "$repo/.bashrc" "$BATS_TEST_TMPDIR/before"
  CONFIG_DIR="$BATS_TEST_TMPDIR/config"
  git -C "$repo" init -q # the sync step stages the checkout when done

  run __git_sync_copy_files "$repo"

  [ "$status" -eq 0 ]
  cmp "$repo/.bashrc" "$BATS_TEST_TMPDIR/before"
  [[ "$output" == *"~/.bashrc differs from $repo/.bashrc and was not copied"* ]]
}

@test "update replaces an unmodified stale ~/.bashrc and keeps a backup" {
  use_old_bashrc

  run git_pull_update

  [ "$status" -eq 0 ]
  cmp "$HOME/.bashrc" "$repo/.bashrc"
  cmp "$HOME"/.bashrc.bak.* "$BATS_TEST_TMPDIR/old_bashrc"
  [[ "$output" == *"Updated ~/.bashrc"* ]]
}

@test "update leaves an edited ~/.bashrc alone and says so in one line" {
  use_edited_bashrc

  run git_pull_update

  [ "$status" -eq 0 ]
  grep -q 'MY_LOCAL=1' "$HOME/.bashrc"
  cmp "$HOME/.bashrc.mt-new" "$repo/.bashrc"
  [ "$(grep -c 'bashrc' <<< "$output")" -eq 1 ]
  [[ "$output" == *"has local changes"*".bashrc.local"* ]]
}

@test "mt-doctor flags a ~/.bashrc that differs from the repo's" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/00-system/03-doctor.sh"
  __mt_doctor_line() { echo "$1 $2"; }
  DOTFILES_DIR="$repo"

  cp "$repo/.bashrc" "$HOME/.bashrc"
  run __mt_doctor_check_bashrc
  [[ "$output" == *"OK ~/.bashrc matches"* ]]
  use_old_bashrc
  run __mt_doctor_check_bashrc
  [[ "$output" == *"WARN"*"outdated framework copy"*"mt-get-update"* ]]
  use_edited_bashrc
  run __mt_doctor_check_bashrc
  [[ "$output" == *"WARN"*"differs from"*".bashrc.local"* ]]
}
