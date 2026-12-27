# shellcheck shell=bash
# ------------------------------------------
# Version Control: Bitbucket Pipelines, Environments and Variables
# ------------------------------------------
# ~/.bash.d/25-atlassian/11-bitbucket-ci.sh

BITBUCKET_PIPELINES_DEFAULT_COUNT=10
BITBUCKET_LOG_DEFAULT_TAIL=100
BITBUCKET_PIPELINE_POLL_SECONDS=10
BITBUCKET_PIPELINE_WAIT_TIMEOUT=1800
BITBUCKET_EXIT_WAIT_TIMEOUT=124
BITBUCKET_EXIT_WAIT_PAUSED=10
BITBUCKET_EXIT_WAIT_HALTED=11
BITBUCKET_HALTED_STAGE="HALTED"
BITBUCKET_HALT_REASON_CONCURRENT="pipeline_step_halted_reason_concurrent_deployment"
BITBUCKET_HOLDER_DONE_STATE="COMPLETED"
BITBUCKET_HALTED_STEP_JQ="$HOME/.bash.d/lib/jq/bb_halted_step.jq"
BITBUCKET_POLL_MAX_FAILURES=5
BITBUCKET_POLL_BACKOFF_MAX_SECONDS=60
BITBUCKET_BRANCH_REGEX='^[A-Za-z0-9._/@+-]+$'
BITBUCKET_COMMIT_REGEX='^[0-9a-f]{7,40}$'
BITBUCKET_PATTERN_REGEX='^[A-Za-z0-9 ._:/@+-]+$'
BITBUCKET_PR_ID_REGEX='^[1-9][0-9]*$'
BITBUCKET_PR_GLOB_REGEX='^[[:print:]]+$'
BITBUCKET_PR_SELECTOR_DEFAULT='**'
BITBUCKET_FULL_COMMIT_REGEX='^[0-9a-f]{40}$'
BITBUCKET_VAR_KEY_REGEX='^[A-Za-z_][A-Za-z0-9_]*$'
BITBUCKET_ENV_TYPES=("Test" "Staging" "Production")
BITBUCKET_REDACT_SED="$HOME/.bash.d/lib/sed/redact_log.sed"
BITBUCKET_PR_CLOSE_SOURCE_DEFAULT=true
BITBUCKET_SELECTOR_SCAN_DEFAULT=300
BITBUCKET_SELECTOR_SCAN_MAX=2000
BITBUCKET_STOP_SETTLE_SECONDS=60
BITBUCKET_RESUMABLE_STAGES=("PAUSED" "HALTED")
BITBUCKET_STEP_READY_STATE="PENDING"
BITBUCKET_ENV_UNKNOWN_TEXT="not reported by Bitbucket"
BITBUCKET_HTTP_CONFLICT=409
BITBUCKET_NO_LOG_ERROR_KEY="file-service.log.not-found"
BITBUCKET_NO_LOG_TEXT="has no stored log in Bitbucket"
BITBUCKET_LOG_SEARCH_DEFAULT_RUNS=20
BITBUCKET_LOG_SEARCH_MAX_RUNS=200
BITBUCKET_LOG_SEARCH_STEPS_JQ="$HOME/.bash.d/lib/jq/bb_log_search_steps.jq"
BITBUCKET_LOG_SEARCH_USAGE="Usage: bb-log-search <regex> [-r <workspace/repo>]... [-s <step-name-glob>] [--selector <pattern>] [-n <runs-per-repo>] [-C <lines>]"
BITBUCKET_WRITE_USAGE="Usage: bb-pipelines [-r <w/r>] <build#|uuid> (--stop | --run-step [<step#|uuid|name>]) [--yes] [--wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]]"

#######################################
# Bitbucket: Fetch a pipeline object by build number or UUID, in one GET
# Arguments:
#   $1 - workspace/repo, $2 - build number or UUID (braces optional)
# Returns:
#   0 and the pipeline JSON on stdout, 1 if no such pipeline exists,
#   mt-http's code on API failure
#######################################
__mt_bb_get_pipeline() {
  local repo="$1" ref="$2" path found
  path="$ref"
  [[ "$ref" =~ ^[0-9]+$ ]] || path=$(__mt_bb_encode_uuid "$ref")
  found=$(__mt_bb_api "repositories/${repo}/pipelines/${path}" --raw) || return $?
  if [ -z "$(jq -r '.uuid // empty' <<< "$found")" ]; then
    echo -e "${CB_RED}🚨 No pipeline ${ref}.${C_RESET}" >&2
    return 1
  fi
  echo "$found"
}

#######################################
# Bitbucket: Resolve a pipeline build number or UUID to an encoded UUID
# Arguments:
#   $1 - workspace/repo, $2 - build number or UUID
# Returns:
#   0 and the encoded UUID on stdout, 1 if no such pipeline exists
#######################################
__mt_bb_resolve_pipeline() {
  local repo="$1" ref="$2" found
  if [[ ! "$ref" =~ ^[0-9]+$ ]]; then
    __mt_bb_encode_uuid "$ref"
    return 0
  fi
  found=$(__mt_bb_get_pipeline "$repo" "$ref") || return $?
  __mt_bb_encode_uuid "$(jq -r '.uuid' <<< "$found")"
}

#######################################
# Bitbucket: Fetch one step's log. A completed step's log is a redirect to a
# pre-signed storage URL: it is requested without following the redirect, and
# the URL is then fetched with no credentials, so they never reach the
# storage host. A running step's log comes back directly. A step with no log
# in storage (Bitbucket's 404 with error key file-service.log.not-found) gets
# one plain line and exit 4. A failed storage download prints only its HTTP
# status, never the response, which can echo the signature.
# Arguments:
#   $1 - workspace/repo, $2 - Percent-encoded pipeline UUID,
#   $3 - Percent-encoded step UUID, $4 - Label for messages (default: the UUID)
# Returns:
#   0 and the raw log on stdout, 1 if the redirect is not an https URL,
#   otherwise the code of the failing request
# Outputs:
#   "Step <label> has no stored log in Bitbucket (it may not have run or was stopped; Bitbucket also reports this for a while about logs that exist, so if it ran, try again later)." on stderr
#######################################
__mt_bb_step_log() {
  local repo="$1" pipeline_uuid="$2" step_uuid="$3" label="${4:-$3}" log_url rc=0 work_dir
  work_dir=$(mktemp -d) || return 1
  log_url=$(__mt_bb_api "repositories/${repo}/pipelines/${pipeline_uuid}/steps/${step_uuid}/log" --raw --no-follow 2> "$work_dir/err") || rc=$?
  if [ "$rc" -ne "$MT_HTTP_EXIT_REDIRECT" ]; then
    if [ "$rc" -ne 0 ] && grep -qF "$BITBUCKET_NO_LOG_ERROR_KEY" "$work_dir/err"; then
      printf '%b🚫 Step %s %s (it may not have run or was stopped; Bitbucket also reports this for a while about logs that exist, so if it ran, try again later).%b\n' "$CB_YELLOW" "$label" "$BITBUCKET_NO_LOG_TEXT" "$C_RESET" |
        __mt_strip_control_chars >&2
    else
      cat "$work_dir/err" >&2
    fi
    rm -rf "$work_dir"
    [ "$rc" -eq 0 ] && printf '%s\n' "$log_url"
    return "$rc"
  fi
  if [[ "$log_url" != https://* ]]; then
    rm -rf "$work_dir"
    echo -e "${CB_RED}🚨 Bitbucket redirected the log somewhere other than an https URL.${C_RESET}" >&2
    return 1
  fi
  rc=0
  mt-http --raw "$log_url" 2> "$work_dir/err" || rc=$?
  if [ "$rc" -ne 0 ]; then
    local http_status reason="no HTTP response"
    http_status=$(sed -n 's/.*HTTP \([0-9][0-9]*\).*/\1/p' "$work_dir/err" | head -n 1)
    [ -n "$http_status" ] && reason="HTTP ${http_status}"
    echo -e "${CB_RED}🚨 Could not download the log from storage (${reason}).${C_RESET}" >&2
  fi
  rm -rf "$work_dir"
  return "$rc"
}

#######################################
# Bitbucket: Fetch the newest pipeline runs, newest first, page by page.
# Arguments:
#   $1 - workspace/repo
#   $2 - Number of runs to scan
#   $3 - Optional selector pattern to filter on (server-side)
#   $4 - "quiet" to skip the warning about older runs (optional)
# Returns:
#   0 on success, mt-http's code on API failure, jq's code on a bad page
# Outputs:
#   JSON array of at most $2 runs on stdout; a warning on stderr when older
#   runs exist beyond the scan
#######################################
__mt_bb_scan_pipelines() {
  local repo="$1" count="$2" selector="$3"
  local page_length="$BITBUCKET_PAGE_LENGTH"
  [ "$count" -lt "$page_length" ] && page_length="$count"
  local -a filter=()
  [ -n "$selector" ] && filter=(-q "target.selector.pattern=${selector}")

  local page_number=1 page runs="[]" fetched=0 next=""
  while [ "$fetched" -lt "$count" ]; do
    page=$(__mt_bb_api "repositories/${repo}/pipelines/" --raw -q "pagelen=${page_length}" -q "sort=-created_on" \
      -q "page=${page_number}" "${filter[@]}") || return $?
    runs=$(printf '%s\n%s\n' "$runs" "$page" | jq -cs '.[0] + (.[1].values // [])') || return $?
    fetched=$(jq 'length' <<< "$runs")
    next=$(jq -r '.next // empty' <<< "$page")
    [ -z "$next" ] && break
    page_number=$((page_number + 1))
  done
  if [ "${4:-}" != "quiet" ] && { [ -n "$next" ] || [ "$fetched" -gt "$count" ]; }; then
    echo -e "${CB_YELLOW}⚠️  Scanned the newest ${count} runs; older runs may exist (raise -n, up to ${BITBUCKET_SELECTOR_SCAN_MAX}).${C_RESET}" >&2
  fi
  jq -c --argjson n "$count" '.[0:$n]' <<< "$runs"
}

#######################################
# Bitbucket: Find the step a paused run is waiting on
# Arguments:
#   $1 - workspace/repo, $2 - Percent-encoded pipeline UUID
# Returns:
#   0 once the steps are read, 1 if they can't be
# Outputs:
#   "uuid<TAB>name" of the paused step, "-" for whatever is missing
#######################################
__mt_bb_paused_step() {
  local steps
  steps=$(__mt_bb_collect "repositories/${1}/pipelines/${2}/steps/" 2> /dev/null) || return 1
  jq -r '[.[] | select(.state.stage.name == "PAUSED")][0] | "\(.uuid // "-")\t\(.name // "-")"' <<< "$steps" |
    __mt_strip_control_chars
}

#######################################
# Bitbucket: Find the step a run is halted on because another run holds its deployment environment
# Arguments:
#   $1 - workspace/repo, $2 - Percent-encoded pipeline UUID
# Returns:
#   0 once the steps are read, 1 if they can't be
# Outputs:
#   "uuid<TAB>name<TAB>environment<TAB>holder build<TAB>holder state" ("-" for whatever is missing);
#   nothing when no step is halted that way
#######################################
__mt_bb_halted_step() {
  local steps
  steps=$(__mt_bb_collect "repositories/${1}/pipelines/${2}/steps/" 2> /dev/null) || return 1
  jq -r --arg stage "$BITBUCKET_HALTED_STAGE" --arg reason_type "$BITBUCKET_HALT_REASON_CONCURRENT" \
    -f "$BITBUCKET_HALTED_STEP_JQ" <<< "$steps" | __mt_strip_control_chars
}

#######################################
# Bitbucket: Say that a run is halted by a concurrent deployment, and when it can be resumed
# Arguments:
#   $1 - Build label, $2 - Step name, $3 - Environment, $4 - Holder build, $5 - Holder state, $6 - 1 if the wait returns here
# Outputs:
#   Notice on stderr; every value is API text, so it goes through printf
#######################################
__mt_bb_report_halt() {
  local label="$1" step_name="$2" env_name="$3" holder="$4" holder_state="$5" stops="$6" holder_text="another run"
  [ "$holder" != "-" ] && holder_text="#${holder}"
  printf "🔒 #%s is halted on step '%s': %s is held by %s. Bitbucket does not resume it when the holder finishes.\n" \
    "$label" "$step_name" "$([ "$env_name" = "-" ] && echo "its deployment environment" || echo "$env_name")" "$holder_text" >&2
  if [ "$holder_state" = "$BITBUCKET_HOLDER_DONE_STATE" ]; then
    printf '   The holder has finished: bb-pipelines %s --run-step %q --yes\n' "$label" "$step_name" >&2
  else
    printf '   It can be resumed with bb-pipelines %s --run-step once %s finishes.\n' "$label" "$holder_text" >&2
  fi
  [ -n "$stops" ] || printf '   (--stop-at-halt returns here)\n' >&2
}

#######################################
# Bitbucket: Poll a pipeline until it completes or the timeout passes. Prints
# state changes on stderr, a notice there each time the run pauses at a manual step, and
# "#<label> <RESULT>" on stdout once completed. A failed status check is
# retried with backoff.
# Arguments:
#   $1 - workspace/repo
#   $2 - Percent-encoded pipeline UUID
#   $3 - Label used in messages (the build number)
#   $4 - Timeout in seconds
#   $5 - "1" to stop at a manual step, printing "#<label> PAUSED <step>" (optional)
#   $6 - UUID of a step just resumed: a pause or halt on it is stale and ignored (optional)
#   $7 - "1" to stop at a step halted by a concurrent deployment, printing
#   "#<label> HALTED <step> <holder build>" (optional)
# Globals:
#   BITBUCKET_PIPELINE_POLL_SECONDS, BITBUCKET_POLL_MAX_FAILURES,
#   BITBUCKET_POLL_BACKOFF_MAX_SECONDS, BITBUCKET_EXIT_WAIT_TIMEOUT,
#   BITBUCKET_EXIT_WAIT_PAUSED, BITBUCKET_EXIT_WAIT_HALTED
# Returns:
#   0 if the pipeline completed SUCCESSFUL, 1 for any other result,
#   BITBUCKET_EXIT_WAIT_PAUSED if asked to stop at a manual step and it did,
#   BITBUCKET_EXIT_WAIT_HALTED if asked to stop at a concurrent-deployment halt and it did,
#   BITBUCKET_EXIT_WAIT_TIMEOUT on timeout, mt-http's code after
#   BITBUCKET_POLL_MAX_FAILURES failed status checks in a row
#######################################
__mt_bb_wait_pipeline() {
  local repo="$1" encoded_uuid="$2" label="$3" timeout="$4" stop_at_pause="${5:-}" noticed_step="${6:-}" stop_at_halt="${7:-}"
  local started="$SECONDS" state last_state="" result poll_rc failures=0 delay response
  local found step_id step_name noticed_halt="${6:-}" halted halt_step halt_name halt_env halt_holder halt_holder_state stage_name
  while true; do
    poll_rc=0
    response=$(__mt_bb_api "repositories/${repo}/pipelines/${encoded_uuid}" --raw) || poll_rc=$?
    if [ "$poll_rc" -ne 0 ]; then
      failures=$((failures + 1))
      if [ "$failures" -ge "$BITBUCKET_POLL_MAX_FAILURES" ]; then
        echo -e "${CB_RED}🚨 ${failures} status checks in a row failed; the state of pipeline #${label} is unknown.${C_RESET}" >&2
        return "$poll_rc"
      fi
      echo -e "${CB_YELLOW}⚠️  Status check failed (${failures}/${BITBUCKET_POLL_MAX_FAILURES}); retrying.${C_RESET}" >&2
      delay=$((BITBUCKET_PIPELINE_POLL_SECONDS << failures))
      [ "$delay" -gt "$BITBUCKET_POLL_BACKOFF_MAX_SECONDS" ] && delay="$BITBUCKET_POLL_BACKOFF_MAX_SECONDS"
    else
      failures=0
      delay="$BITBUCKET_PIPELINE_POLL_SECONDS"
      state=$(jq -r '.state.name // "UNKNOWN"' <<< "$response")
      if [ "$state" != "$last_state" ]; then
        echo -e "⏳ #${label}: ${state}" >&2
        last_state="$state"
      fi
      if [ "$state" = "COMPLETED" ]; then
        result=$(jq -r '.state.result.name // "UNKNOWN"' <<< "$response")
        echo "#${label} ${result}"
        [ "$result" = "SUCCESSFUL" ]
        return $?
      fi
      stage_name=$(jq -r '.state.stage.name // empty' <<< "$response")
      if [ "$stage_name" != "$BITBUCKET_HALTED_STAGE" ]; then
        noticed_halt=""
      elif [ -z "$noticed_halt" ]; then
        # Looked up once per halt: a run held for a long time adds no API calls
        halted=$(__mt_bb_halted_step "$repo" "$encoded_uuid") || halted=""
        halt_step="" halt_name="" halt_env="" halt_holder="" halt_holder_state=""
        [ -z "$halted" ] || IFS=$'\t' read -r halt_step halt_name halt_env halt_holder halt_holder_state <<< "$halted"
        noticed_halt="${halt_step:--}"
        if [ -n "$halt_step" ]; then
          if [ -n "$stop_at_halt" ]; then
            echo "#${label} HALTED ${halt_name} ${halt_holder}"
            __mt_bb_report_halt "$label" "$halt_name" "$halt_env" "$halt_holder" "$halt_holder_state" 1
            return "$BITBUCKET_EXIT_WAIT_HALTED"
          fi
          __mt_bb_report_halt "$label" "$halt_name" "$halt_env" "$halt_holder" "$halt_holder_state" ""
        fi
      fi
      if [ "$stage_name" != "PAUSED" ]; then
        noticed_step=""
      elif [ -z "$noticed_step" ]; then
        # Looked up once per pause, so a long wait for approval adds no API calls
        found=$(__mt_bb_paused_step "$repo" "$encoded_uuid") || found=""
        step_id="${found%%$'\t'*}"
        step_name="${found#*$'\t'}"
        step_id="${step_id:--}"
        step_name="${step_name:--}"
        # The step name is remote text, so it is never passed through echo -e
        if [ -n "$stop_at_pause" ]; then
          echo "#${label} PAUSED ${step_name}"
          printf "⏸️  #%s is waiting for a manual trigger on step '%s'\n" "$label" "$step_name" >&2
          return "$BITBUCKET_EXIT_WAIT_PAUSED"
        fi
        printf "⏸️  #%s is waiting for a manual trigger on step '%s' (--stop-at-pause returns here)\n" "$label" "$step_name" >&2
        noticed_step="$step_id"
      fi
    fi
    if [ $((SECONDS - started)) -ge "$timeout" ]; then
      echo -e "${CB_YELLOW}⌛ Gave up waiting after ${timeout}s; pipeline #${label} is ${last_state:-unknown}.${C_RESET}" >&2
      return "$BITBUCKET_EXIT_WAIT_TIMEOUT"
    fi
    sleep "$delay"
  done
}

#######################################
# Bitbucket: Wait for a pipeline to appear for a commit, then print it.
# Arguments:
#   $1 - workspace/repo
#   $2 - Commit SHA or prefix (7-40 hex characters)
#   $3 - Timeout in seconds
# Globals:
#   BITBUCKET_PIPELINES_DEFAULT_COUNT, BITBUCKET_PIPELINE_POLL_SECONDS,
#   BITBUCKET_POLL_MAX_FAILURES, BITBUCKET_EXIT_WAIT_TIMEOUT
# Returns:
#   0 when a run is found, BITBUCKET_EXIT_WAIT_TIMEOUT if none appears in time,
#   mt-http's code after BITBUCKET_POLL_MAX_FAILURES failed list requests in a row
# Outputs:
#   "uuid<TAB>build number" of the newest matching run on stdout
#######################################
__mt_bb_find_pipeline_by_commit() {
  local repo="$1" sha="$2" timeout="$3" started="$SECONDS"
  local response match poll_rc failures=0 announced=false
  while true; do
    poll_rc=0
    response=$(__mt_bb_api "repositories/${repo}/pipelines/" --raw -q "pagelen=${BITBUCKET_PIPELINES_DEFAULT_COUNT}" -q "sort=-created_on") || poll_rc=$?
    if [ "$poll_rc" -ne 0 ]; then
      failures=$((failures + 1))
      if [ "$failures" -ge "$BITBUCKET_POLL_MAX_FAILURES" ]; then
        echo -e "${CB_RED}🚨 ${failures} pipeline list requests in a row failed.${C_RESET}" >&2
        return "$poll_rc"
      fi
    else
      failures=0
      match=$(jq -r --arg sha "$sha" '[.values[]? | select((.target.commit.hash // "") | startswith($sha))][0] // empty | "\(.uuid)\t\(.build_number)"' <<< "$response")
      if [ -n "$match" ]; then
        echo "$match"
        return 0
      fi
    fi
    if [ "$announced" = false ]; then
      echo -e "⏳ Waiting for a pipeline on ${sha}" >&2
      announced=true
    fi
    if [ $((SECONDS - started)) -ge "$timeout" ]; then
      echo -e "${CB_YELLOW}⌛ No pipeline for ${sha} appeared within ${timeout}s.${C_RESET}" >&2
      return "$BITBUCKET_EXIT_WAIT_TIMEOUT"
    fi
    sleep "$BITBUCKET_PIPELINE_POLL_SECONDS"
  done
}

#######################################
# Bitbucket: Wait for an existing pipeline (by build number, UUID or commit)
# to finish, then print its step table.
# Arguments:
#   $1 - workspace/repo
#   $2 - Build number or UUID (empty when waiting by commit)
#   $3 - Commit SHA (empty when waiting by ref)
#   $4 - Timeout in seconds
#   $5 - "1" to stop at a manual step (optional)
#   $6 - UUID of a step just resumed, whose pause or halt is stale (optional)
#   $7 - "1" to stop at a concurrent-deployment halt (optional)
# Returns:
#   0 if the pipeline succeeded, 1 if it did not, BITBUCKET_EXIT_WAIT_PAUSED if
#   stopped at a manual step, BITBUCKET_EXIT_WAIT_HALTED if stopped at a concurrent-deployment halt, BITBUCKET_EXIT_WAIT_TIMEOUT on timeout,
#   mt-http's code on API failure (no step table in those last two cases)
# Outputs:
#   "#<build> <RESULT>", "#<build> PAUSED <step>" or "#<build> HALTED <step> <holder build>", then the step table on stdout
#######################################
__mt_bb_wait_existing_pipeline() {
  local repo="$1" ref="$2" commit="$3" timeout="$4" stop_at_pause="${5:-}" resumed_step="${6:-}" stop_at_halt="${7:-}" started="$SECONDS"
  local pipeline_uuid found steps wait_rc=0 steps_rc=0
  if [ -n "$commit" ]; then
    found=$(__mt_bb_find_pipeline_by_commit "$repo" "$commit" "$timeout") || return $?
    pipeline_uuid=$(__mt_bb_encode_uuid "${found%%$'\t'*}")
    ref="${found#*$'\t'}"
    timeout=$((timeout - (SECONDS - started)))
    [ "$timeout" -lt 0 ] && timeout=0
  else
    pipeline_uuid=$(__mt_bb_resolve_pipeline "$repo" "$ref") || return $?
  fi

  __mt_bb_wait_pipeline "$repo" "$pipeline_uuid" "$ref" "$timeout" "$stop_at_pause" "$resumed_step" "$stop_at_halt" || wait_rc=$?
  [ "$wait_rc" -gt 1 ] && [ "$wait_rc" -ne "$BITBUCKET_EXIT_WAIT_PAUSED" ] && [ "$wait_rc" -ne "$BITBUCKET_EXIT_WAIT_HALTED" ] && return "$wait_rc"
  steps=$(__mt_bb_collect "repositories/${repo}/pipelines/${pipeline_uuid}/steps/") || steps_rc=$?
  if [ "$steps_rc" -ne 0 ]; then
    # A pause or halt is the more useful thing to tell the caller than a failed table
    [ "$wait_rc" -eq "$BITBUCKET_EXIT_WAIT_PAUSED" ] || [ "$wait_rc" -eq "$BITBUCKET_EXIT_WAIT_HALTED" ] && return "$wait_rc"
    return "$steps_rc"
  fi
  jq -r -f "$BITBUCKET_JQ_DIR/bb_pipeline_steps.jq" <<< "$steps" | __mt_strip_control_chars
  return "$wait_rc"
}

#######################################
# Bitbucket: Show what a write action will do and get the go-ahead for it
# Arguments:
#   $1 - Plan text (printed on stderr), $2 - Question for the prompt,
#   $3 - "1" if --yes was given
# Returns:
#   0 to go ahead, 1 if declined or there is no terminal to ask on
#######################################
__mt_bb_confirm_write() {
  local plan="$1" question="$2" assume_yes="$3" reply
  printf '%s\n' "$plan" | __mt_strip_control_chars >&2
  [ -n "$assume_yes" ] && return 0
  if ! __mt_has_tty; then
    echo -e "${CB_RED}🚫 Not proceeding: pass --yes when there is no terminal to confirm on.${C_RESET}" >&2
    return 1
  fi
  read -r -p "$(printf '%s' "$question" | __mt_strip_control_chars) [y/N] " reply < /dev/tty
  [[ "$reply" =~ ^[Yy]$ ]] && return 0
  echo "Cancelled." >&2
  return 1
}

#######################################
# Bitbucket: Poll a pipeline until it is COMPLETED, for after a stop request
# Arguments:
#   $1 - workspace/repo, $2 - Percent-encoded pipeline UUID, $3 - Build number,
#   $4 - Seconds to wait
# Returns:
#   0 once completed, 1 if it did not settle in time, mt-http's code if the
#   state cannot be read
# Outputs:
#   "#<build> <RESULT>" on stdout once completed
#######################################
__mt_bb_wait_settled() {
  local repo="$1" encoded_uuid="$2" label="$3" limit="$4" started="$SECONDS" response state stage
  while true; do
    response=$(__mt_bb_api "repositories/${repo}/pipelines/${encoded_uuid}" --raw) || return $?
    state=$(jq -r '.state.name // "UNKNOWN"' <<< "$response")
    if [ "$state" = "COMPLETED" ]; then
      echo "#${label} $(jq -r '.state.result.name // "UNKNOWN"' <<< "$response")" | __mt_strip_control_chars
      return 0
    fi
    if [ $((SECONDS - started)) -ge "$limit" ]; then
      stage=$(jq -r '.state.stage.name // "-"' <<< "$response")
      printf '%b⚠️  Bitbucket accepted the stop, but #%s is still %s/%s after %ss; the Stop button in the web UI is the route.%b\n' \
        "$CB_YELLOW" "$label" "$state" "$stage" "$limit" "$C_RESET" | __mt_strip_control_chars >&2
      return 1
    fi
    sleep "$BITBUCKET_PIPELINE_POLL_SECONDS"
  done
}

#######################################
# Bitbucket: Stop a pipeline run, after confirmation, and wait for it to settle
# Arguments:
#   $1 - workspace/repo, $2 - Pipeline JSON, $3 - "1" for --yes, $4 - Seconds to
#   wait for it to settle
# Returns:
#   0 once stopped (or already completed), 1 if declined, refused or not
#   settled, mt-http's code on API failure
#######################################
__mt_bb_stop_pipeline() {
  local repo="$1" pipeline="$2" assume_yes="$3" settle="$4" uuid label state plan
  uuid=$(__mt_bb_encode_uuid "$(jq -r '.uuid' <<< "$pipeline")")
  label=$(jq -r '.build_number' <<< "$pipeline")
  state=$(jq -r '.state.name // "UNKNOWN"' <<< "$pipeline")
  if [ "$state" = "COMPLETED" ]; then
    printf '#%s is already COMPLETED (%s); nothing to stop.\n' "$label" "$(jq -r '.state.result.name // "UNKNOWN"' <<< "$pipeline")" |
      __mt_strip_control_chars
    return 0
  fi
  plan=$(printf 'Stop pipeline #%s of %s: branch %s, commit %s, state %s' "$label" "$repo" \
    "$(jq -r '.target.ref_name // .target.source // "-"' <<< "$pipeline")" \
    "$(jq -r '(.target.commit.hash // "-") | .[0:12]' <<< "$pipeline")" "$state")
  __mt_bb_confirm_write "$plan" "Stop pipeline #${label}?" "$assume_yes" || return 1
  __mt_bb_api "repositories/${repo}/pipelines/${uuid}/stopPipeline" -X POST --raw > /dev/null || return $?
  __mt_bb_wait_settled "$repo" "$uuid" "$label" "$settle"
}

#######################################
# Bitbucket: Resume a paused manual or approval step, after confirmation
# Arguments:
#   $1 - workspace/repo, $2 - Pipeline JSON, $3 - Step number, UUID or name
#   (empty for the first PENDING step in a resumable stage), $4 - "1" for --yes
# Returns:
#   0 once the step was started, 1 if refused, ambiguous, declined or not
#   resumable, mt-http's code on API failure (4 on HTTP 409, which is explained)
# Outputs:
#   "step <n> '<name>': <state>" after the start request
# Globals:
#   RESUMED_STEP_UUID (output: the UUID of the step started)
#######################################
__mt_bb_run_step() {
  local repo="$1" pipeline="$2" pick="$3" assume_yes="$4"
  local uuid label state steps rows match_count stages_json
  uuid=$(__mt_bb_encode_uuid "$(jq -r '.uuid' <<< "$pipeline")")
  label=$(jq -r '.build_number' <<< "$pipeline")
  state=$(jq -r '.state.name // "UNKNOWN"' <<< "$pipeline")
  if [ "$state" = "COMPLETED" ]; then
    printf '%b🚫 #%s is already COMPLETED; there is nothing to resume.%b\n' "$CB_RED" "$label" "$C_RESET" >&2
    return 1
  fi
  stages_json=$(jq -cn '$ARGS.positional' --args "${BITBUCKET_RESUMABLE_STAGES[@]}")
  steps=$(__mt_bb_collect "repositories/${repo}/pipelines/${uuid}/steps/") || return $?
  rows=$(jq -r --arg pick "$pick" --argjson stages "$stages_json" -f "$BITBUCKET_JQ_DIR/bb_pipeline_step_pick.jq" <<< "$steps") || return 1
  match_count=$(grep -c . <<< "$rows")
  if [ "$match_count" -eq 0 ]; then
    if [ -z "$pick" ]; then
      printf '%b🚫 #%s has no step that is %s and %s.%b\n' "$CB_RED" "$label" "$BITBUCKET_STEP_READY_STATE" \
        "${BITBUCKET_RESUMABLE_STAGES[*]// / or }" "$C_RESET" >&2
    else
      printf '%b🚫 #%s has no step matching %s.%b\n' "$CB_RED" "$label" "$pick" "$C_RESET" | __mt_strip_control_chars >&2
    fi
    return 1
  fi
  if [ "$match_count" -gt 1 ]; then
    printf '%b🚫 %s steps are called %s; pick one by number or UUID:%b\n' "$CB_RED" "$match_count" "$pick" "$C_RESET" |
      __mt_strip_control_chars >&2
    cut -f1,2,3 <<< "$rows" | __mt_strip_control_chars >&2
    return 1
  fi

  local step_n step_uuid step_name step_state step_stage env_uuid env_name
  IFS=$'\t' read -r step_n step_uuid step_name step_state step_stage env_uuid env_name <<< "$rows"
  if [ "$step_state" != "$BITBUCKET_STEP_READY_STATE" ] || [[ " ${BITBUCKET_RESUMABLE_STAGES[*]} " != *" ${step_stage} "* ]]; then
    printf '%b🚫 Step %s (%s) is %s/%s; only a %s step in stage %s can be resumed.%b\n' "$CB_RED" "$step_n" "$step_name" \
      "$step_state" "$step_stage" "$BITBUCKET_STEP_READY_STATE" "${BITBUCKET_RESUMABLE_STAGES[*]// / or }" "$C_RESET" |
      __mt_strip_control_chars >&2
    return 1
  fi
  if [ "$env_name" = "-" ] && [ "$env_uuid" != "-" ]; then
    env_name=$(__mt_bb_collect "repositories/${repo}/environments/" 2> /dev/null |
      jq -r --arg u "$env_uuid" '[.[] | select(.uuid == $u)][0].name // empty') || env_name=""
    env_name="${env_name:-$env_uuid}"
  fi
  local deploy_note=" -- deployment environment: ${BITBUCKET_ENV_UNKNOWN_TEXT}" plan
  [ "$env_name" != "-" ] && deploy_note=" -- DEPLOYS to ${env_name}"
  plan=$(printf 'Resume step %s (%s) of pipeline #%s of %s: branch %s, commit %s%s' "$step_n" "$step_name" "$label" "$repo" \
    "$(jq -r '.target.ref_name // .target.source // "-"' <<< "$pipeline")" \
    "$(jq -r '(.target.commit.hash // "-") | .[0:12]' <<< "$pipeline")" "$deploy_note")
  __mt_bb_confirm_write "$plan" "Resume step '${step_name}'${deploy_note}?" "$assume_yes" || return 1
  local encoded_step start_err start_rc=0
  encoded_step=$(__mt_bb_encode_uuid "$step_uuid")
  start_err=$(__mt_bb_api "repositories/${repo}/pipelines/${uuid}/steps/${encoded_step}/start" -X POST --raw 2>&1 > /dev/null) || start_rc=$?
  if [ "$start_rc" -ne 0 ]; then
    if grep -q "HTTP ${BITBUCKET_HTTP_CONFLICT}" <<< "$start_err"; then
      printf '%b🚫 Step %s (%s) can no longer be resumed: it was already resumed or has expired (HTTP %s).%b\n' "$CB_RED" \
        "$step_n" "$step_name" "$BITBUCKET_HTTP_CONFLICT" "$C_RESET" | __mt_strip_control_chars >&2
    else
      printf '%s\n' "$start_err" | __mt_strip_control_chars >&2
    fi
    return "$start_rc"
  fi
  local after
  after=$(__mt_bb_api "repositories/${repo}/pipelines/${uuid}/steps/${encoded_step}" --raw) || return $?
  printf "step %s '%s': %s\n" "$step_n" "$step_name" \
    "$(jq -r '.state.result.name // .state.name // "UNKNOWN"' <<< "$after")" | __mt_strip_control_chars
  RESUMED_STEP_UUID="$step_uuid"
}

#######################################
# Bitbucket: List recent pipeline runs, show a run's steps, or print a
# step's log tail with credentials redacted
# Usage: bb-pipelines [-r <workspace/repo>] [-n <count>] [--selector <pattern>] [<build#|uuid> [--log <step#|uuid>] [--tail <lines>]]
# Usage: bb-pipelines [-r <w/r>] [-n <count>] [--selector <pattern>] --by-selector
# Usage: bb-pipelines [-r <w/r>] (<build#|uuid> | --commit <sha>) --wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]
# Usage: bb-pipelines [-r <w/r>] <build#|uuid> --stop [--yes] [--wait [--timeout <s>]]
# Usage: bb-pipelines [-r <w/r>] <build#|uuid> --run-step [<step#|uuid|name>] [--yes] [--wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]]
# Arguments:
#   <build#|uuid>        Pipeline build number or UUID (omit to list recent runs)
# Options:
#   -r, --repo <w/r>     Repository (default: the current directory's Bitbucket remote)
#   -n, --count <n>      Number of runs to list (default: 10), or with --by-selector,
#                        the newest runs to scan (default: 300, at most 2000)
#   --selector <pattern> List only runs whose selector pattern matches exactly (filtered
#                        by Bitbucket); not with <build#|uuid>
#   --by-selector        Print the latest run of each selector, stalest first; not with
#                        <build#|uuid>, --log or --wait
#   --log <step>         Print the log of a step, by 1-based number or UUID
#   --tail <lines>       Lines of log to keep (default: 100)
#   --stop               Stop the run (not with --log, --by-selector, --selector, --commit or --run-step).
#                        Waits up to 60s (or --timeout with --wait) for it to show COMPLETED
#   --run-step [<step>]  Resume a paused manual or approval step, by 1-based number, UUID or exact
#                        name (default: the first step that is PENDING and PAUSED or HALTED); the
#                        step must be PENDING with stage PAUSED or HALTED, as Bitbucket requires.
#                        Same exclusions as --stop
#   --yes                With --stop or --run-step: do not ask first. Needed without a terminal;
#                        otherwise the plan, with the deployment environment of a step, is shown and
#                        confirmed with y
#   --wait               Wait for the run to finish, then print its step table
#   --stop-at-pause      With --wait: also return when the run pauses at a manual step
#   --stop-at-halt       With --wait: also return when a step is halted because another run holds its
#                        deployment environment (Bitbucket never resumes such a step by itself)
#   --commit <sha>       With --wait: wait for the run triggered by this commit (7-40 hex
#                        characters), which may not exist yet; replaces <build#|uuid>
#   --timeout <seconds>  With --wait, give up after this long (default: 1800)
#   -h, --help           Show this help menu
# Returns:
#   0 on success (with --wait: the pipeline succeeded), 1 on bad usage, a failed/stopped/errored
#   pipeline, missing credentials, or for --stop/--run-step a declined or refused action, no terminal
#   without --yes, or a stop that did not settle, 10 if --stop-at-pause stopped at a manual step, 11 if
#   --stop-at-halt stopped at a concurrent-deployment halt, 124 if
#   --wait timed out, mt-http's code on API failure (with --wait, after 5 failed polls in a row)
# Outputs:
#   Runs as "#build<TAB>state<TAB>duration<TAB>branch<TAB>creator<TAB>created<TAB>selector"
#   lines; a selector is "<type>:<pattern>", "default" or "-", plus " (imported: <name>)"
#   for a pipeline imported from another repository. A run's steps follow a
#   "#build trigger ref commit selector" header line, as
#   "n<TAB>result<TAB>name<TAB>duration<TAB>started_on<TAB>completed_on<TAB>uuid<TAB>error"
#   lines (- when not yet set); logs as redacted text; --by-selector as
#   "selector<TAB>#build<TAB>state<TAB>created" lines, with a warning on stderr when
#   older runs exist beyond the scan; with --wait, state changes on stderr, then
#   "#build RESULT" (with --stop-at-pause, possibly "#build PAUSED <step>"; with --stop-at-halt, possibly
#   "#build HALTED <step> <holder build>") and the step
#   table on stdout; --stop prints "#build RESULT" once the run shows COMPLETED, --run-step
#   "step <n> '<name>': <state>"
# Example: bb-pipelines --commit "$(git rev-parse HEAD)" --wait --timeout 900
# Example: bb-pipelines --by-selector -n 1000
#######################################
bb-pipelines() {
  local repo="" count="$BITBUCKET_PIPELINES_DEFAULT_COUNT" count_set="" ref="" log_step="" tail_lines="$BITBUCKET_LOG_DEFAULT_TAIL"
  local wait_for="" commit="" timeout="$BITBUCKET_PIPELINE_WAIT_TIMEOUT" timeout_set="" selector="" by_selector=""
  local stop_at_pause="" stop_at_halt="" stop_run="" run_step="" step_pick="" assume_yes=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo)
        repo="${2:-}"
        shift
        ;;
      -n | --count)
        count="${2:-}"
        count_set="1"
        shift
        ;;
      --selector)
        selector="${2:-}"
        shift
        ;;
      --by-selector) by_selector="1" ;;
      --log)
        log_step="${2:-}"
        shift
        ;;
      --tail)
        tail_lines="${2:-}"
        shift
        ;;
      --wait) wait_for="1" ;;
      --stop-at-pause) stop_at_pause="1" ;;
      --stop-at-halt) stop_at_halt="1" ;;
      --stop) stop_run="1" ;;
      --yes) assume_yes="1" ;;
      --run-step)
        run_step="1"
        if [ -n "$ref" ] && [ -n "${2:-}" ] && [[ "$2" != -* ]]; then
          step_pick="$2"
          shift
        fi
        ;;
      --commit)
        commit="${2:-}"
        shift
        ;;
      --timeout)
        timeout="${2:-}"
        timeout_set="1"
        shift
        ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *) ref="$1" ;;
    esac
    shift
  done
  if [[ ! "$count" =~ ^[0-9]+$ ]] || [[ ! "$tail_lines" =~ ^[0-9]+$ ]]; then
    echo -e "${CB_RED}❌ --count and --tail must be whole numbers.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$stop_run" ] || [ -n "$run_step" ] || [ -n "$assume_yes" ]; then
    if { [ -n "$stop_run" ] && [ -n "$run_step" ]; } || { [ -z "$stop_run" ] && [ -z "$run_step" ]; } || [ -z "$ref" ] ||
      [ -n "$log_step" ] || [ -n "$by_selector" ] || [ -n "$selector" ] || [ -n "$commit" ] ||
      { [ -n "$stop_run" ] && { [ -n "$stop_at_pause" ] || [ -n "$stop_at_halt" ]; }; }; then
      echo "$BITBUCKET_WRITE_USAGE" >&2
      return 1
    fi
  fi
  if [ -n "$log_step" ] && [ -z "$ref" ]; then
    echo "Usage: bb-pipelines [-r <w/r>] <build#|uuid> --log <step#|uuid>" >&2
    return 1
  fi
  if [ -z "$wait_for" ] && { [ -n "$commit" ] || [ -n "$timeout_set" ] || [ -n "$stop_at_pause" ] || [ -n "$stop_at_halt" ]; }; then
    echo "Usage: bb-pipelines [-r <w/r>] (<build#|uuid> | --commit <sha>) --wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]" >&2
    return 1
  fi
  if [ -n "$wait_for" ]; then
    if { [ -z "$ref" ] && [ -z "$commit" ]; } || { [ -n "$ref" ] && [ -n "$commit" ]; } || [ -n "$log_step" ]; then
      echo "Usage: bb-pipelines [-r <w/r>] (<build#|uuid> | --commit <sha>) --wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]" >&2
      return 1
    fi
    if [ -n "$commit" ] && [[ ! "$commit" =~ $BITBUCKET_COMMIT_REGEX ]]; then
      echo -e "${CB_RED}❌ --commit must be 7-40 hex characters.${C_RESET}" >&2
      return 1
    fi
    if [[ ! "$timeout" =~ ^[1-9][0-9]*$ ]]; then
      echo -e "${CB_RED}❌ --timeout must be a positive number of seconds.${C_RESET}" >&2
      return 1
    fi
  fi
  if { [ -n "$selector" ] || [ -n "$by_selector" ]; } && { [ -n "$ref" ] || [ -n "$log_step" ] || [ -n "$wait_for" ]; }; then
    echo "Usage: bb-pipelines [-r <w/r>] [-n <count>] [--selector <pattern>] [--by-selector] (not with <build#|uuid>, --log or --wait)" >&2
    return 1
  fi
  if [ -n "$selector" ] && [[ ! "$selector" =~ $BITBUCKET_PATTERN_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid --selector '${selector}'.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$by_selector" ]; then
    [ -z "$count_set" ] && count="$BITBUCKET_SELECTOR_SCAN_DEFAULT"
    if [ "$count" -lt 1 ] || [ "$count" -gt "$BITBUCKET_SELECTOR_SCAN_MAX" ]; then
      echo -e "${CB_RED}❌ With --by-selector, -n must be 1-${BITBUCKET_SELECTOR_SCAN_MAX}.${C_RESET}" >&2
      return 1
    fi
  fi
  repo=$(__mt_bb_resolve_repo "$repo") || return 1
  if [ -n "$stop_run" ] || [ -n "$run_step" ]; then
    local target_pipeline write_rc=0
    target_pipeline=$(__mt_bb_get_pipeline "$repo" "$ref") || return $?
    if [ -n "$stop_run" ]; then
      local settle="$BITBUCKET_STOP_SETTLE_SECONDS"
      [ -n "$wait_for" ] && settle="$timeout"
      __mt_bb_stop_pipeline "$repo" "$target_pipeline" "$assume_yes" "$settle"
      return $?
    fi
    local RESUMED_STEP_UUID=""
    __mt_bb_run_step "$repo" "$target_pipeline" "$step_pick" "$assume_yes" || return $?
    if [ -n "$wait_for" ]; then
      __mt_bb_wait_existing_pipeline "$repo" "$(jq -r '.build_number' <<< "$target_pipeline")" "" "$timeout" "$stop_at_pause" \
        "$RESUMED_STEP_UUID" "$stop_at_halt" || write_rc=$?
    fi
    return "$write_rc"
  fi
  if [ -n "$wait_for" ]; then
    __mt_bb_wait_existing_pipeline "$repo" "$ref" "$commit" "$timeout" "$stop_at_pause" "" "$stop_at_halt"
    return $?
  fi

  local data
  if [ -n "$by_selector" ]; then
    data=$(__mt_bb_scan_pipelines "$repo" "$count" "$selector") || return $?
    jq -r -L "$BITBUCKET_JQ_DIR" -f "$BITBUCKET_JQ_DIR/bb_pipelines_by_selector.jq" <<< "$data" | __mt_strip_control_chars
    return 0
  fi
  if [ -z "$ref" ]; then
    local -a filter=()
    [ -n "$selector" ] && filter=(-q "target.selector.pattern=${selector}")
    data=$(__mt_bb_api "repositories/${repo}/pipelines/" --raw -q "pagelen=${count}" -q "sort=-created_on" "${filter[@]}") || return $?
    jq -r -L "$BITBUCKET_JQ_DIR" -f "$BITBUCKET_JQ_DIR/bb_pipelines_list.jq" <<< "$data" | __mt_strip_control_chars
    return 0
  fi

  local pipeline pipeline_uuid steps
  pipeline=$(__mt_bb_get_pipeline "$repo" "$ref") || return $?
  pipeline_uuid=$(__mt_bb_encode_uuid "$(jq -r '.uuid' <<< "$pipeline")")
  steps=$(__mt_bb_collect "repositories/${repo}/pipelines/${pipeline_uuid}/steps/") || return $?

  [ -z "$log_step" ] && jq -r -L "$BITBUCKET_JQ_DIR" -f "$BITBUCKET_JQ_DIR/bb_pipeline_header.jq" <<< "$pipeline" | __mt_strip_control_chars
  if [ "$steps" = "[]" ]; then
    jq -r -f "$BITBUCKET_JQ_DIR/bb_pipeline_no_steps.jq" <<< "$pipeline" | __mt_strip_control_chars
    return 0
  fi
  if [ -z "$log_step" ]; then
    jq -r -f "$BITBUCKET_JQ_DIR/bb_pipeline_steps.jq" <<< "$steps" | __mt_strip_control_chars
    return 0
  fi

  local step_uuid="$log_step"
  if [[ "$log_step" =~ ^[0-9]+$ ]]; then
    step_uuid=$(jq -r --argjson n "$log_step" '.[$n - 1].uuid // empty' <<< "$steps")
    if [ -z "$step_uuid" ]; then
      echo -e "${CB_RED}🚨 Pipeline has no step number ${log_step}.${C_RESET}" >&2
      return 1
    fi
  fi
  step_uuid=$(__mt_bb_encode_uuid "$step_uuid")
  data=$(__mt_bb_step_log "$repo" "$pipeline_uuid" "$step_uuid" "$log_step") || return $?
  tail -n "$tail_lines" <<< "$data" | sed -E -f "$BITBUCKET_REDACT_SED" | __mt_strip_control_chars
}

#######################################
# Bitbucket: Show deployment history -- the latest deployment of every
# environment, or the last N deployments to one environment -- with the
# commit, branch, build number and who triggered it. The branch, build and
# creator come from one pipeline lookup per printed row.
# Usage: bb-deployments [-r <workspace/repo>] [-e <environment>] [-n <count>]
# Options:
#   -r, --repo <w/r>        Repository (default: the current directory's Bitbucket remote)
#   -e, --env <name>        Only this environment (case-insensitive), newest first
#   -n, --count <n>         With -e, how many deployments to list (default: 10)
#   -h, --help              Show this help menu
# Returns:
#   0 on success, 1 on bad usage or an unknown environment, mt-http's code on API failure
# Outputs:
#   "env<TAB>state/status<TAB>started_on<TAB>commit<TAB>branch<TAB>build<TAB>triggered-by" lines
#######################################
bb-deployments() {
  local repo="" env_name="" count="$BITBUCKET_PIPELINES_DEFAULT_COUNT"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo)
        repo="${2:-}"
        shift
        ;;
      -e | --env)
        env_name="${2:-}"
        shift
        ;;
      -n | --count)
        count="${2:-}"
        shift
        ;;
      *)
        echo "Usage: bb-deployments [-r <workspace/repo>] [-e <environment>] [-n <count>]" >&2
        return 1
        ;;
    esac
    shift
  done
  if [[ ! "$count" =~ ^[1-9][0-9]*$ ]]; then
    echo -e "${CB_RED}❌ --count must be a positive number.${C_RESET}" >&2
    return 1
  fi
  repo=$(__mt_bb_resolve_repo "$repo") || return 1

  local environments env_uuid=""
  environments=$(__mt_bb_collect "repositories/${repo}/environments/") || return $?
  if [ -n "$env_name" ]; then
    env_uuid=$(jq -r --arg n "$env_name" '[.[] | select(.name | ascii_downcase == ($n | ascii_downcase))][0].uuid // empty' <<< "$environments")
    if [ -z "$env_uuid" ]; then
      echo -e "${CB_RED}🚨 No environment named '${env_name}'.${C_RESET}" >&2
      return 1
    fi
  fi

  local deployments selected
  deployments=$(__mt_bb_collect "repositories/${repo}/deployments/") || return $?
  selected=$(jq -c --argjson environments "$environments" --arg env_uuid "$env_uuid" --argjson count "$count" \
    -f "$BITBUCKET_JQ_DIR/bb_deployments.jq" <<< "$deployments") || return 1

  local row pipeline_uuid pipeline
  while IFS= read -r row; do
    [ -z "$row" ] && continue
    pipeline="{}"
    pipeline_uuid=$(jq -r '.pipeline_uuid' <<< "$row")
    if [ -n "$pipeline_uuid" ]; then
      pipeline=$(__mt_bb_api "repositories/${repo}/pipelines/$(__mt_bb_encode_uuid "$pipeline_uuid")" --raw 2> /dev/null) || pipeline="{}"
    fi
    jq -r --argjson pipeline "$pipeline" -f "$BITBUCKET_JQ_DIR/bb_deployment_row.jq" <<< "$row"
  done < <(jq -c '.[]' <<< "$selected") | __mt_strip_control_chars
}

#######################################
# Bitbucket: Look up what a pull-request pipeline needs to run on a PR's head.
# Arguments:
#   $1 - workspace/repo, $2 - pull request number
# Returns:
#   0 on success, 1 if the PR is not open, comes from a fork or lacks a commit,
#   mt-http's code on API failure
# Outputs:
#   {id, source, destination, source_hash, destination_hash} with branch names
#   and full commit hashes
#######################################
__mt_bb_resolve_pr_target() {
  local repo="$1" pr_id="$2" pr state side hash full target
  pr=$(__mt_bb_api "repositories/${repo}/pullrequests/${pr_id}" --raw) || return $?
  state=$(jq -r '.state // "UNKNOWN"' <<< "$pr" | __mt_strip_control_chars)
  if [ "$state" != "OPEN" ]; then
    echo -e "${CB_RED}🚫 PR #${pr_id} is ${state}; only open pull requests can be run.${C_RESET}" >&2
    return 1
  fi
  if [ "$(jq '.source.repository.full_name != null and .source.repository.full_name == .destination.repository.full_name' <<< "$pr")" != "true" ]; then
    echo -e "${CB_RED}🚫 PR #${pr_id} comes from a fork; fork pull requests are not supported.${C_RESET}" >&2
    return 1
  fi
  target=$(jq -c --argjson id "$pr_id" '{id: $id, source: .source.branch.name, destination: .destination.branch.name}' <<< "$pr")
  for side in source destination; do
    hash=$(jq -r --arg side "$side" '.[$side].commit.hash // empty' <<< "$pr")
    if [[ ! "$hash" =~ $BITBUCKET_COMMIT_REGEX ]]; then
      echo -e "${CB_RED}🚨 PR #${pr_id} has no ${side} commit.${C_RESET}" >&2
      return 1
    fi
    full=$(__mt_bb_api "repositories/${repo}/commit/${hash}" --raw) || return $?
    full=$(jq -r '.hash // empty' <<< "$full")
    if [[ ! "$full" =~ $BITBUCKET_FULL_COMMIT_REGEX ]]; then
      echo -e "${CB_RED}🚨 Bitbucket did not return the full ${side} commit hash of PR #${pr_id}.${C_RESET}" >&2
      return 1
    fi
    target=$(jq -c --arg key "${side}_hash" --arg hash "$full" '. + {($key): $hash}' <<< "$target")
  done
  echo "$target"
}

#######################################
# Bitbucket: Trigger a pipeline on a branch or commit -- the default pipeline
# or a named custom one -- or the pull-requests pipeline on a PR's head, with
# optional variables, and optionally wait for it to finish. Starting a
# pipeline can deploy, so it asks for confirmation (or --yes, required without
# a terminal). Variable values are never printed; use
# --secured-var for secrets so they come from the environment, not the command line.
# Usage: bb-pipeline-run [-r <w/r>] (--branch <name> | --commit <sha> | --pr <id>) [--pattern <name>] [--var K=V]... [--secured-var K]... [--wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]] [--yes]
# Options:
#   -r, --repo <w/r>         Repository (default: the current directory's Bitbucket remote)
#   --branch <name>          Run on this branch
#   --commit <sha>           Run on this commit (7-40 hex characters)
#   --pr <id>                Run the pull-requests pipeline on an open pull request's head
#                            (not for pull requests from forks)
#   --pattern <name>         Custom pipeline to run (default: the branch/commit's default
#                            pipeline). With --pr: the pull-requests glob in
#                            bitbucket-pipelines.yml (default: **)
#   --var <K=V>              Pipeline variable, repeatable (value visible in shell history)
#   --secured-var <K>        Secured variable whose value is read from the environment variable K
#   --wait                   Poll until the pipeline completes; exit 0 only if it succeeded
#   --stop-at-pause          With --wait: also return when the run pauses at a manual step
#   --stop-at-halt           With --wait: also return when a step is halted because another run holds
#                            its deployment environment
#   --timeout <seconds>      With --wait, give up after this long (default: 1800)
#   --yes                    Skip the confirmation
#   -h, --help               Show this help menu
# Returns:
#   0 on success (with --wait: the pipeline succeeded), 1 on failure, bad usage or a failed pipeline,
#   10 if --stop-at-pause stopped at a manual step, 11 if --stop-at-halt stopped at a concurrent-deployment halt, 124 if --wait timed out, mt-http's code on API failure (with --wait, after 5 failed status
#   checks in a row; a single failed check is retried with backoff)
# Outputs:
#   The new pipeline's build number and UUID; with --wait, state changes on stderr and the final result
#######################################
bb-pipeline-run() {
  local repo="" branch="" commit="" pattern="" wait_for="" timeout="$BITBUCKET_PIPELINE_WAIT_TIMEOUT" assume_yes=""
  local -a var_args=() secured_keys=()
  local stop_at_pause="" stop_at_halt="" pr_id="" pr_given=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo)
        repo="${2:-}"
        shift
        ;;
      --branch)
        branch="${2:-}"
        shift
        ;;
      --commit)
        commit="${2:-}"
        shift
        ;;
      --pr)
        pr_id="${2:-}"
        pr_given="1"
        shift
        ;;
      --pattern)
        pattern="${2:-}"
        shift
        ;;
      --var)
        var_args+=("${2:-}")
        shift
        ;;
      --secured-var)
        secured_keys+=("${2:-}")
        shift
        ;;
      --wait) wait_for="1" ;;
      --stop-at-pause) stop_at_pause="1" ;;
      --stop-at-halt) stop_at_halt="1" ;;
      --timeout)
        timeout="${2:-}"
        shift
        ;;
      --yes) assume_yes="1" ;;
      *)
        echo -e "${CB_RED}❌ Unknown option or argument: $1${C_RESET}" >&2
        return 1
        ;;
    esac
    shift
  done

  local usage="Usage: bb-pipeline-run [-r <w/r>] (--branch <name> | --commit <sha> | --pr <id>) [--pattern <name>] [--var K=V]... [--secured-var K]... [--wait [--timeout <s>] [--stop-at-pause] [--stop-at-halt]] [--yes]"
  local targets=0 given
  for given in "$branch" "$commit" "$pr_given"; do
    [ -n "$given" ] && targets=$((targets + 1))
  done
  if [ "$targets" -ne 1 ] || { { [ -n "$stop_at_pause" ] || [ -n "$stop_at_halt" ]; } && [ -z "$wait_for" ]; } ||
    { [ -n "$pr_given" ] && [[ ! "$pr_id" =~ $BITBUCKET_PR_ID_REGEX ]]; }; then
    echo "$usage" >&2
    return 1
  fi
  [ -n "$branch" ] && [[ ! "$branch" =~ $BITBUCKET_BRANCH_REGEX ]] && {
    echo -e "${CB_RED}❌ Invalid branch name.${C_RESET}" >&2
    return 1
  }
  [ -n "$commit" ] && [[ ! "$commit" =~ $BITBUCKET_COMMIT_REGEX ]] && {
    echo -e "${CB_RED}❌ --commit must be 7-40 hex characters.${C_RESET}" >&2
    return 1
  }
  # A pull-requests selector is a glob from bitbucket-pipelines.yml, so it may hold * { } ?
  local pattern_regex="$BITBUCKET_PATTERN_REGEX"
  [ -n "$pr_given" ] && pattern_regex="$BITBUCKET_PR_GLOB_REGEX"
  [ -n "$pattern" ] && [[ ! "$pattern" =~ $pattern_regex ]] && {
    echo -e "${CB_RED}❌ Invalid --pattern.${C_RESET}" >&2
    return 1
  }
  [[ "$timeout" =~ ^[1-9][0-9]*$ ]] || {
    echo -e "${CB_RED}❌ --timeout must be a positive number of seconds.${C_RESET}" >&2
    return 1
  }

  local variables="[]" item key
  for item in "${var_args[@]}"; do
    key="${item%%=*}"
    if [[ "$item" != *=* ]] || [[ ! "$key" =~ $BITBUCKET_VAR_KEY_REGEX ]]; then
      echo -e "${CB_RED}❌ --var needs KEY=VALUE with a valid KEY.${C_RESET}" >&2
      return 1
    fi
    variables=$(jq -c --arg key "$key" --arg value "${item#*=}" '. + [{key: $key, value: $value, secured: false}]' <<< "$variables")
  done
  for key in "${secured_keys[@]}"; do
    if [[ ! "$key" =~ $BITBUCKET_VAR_KEY_REGEX ]] || [ -z "${!key:-}" ]; then
      echo -e "${CB_RED}❌ --secured-var ${key}: set the environment variable ${key} first.${C_RESET}" >&2
      return 1
    fi
    variables=$(
      export "${key?}"
      jq -c --arg key "$key" '. + [{key: $key, value: $ENV[$key], secured: true}]' <<< "$variables"
    )
  done

  if [ -z "$assume_yes" ] && [ ! -t 0 ]; then
    echo -e "${CB_RED}🚫 Starting a pipeline can deploy; pass --yes when there is no terminal to confirm on.${C_RESET}" >&2
    return 1
  fi
  repo=$(__mt_bb_resolve_repo "$repo") || return 1

  local pr_target="null" description="${pattern:-the default pipeline} on ${branch:-${commit}}"
  if [ -n "$pr_given" ]; then
    pattern="${pattern:-$BITBUCKET_PR_SELECTOR_DEFAULT}"
    pr_target=$(__mt_bb_resolve_pr_target "$repo" "$pr_id") || return $?
    description="the pull-requests:${pattern} pipeline for PR #${pr_id} ($(jq -r '"\(.source) → \(.destination) @ \(.source_hash[:12])"' <<< "$pr_target" | __mt_strip_control_chars))"
  fi
  if [ -z "$assume_yes" ]; then
    local keys reply
    keys=$(jq -r 'map(.key) | join(", ")' <<< "$variables")
    read -r -p "Run ${description} in ${repo}${keys:+ with variables ${keys}}? [y/N] " reply
    [[ "$reply" =~ ^[Yy] ]] || {
      echo "Cancelled."
      return 1
    }
  fi

  local body body_file response rc=0
  body=$(jq -c --arg branch "$branch" --arg commit "$commit" --arg pattern "$pattern" --argjson pr "$pr_target" \
    -f "$BITBUCKET_JQ_DIR/bb_pipeline_trigger_body.jq" <<< "$variables")
  body_file=$(__mt_bb_body_file "$body") || return 1
  response=$(__mt_bb_api "repositories/${repo}/pipelines/" -H "Content-Type: application/json" -d "@${body_file}" --raw) || rc=$?
  rm -rf "$(dirname "$body_file")"
  if [ "$rc" -ne 0 ]; then
    [ -n "$pr_given" ] && echo '💡 bb-pipelines shows the glob of the PR'"'"'s earlier runs in its selector column (pull-requests:<glob>); pass that with --pattern.' >&2
    return "$rc"
  fi

  local uuid build
  uuid=$(jq -r '.uuid // empty' <<< "$response")
  build=$(jq -r '.build_number // "?"' <<< "$response")
  if [ -z "$uuid" ]; then
    echo -e "${CB_RED}🚨 Bitbucket did not return a pipeline.${C_RESET}" >&2
    return 1
  fi
  echo -e "${CB_GREEN}✅ Triggered pipeline #${build} ${uuid}${C_RESET}"
  [ -z "$wait_for" ] && return 0

  __mt_bb_wait_pipeline "$repo" "$(__mt_bb_encode_uuid "$uuid")" "$build" "$timeout" "$stop_at_pause" "" "$stop_at_halt"
  return $?
}

#######################################
# Bitbucket: Print the encoded UUID of a deployment environment by name
# Arguments:
#   $1 - workspace/repo, $2 - environment name (case-insensitive)
# Returns:
#   0 and the encoded UUID on stdout, 1 if no environment has that name
#######################################
__mt_bb_environment_uuid() {
  local repo="$1" name="$2" envs uuid
  envs=$(__mt_bb_collect "repositories/${repo}/environments/") || return $?
  uuid=$(jq -r --arg n "$name" '[.[] | select(.name | ascii_downcase == ($n | ascii_downcase))][0].uuid // empty' <<< "$envs")
  if [ -z "$uuid" ]; then
    echo -e "${CB_RED}🚨 No environment named '${name}'.${C_RESET}" >&2
    return 1
  fi
  __mt_bb_encode_uuid "$uuid"
}

#######################################
# Bitbucket: List or create deployment environments
# Usage: bb-env [-r <workspace/repo>] list | create <name> [--type Test|Staging|Production]
# Arguments:
#   list                 List environments
#   create <name>        Create an environment
# Options:
#   -r, --repo <w/r>     Repository (default: the current directory's Bitbucket remote)
#   --type <type>        Environment type for create: Test, Staging or Production (default: Test)
#   -h, --help           Show this help menu
# Returns:
#   0 on success, 1 on bad usage or missing credentials, mt-http's code on API failure
# Outputs:
#   "name<TAB>type<TAB>uuid" per environment for list
#######################################
bb-env() {
  local repo="" action="" env_name="" env_type="${BITBUCKET_ENV_TYPES[0]}"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo)
        repo="${2:-}"
        shift
        ;;
      --type)
        env_type="${2:-}"
        shift
        ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      list | create)
        if [ -z "$action" ]; then action="$1"; else env_name="$1"; fi
        ;;
      *) env_name="$1" ;;
    esac
    shift
  done

  local valid_type=false candidate
  for candidate in "${BITBUCKET_ENV_TYPES[@]}"; do
    [ "$candidate" = "$env_type" ] && valid_type=true
  done
  if [ "$valid_type" = false ]; then
    echo -e "${CB_RED}❌ --type must be one of: ${BITBUCKET_ENV_TYPES[*]}${C_RESET}" >&2
    return 1
  fi
  if [ "$action" != "list" ] && { [ "$action" != "create" ] || [ -z "$env_name" ]; }; then
    echo "Usage: bb-env [-r <w/r>] list | create <name> [--type Test|Staging|Production]" >&2
    return 1
  fi
  repo=$(__mt_bb_resolve_repo "$repo") || return 1

  local data
  if [ "$action" = "list" ]; then
    data=$(__mt_bb_collect "repositories/${repo}/environments/") || return $?
    jq -r '.[] | "\(.name)\t\(.environment_type.name // "-")\t\(.uuid)"' <<< "$data" | __mt_strip_control_chars
    return 0
  fi

  local body body_file rc=0
  body=$(jq -nc --arg name "$env_name" --arg type "$env_type" '{type: "deployment_environment", name: $name, environment_type: {type: "deployment_environment_type", name: $type}}')
  body_file=$(__mt_bb_body_file "$body") || return 1
  __mt_bb_api "repositories/${repo}/environments/" -H "Content-Type: application/json" -d "@${body_file}" --raw > /dev/null || rc=$?
  rm -rf "$(dirname "$body_file")"
  [ "$rc" -eq 0 ] && echo -e "${CB_GREEN}✅ Created ${env_type} environment '${env_name}'.${C_RESET}"
  return "$rc"
}

#######################################
# Bitbucket: List or add pipeline variables, repository-wide or per environment.
# Secured values are never shown, and new values are read from stdin or a
# silent prompt -- never taken from the command line.
# Usage: bb-var [-r <workspace/repo>] [-e <environment>] list | add [--secured] <KEY>
# Arguments:
#   list                 List variables
#   add <KEY>            Add a variable; the value is read from stdin, or prompted
# Options:
#   -r, --repo <w/r>     Repository (default: the current directory's Bitbucket remote)
#   -e, --env <name>     Use the variables of this deployment environment
#   --secured            Mark the new variable as secured
#   -h, --help           Show this help menu
# Returns:
#   0 on success, 1 on bad usage or missing credentials, mt-http's code on API failure
# Outputs:
#   "key<TAB>value<TAB>uuid" per variable for list; secured values print as (secured)
#######################################
bb-var() {
  local repo="" env_name="" action="" key="" secured=false
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo)
        repo="${2:-}"
        shift
        ;;
      -e | --env)
        env_name="${2:-}"
        shift
        ;;
      --secured) secured=true ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      list | add)
        if [ -z "$action" ]; then action="$1"; else key="$1"; fi
        ;;
      *) key="$1" ;;
    esac
    shift
  done
  if [ "$action" != "list" ] && { [ "$action" != "add" ] || [ -z "$key" ]; }; then
    echo "Usage: bb-var [-r <w/r>] [-e <env>] list | add [--secured] <KEY>" >&2
    return 1
  fi
  repo=$(__mt_bb_resolve_repo "$repo") || return 1

  local variables_path="repositories/${repo}/pipelines_config/variables"
  if [ -n "$env_name" ]; then
    local env_uuid
    env_uuid=$(__mt_bb_environment_uuid "$repo" "$env_name") || return $?
    variables_path="repositories/${repo}/deployments_config/environments/${env_uuid}/variables"
  fi

  local data
  if [ "$action" = "list" ]; then
    data=$(__mt_bb_collect "${variables_path}") || return $?
    jq -r '.[] | "\(.key)\t\(if .secured then "(secured)" else (.value // "") end)\t\(.uuid)"' <<< "$data" | __mt_strip_control_chars
    return 0
  fi

  local value
  if [ -t 0 ]; then
    read -r -s -p "Value for ${key}: " value < /dev/tty
    echo
  else
    IFS= read -r value
  fi

  local body body_file rc=0
  body=$(
    export value
    jq -nc --arg key "$key" --argjson secured "$secured" '{key: $key, value: $ENV.value, secured: $secured}'
  )
  body_file=$(__mt_bb_body_file "$body") || return 1
  __mt_bb_api "${variables_path}" -H "Content-Type: application/json" -d "@${body_file}" --raw > /dev/null || rc=$?
  rm -rf "$(dirname "$body_file")"
  [ "$rc" -eq 0 ] && echo -e "${CB_GREEN}✅ Added variable ${key}${C_RESET}"
  return "$rc"
}

#######################################
# Bitbucket: Create a pull request through the API, or report the existing
# open one for the same branches. An existing PR is returned unchanged: its
# close-source-branch setting is not updated.
# Arguments:
#   $1 - workspace/repo, $2 - source branch, $3 - destination branch,
#   $4 - title (empty = last commit subject), $5 - description
#   $6 - close_source: "true" deletes the source branch on merge, "false"
#        keeps it (default BITBUCKET_PR_CLOSE_SOURCE_DEFAULT)
#   $7 - draft: "true" opens it as a draft (an existing open PR is not changed)
# Returns:
#   0 and the PR URL on stdout when created or already open, 1 on an invalid
#   close_source (no request is made) or any failure (callers fall back to
#   opening the browser)
#######################################
__mt_bb_create_pull_request() {
  local repo="$1" source="$2" dest="$3" title="$4" description="$5"
  local close_source="${6:-$BITBUCKET_PR_CLOSE_SOURCE_DEFAULT}" draft="${7:-false}"
  if [ "$close_source" != true ] && [ "$close_source" != false ]; then
    echo -e "${CB_RED}❌ close_source must be true or false, got '${close_source}'.${C_RESET}" >&2
    return 1
  fi
  if [ "$draft" != true ] && [ "$draft" != false ]; then
    echo -e "${CB_RED}❌ draft must be true or false, got '${draft}'.${C_RESET}" >&2
    return 1
  fi
  [ -z "$title" ] && title=$(git log -1 --format=%s)
  title="${title:0:BITBUCKET_PR_TITLE_MAX}"

  local existing url
  existing=$(__mt_bb_api "repositories/${repo}/pullrequests" --raw \
    -q "q=source.branch.name=\"${source}\" AND destination.branch.name=\"${dest}\" AND state=\"OPEN\"") || return 1
  url=$(jq -r '.values[0].links.html.href // empty' <<< "$existing")
  if [ -n "$url" ]; then
    [ "$draft" = true ] && echo -e "${CB_YELLOW}⚠️  draft not applied: an open PR for this branch already exists; mark it as a draft there.${C_RESET}" >&2
    echo "$url"
    return 0
  fi

  local body body_file created rc=0
  body=$(jq -nc --arg title "$title" --arg desc "$description" --arg src "$source" --arg dst "$dest" --argjson close "$close_source" --argjson draft "$draft" \
    '{title: $title, description: $desc, source: {branch: {name: $src}}, destination: {branch: {name: $dst}}, close_source_branch: $close}
      + (if $draft then {draft: true} else {} end)')
  body_file=$(__mt_bb_body_file "$body") || return 1
  created=$(__mt_bb_api "repositories/${repo}/pullrequests" -H "Content-Type: application/json" -d "@${body_file}" --raw) || rc=$?
  rm -rf "$(dirname "$body_file")"
  [ "$rc" -ne 0 ] && return 1
  jq -r -f "$BITBUCKET_JQ_DIR/bb_pr_created.jq" <<< "$created"
}

#######################################
# Bitbucket: Print the lines of one step log that match, redacted first
# Arguments:
#   $1 - Redacted-text regex, $2 - Context lines, $3 - Row prefix
#   (repo, build, step, start, tab separated), $4 - Log text, $5 - File to
#   write the hit count to
# Outputs:
#   "<prefix><TAB>line" rows, "--" between context groups
#######################################
__mt_bb_search_step_log() {
  local regex="$1" context="$2" prefix="$3" log="$4" hits_file="$5"
  local -a context_flag=()
  [ "$context" -gt 0 ] && context_flag=(-C "$context")
  printf '%s\n' "$log" | sed -E -f "$BITBUCKET_REDACT_SED" | __mt_strip_control_chars |
    { grep -n -E "${context_flag[@]}" -- "$regex" || true; } |
    prefix="$prefix" hits_file="$hits_file" awk '
      /^--$/ { print; next }
      {
        is_hit = ($0 ~ /^[0-9]+:/)
        sub(/^[0-9]+[:-]/, "")
        if (is_hit) hits++
        printf "%s\t%s\n", ENVIRON["prefix"], $0
      }
      END { print hits + 0 > ENVIRON["hits_file"] }'
}

#######################################
# Bitbucket: Search the step logs of recent pipeline runs, in one or more
# repositories, for a regular expression. Every log is redacted (credentials,
# signed URLs) before it is searched, so the pattern matches the redacted text
# and no unredacted line is ever printed. Steps that never started are skipped.
# A log that cannot be fetched is counted and warned about once per repository.
# Usage: bb-log-search <regex> [-r <workspace/repo>]... [-s <step-name-glob>] [--selector <pattern>] [-n <runs-per-repo>] [-C <lines>]
# Arguments:
#   <regex>                 Extended regular expression (grep -E) to look for
# Options:
#   -r, --repo <w/r>        Repository; repeatable (default: the current directory's Bitbucket remote)
#   -s, --step <glob>       Only steps whose name matches this glob, e.g. 'dep*'
#   --selector <pattern>    Only runs of this pipeline selector pattern
#   -n, --runs <n>          Newest runs to search per repository (default: 20, max: 200)
#   -C, --context <lines>   Lines of context around each hit (default: 0)
#   -h, --help              Show this help menu
# Returns:
#   0 if anything matched, 1 if nothing matched or on bad usage, mt-http's code if every
#   request failed
# Outputs:
#   "repo<TAB>#build<TAB>step<TAB>started_on<TAB>line" per hit (context lines the same,
#   groups separated by "--"); on stderr "Searched <n> logs in <r> runs across <k> repos; <h> hits",
#   plus "; <k> steps had no stored log (if they ran, try again later)" when Bitbucket returned
#   no log for some steps (not a failure)
#######################################
bb-log-search() {
  local regex="" step_glob="" selector="" runs="$BITBUCKET_LOG_SEARCH_DEFAULT_RUNS" context=0
  local -a repos=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo | -s | --step | --selector | -n | --runs | -C | --context)
        if [ "$#" -lt 2 ]; then
          echo "$BITBUCKET_LOG_SEARCH_USAGE" >&2
          return 1
        fi
        case "$1" in
          -r | --repo) repos+=("$2") ;;
          -s | --step) step_glob="$2" ;;
          --selector) selector="$2" ;;
          -n | --runs) runs="$2" ;;
          -C | --context) context="$2" ;;
        esac
        shift
        ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *)
        if [ -n "$regex" ]; then
          echo "$BITBUCKET_LOG_SEARCH_USAGE" >&2
          return 1
        fi
        regex="$1"
        ;;
    esac
    shift
  done
  if [ -z "$regex" ]; then
    echo "$BITBUCKET_LOG_SEARCH_USAGE" >&2
    return 1
  fi
  local grep_rc=0
  grep -E -- "$regex" <<< "" > /dev/null 2>&1 || grep_rc=$?
  if [ "$grep_rc" -gt 1 ]; then
    echo -e "${CB_RED}❌ Invalid regular expression.${C_RESET}" >&2
    return 1
  fi
  if [[ ! "$runs" =~ ^[1-9][0-9]*$ ]] || [ "$runs" -gt "$BITBUCKET_LOG_SEARCH_MAX_RUNS" ]; then
    echo -e "${CB_RED}❌ -n must be a whole number from 1 to ${BITBUCKET_LOG_SEARCH_MAX_RUNS}.${C_RESET}" >&2
    return 1
  fi
  if [[ ! "$context" =~ ^[0-9]+$ ]]; then
    echo -e "${CB_RED}❌ -C must be a whole number.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$selector" ] && [[ ! "$selector" =~ $BITBUCKET_PATTERN_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid --selector '${selector}'.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$step_glob" ] && [[ ! "$step_glob" =~ $BITBUCKET_PR_GLOB_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid --step glob.${C_RESET}" >&2
    return 1
  fi
  if [ "${#repos[@]}" -eq 0 ]; then
    repos=("$(__mt_bb_resolve_repo "")") || return 1
  fi
  local repo
  for repo in "${repos[@]}"; do
    __mt_bb_resolve_repo "$repo" > /dev/null || return 1
  done

  local work_dir hits_file err_file requests=0 failed=0 last_rc=0 logs_searched=0 runs_searched=0 total_hits=0 no_log=0
  work_dir=$(mktemp -d) || return 1
  hits_file="${work_dir}/hits"
  err_file="${work_dir}/err"
  local pipelines build pipeline_uuid steps step_rows step_uuid started step_name data api_rc
  local repo_failed first_error
  for repo in "${repos[@]}"; do
    repo_failed=0
    first_error=""
    requests=$((requests + 1))
    api_rc=0
    pipelines=$(__mt_bb_scan_pipelines "$repo" "$runs" "$selector" quiet 2> "$err_file") || api_rc=$?
    if [ "$api_rc" -ne 0 ]; then
      failed=$((failed + 1))
      last_rc="$api_rc"
      echo -e "${CB_YELLOW}⚠️  ${repo}: could not list pipeline runs: $(head -n 1 "$err_file" | __mt_strip_control_chars)${C_RESET}" >&2
      continue
    fi
    while IFS=$'\t' read -r build pipeline_uuid; do
      [ -n "$build" ] || continue
      runs_searched=$((runs_searched + 1))
      requests=$((requests + 1))
      api_rc=0
      steps=$(__mt_bb_collect "repositories/${repo}/pipelines/$(__mt_bb_encode_uuid "$pipeline_uuid")/steps/" 2> "$err_file") || api_rc=$?
      if [ "$api_rc" -ne 0 ]; then
        failed=$((failed + 1))
        repo_failed=$((repo_failed + 1))
        last_rc="$api_rc"
        [ -n "$first_error" ] || first_error=$(head -n 1 "$err_file")
        continue
      fi
      step_rows=$(jq -r -f "$BITBUCKET_LOG_SEARCH_STEPS_JQ" <<< "$steps")
      while IFS=$'\t' read -r step_uuid started step_name; do
        [ -n "$step_uuid" ] || continue
        # shellcheck disable=SC2053
        if [ -n "$step_glob" ] && [[ "$step_name" != $step_glob ]]; then
          continue
        fi
        requests=$((requests + 1))
        api_rc=0
        data=$(__mt_bb_step_log "$repo" "$(__mt_bb_encode_uuid "$pipeline_uuid")" "$(__mt_bb_encode_uuid "$step_uuid")" 2> "$err_file") || api_rc=$?
        if [ "$api_rc" -ne 0 ] && grep -qF "$BITBUCKET_NO_LOG_TEXT" "$err_file"; then
          no_log=$((no_log + 1))
          continue
        fi
        if [ "$api_rc" -ne 0 ]; then
          failed=$((failed + 1))
          repo_failed=$((repo_failed + 1))
          last_rc="$api_rc"
          [ -n "$first_error" ] || first_error=$(head -n 1 "$err_file")
          continue
        fi
        logs_searched=$((logs_searched + 1))
        __mt_bb_search_step_log "$regex" "$context" "$(printf '%s\t#%s\t%s\t%s' "$repo" "$build" "$step_name" "$started" | __mt_strip_control_chars)" \
          "$data" "$hits_file"
        total_hits=$((total_hits + $(cat "$hits_file")))
      done <<< "$step_rows"
    done < <(jq -r '.[] | [.build_number, .uuid] | @tsv' <<< "$pipelines")
    if [ "$repo_failed" -gt 0 ]; then
      echo -e "${CB_YELLOW}⚠️  ${repo}: ${repo_failed} request(s) failed (first: $(printf '%s' "$first_error" | __mt_strip_control_chars)); those logs were not searched.${C_RESET}" >&2
    fi
  done
  rm -rf "$work_dir"
  local no_log_note=""
  [ "$no_log" -gt 0 ] && no_log_note="; ${no_log} steps had no stored log (if they ran, try again later)"
  printf 'Searched %s logs in %s runs across %s repos; %s hits%s\n' "$logs_searched" "$runs_searched" "${#repos[@]}" "$total_hits" "$no_log_note" >&2
  [ "$total_hits" -gt 0 ] && return 0
  [ "$failed" -gt 0 ] && [ "$failed" -eq $((requests - no_log)) ] && return "$last_rc"
  return 1
}
