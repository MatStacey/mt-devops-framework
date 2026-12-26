#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-var-usage in .bash.d/25-atlassian/13-bitbucket-var-usage.sh
# ------------------------------------------
# mt-http is a function serving fixtures by URL. The clone has origin/main and
# origin/feature/x refs made with update-ref; git fetch is stubbed.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

PLANTED_VALUE="planted-secret-value-123"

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
  source "$repo_root/.bash.d/25-atlassian/13-bitbucket-var-usage.sh"
  export BITBUCKET_EMAIL="me@example.test" BITBUCKET_API_KEY="key-123"
  SECRETS_MANAGER="$BATS_TEST_TMPDIR/secrets_stub.py"
  : > "$SECRETS_MANAGER"
  HTTP_LOG="$BATS_TEST_TMPDIR/http.log"
  GIT_LOG="$BATS_TEST_TMPDIR/git.log"
  export SECRETS_MANAGER HTTP_LOG GIT_LOG
  : > "$HTTP_LOG"
  : > "$GIT_LOG"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""

  # shellcheck disable=SC2317
  mt-http() {
    local last="${*: -1}"
    echo "$*" >> "$HTTP_LOG"
    case "$last" in
      */pipelines_config\?* | */pipelines_config)
        if [ -n "${STUB_NO_PIPELINES:-}" ]; then
          echo "🚨 HTTP 404" >&2
          return 4
        fi
        echo '{"enabled":true}'
        ;;
      */pipelines_config/variables\?*)
        printf '%s' '{"values":[{"key":"DEF_VAR","value":"'"$PLANTED_VALUE"'"},{"key":"OTHER_VAR"},{"key":"UNUSED_VAR","secured":true},{"key":"SUB_VAR"},{"key":"BAD NAME"}]}'
        ;;
      */environments/\?*)
        if [ -n "${STUB_ENV_DENIED:-}" ]; then
          echo "🚨 HTTP 403" >&2
          return 4
        fi
        if [ -n "${STUB_ENV_MISSING:-}" ]; then
          echo "🚨 HTTP 404" >&2
          return 4
        fi
        echo '{"values":[{"uuid":"{e1}","name":"Prod"}]}'
        ;;
      */deployments_config/environments/%7Be1%7D/variables\?*)
        echo '{"values":[{"key":"ENV_VAR","value":"'"$PLANTED_VALUE"'"},{"key":"ENV_UNUSED"}]}'
        ;;
      */repositories/ws/repo)
        if [ -n "${STUB_REPO_DENIED:-}" ]; then
          echo "🚨 HTTP 403" >&2
          return 4
        fi
        echo '{"mainbranch":{"name":"main"}}'
        ;;
      *)
        echo "🚨 HTTP 500 $last" >&2
        return 4
        ;;
    esac
  }
  # shellcheck disable=SC2317
  git() {
    if [ "$1" = fetch ]; then
      echo "$*" >> "$GIT_LOG"
      return "${STUB_FETCH_RC:-0}"
    fi
    command git "$@"
  }

  CLONE="$BATS_TEST_TMPDIR/clone"
  mkdir -p "$CLONE"
  cd "$CLONE"
  command git init -q -b main .
  command git config user.email t@example.test
  command git config user.name t
  command git remote add origin https://bitbucket.org/ws/repo.git
  printf 'script:\n  - echo $DEF_VAR $ENV_VAR\n  - echo SUB_VARIANT $GONE_VAR\n' > bitbucket-pipelines.yml
  command git add -A
  command git commit -qm main
  command git update-ref refs/remotes/origin/main HEAD
  command git checkout -q -b feature/x
  printf 'use OTHER_VAR here\n' > app.sh
  command git add -A
  command git commit -qm feature
  command git update-ref refs/remotes/origin/feature/x HEAD
  command git checkout -q main
}

@test "each variable is sorted into its class, with the other branches named" {
  run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 0 ]
  [[ "$output" == *$'repository\tDEF_VAR\tdefault-branch\t-'* ]]
  [[ "$output" == *$'repository\tOTHER_VAR\tother-branches\tfeature/x'* ]]
  [[ "$output" == *$'repository\tUNUSED_VAR\tunused\t-'* ]]
  [[ "$output" == *$'env:Prod\tENV_VAR\tdefault-branch\t-'* ]]
  [[ "$output" == *$'env:Prod\tENV_UNUSED\tunused\t-'* ]]
}

@test "a name that only appears inside another word is not a match" {
  run --separate-stderr bb-var-usage --no-fetch

  [[ "$output" == *$'repository\tSUB_VAR\tunused\t-'* ]]
}

@test "a name that is not a variable (deleted) is not listed, and invalid names are skipped" {
  run --separate-stderr bb-var-usage --no-fetch

  run -1 grep -E 'GONE_VAR|BAD' <<< "$output"
}

@test "--json prints the same classification" {
  run --separate-stderr bb-var-usage --no-fetch --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.[] | select(.name == "OTHER_VAR") | .branches[0]' <<< "$output")" = "feature/x" ]
  [ "$(jq -r '[.[] | select(.class == "unused")] | length' <<< "$output")" -eq 3 ]
}

@test "a read denied on the environments still prints the repository variables and exits 5" {
  STUB_ENV_DENIED=1 run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 5 ]
  [[ "$output" == *$'repository\tDEF_VAR\tdefault-branch\t-'* ]]
  [[ "$stderr" == *"Permission denied"* ]]
  run -1 grep -F 'env:' <<< "$output"
}

@test "a repository without Pipelines is its own state, not an error" {
  STUB_NO_PIPELINES=1 run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 0 ]
  [[ "$output" == *"no-pipelines"* ]]
  [ -z "$stderr" ]
}

@test "no variable value reaches stdout or stderr, and values are not requested" {
  run --separate-stderr bb-var-usage --no-fetch
  run_out="$output" run_err="$stderr"

  run -1 grep -F "$PLANTED_VALUE" <<< "$run_out$run_err"
  run -0 grep -F 'fields=next,values.key' "$HTTP_LOG"
}

@test "it fetches by default and --no-fetch skips it" {
  run --separate-stderr bb-var-usage
  [ "$status" -eq 0 ]
  [[ "$(cat "$GIT_LOG")" == *"fetch --quiet --prune origin"* ]]

  : > "$GIT_LOG"
  run --separate-stderr bb-var-usage --no-fetch
  [ ! -s "$GIT_LOG" ]
}

@test "a failed fetch is an error" {
  STUB_FETCH_RC=1 run --separate-stderr bb-var-usage

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Could not fetch"* ]]
  [ -z "$output" ]
}

@test "a missing origin/<default> ref is an error with no classification" {
  command git update-ref -d refs/remotes/origin/main

  run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No origin/main ref"* ]]
  [ -z "$output" ]
}

@test "a 404 on the environments is reported and exits 1" {
  STUB_ENV_MISSING=1 run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Not found: the environments"* ]]
}

@test "a denied repository read exits 5 with no classification" {
  STUB_REPO_DENIED=1 run --separate-stderr bb-var-usage --no-fetch

  [ "$status" -eq 5 ]
  [[ "$stderr" == *"Permission denied reading the repository"* ]]
  [ -z "$output" ]
}

@test "--branch-glob and --max-branches limit the other branches searched" {
  run --separate-stderr bb-var-usage --no-fetch --branch-glob 'release/*'
  [[ "$output" == *$'repository\tOTHER_VAR\tunused\t-'* ]]

  run --separate-stderr bb-var-usage --no-fetch --max-branches 1
  [[ "$output" == *$'repository\tOTHER_VAR\tunused\t-'* ]]
  [[ "$stderr" == *"Branch limit (1)"* ]]
}

@test "the working tree and branch are left alone" {
  before=$(
    command git status --porcelain
    command git rev-parse --abbrev-ref HEAD
  )
  run --separate-stderr bb-var-usage --no-fetch
  after=$(
    command git status --porcelain
    command git rev-parse --abbrev-ref HEAD
  )

  [ "$before" = "$after" ]
}

@test "bad usage and a clone of another repository are refused" {
  run --separate-stderr bb-var-usage --bogus
  [ "$status" -eq 1 ]

  run --separate-stderr bb-var-usage --max-branches 0
  [ "$status" -eq 1 ]

  run --separate-stderr bb-var-usage -r other/repo --no-fetch
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"inside a clone of other/repo"* ]]
}

@test "only reads are sent to Bitbucket" {
  run --separate-stderr bb-var-usage --no-fetch

  run -1 grep -E -- '-X |-d ' "$HTTP_LOG"
}
