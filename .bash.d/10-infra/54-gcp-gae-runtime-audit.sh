# shellcheck shell=bash
# ------------------------------------------
# GCP: App Engine runtime audit (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/54-gcp-gae-runtime-audit.sh

GCL_GAE_JQ="$HOME/.bash.d/lib/jq/gcl_gae_runtime_audit.jq"
GCL_GAE_USAGE="Usage: gcl-gae-runtime-audit [-p <project>]... [--all-projects] [--stale-days <n>] [--json]"
GCL_GAE_DEFAULT_STALE_DAYS=180
GCL_GAE_MAX_STALE_DAYS=3650
GCL_GAE_RUNTIME_ENVIRONMENT="standard"
GCL_GAE_UNSUPPORTED_STAGES='["END_OF_SUPPORT","DEPRECATED","DECOMMISSIONED"]'
GCL_GAE_DEPRECATED_STAGES='["DEPRECATED"]'
GCL_GAE_FLEX_ENVS='["flex","flexible"]'
GCL_GAE_UNLISTED_STAGE="unlisted"
GCL_GAE_NO_STAGE="-"
GCL_GAE_NO_APP_REGEX='NOT_FOUND|does not exist|not found|[[]404[]]'
GCL_GAE_STATE_OK="ok"
GCL_GAE_STATE_NO_APP="no-app-engine"
GCL_GAE_STATE_DENIED="denied"
GCL_GAE_STATE_FAILED="failed"

#######################################
# GCP: Say whether a project has an App Engine app
# Arguments:
#   $1 - Project
# Returns:
#   0 if it has one, 2 if it has none (or the API is not enabled in the project),
#   1 if the API is disabled in the billing quota project instead (reported),
#   otherwise __mt_gcl_report_failure's result (5 when denied)
#######################################
__mt_gcl_gae_has_app() {
  local project="$1" err_file rc=0 disabled_rc=0
  err_file=$(mktemp) || return 1
  CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 gcloud app describe --project="$project" --format="value(id)" --quiet > /dev/null 2> "$err_file" || rc=$?
  if [ "$rc" -ne 0 ]; then
    __mt_gcl_api_disabled_in_target "$project" "$(cat "$err_file")" || disabled_rc=$?
    if [ "$disabled_rc" -eq 0 ] || { [ "$disabled_rc" -eq 1 ] && grep -qiE "$GCL_GAE_NO_APP_REGEX" "$err_file"; }; then
      rc=2
    elif [ "$disabled_rc" -eq 2 ]; then
      rc=1
    else
      __mt_gcl_report_failure "reading the App Engine app of ${project}" "$(cat "$err_file")"
      rc=$?
    fi
  fi
  rm -f "$err_file"
  return "$rc"
}

#######################################
# GCP: Collect one project's App Engine versions and runtime stages into
# <dir>/versions.jsonl and <dir>/runtimes.jsonl, and its state into <dir>/states.jsonl
# Arguments:
#   $1 - Project, $2 - Directory
# Returns:
#   0 if everything was read (or the project has no App Engine), otherwise the worst code
#######################################
__mt_gcl_gae_collect() {
  local project="$1" dir="$2" rc=0 step_rc=0 state="$GCL_GAE_STATE_OK"
  __mt_gcl_gae_has_app "$project" || step_rc=$?
  if [ "$step_rc" -eq 2 ]; then
    state="$GCL_GAE_STATE_NO_APP"
    step_rc=0
  elif [ "$step_rc" -ne 0 ]; then
    rc="$step_rc"
    state="$GCL_GAE_STATE_FAILED"
    [ "$step_rc" -eq "$GCL_EXIT_DENIED" ] && state="$GCL_GAE_STATE_DENIED"
  else
    __mt_gcl_read_filtered "listing App Engine versions of ${project}" -c --arg part versions --arg project "$project" -f "$GCL_GAE_JQ" -- \
      app versions list --project="$project" >> "${dir}/versions.jsonl" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
    [ "$step_rc" -eq 0 ] || state="$GCL_GAE_STATE_FAILED"
    [ "$step_rc" -eq "$GCL_EXIT_DENIED" ] && state="$GCL_GAE_STATE_DENIED"
    step_rc=0
    __mt_gcl_read_filtered "listing App Engine runtimes of ${project}" -c --arg part runtimes -f "$GCL_GAE_JQ" -- \
      app runtimes list --environment="$GCL_GAE_RUNTIME_ENVIRONMENT" --project="$project" >> "${dir}/runtimes.jsonl" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  fi
  jq -nc --arg project "$project" --arg state "$state" '{project: $project, state: $state}' >> "${dir}/states.jsonl"
  return "$rc"
}

#######################################
# GCP: Audit App Engine versions for unsupported and stale runtimes, across
# projects. One row per version: project, state, service, version, runtime, the
# runtime's stage (from gcloud app runtimes list), environment, serving status,
# traffic (the percentage of its service's traffic), created date, age in days
# and flags. Google's standard runtime lifecycle runs GA, then END_OF_SUPPORT
# (no new deploys or updates, no security patches), then DEPRECATED, then
# DECOMMISSIONED, so all three are worse than supported. Flags:
# UNSUPPORTED (stage END_OF_SUPPORT, DEPRECATED or DECOMMISSIONED, or a standard
# runtime Google has dropped from the list, shown as stage "unlisted"),
# DEPRECATED (stage DEPRECATED, an extra flag), and STALE (a SERVING version
# that receives traffic and is at least --stale-days old: the Admin API doesn't
# expose the patch level a version runs, so age is the proxy, and a version with
# no traffic is not flagged). Flexible versions have stage "-" and no runtime
# flag, since the list covers standard only. A project with no App Engine (or
# its API disabled in it) shows one row with state no-app-engine; one whose
# reads were denied shows state denied, and one that failed (including an API
# disabled in the billing quota project) state failed; an app with no versions
# shows one state ok row with "-" fields. The other projects still print. Read-only.
# Usage: gcl-gae-runtime-audit [-p <project>]... [--all-projects] [--stale-days <n>] [--json]
# Options:
#   -p, --project <id>   Project to audit; repeatable (default: the active gcloud project)
#   --all-projects       Every project the account can list (cannot be combined with -p)
#   --stale-days <n>     Age at which a serving version is STALE (default: 180)
#   --json               Print a JSON array instead of rows
#   -h, --help           Show this help menu
# Returns:
#   0 if everything was read, 1 on bad usage or a failed read,
#   5 if a read was permission denied (the other projects are still printed)
# Outputs:
#   "project<TAB>state<TAB>service<TAB>version<TAB>runtime<TAB>stage<TAB>env<TAB>serving<TAB>traffic<TAB>created<TAB>age_days<TAB>flags" rows
#######################################
gcl-gae-runtime-audit() {
  local all_projects="" as_json="" stale_days="$GCL_GAE_DEFAULT_STALE_DAYS"
  local -a projects=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project | --stale-days)
        if [ -z "${2:-}" ]; then
          echo "$GCL_GAE_USAGE" >&2
          return 1
        fi
        if [ "$1" = "--stale-days" ]; then stale_days="$2"; else [[ " ${projects[*]} " == *" $2 "* ]] || projects+=("$2"); fi
        shift
        ;;
      --all-projects) all_projects="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_GAE_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  if [[ ! "$stale_days" =~ ^[0-9]+$ ]] || [ "$stale_days" -lt 1 ] || [ "$stale_days" -gt "$GCL_GAE_MAX_STALE_DAYS" ]; then
    echo -e "${CB_RED}❌ --stale-days must be a whole number from 1 to ${GCL_GAE_MAX_STALE_DAYS}.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$all_projects" ] && [ "${#projects[@]}" -gt 0 ]; then
    echo -e "${CB_RED}❌ --all-projects cannot be combined with -p.${C_RESET}" >&2
    return 1
  fi
  local project
  for project in "${projects[@]}"; do
    [[ "$project" =~ $GCL_PROJECT_ID_REGEX ]] || {
      echo -e "${CB_RED}❌ Invalid project.${C_RESET}" >&2
      return 1
    }
  done
  __mt_gcl_preflight || return $?

  local rc=0 step_rc=0 resolved work_dir file
  resolved=$(__mt_gcl_resolve_projects "$all_projects" "${projects[@]}") || step_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  projects=()
  [ -z "$resolved" ] || mapfile -t projects <<< "$resolved"
  work_dir=$(mktemp -d) || return 1
  for file in versions runtimes states; do
    : > "${work_dir}/${file}.jsonl"
  done
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_gae_collect "$project" "$work_dir" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done

  local rows
  rows=$(jq -nc --arg part rows --slurpfile versions "${work_dir}/versions.jsonl" \
    --slurpfile runtimes "${work_dir}/runtimes.jsonl" --slurpfile states "${work_dir}/states.jsonl" \
    --argjson now "$(date +%s)" --argjson stale_days "$stale_days" \
    --argjson unsupported_stages "$GCL_GAE_UNSUPPORTED_STAGES" --argjson deprecated_stages "$GCL_GAE_DEPRECATED_STAGES" \
    --argjson flex_envs "$GCL_GAE_FLEX_ENVS" --arg unlisted_stage "$GCL_GAE_UNLISTED_STAGE" --arg no_stage "$GCL_GAE_NO_STAGE" \
    -f "$GCL_GAE_JQ" 2> /dev/null) || {
    rm -rf "$work_dir"
    return 1
  }
  rm -rf "$work_dir"
  if [ -n "$as_json" ]; then
    jq '.' <<< "$rows" | __mt_strip_control_chars
  else
    jq -r '.[] | [.project, .state, .service, .version, .runtime, .stage, .env, .serving, (if .traffic == null then "-" else "\((.traffic * 100) | round)%" end), .created, (.age_days // "-" | tostring), (.flags | if length == 0 then "-" else join(",") end)] | @tsv' <<< "$rows" | __mt_strip_control_chars
  fi
  echo -e "${CB_BLUE}ℹ️  $(jq -r '[.[] | select(.state == "ok")] | length' <<< "$rows") versions, $(jq -r '[.[] | select(.flags | length > 0)] | length' <<< "$rows") flagged, $(jq -r '[.[] | select(.state != "ok")] | length' <<< "$rows") projects without data.${C_RESET}" >&2
  return "$rc"
}
