#!/usr/bin/env bats
# ------------------------------------------
# Bats: ai-session in .bash.d/30-ai/61-ai-sessions.sh
# ------------------------------------------
# A fake HOME holds two sessions copied from fixtures/ai_session. Every
# string ending in -MARKER is something that must never be printed.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  unset CLAUDE_CONFIG_DIR
  root="$HOME/.claude/projects"
  mkdir -p "$root/-work-alpha/aaaa1111/subagents" "$root/-work-beta"
  cp "$BATS_TEST_DIRNAME/fixtures/ai_session/conversation.jsonl" "$root/-work-alpha/aaaa1111.jsonl"
  cp "$BATS_TEST_DIRNAME/fixtures/ai_session/second.jsonl" "$root/-work-beta/aaaa2222.jsonl"
  cp "$BATS_TEST_DIRNAME/fixtures/ai_session/second.jsonl" "$root/-work-alpha/aaaa1111/subagents/agent-1.jsonl"
  touch -t 202603010900 "$root/-work-alpha/aaaa1111.jsonl"
  touch -t 202603021000 "$root/-work-beta/aaaa2222.jsonl"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/30-ai/61-ai-sessions.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
}

@test "a session prints as the conversation and the question with its options" {
  run ai-session aaaa1111

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "## user 2026-03-01T09:00:00.000Z" ]
  [ "${lines[1]}" = "/clear" ]
  [[ "$output" == *"please fix the parser"*"## assistant 2026-03-01T09:00:10.000Z"*"Looking at it now."* ]]
  [[ "$output" == *$'? Which parser?\n  - The old one: keep it\n  - A new one'* ]]
  [[ "$output" == *"the new one [31mplease[0m"* ]]
  [[ "$output" != *MARKER* && "$output" != *"→"* && "$output" != *$'\e'* ]]
  [ "$(grep -c '^## assistant' <<< "$output")" -eq 1 ]
}

@test "--tools names other tool calls without their input or output" {
  run ai-session --tools aaaa1111

  [ "$status" -eq 0 ]
  [[ "$output" == *"→ Bash"* && "$output" != *"→ AskUserQuestion"* ]]
  [[ "$output" != *MARKER* ]]
}

@test "--json prints one object per entry" {
  run ai-session --json aaaa1111

  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 5 ]
  [ "$(jq -rs 'map(keys | join(",")) | unique | join(" ")' <<< "$output")" = "role,text,ts" ]
  [ "$(jq -rs 'map(.role) | join(" ")' <<< "$output")" = "user user assistant assistant user" ]
}

@test "the jq filter narrows by role and time on its own" {
  run jq -R 'fromjson? // empty' "$root/-work-alpha/aaaa1111.jsonl"
  run jq -r --arg role user --arg since 2026-03-01T09:00:05Z --arg until 2026-03-01T09:00:05Z \
    -f "$repo_root/.bash.d/lib/jq/ai_session_text.jq" <<< "$output"

  [ "$(jq -rs 'map(.text) | join("|")' <<< "$output")" = "please fix the parser" ]
}

@test "the list is newest first with each first prompt, skipping commands and subagents" {
  run ai-session

  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == $'2026-03-02 10:00\t-work-beta\taaaa2222\twrite the release notes x'* ]]
  [ "${lines[1]}" = $'2026-03-01 09:00\t-work-alpha\taaaa1111\tplease fix the parser' ]
  local title="${lines[0]##*$'\t'}"
  [ "${#title}" -eq 80 ]
}

@test "-n limits the list" {
  run ai-session --list -n 1

  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *aaaa2222* ]]
}

@test "--search matches the conversation but not tool output" {
  run ai-session --search 'gir(affe)'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *aaaa2222* ]]

  run --separate-stderr ai-session --search 'zebra|TOOL-OUTPUT'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"No matching sessions"* ]]
}

@test "a session can be given as a file" {
  run ai-session "$root/-work-beta/aaaa2222.jsonl"

  [ "$status" -eq 0 ]
  [[ "$output" == *giraffe* ]]
}

@test "an unknown or ambiguous ID exits 1" {
  run ai-session bbbb
  [ "$status" -eq 1 ]
  [[ "$output" == *"No session matches"* ]]

  run ai-session aaaa
  [ "$status" -eq 1 ]
  [[ "$output" == *"-work-alpha/aaaa1111"* && "$output" == *"-work-beta/aaaa2222"* ]]

  run ai-session '*'
  [ "$status" -eq 1 ]
}

@test "a ! shell command prints as typed, without its output" {
  local file="$root/-work-beta/cccc.jsonl"
  jq -nc '{type: "user", timestamp: "t1", message: {content: "<bash-input>wc -l < notes | cat</bash-input>"}},
    {type: "user", timestamp: "t2", message: {content: "<bash-stdout>SHELL-OUTPUT-MARKER</bash-stdout><bash-stderr></bash-stderr>"}},
    {type: "user", timestamp: "t3", message: {content: [{type: "text", text: "<bash-stderr>SHELL-ERROR-MARKER</bash-stderr>"}]}}' > "$file"

  run ai-session cccc

  [ "$status" -eq 0 ]
  [ "$output" = $'## user t1\n! wc -l < notes | cat' ]
}

@test "bad usage exits 1" {
  local args
  for args in "-n 0" "-n x" "--search" "--tools" "--json" "--list aaaa1111" "aaaa1111 aaaa2222" "--nope"; do
    # shellcheck disable=SC2086
    run ai-session $args
    [ "$status" -eq 1 ]
  done
  run ai-session --search '('
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid search regex"* ]]
}

@test "a missing sessions directory exits 1 with a message" {
  AI_SESSION_ROOT="$BATS_TEST_TMPDIR/none" run ai-session

  [ "$status" -eq 1 ]
  [[ "$output" == *"does not exist"* ]]
}
