# shellcheck shell=bash
# ------------------------------------------
# GCP: Secret and Env Var Consumers (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/38-gcp-secret-consumers.sh

GCL_SECRET_CONSUMERS_USAGE="Usage: gcl-secret-consumers <pattern> [-p <project>]... [--accessors] [--json]"
GCL_SECRET_CONSUMERS_JQ="$HOME/.bash.d/lib/jq/gcl_secret_consumers.jq"
GCL_SECRET_CONSUMERS_TSV_JQ='.[] | [.project, .kind, .region, .name, .env_or_mount, .source] | join("\t")'
# "kind|gcloud command". Functions come first: they name the services to skip
GCL_SECRET_CONSUMERS_SOURCES=(
  "function|functions list"
  "run-service|run services list"
  "run-job|run jobs list"
)

#######################################
# GCP: Collect one project's matching consumers
# Arguments:
#   $1 - Project, $2 - Pattern, $3 - File to append {consumers} lines to
# Returns:
#   0 on success, GCL_EXIT_DENIED if anything was denied, otherwise 1. What
#   could be read is still appended
#######################################
__mt_gcl_secret_consumers_collect() {
  local project="$1" pattern="$2" out="$3" number source kind what part mirrors="[]" rc=0 step_rc
  local -a command
  # Secret references may name their project by number
  number=$(gcloud projects describe "$project" --format='value(projectNumber)' --quiet 2> /dev/null)
  [[ "$number" =~ ^[0-9]+$ ]] || number=""

  for source in "${GCL_SECRET_CONSUMERS_SOURCES[@]}"; do
    kind="${source%%|*}"
    read -ra command <<< "${source#*|}"
    what="${source#*|}"
    step_rc=0
    part=$(__mt_gcl_read_filtered "listing ${what% list} in ${project}" \
      -c --arg kind "$kind" --arg project "$project" --arg number "$number" --arg pattern "$pattern" \
      --argjson mirrors "$mirrors" -f "$GCL_SECRET_CONSUMERS_JQ" -- "${command[@]}" --project="$project") || step_rc=$?
    if [ "$step_rc" -ne 0 ] && [ "$rc" -ne "$GCL_EXIT_DENIED" ]; then
      rc="$step_rc"
    fi
    [ -n "$part" ] || continue
    printf '%s\n' "$part" >> "$out"
    [ "$kind" = "function" ] && mirrors=$(jq -c '.mirrors' <<< "$part")
  done
  return "$rc"
}

#######################################
# GCP: Print who holds a role on each secret found
# Arguments:
#   $1 - Consumer rows (JSON array), $2... - Listed projects
# Returns:
#   0 on success, GCL_EXIT_DENIED if anything was denied, otherwise 1
# Outputs:
#   "projects/<p>/secrets/<name><TAB>role<TAB>member" rows; "-" for both when
#   the secret's project was not listed
#######################################
__mt_gcl_secret_consumers_accessors() {
  local rows="$1" owner secret full found rc=0 step_rc
  shift
  local listed=" $* "
  while IFS=$'\t' read -r owner secret; do
    [ -n "$secret" ] || continue
    full="projects/${owner}/secrets/${secret}"
    if [[ "$listed" != *" ${owner} "* ]]; then
      printf '%s\t-\t-\n' "$full"
      echo -e "${CB_YELLOW}⚠️  ${full}: its project was not listed, so its IAM policy was not read.${C_RESET}" >&2
      continue
    fi
    step_rc=0
    found=$(__mt_gcl_read_filtered "reading the IAM policy of ${full}" \
      -r --arg secret "$full" '.bindings[]? | .role as $role | .members[]? | [$secret, $role, .] | join("\t")' \
      -- secrets get-iam-policy "$secret" --project="$owner") || step_rc=$?
    if [ "$step_rc" -ne 0 ] && [ "$rc" -ne "$GCL_EXIT_DENIED" ]; then
      rc="$step_rc"
    fi
    [ -n "$found" ] && printf '%s\n' "$found"
  done < <(jq -r '[.[] | select(.secret) | [.owner, .secret]] | unique[] | join("\t")' <<< "$rows")
  return "$rc"
}

#######################################
# GCP: Find the Cloud Run services and jobs and the Cloud Functions (gen1 and
# gen2) that take a secret or environment variable, across projects. Use it
# before rotating a key. Variable values are never printed or saved.
# Usage: gcl-secret-consumers <pattern> [-p <project>]... [--accessors] [--json]
# Arguments:
#   <pattern>            Text to find, ignoring case, in env var names, secret
#                        names and mount paths
# Options:
#   -p, --project <id>   Project to search; repeatable (default: the active gcloud project)
#   --accessors          Also print who holds a role on each secret found (the
#                        secret's own IAM policy; project-wide grants are not included)
#   --json               Print {"consumers": [...], "accessors": [...]}
#   -h, --help           Show this help menu
# Returns:
#   0 when everything was read (with or without matches), 1 on bad usage or
#   failure, 5 if anything was permission denied. After 1 or 5 an empty
#   result is not an all-clear
# Outputs:
#   "project<TAB>kind<TAB>region<TAB>name<TAB>env_or_mount<TAB>source" rows:
#   kind is run-service, run-job or function; source is PLAIN,
#   secret:<name>:<version> or secret-volume:<name>, with the name as
#   projects/<p>/secrets/<name> when it is another project's. With
#   --accessors, "secret<TAB>role<TAB>member" rows follow
#######################################
gcl-secret-consumers() {
  local pattern="" accessors="" as_json=""
  local -a projects=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -p | --project)
        if [ -z "${2:-}" ]; then
          echo "$GCL_SECRET_CONSUMERS_USAGE" >&2
          return 1
        fi
        [[ " ${projects[*]} " == *" $2 "* ]] || projects+=("$2")
        shift
        ;;
      --accessors) accessors="1" ;;
      --json) as_json="1" ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *)
        if [ -n "$pattern" ] || [ -z "$1" ]; then
          echo "$GCL_SECRET_CONSUMERS_USAGE" >&2
          return 1
        fi
        pattern="$1"
        ;;
    esac
    shift
  done
  if [ -z "$pattern" ]; then
    echo "$GCL_SECRET_CONSUMERS_USAGE" >&2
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
  [ "${#projects[@]}" -gt 0 ] || projects=("$(gcl-get-project)")

  local out rows granted="" rc=0 step_rc
  out=$(mktemp) || return 1
  for project in "${projects[@]}"; do
    step_rc=0
    __mt_gcl_secret_consumers_collect "$project" "$pattern" "$out" || step_rc=$?
    if [ "$step_rc" -ne 0 ] && [ "$rc" -ne "$GCL_EXIT_DENIED" ]; then
      rc="$step_rc"
    fi
  done
  rows=$(jq -cs '[.[].consumers[]] | unique | sort_by([.project, .kind, .region, .name, .env_or_mount])' "$out")
  rm -f "$out"

  if [ -n "$accessors" ]; then
    step_rc=0
    granted=$(__mt_gcl_secret_consumers_accessors "$rows" "${projects[@]}") || step_rc=$?
    if [ "$step_rc" -ne 0 ] && [ "$rc" -ne "$GCL_EXIT_DENIED" ]; then
      rc="$step_rc"
    fi
  fi

  if [ -n "$as_json" ]; then
    jq -n --argjson rows "$rows" --arg granted "$granted" '{
      consumers: [$rows[] | del(.secret, .owner)],
      accessors: [$granted | split("\n")[] | select(. != "") | split("\t") | {secret: .[0], role: .[1], member: .[2]}]
    }'
  else
    jq -r "$GCL_SECRET_CONSUMERS_TSV_JQ" <<< "$rows"
    [ -n "$granted" ] && printf '%s\n' "$granted"
  fi
  local summary
  summary="$(jq 'length' <<< "$rows") match(es) in ${#projects[@]} project(s)"
  [ "$rc" -ne 0 ] && summary+="; INCOMPLETE, something could not be read"
  echo "$summary" >&2
  return "$rc"
}
