#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-repo-show in .bash.d/25-atlassian/12-bitbucket-repo.sh
# ------------------------------------------
# mt-http is a function that logs its argv to $HTTP_LOG and serves fixtures by URL.
# Every variable in the fixtures carries a value that must never be printed.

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
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/25-atlassian/12-bitbucket-repo.sh"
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
    local last="${*: -1}" repo
    echo "$*" >> "$HTTP_LOG"
    repo="ws/a"
    [[ "$last" == */repositories/ws/b* ]] && repo="ws/b"
    fail_with() {
      echo "🚨 HTTP $1" >&2
      return 4
    }
    case "$last" in
      */branch-restrictions*)
        [ -z "${STUB_RESTRICTIONS_ERR:-}" ] || {
          fail_with "$STUB_RESTRICTIONS_ERR"
          return 4
        }
        if [ "$repo" = "ws/a" ]; then
          echo '{"values":[{"kind":"push","branch_match_kind":"glob","pattern":"main","users":[{}],"groups":[]},{"kind":"force","branch_match_kind":"branching_model","branch_type":"production","users":[],"groups":[]}]}'
        else
          echo '{"values":[{"kind":"push","branch_match_kind":"glob","pattern":"main","users":[],"groups":[{}]}]}'
        fi
        ;;
      */pipelines_config/variables*)
        if [ "$repo" = "ws/a" ]; then
          echo '{"values":[{"key":"PLAIN_ONE","secured":false,"value":"leak-plain-value"},{"key":"SECRET_ONE","secured":true,"value":"leak-secret-value"}]}'
        else
          echo '{"values":[{"key":"PLAIN_ONE","secured":false,"value":"leak-plain-value"},{"key":"ONLY_B","secured":false,"value":"leak-b"}]}'
        fi
        ;;
      */pipelines_config)
        [ -z "${STUB_PIPELINES_ERR:-}" ] || {
          fail_with "$STUB_PIPELINES_ERR"
          return 4
        }
        echo '{"enabled":true}'
        ;;
      */deployments_config/environments/*/variables*) echo '{"values":[{"key":"DEPLOY_KEY","secured":true,"value":"leak-env-secret"},{"key":"REGION","secured":false,"value":"leak-region"}]}' ;;
      */environments/*)
        [ -z "${STUB_ENVIRONMENTS_ERR:-}" ] || {
          fail_with "$STUB_ENVIRONMENTS_ERR"
          return 4
        }
        echo '{"values":[{"uuid":"{e1}","name":"Production","environment_type":{"name":"Production"}}]}'
        ;;
      */effective-default-reviewers*) echo '{"values":[{"reviewer_type":"repository","user":{"display_name":"Rita Reviewer"}}]}' ;;
      */commits/*) echo '{"values":[{"hash":"0123456789abcdef0123","date":"2026-12-01T10:00:00+00:00"}]}' ;;
      */repositories/ws/a | */repositories/ws/b)
        echo '{"mainbranch":{"name":"main"},"is_private":true,"project":{"key":"PRJ"},"fork_policy":"no_public_forks","scm":"git","created_on":"2026-11-01T00:00:00Z"}'
        ;;
    esac
  }
}

non_get_calls() { grep -c -e ' -X ' -e ' -d ' "$HTTP_LOG" || true; }

@test "a repository prints every area and no variable value" {
  run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 0 ]
  for area in repository main-branch pipelines branch-restrictions environments environment-variables repository-variables default-reviewers; do
    [[ "$output" == *"## ${area}"* ]]
  done
  [[ "$output" == *$'main_branch\tmain'* && "$output" == *$'head_commit\t0123456789ab'* && "$output" == *$'enabled\ttrue'* ]]
  [[ "$output" == *$'push glob main\tvalue=- users=1 groups=0'* ]]
  [[ "$output" == *$'Production\ttype=Production'* ]]
  [[ "$output" == *$'Production/DEPLOY_KEY\tsecured'* && "$output" == *$'Production/REGION\tplain'* ]]
  [[ "$output" == *$'PLAIN_ONE\tplain'* && "$output" == *$'SECRET_ONE\tsecured'* ]]
  [[ "$output" == *$'Rita Reviewer\trepository'* ]]
  [[ "$output$stderr" != *leak-* ]]
}

@test "--json holds the same areas and no variable value" {
  run --separate-stderr bb-repo-show -r ws/a --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.pipelines.enabled' <<< "$output")" = "true" ]
  [ "$(jq -r '."repository-variables".SECRET_ONE' <<< "$output")" = "secured" ]
  [[ "$output$stderr" != *leak-* ]]
}

@test "only GET requests are made" {
  run bb-repo-show -r ws/a --compare ws/b

  [ "$(non_get_calls)" -eq 0 ]
  [ -s "$HTTP_LOG" ]
}

@test "--compare marks differing restrictions and variables present on one side only" {
  run --separate-stderr bb-repo-show -r ws/a --compare ws/b

  [ "$status" -eq 0 ]
  [[ "$output" == *$'branch-restrictions\tpush glob main\tvalue=- users=1 groups=0\tvalue=- users=0 groups=1\tdiffers'* ]]
  [[ "$output" == *$'branch-restrictions\tforce branching_model production\tvalue=- users=0 groups=0\t-\tonly-left'* ]]
  [[ "$output" == *$'repository-variables\tSECRET_ONE\tsecured\t-\tonly-left'* ]]
  [[ "$output" == *$'repository-variables\tONLY_B\t-\tplain\tonly-right'* ]]
  [[ "$output" == *$'repository-variables\tPLAIN_ONE\tplain\tplain\tsame'* ]]
  [[ "$output" != *head_commit* && "$output" != *$'\tcreated\t'* ]]
  [[ "$output$stderr" != *leak-* ]]
}

@test "a 403 on branch-restrictions prints unreadable, keeps the rest and exits 5" {
  STUB_RESTRICTIONS_ERR=403 run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 5 ]
  [[ "$output" == *$'## branch-restrictions\nunreadable'* ]]
  [[ "$output" == *"## default-reviewers"* && "$output" == *$'enabled\ttrue'* ]]
  [[ "$stderr" == *"branch-restrictions: unreadable (HTTP 403)"* ]]
}

@test "a 404 on branch-restrictions is also unreadable" {
  STUB_RESTRICTIONS_ERR=404 run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 5 ]
  [[ "$output" == *$'## branch-restrictions\nunreadable'* ]]
}

@test "a 404 on pipelines_config means Pipelines off, not unreadable" {
  STUB_PIPELINES_ERR=404 run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 0 ]
  [[ "$output" == *$'enabled\tfalse'* ]]
  [[ "$stderr" != *unreadable* ]]
}

@test "a 403 in one repository of a comparison is reported and exits 5" {
  STUB_RESTRICTIONS_ERR=403 run --separate-stderr bb-repo-show -r ws/a --compare ws/b

  [ "$status" -eq 5 ]
  [[ "$output" == *$'branch-restrictions\t-\tunreadable\tunreadable\tunreadable'* ]]
}

@test "another error returns the HTTP client's code" {
  STUB_PIPELINES_ERR=500 run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 4 ]
}

@test "bad usage makes no request" {
  run bb-repo-show -r
  [ "$status" -eq 1 ]
  run bb-repo-show --bogus
  [ "$status" -eq 1 ]
  run bb-repo-show -r notarepo
  [ "$status" -eq 1 ]

  [ ! -s "$HTTP_LOG" ]
}

@test "unreadable environments make the environment variables unreadable too" {
  STUB_ENVIRONMENTS_ERR=403 run --separate-stderr bb-repo-show -r ws/a

  [ "$status" -eq 5 ]
  [[ "$output" == *$'## environments\nunreadable'* ]]
  [[ "$output" == *$'## environment-variables\nunreadable'* ]]
  [[ "$output" == *"## repository-variables"* ]]
}
