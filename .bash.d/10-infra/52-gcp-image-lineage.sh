# shellcheck shell=bash
# ------------------------------------------
# GCP: Compute Engine image lineage (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/52-gcp-image-lineage.sh

GCL_IMAGE_LINEAGE_JQ="$HOME/.bash.d/lib/jq/gcl_image_lineage.jq"
GCL_IMAGE_LINEAGE_PROJECT_JQ="$HOME/.bash.d/lib/jq/gcl_image_lineage_project.jq"
GCL_IMAGE_LINEAGE_USAGE="Usage: gcl-image-lineage [-p <project>]... [--all-projects] [--before <YYYY-MM-DD|RFC3339>] [--image <regex>] [--json]"
GCL_IMAGE_LINEAGE_NAME_REGEX='^[a-z]([-a-z0-9]*[a-z0-9])?$'
GCL_IMAGE_LINEAGE_DATE_REGEX='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
GCL_IMAGE_LINEAGE_NOT_FOUND_REGEX='was not found|not found|\b404\b'
GCL_IMAGE_LINEAGE_IMAGE_FIELDS='{name, family, creationTimestamp, deprecated, sourceDisk, sourceImage}'
# "section:gcloud words" -- listed per project into <dir>/<section>.jsonl
GCL_IMAGE_LINEAGE_SECTIONS=(
  "instances:compute instances list"
  "disks:compute disks list"
  "templates:compute instance-templates list"
  "migs:compute instance-groups managed list"
)

#######################################
# GCP: List the VM, disk, template and MIG sections of a project into
# <dir>/<section>.jsonl, one {project, items} line each, keeping only the joined
# fields (metadata such as startup scripts is dropped before anything is saved)
# Arguments:
#   $1 - Project, $2 - Directory
# Returns:
#   0 if every section was read, otherwise the worst code (denial outranks 1)
#######################################
__mt_gcl_image_lineage_collect() {
  local project="$1" dir="$2" rc=0 spec name section_rc
  local -a words
  for spec in "${GCL_IMAGE_LINEAGE_SECTIONS[@]}"; do
    name="${spec%%:*}"
    read -ra words <<< "${spec#*:}"
    section_rc=0
    __mt_gcl_read_filtered "listing ${words[*]} in ${project}" -c --arg section "$name" --arg project "$project" \
      -f "$GCL_IMAGE_LINEAGE_PROJECT_JQ" -- "${words[@]}" --project="$project" >> "${dir}/${name}.jsonl" || section_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")
  done
  return "$rc"
}

#######################################
# GCP: Describe an image, or the newest image of a family, once per run
# Arguments:
#   $1 - Directory, $2 - "image" or "family", $3 - image project, $4 - image or family name
# Returns:
#   0 on success or when the image does not exist, otherwise __mt_gcl_report_failure's result
# Outputs:
#   Appends {ref, status, image} to <dir>/images.jsonl, status being ok, missing, denied or failed
#######################################
__mt_gcl_image_lineage_describe() {
  local dir="$1" kind="$2" project="$3" name="$4" ref marker err_file rc=0 status="ok" data=""
  local -a command=(compute images describe "$name")
  [ "$kind" = family ] && command=(compute images describe-from-family "$name") && ref="projects/${project}/global/images/family/${name}"
  [ "$kind" = family ] || ref="projects/${project}/global/images/${name}"
  marker="${dir}/described.$(printf '%s' "$ref" | cksum | cut -d' ' -f1)"
  [ -e "$marker" ] && return 0
  : > "$marker"
  if [[ ! "$project" =~ $GCL_PROJECT_ID_REGEX ]] || [[ ! "$name" =~ $GCL_IMAGE_LINEAGE_NAME_REGEX ]]; then
    jq -nc --arg ref "$ref" '{ref: $ref, status: "failed"}' >> "${dir}/images.jsonl"
    return 1
  fi
  err_file=$(mktemp) || return 1
  data=$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 gcloud "${command[@]}" --project="$project" --format=json --quiet 2> "$err_file") || rc=$?
  if [ "$rc" -ne 0 ] && grep -qiE "$GCL_IMAGE_LINEAGE_NOT_FOUND_REGEX" "$err_file"; then
    status="missing"
    rc=0
  elif [ "$rc" -ne 0 ]; then
    __mt_gcl_report_failure "describing ${ref}" "$(cat "$err_file")"
    rc=$?
    status="failed"
    [ "$rc" -eq "$GCL_EXIT_DENIED" ] && status="denied"
  fi
  rm -f "$err_file"
  if [ "$status" = ok ]; then
    jq -c --arg ref "$ref" "{ref: \$ref, status: \"ok\", image: ${GCL_IMAGE_LINEAGE_IMAGE_FIELDS}}" <<< "$data" >> "${dir}/images.jsonl" || rc=1
  else
    jq -nc --arg ref "$ref" --arg status "$status" '{ref: $ref, status: $status}' >> "${dir}/images.jsonl"
  fi
  return "$rc"
}

#######################################
# GCP: Run the lineage join
# Arguments:
#   $1 - part (refs|families|rows), $2 - directory, $3 - before epoch or null,
#   $4 - image regex
#######################################
__mt_gcl_image_lineage_join() {
  local part="$1" dir="$2" before="$3" image_re="$4" flags="-nc" now
  [ "$part" = rows ] || flags="-nr"
  now=$(date -u +%s)
  jq "$flags" --arg part "$part" --slurpfile instances "${dir}/instances.jsonl" --slurpfile disks "${dir}/disks.jsonl" \
    --slurpfile templates "${dir}/templates.jsonl" --slurpfile migs "${dir}/migs.jsonl" \
    --slurpfile images "${dir}/images.jsonl" --slurpfile families "${dir}/families.jsonl" \
    --argjson now "$now" --argjson before "$before" --arg image_re "$image_re" -f "$GCL_IMAGE_LINEAGE_JQ"
}

#######################################
# GCP: Describe every image the listings refer to, then the newest image of the
# family of each pinned template image
# Arguments:
#   $1 - Directory, $2 - before epoch or null, $3 - image regex
# Returns:
#   0 if every image was read, otherwise the worst code
#######################################
__mt_gcl_image_lineage_resolve() {
  local dir="$1" before="$2" image_re="$3" rc=0 step_rc kind project name family
  while IFS=$'\t' read -r kind project name; do
    [ -n "$kind" ] || continue
    step_rc=0
    __mt_gcl_image_lineage_describe "$dir" "$kind" "$project" "$name" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done < <(__mt_gcl_image_lineage_join refs "$dir" "$before" "$image_re")
  while IFS=$'\t' read -r project family; do
    [ -n "$project" ] || continue
    step_rc=0
    __mt_gcl_image_lineage_latest "$dir" "$project" "$family" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done < <(__mt_gcl_image_lineage_join families "$dir" "$before" "$image_re")
  return "$rc"
}

#######################################
# GCP: Read the newest image of a family into <dir>/families.jsonl
# Arguments:
#   $1 - Directory, $2 - image project, $3 - family
# Returns:
#   0 on success or when the family has no image, otherwise the failure code
#######################################
__mt_gcl_image_lineage_latest() {
  local dir="$1" project="$2" family="$3" key="${2}/${3}" err_file data rc=0
  [[ "$project" =~ $GCL_PROJECT_ID_REGEX ]] && [[ "$family" =~ $GCL_IMAGE_LINEAGE_NAME_REGEX ]] || return 1
  err_file=$(mktemp) || return 1
  data=$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 gcloud compute images describe-from-family "$family" --project="$project" --format=json --quiet 2> "$err_file") || rc=$?
  if [ "$rc" -eq 0 ]; then
    jq -c --arg key "$key" '{key: $key, status: "ok", latest: {name, creationTimestamp}}' <<< "$data" >> "${dir}/families.jsonl" || rc=1
  elif grep -qiE "$GCL_IMAGE_LINEAGE_NOT_FOUND_REGEX" "$err_file"; then
    jq -nc --arg key "$key" '{key: $key, status: "missing"}' >> "${dir}/families.jsonl"
    rc=0
  else
    __mt_gcl_report_failure "reading the newest image of ${key}" "$(cat "$err_file")"
    rc=$?
    jq -nc --arg key "$key" '{key: $key, status: "failed"}' >> "${dir}/families.jsonl"
  fi
  rm -f "$err_file"
  return "$rc"
}

#######################################
# GCP: Show where every VM and instance template gets its boot image from,
# joining running VMs (their boot disk's source image), instance templates,
# managed instance groups (the current template versions, canaries included) and
# the images themselves (family, creation time, deprecation state, image
# project). Each image is described once, including public and shared ones. An
# image that can't be read is "unknown", never guessed. Flags: BEFORE (image created
# before --before), DEPRECATED, OBSOLETE, DELETED, DRIFT (a managed VM whose image is
# none of the images its MIG's current templates give), NEWER_IN_FAMILY (a template
# pinned to an image when its family has a newer one) and UNRESOLVED. Read-only.
# Usage: gcl-image-lineage [-p <project>]... [--all-projects] [--before <YYYY-MM-DD|RFC3339>] [--image <regex>] [--json]
# Options:
#   -p, --project <id>   Project to read; repeatable (default: the active gcloud project)
#   --all-projects       Every project the account can list (cannot be combined with -p)
#   --before <time>      Flag images created before this date or RFC3339 time
#   --image <regex>      Keep only rows whose image name matches
#   --json               Print a JSON array instead of rows
#   -h, --help           Show this help menu
# Returns:
#   0 if everything was read, 1 on bad usage or a failed read,
#   5 if a read was permission denied (the rest is still printed)
# Outputs:
#   "project<TAB>kind<TAB>location<TAB>name<TAB>mig<TAB>template<TAB>image<TAB>family<TAB>image_project<TAB>age_days<TAB>state<TAB>flags"
#   rows, kind being vm or template; "-" where there is none
#######################################
gcl-image-lineage() {
  local all_projects="" as_json="" before_arg="" image_re=""
  local -a projects=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project | --before | --image)
        if [ -z "${2:-}" ]; then
          echo "$GCL_IMAGE_LINEAGE_USAGE" >&2
          return 1
        fi
        case "$1" in
          -p | --project) [[ " ${projects[*]} " == *" $2 "* ]] || projects+=("$2") ;;
          --before) before_arg="$2" ;;
          *) image_re="$2" ;;
        esac
        shift
        ;;
      --all-projects) all_projects="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_IMAGE_LINEAGE_USAGE" >&2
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
  local before="null"
  if [ -n "$before_arg" ]; then
    [[ "$before_arg" =~ $GCL_IMAGE_LINEAGE_DATE_REGEX ]] && before_arg="${before_arg}T00:00:00Z"
    [[ "$before_arg" =~ $GCL_RFC3339_REGEX ]] && before=$(__mt_gcl_epoch "$before_arg" 2> /dev/null) || before="null"
    [ "$before" != "null" ] || {
      echo -e "${CB_RED}❌ --before must be YYYY-MM-DD or an RFC3339 time.${C_RESET}" >&2
      return 1
    }
  fi
  if ! jq -n --arg re "$image_re" '"" | test($re)' > /dev/null 2>&1; then
    echo -e "${CB_RED}❌ Invalid --image regex.${C_RESET}" >&2
    return 1
  fi
  __mt_gcl_preflight || return $?

  local rc=0 step_rc=0 resolved work_dir
  resolved=$(__mt_gcl_resolve_projects "$all_projects" "${projects[@]}") || step_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  projects=()
  [ -z "$resolved" ] || mapfile -t projects <<< "$resolved"
  work_dir=$(mktemp -d) || return 1
  local file
  for file in instances disks templates migs images families; do
    : > "${work_dir}/${file}.jsonl"
  done
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_image_lineage_collect "$project" "$work_dir" || step_rc=$?
    rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")
  done
  step_rc=0
  __mt_gcl_image_lineage_resolve "$work_dir" "$before" "$image_re" || step_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$step_rc")

  local rows
  rows=$(__mt_gcl_image_lineage_join rows "$work_dir" "$before" "$image_re") || {
    rm -rf "$work_dir"
    return 1
  }
  rm -rf "$work_dir"
  if [ -n "$as_json" ]; then
    jq '.' <<< "$rows" | __mt_strip_control_chars
  else
    jq -r '.[] | [.project, .kind, .location, .name, .mig, .template, .image, .family, .image_project, (.age_days // "-" | tostring), .state, (.flags | if length == 0 then "-" else join(",") end)] | @tsv' <<< "$rows" | __mt_strip_control_chars
  fi
  echo -e "${CB_BLUE}ℹ️  $(jq -r 'length' <<< "$rows") rows, $(jq -r '[.[] | select(.flags | length > 0)] | length' <<< "$rows") flagged.${C_RESET}" >&2
  return "$rc"
}
