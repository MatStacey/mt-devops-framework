#!/usr/bin/env bats
# ------------------------------------------
# Bats: git-raise-pr prompts without a controlling terminal
# ------------------------------------------
# Each case runs under helpers/run_with_tty.py none, so there is no
# controlling terminal and /dev/tty cannot be opened. gh, git and
# __open_url are stubbed and log their arguments.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  CALL_LOG="$BATS_TEST_TMPDIR/calls.log"
  DRIVER="$BATS_TEST_TMPDIR/driver.sh"
  export repo_root CALL_LOG
  cat > "$DRIVER" << 'EOF'
source "$repo_root/.bash.d/02-utilities/99-utils.sh"
source "$repo_root/.bash.d/20-vcs/50-git.sh"
gh() {
  echo "gh $*" >> "$CALL_LOG"
  echo "${STUB_PR_STATE:-MERGED}"
}
git() {
  echo "git $*" >> "$CALL_LOG"
  [ "$*" = "config --get remote.origin.url" ] && echo "git@github.com:me/repo.git"
  return 0
}
__open_url() { echo "open $*" >> "$CALL_LOG"; }
eval "$1"
EOF
}

# Runs a snippet in the driver with no controlling terminal.
run_without_tty() {
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" none bash "$DRIVER" "$1" < /dev/null
}

@test "__mt_has_tty fails without a controlling terminal" {
  run_without_tty '__mt_has_tty; echo "rc=$?"'
  [ "$output" = "rc=1" ]
}

@test "__mt_has_tty succeeds inside a pseudo-terminal" {
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" pty bash -c 'source "$1"; __mt_has_tty' _ "$repo_root/.bash.d/02-utilities/99-utils.sh"
  [ "$status" -eq 0 ]
}

@test "the browser prompt returns 1 silently and opens nothing without a terminal" {
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" none bash -c 'bash "$1" "__git_raise_pr_confirm_open_browser && __open_url https://x; echo \"rc=\$?\"" 2> "$2"' _ "$DRIVER" "$BATS_TEST_TMPDIR/stderr" < /dev/null
  [ "$output" = "rc=1" ]
  [ ! -s "$BATS_TEST_TMPDIR/stderr" ]
  [ ! -f "$CALL_LOG" ] || ! grep -q '^open' "$CALL_LOG"
}

@test "a merged PR without a terminal stops with a warning and deletes nothing" {
  run_without_tty 'current_branch=feat; target_branch=main; __git_raise_pr_handle_dead_pr; echo "action=$__git_raise_pr_dead_pr_action"'
  [[ "$output" == *"This branch has a MERGED PR. Run git-raise-pr from a terminal to recycle it, or check out a new branch."* ]]
  [[ "$output" == *"action=error" ]]
  [[ "$output" != *"/dev/tty"* ]]
  grep -q '^gh pr view feat' "$CALL_LOG"
  run ! grep -q -- '--delete' "$CALL_LOG"
  run ! grep -qE '^git (checkout|branch)' "$CALL_LOG"
}

@test "a closed PR without a terminal stops the same way" {
  STUB_PR_STATE=CLOSED run_without_tty 'current_branch=feat; __git_raise_pr_handle_dead_pr; echo "action=$__git_raise_pr_dead_pr_action"'
  [[ "$output" == *"This branch has a CLOSED PR."* ]]
  [[ "$output" == *"action=error" ]]
  [[ "$output" != *"/dev/tty"* ]]
}

@test "an open PR without a terminal still pushes" {
  STUB_PR_STATE=OPEN run_without_tty 'current_branch=feat; __git_raise_pr_handle_dead_pr; echo "action=$__git_raise_pr_dead_pr_action"'
  [[ "$output" == *"action=done" ]]
  grep -q '^git push origin feat$' "$CALL_LOG"
}

@test "each prompt helper has exactly one docstring block directly above it" {
  local fn
  for fn in __git_raise_pr_confirm_open_browser __git_raise_pr_create_or_open __mt_has_tty; do
    run awk -v fn="$fn" -f "$BATS_TEST_DIRNAME/fixtures/git_raise_pr/docstring_blocks.awk" \
      "$repo_root/.bash.d/20-vcs/50-git.sh" "$repo_root/.bash.d/02-utilities/99-utils.sh"
    [ "$output" = "1" ]
  done
}

# ---------- sync and push reporting, against a real bare origin ----------
# These need no terminal handling, so they also run on macOS.

# A clone on branch 'feat' with one commit of its own, ahead of origin/main
make_repos() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test
  git init -q --bare -b main "$BATS_TEST_TMPDIR/origin.git"
  git clone -q "$BATS_TEST_TMPDIR/origin.git" "$BATS_TEST_TMPDIR/work" 2> /dev/null
  cd "$BATS_TEST_TMPDIR/work" || return 1
  git checkout -qb main
  echo base > shared.txt
  git add shared.txt
  git commit -qm base
  git push -q origin main
  git checkout -qb feat
  echo feature > feature.txt
  git add feature.txt
  git commit -qm feature
}

# Commit <content> to <file> on origin's main
move_target() {
  git checkout -q main
  echo "$2" > "$1"
  git add "$1"
  git commit -qm "move $1"
  git push -q origin main
  git checkout -q feat
}

# Run git-raise-pr with PR creation left out
raise_pr() {
  # shellcheck disable=SC2016
  run bash -c 'source "$repo_root/.bash.d/02-utilities/99-utils.sh"
    source "$repo_root/.bash.d/20-vcs/50-git.sh"
    __git_raise_pr_create_or_open() { :; }
    git-raise-pr -b main "$@"' _ "$@"
}

pushed_sha() { git -C "$BATS_TEST_TMPDIR/origin.git" rev-parse feat; }

@test "an unchanged target is up to date and the pushed SHA is the caller's HEAD" {
  make_repos
  local head
  head=$(git rev-parse HEAD)

  raise_pr

  [ "$status" -eq 0 ]
  [[ "$output" == *"Branch is up to date with origin/main."* ]]
  [[ "$output" == *"Pushed feat at $head."* ]]
  [ "$(git rev-parse HEAD)" = "$head" ]
}

@test "a moved target reports the merge commit and pushes it" {
  make_repos
  move_target other.txt new
  local head
  head=$(git rev-parse HEAD)

  raise_pr

  [ "$status" -eq 0 ]
  [ "$(git rev-parse HEAD)" != "$head" ]
  [[ "$output" == *"Merged origin/main into feat (new commit $(git rev-parse --short HEAD))."* ]]
  [[ "$output" != *"Branch is up to date"* ]]
  [[ "$output" == *"Pushed feat at $(git rev-parse HEAD)."* ]]
  [ "$(pushed_sha)" = "$(git rev-parse HEAD)" ]
}

@test "-n pushes the branch as it is when the target has moved" {
  make_repos
  move_target other.txt new
  local head
  head=$(git rev-parse HEAD)

  raise_pr -n

  [ "$status" -eq 0 ]
  [ "$(git rev-parse HEAD)" = "$head" ]
  [ "$(pushed_sha)" = "$head" ]
  [[ "$output" != *"Fetching"* ]]
}

@test "a real conflict is reported and leaves the branch as it was" {
  make_repos
  echo mine > shared.txt
  git commit -qam mine
  move_target shared.txt theirs
  local head
  head=$(git rev-parse HEAD)

  raise_pr

  [ "$status" -eq 1 ]
  [[ "$output" == *"Merge conflict detected with origin/main"* ]]
  [ "$(git rev-parse HEAD)" = "$head" ]
  run ! git rev-parse -q --verify MERGE_HEAD
}

@test "a merge blocked by an uncommitted change prints git's error, not a conflict" {
  make_repos
  move_target shared.txt theirs
  echo uncommitted > shared.txt

  raise_pr

  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not merge origin/main:"*"shared.txt"* ]]
  [[ "$output" != *"Merge conflict"* ]]
  [ "$(cat shared.txt)" = "uncommitted" ]
}

@test "a merge already in progress is left alone" {
  make_repos
  echo mine > shared.txt
  git commit -qam mine
  move_target shared.txt theirs
  git fetch -q origin
  git merge -q origin/main > /dev/null 2>&1 || true
  echo resolved > shared.txt

  raise_pr

  [ "$status" -eq 1 ]
  [[ "$output" == *"A merge is already in progress"* ]]
  git rev-parse -q --verify MERGE_HEAD
  [ "$(cat shared.txt)" = "resolved" ]
}

@test "a failed fetch is reported and the last fetched target is used" {
  make_repos
  git remote set-url origin "$BATS_TEST_TMPDIR/missing.git"
  git remote set-url --push origin "$BATS_TEST_TMPDIR/origin.git"

  raise_pr

  [ "$status" -eq 0 ]
  [[ "$output" == *"Could not fetch origin/main"* ]]
}

@test "an unknown option is bad usage and pushes nothing" {
  make_repos

  raise_pr -z

  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: git-raise-pr"*"[-n]"* ]]
  run ! git -C "$BATS_TEST_TMPDIR/origin.git" rev-parse -q --verify feat
}
