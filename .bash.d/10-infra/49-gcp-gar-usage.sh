# shellcheck shell=bash
# ------------------------------------------
# GCP: Artifact Registry image usage (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/49-gcp-gar-usage.sh

GCL_GAR_USAGE_REFS_JQ="$HOME/.bash.d/lib/jq/gcl_gar_refs.jq"
GCL_GAR_USAGE_JOIN_JQ="$HOME/.bash.d/lib/jq/gcl_gar_usage.jq"
GCL_GAR_USAGE_MAX_USERS=5
GCL_GAR_USAGE_MAX_INDEX_DEPTH=5
GCL_GAR_USAGE_INDEX_MEDIA_TYPES='["application/vnd.oci.image.index.v1+json","application/vnd.docker.distribution.manifest.list.v2+json"]'
GCL_GAR_USAGE_MANIFEST_ACCEPT="application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json"
GCL_GAR_USAGE_HOST_REGEX='^[a-z0-9-]+-docker\.pkg\.dev$'
GCL_GAR_USAGE_LOCATION_REGEX='^[a-z0-9-]+$'
GCL_GAR_USAGE_REPOSITORY_REGEX='^[a-z0-9][a-z0-9-]*$'
GCL_GAR_USAGE_IMAGE_PATH_REGEX='^[a-z0-9._/-]+$'
GCL_GAR_USAGE_DIGEST_REGEX='^sha256:[a-f0-9]{64}$'
GCL_GAR_USAGE_NO_APP_REGEX='does not contain an App Engine application'
GCL_GAR_USAGE_USAGE="Usage: gcl-gar-usage [-p <project>]... [--all-projects] [--consumer-project <id>]... [--unused-only] [--json]"
GCL_GAR_USAGE_UNCHECKED_NOTE="Not checked for references: GKE workloads, Cloud Batch, Dataflow, and projects that were not listed."
GCL_GAR_USAGE_LISTED_SOURCES=(
  "run-service|run services list"
  "run-job|run jobs list"
  "function|functions list --v2"
  "instance-template|compute instance-templates list"
  "instance|compute instances list"
)

#######################################
# GCP: Keep the more serious of two return codes (permission denial, then any failure)
# Arguments:
#   $1 - Current code, $2 - New code
# Outputs:
#   The code to keep
#######################################
__mt_gcl_gar_merge_rc() {
  if [ "$2" -eq 0 ]; then
    echo "$1"
  elif [ "$1" -eq "$GCL_EXIT_DENIED" ]; then
    echo "$1"
  else
    echo "$2"
  fi
}

#######################################
# GCP: Append the Docker images of every Artifact Registry repository in a project
# Arguments:
#   $1 - Project, $2 - Output file (one JSON image per line)
# Returns:
#   0 on success, otherwise the merged failure code (images already read are kept)
#######################################
__mt_gcl_gar_inventory() {
  local project="$1" out_file="$2" rc=0 step_rc repo_names name location repo
  step_rc=0
  repo_names=$(__mt_gcl_read_filtered "listing Artifact Registry repositories in ${project}" -r '.[] | select(.format == "DOCKER") | .name' -- \
    artifacts repositories list --project="$project") || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    IFS=/ read -r _ _ _ location _ repo <<< "$name"
    if [[ ! "$location" =~ $GCL_GAR_USAGE_LOCATION_REGEX ]] || [[ ! "$repo" =~ $GCL_GAR_USAGE_REPOSITORY_REGEX ]]; then
      continue
    fi
    step_rc=0
    __mt_gcl_read_filtered "listing images in ${location}/${repo} of ${project}" -c \
      '.[] | {package, digest: .version, tags: (.tags // [] | if type == "array" then . else [] end), uploaded: .createTime, media: (.metadata.mediaType // "")}' -- \
      artifacts docker images list "${location}-docker.pkg.dev/${project}/${repo}" --include-tags >> "$out_file" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done <<< "$repo_names"
  return "$rc"
}

#######################################
# GCP: Append the App Engine flexible images of a project; a project with no
# App Engine application has none
# Arguments:
#   $1 - Project, $2 - Output file
# Returns:
#   0 on success, otherwise __mt_gcl_report_failure's result
#######################################
__mt_gcl_gar_app_versions() {
  local project="$1" out_file="$2" err_file rc=0
  err_file=$(mktemp) || return 1
  (
    set -o pipefail
    CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 gcloud app versions list --project="$project" --billing-project="$project" --format=json --quiet 2> "$err_file" |
      jq -c --arg source app-version --arg project "$project" -f "$GCL_GAR_USAGE_REFS_JQ" >> "$out_file" 2> /dev/null
  ) || rc=$?
  if [ "$rc" -ne 0 ] && grep -qE "$GCL_API_DISABLED_REGEX|$GCL_GAR_USAGE_NO_APP_REGEX" "$err_file"; then
    rc=0
  elif [ "$rc" -ne 0 ]; then
    __mt_gcl_report_failure "reading App Engine versions in ${project}" "$(cat "$err_file")"
    rc=$?
  fi
  rm -f "$err_file"
  return "$rc"
}

#######################################
# GCP: Append the Cloud Run revisions of a project, one explicit region at a
# time: the regions are those of its services already read into the output file
# Arguments:
#   $1 - Project, $2 - Output file holding the project's run-service rows
# Returns:
#   0 if every region was read, otherwise the merged failure code
#######################################
__mt_gcl_gar_revisions() {
  local project="$1" out_file="$2" rc=0 step_rc region
  local -a regions
  mapfile -t regions < <(jq -r --arg project "$project" 'select(.project == $project and .kind == "run-service" and .location != "-") | .location' "$out_file" | sort -u)
  for region in "${regions[@]}"; do
    [[ "$region" =~ $GCL_GAR_USAGE_LOCATION_REGEX ]] || continue
    step_rc=0
    __mt_gcl_read_filtered "reading run-revision in ${region} of ${project}" -c --arg source run-revision --arg project "$project" -f "$GCL_GAR_USAGE_REFS_JQ" -- \
      run revisions list --project="$project" --region="$region" >> "$out_file" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done
  return "$rc"
}

#######################################
# GCP: Append every image reference of a project's deployed workloads
# Arguments:
#   $1 - Project, $2 - Output file (one JSON reference per line)
# Returns:
#   0 if every source was read, otherwise the merged failure code
#######################################
__mt_gcl_gar_references() {
  local project="$1" out_file="$2" rc=0 step_rc entry source command
  local -a command_words
  for entry in "${GCL_GAR_USAGE_LISTED_SOURCES[@]}"; do
    source="${entry%%|*}"
    command="${entry#*|}"
    read -r -a command_words <<< "$command"
    step_rc=0
    __mt_gcl_read_filtered "reading ${source} in ${project}" -c --arg source "$source" --arg project "$project" -f "$GCL_GAR_USAGE_REFS_JQ" -- \
      "${command_words[@]}" --project="$project" >> "$out_file" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done
  step_rc=0
  __mt_gcl_gar_revisions "$project" "$out_file" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  step_rc=0
  __mt_gcl_gar_app_versions "$project" "$out_file" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  return "$rc"
}

#######################################
# GCP: Read the child manifests of every referenced image index (and of their
# own index children) into an edge file
# Arguments:
#   $1 - Work directory holding images.jsonl and refs.jsonl, $2 - Edge file
# Returns:
#   0 if every manifest was read, otherwise the merged failure code
#######################################
__mt_gcl_gar_index_children() {
  local work_dir="$1" edges_file="$2" rc=0 step_rc depth pending package digest host project repo image manifest
  : > "$edges_file"
  for ((depth = 0; depth < GCL_GAR_USAGE_MAX_INDEX_DEPTH; depth++)); do
    pending=$(__mt_gcl_gar_join pending "$work_dir" "$edges_file") || return 1
    [ -n "$pending" ] || return "$rc"
    while IFS=$'\t' read -r package digest; do
      IFS=/ read -r host project repo _ <<< "$package"
      image="${package#"${host}/${project}/${repo}/"}"
      if [[ ! "$host" =~ $GCL_GAR_USAGE_HOST_REGEX ]] || [[ ! "$digest" =~ $GCL_GAR_USAGE_DIGEST_REGEX ]] || [[ ! "$image" =~ $GCL_GAR_USAGE_IMAGE_PATH_REGEX ]]; then
        rc=$(__mt_gcl_gar_merge_rc "$rc" 1)
        jq -nc --arg package "$package" --arg parent "$digest" '{package: $package, parent: $parent, fetched: true}' >> "$edges_file"
        continue
      fi
      step_rc=0
      manifest=$(__mt_gcl_rest "reading the manifest of ${package}@${digest}" GET \
        "https://${host}/v2/${project}/${repo}/${image}/manifests/${digest}" "" -H "Accept: ${GCL_GAR_USAGE_MANIFEST_ACCEPT}") || step_rc=$?
      rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
      jq -nc --arg package "$package" --arg parent "$digest" '{package: $package, parent: $parent, fetched: true}' >> "$edges_file"
      [ "$step_rc" -eq 0 ] || continue
      jq -c --arg package "$package" --arg parent "$digest" '.manifests[]? | {package: $package, parent: $parent, child: .digest}' <<< "$manifest" >> "$edges_file" 2> /dev/null || true
    done <<< "$pending"
  done
  return "$rc"
}

#######################################
# GCP: Run the usage join over the collected files
# Arguments:
#   $1 - part (pending|rows), $2 - Work directory, $3 - Edge file
# Outputs:
#   The join's output
#######################################
__mt_gcl_gar_join() {
  local part="$1" work_dir="$2" edges_file="$3" flags="-nc"
  [ "$part" = pending ] && flags="-nr"
  jq "$flags" --arg part "$part" \
    --slurpfile images "${work_dir}/images.jsonl" --slurpfile refs "${work_dir}/refs.jsonl" --slurpfile edges "$edges_file" \
    --argjson incomplete "$(cat "${work_dir}/incomplete")" --argjson max_users "$GCL_GAR_USAGE_MAX_USERS" \
    --argjson index_media "$GCL_GAR_USAGE_INDEX_MEDIA_TYPES" -f "$GCL_GAR_USAGE_JOIN_JQ"
}

#######################################
# GCP: Say which Artifact Registry Docker images are used by deployed
# workloads and which are not, across projects. Read-only: nothing is deleted.
# Images are matched to references by digest, or by tag resolved to its digest.
# The child images of a referenced image index count as in use. References are
# read from Cloud Run services, revisions and jobs, Cloud Functions gen2, App
# Engine flexible versions, instance templates and VM container declarations.
# A source that can't be read makes every image without a reference "unknown".
# Usage: gcl-gar-usage [-p <project>]... [--all-projects] [--consumer-project <id>]... [--unused-only] [--json]
# Options:
#   -p, --project <id>          Project whose repositories are listed and whose workloads are
#                               read; repeatable (default: the active gcloud project)
#   --all-projects              Use every project the account can list (cannot be combined with -p)
#   --consumer-project <id>     Read workloads of this project too, without listing its
#                               repositories; repeatable
#   --unused-only               Print only images with status "unreferenced"
#   --json                      Print a JSON array instead of rows
#   -h, --help                  Show this help menu
# Returns:
#   0 if every source was read, 1 on bad usage or a failed or partial read,
#   5 if a source was permission denied (unreferenced images are then "unknown")
# Outputs:
#   "image<TAB>digest<TAB>tags<TAB>uploaded<TAB>status<TAB>users" rows; status is
#   "in-use (<n> refs, <kinds>[, <n> cross-project][, via index])", unreferenced or
#   unknown. Counts and the unchecked sources are on stderr
#######################################
gcl-gar-usage() {
  local all_projects="" unused_only="" as_json=""
  local -a projects=() consumers=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project | --consumer-project)
        if [ -z "${2:-}" ]; then
          echo "$GCL_GAR_USAGE_USAGE" >&2
          return 1
        fi
        if [ "$1" = "--consumer-project" ]; then
          consumers+=("$2")
        else
          projects+=("$2")
        fi
        shift
        ;;
      --all-projects) all_projects="1" ;;
      --unused-only) unused_only="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_GAR_USAGE_USAGE" >&2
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
  for project in "${projects[@]}" "${consumers[@]}"; do
    [[ "$project" =~ $GCL_PROJECT_ID_REGEX ]] || {
      echo -e "${CB_RED}❌ Invalid project.${C_RESET}" >&2
      return 1
    }
  done
  __mt_gcl_preflight || return $?

  local rc=0 step_rc=0
  if [ -n "$all_projects" ]; then
    mapfile -t projects < <(__mt_gcl_read_filtered "listing projects" -r '.[].projectId' -- projects list) || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  fi
  [ "${#projects[@]}" -gt 0 ] || [ -n "$all_projects" ] || projects=("$(gcl-get-project)")
  local -a scanned=("${projects[@]}")
  for project in "${consumers[@]}"; do
    [[ " ${scanned[*]} " == *" ${project} "* ]] || scanned+=("$project")
  done

  local work_dir
  work_dir=$(mktemp -d) || return 1
  : > "${work_dir}/images.jsonl"
  : > "${work_dir}/refs.jsonl"
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_gar_inventory "$project" "${work_dir}/images.jsonl" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done
  for project in "${scanned[@]}"; do
    step_rc=0
    __mt_gcl_gar_references "$project" "${work_dir}/refs.jsonl" || step_rc=$?
    rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  done
  step_rc=0
  echo false > "${work_dir}/incomplete"
  __mt_gcl_gar_index_children "$work_dir" "${work_dir}/edges.jsonl" || step_rc=$?
  rc=$(__mt_gcl_gar_merge_rc "$rc" "$step_rc")
  [ "$rc" -eq 0 ] || echo true > "${work_dir}/incomplete"

  __mt_gcl_gar_report "$work_dir" "$unused_only" "$as_json" "$rc" "${#scanned[@]}"
  rm -rf "$work_dir"
  return "$rc"
}

#######################################
# GCP: Print the usage rows, the summary counts and the notes
# Arguments:
#   $1 - Work directory, $2 - unused-only flag, $3 - json flag, $4 - read result
#   code, $5 - number of projects read
# Outputs:
#   Rows on stdout; counts and notes on stderr
#######################################
__mt_gcl_gar_report() {
  local work_dir="$1" unused_only="$2" as_json="$3" rc="$4" project_count="$5" rows all_rows summary
  all_rows=$(__mt_gcl_gar_join rows "$work_dir" "${work_dir}/edges.jsonl") || return 1
  rows="$all_rows"
  [ -n "$unused_only" ] && rows=$(jq -c 'map(select(.status == "unreferenced"))' <<< "$all_rows")
  if [ -n "$as_json" ]; then
    jq '.' <<< "$rows" | __mt_strip_control_chars
  else
    jq -r '.[] | [.package, .digest, (.tags | join(",")), .uploaded,
      (if .status == "in-use" then "in-use (\(.refs) refs, \(.kinds | join("+"))\(if .cross_project_refs > 0 then ", \(.cross_project_refs) cross-project" else "" end)\(if .via_index then ", via index" else "" end))" else .status end),
      (.users | join(","))] | @tsv' <<< "$rows" | __mt_strip_control_chars
  fi
  summary=$(jq -r 'group_by(.status) | map("\(length) \(.[0].status)") | join(", ")' <<< "$all_rows")
  echo -e "${CB_BLUE}ℹ️  Images: ${summary:-none}. References read in ${project_count} project(s). ${GCL_GAR_USAGE_UNCHECKED_NOTE}${C_RESET}" >&2
  if [ "$rc" -ne 0 ]; then
    echo -e "${CB_YELLOW}⚠️  A source could not be read: images without a reference are \"unknown\", not unreferenced.${C_RESET}" >&2
  fi
}
