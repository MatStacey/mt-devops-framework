# shellcheck shell=bash
# ------------------------------------------
# Version Control: Bitbucket Repository Settings (read-only)
# ------------------------------------------
# ~/.bash.d/25-atlassian/12-bitbucket-repo.sh

BITBUCKET_EXIT_UNREADABLE=5
BITBUCKET_REPO_SHOW_JQ="$HOME/.bash.d/lib/jq/bb_repo_show.jq"
BITBUCKET_REPO_SHOW_USAGE="Usage: bb-repo-show [-r <workspace/repo>] [--compare <workspace/repo>] [--json]"

#######################################
# Bitbucket: Read one area of a repository into a file. A 403 or 404 makes the
# area "unreadable" (reported on stderr), unless a fallback JSON is given for a
# 404, which is then used instead.
# Arguments:
#   $1 - Raw output file, $2 - Area name, $3 - get|collect, $4 - API path,
#   $5 - Optional JSON to use on a 404
# Returns:
#   0 when the file holds the data or "unreadable", the failing code otherwise
#######################################
__mt_bb_repo_read_area() {
  local out_file="$1" area="$2" mode="$3" path="$4" not_found_json="${5:-}" rc=0 err_file
  err_file="${out_file}.err"
  if [ "$mode" = "collect" ]; then
    __mt_bb_collect "$path" > "$out_file" 2> "$err_file" || rc=$?
  else
    __mt_bb_api "$path" --raw > "$out_file" 2> "$err_file" || rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    rm -f "$err_file"
    return 0
  fi
  if [ -n "$not_found_json" ] && grep -q "HTTP 404" "$err_file"; then
    printf '%s' "$not_found_json" > "$out_file"
    rm -f "$err_file"
    return 0
  fi
  if grep -qE "HTTP (403|404)" "$err_file"; then
    printf '"unreadable"' > "$out_file"
    echo -e "${CB_YELLOW}⚠️  ${area}: unreadable ($(grep -oE 'HTTP (403|404)' "$err_file" | head -n 1)).${C_RESET}" >&2
    rm -f "$err_file"
    return 0
  fi
  __mt_strip_control_chars < "$err_file" >&2
  rm -f "$err_file"
  return "$rc"
}

#######################################
# Bitbucket: Reduce one raw area file to {name: rows} (or "unreadable")
# Arguments:
#   $1 - Work directory, $2 - Area name, $3 - bb_repo_show.jq part, $4 - Raw file
# Outputs:
#   Path of the area file
#######################################
__mt_bb_repo_area_file() {
  local work_dir="$1" name="$2" part="$3" input="$4" file
  file="${work_dir}/area.${name}.json"
  if [ "$(jq -r 'if type == "string" then . else "" end' "$input")" = "unreadable" ]; then
    jq -nc --arg name "$name" '{($name): "unreadable"}' > "$file"
  else
    jq -c --arg part "$part" -f "$BITBUCKET_REPO_SHOW_JQ" "$input" | jq -c --arg name "$name" '{($name): .}' > "$file"
  fi
  echo "$file"
}

#######################################
# Bitbucket: Print the settings of one repository as a JSON object of
# {area: {key: value}} (an area is "unreadable" when Bitbucket denies it)
# Arguments:
#   $1 - workspace/repo
# Returns:
#   0 on success, otherwise mt-http's code (the repository itself, or any area
#   other than a 403/404 one, could not be read)
# Outputs:
#   JSON object on stdout; warnings for unreadable areas on stderr
#######################################
__mt_bb_repo_areas() {
  local repo="$1" work_dir rc=0
  local base="repositories/${repo}"
  work_dir=$(mktemp -d) || return 1
  local repo_file="${work_dir}/repository.json"
  __mt_bb_api "$base" --raw > "$repo_file" 2> "${repo_file}.err" || rc=$?
  if [ "$rc" -ne 0 ]; then
    __mt_strip_control_chars < "${repo_file}.err" >&2
    rm -rf "$work_dir"
    return "$rc"
  fi

  local main_branch
  main_branch=$(jq -r '.mainbranch.name // empty' "$repo_file")
  local -a area_files=()
  area_files+=("$(__mt_bb_repo_area_file "$work_dir" repository repository "$repo_file")")

  if [ -n "$main_branch" ]; then
    local encoded_branch
    encoded_branch=$(jq -rn --arg b "$main_branch" '$b | @uri')
    __mt_bb_repo_read_area "${work_dir}/head.json" main-branch get "${base}/commits/${encoded_branch}?pagelen=1" '{"values":[]}' || rc=$?
  else
    printf '{"values":[]}' > "${work_dir}/head.json"
  fi
  __mt_bb_repo_read_area "${work_dir}/pipelines.json" pipelines get "${base}/pipelines_config" '{"enabled":false}' || rc=$?
  __mt_bb_repo_read_area "${work_dir}/restrictions.json" branch-restrictions collect "${base}/branch-restrictions" || rc=$?
  __mt_bb_repo_read_area "${work_dir}/environments.json" environments collect "${base}/environments/" || rc=$?
  __mt_bb_repo_read_area "${work_dir}/repo_vars.json" repository-variables collect "${base}/pipelines_config/variables" '[]' || rc=$?
  __mt_bb_repo_read_area "${work_dir}/reviewers.json" default-reviewers collect "${base}/effective-default-reviewers" || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -rf "$work_dir"
    return "$rc"
  fi

  area_files+=("$(__mt_bb_repo_area_file "$work_dir" main-branch head "${work_dir}/head.json")")
  area_files+=("$(__mt_bb_repo_area_file "$work_dir" pipelines pipelines "${work_dir}/pipelines.json")")
  area_files+=("$(__mt_bb_repo_area_file "$work_dir" branch-restrictions restrictions "${work_dir}/restrictions.json")")
  area_files+=("$(__mt_bb_repo_area_file "$work_dir" environments environments "${work_dir}/environments.json")")

  local env_vars_file="${work_dir}/env_vars.json" env_uuid env_name var_file env_index=0
  printf '{}' > "$env_vars_file"
  if [ "$(jq -r 'if type == "string" then . else "" end' "${work_dir}/environments.json")" = "unreadable" ]; then
    printf '"unreadable"' > "$env_vars_file"
  elif [ "$(jq -r 'if type == "array" then "ok" else "" end' "${work_dir}/environments.json")" = "ok" ]; then
    while IFS=$'\t' read -r env_uuid env_name; do
      [ -n "$env_uuid" ] || continue
      env_index=$((env_index + 1))
      var_file="${work_dir}/envvars.${env_index}.json"
      __mt_bb_repo_read_area "$var_file" "environment-variables (${env_name})" collect \
        "${base}/deployments_config/environments/$(__mt_bb_encode_uuid "$env_uuid")/variables" || {
        rc=$?
        rm -rf "$work_dir"
        return "$rc"
      }
      if [ "$(jq -r 'if type == "string" then . else "" end' "$var_file")" = "unreadable" ]; then
        printf '"unreadable"' > "$env_vars_file"
        break
      fi
      jq -c --arg part env_vars --arg env "$env_name" -f "$BITBUCKET_REPO_SHOW_JQ" "$var_file" > "${var_file}.rows"
      jq -sc 'add' "$env_vars_file" "${var_file}.rows" > "${env_vars_file}.new" && mv "${env_vars_file}.new" "$env_vars_file"
    done < <(jq -r '.[] | [.uuid, .name] | @tsv' "${work_dir}/environments.json")
  fi
  jq -nc --slurpfile v "$env_vars_file" '{"environment-variables": $v[0]}' > "${work_dir}/area.environment-variables.json"
  area_files+=("${work_dir}/area.environment-variables.json")

  area_files+=("$(__mt_bb_repo_area_file "$work_dir" repository-variables repo_vars "${work_dir}/repo_vars.json")")
  area_files+=("$(__mt_bb_repo_area_file "$work_dir" default-reviewers reviewers "${work_dir}/reviewers.json")")

  jq -sc 'add' "${area_files[@]}"
  rm -rf "$work_dir"
}

#######################################
# Bitbucket: Show a repository's settings in one read-only view: main branch,
# its head commit, Pipelines on or off (a 404 from pipelines_config means a
# repository that never set Pipelines up), branch restrictions, environments,
# and the keys (never the values) of repository and deployment variables, with
# the effective default reviewers. Optionally compares two repositories. An
# area Bitbucket denies (403/404) prints "unreadable" and the rest still prints.
# Usage: bb-repo-show [-r <workspace/repo>] [--compare <workspace/repo>] [--json]
# Options:
#   -r, --repo <w/r>       Repository (default: the current directory's Bitbucket remote)
#   --compare <w/r>        Compare with a second repository, one row per area and key; commit
#                          hashes and dates are left out as they always differ
#   --json                 Print JSON instead of text
#   -h, --help             Show this help menu
# Returns:
#   0 on success, 1 on bad usage or an unreadable repository, 5 if any area was
#   unreadable (the rest is still printed), mt-http's code on another API failure
# Outputs:
#   "## area" sections of "key<TAB>value" rows; with --compare
#   "area<TAB>key<TAB>left<TAB>right<TAB>same|differs|only-left|only-right" rows
#######################################
bb-repo-show() {
  local repo="" other="" as_json=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --repo | --compare)
        if [ -z "${2:-}" ]; then
          echo "$BITBUCKET_REPO_SHOW_USAGE" >&2
          return 1
        fi
        if [ "$1" = "--compare" ]; then other="$2"; else repo="$2"; fi
        shift
        ;;
      --json) as_json="1" ;;
      *)
        echo "$BITBUCKET_REPO_SHOW_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  repo=$(__mt_bb_resolve_repo "$repo") || return 1
  [ -z "$other" ] || other=$(__mt_bb_resolve_repo "$other") || return 1

  local left right="" rc=0
  left=$(__mt_bb_repo_areas "$repo") || return $?
  if [ -n "$other" ]; then
    right=$(__mt_bb_repo_areas "$other") || return $?
  fi

  local unreadable output
  if [ -n "$other" ]; then
    output=$(jq -nc --argjson left "$left" --argjson right "$right" '{left: $left, right: $right}')
    unreadable=$(jq '[.left[], .right[] | select(. == "unreadable")] | length' <<< "$output")
    if [ -n "$as_json" ]; then
      jq . <<< "$output" | __mt_strip_control_chars
    else
      jq -r --arg part compare -f "$BITBUCKET_REPO_SHOW_JQ" <<< "$output" | __mt_strip_control_chars
    fi
  else
    unreadable=$(jq '[.[] | select(. == "unreadable")] | length' <<< "$left")
    if [ -n "$as_json" ]; then
      jq . <<< "$left" | __mt_strip_control_chars
    else
      jq -r --arg part text -f "$BITBUCKET_REPO_SHOW_JQ" <<< "$left" | __mt_strip_control_chars
    fi
  fi
  [ "$unreadable" -gt 0 ] && rc="$BITBUCKET_EXIT_UNREADABLE"
  return "$rc"
}
