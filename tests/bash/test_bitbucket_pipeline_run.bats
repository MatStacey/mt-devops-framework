#!/usr/bin/env bats
# ------------------------------------------
# Bats: bb-pipeline-run in .bash.d/25-atlassian/11-bitbucket-ci.sh
# ------------------------------------------
# mt-http is replaced by a function that logs its arguments and any -d @file
# body, and serves the trigger response and a scripted sequence of pipeline
# states (STUB_STATES, space-separated "STATE[/RESULT]", last one repeats).
# PAUSED is a run held at a manual step, shaped as the real API returns it.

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
  POLLS="$BATS_TEST_TMPDIR/polls"
  LISTS="$BATS_TEST_TMPDIR/lists"
  export SECRETS_MANAGER HTTP_LOG POLLS LISTS
  : > "$POLLS"
  : > "$LISTS"
  BITBUCKET_PIPELINE_POLL_SECONDS=0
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
    case "$last" in
      */pullrequests/*)
        [ -z "${STUB_PR_MISSING:-}" ] || return 4
        jq -nc --arg state "${STUB_PR_STATE:-OPEN}" --arg fork "${STUB_PR_FORK:-ws/r}" '{state: $state,
          source: {branch: {name: "feature/x"}, commit: {hash: "aaaaaaaaaaaa"}, repository: {full_name: $fork}},
          destination: {branch: {name: "main"}, commit: {hash: "bbbbbbbbbbbb"}, repository: {full_name: "ws/r"}}}'
        return 0
        ;;
      */commit/*)
        # The 40-character form repeats the 12-character hash
        local short="${last##*/}"
        [ -z "${STUB_COMMIT_EMPTY:-}" ] || short=""
        echo "{\"hash\":\"${short}${short}${short}${short:0:4}\"}"
        return 0
        ;;
      */pipelines/)
        [ -z "${STUB_TRIGGER_FAIL:-}" ] || return 4
        ;;
    esac
    if [[ "$last" == */pipelines/%7Bp-1%7D && -n "${STUB_POLL_FAILS:-}" ]]; then
      local seen
      seen=$(wc -l < "$POLLS")
      if [ "$seen" -lt "$STUB_POLL_FAILS" ]; then
        echo poll >> "$POLLS"
        echo '{"error":{"message":"There was an error processing your request"}}' >&2
        return 4
      fi
    fi
    case "$last" in
      */pipelines/)
        if [[ "$*" == *" -d "* ]]; then
          echo '{"uuid":"{p-1}","build_number":61}'
        else
          local lists
          lists=$(wc -l < "$LISTS")
          echo list >> "$LISTS"
          if [ "$lists" -lt "${STUB_LIST_EMPTY_POLLS:-0}" ]; then
            echo '{"values":[{"uuid":"{p-0}","build_number":60,"target":{"commit":{"hash":"ffff000"}}}]}'
          else
            echo '{"values":[{"uuid":"{p-0}","build_number":60,"target":{"commit":{"hash":"ffff000"}}},{"uuid":"{p-1}","build_number":61,"target":{"commit":{"hash":"abc1234def"}}}]}'
          fi
        fi
        ;;
      */pipelines/42) echo '{"uuid":"{p-1}","build_number":42}' ;;
      */steps/\?*)
        if [ -n "${STUB_HALT:-}" ]; then
          jq -nc --arg env "${STUB_HALT_ENV:-Production}" --arg holder_state "${STUB_HOLDER_STATE:-COMPLETED}" \
            --arg reason "${STUB_HALT_REASON:-pipeline_step_halted_reason_concurrent_deployment}" --arg holder_missing "${STUB_HOLDER_MISSING:-}" \
            '{values: [{uuid: "{s-1}", name: "Build", state: {name: "COMPLETED", result: {name: "SUCCESSFUL"}}},
              {uuid: "{s-9}", name: "Deploy prod", state: {name: "PENDING", type: "pipeline_step_state_pending",
                stage: {name: "HALTED", type: "pipeline_step_state_pending_halted",
                  reason: ({type: $reason, pipeline_uuid: "{p-17}", step_uuid: "{s-17}", deployment_uuid: "{d-1}",
                    environment: {type: "deployment_environment", uuid: "{e-1}", name: $env, slug: "prod"}}
                    + (if $holder_missing != "" then {} else {pipeline_: {type: "pipeline", uuid: "{p-17}", build_number: 17,
                      state: {name: $holder_state, type: "pipeline_state_completed"}}} end))}}}]}'
          return 0
        fi
        if [[ " ${STUB_STATES:-} " == *" PAUSED "* ]]; then
          [ -z "${STUB_STEPS_FAIL:-}" ] || return 4
          echo '{"values":[{"name":"Build","state":{"name":"COMPLETED","result":{"name":"SUCCESSFUL"}},"trigger":{"type":"pipeline_step_trigger_automatic"},"uuid":"{s-1}"},{"name":"Smoke test","state":{"name":"PENDING","stage":{"name":"PENDING"}},"trigger":{"type":"pipeline_step_trigger_manual"},"uuid":"{s-2}"},{"name":"Deploy prod","state":{"name":"PENDING","stage":{"name":"PAUSED"}},"trigger":{"type":"pipeline_step_trigger_manual"},"uuid":"{s-3}"}]}'
          return 0
        fi
        echo '{"values":[{"name":"Build","state":{"name":"COMPLETED","result":{"name":"SUCCESSFUL"}},"duration_in_seconds":5,"uuid":"{s-1}"}]}'
        ;;
      */pipelines/%7Bp-1%7D)
        local -a states=(${STUB_STATES:-COMPLETED/SUCCESSFUL})
        local n
        n=$(wc -l < "$POLLS")
        echo poll >> "$POLLS"
        local current="${states[$((n < ${#states[@]} ? n : ${#states[@]} - 1))]}"
        if [ "$current" = PAUSED ] || [ "$current" = HALTED ]; then
          echo '{"state":{"name":"IN_PROGRESS","type":"pipeline_state_in_progress","stage":{"name":"'"$current"'"}}}'
          return 0
        fi
        jq -nc --arg s "${current%%/*}" --arg r "${current#*/}" '{state: ({name: $s} + (if $r != $s then {result: {name: $r}} else {} end))}'
        ;;
    esac
  }
  # shellcheck disable=SC2317
  mt-help() { echo "help called"; }
}

@test "a branch run posts a ref target with a custom selector" {
  run bb-pipeline-run -r ws/r --branch feat/x --pattern deploy-stage --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Triggered pipeline #61 {p-1}"* ]]
  grep -qF '"target":{"type":"pipeline_ref_target","ref_type":"branch","ref_name":"feat/x","selector":{"type":"custom","pattern":"deploy-stage"}}' "$HTTP_LOG"
  grep -q 'repositories/ws/r/pipelines/$' "$HTTP_LOG"
  run -1 grep -qF '"variables"' "$HTTP_LOG"
}

@test "a commit run posts a commit target without a selector" {
  run bb-pipeline-run -r ws/r --commit abc1234 --yes
  [ "$status" -eq 0 ]
  grep -qF '"target":{"type":"pipeline_commit_target","commit":{"type":"commit","hash":"abc1234"}}' "$HTTP_LOG"
  run -1 grep -qF 'selector' "$HTTP_LOG"
}

@test "variables are sent, and a secured one is read from the environment, not the command line" {
  DEPLOY_TOKEN="s3cr3t-value" run bb-pipeline-run -r ws/r --branch main --var ENV=stage --secured-var DEPLOY_TOKEN --yes
  [ "$status" -eq 0 ]
  grep -qF '{"key":"ENV","value":"stage","secured":false}' "$HTTP_LOG"
  grep -qF '{"key":"DEPLOY_TOKEN","value":"s3cr3t-value","secured":true}' "$HTTP_LOG"
  [[ "$output" != *s3cr3t-value* ]]
  if grep -F 's3cr3t-value' "$HTTP_LOG" | grep -vq '^{'; then false; fi
}

@test "without --yes and without a terminal it refuses and makes no request" {
  run bb-pipeline-run -r ws/r --branch main < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"--yes"* ]]
  [ ! -s "$HTTP_LOG" ]
}

@test "--wait polls through the states and exits 0 when the pipeline succeeds" {
  STUB_STATES="PENDING IN_PROGRESS COMPLETED/SUCCESSFUL" run bb-pipeline-run -r ws/r --branch main --wait --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"PENDING"*"IN_PROGRESS"*"COMPLETED"* || "$output" == *"#61 SUCCESSFUL"* ]]
  [[ "$output" == *"#61 SUCCESSFUL"* ]]
  [ "$(wc -l < "$POLLS")" -eq 3 ]
}

@test "--wait exits 1 when the pipeline fails" {
  STUB_STATES="IN_PROGRESS COMPLETED/FAILED" run bb-pipeline-run -r ws/r --branch main --wait --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"#61 FAILED"* ]]
}

@test "--wait gives up with 124 at the timeout" {
  STUB_STATES="IN_PROGRESS" run bb-pipeline-run -r ws/r --branch main --wait --timeout 1 --yes
  [ "$status" -eq 124 ]
  [[ "$output" == *"Gave up waiting"* ]]
}

@test "a trigger API failure returns the mt-http code" {
  STUB_FAIL=1 run bb-pipeline-run -r ws/r --branch main --yes
  [ "$status" -eq 4 ]
}

@test "usage errors make no request" {
  run bb-pipeline-run -r ws/r --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --commit abc1234 --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch 'a b' --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --commit nothex --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --var NOEQUALS --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --var 'bad key=1' --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --secured-var UNSET_VARIABLE --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --timeout 0 --yes
  [ "$status" -eq 1 ]
  run bb-pipeline-run -r ws/r --branch a --bogus
  [ "$status" -eq 1 ]
  [ ! -s "$HTTP_LOG" ]
}

@test "-h shows help" {
  run bb-pipeline-run -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"help called"* ]]
}

@test "a secured value never appears in the argv of jq" {
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/jq_argv"\nexec %s "$@"\n' "$BATS_TEST_TMPDIR" "$(command -v jq)" > "$BATS_TEST_TMPDIR/shim/jq"
  chmod +x "$BATS_TEST_TMPDIR/shim/jq"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" DEPLOY_TOKEN="s3cr3t-value" run bb-pipeline-run -r ws/r --branch main --secured-var DEPLOY_TOKEN --yes
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/jq_argv" ]
  run -1 grep -q 's3cr3t-value' "$BATS_TEST_TMPDIR/jq_argv"
  grep -qF '"value":"s3cr3t-value","secured":true' "$HTTP_LOG"
}

@test "--wait retries a transient failed status check and still reports the real result" {
  STUB_POLL_FAILS=2 STUB_STATES="COMPLETED/SUCCESSFUL" run bb-pipeline-run -r ws/r --branch main --wait --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status check failed (1/5)"* && "$output" == *"Status check failed (2/5)"* ]]
  [[ "$output" == *"#61 SUCCESSFUL"* ]]
}

@test "--wait never exits 0 when the state stays unknown: repeated failures return the API code" {
  STUB_POLL_FAILS=99 run bb-pipeline-run -r ws/r --branch main --wait --yes
  [ "$status" -eq 4 ]
  [[ "$output" == *"state of pipeline #61 is unknown"* ]]
  [[ "$output" != *SUCCESSFUL* ]]
}

@test "--wait times out with 124 when status checks keep failing within the allowed retries" {
  BITBUCKET_POLL_MAX_FAILURES=99999 STUB_POLL_FAILS=99999 run bb-pipeline-run -r ws/r --branch main --wait --timeout 1 --yes
  [ "$status" -eq 124 ]
}

@test "bb-pipelines --wait on a build number waits and prints the result and step table" {
  STUB_STATES="IN_PROGRESS COMPLETED/SUCCESSFUL" run bb-pipelines -r ws/r 42 --wait
  [ "$status" -eq 0 ]
  [[ "$output" == *"#42 SUCCESSFUL"* ]]
  [[ "$output" == *"Build"* ]]
}

@test "bb-pipelines --wait exits 1 for a failed run and still prints the step table" {
  STUB_STATES="COMPLETED/FAILED" run bb-pipelines -r ws/r 42 --wait
  [ "$status" -eq 1 ]
  [[ "$output" == *"#42 FAILED"* ]]
  [[ "$output" == *"Build"* ]]
}

@test "bb-pipelines --wait on an already completed run polls once" {
  STUB_STATES="COMPLETED/SUCCESSFUL" run bb-pipelines -r ws/r 42 --wait
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$POLLS")" -eq 1 ]
}

@test "bb-pipelines --wait times out with 124 and prints no step table" {
  STUB_STATES="IN_PROGRESS" run bb-pipelines -r ws/r 42 --wait --timeout 1
  [ "$status" -eq 124 ]
  [[ "$output" != *"Build"* ]]
  run -1 grep -q 'steps/' "$HTTP_LOG"
}

@test "bb-pipelines --wait passes through the API code when polls keep failing" {
  STUB_POLL_FAILS=99 STUB_STATES="IN_PROGRESS" run bb-pipelines -r ws/r 42 --wait
  [ "$status" -eq 4 ]
  [[ "$output" != *"Build"* ]]
}

@test "bb-pipelines --commit --wait waits for the run to appear, then reports it" {
  STUB_LIST_EMPTY_POLLS=1 STUB_STATES="COMPLETED/SUCCESSFUL" run bb-pipelines -r ws/r --commit abc1234 --wait
  [ "$status" -eq 0 ]
  [[ "$output" == *"Waiting for a pipeline on abc1234"* ]]
  [[ "$output" == *"#61 SUCCESSFUL"* ]]
  [[ "$output" == *"Build"* ]]
  [ "$(wc -l < "$LISTS")" -eq 2 ]
}

@test "bb-pipelines --commit --wait times out with 124 when no run appears" {
  STUB_LIST_EMPTY_POLLS=999 run bb-pipelines -r ws/r --commit abc1234 --wait --timeout 1
  [ "$status" -eq 124 ]
  [[ "$output" == *"No pipeline for abc1234 appeared within 1s"* ]]
}

@test "bb-pipelines --commit --wait returns the API code after repeated list failures" {
  STUB_FAIL=1 run bb-pipelines -r ws/r --commit abc1234 --wait
  [ "$status" -eq 4 ]
}

@test "bb-pipelines wait usage errors make no request" {
  local -a bad=(
    "--wait"
    "42 --commit abc1234 --wait"
    "--commit abc1234"
    "42 --wait --log 1"
    "42 --timeout 5"
    "--commit nothex --wait"
    "42 --wait --timeout 0"
  )
  local args
  for args in "${bad[@]}"; do
    : > "$HTTP_LOG"
    # shellcheck disable=SC2086
    run bb-pipelines -r ws/r $args
    [ "$status" -eq 1 ]
    [ ! -s "$HTTP_LOG" ]
  done
}

# ---------- paused at a manual step ----------

# Number of "waiting for a manual trigger" notices in $stderr
notices() { grep -c 'is waiting for a manual trigger' <<< "$stderr"; }

@test "--wait keeps waiting through a pause, noting it once and only on stderr" {
  STUB_STATES="PAUSED PAUSED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "#42 SUCCESSFUL" ]
  [[ "$output" != *"PAUSED"* && "$output" != *"manual trigger"* ]]
  [ "$(notices)" -eq 1 ]
  [[ "$stderr" == *"step 'Deploy prod' (--stop-at-pause returns here)"* ]]
  [ "$(wc -l < "$POLLS")" -eq 3 ]
}

@test "a long pause reads the steps once" {
  STUB_STATES="PAUSED PAUSED PAUSED COMPLETED/SUCCESSFUL" \
    run --separate-stderr bb-pipeline-run -r ws/r --branch x --wait --yes

  [ "$status" -eq 0 ]
  [ "$(notices)" -eq 1 ]
  [ "$(grep -c 'steps/' "$HTTP_LOG")" -eq 1 ]
}

@test "a run that resumes and pauses again is noted again" {
  STUB_STATES="PAUSED IN_PROGRESS PAUSED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [ "$status" -eq 0 ]
  [ "$(notices)" -eq 2 ]
}

@test "--stop-at-pause returns 10, naming the step and printing the table" {
  STUB_STATES="IN_PROGRESS PAUSED" run --separate-stderr bb-pipelines -r ws/r 42 --wait --stop-at-pause --timeout 600

  [ "$status" -eq 10 ]
  [[ "$output" == *"#42 PAUSED Deploy prod"* ]]
  [[ "$output" == *$'3\t'*"Deploy prod"* ]]
  [[ "$stderr" == *"#42 is waiting for a manual trigger on step 'Deploy prod'"* ]]
  [ "$(wc -l < "$POLLS")" -eq 2 ]
}

@test "--stop-at-pause still returns 10 when the steps can't be read" {
  STUB_STATES="PAUSED" STUB_STEPS_FAIL=1 run bb-pipelines -r ws/r 42 --wait --stop-at-pause

  [ "$status" -eq 10 ]
  [[ "$output" == *"#42 PAUSED -"* ]]
}

@test "bb-pipeline-run --stop-at-pause returns 10 on a paused run" {
  STUB_STATES="PAUSED" run bb-pipeline-run -r ws/r --branch x --wait --stop-at-pause --yes

  [ "$status" -eq 10 ]
  [[ "$output" == *"#61 PAUSED Deploy prod"* ]]
}

@test "--stop-at-pause without --wait is a usage error and triggers nothing" {
  run bb-pipelines -r ws/r 42 --stop-at-pause
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: bb-pipelines"* ]]

  run bb-pipeline-run -r ws/r --branch x --stop-at-pause --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: bb-pipeline-run"* ]]
  [ ! -f "$HTTP_LOG" ]
}

# ---------- pull-request pipelines ----------

# The JSON body of the trigger POST
posted() { grep '^{' "$HTTP_LOG"; }
posts() { grep -c '^{' "$HTTP_LOG"; }

@test "--pr posts a pull request target with full hashes and the ** selector" {
  run bb-pipeline-run -r ws/r --pr 42 --yes

  [ "$status" -eq 0 ]
  [[ "$output" == *"Triggered pipeline #61"* ]]
  local full_source full_dest
  full_source="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  full_dest="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  [ "$(posted | jq -cS .)" = "$(jq -ncS --arg s "$full_source" --arg d "$full_dest" '{target: {type: "pipeline_pullrequest_target",
    source: "feature/x", destination: "main", destination_commit: {hash: $d}, commit: {type: "commit", hash: $s},
    pullrequest: {id: 42}, selector: {type: "pull-requests", pattern: "**"}}}')" ]
}

@test "--pr --pattern sends that glob, and variables still go along" {
  run bb-pipeline-run -r ws/r --pr 42 --pattern 'feature/*' --var A=1 --yes

  [ "$status" -eq 0 ]
  [ "$(posted | jq -r '.target.selector | "\(.type) \(.pattern)"')" = "pull-requests feature/*" ]
  [ "$(posted | jq -r '.variables[0].key')" = "A" ]
}

@test "--pr --wait follows the run to its result" {
  run bb-pipeline-run -r ws/r --pr 42 --wait --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"#61 SUCCESSFUL"* ]]

  : > "$POLLS"
  STUB_STATES="COMPLETED/FAILED" run bb-pipeline-run -r ws/r --pr 42 --wait --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"#61 FAILED"* ]]
}

@test "--pr refuses a PR that is not open or comes from a fork, without a POST" {
  STUB_PR_STATE=MERGED run bb-pipeline-run -r ws/r --pr 42 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"PR #42 is MERGED"* ]]

  STUB_PR_STATE=DECLINED run bb-pipeline-run -r ws/r --pr 42 --yes
  [ "$status" -eq 1 ]

  STUB_PR_FORK=someone/r run bb-pipeline-run -r ws/r --pr 42 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"fork"* ]]

  [ "$(posts)" -eq 0 ]
}

@test "--pr on an unknown PR returns the API code without a POST" {
  STUB_PR_MISSING=1 run bb-pipeline-run -r ws/r --pr 42 --yes

  [ "$status" -eq 4 ]
  [ "$(posts)" -eq 0 ]
}

@test "--pr does not post when a full commit hash can't be read" {
  STUB_COMMIT_EMPTY=1 run bb-pipeline-run -r ws/r --pr 42 --yes

  [ "$status" -eq 1 ]
  [ "$(posts)" -eq 0 ]
}

@test "a failed --pr trigger returns the API code and hints at --pattern" {
  STUB_TRIGGER_FAIL=1 run bb-pipeline-run -r ws/r --pr 42 --yes

  [ "$status" -eq 4 ]
  [[ "$output" == *"pass that with --pattern"* ]]
}

@test "--pr usage errors make no request" {
  local args
  for args in "--pr 42 --branch x" "--pr 42 --commit abc1234" "--pr abc" "--pr 0" "--pr" "--branch x --pr"; do
    # shellcheck disable=SC2086
    run bb-pipeline-run -r ws/r --yes $args
    [ "$status" -eq 1 ]
    [[ "$output" == *"Usage: bb-pipeline-run"* ]]
  done
  [ ! -f "$HTTP_LOG" ]
}

@test "--pr without --yes or a terminal makes no request" {
  run bb-pipeline-run -r ws/r --pr 42

  [ "$status" -eq 1 ]
  [ ! -f "$HTTP_LOG" ]
}

@test "--wait prints the halt once with the environment and holder, and keeps waiting" {
  STUB_HALT=1 STUB_STATES="HALTED HALTED HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [ "$status" -eq 0 ]
  [[ "$output" == *"#42 SUCCESSFUL"* ]]
  [[ "$stderr" == *"#42 is halted on step 'Deploy prod': Production is held by #17"* ]]
  [ "$(grep -c 'is halted on step' <<< "$stderr")" -eq 1 ]
}

@test "a halt whose holder has finished suggests the --run-step command" {
  STUB_HALT=1 STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [[ "$stderr" == *"The holder has finished: bb-pipelines 42 --run-step Deploy\\ prod --yes"* ]]
}

@test "a halt whose holder is still running does not suggest the command yet" {
  STUB_HALT=1 STUB_HOLDER_STATE=IN_PROGRESS STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [[ "$stderr" == *"It can be resumed with bb-pipelines 42 --run-step once #17 finishes."* ]]
  [[ "$stderr" != *"The holder has finished"* ]]
}

@test "a halt without the embedded holder pipeline says another run holds it, with no lookup" {
  STUB_HALT=1 STUB_HOLDER_MISSING=1 STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [[ "$stderr" == *"Production is held by another run"* ]]
  run -1 grep -q '%7Bp-17%7D' "$HTTP_LOG"
}

@test "--stop-at-halt returns 11 with the step and holder build" {
  STUB_HALT=1 STUB_STATES="HALTED" run --separate-stderr bb-pipelines -r ws/r 42 --wait --stop-at-halt

  [ "$status" -eq 11 ]
  [[ "$output" == *"#42 HALTED Deploy prod 17"* ]]
  [[ "$output" == *"Build"* ]]
}

@test "bb-pipeline-run --stop-at-halt returns 11 on a halted run" {
  STUB_HALT=1 STUB_STATES="HALTED" run --separate-stderr bb-pipeline-run -r ws/r --branch x --wait --stop-at-halt --yes

  [ "$status" -eq 11 ]
  [[ "$output" == *"HALTED Deploy prod 17"* ]]
}

@test "--stop-at-pause does not stop at a halt" {
  STUB_HALT=1 STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait --stop-at-pause

  [ "$status" -eq 0 ]
}

@test "a step halted for another reason is not reported as a concurrent-deployment halt" {
  STUB_HALT=1 STUB_HALT_REASON=pipeline_step_halted_reason_other STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [ "$status" -eq 0 ]
  [[ "$stderr" != *"is halted"* ]]
}

@test "API text in a halt notice has control characters stripped" {
  STUB_HALT=1 STUB_HALT_ENV=$'Prod\e[31m\\n' STUB_STATES="HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait

  [[ "$stderr" != *$'\e'* ]]
}

@test "--stop-at-halt needs --wait" {
  run --separate-stderr bb-pipelines -r ws/r 42 --stop-at-halt
  [ "$status" -eq 1 ]

  run --separate-stderr bb-pipeline-run -r ws/r --branch x --stop-at-halt --yes
  [ "$status" -eq 1 ]
}

@test "a HALTED run triggers exactly one steps read across many polls, and a RUNNING run none" {
  STUB_HALT=1 STUB_STATES="HALTED HALTED HALTED HALTED COMPLETED/SUCCESSFUL" run --separate-stderr bb-pipelines -r ws/r 42 --wait
  [ "$status" -eq 0 ]
  # one read for the halt, one for the final step table
  [ "$(grep -c 'steps/' "$HTTP_LOG")" -eq 2 ]
  [ "$(wc -l < "$POLLS")" -eq 5 ]

  : > "$HTTP_LOG"
  STUB_HALT=1 STUB_STATES="IN_PROGRESS" run --separate-stderr bb-pipelines -r ws/r 42 --wait --timeout 1
  run -1 grep -q 'steps/' "$HTTP_LOG"
}
