# shellcheck shell=bash
# ------------------------------------------
# GCP: Cloud Run Plain Env Cleanup
# ------------------------------------------
# ~/.bash.d/10-infra/39-gcp-run-env.sh

GCL_RUN_ENV_MAX_SECRETS=20
GCL_RUN_ENV_JQ="$HOME/.bash.d/lib/jq/gcl_run_env_revisions.jq"
GCL_RUN_ENV_NAME_REGEX='^[A-Za-z_][A-Za-z0-9_.-]*$'
GCL_RUN_ENV_SECRET_REGEX='^[A-Za-z0-9_-]{1,255}$'
GCL_RUN_ENV_LIVE_WARNING="is still a plain value in serving revision(s)"
GCL_RUN_ENV_USAGE="Usage: gcl-run-env match <service> -r <region> [-p <project>] --env <NAME> (--secret <name>... | --secret-filter <regex>)
       gcl-run-env revisions <service> -r <region> [-p <project>] --env <NAME> [--delete [--dry-run] [--yes]]"

#######################################
# GCP: Print the SHA-256 of stdin
#######################################
__mt_gcl_run_env_sha256() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum
  else
    shasum -a 256
  fi
}

#######################################
# GCP: Read Cloud Run JSON through gcl_run_env_revisions.jq
# Arguments:
#   $1 - What is being attempted, $2 - jq part, $3 - Variable name,
#   $4... - gcloud arguments
# Returns:
#   As __mt_gcl_read_filtered
#######################################
__mt_gcl_run_env_read() {
  local context="$1" part="$2" name="$3" output_flag="-r"
  shift 3
  # The value is hashed byte for byte, so no newline may be added to it
  [ "$part" = "value" ] && output_flag="-j"
  __mt_gcl_read_filtered "$context" "$output_flag" --arg part "$part" --arg env "$name" \
    -f "$GCL_RUN_ENV_JQ" -- "$@"
}

#######################################
# GCP: Compare a service's literal variable with secrets' latest versions
# Arguments:
#   $1 - Service, $2 - Region, $3 - Project, $4 - Variable, $5... - Secret names
# Returns:
#   0 once every secret was compared, 1 on failure, GCL_EXIT_DENIED if any
#   read was denied
# Outputs:
#   "secret<TAB>version<TAB>MATCH|differs|denied" rows. No value or hash
#######################################
__mt_gcl_run_env_match() {
  local service="$1" region="$2" project="$3" name="$4" kind wanted
  shift 4
  local -a describe=(run services describe "$service" --region="$region" --project="$project")

  kind=$(__mt_gcl_run_env_read "describing ${service}" kind "$name" "${describe[@]}") || return $?
  case "$kind" in
    plain) ;;
    secret\ *)
      echo -e "${CB_YELLOW}⚠️  ${name} is already a secret reference to ${kind#secret }.${C_RESET}" >&2
      return 1
      ;;
    *)
      echo -e "${CB_RED}❌ ${service} has no single literal value for ${name} (${kind}).${C_RESET}" >&2
      return 1
      ;;
  esac
  wanted=$(
    set -o pipefail
    __mt_gcl_run_env_read "describing ${service}" value "$name" "${describe[@]}" | __mt_gcl_run_env_sha256
  ) || return $?

  local secret version found result err_file rc=0 failure
  for secret in "$@"; do
    # Reading the version number needs more than accessing it, so it is optional
    version=$(gcloud secrets versions describe latest --secret="$secret" --project="$project" \
      --format='value(name)' --quiet 2> /dev/null)
    version="${version##*/}"
    [[ "$version" =~ ^[0-9]+$ ]] || version="latest"
    err_file=$(mktemp) || return 1
    if found=$(
      set -o pipefail
      CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1 gcloud secrets versions access "$version" --secret="$secret" \
        --project="$project" --quiet 2> "$err_file" | __mt_gcl_run_env_sha256
    ); then
      result="differs"
      [ "$found" = "$wanted" ] && result="MATCH"
      printf '%s\t%s\t%s\n' "$secret" "$version" "$result"
    else
      failure=0
      __mt_gcl_report_failure "reading secret ${secret}" "$(cat "$err_file")" || failure=$?
      if [ "$failure" -eq "$GCL_EXIT_DENIED" ]; then
        printf '%s\t%s\tdenied\n' "$secret" "$version"
        [ "$rc" -eq 0 ] && rc="$GCL_EXIT_DENIED"
      else
        rc=1
      fi
    fi
    rm -f "$err_file"
  done
  return "$rc"
}

#######################################
# GCP: Resolve the secrets to compare, from names or a name pattern
# Arguments:
#   $1 - Project, $2 - Name regex (empty when names are given), $3... - Names
# Returns:
#   0 on success, 1 on an invalid name or pattern, none or too many,
#   otherwise gcloud's failure
# Outputs:
#   One secret name per line
#######################################
__mt_gcl_run_env_candidates() {
  local project="$1" pattern="$2" listed secret
  local -a found=("${@:3}")
  if [ -n "$pattern" ]; then
    local regex_rc=0
    grep -E -- "$pattern" < /dev/null > /dev/null 2>&1 || regex_rc=$?
    if [ "$regex_rc" -gt 1 ]; then
      echo -e "${CB_RED}❌ Invalid --secret-filter regex.${C_RESET}" >&2
      return 1
    fi
    listed=$(__mt_gcl_run "listing secrets in ${project}" gcloud secrets list --project="$project" \
      --format='value(name)' --quiet) || return $?
    while IFS= read -r secret; do
      [ -n "$secret" ] && found+=("$secret")
    done < <(awk -F/ '{print $NF}' <<< "$listed" | grep -E -- "$pattern")
  fi

  if [ "${#found[@]}" -eq 0 ]; then
    echo -e "${CB_RED}❌ No secrets to compare.${C_RESET}" >&2
    return 1
  fi
  if [ "${#found[@]}" -gt "$GCL_RUN_ENV_MAX_SECRETS" ]; then
    echo -e "${CB_RED}❌ ${#found[@]} secrets match; at most ${GCL_RUN_ENV_MAX_SECRETS} are read. Narrow the pattern.${C_RESET}" >&2
    return 1
  fi
  for secret in "${found[@]}"; do
    [[ "$secret" =~ $GCL_RUN_ENV_SECRET_REGEX ]] || {
      echo -e "${CB_RED}❌ Invalid secret name.${C_RESET}" >&2
      return 1
    }
  done
  printf '%s\n' "${found[@]}"
}

#######################################
# GCP: List a service's revisions and whether each holds the variable as a
# literal value and serves traffic; optionally delete the ones that hold it
# and do not serve
# Arguments:
#   $1 - Service, $2 - Region, $3 - Project, $4 - Variable,
#   $5 - "1" to delete, $6 - "1" for a dry run, $7 - "1" to skip the confirmation
# Returns:
#   0 on success, 1 on failure or without confirmation, GCL_EXIT_DENIED
# Outputs:
#   "revision<TAB>created<TAB>serving<TAB>holds_plain_value" rows, then what
#   was, or would be, deleted. A warning on stderr with --delete when a
#   revision that receives traffic still holds the value
#######################################
__mt_gcl_run_env_revisions() {
  local service="$1" region="$2" project="$3" name="$4" delete="$5" dry_run="$6" assume_yes="$7"
  local listed serving live revision created holds is_serving reply rc=0
  local -a targets=() deleted=() live_holders=()
  local -a describe=(run services describe "$service" --region="$region" --project="$project")

  listed=$(__mt_gcl_run_env_read "listing revisions of ${service}" revisions "$name" \
    run revisions list --service="$service" --region="$region" --project="$project") || return $?
  serving=$(__mt_gcl_run_env_read "describing ${service}" serving "$name" "${describe[@]}") || return $?
  live=$(__mt_gcl_run_env_read "describing ${service}" live "$name" "${describe[@]}") || return $?

  while IFS=$'\t' read -r revision created holds; do
    [ -n "$revision" ] || continue
    is_serving="no"
    grep -qxF -- "$revision" <<< "$serving" && is_serving="yes"
    printf '%s\t%s\t%s\t%s\n' "$revision" "$created" "$is_serving" "$holds"
    [ "$holds" = "yes" ] && [ "$is_serving" = "no" ] && targets+=("$revision")
    [ "$holds" = "yes" ] && grep -qxF -- "$revision" <<< "$live" && live_holders+=("$revision")
  done <<< "$listed"
  [ -n "$delete" ] || return 0

  if [ "${#targets[@]}" -eq 0 ]; then
    echo "Nothing to delete: no revision that is not serving holds ${name}."
    return 0
  fi
  local live_warning=""
  if [ "${#live_holders[@]}" -gt 0 ]; then
    live_warning="${name} ${GCL_RUN_ENV_LIVE_WARNING} ${live_holders[*]}: deleting old revisions removes rollback targets without removing the value. Move it to a secret reference first."
    echo -e "${CB_YELLOW}⚠️  ${live_warning}${C_RESET}" >&2
  fi
  echo "Revisions of ${service} to delete (not serving, holding ${name}):"
  printf '  %s\n' "${targets[@]}"
  [ -n "$dry_run" ] && return 0
  if [ -z "$assume_yes" ]; then
    if ! __mt_has_tty; then
      echo -e "${CB_RED}🚫 Not deleting: pass --yes when there is no terminal to confirm on.${C_RESET}" >&2
      return 1
    fi
    read -r -p "${live_warning:+Value still live. }Type the service name to delete ${#targets[@]} revision(s): " reply < /dev/tty
    if [ "$reply" != "$service" ]; then
      echo "Cancelled."
      return 1
    fi
  fi

  for revision in "${targets[@]}"; do
    serving=$(__mt_gcl_run_env_read "describing ${service}" serving "$name" "${describe[@]}") || rc=$?
    [ "$rc" -eq 0 ] || break
    if grep -qxF -- "$revision" <<< "$serving"; then
      echo -e "${CB_YELLOW}⚠️  Skipped ${revision}: it now serves traffic.${C_RESET}" >&2
      continue
    fi
    __mt_gcl_run "deleting revision ${revision}" gcloud run revisions delete "$revision" \
      --region="$region" --project="$project" --quiet || rc=$?
    [ "$rc" -eq 0 ] || break
    deleted+=("$revision")
  done

  echo "Deleted ${#deleted[@]} of ${#targets[@]}: ${deleted[*]:-none}"
  if [ "$rc" -ne 0 ]; then
    local -a remaining=()
    for revision in "${targets[@]}"; do
      [[ " ${deleted[*]} " == *" ${revision} "* ]] || remaining+=("$revision")
    done
    echo "Not deleted: ${remaining[*]}"
  fi
  return "$rc"
}

#######################################
# GCP: Finish moving a Cloud Run variable to Secret Manager: find which secret
# holds the live literal value, and list or delete old revisions that still
# hold it. Values and their hashes are never printed, logged or passed as
# arguments; values are compared byte for byte with the latest version.
# Usage: gcl-run-env match <service> -r <region> [-p <project>] --env <NAME> (--secret <name>... | --secret-filter <regex>)
# Usage: gcl-run-env revisions <service> -r <region> [-p <project>] --env <NAME> [--delete [--dry-run] [--yes]]
# Arguments:
#   match                   Compare the live value with secrets' latest versions
#   revisions               Show which revisions hold the value, and which serve
#   <service>               Cloud Run service name
# Options:
#   -r, --region <region>   Region of the service
#   -p, --project <id>      Project (default: the active gcloud project)
#   --env <NAME>            Environment variable
#   --secret <name>         match: secret to compare; repeatable
#   --secret-filter <regex> match: compare the secrets whose name matches (at most 20;
#                           every read appears in Data Access audit logs)
#   --delete                revisions: delete those holding the value that do not serve
#                           (warns if a revision receiving traffic still holds the value)
#                           (no traffic and no tag); asks you to type the service name
#   --dry-run               With --delete: print the plan and stop
#   --yes                   With --delete: skip the confirmation (required without a terminal)
#   -h, --help              Show this help menu
# Returns:
#   0 on success, 1 on failure, bad usage or no confirmation, 5 if permission was denied
# Outputs:
#   match: "secret<TAB>version<TAB>MATCH|differs|denied"
#   revisions: "revision<TAB>created<TAB>serving<TAB>holds_plain_value", then the deletions
#######################################
gcl-run-env() {
  local action="" service="" region="" project="" name="" pattern="" delete="" dry_run="" assume_yes=""
  local -a secrets=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -r | --region | -p | --project | --env | --secret | --secret-filter)
        if [ -z "${2:-}" ]; then
          echo "$GCL_RUN_ENV_USAGE" >&2
          return 1
        fi
        case "$1" in
          -r | --region) region="$2" ;;
          -p | --project) project="$2" ;;
          --env) name="$2" ;;
          --secret) secrets+=("$2") ;;
          --secret-filter) pattern="$2" ;;
        esac
        shift
        ;;
      --delete) delete="1" ;;
      --dry-run) dry_run="1" ;;
      --yes) assume_yes="1" ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *)
        if [ -z "$action" ]; then
          action="$1"
        elif [ -z "$service" ]; then
          service="$1"
        else
          echo "$GCL_RUN_ENV_USAGE" >&2
          return 1
        fi
        ;;
    esac
    shift
  done

  local bad=""
  { [ -z "$service" ] || [ -z "$region" ] || [ -z "$name" ]; } && bad="1"
  { [ -z "$delete" ] && [ -n "${dry_run}${assume_yes}" ]; } && bad="1"
  case "$action" in
    match)
      [ -n "$delete" ] && bad="1"
      { [ "${#secrets[@]}" -eq 0 ] && [ -z "$pattern" ]; } && bad="1"
      { [ "${#secrets[@]}" -gt 0 ] && [ -n "$pattern" ]; } && bad="1"
      ;;
    revisions) { [ "${#secrets[@]}" -gt 0 ] || [ -n "$pattern" ]; } && bad="1" ;;
    *) bad="1" ;;
  esac
  if [ -n "$bad" ]; then
    echo "$GCL_RUN_ENV_USAGE" >&2
    return 1
  fi
  [[ "$service" =~ ^[A-Za-z0-9_-]+$ && "$region" =~ ^[a-z0-9-]+$ && "$name" =~ $GCL_RUN_ENV_NAME_REGEX ]] || {
    echo -e "${CB_RED}❌ Invalid service, region or variable name.${C_RESET}" >&2
    return 1
  }
  [ -n "$project" ] && [[ ! "$project" =~ $GCL_PROJECT_ID_REGEX ]] && {
    echo -e "${CB_RED}❌ Invalid project.${C_RESET}" >&2
    return 1
  }
  __mt_gcl_preflight || return $?
  [ -n "$project" ] || project=$(gcl-get-project)

  if [ "$action" = "revisions" ]; then
    __mt_gcl_run_env_revisions "$service" "$region" "$project" "$name" "$delete" "$dry_run" "$assume_yes"
    return
  fi
  local candidates
  candidates=$(__mt_gcl_run_env_candidates "$project" "$pattern" "${secrets[@]}") || return $?
  local -a names=()
  mapfile -t names <<< "$candidates"
  __mt_gcl_run_env_match "$service" "$region" "$project" "$name" "${names[@]}"
}
