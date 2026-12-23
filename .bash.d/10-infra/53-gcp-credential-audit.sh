# shellcheck shell=bash
# ------------------------------------------
# GCP: Unused credential audit (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/53-gcp-credential-audit.sh

GCL_CRED_JQ="$HOME/.bash.d/lib/jq/gcl_credential_audit.jq"
GCL_CRED_USAGE="Usage: gcl-credential-audit [-p <project>]... [--all-projects] [--days <n>] [--json]"
GCL_CRED_DEFAULT_DAYS=90
GCL_CRED_MAX_DAYS=3650
GCL_CRED_RETENTION_DAYS=42
GCL_CRED_ALIGN_SECONDS=86400
GCL_CRED_SA_METRIC="iam.googleapis.com/service_account/key/authn_events_count"
GCL_CRED_SA_LABEL="metric.labels.key_id"
GCL_CRED_API_METRIC="serviceruntime.googleapis.com/api/request_count"
GCL_CRED_API_RESOURCE_FILTER=" AND resource.type=\"consumed_api\""
GCL_CRED_API_LABEL="resource.labels.credential_id"

#######################################
# GCP: Run one jq projection over a gcloud listing into <file> (key IDs, names
# and dates only), reporting a failed read
# Arguments:
#   $1 - File, $2 - Context, $3 - Part, $4... - extra jq arguments, "--", gcloud arguments
# Returns:
#   0 on success or a disabled API, otherwise __mt_gcl_read_filtered's result
#######################################
__mt_gcl_cred_read() {
  local file="$1" context="$2" part="$3"
  shift 3
  __mt_gcl_read_filtered "$context" -c --arg part "$part" -f "$GCL_CRED_JQ" "$@" >> "$file"
}

#######################################
# GCP: List a project's user-managed service account keys and API keys into
# <dir>/credentials.jsonl
# Arguments:
#   $1 - Project, $2 - Directory
# Returns:
#   0 if everything was listed, otherwise the worst code
#######################################
__mt_gcl_cred_inventory() {
  local project="$1" dir="$2" rc=0 step_rc account disabled
  local -a accounts=()
  local listed
  listed=$(__mt_gcl_read_filtered "listing service accounts of ${project}" -c --arg part sa_list -f "$GCL_CRED_JQ" -- iam service-accounts list --project="$project") || rc=$?
  [ -z "$listed" ] || mapfile -t accounts <<< "$listed"
  for account in "${accounts[@]}"; do
    disabled=$(jq -r '.disabled' <<< "$account")
    account=$(jq -r '.email' <<< "$account")
    step_rc=0
    __mt_gcl_cred_read "${dir}/credentials.jsonl" "listing keys of ${account}" sa_keys \
      --arg project "$project" --arg account "$account" --argjson account_disabled "$disabled" -- \
      iam service-accounts keys list --iam-account="$account" --managed-by=user --project="$project" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done
  step_rc=0
  __mt_gcl_cred_read "${dir}/credentials.jsonl" "listing API keys of ${project}" api_keys \
    --arg project "$project" -- services api-keys list --project="$project" || step_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  return "$rc"
}

#######################################
# GCP: Read one credential metric from Cloud Monitoring, one daily-summed series
# per credential, into <dir>/usage.jsonl, and record whether the read worked in
# <dir>/usage_status.jsonl
# Arguments:
#   $1 - Project, $2 - Directory, $3 - Source (sa_key|api_key), $4 - Metric type,
#   $5 - Label to group by (metric.labels.* or resource.labels.*), $6 - Window start, $7 - Window end,
#   $8 - Extra filter ANDed onto the metric type (optional)
# Returns:
#   0 on success, otherwise __mt_gcl_rest's result (the credentials stay unknown)
#######################################
__mt_gcl_cred_usage() {
  local project="$1" dir="$2" source="$3" metric="$4" group_label="$5" window_start="$6" window_end="$7" extra_filter="${8:-}" series rc=0 status="ok"
  series=$(__mt_gcl_rest_collect "reading ${metric} in ${project}" timeSeries "${GCL_METRIC_API}/${project}/timeSeries" \
    -q "filter=metric.type=\"${metric}\"${extra_filter}" -q "interval.startTime=${window_start}" -q "interval.endTime=${window_end}" \
    -q "aggregation.alignmentPeriod=${GCL_CRED_ALIGN_SECONDS}s" -q "aggregation.perSeriesAligner=ALIGN_SUM" \
    -q "aggregation.crossSeriesReducer=REDUCE_SUM" -q "aggregation.groupByFields=${group_label}") || rc=$?
  [ "$rc" -eq 0 ] || status="failed"
  jq -nc --arg project "$project" --arg source "$source" --arg status "$status" '{project: $project, source: $source, status: $status}' >> "${dir}/usage_status.jsonl"
  [ "$rc" -ne 0 ] && return "$rc"
  [ -z "$series" ] && return 0
  jq -c --arg part usage --arg project "$project" --arg source "$source" --arg label "$group_label" -f "$GCL_CRED_JQ" <<< "$series" >> "${dir}/usage.jsonl"
}

#######################################
# GCP: Audit user-managed service account keys and API keys for use. Lists each
# credential (project, kind, owner, key ID or uid, created, expires, whether its
# service account or the key is disabled, an API key's restrictions) and says
# whether it was used in the last --days days, from Cloud Monitoring:
# iam.googleapis.com/service_account/key/authn_events_count (by key_id) for
# service account keys and serviceruntime.googleapis.com/api/request_count on
# consumed_api (by resource label credential_id, "apikey:<uid>") for API keys. Status is "used (<last seen>)",
# "unused <N>d" or "unknown" (the usage could not be read, or for an API key
# the project shows no apikey: credential series at all, so absence proves
# nothing). Monitoring keeps about 6 weeks, so a larger --days is read as the
# retention window and an unused result says so. Only key IDs and names are
# read or printed, never key material. Read-only: nothing is disabled or deleted.
# Usage: gcl-credential-audit [-p <project>]... [--all-projects] [--days <n>] [--json]
# Options:
#   -p, --project <id>   Project to audit; repeatable (default: the active gcloud project)
#   --all-projects       Every project the account can list (cannot be combined with -p)
#   --days <n>           Look-back in days (default: 90, limited by Monitoring retention)
#   --json               Print a JSON array instead of rows
#   -h, --help           Show this help menu
# Returns:
#   0 if everything was read, 1 on bad usage or a failed read,
#   5 if a read was permission denied or its API disabled (the rest is still printed)
# Outputs:
#   "project<TAB>kind<TAB>owner<TAB>id<TAB>created<TAB>expires<TAB>state<TAB>restrictions<TAB>status"
#   rows, kind being sa_key or api_key
#######################################
gcl-credential-audit() {
  local all_projects="" as_json="" days="$GCL_CRED_DEFAULT_DAYS"
  local -a projects=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project | --days)
        if [ -z "${2:-}" ]; then
          echo "$GCL_CRED_USAGE" >&2
          return 1
        fi
        if [ "$1" = "--days" ]; then days="$2"; else [[ " ${projects[*]} " == *" $2 "* ]] || projects+=("$2"); fi
        shift
        ;;
      --all-projects) all_projects="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_CRED_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  if [[ ! "$days" =~ ^[0-9]+$ ]] || [ "$days" -lt 1 ] || [ "$days" -gt "$GCL_CRED_MAX_DAYS" ]; then
    echo -e "${CB_RED}❌ --days must be a whole number from 1 to ${GCL_CRED_MAX_DAYS}.${C_RESET}" >&2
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

  local window_days="$days" now window_start window_end
  if [ "$days" -gt "$GCL_CRED_RETENTION_DAYS" ]; then
    window_days="$GCL_CRED_RETENTION_DAYS"
    echo -e "${CB_YELLOW}⚠️  Cloud Monitoring keeps about ${GCL_CRED_RETENTION_DAYS} days; reading ${GCL_CRED_RETENTION_DAYS} and reporting unused within that retention window.${C_RESET}" >&2
  fi
  now=$(date +%s)
  window_end=$(__mt_gcl_rfc3339 "$now")
  window_start=$(__mt_gcl_rfc3339 $((now - window_days * 86400)))

  local rc=0 step_rc=0 resolved work_dir
  resolved=$(__mt_gcl_resolve_projects "$all_projects" "${projects[@]}") || step_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  projects=()
  [ -z "$resolved" ] || mapfile -t projects <<< "$resolved"
  work_dir=$(mktemp -d) || return 1
  local file
  for file in credentials usage usage_status; do
    : > "${work_dir}/${file}.jsonl"
  done
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_cred_inventory "$project" "$work_dir" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
    step_rc=0
    __mt_gcl_cred_usage "$project" "$work_dir" sa_key "$GCL_CRED_SA_METRIC" "$GCL_CRED_SA_LABEL" "$window_start" "$window_end" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
    step_rc=0
    __mt_gcl_cred_usage "$project" "$work_dir" api_key "$GCL_CRED_API_METRIC" "$GCL_CRED_API_LABEL" "$window_start" "$window_end" "$GCL_CRED_API_RESOURCE_FILTER" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done

  local rows
  rows=$(jq -c --arg part rows --slurpfile credentials "${work_dir}/credentials.jsonl" --slurpfile usage "${work_dir}/usage.jsonl" \
    --slurpfile usage_status "${work_dir}/usage_status.jsonl" --argjson now "$now" --argjson days "$days" \
    --argjson retention_days "$GCL_CRED_RETENTION_DAYS" -n -f "$GCL_CRED_JQ" 2> /dev/null) || {
    rm -rf "$work_dir"
    return 1
  }
  rm -rf "$work_dir"
  if [ -n "$as_json" ]; then
    jq '.' <<< "$rows" | __mt_strip_control_chars
  else
    jq -r '.[] | [.project, .kind, .owner, .id, .created, .expires, .state, .restrictions, .status] | @tsv' <<< "$rows" | __mt_strip_control_chars
  fi
  echo -e "${CB_BLUE}ℹ️  $(jq -r 'length' <<< "$rows") credentials, $(jq -r '[.[] | select(.status | startswith("unused"))] | length' <<< "$rows") unused, $(jq -r '[.[] | select(.status == "unknown")] | length' <<< "$rows") unknown.${C_RESET}" >&2
  return "$rc"
}
