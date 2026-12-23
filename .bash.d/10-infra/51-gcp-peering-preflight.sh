# shellcheck shell=bash
# ------------------------------------------
# GCP: VPC peering pre-flight (read-only)
# ------------------------------------------
# ~/.bash.d/10-infra/51-gcp-peering-preflight.sh

GCL_PEERING_JQ="$HOME/.bash.d/lib/jq/gcl_peering_ranges.jq"
GCL_PEERING_CIDR_PY="$HOME/.bash.d/lib/python/cidr_overlap.py"
GCL_PEERING_USAGE="Usage: gcl-peering-preflight <project>/<network> <project>/<network> [--json]"
GCL_PEERING_SPEC_REGEX='^([^/]+)/([^/]+)$'
GCL_PEERING_FOOTER="Deny rules, network firewall policies and hierarchical policies are not evaluated: check the priority column. Shared VPC service projects are not read."
GCL_PEERING_FIREWALL_OPEN_REGEX='/0$'

#######################################
# GCP: Record how one section of one side was read
# Arguments:
#   $1 - Scratch directory, $2 - side (A|B), $3 - section, $4 - return code
#######################################
__mt_gcl_peering_status() {
  local scratch="$1" side="$2" section="$3" rc="$4" status="read"
  [ "$rc" -eq 0 ] || status="failed"
  [ "$rc" -eq "$GCL_EXIT_DENIED" ] && status="denied"
  jq -nc --arg side "$side" --arg section "$section" --arg status "$status" '{side: $side, section: $section, status: $status}' >> "${scratch}/status.jsonl"
}

#######################################
# GCP: Run one jq part of the peering reducer over a file
# Arguments:
#   $1 - part, $2 - side, $3 - network path, $4 - network name, $5 - input file,
#   $6... - extra jq arguments
#######################################
__mt_gcl_peering_reduce() {
  local part="$1" side="$2" path="$3" network="$4" file="$5"
  shift 5
  jq -c --arg part "$part" --arg side "$side" --arg path "$path" --arg network "$network" "$@" -f "$GCL_PEERING_JQ" "$file"
}

#######################################
# GCP: Read every range source of one network into <scratch>/ranges.<side>.jsonl
# and its ingress allow rules into <scratch>/rules.<side>.jsonl
# Arguments:
#   $1 - Scratch directory, $2 - side (A|B), $3 - project, $4 - network
# Returns:
#   0 if every section was read, otherwise the worst code (denial outranks 1)
#######################################
__mt_gcl_peering_collect_side() {
  local scratch="$1" side="$2" project="$3" network="$4" rc=0 section_rc
  local path="projects/${project}/global/networks/${network}" dir="${scratch}/${side}"
  local ranges="${scratch}/ranges.${side}.jsonl" rules="${scratch}/rules.${side}.jsonl"
  mkdir -p "$dir"
  : > "$ranges"
  : > "$rules"

  section_rc=0
  __mt_gcl_network_collect "${dir}/network.json" "describing ${network} in ${project}" \
    compute networks describe "$network" --project="$project" --format=json --quiet || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" network "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")

  section_rc=0
  __mt_gcl_network_collect "${dir}/subnets.json" "listing subnets in ${project}" \
    compute networks subnets list --project="$project" --format=json --quiet || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" subnets "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")
  __mt_gcl_peering_reduce subnets "$side" "$path" "$network" "${dir}/subnets.json" >> "$ranges"
  local -a regions
  mapfile -t regions < <(__mt_gcl_peering_reduce regions "$side" "$path" "$network" "${dir}/subnets.json" | jq -r '.')

  local -a connector_regions
  mapfile -t connector_regions < <({
    printf '%s\n' "${regions[@]}"
    read -ra scan_regions <<< "${GCP_SCAN_REGIONS:-$GCL_SCHEDULER_DEFAULT_LOCATIONS}"
    printf '%s\n' "${scan_regions[@]}"
  } | sed '/^$/d' | sort -u)
  section_rc=0
  __mt_gcl_network_collect_regional "${dir}/connectors.json" "$dir" "$project" \
    "compute networks vpc-access connectors list" --region "${connector_regions[@]}" || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" connectors "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")
  __mt_gcl_peering_reduce connectors "$side" "$path" "$network" "${dir}/connectors.json" >> "$ranges"

  section_rc=0
  __mt_gcl_network_collect "${dir}/addresses.json" "listing global addresses in ${project}" \
    compute addresses list --global --project="$project" --format=json --quiet || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" addresses "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")
  __mt_gcl_peering_reduce addresses "$side" "$path" "$network" "${dir}/addresses.json" >> "$ranges"

  section_rc=0
  __mt_gcl_peering_routes "$dir" "$side" "$project" "$network" "$path" "${regions[@]}" >> "$ranges" || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" routes "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")

  section_rc=0
  __mt_gcl_network_collect "${dir}/firewall.json" "listing firewall rules in ${project}" \
    compute firewall-rules list --project="$project" --format=json --quiet || section_rc=$?
  __mt_gcl_peering_status "$scratch" "$side" firewall "$section_rc"
  rc=$(__mt_gcl_merge_rc "$rc" "$section_rc")
  __mt_gcl_peering_reduce firewall "$side" "$path" "$network" "${dir}/firewall.json" >> "$rules"
  return "$rc"
}

#######################################
# GCP: Print the routes a network imports from its active peerings, one
# peering and region at a time
# Arguments:
#   $1 - Side directory, $2 - side, $3 - project, $4 - network, $5 - network
#   path, $6... - regions of the network's subnets
# Returns:
#   0 if every list was read, otherwise the worst code
# Outputs:
#   Range records, one JSON object per line
#######################################
__mt_gcl_peering_routes() {
  local dir="$1" side="$2" project="$3" network="$4" path="$5" rc=0 list_rc peering region index=0
  shift 5
  local -a peerings
  mapfile -t peerings < <(__mt_gcl_peering_reduce peerings "$side" "$path" "$network" "${dir}/network.json" | jq -r '.')
  for peering in "${peerings[@]}"; do
    [[ "$peering" =~ $GCL_NETWORK_NAME_REGEX ]] || continue
    if [ "$#" -eq 0 ]; then
      echo -e "${CB_RED}❌ No subnet regions to read imported routes of ${peering}.${C_RESET}" >&2
      rc=$(__mt_gcl_merge_rc "$rc" 1)
      continue
    fi
    for region in "$@"; do
      index=$((index + 1))
      list_rc=0
      __mt_gcl_network_collect "${dir}/routes.${index}.json" "listing routes imported by ${peering} in ${project}/${region}" \
        compute networks peerings list-routes "$peering" --network="$network" --direction=INCOMING --region="$region" \
        --project="$project" --format=json --quiet || list_rc=$?
      rc=$(__mt_gcl_merge_rc "$rc" "$list_rc")
      __mt_gcl_peering_reduce routes "$side" "$path" "$network" "${dir}/routes.${index}.json" --arg peering "$peering"
    done
  done
  return "$rc"
}

#######################################
# GCP: Check, before peering two VPC networks, what would conflict or open up.
# Reads each network's subnet (primary, secondary, IPv6), VPC connector, reserved
# peering/PSC and peered-route ranges and its ingress allow firewall rules, then
# compares the two sides with exact CIDR arithmetic. A pair of ranges is kept only if
# at least one of them is a range the peering exchanges (a subnet or connector range):
# routes a side imported from a third network and its reserved peering/PSC ranges are
# never passed on, so two of those overlapping is not a conflict. Findings: SUBNET_OVERLAP
# (GCP refuses the peering), CONNECTOR_OVERLAP, PSA_OVERLAP, PSC_OVERLAP,
# ROUTE_OVERLAP (accepted, but conflicting), NEWLY_ADMITS (an ingress allow rule
# whose source ranges contain or lie inside the other network's subnet ranges),
# ALREADY_OPEN (a rule that admits any source already, not counted against the
# verdict) and UNKNOWN_SECTION (a source that was denied or failed, so the verdict
# can't be clear). Rules that only name tags or service accounts are skipped, and
# deny rules and firewall policies are not evaluated. Read-only; it never creates
# a peering.
# Usage: gcl-peering-preflight <project>/<network> <project>/<network> [--json]
# Arguments:
#   <project>/<network>   Each side; the two may be in different projects
# Options:
#   --json                Print the findings as a JSON array
#   -h, --help            Show this help menu
# Returns:
#   0 if nothing overlaps, nothing is newly admitted and every source was read,
#   1 on an overlap, a newly admitted rule, an unreadable source or bad usage,
#   5 if a source was permission denied
# Outputs:
#   "finding<TAB>A kind<TAB>A name<TAB>A cidr<TAB>B kind<TAB>B name<TAB>B cidr<TAB>detail"
#   rows; a per-finding summary and the verdict on stderr
#######################################
gcl-peering-preflight() {
  local as_json="" spec_a="" spec_b=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      --json) as_json="1" ;;
      -*)
        echo "$GCL_PEERING_USAGE" >&2
        return 1
        ;;
      *)
        if [ -z "$spec_a" ]; then
          spec_a="$1"
        elif [ -z "$spec_b" ]; then
          spec_b="$1"
        else
          echo "$GCL_PEERING_USAGE" >&2
          return 1
        fi
        ;;
    esac
    shift
  done
  if [ -z "$spec_b" ]; then
    echo "$GCL_PEERING_USAGE" >&2
    return 1
  fi
  local project_a network_a project_b network_b
  [[ "$spec_a" =~ $GCL_PEERING_SPEC_REGEX ]] && project_a="${BASH_REMATCH[1]}" && network_a="${BASH_REMATCH[2]}"
  [[ "$spec_b" =~ $GCL_PEERING_SPEC_REGEX ]] && project_b="${BASH_REMATCH[1]}" && network_b="${BASH_REMATCH[2]}"
  if [ -z "${network_a:-}" ] || [ -z "${network_b:-}" ] ||
    [[ ! "$project_a" =~ $GCL_PROJECT_ID_REGEX ]] || [[ ! "$project_b" =~ $GCL_PROJECT_ID_REGEX ]] ||
    [[ ! "$network_a" =~ $GCL_NETWORK_NAME_REGEX ]] || [[ ! "$network_b" =~ $GCL_NETWORK_NAME_REGEX ]]; then
    echo -e "${CB_RED}❌ Each side must be <project>/<network>.${C_RESET}" >&2
    echo "$GCL_PEERING_USAGE" >&2
    return 1
  fi
  if [ "$spec_a" = "$spec_b" ]; then
    echo -e "${CB_RED}❌ The two networks are the same.${C_RESET}" >&2
    return 1
  fi
  __mt_gcl_preflight || return $?

  local scratch rc=0 side_rc
  scratch=$(mktemp -d) || return 1
  : > "${scratch}/status.jsonl"
  side_rc=0
  __mt_gcl_peering_collect_side "$scratch" A "$project_a" "$network_a" || side_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$side_rc")
  side_rc=0
  __mt_gcl_peering_collect_side "$scratch" B "$project_b" "$network_b" || side_rc=$?
  rc=$(__mt_gcl_merge_rc "$rc" "$side_rc")

  local findings_rc=0
  __mt_gcl_peering_report "$scratch" "$as_json" || findings_rc=$?
  rm -rf "$scratch"
  [ "$rc" -eq "$GCL_EXIT_DENIED" ] && return "$GCL_EXIT_DENIED"
  [ "$rc" -ne 0 ] && return 1
  return "$findings_rc"
}

#######################################
# GCP: Compare the two sides and print the findings
# Arguments:
#   $1 - Scratch directory, $2 - json flag
# Returns:
#   0 if there is no finding that counts against the verdict, 1 otherwise
# Outputs:
#   Rows or JSON on stdout; the summary, notes and verdict on stderr
#######################################
__mt_gcl_peering_report() {
  local scratch="$1" as_json="$2" findings count
  local subnet_filter='select(.kind | startswith("subnet-"))' open_filter="select(.cidr | test(\"${GCL_PEERING_FIREWALL_OPEN_REGEX}\"))"
  local closed_filter="select(.cidr | test(\"${GCL_PEERING_FIREWALL_OPEN_REGEX}\") | not)"
  jq -c "$subnet_filter" "${scratch}/ranges.A.jsonl" > "${scratch}/subnets.A.jsonl"
  jq -c "$subnet_filter" "${scratch}/ranges.B.jsonl" > "${scratch}/subnets.B.jsonl"
  jq -c "select(.kind == \"firewall-rule\") | ${closed_filter}" "${scratch}/rules.A.jsonl" > "${scratch}/closed.A.jsonl"
  jq -c "select(.kind == \"firewall-rule\") | ${closed_filter}" "${scratch}/rules.B.jsonl" > "${scratch}/closed.B.jsonl"
  jq -c "select(.kind == \"firewall-rule\") | ${open_filter}" "${scratch}/rules.A.jsonl" "${scratch}/rules.B.jsonl" > "${scratch}/open.jsonl"
  jq -c 'select(.status != "read")' "${scratch}/status.jsonl" > "${scratch}/unknown.jsonl"

  python3 "$GCL_PEERING_CIDR_PY" "${scratch}/ranges.A.jsonl" "${scratch}/ranges.B.jsonl" > "${scratch}/range_pairs.json" || return 1
  python3 "$GCL_PEERING_CIDR_PY" "${scratch}/closed.A.jsonl" "${scratch}/subnets.B.jsonl" > "${scratch}/rule_pairs_a.json" || return 1
  python3 "$GCL_PEERING_CIDR_PY" "${scratch}/closed.B.jsonl" "${scratch}/subnets.A.jsonl" > "${scratch}/rule_pairs_b.json" || return 1
  findings=$(jq -nc --arg part findings --slurpfile range_pairs "${scratch}/range_pairs.json" \
    --slurpfile rule_pairs_a "${scratch}/rule_pairs_a.json" --slurpfile rule_pairs_b "${scratch}/rule_pairs_b.json" \
    --slurpfile open_rules "${scratch}/open.jsonl" --slurpfile unknown "${scratch}/unknown.jsonl" -f "$GCL_PEERING_JQ") || return 1

  if [ -n "$as_json" ]; then
    jq '.' <<< "$findings" | __mt_strip_control_chars
  else
    jq -r '.[] | [.finding, .left_kind, .left_name, .left_cidr, .right_kind, .right_name, .right_cidr, .detail] | @tsv' <<< "$findings" | __mt_strip_control_chars
  fi
  local skipped
  skipped=$(jq -s '[.[] | select(.kind == "firewall-skipped")] | length' "${scratch}/rules.A.jsonl" "${scratch}/rules.B.jsonl")
  count=$(jq '[.[] | select(.finding != "ALREADY_OPEN" and .finding != "UNKNOWN_SECTION")] | length' <<< "$findings")
  echo -e "${CB_BLUE}ℹ️  $(jq -r 'group_by(.finding) | map("\(length) \(.[0].finding)") | join(", ") | if . == "" then "no findings" else . end' <<< "$findings"); ${skipped} tag-only firewall rules skipped.${C_RESET}" >&2
  if [ -s "${scratch}/unknown.jsonl" ]; then
    echo -e "${CB_YELLOW}⚠️  Some sources could not be read, so the verdict is unknown, not clear.${C_RESET}" >&2
  elif [ "$count" -eq 0 ]; then
    echo -e "${CB_GREEN}✅ Clear: no overlap and nothing newly admitted.${C_RESET}" >&2
  else
    echo -e "${CB_YELLOW}⚠️  ${count} finding(s) to resolve before peering.${C_RESET}" >&2
  fi
  echo -e "${C_DIM}${GCL_PEERING_FOOTER}${C_RESET}" >&2
  [ "$count" -eq 0 ]
}
