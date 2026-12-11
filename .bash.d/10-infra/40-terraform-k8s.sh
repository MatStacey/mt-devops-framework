# shellcheck shell=bash
# ------------------------------------------
# Terraform & Kubernetes Wrappers
# ------------------------------------------
# ~/.bash.d/10-infra/40-terraform-k8s.sh

TF_STATE_SUFFIX=".tfstate"
TF_STATE_SUMMARY_JQ="$HOME/.bash.d/lib/jq/tf_state_summary.jq"
TF_STATE_REPORT_JQ="$HOME/.bash.d/lib/jq/tf_state_report.jq"

#######################################
# Terraform: Scan local terraform directory (./terraform) with Checkov
#######################################
alias tf-scan='checkov -d terraform/ --framework terraform --quiet'

#######################################
# Terraform: Core wrapper (preserves args)
# Note: Does NOT intercept --help to preserve native terraform help.
# Run `mt-help terraform` for framework documentation.
#######################################
terraform() {
  echo "+ terraform $*" >&2
  command terraform "$@"
}

# ------------------------------------------
# Container Orchestration
# ------------------------------------------

#######################################
# Kubernetes: Core kubectl wrapper (preserves args)
# Note: Does NOT intercept --help to preserve native kubectl help.
# Run `mt-help kubectl` for framework documentation.
#######################################
kubectl() {
  echo "+ kubectl $*" >&2
  command kubectl "$@"
}

# ------------------------------------------
# Infrastructure as Code
# ------------------------------------------

#######################################
# Terraform: Recursively validate and scan all Terraform directories
#######################################
tf-val-all() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local threads="${MAX_PARALLEL_THREADS:-8}"

  # shellcheck disable=SC2016  # inner bash -c script intentionally uses its own $1, passed via the trailing _ "{}" args
  find terraform/ -type f -name "*.tf" -exec dirname {} \; | sort -u | xargs -I {} -P "$threads" bash -c '
        echo -e "\n🔍 Validating $1..."
        terraform -chdir="$1" init -backend=false > /dev/null 2>&1
        if terraform -chdir="$1" validate; then
            echo -e "🛡️ Scanning $1 with Checkov..."
            checkov -d "$1" --framework terraform --quiet
        else
            echo -e "🚨 Validation failed for $1"
        fi
    ' _ "{}"
}

# Bypass the custom kubectl wrapper when generating completions to prevent terminal echo.
# Cached: spawning `kubectl completion bash` fresh costs ~25ms every shell
# start, but its output only changes when the kubectl binary itself is
# upgraded, so generate it once and source the cached copy (same pattern as
# the zoxide cache in 02-utilities/20-aliases.sh).
if command -v kubectl > /dev/null 2>&1; then
  KUBECTL_COMPLETION_CACHE="$CACHE_DIR/.kubectl_completion.bash"
  if [ ! -f "$KUBECTL_COMPLETION_CACHE" ]; then
    mkdir -p "$CACHE_DIR"
    command kubectl completion bash > "$KUBECTL_COMPLETION_CACHE" 2> /dev/null
  fi
  # shellcheck disable=SC1090
  source "$KUBECTL_COMPLETION_CACHE"
fi
if command -v terraform > /dev/null 2>&1; then complete -C "$(which terraform)" terraform; fi

#######################################
# Terraform: List the live state objects named by one gs:// URL
# Arguments:
#   $1 - A .tfstate object, or a bucket or prefix to search
# Returns:
#   0 on success, 1 on failure, 5 on permission denied
# Outputs:
#   One {object, size, updated} JSON line per state object
#######################################
__mt_tf_state_list() {
  local url="$1" bucket pattern listing shown
  bucket="${url#gs://}"
  bucket="${bucket%%/*}"
  pattern="$url"
  [[ "$url" == *"$TF_STATE_SUFFIX" ]] || pattern="${url%/}/**"
  shown=$(__mt_strip_control_chars <<< "$url")
  listing=$(__mt_gcl_run "listing ${shown}" gcloud storage objects list "$pattern" --format='json(name,size,update_time,noncurrent_time)') || return $?
  # Versioned buckets also list old versions, which carry noncurrent_time
  jq -c --arg bucket "$bucket" --arg suffix "$TF_STATE_SUFFIX" '.[]
    | select(.noncurrent_time == null and (.name | endswith($suffix)))
    | {object: "gs://\($bucket)/\(.name)", size, updated: .update_time}' <<< "$listing"
}

#######################################
# Terraform: Stream one state object straight into the allow-list summary, so
# the raw state is never held in a variable, a file or an error message
# Arguments:
#   $1 - State object URL, $2 - "true" to include resource addresses
# Returns:
#   0 on success, 1 on failure or unreadable state, 5 on permission denied
# Outputs:
#   The summary JSON
#######################################
__mt_tf_state_read() {
  local object="$1" with_addresses="$2" err_file summary shown rc=0
  # Object names are remote text: never print them raw or through echo -e
  shown=$(__mt_strip_control_chars <<< "$object")
  err_file=$(mktemp)
  summary=$(
    gcloud storage cat "$object" 2> "$err_file" < /dev/null |
      jq -c --argjson with_addresses "$with_addresses" -f "$TF_STATE_SUMMARY_JQ" 2> /dev/null
    statuses=("${PIPESTATUS[@]}")
    # A jq failure can break gcloud's pipe, so only a gcloud error counts then
    if [ "${statuses[0]}" -ne 0 ] && { [ "${statuses[1]}" -eq 0 ] || grep -q '^ERROR' "$err_file"; }; then
      exit 2
    fi
    exit "${statuses[1]}"
  ) || rc=$?
  if [ "$rc" -eq 2 ] && [ -s "$err_file" ]; then
    __mt_gcl_report_failure "reading ${shown}" "$(cat "$err_file")"
    rc=$?
  elif [ "$rc" -ne 0 ] || [ -z "$summary" ]; then
    printf '%b🚨 Could not summarise %s (not a readable state file).%b\n' "$CB_RED" "$shown" "$C_RESET" >&2
    rc=1
  else
    printf '%s\n' "$summary"
  fi
  rm -f "$err_file"
  return "$rc"
}

#######################################
# Terraform: Summarise remote state in GCS without 'terraform init'. Only the
# serial, Terraform version, lineage and resource counts or addresses are
# read; attributes and output values are never printed.
# Usage: tf-state-summary <gs://bucket/prefix | gs://bucket/x.tfstate>... [--resources] [--json]
# Arguments:
#   <gs://...>    State objects, or buckets or prefixes to search for them
# Options:
#   --resources   List each resource address under its row
#   --json        Print a JSON array
#   -h, --help    Show this help menu
# Returns:
#   0 on success, 1 on failure or bad usage, 5 on permission denied
# Outputs:
#   "object<TAB>serial<TAB>tf_version<TAB>lineage<TAB>updated<TAB>size<TAB>resources<TAB>flags"
#   per state; flags are EMPTY, DUP_LINEAGE, UNSUPPORTED or "-"
#######################################
tf-state-summary() {
  local usage="Usage: tf-state-summary <gs://bucket/prefix | gs://bucket/x.tfstate>... [--resources] [--json]"
  local -a targets=()
  local with_addresses=false format=tsv
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      --resources) with_addresses=true ;;
      --json) format=json ;;
      gs://?*) targets+=("$1") ;;
      *)
        echo "$usage" >&2
        return 1
        ;;
    esac
    shift
  done
  if [ "${#targets[@]}" -eq 0 ]; then
    echo "$usage" >&2
    return 1
  fi
  __mt_gcl_preflight || return $?

  local -A seen=()
  local target listing entry object summary shown records="" rc denied="" failed=""
  for target in "${targets[@]}"; do
    rc=0
    listing=$(__mt_tf_state_list "$target") || rc=$?
    if [ "$rc" -ne 0 ]; then
      [ "$rc" -eq "$GCL_EXIT_DENIED" ] && denied=1 || failed=1
      continue
    fi
    if [ -z "$listing" ]; then
      shown=$(__mt_strip_control_chars <<< "$target")
      if [[ "$target" == *"$TF_STATE_SUFFIX" ]]; then
        printf '%b🚨 No state object at %s.%b\n' "$CB_RED" "$shown" "$C_RESET" >&2
        failed=1
      else
        printf 'ℹ️  No %s objects under %s\n' "$TF_STATE_SUFFIX" "$shown" >&2
      fi
      continue
    fi
    while IFS= read -r entry; do
      object=$(jq -r '.object' <<< "$entry")
      [ -n "${seen[$object]:-}" ] && continue
      seen[$object]=1
      rc=0
      summary=$(__mt_tf_state_read "$object" "$with_addresses") || rc=$?
      if [ "$rc" -ne 0 ]; then
        [ "$rc" -eq "$GCL_EXIT_DENIED" ] && denied=1 || failed=1
        continue
      fi
      if [ "$(jq -r '.supported' <<< "$summary")" != "true" ]; then
        shown=$(__mt_strip_control_chars <<< "$object")
        printf '%b⚠️  %s: unsupported state format v%s%b\n' "$CB_YELLOW" "$shown" "$(jq -r '.version // "?"' <<< "$summary")" "$C_RESET" >&2
      fi
      records+=$(jq -c --argjson summary "$summary" '. + {summary: $summary}' <<< "$entry")$'\n'
    done <<< "$listing"
  done

  jq -rs --arg format "$format" -f "$TF_STATE_REPORT_JQ" <<< "$records" | __mt_strip_control_chars
  [ -n "$denied" ] && return "$GCL_EXIT_DENIED"
  [ -n "$failed" ] && return 1
  return 0
}
