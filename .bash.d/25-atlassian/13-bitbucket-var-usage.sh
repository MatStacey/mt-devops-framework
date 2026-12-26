# shellcheck shell=bash
# ------------------------------------------
# Version Control: Bitbucket variable usage across branches
# ------------------------------------------
# ~/.bash.d/25-atlassian/13-bitbucket-var-usage.sh

BITBUCKET_VAR_USAGE_JQ="$HOME/.bash.d/lib/jq/bb_var_usage.jq"
BITBUCKET_VAR_USAGE_USAGE="Usage: bb-var-usage [-r <workspace/repo>] [--branch-glob <glob>] [--max-branches <n>] [--no-fetch] [--json]"
BITBUCKET_VAR_USAGE_MAX_BRANCHES=50
BITBUCKET_VAR_USAGE_MAX_BRANCHES_LIMIT=500
BITBUCKET_VAR_USAGE_FIELDS="next,values.key"
BITBUCKET_VAR_USAGE_GREP_FLAGS=(-I -h -o -w -F) # whole-word (letters, digits, _), fixed-string, text files only
BITBUCKET_VAR_USAGE_NAME_REGEX='^[A-Za-z_][A-Za-z0-9_]*$'
BITBUCKET_VAR_USAGE_GLOB_REGEX='^[A-Za-z0-9._/@+*?[:space:]-]+$'
BITBUCKET_VAR_USAGE_REMOTE="origin"
BITBUCKET_VAR_USAGE_SCOPE_REPOSITORY="repository"
BITBUCKET_VAR_USAGE_SCOPE_ENV_PREFIX="env:"
BITBUCKET_VAR_USAGE_CLASS_DEFAULT="default-branch"
BITBUCKET_VAR_USAGE_CLASS_OTHER="other-branches"
BITBUCKET_VAR_USAGE_CLASS_UNUSED="unused"
BITBUCKET_VAR_USAGE_STATE_NO_PIPELINES="no-pipelines"
BITBUCKET_VAR_USAGE_EXIT_DENIED=5

#######################################
# Bitbucket: Read one Bitbucket collection or object into a file, telling a
# denied read (403) and a missing one (404) apart from other failures
# Arguments:
#   $1 - Output file, $2 - What is being read, $3 - collect|get, $4 - API path,
#   $5 - Optional "allow-missing": return 2 silently on 404 instead of failing
# Returns:
#   0 on success, BITBUCKET_VAR_USAGE_EXIT_DENIED on 403, 2 on 404 with allow-missing,
#   otherwise 1 (404 without allow-missing) or mt-http's code
#######################################
__mt_bb_var_usage_read() {
  local out_file="$1" context="$2" mode="$3" path="$4" allow_missing="${5:-}" rc=0 err_file
  err_file="${out_file}.err"
  if [ "$mode" = "collect" ]; then
    __mt_bb_collect "$path" > "$out_file" 2> "$err_file" || rc=$?
  else
    __mt_bb_api "$path" --raw > "$out_file" 2> "$err_file" || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    if grep -q "HTTP 403" "$err_file"; then
      printf '%b🚫 Permission denied reading %s.%b\n' "$CB_RED" "$context" "$C_RESET" >&2
      rc="$BITBUCKET_VAR_USAGE_EXIT_DENIED"
    elif grep -q "HTTP 404" "$err_file"; then
      if [ "$allow_missing" = allow-missing ]; then
        rc=2
      else
        printf '%b🚨 Not found: %s.%b\n' "$CB_RED" "$context" "$C_RESET" >&2
        rc=1
      fi
    else
      __mt_strip_control_chars < "$err_file" >&2
      printf '%b🚨 Could not read %s.%b\n' "$CB_RED" "$context" "$C_RESET" >&2
    fi
  fi
  rm -f "$err_file"
  return "$rc"
}

#######################################
# Bitbucket: Keep the more serious of two return codes (denial, then any failure)
# Arguments:
#   $1 - Current code, $2 - New code
# Outputs:
#   The code to keep
#######################################
__mt_bb_var_usage_merge_rc() {
  if [ "$1" -eq "$BITBUCKET_VAR_USAGE_EXIT_DENIED" ] || [ "$2" -eq "$BITBUCKET_VAR_USAGE_EXIT_DENIED" ]; then
    echo "$BITBUCKET_VAR_USAGE_EXIT_DENIED"
  elif [ "$1" -ne 0 ]; then
    echo "$1"
  else
    echo "$2"
  fi
}

#######################################
# Bitbucket: Append the variable names of one scope to <dir>/variables.jsonl
# Arguments:
#   $1 - Directory, $2 - Scope label, $3 - API path of the variables
# Returns:
#   0 on success, otherwise __mt_bb_var_usage_read's code
#######################################
__mt_bb_var_usage_names() {
  local dir="$1" scope="$2" path="$3" raw rc=0 name
  raw="${dir}/raw.json"
  __mt_bb_var_usage_read "$raw" "the variables of ${scope}" collect "${path}?fields=${BITBUCKET_VAR_USAGE_FIELDS}" || rc=$?
  [ "$rc" -eq 0 ] || {
    rm -f "$raw"
    return "$rc"
  }
  while IFS= read -r name; do
    [[ "$name" =~ $BITBUCKET_VAR_USAGE_NAME_REGEX ]] || continue
    jq -nc --arg scope "$scope" --arg name "$name" '{scope: $scope, name: $name}' >> "${dir}/variables.jsonl"
  done < <(jq -r --arg part keys -f "$BITBUCKET_VAR_USAGE_JQ" "$raw")
  rm -f "$raw"
}

#######################################
# Bitbucket: Record which of the names each remote branch mentions, with
# git grep on origin/<branch> (no working tree is touched)
# Arguments:
#   $1 - Directory (holding names.txt), $2 - Branch name
# Outputs:
#   Appends {branch, name} lines to <dir>/reads.jsonl
#######################################
__mt_bb_var_usage_scan_branch() {
  local dir="$1" branch="$2" name
  while IFS= read -r name; do
    jq -nc --arg branch "$branch" --arg name "$name" '{branch: $branch, name: $name}' >> "${dir}/reads.jsonl"
  done < <(git grep "${BITBUCKET_VAR_USAGE_GREP_FLAGS[@]}" -f "${dir}/names.txt" "${BITBUCKET_VAR_USAGE_REMOTE}/${branch}" -- 2> /dev/null | sort -u)
}

#######################################
# Bitbucket: Print the single placeholder row for a repository without Pipelines
# Arguments:
#   $1 - Non-empty for JSON output, $2 - State name
# Outputs:
#   The row (or JSON array) on stdout
#######################################
__mt_bb_var_usage_print_state() {
  local rows
  rows=$(jq -nc --arg part state --arg state "$2" -f "$BITBUCKET_VAR_USAGE_JQ")
  __mt_bb_var_usage_print "$1" "$rows"
}

#######################################
# Bitbucket: Print classified rows as TSV or JSON
# Arguments:
#   $1 - Non-empty for JSON output, $2 - Rows JSON array
# Outputs:
#   Rows on stdout, control characters stripped
#######################################
__mt_bb_var_usage_print() {
  if [ -n "$1" ]; then
    jq '.' <<< "$2" | __mt_strip_control_chars
  else
    jq -r --arg part tsv -f "$BITBUCKET_VAR_USAGE_JQ" <<< "$2" | __mt_strip_control_chars
  fi
}

#######################################
# Bitbucket: Append the variable names of every deployment environment
# Arguments:
#   $1 - Directory, $2 - workspace/repo
# Returns:
#   0 on success, otherwise the most serious failing code
#######################################
__mt_bb_var_usage_environments() {
  local dir="$1" repo="$2" rc=0 step_rc uuid env_name
  local list_file="${dir}/environments.json"
  __mt_bb_var_usage_read "$list_file" "the environments of ${repo}" collect "repositories/${repo}/environments/" || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -f "$list_file"
    return "$rc"
  fi
  while IFS=$'\t' read -r uuid env_name; do
    step_rc=0
    __mt_bb_var_usage_names "$dir" "${BITBUCKET_VAR_USAGE_SCOPE_ENV_PREFIX}${env_name}" \
      "repositories/${repo}/deployments_config/environments/$(__mt_bb_encode_uuid "$uuid")/variables" || step_rc=$?
    rc=$(__mt_bb_var_usage_merge_rc "$rc" "$step_rc")
  done < <(jq -r --arg part environments -f "$BITBUCKET_VAR_USAGE_JQ" "$list_file" | __mt_strip_control_chars)
  rm -f "$list_file"
  return "$rc"
}

#######################################
# Bitbucket: Print the default branch name of a repository
# Arguments:
#   $1 - Directory, $2 - workspace/repo
# Outputs:
#   The branch name
# Returns:
#   0 on success, otherwise __mt_bb_var_usage_read's code
#######################################
__mt_bb_var_usage_default_branch() {
  local file="${1}/repository.json" rc=0
  __mt_bb_var_usage_read "$file" "the repository ${2}" get "repositories/${2}" || rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  jq -r --arg part mainbranch -f "$BITBUCKET_VAR_USAGE_JQ" "$file" | __mt_strip_control_chars
}

#######################################
# Bitbucket: Fetch the remote branches (unless disabled) and search the default
# branch and the other matching branches for every variable name
# Arguments:
#   $1 - Directory, $2 - Default branch, $3 - Branch glob (may be empty),
#   $4 - Max branches, $5 - true to fetch first
# Returns:
#   0 on success, 1 if the fetch fails
#######################################
__mt_bb_var_usage_search() {
  local dir="$1" default_branch="$2" glob="$3" max="$4" fetch="$5" branch count=1
  if [ "$fetch" = true ] && ! git fetch --quiet --prune "$BITBUCKET_VAR_USAGE_REMOTE" 2> /dev/null; then
    echo -e "${CB_RED}🚨 Could not fetch ${BITBUCKET_VAR_USAGE_REMOTE}; search not done.${C_RESET}" >&2
    return 1
  fi
  jq -r '.name' "${dir}/variables.jsonl" | sort -u > "${dir}/names.txt"
  [ -s "${dir}/names.txt" ] || return 0
  if ! git rev-parse --verify --quiet "refs/remotes/${BITBUCKET_VAR_USAGE_REMOTE}/${default_branch}" > /dev/null; then
    echo -e "${CB_RED}🚨 No ${BITBUCKET_VAR_USAGE_REMOTE}/${default_branch} ref in this clone.${C_RESET}" >&2
    return 1
  fi
  __mt_bb_var_usage_scan_branch "$dir" "$default_branch"
  while IFS= read -r branch; do
    [ "$branch" = "$default_branch" ] || [ "$branch" = HEAD ] && continue
    # shellcheck disable=SC2053  # the glob is meant to be a pattern
    [ -z "$glob" ] || [[ "$branch" == $glob ]] || continue
    if [ "$count" -ge "$max" ]; then
      echo -e "${CB_YELLOW}⚠️  Branch limit (${max}) reached; the remaining branches were not searched.${C_RESET}" >&2
      break
    fi
    __mt_bb_var_usage_scan_branch "$dir" "$branch"
    count=$((count + 1))
  done < <(git for-each-ref --format='%(refname:lstrip=3)' "refs/remotes/${BITBUCKET_VAR_USAGE_REMOTE}" | sort)
}

#######################################
# Bitbucket: Sort every repository and deployment-environment pipeline variable
# of a repository into: read by the default branch, read only by other
# branches (and which), or read by nothing. Names only: variable values are
# never requested (the listings ask for the key field only) and are dropped
# if returned. "Read" means a whole-word text match of the name (git grep -w:
# word characters are letters, digits and _) in any tracked file of a remote
# branch, bitbucket-pipelines.yml included. It is a text search, so a name built
# at runtime ("${PREFIX}_KEY") or read through another file looks unused.
# Run it inside a clone of the repository: it fetches the remote branches
# (git fetch --prune origin, which only updates remote-tracking refs, never
# your working tree or branches) unless --no-fetch is given, then searches
# origin/<branch> with git grep. Read-only on Bitbucket.
# Usage: bb-var-usage [-r <workspace/repo>] [--branch-glob <glob>] [--max-branches <n>] [--no-fetch] [--json]
# Options:
#   -r, --repo <w/r>        Repository; must be the clone you are in (default: its Bitbucket remote)
#   --branch-glob <glob>    Only search other branches matching this glob (the default branch is always searched)
#   --max-branches <n>      Most branches to search, default branch first (default: 50, max: 500)
#   --no-fetch              Search the remote-tracking refs as they are, without fetching
#   --json                  Print a JSON array instead of rows
#   -h, --help              Show this help menu
# Returns:
#   0 on success (also when the repository has no Pipelines), 1 on bad usage, a failed or
#   not-found read, a failed search (nothing is printed then) or not being in a clone of the
#   repository, 5 if a Bitbucket read was permission denied (the variable lists are still
#   printed unless the repository or the search itself could not be read)
# Outputs:
#   "scope<TAB>name<TAB>class<TAB>branches" rows: scope is repository or env:<name>, class is
#   default-branch, other-branches or unused, branches lists the other branches for other-branches.
#   A repository without Pipelines prints one row with class no-pipelines.
#######################################
bb-var-usage() {
  local repo="" glob="" max_branches="$BITBUCKET_VAR_USAGE_MAX_BRANCHES" fetch=true as_json=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo | --branch-glob | --max-branches)
        if [ -z "${2:-}" ]; then
          echo "$BITBUCKET_VAR_USAGE_USAGE" >&2
          return 1
        fi
        case "$1" in
          -r | --repo) repo="$2" ;;
          --branch-glob) glob="$2" ;;
          *) max_branches="$2" ;;
        esac
        shift
        ;;
      --no-fetch) fetch=false ;;
      --json) as_json=1 ;;
      *)
        echo "$BITBUCKET_VAR_USAGE_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  if [[ ! "$max_branches" =~ ^[1-9][0-9]*$ ]] || [ "$max_branches" -gt "$BITBUCKET_VAR_USAGE_MAX_BRANCHES_LIMIT" ]; then
    echo -e "${CB_RED}❌ --max-branches must be a whole number from 1 to ${BITBUCKET_VAR_USAGE_MAX_BRANCHES_LIMIT}.${C_RESET}" >&2
    return 1
  fi
  if [ -n "$glob" ] && [[ ! "$glob" =~ $BITBUCKET_VAR_USAGE_GLOB_REGEX ]]; then
    echo -e "${CB_RED}❌ --branch-glob may only hold letters, digits, . _ / @ + - and the wildcards * ?.${C_RESET}" >&2
    return 1
  fi
  local clone_repo
  clone_repo=$(__mt_bb_resolve_repo "") || return 1
  [ -n "$repo" ] || repo="$clone_repo"
  repo=$(__mt_bb_resolve_repo "$repo") || return 1
  if [ "${repo,,}" != "${clone_repo,,}" ]; then
    echo -e "${CB_RED}❌ Run this inside a clone of ${repo}; the current directory is a clone of ${clone_repo}.${C_RESET}" >&2
    return 1
  fi

  local work_dir rc=0 step_rc state_file
  work_dir=$(mktemp -d) || return 1
  state_file="${work_dir}/pipelines.json"
  __mt_bb_var_usage_read "$state_file" "the Pipelines settings of ${repo}" get "repositories/${repo}/pipelines_config" allow-missing || step_rc=$?
  step_rc="${step_rc:-0}"
  if [ "$step_rc" -eq 2 ] || { [ "$step_rc" -eq 0 ] && [ "$(jq -r --arg part enabled -f "$BITBUCKET_VAR_USAGE_JQ" "$state_file")" != "true" ]; }; then
    __mt_bb_var_usage_print_state "$as_json" "$BITBUCKET_VAR_USAGE_STATE_NO_PIPELINES"
    rm -rf "$work_dir"
    return 0
  elif [ "$step_rc" -ne 0 ]; then
    rm -rf "$work_dir"
    return "$step_rc"
  fi

  : > "${work_dir}/variables.jsonl"
  : > "${work_dir}/reads.jsonl"
  step_rc=0
  __mt_bb_var_usage_names "$work_dir" "$BITBUCKET_VAR_USAGE_SCOPE_REPOSITORY" "repositories/${repo}/pipelines_config/variables" || step_rc=$?
  rc=$(__mt_bb_var_usage_merge_rc "$rc" "$step_rc")
  step_rc=0
  __mt_bb_var_usage_environments "$work_dir" "$repo" || step_rc=$?
  rc=$(__mt_bb_var_usage_merge_rc "$rc" "$step_rc")

  local default_branch
  step_rc=0
  default_branch=$(__mt_bb_var_usage_default_branch "$work_dir" "$repo") || step_rc=$?
  if [ "$step_rc" -ne 0 ] || [ -z "$default_branch" ]; then
    [ "$step_rc" -ne 0 ] || echo -e "${CB_RED}❌ Could not find the default branch of ${repo}.${C_RESET}" >&2
    rm -rf "$work_dir"
    return "$(__mt_bb_var_usage_merge_rc 1 "$step_rc")"
  fi
  if ! __mt_bb_var_usage_search "$work_dir" "$default_branch" "$glob" "$max_branches" "$fetch"; then
    rm -rf "$work_dir"
    return 1
  fi

  local rows
  rows=$(jq -c --arg part rows --slurpfile variables "${work_dir}/variables.jsonl" --slurpfile reads "${work_dir}/reads.jsonl" \
    --arg default_branch "$default_branch" --arg class_default "$BITBUCKET_VAR_USAGE_CLASS_DEFAULT" \
    --arg class_other "$BITBUCKET_VAR_USAGE_CLASS_OTHER" --arg class_unused "$BITBUCKET_VAR_USAGE_CLASS_UNUSED" \
    -n -f "$BITBUCKET_VAR_USAGE_JQ") || {
    rm -rf "$work_dir"
    return 1
  }
  rm -rf "$work_dir"
  __mt_bb_var_usage_print "$as_json" "$rows"
  return "$rc"
}
