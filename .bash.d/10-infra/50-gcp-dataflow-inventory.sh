# shellcheck shell=bash
# ------------------------------------------
# GCP: Dataflow job inventory (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/50-gcp-dataflow-inventory.sh

GCL_DATAFLOW_INVENTORY_JQ="$HOME/.bash.d/lib/jq/gcl_dataflow_inventory.jq"
GCL_DATAFLOW_INVENTORY_LIMIT=1000
GCL_DATAFLOW_INVENTORY_JOB_ASSET_TYPE="dataflow.googleapis.com/Job"
GCL_DATAFLOW_INVENTORY_INSTANCE_ASSET_TYPE="compute.googleapis.com/Instance"
GCL_DATAFLOW_INVENTORY_ASSET_READ_MASK="name,assetType,project,location,labels,additionalAttributes,versionedResources"
GCL_DATAFLOW_INVENTORY_USAGE="Usage: gcl-dataflow-inventory [-p <project>]... [--all-projects] [--json]"

#######################################
# GCP: Run one Dataflow-inventory read and append its lines to a file
# Arguments:
#   $1 - What is being read, $2 - jq part, $3 - project, $4 - output file,
#   $5... - gcloud arguments
# Returns:
#   0 on success, otherwise __mt_gcl_read_filtered's result
#######################################
__mt_gcl_dataflow_inventory_read() {
  local context="$1" part="$2" project="$3" out_file="$4"
  shift 4
  __mt_gcl_read_filtered "$context" -c --arg part "$part" --arg project "$project" -f "$GCL_DATAFLOW_INVENTORY_JQ" -- "$@" >> "$out_file"
}

#######################################
# GCP: List active Dataflow jobs in every region of a project and read their
# runtime details from Cloud Asset Inventory
# Arguments:
#   $1 - Project, $2 - Jobs file, $3 - Assets file
# Returns:
#   0 if every read succeeded, otherwise the merged failure code
#######################################
__mt_gcl_dataflow_inventory_project() {
  local project="$1" jobs_file="$2" assets_file="$3" rc=0 step_rc
  step_rc=0
  __mt_gcl_dataflow_inventory_read "listing Dataflow jobs in ${project}" job-list "$project" "$jobs_file" \
    dataflow jobs list --project="$project" --status=active --limit="$GCL_DATAFLOW_INVENTORY_LIMIT" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  step_rc=0
  __mt_gcl_dataflow_inventory_read "reading Dataflow job assets of ${project}" job-asset "$project" "$assets_file" \
    asset search-all-resources --scope="projects/${project}" --asset-types="$GCL_DATAFLOW_INVENTORY_JOB_ASSET_TYPE" \
    --read-mask="$GCL_DATAFLOW_INVENTORY_ASSET_READ_MASK" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  step_rc=0
  __mt_gcl_dataflow_inventory_read "reading worker VM assets of ${project}" instance-asset "$project" "$assets_file" \
    asset search-all-resources --scope="projects/${project}" --asset-types="$GCL_DATAFLOW_INVENTORY_INSTANCE_ASSET_TYPE" \
    --query="labels.${GCL_DATAFLOW_LABEL_JOB_ID}:*" --read-mask="$GCL_DATAFLOW_INVENTORY_ASSET_READ_MASK" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  return "$rc"
}

#######################################
# GCP: Inventory the active Dataflow jobs of one or more projects, across every
# region, without dataflow.jobs.get: jobs come from one `dataflow jobs list`
# per project, and the SDK, Java/Python version, runner and worker machine
# types from Cloud Asset Inventory (which also lists Prime workers). Asset
# Inventory lags real time by a few minutes. A field that can't be read is
# "unknown"; a job with no worker VM asset has "none". A job name that is
# active in more than one region of a project is noted on stderr.
# Usage: gcl-dataflow-inventory [-p <project>]... [--all-projects] [--json]
# Options:
#   -p, --project <id>   Project to inventory; repeatable (default: the active gcloud project)
#   --all-projects       Every project the account can list (cannot be combined with -p)
#   --json               Print a JSON array instead of rows
#   -h, --help           Show this help menu
# Returns:
#   0 if every read succeeded, 1 on bad usage or a failed or partial read,
#   5 if a read was permission denied (the other projects are still printed)
# Outputs:
#   "project<TAB>region<TAB>name<TAB>id<TAB>type<TAB>sdk<TAB>runtime<TAB>runner<TAB>machine_types<TAB>workers"
#   rows, runtime being java:<version> or python:<version>, machine_types like n2-standard-4×3
#######################################
gcl-dataflow-inventory() {
  local all_projects="" as_json=""
  local -a projects=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project)
        if [ -z "${2:-}" ]; then
          echo "$GCL_DATAFLOW_INVENTORY_USAGE" >&2
          return 1
        fi
        projects+=("$2")
        shift
        ;;
      --all-projects) all_projects="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_DATAFLOW_INVENTORY_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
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

  local rc=0 step_rc=0 work_dir
  if [ -n "$all_projects" ]; then
    mapfile -t projects < <(__mt_gcl_read_filtered "listing projects" -r '.[].projectId' -- projects list) || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  fi
  [ "${#projects[@]}" -gt 0 ] || [ -n "$all_projects" ] || projects=("$(gcl-get-project)")
  work_dir=$(mktemp -d) || return 1
  : > "${work_dir}/jobs.jsonl"
  : > "${work_dir}/assets.jsonl"
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_dataflow_inventory_project "$project" "${work_dir}/jobs.jsonl" "${work_dir}/assets.jsonl" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done

  __mt_gcl_dataflow_inventory_report "$work_dir" "$as_json"
  rm -rf "$work_dir"
  return "$rc"
}

#######################################
# GCP: Print the inventory rows and the duplicate-region note
# Arguments:
#   $1 - Work directory, $2 - json flag
# Outputs:
#   Rows on stdout; the note on stderr
#######################################
__mt_gcl_dataflow_inventory_report() {
  local work_dir="$1" as_json="$2" rows duplicates
  local -a join_args=(-n --slurpfile jobs "${work_dir}/jobs.jsonl" --slurpfile assets "${work_dir}/assets.jsonl" -f "$GCL_DATAFLOW_INVENTORY_JQ")
  rows=$(jq -c --arg part rows "${join_args[@]}") || return 1
  if [ -n "$as_json" ]; then
    jq '.' <<< "$rows" | __mt_strip_control_chars
  else
    jq -r '.[] | [.project, .region, .name, .id, .type, .sdk, .runtime, .runner, .machine_types, .workers] | @tsv' <<< "$rows" | __mt_strip_control_chars
  fi
  duplicates=$(jq -r --arg part duplicates "${join_args[@]}" | __mt_strip_control_chars)
  [ -z "$duplicates" ] || echo -e "${CB_YELLOW}⚠️  Active in more than one region (a moved job may have left an orphan):${C_RESET}\n${duplicates}" >&2
}
