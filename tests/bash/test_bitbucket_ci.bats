#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-pipelines, bb-env, bb-var and Bitbucket PR creation in
# .bash.d/25-atlassian/11-bitbucket-ci.sh
# ------------------------------------------
# mt-http is replaced by a function that logs its arguments (and any
# -d @file body) and serves fixtures chosen by URL.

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
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""

  # shellcheck disable=SC2317
  mt-http() {
    local last="${*: -1}" arg prev=""
    echo "$*" >> "$HTTP_LOG"
    for arg in "$@"; do
      [[ "$prev" == "-d" && "$arg" == @* ]] && cat "${arg#@}" >> "$HTTP_LOG" && echo >> "$HTTP_LOG"
      prev="$arg"
    done
    [ -n "${STUB_FAIL:-}" ] && return 4
    if [ -n "${STUB_NO_LOG:-}" ] && [[ "$last" == */steps/%7Bs2%7D/log ]]; then
      echo "🚨 HTTP 404" >&2
      echo '{"type":"error","error":{"key":"file-service.log.not-found","message":"no log"}}' >&2
      return 4
    fi
    if [ -n "${STUB_STORAGE_FAIL:-}" ] && [[ "$last" == https://store.example.test/* ]]; then
      echo "🚨 HTTP 403" >&2
      echo '<Error><Code>SignatureDoesNotMatch</Code><SignatureProvided>sigsecret99</SignatureProvided><AWSAccessKeyId>AKIAEXAMPLE</AWSAccessKeyId></Error>' >&2
      return 4
    fi
    if [ -n "${STUB_LOG_REDIRECT:-}" ] && [[ "$last" == */steps/%7Bs2%7D/log ]]; then
      [[ "$*" == *--no-follow* ]] && {
        echo "https://store.example.test/log?X-Amz-Signature=sig123"
        return 6
      }
      printf 'wrong: the redirect was followed with credentials\n'
      return 0
    fi
    case "$last" in
      */pipelines/%7Bnosteps%7D/steps/\?*) echo '{"values":[]}' ;;
      https://store.example.test/*) printf 'stored1\nAuthorization: Bearer abc.def\nstored3\n' ;;
      */steps/%7Bs3%7D/log) printf 'report https://storage.googleapis.com/b/r.html?x-goog-credential=sa%%40p.example%%2Fx&x-goog-date=20261101T000000Z&x-goog-signature=f00dcafe\n' ;;
      */steps/*/log) printf 'line1\nDB_PASSWORD=hunter2\nAuthorization: Bearer abc.def\nline4\x1b[31m\nline5\nexport API_TOKEN="q1w2"\npassword: '"'"'p3p4'"'"'\n{"password": "j5j6"}\n' ;;
      */steps/\?*) echo '{"values":[{"uuid":"{s1}","name":"Build","state":{"result":{"name":"SUCCESSFUL"}},"duration_in_seconds":12,"started_on":"2026-10-05T10:00:00Z","completed_on":"2026-10-05T10:00:12Z"},{"uuid":"{s2}","name":"Deploy","state":{"result":{"name":"FAILED","error":{"message":"Undeclared output\tvariable"}}},"duration_in_seconds":30,"started_on":"2026-10-05T10:00:12Z","completed_on":"2026-10-05T10:00:42Z"},{"uuid":"{s3}","name":"Verify","state":{"name":"IN_PROGRESS"},"started_on":"2026-10-05T10:00:42Z","completed_on":null}]}' ;;
      */pipelines/42) echo '{"uuid":"{p1}","build_number":42,"trigger":{"name":"PUSH"},"target":{"ref_name":"main","commit":{"hash":"0123456789abcdef"},"selector":{"type":"branches","pattern":"main"}}}' ;;
      */pipelines/%7Bnosteps%7D) echo '{"uuid":"{nosteps}","build_number":43,"trigger":{"name":"MANUAL"},"target":{"ref_name":"main","commit":{"hash":"fedcba9876543210"},"selector":{"type":"custom","pattern":"deploy-prod"}},"state":{"name":"COMPLETED","result":{"name":"FAILED","error":{"message":"Step is empty"}}}}' ;;
      */pipelines/) echo '{"values":[{"uuid":"{p1}","build_number":42,"state":{"result":{"name":"FAILED"}},"target":{"ref_name":"main"},"creator":{"display_name":"Al"},"duration_in_seconds":95,"created_on":"t"}]}' ;;
      */environments/\?*) echo '{"values":[{"uuid":"{e1}","name":"Staging","environment_type":{"name":"Staging"}}]}' ;;
      */variables\?*) echo '{"values":[{"uuid":"{v1}","key":"PLAIN","value":"visible","secured":false},{"uuid":"{v2}","key":"SECRET","secured":true}]}' ;;
      */pullrequests)
        if [ -n "${STUB_EXISTING_PR:-}" ]; then
          echo '{"values":[{"links":{"html":{"href":"https://bitbucket.org/ws/r/pull-requests/5"}}}]}'
        elif [[ "$*" == *"-d "* ]]; then
          echo '{"links":{"html":{"href":"https://bitbucket.org/ws/r/pull-requests/6"}}}'
        else
          echo '{"values":[]}'
        fi
        ;;
    esac
  }
  # shellcheck disable=SC2317
  mt-help() { :; }
}

@test "bb-pipelines lists recent runs" {
  run bb-pipelines -r ws/r
  [ "$status" -eq 0 ]
  [[ "$output" == *$'#42\tFAILED\t95s\tmain\tAl'* ]]
  grep -q "pagelen=10" "$HTTP_LOG"
}

@test "bb-pipelines resolves a build number and lists numbered steps" {
  run bb-pipelines -r ws/r 42
  [[ "$output" == *$'1\tSUCCESSFUL\tBuild\t12s\t2026-10-05T10:00:00Z\t2026-10-05T10:00:12Z\t{s1}'* ]]
  [[ "$output" == *$'2\tFAILED\tDeploy\t30s\t2026-10-05T10:00:12Z\t2026-10-05T10:00:42Z\t{s2}'* ]]
  [[ "$output" == *$'3\tIN_PROGRESS\tVerify\t0s\t2026-10-05T10:00:42Z\t-\t{s3}'* ]]
  grep -q "pipelines/42" "$HTTP_LOG"
}

@test "pipeline and step UUID braces are URL-encoded" {
  run bb-pipelines -r ws/r 42 --log 2
  grep -q "pipelines/%7Bp1%7D/steps/%7Bs2%7D/log" "$HTTP_LOG"
}

@test "step logs are redacted, tailed and stripped of control characters" {
  run bb-pipelines -r ws/r 42 --log 2 --tail 7
  [[ "$output" != *hunter2* ]]
  [[ "$output" != *abc.def* ]]
  [[ "$output" != *line1* ]]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" == *"DB_PASSWORD=***"* ]]
  [[ "$output" == *line5* ]]
}

@test "quoted and JSON-style secrets are redacted in step logs" {
  run bb-pipelines -r ws/r 42 --log 2 --tail 10
  [[ "$output" != *q1w2* ]]
  [[ "$output" != *p3p4* ]]
  [[ "$output" != *j5j6* ]]
  [[ "$output" == *'API_TOKEN="***"'* ]]
}

@test "signed URL credentials are redacted in step logs" {
  run bb-pipelines -r ws/r 42 --log 3
  [ "$status" -eq 0 ]
  [[ "$output" != *f00dcafe* ]]
  [[ "$output" != *p.example* ]]
  [[ "$output" == *"x-goog-credential=***&x-goog-date=20261101T000000Z&x-goog-signature=***"* ]]
}

@test "GCS V4 signed URL: signature and credential masked, path, date and expiry kept" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'https://storage.googleapis.com/b/o.xml?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Credential=sa%40p.example%2F20261101%2Fauto&X-Goog-Date=20261101T000000Z&X-Goog-Expires=600&X-Goog-SignedHeaders=host&X-Goog-Signature=abc123'
  [ "$output" = 'https://storage.googleapis.com/b/o.xml?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Credential=***&X-Goog-Date=20261101T000000Z&X-Goog-Expires=600&X-Goog-SignedHeaders=host&X-Goog-Signature=***' ]
}

@test "GCS V4 signed URL in lowercase is masked the same way" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'https://storage.googleapis.com/b/o.xml?x-goog-algorithm=GOOG4-RSA-SHA256&x-goog-credential=sa%40p.example%2Fx&x-goog-date=20261101T000000Z&x-goog-expires=600&x-goog-signedheaders=host&x-goog-signature=abc123'
  [ "$output" = 'https://storage.googleapis.com/b/o.xml?x-goog-algorithm=GOOG4-RSA-SHA256&x-goog-credential=***&x-goog-date=20261101T000000Z&x-goog-expires=600&x-goog-signedheaders=host&x-goog-signature=***' ]
}

@test "S3 presigned URL: credential, security token and signature masked" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'https://bkt.s3.example/k?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIDEXAMPLE%2F20261101&X-Amz-Date=20261101T000000Z&X-Amz-Expires=600&X-Amz-Security-Token=FQoGtok&X-Amz-SignedHeaders=host&X-Amz-Signature=deadbeef'
  [[ "$output" != *AKIDEXAMPLE* ]]
  [[ "$output" != *FQoGtok* ]]
  [[ "$output" != *deadbeef* ]]
  [[ "$output" == *"X-Amz-Credential=***&X-Amz-Date=20261101T000000Z&X-Amz-Expires=600&"* ]]
}

@test "GCS V2 signed URL: access id and signature masked, expiry kept" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'https://storage.googleapis.com/b/o?GoogleAccessId=sa@p.example&Expires=1700000000&Signature=c2ln%3D'
  [ "$output" = 'https://storage.googleapis.com/b/o?GoogleAccessId=***&Expires=1700000000&Signature=***' ]
}

@test "two signed URLs on one line are both masked" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'a https://x/o?X-Goog-Signature=s1&X-Goog-Date=d1 b https://y/o?X-Goog-Signature=s2&X-Goog-Date=d2'
  [ "$output" = 'a https://x/o?X-Goog-Signature=***&X-Goog-Date=d1 b https://y/o?X-Goog-Signature=***&X-Goog-Date=d2' ]
}

@test "Signature= outside a query string is left alone" {
  run sed -E -f "$BITBUCKET_REDACT_SED" <<< 'Signature=abc is plain'
  [ "$output" = 'Signature=abc is plain' ]
}

@test "an unknown step number is an error" {
  run bb-pipelines -r ws/r 42 --log 9
  [ "$status" -eq 1 ]
}

@test "--log without a pipeline is a usage error" {
  run bb-pipelines -r ws/r --log 1
  [ "$status" -eq 1 ]
}

@test "bb-env list shows name, type and uuid" {
  run bb-env -r ws/r list
  [[ "$output" == *$'Staging\tStaging\t{e1}'* ]]
}

@test "bb-env create posts the environment and type" {
  run bb-env -r ws/r create QA --type Staging
  [ "$status" -eq 0 ]
  grep -q '"name":"QA"' "$HTTP_LOG"
  grep -q '"name":"Staging"' "$HTTP_LOG"
}

@test "bb-env rejects an unknown type" {
  run bb-env -r ws/r create QA --type Bogus
  [ "$status" -eq 1 ]
}

@test "bb-var list hides secured values" {
  run bb-var -r ws/r list
  [[ "$output" == *$'PLAIN\tvisible'* ]]
  [[ "$output" == *$'SECRET\t(secured)'* ]]
}

@test "bb-var list -e resolves the environment to its variables endpoint" {
  run bb-var -r ws/r -e staging list
  grep -q "deployments_config/environments/%7Be1%7D/variables" "$HTTP_LOG"
}

@test "bb-var add reads the value from stdin and keeps it off the command line" {
  bb-var -r ws/r add --secured TOKEN <<< "s3cret-value"
  grep -q '"key":"TOKEN"' "$HTTP_LOG"
  grep -q '"secured":true' "$HTTP_LOG"
  # the value only ever appears in the logged request-body file, never in the argument line
  run grep -E '^[^{]*s3cret-value' "$HTTP_LOG"
  [ "$status" -eq 1 ]
}

@test "bb-var add keeps the value out of the argv of jq" {
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/jq_argv"\nexec %s "$@"\n' "$BATS_TEST_TMPDIR" "$(command -v jq)" > "$BATS_TEST_TMPDIR/shim/jq"
  chmod +x "$BATS_TEST_TMPDIR/shim/jq"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" bb-var -r ws/r add --secured TOKEN <<< "s3cret-value"
  [ -s "$BATS_TEST_TMPDIR/jq_argv" ]
  run -1 grep -q 's3cret-value' "$BATS_TEST_TMPDIR/jq_argv"
  grep -qF '"value":"s3cret-value"' "$HTTP_LOG"
}

@test "an unknown environment is an error" {
  run bb-var -r ws/r -e nope list
  [ "$status" -eq 1 ]
}

@test "missing credentials stop bb-env before any request" {
  unset BITBUCKET_API_KEY
  run bb-env -r ws/r list
  [ "$status" -eq 1 ]
  [ ! -f "$HTTP_LOG" ]
}

@test "PR creation posts the branches and returns the new URL" {
  git init -q "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo" || return 1
  run __mt_bb_create_pull_request ws/r feat main "My title" "My body"
  [ "$status" -eq 0 ]
  [ "$output" = "https://bitbucket.org/ws/r/pull-requests/6" ]
  grep -q '"title":"My title"' "$HTTP_LOG"
  grep -q '"name":"feat"' "$HTTP_LOG"
}

@test "an already-open PR is reused instead of creating a duplicate" {
  STUB_EXISTING_PR=1 run __mt_bb_create_pull_request ws/r feat main "T" "B"
  [ "$output" = "https://bitbucket.org/ws/r/pull-requests/5" ]
  run grep -q '"title"' "$HTTP_LOG"
  [ "$status" -eq 1 ]
}

@test "PR creation closes the source branch on merge by default" {
  run __mt_bb_create_pull_request ws/r feat main "T" "B"
  [ "$status" -eq 0 ]
  grep -q '"close_source_branch":true' "$HTTP_LOG"
}

@test "PR creation with close_source false keeps the source branch" {
  run __mt_bb_create_pull_request ws/r feat main "T" "B" false
  [ "$status" -eq 0 ]
  grep -q '"close_source_branch":false' "$HTTP_LOG"
}

@test "PR creation rejects a close_source that is not true or false without a request" {
  run __mt_bb_create_pull_request ws/r feat main "T" "B" yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"close_source must be true or false"* ]]
  [ ! -f "$HTTP_LOG" ]
}

@test "an already-open PR is returned without a POST or a PUT" {
  STUB_EXISTING_PR=1 run __mt_bb_create_pull_request ws/r feat main "T" "B" false
  [ "$status" -eq 0 ]
  [ "$output" = "https://bitbucket.org/ws/r/pull-requests/5" ]
  run grep -qE -- '-d |-X PUT|close_source_branch' "$HTTP_LOG"
  [ "$status" -eq 1 ]
}

@test "PR creation posts no draft field by default and draft true when asked" {
  run __mt_bb_create_pull_request ws/r feat main "T" "B"
  [ "$status" -eq 0 ]
  run -1 grep -q '"draft"' "$HTTP_LOG"

  : > "$HTTP_LOG"
  run __mt_bb_create_pull_request ws/r feat main "T" "B" true true
  [ "$status" -eq 0 ]
  grep -q '"draft":true' "$HTTP_LOG"
}

@test "PR creation rejects a draft that is not true or false without a request" {
  run __mt_bb_create_pull_request ws/r feat main "T" "B" true yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"draft must be true or false"* ]]
  [ ! -f "$HTTP_LOG" ]
}

@test "PR creation failure returns 1 so git-raise-pr can fall back" {
  STUB_FAIL=1 run __mt_bb_create_pull_request ws/r feat main "T" "B"
  [ "$status" -eq 1 ]
}

# git-raise-pr's Bitbucket branch: collaborators are stubbed, variables are
# the ones git-raise-pr sets for __git_raise_pr_create_or_open.
raise_pr_setup() {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/50-git.sh"
  # shellcheck disable=SC2034
  is_github=false origin_url="git@bitbucket.org:ws/r.git" current_branch=feat target_branch=main pr_title="T" pr_body="B"
  opened_log="$BATS_TEST_TMPDIR/opened"
  # shellcheck disable=SC2317
  __git_raise_pr_confirm_open_browser() { return 0; }
  # shellcheck disable=SC2317
  __open_url() { echo "$1" >> "$opened_log"; }
  # shellcheck disable=SC2317
  __mt_bb_resolve_repo() { echo ws/r; }
}

@test "git-raise-pr creates the Bitbucket PR through the API" {
  raise_pr_setup
  # shellcheck disable=SC2317
  __mt_bb_create_pull_request() { echo "https://bitbucket.org/ws/r/pull-requests/6"; }
  run __git_raise_pr_create_or_open
  [ "$status" -eq 0 ]
  [[ "$output" == *"pull-requests/6"* ]]
  [ "$(cat "$opened_log")" = "https://bitbucket.org/ws/r/pull-requests/6" ]
}

# Runs git-raise-pr end to end on a Bitbucket remote with every step before
# PR creation stubbed; the create helper logs the close_source it receives.
raise_pr_full_setup() {
  raise_pr_setup
  close_log="$BATS_TEST_TMPDIR/close_source"
  # shellcheck disable=SC2317
  __mt_git_default_branch() { echo main; }
  # shellcheck disable=SC2317
  git() {
    [ "$*" = "branch --show-current" ] && echo feat
    return 0
  }
  # shellcheck disable=SC2317
  __git_raise_pr_sync_with_target() { return 0; }
  # shellcheck disable=SC2317,SC2034
  __git_raise_pr_handle_dead_pr() { is_github=false origin_url="git@bitbucket.org:ws/r.git"; }
  # shellcheck disable=SC2317
  __git_raise_pr_push_branch() { return 0; }
  # shellcheck disable=SC2317
  __mt_bb_create_pull_request() {
    echo "$6" > "$close_log"
    echo "https://bitbucket.org/ws/r/pull-requests/6"
  }
}

@test "git-raise-pr closes the Bitbucket source branch by default" {
  raise_pr_full_setup
  run git-raise-pr -t T -m B
  [ "$status" -eq 0 ]
  [ "$(cat "$close_log")" = "true" ]
}

@test "git-raise-pr -k keeps the Bitbucket source branch" {
  raise_pr_full_setup
  run git-raise-pr -k -t T -m B
  [ "$status" -eq 0 ]
  [ "$(cat "$close_log")" = "false" ]
}

@test "git-raise-pr -d passes draft to the Bitbucket PR, and omits it otherwise" {
  raise_pr_full_setup
  # shellcheck disable=SC2317
  __mt_bb_create_pull_request() {
    echo "${7:-unset}" > "$close_log"
    echo "https://bitbucket.org/ws/r/pull-requests/6"
  }
  run git-raise-pr -d -t T -m B
  [ "$status" -eq 0 ]
  [ "$(cat "$close_log")" = "true" ]

  run git-raise-pr -t T -m B
  [ "$(cat "$close_log")" = "false" ]
}

@test "git-raise-pr -d adds --draft to gh pr create, and nothing by default" {
  raise_pr_full_setup
  gh_log="$BATS_TEST_TMPDIR/gh.log"
  # shellcheck disable=SC2317
  gh() {
    echo "$*" >> "$gh_log"
    [ "$1 $2" = "pr create" ] && echo "https://github.com/me/r/pull/1"
    return 0
  }
  # shellcheck disable=SC2317,SC2034
  __git_raise_pr_handle_dead_pr() { is_github=true origin_url="git@github.com:me/r.git"; }
  run git-raise-pr -d -t T -m B
  [ "$status" -eq 0 ]
  grep -q '^pr create .*--draft' "$gh_log"

  : > "$gh_log"
  run git-raise-pr -t T -m B
  grep -q '^pr create' "$gh_log"
  run -1 grep -q -- '--draft' "$gh_log"
}

@test "a reused open Bitbucket PR warns on stderr when draft was asked, and not otherwise" {
  STUB_EXISTING_PR=1 run --separate-stderr __mt_bb_create_pull_request ws/r feat main "T" "B" true true
  [ "$status" -eq 0 ]
  [ "$output" = "https://bitbucket.org/ws/r/pull-requests/5" ]
  [[ "$stderr" == *"draft not applied"* ]]

  STUB_EXISTING_PR=1 run --separate-stderr __mt_bb_create_pull_request ws/r feat main "T" "B" true false
  [ -z "$stderr" ]
}

@test "git-raise-pr -d warns when an open GitHub PR is reused, and not otherwise" {
  raise_pr_setup
  is_github=true UPSTREAM_REPO_PATH=me/r pr_draft=true
  # shellcheck disable=SC2317
  gh() {
    [ "$1" = api ] && [ "$2" = user ] && echo me
    [ "$1" = api ] && [ "$2" != user ] && echo "https://github.com/me/r/pull/9"
    return 0
  }
  run __git_raise_pr_create_or_open
  [ "$status" -eq 0 ]
  [[ "$output" == *"-d not applied: an open PR for this branch already exists"* ]]

  pr_draft=false
  run __git_raise_pr_create_or_open
  [[ "$output" != *"-d not applied"* ]]
}

@test "git-raise-pr -d warns when the browser fallback cannot make a draft" {
  raise_pr_setup
  pr_draft=true
  # shellcheck disable=SC2317
  __mt_bb_create_pull_request() { return 1; }
  run __git_raise_pr_create_or_open
  [[ "$output" == *"-d cannot be applied from the browser"* ]]
}

@test "git-raise-pr rejects an unknown option" {
  raise_pr_full_setup
  run git-raise-pr -z
  [ "$status" -eq 1 ]
  [[ "$output" == *"[-k]"* ]]
  [ ! -f "$close_log" ]
}

@test "git-raise-pr falls back to the browser compare URL when the API fails" {
  raise_pr_setup
  # shellcheck disable=SC2317
  __mt_bb_create_pull_request() { return 1; }
  run __git_raise_pr_create_or_open
  [[ "$output" == *"API request failed"* ]]
  [[ "$(cat "$opened_log")" == *"bitbucket.org/ws/r/pull-requests/new?source=feat&dest=main"* ]]
}

@test "a pipeline with no steps reports its result and error instead of nothing" {
  run bb-pipelines -r ws/r '{nosteps}'
  [ "$status" -eq 0 ]
  [[ "$output" == *FAILED* ]]
  [[ "$output" == *"Step is empty"* ]]
}

@test "the no-steps output starts with the run header" {
  run bb-pipelines -r ws/r '{nosteps}'
  [ "${lines[0]}" = "#43 MANUAL main fedcba987654 custom:deploy-prod" ]
  [[ "${lines[1]}" == "No steps ran."* ]]
  [ "$(grep -c 'pipelines/%7Bnosteps%7D$' "$HTTP_LOG")" -eq 1 ]
}

@test "a run's step table starts with a header line from one pipeline GET" {
  run bb-pipelines -r ws/r 42
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "#42 PUSH main 0123456789ab branches:main" ]
  [ "$(grep -c 'pipelines/42$' "$HTTP_LOG")" -eq 1 ]
}

@test "--log prints no header" {
  run bb-pipelines -r ws/r 42 --log 1
  [[ "$output" != *"#42 PUSH"* ]]
}

@test "a failed step's error message is the 8th column, - when there is none" {
  run bb-pipelines -r ws/r 42
  [[ "$output" == *$'\t{s2}\tUndeclared output variable'* ]]
  [[ "$output" == *$'\t{s1}\t-'* ]]
  [ "$(awk -F'\t' 'NR > 1 { print NF }' <<< "$output" | sort -u)" = "8" ]
}

# Serves the pipelines list from a fixture, regardless of query.
stub_run_list() {
  RUN_LIST_FIXTURE="$BATS_TEST_DIRNAME/fixtures/bb_pipelines/$1"
  export RUN_LIST_FIXTURE
  # shellcheck disable=SC2317
  mt-http() {
    echo "$*" >> "$HTTP_LOG"
    case "$*" in
      *page=2*) command cat "$BATS_TEST_DIRNAME/fixtures/bb_pipelines/scan_page2.json" ;;
      *) command cat "$RUN_LIST_FIXTURE" ;;
    esac
  }
}

@test "the run list shows each selector type in a 7th column" {
  stub_run_list runs_by_type.json
  run bb-pipelines -r ws/r
  [ "$status" -eq 0 ]
  [[ "$output" == *$'#10\tSUCCESSFUL\t60s\tmain\tAl\t2026-10-10T10:00:00Z\tcustom:deploy-prod'* ]]
  [[ "$output" == *$'\tbranches:main'* ]]
  [[ "$output" == *$'\ttags:v*'* ]]
  [[ "$output" == *$'\tpull-requests:**'* ]]
  [[ "$output" == *$'\tdefault'* ]]
  [[ "$output" == *$'\tbranches:release (imported: shared-build)'* ]]
  [[ "$output" == *$'#4\tCOMPLETED\t1s\tstaging\tAl\t2026-10-04T10:00:00Z\t-'* ]]
  [ "$(awk -F'\t' '{ print NF }' <<< "$output" | sort -u)" = "7" ]
}

@test "--selector filters on the server by selector pattern" {
  stub_run_list runs_by_type.json
  run bb-pipelines -r ws/r --selector deploy-prod
  [ "$status" -eq 0 ]
  grep -q -- '-q target.selector.pattern=deploy-prod' "$HTTP_LOG"
}

@test "--selector with an invalid value exits 1 without a request" {
  run bb-pipelines -r ws/r --selector 'bad;value'
  [ "$status" -eq 1 ]
  [ ! -f "$HTTP_LOG" ]
}

@test "--by-selector prints the newest run of each selector over two pages, stalest first" {
  stub_run_list scan_page1.json
  run bb-pipelines -r ws/r --by-selector -n 6
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]}" = $'-\t#2\tCOMPLETED\t2026-10-02T10:00:00Z' ]
  [ "${lines[1]}" = $'custom:nightly\t#3\tSUCCESSFUL\t2026-10-03T10:00:00Z' ]
  [ "${lines[2]}" = $'custom:deploy-prod\t#29\tFAILED\t2026-10-29T10:00:00Z' ]
  [ "${lines[3]}" = $'branches:main\t#30\tSUCCESSFUL\t2026-10-30T10:00:00Z' ]
  grep -q 'page=1' "$HTTP_LOG"
  grep -q 'page=2' "$HTTP_LOG"
}

@test "--by-selector warns when the scan stops before the oldest run" {
  stub_run_list scan_page1.json
  run --separate-stderr bb-pipelines -r ws/r --by-selector -n 2
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"older runs may exist"* ]]
  [ "$(grep -c 'pagelen=2' "$HTTP_LOG")" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "--by-selector without -n scans the default 300 runs, 100 per page" {
  stub_run_list scan_page1.json
  run bb-pipelines -r ws/r --by-selector
  [ "$status" -eq 0 ]
  grep -q 'pagelen=100' "$HTTP_LOG"
}

@test "--by-selector cannot be combined with a build, --log or --wait" {
  run bb-pipelines -r ws/r --by-selector 42
  [ "$status" -eq 1 ]
  run bb-pipelines -r ws/r --by-selector 42 --wait
  [ "$status" -eq 1 ]
  run bb-pipelines -r ws/r --selector deploy-prod 42 --log 1
  [ "$status" -eq 1 ]
  [ ! -f "$HTTP_LOG" ]
}

@test "--by-selector rejects a scan size above the maximum" {
  run bb-pipelines -r ws/r --by-selector -n 2001
  [ "$status" -eq 1 ]
  [ ! -f "$HTTP_LOG" ]
}

@test "the header shows a pull-request run's source branch" {
  run jq -r -L "$HOME/.bash.d/lib/jq" -f "$HOME/.bash.d/lib/jq/bb_pipeline_header.jq" <<< '{"build_number":7,"trigger":{"name":"PULLREQUEST_CREATED"},"target":{"source":"feat/x","commit":{"hash":"abc"},"selector":{"type":"pull-requests","pattern":"**"}}}'
  [ "$output" = "#7 PULLREQUEST_CREATED feat/x abc pull-requests:**" ]
}

# --- bb-pipelines --stop and --run-step -------------------------------------
# The documented responses: stopPipeline returns 204 and steps/{uuid}/start 202,
# both with no body. $WRITE_DIR/states holds the run's states, one per poll
# ("STATE|STAGE|RESULT"; the last one repeats).

DEFAULT_STEPS='[{"uuid":"{s1}","name":"Build","state":{"name":"COMPLETED","result":{"name":"SUCCESSFUL"}}},{"uuid":"{s2}","name":"Deploy to prod","state":{"name":"PENDING","stage":{"name":"PAUSED"}},"environment":{"uuid":"{e1}"}},{"uuid":"{s3}","name":"Verify","state":{"name":"PENDING"}}]'

write_stub() {
  export WRITE_DIR="$BATS_TEST_TMPDIR/write"
  mkdir -p "$WRITE_DIR"
  printf '%s\n' "${1:-IN_PROGRESS|PAUSED|}" > "$WRITE_DIR/states"
  # shellcheck disable=SC2317
  sleep() { :; }
  # shellcheck disable=SC2317
  mt-http() {
    local last="${*: -1}" line state stage result
    echo "$*" >> "$HTTP_LOG"
    case "$last" in
      */stopPipeline) return 0 ;;
      */start)
        [ -n "${STUB_START_409:-}" ] && {
          echo "🚨 HTTP 409" >&2
          return 4
        }
        return 0
        ;;
      */pipelines/50 | */pipelines/%7Bw1%7D)
        line=$(head -n 1 "$WRITE_DIR/states")
        [ "$(wc -l < "$WRITE_DIR/states")" -gt 1 ] && sed -i.bak 1d "$WRITE_DIR/states"
        IFS='|' read -r state stage result <<< "$line"
        printf '{"uuid":"{w1}","build_number":50,"state":{"name":"%s","stage":{"name":"%s"},"result":{"name":"%s"}},"target":{"ref_name":"main","commit":{"hash":"0123456789abcdef"}}}' \
          "$state" "$stage" "$result"
        ;;
      */steps/%7Bs2%7D) echo '{"uuid":"{s2}","name":"Deploy to prod","state":{"name":"IN_PROGRESS"}}' ;;
      */steps/\?*)
        if [ -f "$WRITE_DIR/steps_after_polls" ] && [ "$(grep -c 'pipelines/%7Bw1%7D$' "$HTTP_LOG")" -gt 1 ]; then
          printf '{"values":%s}' "$(cat "$WRITE_DIR/steps_after_polls")"
        else
          printf '{"values":%s}' "${STUB_STEPS:-$DEFAULT_STEPS}"
        fi
        ;;
      */environments/\?*) echo '{"values":[{"uuid":"{e1}","name":"Production"}]}' ;;
    esac
  }
  # shellcheck disable=SC2317
  __mt_has_tty() { return 1; }
}

posts() { grep -c -- '-X POST' "$HTTP_LOG" || true; }

@test "--stop --yes posts one stopPipeline and polls until the run is COMPLETED" {
  write_stub $'IN_PROGRESS|PAUSED|\nIN_PROGRESS|PAUSED|\nCOMPLETED|COMPLETED|STOPPED'
  run --separate-stderr bb-pipelines -r ws/r 50 --stop --yes

  [ "$status" -eq 0 ]
  [ "$output" = "#50 STOPPED" ]
  [ "$(posts)" -eq 1 ]
  grep -q -- '-X POST.*pipelines/%7Bw1%7D/stopPipeline' "$HTTP_LOG"
  [[ "$stderr" == *"Stop pipeline #50 of ws/r: branch main, commit 0123456789ab"* ]]
}

@test "--stop that never settles says so and exits 1" {
  write_stub
  BITBUCKET_STOP_SETTLE_SECONDS=1 run --separate-stderr bb-pipelines -r ws/r 50 --stop --yes

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"accepted the stop, but #50 is still IN_PROGRESS/PAUSED"* ]]
  [ "$(posts)" -eq 1 ]
}

@test "--stop on a completed run makes no POST" {
  write_stub 'COMPLETED|COMPLETED|SUCCESSFUL'
  run bb-pipelines -r ws/r 50 --stop --yes

  [ "$status" -eq 0 ]
  [[ "$output" == *"already COMPLETED"* ]]
  [ "$(posts)" -eq 0 ]
}

@test "--run-step --yes starts the paused step, naming its deployment environment" {
  write_stub
  run --separate-stderr bb-pipelines -r ws/r 50 --run-step --yes

  [ "$status" -eq 0 ]
  [ "$output" = "step 2 'Deploy to prod': IN_PROGRESS" ]
  [ "$(posts)" -eq 1 ]
  grep -q -- '-X POST.*pipelines/%7Bw1%7D/steps/%7Bs2%7D/start' "$HTTP_LOG"
  [[ "$stderr" == *"Resume step 2 (Deploy to prod) of pipeline #50"*"DEPLOYS to Production"* ]]
}

@test "--run-step picks a step by name, number or UUID" {
  write_stub
  run bb-pipelines -r ws/r 50 --run-step "Deploy to prod" --yes
  [ "$status" -eq 0 ]
  run bb-pipelines -r ws/r 50 --run-step 2 --yes
  [ "$status" -eq 0 ]
  run bb-pipelines -r ws/r 50 --run-step '{s2}' --yes
  [ "$status" -eq 0 ]

  [ "$(grep -c 'steps/%7Bs2%7D/start' "$HTTP_LOG")" -eq 3 ]
}

@test "--run-step refuses a step that is not resumable, a run that is not paused, and an ambiguous name" {
  write_stub
  run bb-pipelines -r ws/r 50 --run-step 1 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Step 1 (Build) is COMPLETED/-; only a PENDING step"* ]]
  run bb-pipelines -r ws/r 50 --run-step nope --yes
  [ "$status" -eq 1 ]

  STUB_STEPS='[{"uuid":"{a}","name":"Deploy","state":{"name":"PENDING","stage":{"name":"PAUSED"}}},{"uuid":"{b}","name":"Deploy","state":{"name":"PENDING","stage":{"name":"PAUSED"}}}]' \
    run bb-pipelines -r ws/r 50 --run-step Deploy --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 steps are called Deploy"*"{a}"*"{b}"* ]]

  run bb-pipelines -r ws/r 50 --run-step 3 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Step 3 (Verify) is PENDING/-"* ]]
  write_stub 'COMPLETED|COMPLETED|FAILED'
  run bb-pipelines -r ws/r 50 --run-step 2 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"already COMPLETED"* ]]

  [ "$(posts)" -eq 0 ]
}

@test "without a terminal and without --yes, neither action makes a POST" {
  write_stub
  run bb-pipelines -r ws/r 50 --stop
  [ "$status" -eq 1 ]
  [[ "$output" == *"pass --yes"* ]]
  run bb-pipelines -r ws/r 50 --run-step
  [ "$status" -eq 1 ]
  [[ "$output" == *"pass --yes"* ]]

  [ "$(posts)" -eq 0 ]
}

# Writes a script that runs --stop on a pseudo-terminal
write_terminal_driver() {
  {
    printf 'source "%s"\n' "$repo_root/.bash.d/02-utilities/39-http-client.sh" \
      "$repo_root/.bash.d/02-utilities/99-utils.sh" \
      "$repo_root/.bash.d/25-atlassian/10-bitbucket.sh" \
      "$repo_root/.bash.d/25-atlassian/11-bitbucket-ci.sh"
    printf 'BITBUCKET_EMAIL=a BITBUCKET_API_KEY=b SECRETS_MANAGER=/dev/null\n'
    # shellcheck disable=SC2016
    printf 'mt-http() {\n  echo "$*" >> "%s"\n  case "${*: -1}" in\n' "$HTTP_LOG"
    printf '    */stopPipeline) return 0 ;;\n'
    printf '    */pipelines/50) echo %s ;;\n' "'{\"uuid\":\"{w1}\",\"build_number\":50,\"state\":{\"name\":\"IN_PROGRESS\",\"stage\":{\"name\":\"PAUSED\"}},\"target\":{\"ref_name\":\"main\"}}'"
    printf '    */pipelines/%%7Bw1%%7D) echo %s ;;\n  esac\n}\n' "'{\"state\":{\"name\":\"COMPLETED\",\"result\":{\"name\":\"STOPPED\"}}}'"
    printf 'bb-pipelines -r ws/r 50 --stop\n'
  } > "$BATS_TEST_TMPDIR/driver.sh"
}

@test "on a terminal, only y goes ahead" {
  write_terminal_driver
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" type n bash "$BATS_TEST_TMPDIR/driver.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cancelled"* ]]
  [ "$(posts)" -eq 0 ]

  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" type y bash "$BATS_TEST_TMPDIR/driver.sh"
  [ "$status" -eq 0 ]
  [ "$(posts)" -eq 1 ]
}

# After the 202 the run still shows the resumed step as paused; later polls show it running,
# then paused on the next manual step ($WRITE_DIR/steps_after_polls names that one).
resume_and_wait_stub() {
  # Two reads of the build number come first, then the first poll still shows the resumed step
  write_stub $'IN_PROGRESS|PAUSED|\nIN_PROGRESS|PAUSED|\nIN_PROGRESS|PAUSED|\nIN_PROGRESS|RUNNING|\n'"$1"
  printf '%s' '[{"uuid":"{s2}","name":"Deploy to prod","state":{"name":"COMPLETED"}},{"uuid":"{s4}","name":"Promote","state":{"name":"PENDING","stage":{"name":"PAUSED"}}}]' \
    > "$WRITE_DIR/steps_after_polls"
}

@test "--run-step --wait --stop-at-pause ignores the stale pause on the resumed step and returns 10 at the next one" {
  resume_and_wait_stub 'IN_PROGRESS|PAUSED|'
  run --separate-stderr bb-pipelines -r ws/r 50 --run-step --yes --wait --stop-at-pause

  [ "$status" -eq 10 ]
  [[ "$output" == *"#50 PAUSED Promote"* ]]
  [[ "$output" != *"PAUSED Deploy to prod"* ]]
  [ "$(posts)" -eq 1 ]
}

@test "--run-step --wait gives no stale pause notice and ends with the result" {
  resume_and_wait_stub 'COMPLETED|COMPLETED|SUCCESSFUL'
  run --separate-stderr bb-pipelines -r ws/r 50 --run-step --yes --wait

  [ "$status" -eq 0 ]
  [[ "$output" == *"#50 SUCCESSFUL"* ]]
  [[ "$stderr" != *"waiting for a manual trigger on step 'Deploy to prod'"* ]]
}

@test "the plan says when Bitbucket does not report a deployment environment" {
  write_stub
  STUB_STEPS='[{"uuid":"{s2}","name":"Deploy to prod","state":{"name":"PENDING","stage":{"name":"PAUSED"}}}]' \
    run --separate-stderr bb-pipelines -r ws/r 50 --run-step --yes

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Resume step 1 (Deploy to prod)"*"deployment environment: not reported by Bitbucket"* ]]
}

@test "the default step is the first PENDING one that is PAUSED or HALTED, from one steps list" {
  write_stub
  STUB_STEPS='[{"uuid":"{a}","name":"Auto","state":{"name":"PENDING"}},{"uuid":"{b}","name":"Gate","state":{"name":"PENDING","stage":{"name":"HALTED"}}},{"uuid":"{c}","name":"Later","state":{"name":"PENDING","stage":{"name":"PAUSED"}}}]' \
    run bb-pipelines -r ws/r 50 --run-step --yes

  [ "$status" -eq 0 ]
  grep -q 'steps/%7Bb%7D/start' "$HTTP_LOG"
  [ "$(grep -c 'pipelines/%7Bw1%7D/steps/?' "$HTTP_LOG")" -eq 1 ]
}

@test "a 409 on the start request is explained and nothing else is fetched" {
  write_stub
  STUB_START_409=1 run --separate-stderr bb-pipelines -r ws/r 50 --run-step --yes

  [ "$status" -eq 4 ]
  [[ "$stderr" == *"can no longer be resumed"*"already resumed or has expired"* ]]
  [ "$output" = "" ]
  [ "$(grep -c 'steps/%7Bs2%7D$' "$HTTP_LOG")" -eq 0 ]
}

@test "--stop and --run-step usage errors make no call" {
  write_stub
  local args
  for args in "--stop --run-step" "--stop --log 1" "--stop --by-selector" "--stop --selector main" \
    "--stop --commit abc1234" "--run-step --log 1" "--stop --stop-at-pause" "--yes"; do
    # shellcheck disable=SC2086
    run bb-pipelines -r ws/r 50 $args
    [ "$status" -eq 1 ]
  done
  run bb-pipelines -r ws/r --stop --yes
  [ "$status" -eq 1 ]
  [ ! -s "$HTTP_LOG" ]
}

@test "a completed step's log is fetched from the redirect URL without credentials" {
  STUB_LOG_REDIRECT=1 run --separate-stderr bb-pipelines -r ws/r 42 --log 2

  [ "$status" -eq 0 ]
  [[ "$output" == *"stored1"*"Authorization: Bearer ***"*"stored3"* ]]
  [[ "$output" != *"abc.def"* ]]
  grep -q -- '--no-follow .*steps/%7Bs2%7D/log$' "$HTTP_LOG"
  second=$(grep '^--raw https://store.example.test/' "$HTTP_LOG")
  [ -n "$second" ]
  [[ "$second" != *"-u "* && "$second" != *"-b "* && "$second" != *"me@example.test"* && "$second" != *"key-123"* ]]
}

@test "a running step's log that comes back directly needs no second request" {
  run --separate-stderr bb-pipelines -r ws/r 42 --log 2

  [ "$status" -eq 0 ]
  run -1 grep -q 'store.example.test' "$HTTP_LOG"
}

@test "a step with no stored log gets one plain line and exit 4" {
  STUB_NO_LOG=1 run --separate-stderr bb-pipelines -r ws/r 42 --log 2

  [ "$status" -eq 4 ]
  [[ "$stderr" == *"Step 2 has no stored log in Bitbucket (it may not have run or was stopped; Bitbucket also reports this for a while about logs that exist, so if it ran, try again later)."* ]]
  [[ "$stderr" != *"file-service"* && "$stderr" != *"{"* ]]
}

@test "another 404 still shows the original error" {
  STUB_FAIL=1 run --separate-stderr bb-pipelines -r ws/r 42 --log 2

  [ "$status" -eq 4 ]
  [[ "$stderr" != *"no stored log"* ]]
}

@test "a failed storage download prints only the status, never the response" {
  STUB_LOG_REDIRECT=1 STUB_STORAGE_FAIL=1 run --separate-stderr bb-pipelines -r ws/r 42 --log 2

  [ "$status" -eq 4 ]
  [[ "$stderr" == *"Could not download the log from storage (HTTP 403)."* ]]
  [[ "$stderr" != *SignatureProvided* && "$stderr" != *sigsecret99* && "$stderr" != *AKIAEXAMPLE* ]]
}
