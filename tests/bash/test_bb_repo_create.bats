#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-repo-create in .bash.d/25-atlassian/10-bitbucket.sh
# ------------------------------------------
# mt-http is a function that logs its argv to $HTTP_LOG and any -d @file body to
# $BODIES, and serves fixtures by URL. The source has two plain variables and one
# secured one.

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
  BODIES="$BATS_TEST_TMPDIR/bodies.log"
  VAR_POSTS="$BATS_TEST_TMPDIR/var_posts"
  export SECRETS_MANAGER HTTP_LOG BODIES VAR_POSTS
  : > "$HTTP_LOG"
  : > "$BODIES"
  : > "$VAR_POSTS"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""

  # shellcheck disable=SC2317
  mt-http() {
    local last="${*: -1}" arg prev="" is_write=""
    echo "$*" >> "$HTTP_LOG"
    for arg in "$@"; do
      if [[ "$prev" == "-d" && "$arg" == @* ]]; then
        is_write=1
        cat "${arg#@}" >> "$BODIES"
        echo >> "$BODIES"
      fi
      prev="$arg"
    done
    case "$last" in
      */ws/src/pipelines_config/variables*) echo '{"values":[{"key":"PLAIN_A","secured":false,"value":"plain-value-a","uuid":"{1}"},{"key":"SECRET_KEY","secured":true,"uuid":"{2}"},{"key":"PLAIN_B","secured":false,"value":"plain value b","uuid":"{3}"}]}' ;;
      */ws/src/pipelines_config)
        [ -z "${STUB_PIPELINES_ERR:-}" ] || {
          echo "🚨 HTTP ${STUB_PIPELINES_ERR}" >&2
          return 4
        }
        echo "{\"enabled\":${STUB_PIPELINES:-true}}"
        ;;
      */ws/src) echo "{\"scm\":\"git\",\"project\":{\"key\":\"PRJ\"},\"is_private\":${STUB_PRIVATE:-true},\"fork_policy\":\"no_public_forks\",\"description\":\"source text\"}" ;;
      */ws/new/pipelines_config/variables)
        echo x >> "$VAR_POSTS"
        if [ "$(wc -l < "$VAR_POSTS")" -eq "${STUB_VAR_FAIL_AT:-0}" ]; then
          echo "🚨 HTTP 500" >&2
          return 4
        fi
        echo '{}'
        ;;
      */ws/new/pipelines_config)
        [ -z "${STUB_PUT_FAIL:-}" ] || {
          echo "🚨 HTTP 403" >&2
          return 4
        }
        echo '{}'
        ;;
      */ws/new)
        if [ -n "$is_write" ]; then
          echo '{"links":{"html":{"href":"https://bitbucket.org/ws/new"}}}'
        elif [ -n "${STUB_EXISTS:-}" ]; then
          echo '{"slug":"new"}'
        else
          echo "🚨 HTTP 404" >&2
          return 4
        fi
        ;;
    esac
  }
  # shellcheck disable=SC2317
  __mt_has_tty() { return 1; }
}

writes() { grep -c -e ' -d @' -e '-X PUT' -e '-X DELETE' "$HTTP_LOG" || true; }

@test "--yes creates the repo, enables Pipelines and copies the plain variables in order" {
  run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 0 ]
  [ "$output" = $'https://bitbucket.org/ws/new\nSecured variables not copied, set them with bb-var add -r ws/new --secured <KEY>: SECRET_KEY' ]
  mapfile -t order < <(grep -e ' -d @' -e '-X PUT' "$HTTP_LOG" | sed -E 's#.* (https://[^ ]*)$#\1#')
  [ "${order[0]}" = "https://api.bitbucket.org/2.0/repositories/ws/new" ]
  [[ "${order[1]}" == */ws/new/pipelines_config ]]
  [[ "${order[2]}" == */ws/new/pipelines_config/variables && "${order[3]}" == */ws/new/pipelines_config/variables ]]
  [ "${#order[@]}" -eq 4 ]
  grep -q '"project":{"key":"PRJ"}' "$BODIES"
  grep -q '"fork_policy":"no_public_forks"' "$BODIES"
  grep -q '"key":"PLAIN_B","value":"plain value b","secured":false' "$BODIES"
  [[ "$stderr" == *"2 plain variables to copy: PLAIN_A, PLAIN_B"* ]]
  [[ "$stderr" == *"1 secured variables need values (not copied): SECRET_KEY"* ]]
  [[ "$stderr" != *plain-value-a* ]]
}

@test "no variable value reaches a command line or the plan, and secured ones are never read" {
  run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [[ "$output$stderr" != *plain-value-a* && "$output$stderr" != *"plain value b"* ]]
  run -1 grep -q 'plain-value-a\|plain value b' "$HTTP_LOG"
  run -1 grep -q 'variables/' "$HTTP_LOG"
  run -1 grep -q 'SECRET_KEY' "$BODIES"
}

@test "a public source gives a public repo, as the plan says" {
  STUB_PRIVATE=false run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"private=false"* ]]
  [ "$(head -n 1 "$BODIES" | jq '.is_private')" = "false" ]
}

@test "a description is sent only when given" {
  run bb-repo-create ws/new --from ws/src --yes --description "My new repo"
  grep -q '"description":"My new repo"' "$BODIES"
  : > "$BODIES"
  run bb-repo-create ws/new --from ws/src --yes
  run -1 grep -q description "$BODIES"
}

@test "--dry-run prints the plan and makes reads only" {
  run --separate-stderr bb-repo-create ws/new --from ws/src --dry-run

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"project=PRJ private=true fork_policy=no_public_forks pipelines=on"* ]]
  [ "$(writes)" -eq 0 ]
}

@test "no terminal and no --yes writes nothing" {
  run --separate-stderr bb-repo-create ws/new --from ws/src

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"pass --yes"* ]]
  [ "$(writes)" -eq 0 ]
}

@test "an existing target is refused with no write" {
  STUB_EXISTS=1 run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Repository already exists"* ]]
  [ "$(writes)" -eq 0 ]
}

@test "a failing existence check other than 404 stops without writing" {
  mt-http() {
    echo "$*" >> "$HTTP_LOG"
    [[ "${*: -1}" == */ws/new ]] && {
      echo "🚨 HTTP 403" >&2
      return 4
    }
    return 0
  }
  run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -ne 0 ]
  [ "$(writes)" -eq 0 ]
}

@test "usage errors make no request" {
  run bb-repo-create ws/new
  [ "$status" -eq 1 ]
  run bb-repo-create ws/new --from other/src
  [ "$status" -eq 1 ]
  run bb-repo-create ws/Bad_Slug --from ws/src
  [ "$status" -eq 1 ]
  run bb-repo-create newonly --from ws/src
  [ "$status" -eq 1 ]
  run bb-repo-create ws/new --from ws/src --bogus
  [ "$status" -eq 1 ]

  [ ! -s "$HTTP_LOG" ]
}

@test "Pipelines off on the source means no PUT" {
  STUB_PIPELINES=false run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 0 ]
  run -1 grep -q -e '-X PUT' "$HTTP_LOG"
  [[ "$stderr" == *"pipelines=off"* ]]
}

@test "a failed second variable is reported with 1 of 2 copied and nothing is deleted" {
  STUB_VAR_FAIL_AT=2 run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 4 ]
  [[ "$stderr" == *"Created:   ws/new"* ]]
  [[ "$stderr" == *"Pipelines: enabled"* ]]
  [[ "$stderr" == *"Variables: 1 of 2 copied (stopped at PLAIN_B)"* ]]
  [[ "$stderr" == *"NOT deleted"* ]]
  [ "$output" = "" ]
  run -1 grep -q -e '-X DELETE' "$HTTP_LOG"
}

@test "a failed Pipelines request reports the repo as created with no variables copied" {
  STUB_PUT_FAIL=1 run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 4 ]
  [[ "$stderr" == *"Pipelines: NOT enabled"* ]]
  [[ "$stderr" == *"Variables: 0 of 2 copied"* ]]
  [ ! -s "$VAR_POSTS" ]
}

@test "a 404 from pipelines_config means Pipelines off: dry-run succeeds" {
  STUB_PIPELINES_ERR=404 run --separate-stderr bb-repo-create ws/new --from ws/src --dry-run

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"pipelines=off"* ]]
  [[ "$stderr" == *"2 plain variables to copy: PLAIN_A, PLAIN_B"* ]]
}

@test "a 404 from pipelines_config still copies the variables and sends no PUT" {
  STUB_PIPELINES_ERR=404 run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 0 ]
  [ "$(wc -l < "$VAR_POSTS")" -eq 2 ]
  run -1 grep -q -e '-X PUT' "$HTTP_LOG"
}

@test "a 500 from pipelines_config returns the HTTP client's code and writes nothing" {
  STUB_PIPELINES_ERR=500 run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [ "$status" -eq 4 ]
  [ "$(writes)" -eq 0 ]
}

@test "a null is_private is planned and created as private" {
  STUB_PRIVATE=null run --separate-stderr bb-repo-create ws/new --from ws/src --yes

  [[ "$stderr" == *"private=true"* ]]
  grep -q '"is_private":true' "$BODIES"
}
