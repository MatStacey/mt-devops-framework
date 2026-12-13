#!/usr/bin/env bats
# ------------------------------------------
# Bats: mt-activity in .bash.d/20-vcs/56-activity.sh
# ------------------------------------------
# Real temporary repositories with dated commits under a fake HOME, and
# transcript fixtures written by the test. Everything runs in UTC.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export TZ=UTC
  export HOME="$BATS_TEST_TMPDIR/home"
  unset CLAUDE_CONFIG_DIR XDG_CONFIG_HOME
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  git config --global user.email me@example.test
  git config --global user.name Me
  git config --global init.defaultBranch main
  VCS_ROOT="$HOME/vcs"
  mkdir -p "$VCS_ROOT"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/53-vcs-insight.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/56-activity.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/30-ai/61-ai-sessions.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
}

# commit <repo> <date> <subject> [author email]
commit() {
  GIT_AUTHOR_DATE="$2" GIT_COMMITTER_DATE="$2" GIT_AUTHOR_EMAIL="${4:-me@example.test}" \
    git -C "$1" commit -q --allow-empty -m "$3"
}

# Two repositories with commits by two authors, inside and outside March
make_repos() {
  local repo
  for repo in "$VCS_ROOT/alpha" "$VCS_ROOT/group/beta"; do
    git init -q "$repo"
  done
  commit "$VCS_ROOT/alpha" 2026-02-01T12:00:00Z "too old"
  commit "$VCS_ROOT/alpha" 2026-03-10T12:00:00Z "alpha mine"
  commit "$VCS_ROOT/alpha" 2026-03-11T12:00:00Z "alpha theirs" them@example.test
  commit "$VCS_ROOT/alpha" 2026-03-12T12:00:00Z "look-alike author" meXexample.test
  commit "$VCS_ROOT/group/beta" 2026-03-20T12:00:00Z "beta mine"
}

@test "only your commits in the window are listed, grouped by repository" {
  make_repos
  git -C "$VCS_ROOT/alpha" switch -q -c side
  commit "$VCS_ROOT/alpha" 2026-03-13T12:00:00Z "on a side branch"
  git -C "$VCS_ROOT/alpha" switch -q main
  GIT_AUTHOR_DATE=2026-03-14T12:00:00Z GIT_COMMITTER_DATE=2026-03-14T12:00:00Z \
    git -C "$VCS_ROOT/alpha" merge -q --no-ff -m "merge side" side

  run --separate-stderr mt-activity --since 2026-03-01 --until 2026-03-31 --no-fetch

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "## alpha (2)" ]
  [[ "${lines[1]}" == 2026-03-13$'\t'*$'\ton a side branch' ]]
  [[ "${lines[2]}" == 2026-03-10$'\t'*$'\talpha mine' ]]
  [[ "$output" == *"## group/beta (1)"*"beta mine"* ]]
  [[ "$output" != *"too old"* && "$output" != *theirs* && "$output" != *look-alike* && "$output" != *"merge side"* ]]
}

@test "a repository's own user.email also counts as yours" {
  make_repos
  git -C "$VCS_ROOT/group/beta" config user.email work@example.test
  commit "$VCS_ROOT/group/beta" 2026-03-21T12:00:00Z "beta as work" work@example.test
  commit "$VCS_ROOT/alpha" 2026-03-21T12:00:00Z "alpha as work" work@example.test

  run --separate-stderr mt-activity --since 2026-03-01 --until 2026-03-31 --no-fetch

  [ "$status" -eq 0 ]
  [[ "$output" == *"## group/beta (2)"*"beta as work"*"beta mine"* ]]
  [[ "$output" != *"alpha as work"* ]]
}

@test "--all-authors includes everyone and --until keeps the whole named day" {
  make_repos

  run --separate-stderr mt-activity --since 2026-03-01 --until 2026-03-11 --all-authors --no-fetch

  [[ "$output" == *"alpha mine"* && "$output" == *"alpha theirs"* ]]
  [[ "$output" != *look-alike* && "$output" != *"beta mine"* ]]
}

@test "--author and --json give one object per commit" {
  make_repos

  run --separate-stderr mt-activity --since 2026-03-01 --author them@ --json --no-fetch

  [ "$status" -eq 0 ]
  [ "$(jq -r '"\(.repo) \(.date) \(.subject)"' <<< "$output")" = "alpha 2026-03-11 alpha theirs" ]
}

@test "stashes are not reported" {
  make_repos
  echo one > "$VCS_ROOT/alpha/file"
  git -C "$VCS_ROOT/alpha" add file
  git -C "$VCS_ROOT/alpha" stash -q

  run --separate-stderr mt-activity --since 2026-03-01 --no-fetch

  [[ "$output" != *"index on"* && "$output" != *"WIP on"* ]]
}

@test "a worktree of a listed repository is not counted twice" {
  make_repos
  git -C "$VCS_ROOT/alpha" worktree add -q "$VCS_ROOT/alpha-wt" -b wt

  run --separate-stderr mt-activity --since 2026-03-01 --no-fetch

  [ "$(grep -c 'alpha mine' <<< "$output")" -eq 1 ]
  [[ "$output" != *"## alpha-wt"* ]]
}

@test "fetching brings in new commits, --no-fetch does not" {
  git init -q "$BATS_TEST_TMPDIR/upstream"
  commit "$BATS_TEST_TMPDIR/upstream" 2026-03-02T12:00:00Z "first"
  git clone -q "$BATS_TEST_TMPDIR/upstream" "$VCS_ROOT/clone"
  commit "$BATS_TEST_TMPDIR/upstream" 2026-03-03T12:00:00Z "pushed elsewhere"

  run --separate-stderr mt-activity --since 2026-03-01 --no-fetch
  [[ "$output" != *"pushed elsewhere"* ]]

  run --separate-stderr mt-activity --since 2026-03-01
  [[ "$output" == *"pushed elsewhere"* ]]
}

@test "an unreachable remote warns once and the repository is still reported" {
  make_repos
  git -C "$VCS_ROOT/alpha" remote add origin "$BATS_TEST_TMPDIR/nowhere"

  run --separate-stderr mt-activity --since 2026-03-01

  [ "$status" -eq 0 ]
  [ "$(grep -c 'Could not fetch alpha' <<< "$stderr")" -eq 1 ]
  [[ "$output" == *"alpha mine"* ]]
}

# One JSON record: record <timestamp> <content as JSON> [extra fields as JSON]
record() {
  jq -nc --arg ts "$1" --argjson content "$2" --argjson extra "${3:-{\}}" \
    '{type: "user", timestamp: $ts, message: {content: $content}} + $extra'
}

make_sessions() {
  local dir="$HOME/.claude/projects/-work-alpha"
  mkdir -p "$dir"
  {
    record 2026-02-01T10:00:00.000Z '"BEFORE-MARKER"'
    record 2026-03-05T10:00:00.000Z '"/clear is not a prompt here"' '{"isMeta": true}'
    record 2026-03-05T10:00:01.000Z '"<command-name>/clear</command-name>"'
    record 2026-03-05T10:00:02.000Z '"SUMMARY-MARKER"' '{"isCompactSummary": true}'
    record 2026-03-05T10:00:03.000Z '[{"type": "tool_result", "content": "RESULT-MARKER"}]'
    record 2026-03-05T10:00:04.000Z '"[Request interrupted by user]"'
    record 2026-03-05T11:00:00.000Z '"\nfix the C:\\temp path\nSECOND-LINE-MARKER"'
    record 2026-03-06T09:00:00.000Z '"<command-name>/ship</command-name><command-args>the fix</command-args>"'
    record 2026-04-01T10:00:00.000Z '"AFTER-MARKER"'
  } > "$dir/aaaa.jsonl"
  # A resumed session repeats earlier records
  grep 'temp path' "$dir/aaaa.jsonl" > "$dir/bbbb.jsonl"
}

@test "--claude lists the prompts typed in the window, once each" {
  make_repos
  make_sessions

  run --separate-stderr mt-activity --since 2026-03-01 --until 2026-03-31 --claude --no-fetch

  [ "$status" -eq 0 ]
  [[ "$output" == *"beta mine"*$'\n\n## Claude Code prompts\n'* ]]
  [[ "$output" == *$'2026-03-05 11:00\t-work-alpha\tfix the C:\\temp path\n2026-03-06 09:00\t-work-alpha\t/ship the fix' ]]
  [ "$(grep -c -- '-work-alpha' <<< "$output")" -eq 2 ]
  [[ "$output" != *MARKER* && "$output" != *interrupted* ]]
}

@test "--claude --json gives prompt objects" {
  make_sessions

  run --separate-stderr mt-activity --since 2026-03-01 --until 2026-03-31 --claude --json --no-fetch

  [ "$(jq -rs 'map(.prompt) | join("|")' <<< "$output")" = 'fix the C:\temp path|/ship the fix' ]
}

@test "bad usage and unreadable dates exit 1" {
  local args
  for args in "" "--since" "--since 2026-03-01 --author a --all-authors" "--since 2026-03-01 --nope"; do
    # shellcheck disable=SC2086
    run mt-activity $args
    [ "$status" -eq 1 ]
    [[ "$output" == *"Usage: mt-activity"* ]]
  done

  run mt-activity --since yesterdayish
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unreadable date"* ]]
}

@test "a missing root or author email exits 1" {
  run mt-activity --since 2026-03-01 --root "$BATS_TEST_TMPDIR/none"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--root"* ]]

  git config --global --unset user.email
  run mt-activity --since 2026-03-01
  [ "$status" -eq 1 ]
  [[ "$output" == *"--all-authors"* ]]
}

@test "the python date reader covers the portable forms" {
  local script="$repo_root/.bash.d/lib/python/parse_date.py"
  [ "$(python3 "$script" 2026-03-01)" = "1772323200" ]
  [ "$(python3 "$script" '2026-03-01 23:59:59')" = "1772409599" ]
  local now two_weeks
  now=$(python3 "$script" now)
  two_weeks=$(python3 "$script" '2 weeks ago')
  [ $((now - two_weeks)) -ge 1209599 ] && [ $((now - two_weeks)) -le 1209602 ]
  run python3 "$script" '1 month ago'
  [ "$status" -eq 0 ]
  run python3 "$script" yesterdayish
  [ "$status" -eq 1 ]
}
