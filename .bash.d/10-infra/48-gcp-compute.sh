# shellcheck shell=bash
# ------------------------------------------
# GCP: Compute Engine Diagnostics (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/48-gcp-compute.sh

GCL_MIG_DEFAULT_SINCE="7d"
GCL_MIG_RECENT_ERRORS=5
GCL_MIG_OOM_TEXT="Out of memory: Killed process"
GCL_MIG_OOM_LOG_LIMIT=1000
GCL_MIG_MEMORY_HIGH_PCT=90
GCL_MIG_MEMORY_METRIC="agent.googleapis.com/memory/percent_used"
GCL_MIG_MEMORY_FILTER='metric.label.state="used"'
GCL_MIG_MEMORY_ALIGN="1d"
GCL_MIG_JQ="$HOME/.bash.d/lib/jq/gcl_mig_summary.jq"
GCL_MIG_NAME_REGEX='^[a-z]([-a-z0-9]*[a-z0-9])?$'
GCL_MIG_REGIONAL_URL_REGEX='/regions/([a-z0-9-]+)/'
GCL_MIG_USAGE="Usage: gcl-mig-diagnose <mig> (-r <region> | -z <zone>) [-p <project>] [--since <dur>]"

#######################################
# GCP: Print one section of the diagnosis, from one gcloud read
# Arguments:
#   $1 - What is being read, $2 - jq part, $3... - gcloud arguments
# Returns:
#   0 on success, otherwise __mt_gcl_read_filtered's result (reported)
# Outputs:
#   The part's rows on stdout
#######################################
__mt_gcl_mig_read() {
  local context="$1" part="$2"
  local -a gcloud_args=("${@:3}")
  __mt_gcl_read_filtered "$context" -r --arg part "$part" --argjson recent "$GCL_MIG_RECENT_ERRORS" \
    -f "$GCL_MIG_JQ" -- "${gcloud_args[@]}"
}

#######################################
# GCP: Print the rows carrying one tag, without the tag column
# Arguments:
#   $1 - Tag (first column), $2 - Tab-separated rows
# Outputs:
#   The matching rows minus their first column
#######################################
__mt_gcl_mig_tagged() {
  awk -F'\t' -v tag="$1" '$1 == tag { sub(/^[^\t]*\t/, ""); print }' <<< "$2"
}

#######################################
# GCP: Add a failure's code to the running result: a permission denial wins
# over another failure
# Arguments:
#   $1 - Result so far, $2 - New code
# Outputs:
#   The code to keep
#######################################
__mt_gcl_mig_merge_rc() {
  local current="$1" new="$2"
  if [ "$new" -eq 0 ] || [ "$current" -eq "$GCL_EXIT_DENIED" ]; then
    echo "$current"
  elif [ "$new" -eq "$GCL_EXIT_DENIED" ]; then
    echo "$new"
  else
    echo 1
  fi
}

#######################################
# GCP: Add a resource's scope flag (--region=X for a regional URL, else none)
# Arguments:
#   $1 - Resource URL
# Outputs:
#   The flag, or nothing
#######################################
__mt_gcl_mig_url_scope() {
  [[ "$1" =~ $GCL_MIG_REGIONAL_URL_REGEX ]] && echo "--region=${BASH_REMATCH[1]}"
  return 0
}

#######################################
# GCP: Memory section: the highest daily maximum of used memory per instance
# Arguments:
#   $1 - Project, $2 - Window, $3... - Instance IDs
# Returns:
#   0 on success, gcl-metric-read's code on failure
# Outputs:
#   "instance id<TAB>peak percent used" rows; "peak" on the last line as
#   "PEAK<TAB>highest value" (0 if none)
#######################################
__mt_gcl_mig_memory() {
  local project="$1" since="$2" rows rc=0 id_list=""
  local -a instance_ids=("${@:3}")
  local id
  for id in "${instance_ids[@]}"; do
    id_list+="${id_list:+,}\"${id}\""
  done
  rows=$(gcl-metric-read "$GCL_MIG_MEMORY_METRIC" -p "$project" --filter "${GCL_MIG_MEMORY_FILTER} AND resource.labels.instance_id = one_of(${id_list})" \
    --since "$since" --align "$GCL_MIG_MEMORY_ALIGN" --aligner ALIGN_MAX --reducer REDUCE_MAX \
    --group-by resource.label.instance_id) || rc=$?
  [ "$rc" -ne 0 ] && return "$rc"
  [ -n "$rows" ] || return 0
  awk -F'\t' '
    {
      id = $1
      sub(/.*instance_id=/, "", id)
      sub(/,.*/, "", id)
      if (!(id in peak) || $3 + 0 > peak[id] + 0) peak[id] = $3
    }
    END {
      for (id in peak) { printf "%s\t%.1f\n", id, peak[id]; if (peak[id] + 0 > top + 0) top = peak[id] }
      printf "PEAK\t%.1f\n", top + 0
    }' <<< "$rows" | sort
}

#######################################
# GCP: Diagnose a managed instance group that keeps repairing its instances:
# its autohealing configuration, health check, recent errors, per-instance
# state, kernel out-of-memory kills in Cloud Logging, and Ops Agent memory
# use. Read-only; log text is never printed, only counts and timestamps. The
# hint at the end follows fixed rules (memory evidence, else health errors,
# else none) and guesses nothing beyond them.
# Usage: gcl-mig-diagnose <mig> (-r <region> | -z <zone>) [-p <project>] [--since <dur>]
# Arguments:
#   <mig>                 Managed instance group name
# Options:
#   -r, --region <region> Region of a regional group (exactly one of -r and -z)
#   -z, --zone <zone>     Zone of a zonal group
#   -p, --project <id>    Project (default: the active gcloud project)
#   --since <dur>         Window for errors' logs and memory, e.g. 2d, 12h (default: 7d)
#   -h, --help            Show this help menu
# Returns:
#   0 when every source was read, 1 on bad usage or any other failure, 5 if any
#   source was permission denied (the other sections are still printed)
# Outputs:
#   Sections on stdout: configuration, health check, errors (counts and the
#   latest 5), instances, out-of-memory kills per instance, peak memory per
#   instance, and one hint line. Notes about missing sources go to stdout too
#######################################
gcl-mig-diagnose() {
  local mig="" region="" zone="" project="" since="$GCL_MIG_DEFAULT_SINCE"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --region | -z | --zone | -p | --project | --since)
        if [ -z "${2:-}" ]; then
          echo "$GCL_MIG_USAGE" >&2
          return 1
        fi
        case "$1" in
          -r | --region) region="$2" ;;
          -z | --zone) zone="$2" ;;
          -p | --project) project="$2" ;;
          --since) since="$2" ;;
        esac
        shift
        ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *)
        if [ -n "$mig" ]; then
          echo "$GCL_MIG_USAGE" >&2
          return 1
        fi
        mig="$1"
        ;;
    esac
    shift
  done
  if [ -z "$mig" ] || { [ -n "$region" ] && [ -n "$zone" ]; } || { [ -z "$region" ] && [ -z "$zone" ]; }; then
    echo "$GCL_MIG_USAGE" >&2
    return 1
  fi
  local scope="${region:-$zone}" scope_flag="--zone=${zone}"
  [ -n "$region" ] && scope_flag="--region=${region}"
  if [[ ! "$mig" =~ $GCL_MIG_NAME_REGEX || ! "$scope" =~ $GCL_MIG_NAME_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid group name, region or zone.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$project" ] && [[ ! "$project" =~ $GCL_PROJECT_ID_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid project.${C_RESET}" >&2
    return 1
  fi
  local time_filter window_start
  time_filter=$(__mt_gcl_time_filter "$since" "" "") || {
    echo -e "${CB_RED}❌ Invalid --since (use e.g. 6h, 7d).${C_RESET}" >&2
    return 1
  }
  read -r window_start _ < <(__mt_gcl_window "$since" "" "")
  __mt_gcl_preflight || return $?
  [ -n "$project" ] || project=$(gcl-get-project)

  local rc=0 step_rc config hc_url hc_rows="" proto="-" port="-" path="-" delay="-"
  local -a group_args=("$mig" "$scope_flag" "--project=${project}")

  echo "== Configuration: ${mig} =="
  step_rc=0
  config=$(__mt_gcl_mig_read "describing ${mig}" config compute instance-groups managed describe "${group_args[@]}") || step_rc=$?
  rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
  if [ -n "$config" ]; then
    local size template_url update_type machine
    IFS=$'\t' read -r size template_url hc_url delay update_type <<< "$config"
    printf 'targetSize=%s\ttemplate=%s\tinitialDelaySec=%s\tupdatePolicy=%s\n' "$size" "${template_url##*/}" "$delay" "$update_type"
    step_rc=0
    local -a template_args=()
    [ "$template_url" != "-" ] && mapfile -t template_args < <(__mt_gcl_mig_url_scope "$template_url")
    if [ "$template_url" != "-" ]; then
      machine=$(__mt_gcl_mig_read "describing instance template ${template_url##*/}" machine \
        compute instance-templates describe "${template_url##*/}" --project="$project" "${template_args[@]}") || step_rc=$?
      rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
      [ -n "$machine" ] && printf 'machineType=%s\n' "$machine"
    fi
    if [ "$hc_url" = "-" ]; then
      echo "no autohealing health check is configured"
    else
      step_rc=0
      echo "== Health check: ${hc_url##*/} =="
      local -a hc_scope=()
      mapfile -t hc_scope < <(__mt_gcl_mig_url_scope "$hc_url")
      hc_rows=$(__mt_gcl_mig_read "describing health check ${hc_url##*/}" hc compute health-checks describe "${hc_url##*/}" \
        --project="$project" "${hc_scope[@]}") || step_rc=$?
      rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
      if [ -n "$hc_rows" ]; then
        local interval timeout healthy unhealthy
        IFS=$'\t' read -r proto port path interval timeout healthy unhealthy <<< "$hc_rows"
        printf 'protocol=%s\tport=%s\tpath=%s\tinterval=%ss\ttimeout=%ss\thealthy=%s\tunhealthy=%s\n' \
          "$proto" "$port" "$path" "$interval" "$timeout" "$healthy" "$unhealthy"
      fi
    fi
  fi

  echo "== Errors (${since}) =="
  local error_rows error_total=0 count
  step_rc=0
  error_rows=$(__mt_gcl_mig_read "listing errors of ${mig}" errors compute instance-groups managed list-errors "${group_args[@]}" \
    --filter="timestamp>=${window_start}") || step_rc=$?
  rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
  if [ -n "$error_rows" ]; then
    __mt_gcl_mig_tagged C "$error_rows"
    while IFS=$'\t' read -r count _; do
      error_total=$((error_total + count))
    done < <(__mt_gcl_mig_tagged C "$error_rows")
    echo "-- latest ${GCL_MIG_RECENT_ERRORS}:"
    __mt_gcl_mig_tagged R "$error_rows"
  elif [ "$step_rc" -eq 0 ]; then
    echo "no errors recorded in the window"
  fi

  echo "== Instances =="
  local instances ids
  step_rc=0
  instances=$(__mt_gcl_mig_read "listing instances of ${mig}" instances compute instance-groups managed list-instances "${group_args[@]}") || step_rc=$?
  rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
  [ -n "$instances" ] && __mt_gcl_mig_tagged N "$instances"
  ids=$(__mt_gcl_mig_tagged ID "$instances")
  local -a id_list=()
  [ -n "$ids" ] && mapfile -t id_list <<< "$ids"

  local oom_total=0 peak="0"
  echo "== Out-of-memory kills (${since}) =="
  if [ "${#id_list[@]}" -eq 0 ]; then
    echo "no instances to check"
  else
    local oom_filter oom_rows id_clause=""
    local id
    for id in "${id_list[@]}"; do
      id_clause+="${id_clause:+ OR }\"${id}\""
    done
    oom_filter="resource.type=\"gce_instance\" AND resource.labels.instance_id=(${id_clause}) AND \"${GCL_MIG_OOM_TEXT}\" AND ${time_filter}"
    step_rc=0
    oom_rows=$(__mt_gcl_mig_read "reading kernel logs of ${mig}" oom logging read "$oom_filter" \
      --project="$project" --limit="$GCL_MIG_OOM_LOG_LIMIT") || step_rc=$?
    rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
    if [ -n "$oom_rows" ]; then
      printf '%s\n' "$oom_rows"
      while IFS=$'\t' read -r _ count _; do
        oom_total=$((oom_total + count))
      done <<< "$oom_rows"
    elif [ "$step_rc" -eq 0 ]; then
      echo "no kernel OOM lines (requires Ops Agent syslog collection)"
    fi

    echo "== Memory used, daily maximum (${since}) =="
    local memory
    step_rc=0
    memory=$(__mt_gcl_mig_memory "$project" "$since" "${id_list[@]}") || step_rc=$?
    rc=$(__mt_gcl_mig_merge_rc "$rc" "$step_rc")
    if [ -n "$memory" ]; then
      grep -v '^PEAK' <<< "$memory" | sed 's/$/%/'
      peak=$(__mt_gcl_mig_tagged PEAK "$memory")
      peak="${peak:-0}"
    elif [ "$step_rc" -eq 0 ]; then
      echo "Ops Agent memory metrics not found"
    fi
  fi

  echo "== Hint =="
  if [ "$oom_total" -gt 0 ] || awk -v peak="$peak" -v high="$GCL_MIG_MEMORY_HIGH_PCT" 'BEGIN { exit !(peak + 0 >= high + 0) }'; then
    echo "likely memory exhaustion"
  elif [ "$error_total" -gt 0 ]; then
    echo "check health-check ${proto}:${port}${path} and initialDelaySec=${delay}s against the app's start time"
  else
    echo "no repair errors in window"
  fi
  return "$rc"
}
