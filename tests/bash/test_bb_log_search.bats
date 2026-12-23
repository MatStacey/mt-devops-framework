#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-log-search in .bash.d/25-atlassian/11-bitbucket-ci.sh
# ------------------------------------------
# mt-http is a function that logs its arguments and serves fixtures by URL.
# Each repo has runs 2 and 1, each with a build, a deploy and a never-started step.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/25-atlassian/10-bitbucket.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/25-atlassian/11-bitbucket-ci.sh"
  export BITBUCKET_EMAIL="me@example.test" BITBUCKET_API_KEY="key-123"
  SECRETS_MANAGER="$BATS_TEST_TMPDIR/secrets_stub.py"
  : > "$SECRETS_MANAGER"
  HTTP_LOG="$BATS_TEST_TMPDIR/http.log"
  export SECRETS_MANAGER HTTP_LOG
  : > "$HTTP_LOG"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""

  # shellcheck disable=SC2317
  mt-http() {
    local last="${*: -1}"
    echo "$*" >> "$HTTP_LOG"
    [ -z "${STUB_ALL_FAIL:-}" ] || {
      echo "🚨 HTTP 500" >&2
      return 4
    }
    if [ -n "${STUB_REDIRECT:-}" ] && [[ "$last" == */steps/%7Bd?%7D/log && "$*" == *--no-follow* ]]; then
      echo "https://store.example.test/log?X-Goog-Signature=sig123"
      return 6
    fi
    if [ -n "${STUB_NO_LOG:-}" ] && [[ "$last" == */steps/%7Bd?%7D/log ]]; then
      echo "🚨 HTTP 404" >&2
      echo '{"error":{"key":"file-service.log.not-found"}}' >&2
      return 4
    fi
    case "$last" in
      https://store.example.test/*) printf 'Uploaded from storage token=hunter2\n' ;;
      */steps/%7Bd2%7D/log | */steps/%7Bd1%7D/log)
        if [ -n "${STUB_LOG_404:-}" ] && [[ "$last" == *"/pipelines/%7Bp1%7D/"* ]]; then
          echo "🚨 HTTP 404" >&2
          return 4
        fi
        printf 'start\nUploaded https://storage.example.test/f?X-Goog-Signature=abc123&x=1 token=hunter2\nend\n'
        ;;
      */steps/%7Bb%7D/log) printf 'Uploaded build output\n' ;;
      */steps/%7Bn%7D/log) printf 'Uploaded never\n' ;;
      */steps/\?*) printf '%s' '{"values":[{"uuid":"{b}","name":"build","started_on":"2026-11-01T10:00:00Z"},{"uuid":"{d1}","name":"'"${STUB_DEPLOY_NAME:-deploy}"'","started_on":"2026-11-01T10:05:00Z"},{"uuid":"{n}","name":"deploy later","started_on":null}]}' ;;
      */pipelines/) echo '{"values":[{"uuid":"{p2}","build_number":2},{"uuid":"{p1}","build_number":1}]}' ;;
    esac
  }
}

fetched_logs() { grep -c '/log$' "$HTTP_LOG"; }

@test "-s limits the logs fetched to matching steps that started" {
  run --separate-stderr bb-log-search Uploaded -r ws/a -s 'dep*'

  [ "$status" -eq 0 ]
  [ "$(fetched_logs)" -eq 2 ]
  [[ "$stderr" == *"Searched 2 logs in 2 runs across 1 repos; 2 hits"* ]]
  run ! grep -q 'steps/%7Bb%7D/log' "$HTTP_LOG"
  run ! grep -q 'steps/%7Bn%7D/log' "$HTTP_LOG"
}

@test "hits print as repo, build, step, start and the redacted line; -C adds neighbours" {
  run --separate-stderr bb-log-search Uploaded -r ws/a -n 1 -s deploy -C 1

  [ "$status" -eq 0 ]
  [[ "$output" == *$'ws/a\t#2\tdeploy\t2026-11-01T10:05:00Z\tstart'* ]]
  [[ "$output" == *$'ws/a\t#2\tdeploy\t2026-11-01T10:05:00Z\tend'* ]]
  [[ "$output" == *$'ws/a\t#2\tdeploy\t2026-11-01T10:05:00Z\tUploaded https://storage.example.test/f?X-Goog-Signature=***&x=1 token=***'* ]]
}

@test "a credential and a signed URL are never printed" {
  run --separate-stderr bb-log-search Uploaded -r ws/a

  [ "$status" -eq 0 ]
  [[ "$output" != *hunter2* && "$output" != *abc123* ]]
  [[ "$output" == *"token=***"* && "$output" == *"X-Goog-Signature=***"* ]]
}

@test "the pattern matches the redacted text, not the secret" {
  run --separate-stderr bb-log-search hunter2 -r ws/a

  [ "$status" -eq 1 ]
  [ "$output" = "" ]
}

@test "both repositories are searched and rows carry the repo" {
  run --separate-stderr bb-log-search Uploaded -r ws/a -r ws/b -n 1 -s deploy

  [[ "$output" == *$'ws/a\t#2\tdeploy'* && "$output" == *$'ws/b\t#2\tdeploy'* ]]
  [[ "$stderr" == *"across 2 repos"* ]]
}

@test "one log failing is warned about once and the rest are still searched" {
  STUB_LOG_404=1 run --separate-stderr bb-log-search Uploaded -r ws/a -s deploy

  [ "$status" -eq 0 ]
  [[ "$output" == *$'#2\tdeploy'* ]]
  [ "$(grep -c 'request(s) failed' <<< "$stderr")" -eq 1 ]
  [[ "$stderr" == *"HTTP 404"* ]]
}

@test "when every request fails the exit code is the HTTP client's" {
  STUB_ALL_FAIL=1 run --separate-stderr bb-log-search Uploaded -r ws/a

  [ "$status" -eq 4 ]
}

@test "no match exits 1" {
  run --separate-stderr bb-log-search 'zzz-not-there' -r ws/a

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"0 hits"* ]]
}

@test "--selector is passed to the run listing" {
  run --separate-stderr bb-log-search Uploaded -r ws/a --selector 'deploy-prod' -n 1 -s deploy

  grep -q 'target.selector.pattern=deploy-prod' "$HTTP_LOG"
}

@test "bad usage makes no request" {
  run bb-log-search Uploaded -r ws/a -n 0
  [ "$status" -eq 1 ]
  run bb-log-search Uploaded -r ws/a -n 201
  [ "$status" -eq 1 ]
  run bb-log-search "" -r ws/a
  [ "$status" -eq 1 ]
  run bb-log-search Uploaded -r ws/a -C x
  [ "$status" -eq 1 ]
  run bb-log-search Uploaded -r ws/a --selector 'bad;pattern'
  [ "$status" -eq 1 ]
  run bb-log-search '(' -r ws/a
  [ "$status" -eq 1 ]
  run bb-log-search Uploaded -r notarepo
  [ "$status" -eq 1 ]

  [ ! -s "$HTTP_LOG" ]
}

@test "a step name holding an awk escape cannot inject a control character" {
  STUB_DEPLOY_NAME='dep\\033[31mloy' run --separate-stderr bb-log-search Uploaded -r ws/a -n 1 -s 'dep*'

  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" == *'dep\033[31mloy'* ]]
}

@test "a log behind a redirect is fetched without credentials and searched redacted" {
  STUB_REDIRECT=1 run --separate-stderr bb-log-search Uploaded -r ws/a -n 1 -s deploy

  [ "$status" -eq 0 ]
  [[ "$output" == *"Uploaded from storage token=***"* ]]
  [[ "$output" != *hunter2* ]]
  second=$(grep '^--raw https://store.example.test/' "$HTTP_LOG")
  [ -n "$second" ]
  [[ "$second" != *"-u "* && "$second" != *"key-123"* ]]
}

@test "steps with no stored log are counted separately, not as failures" {
  STUB_NO_LOG=1 run --separate-stderr bb-log-search Uploaded -r ws/a -s deploy

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"2 steps had no stored log"* ]]
  [[ "$stderr" != *"request(s) failed"* ]]
}

@test "no-log steps do not hide hits from other steps" {
  STUB_NO_LOG=1 run --separate-stderr bb-log-search Uploaded -r ws/a

  [ "$status" -eq 0 ]
  [[ "$output" == *$'#2\tbuild'* ]]
  [[ "$stderr" == *"2 steps had no stored log"* ]]
}
