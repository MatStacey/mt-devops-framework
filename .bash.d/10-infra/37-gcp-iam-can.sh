# shellcheck shell=bash
# ------------------------------------------
# GCP: Can a Member Do X? (read-only IAM check)
# ------------------------------------------
# ~/.bash.d/10-infra/37-gcp-iam-can.sh

GCL_IAM_CAN_JQ="$HOME/.bash.d/lib/jq/gcl_iam_can.jq"
GCL_IAM_CAN_PERMISSION_REGEX='^[A-Za-z0-9]+(\.[A-Za-z0-9]+)+$'
GCL_IAM_CAN_BUCKET_REGEX='^[a-z0-9][a-z0-9._-]{1,220}[a-z0-9]$'
GCL_IAM_CAN_USAGE="Usage: gcl-iam-can -m <member> --permission <perm>... (--bucket <name> | -p <project>) [--json]"
GCL_IAM_CAN_ANCESTORS_NOTE="Folder and organization policies were not checked (could not read them), nor were deny policies: 'no' means not granted at bucket or project level."
GCL_IAM_CAN_DENY_NOTE="Deny policies were not checked."

#######################################
# GCP: Read one IAM policy into a {scope, bindings} line
# Arguments:
#   $1 - Scope label, $2 - Output file, $3 - What is read (for messages),
#   $4... - gcloud arguments
# Returns:
#   0 on success, otherwise __mt_gcl_read_filtered's result
#######################################
__mt_gcl_iam_can_policy() {
  local scope="$1" out_file="$2" context="$3"
  local -a gcloud_args=("${@:4}")
  __mt_gcl_read_filtered "$context" -c --arg scope "$scope" '{scope: $scope, bindings: (.bindings // [])}' -- "${gcloud_args[@]}" > "$out_file"
}

#######################################
# GCP: Read the permissions of one role, once per run (cached in a file)
# Arguments:
#   $1 - Cache directory, $2 - Role name
# Returns:
#   0 when the role is expanded, otherwise the failing read's result (the role
#   is then recorded as unknown)
#######################################
__mt_gcl_iam_can_role() {
  local cache_dir="$1" role="$2" file rc=0
  file="${cache_dir}/role.$(printf '%s' "$role" | tr -c 'A-Za-z0-9._-' '_').json"
  [ -s "$file" ] && return 0
  local -a scope_flag=()
  local name="$role"
  if [[ "$role" =~ ^projects/([^/]+)/roles/(.+)$ ]]; then
    scope_flag=("--project=${BASH_REMATCH[1]}")
    name="${BASH_REMATCH[2]}"
  elif [[ "$role" =~ ^organizations/([^/]+)/roles/(.+)$ ]]; then
    scope_flag=("--organization=${BASH_REMATCH[1]}")
    name="${BASH_REMATCH[2]}"
  fi
  __mt_gcl_read_filtered "describing role ${role}" -c --arg role "$role" '{($role): (.includedPermissions // [])}' -- \
    iam roles describe "$name" "${scope_flag[@]}" > "$file" || rc=$?
  if [ "$rc" -ne 0 ] || [ ! -s "$file" ]; then
    jq -nc --arg role "$role" '{($role): null}' > "$file"
  fi
  return "$rc"
}

#######################################
# GCP: Say whether one member holds permissions on a bucket or a project: the
# bucket and project IAM policies (and folder/org policies when they can be
# read) are matched against the member, each matching role is expanded to its
# permissions, and the project's viewer/editor/owner convenience members are
# matched against the member's basic roles. Read-only. A group or domain
# binding, or a conditional one, is "possible", never "yes"; a source that can't
# be read gives "unknown", never "no". Group membership is not expanded.
# Usage: gcl-iam-can -m <member> --permission <perm>... (--bucket <name> | -p <project>) [--json]
# Options:
#   -m, --member <member>      Member: an email or <type>:<value> (as gcl-iam-show -m)
#   --permission <perm>        Permission to check, e.g. storage.buckets.get; repeatable
#   --bucket <name>            Check a bucket; its project policy is included
#   -p, --project <id>         The project to check, or with --bucket the bucket's project
#                              (default: looked up from the bucket)
#   --json                     Print a JSON array instead of rows
#   -h, --help                 Show this help menu
# Returns:
#   0 if every permission is granted (yes), even if some read failed (a warning is
#   printed); 1 if any is not or on bad usage; 5 if any is not and a policy or role
#   read was denied (the rest is still printed)
# Outputs:
#   "permission<TAB>status<TAB>role<TAB>scope" rows; status is yes, no, unknown or
#   "possible (via group|domain|condition: <title>|...)"; scope is bucket, project,
#   folder:<id> or org:<id>, "-" when none. Notes about unchecked policies on stderr
#######################################
gcl-iam-can() {
  local member="" project="" bucket="" as_json=""
  local -a permissions=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -m | --member | --permission | --bucket | -p | --project)
        if [ -z "${2:-}" ]; then
          echo "$GCL_IAM_CAN_USAGE" >&2
          return 1
        fi
        case "$1" in
          -m | --member) member="$2" ;;
          --permission) permissions+=("$2") ;;
          --bucket) bucket="$2" ;;
          *) project="$2" ;;
        esac
        shift
        ;;
      --json) as_json="1" ;;
      *)
        echo "$GCL_IAM_CAN_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  if [ -z "$member" ] || [ "${#permissions[@]}" -eq 0 ]; then
    echo "$GCL_IAM_CAN_USAGE" >&2
    return 1
  fi
  member=$(__mt_gcp_normalize_member "$member") || {
    echo -e "${CB_RED}❌ Invalid --member: use an email or <type>:<value>.${C_RESET}" >&2
    return 1
  }
  local permission
  for permission in "${permissions[@]}"; do
    [[ "$permission" =~ $GCL_IAM_CAN_PERMISSION_REGEX ]] || {
      echo -e "${CB_RED}❌ Invalid permission: ${permission}${C_RESET}" >&2
      return 1
    }
  done
  if [ -n "$bucket" ] && [[ ! "$bucket" =~ $GCL_IAM_CAN_BUCKET_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid bucket name.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$project" ] && [[ ! "$project" =~ $GCL_PROJECT_ID_REGEX ]]; then
    echo -e "${CB_RED}❌ Invalid project.${C_RESET}" >&2
    return 1
  fi
  if [ -z "$bucket" ] && [ -z "$project" ]; then
    echo "$GCL_IAM_CAN_USAGE" >&2
    return 1
  fi
  __mt_gcl_preflight || return $?

  local work_dir rc=0 step_rc
  work_dir=$(mktemp -d) || return 1
  local -a denied=() scope_files=()

  if [ -n "$bucket" ]; then
    if [ -z "$project" ]; then
      local project_number
      step_rc=0
      project_number=$(__mt_gcl_read_filtered "describing bucket ${bucket}" -r '.projectNumber // empty' -- \
        storage buckets describe "gs://${bucket}" --raw) || step_rc=$?
      if [ "$step_rc" -eq 0 ] && [ -n "$project_number" ]; then
        project=$(__mt_gcl_read_filtered "resolving project ${project_number}" -r '.projectId // empty' -- projects describe "$project_number") || step_rc=$?
      fi
      [ "$step_rc" -ne 0 ] && rc="$step_rc"
      if [ -z "$project" ]; then
        [ "$rc" -eq 0 ] && rc=1
        denied+=(project)
        echo -e "${CB_YELLOW}⚠️  The bucket's project is unknown (pass -p); the project policy was not read.${C_RESET}" >&2
      fi
    fi
    step_rc=0
    __mt_gcl_iam_can_policy bucket "${work_dir}/scope.bucket.json" "reading the IAM policy of gs://${bucket}" \
      storage buckets get-iam-policy "gs://${bucket}" || step_rc=$?
    if [ "$step_rc" -ne 0 ]; then
      [ "$step_rc" -eq "$GCL_EXIT_DENIED" ] && rc="$GCL_EXIT_DENIED"
      [ "$rc" -eq 0 ] && rc=1
      denied+=(bucket)
    elif [ -s "${work_dir}/scope.bucket.json" ]; then
      scope_files+=("${work_dir}/scope.bucket.json")
    else
      [ "$rc" -eq 0 ] && rc=1
      denied+=(bucket)
    fi
  fi

  if [ -n "$project" ]; then
    step_rc=0
    __mt_gcl_iam_can_policy project "${work_dir}/scope.project.json" "reading the IAM policy of ${project}" \
      projects get-iam-policy "$project" || step_rc=$?
    if [ "$step_rc" -ne 0 ]; then
      [ "$step_rc" -eq "$GCL_EXIT_DENIED" ] && rc="$GCL_EXIT_DENIED"
      [ "$rc" -eq 0 ] && rc=1
      denied+=(project)
    elif [ -s "${work_dir}/scope.project.json" ]; then
      scope_files+=("${work_dir}/scope.project.json")
    else
      [ "$rc" -eq 0 ] && rc=1
      denied+=(project)
    fi

    local ancestors_ok=false
    step_rc=0
    __mt_gcl_read_filtered "reading ancestor policies of ${project}" -c \
      '.[] | select(.type != "project") | {scope: "\(if .type == "organization" then "org" else .type end):\(.id)", bindings: (.policy.bindings // [])}' -- \
      projects get-ancestors-iam-policy "$project" > "${work_dir}/scope.ancestors.json" 2> /dev/null || step_rc=$?
    if [ "$step_rc" -eq 0 ] && [ -s "${work_dir}/scope.ancestors.json" ]; then
      ancestors_ok=true
      scope_files+=("${work_dir}/scope.ancestors.json")
    fi
    [ "$ancestors_ok" = true ] || echo -e "${CB_YELLOW}ℹ️  ${GCL_IAM_CAN_ANCESTORS_NOTE}${C_RESET}" >&2
    [ "$ancestors_ok" = true ] && echo -e "${CB_BLUE}ℹ️  ${GCL_IAM_CAN_DENY_NOTE}${C_RESET}" >&2
  else
    echo -e "${CB_YELLOW}ℹ️  ${GCL_IAM_CAN_ANCESTORS_NOTE}${C_RESET}" >&2
  fi

  local scopes_file="${work_dir}/scopes.json"
  if [ "${#scope_files[@]}" -gt 0 ]; then
    cat "${scope_files[@]}" > "$scopes_file"
  else
    : > "$scopes_file"
  fi
  local matches_file="${work_dir}/matches.json" roles_file="${work_dir}/roles.json"
  jq -nc --arg part matches --arg member "$member" --arg project "${project:--}" --slurpfile scopes "$scopes_file" \
    -f "$GCL_IAM_CAN_JQ" > "$matches_file"

  local role
  while IFS= read -r role; do
    [ -n "$role" ] || continue
    step_rc=0
    __mt_gcl_iam_can_role "$work_dir" "$role" || step_rc=$?
    if [ "$step_rc" -eq "$GCL_EXIT_DENIED" ]; then
      rc="$GCL_EXIT_DENIED"
    elif [ "$step_rc" -ne 0 ] && [ "$rc" -eq 0 ]; then
      rc=1
    fi
  done < <(jq -r '.[].role' "$matches_file" | sort -u)
  cat "${work_dir}"/role.*.json > "$roles_file" 2> /dev/null || : > "$roles_file"

  local permissions_json denied_json answers_file="${work_dir}/answers.json"
  permissions_json=$(printf '%s\n' "${permissions[@]}" | jq -R . | jq -sc '.')
  denied_json=$(printf '%s\n' "${denied[@]}" | jq -R 'select(. != "")' | jq -sc '.')
  jq -nc --arg part answer --slurpfile matches "$matches_file" --slurpfile roles "$roles_file" \
    --argjson permissions "$permissions_json" --argjson denied "$denied_json" -f "$GCL_IAM_CAN_JQ" | jq -sc '.' > "$answers_file"

  if [ -n "$as_json" ]; then
    jq '.[]' "$answers_file" | jq -s '.' | __mt_strip_control_chars
  else
    jq -nr --arg part tsv --slurpfile answers "$answers_file" -f "$GCL_IAM_CAN_JQ" | __mt_strip_control_chars
  fi
  local not_granted
  not_granted=$(jq '[.[] | select(.status != "yes")] | length' "$answers_file")
  rm -rf "$work_dir"
  [ "$not_granted" -eq 0 ] && return 0
  [ "$rc" -eq "$GCL_EXIT_DENIED" ] && return "$GCL_EXIT_DENIED"
  return 1
}
