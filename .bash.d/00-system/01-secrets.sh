# shellcheck shell=bash
# ------------------------------------------
# Secrets Management
# ------------------------------------------
# ~/.bash.d/00-system/01-secrets.sh

SECRETS_VAR_NAME_REGEX='^[A-Za-z_][A-Za-z0-9_]*$'
SECRETS_NEAR_MISS_MAX=3
SECRETS_NEAR_MISS_MIN_LENGTH=6

#######################################
# System: Safely write or update one exported variable inside
# $SECRETS_FILE (~/secrets/secrets.sh), preserving every other line
# already in the file. Creates the file/directory (with restrictive
# permissions) if they don't exist yet.
# Arguments:
#   $1 - Variable name (e.g. GEMINI_API_KEY)
#   $2 - Value to store
# Globals:
#   SECRETS_DIR, SECRETS_FILE
#######################################
__mt_write_secret() {
  local var_name="$1" value="$2"

  mkdir -p "$SECRETS_DIR"
  chmod 700 "$SECRETS_DIR" 2> /dev/null

  if [ ! -f "$SECRETS_FILE" ]; then
    cat << 'HDR' > "$SECRETS_FILE"
#!/usr/bin/env bash
# Externalized MT DevOps Secrets
# Sourced by ~/.bash.d/00-system/00-config.sh on every shell startup and
# whenever config.yaml changes. Never tracked in git -- this directory
# lives outside ~/vcs entirely.
HDR
  fi
  chmod 600 "$SECRETS_FILE"

  local quoted_value
  printf -v quoted_value '%q' "$value"
  local new_line="export ${var_name}=${quoted_value}"

  if grep -q "^export ${var_name}=" "$SECRETS_FILE" 2> /dev/null; then
    local tmp_file
    tmp_file=$(mktemp)
    awk -v pat="^export ${var_name}=" -v line="$new_line" '
      $0 ~ pat { print line; next }
      { print }
    ' "$SECRETS_FILE" > "$tmp_file" && mv "$tmp_file" "$SECRETS_FILE"
  else
    # A missing trailing newline on the file's last line would otherwise
    # make this append land on the SAME physical line as it -- bash then
    # concatenates the two adjacent tokens with no separator, silently
    # corrupting whatever secret was already on that line.
    [ -s "$SECRETS_FILE" ] && [ -n "$(tail -c1 "$SECRETS_FILE")" ] && echo >> "$SECRETS_FILE"
    echo "$new_line" >> "$SECRETS_FILE"
  fi

  chmod 600 "$SECRETS_FILE"
}

#######################################
# System: Remove a secret's value from secrets.sh (and its paired
# variable, if it has one -- e.g. Bitbucket's token+email), unset it from
# the current shell, and clear its tracked metadata (created/expiry/
# last-used) so a later re-add starts a fresh history.
# Arguments:
#   $1 - Secret variable name
#   $2 - Paired variable name, if any (empty string if none)
# Globals:
#   SECRETS_FILE
#######################################
__mt_delete_secret() {
  local name="$1" paired="$2"

  if [ -f "$SECRETS_FILE" ]; then
    local tmp_file pattern="${name}${paired:+|${paired}}" grep_rc=0
    tmp_file=$(mktemp)
    grep -v -E "^export (${pattern})=" "$SECRETS_FILE" > "$tmp_file" || grep_rc=$?
    # grep exits 1 when no lines remain and above 1 on an error
    if [ "$grep_rc" -gt 1 ]; then
      rm -f "$tmp_file"
      echo -e "${CB_RED}🚨 Could not rewrite ${SECRETS_FILE}; ${name} was not removed.${C_RESET}" >&2
      return 1
    fi
    mv "$tmp_file" "$SECRETS_FILE"
    chmod 600 "$SECRETS_FILE"
  fi

  unset "${name?}"
  [ -n "$paired" ] && unset "${paired?}"

  python3 "$SECRETS_MANAGER" unregister "$name"
}

#######################################
# AI: Interactively add or update your Gemini API key
# Usage: mt-add-gemini-key
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports GEMINI_API_KEY into the current shell immediately.
#######################################
mt-add-gemini-key() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local key
  read -r -s -p "🔑 Enter your Gemini API key (input hidden): " key < /dev/tty
  echo

  if [ -z "$key" ]; then
    echo -e "${CB_YELLOW}⚠️  No key entered. Aborted.${C_RESET}"
    return 1
  fi

  __mt_write_secret "GEMINI_API_KEY" "$key"
  export GEMINI_API_KEY="$key"
  python3 "$SECRETS_MANAGER" register "GEMINI_API_KEY"
  echo -e "${CB_GREEN}✅ Gemini API key saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# Repo: Interactively add or update your NVD (National Vulnerability
# Database) API key -- optional, but without one mt-audit-deps's Maven
# branch (OWASP dependency-check) is throttled hard by NVD's public rate
# limit while it builds its local CVE database on first run, turning a
# few-minute wait into potentially much longer. Free to request at
# https://nvd.nist.gov/developers/request-an-api-key.
# Usage: mt-add-nvd-key
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports NVD_API_KEY into the current shell immediately.
#######################################
mt-add-nvd-key() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local key
  read -r -s -p "🔑 Enter your NVD API key (input hidden): " key < /dev/tty
  echo

  if [ -z "$key" ]; then
    echo -e "${CB_YELLOW}⚠️  No key entered. Aborted.${C_RESET}"
    return 1
  fi

  __mt_write_secret "NVD_API_KEY" "$key"
  export NVD_API_KEY="$key"
  python3 "$SECRETS_MANAGER" register "NVD_API_KEY"
  echo -e "${CB_GREEN}✅ NVD API key saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# AI: Interactively add or update your Claude API key
# Usage: mt-add-claude-key
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports CLAUDE_API_KEY into the current shell immediately.
#######################################
mt-add-claude-key() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local key
  read -r -s -p "🔑 Enter your Claude API key (input hidden): " key < /dev/tty
  echo

  if [ -z "$key" ]; then
    echo -e "${CB_YELLOW}⚠️  No key entered. Aborted.${C_RESET}"
    return 1
  fi

  __mt_write_secret "CLAUDE_API_KEY" "$key"
  export CLAUDE_API_KEY="$key"
  python3 "$SECRETS_MANAGER" register "CLAUDE_API_KEY"
  echo -e "${CB_GREEN}✅ Claude API key saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# System: Interactively add or update your Bitbucket API token, paired
# with the Atlassian account email it belongs to. Bitbucket's REST API
# authenticates API tokens via HTTP Basic Auth as <email>:<token> -- the
# token alone isn't enough to actually call the API, so both are always
# collected and stored together.
# Usage: mt-add-bitbucket-secret
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports BITBUCKET_API_KEY/BITBUCKET_EMAIL into the current shell
#   immediately.
#######################################
mt-add-bitbucket-secret() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local email
  read -r -p "📧 Atlassian account email: " email < /dev/tty
  if [ -z "$email" ]; then
    echo -e "${CB_YELLOW}⚠️  No email entered. Aborted.${C_RESET}"
    return 1
  fi

  local key
  read -r -s -p "🔑 Enter your Bitbucket API token (input hidden): " key < /dev/tty
  echo
  if [ -z "$key" ]; then
    echo -e "${CB_YELLOW}⚠️  No token entered. Aborted.${C_RESET}"
    return 1
  fi

  local expiry
  read -r -p "📅 Token expiry date, YYYY-MM-DD (leave blank if unknown): " expiry < /dev/tty
  if [ -n "$expiry" ] && ! [[ "$expiry" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    echo -e "${CB_YELLOW}⚠️  '$expiry' doesn't look like YYYY-MM-DD -- saving without an expiry date.${C_RESET}"
    expiry=""
  fi

  __mt_write_secret "BITBUCKET_EMAIL" "$email"
  __mt_write_secret "BITBUCKET_API_KEY" "$key"
  export BITBUCKET_EMAIL="$email"
  export BITBUCKET_API_KEY="$key"
  python3 "$SECRETS_MANAGER" register "BITBUCKET_API_KEY" "$expiry"
  echo -e "${CB_GREEN}🎉 Bitbucket credentials saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# System: Interactively add or update your Confluence Cloud credentials: the
# site hostname, the Atlassian account email and the API token. The conf-*
# commands need all three (site to find the tenant, email + token for the
# scoped-token gateway's Basic Auth).
# Usage: mt-add-confluence-secret
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports CONFLUENCE_SITE/CONFLUENCE_EMAIL/CONFLUENCE_API_TOKEN into
#   the current shell immediately.
#######################################
mt-add-confluence-secret() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local site
  read -r -p "🌐 Confluence site hostname (e.g. yourorg.atlassian.net): " site < /dev/tty
  site="${site#https://}"
  site="${site%%/*}"
  if ! [[ "$site" =~ ^[A-Za-z0-9.-]+$ ]]; then
    echo -e "${CB_YELLOW}⚠️  '$site' is not a valid hostname. Aborted.${C_RESET}"
    return 1
  fi

  local email
  read -r -p "📧 Atlassian account email: " email < /dev/tty
  if [ -z "$email" ]; then
    echo -e "${CB_YELLOW}⚠️  No email entered. Aborted.${C_RESET}"
    return 1
  fi

  local token
  read -r -s -p "🔑 Enter your Confluence API token (input hidden): " token < /dev/tty
  echo
  if [ -z "$token" ]; then
    echo -e "${CB_YELLOW}⚠️  No token entered. Aborted.${C_RESET}"
    return 1
  fi

  local expiry
  read -r -p "📅 Token expiry date, YYYY-MM-DD (leave blank if unknown): " expiry < /dev/tty
  if [ -n "$expiry" ] && ! [[ "$expiry" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    echo -e "${CB_YELLOW}⚠️  '$expiry' doesn't look like YYYY-MM-DD -- saving without an expiry date.${C_RESET}"
    expiry=""
  fi

  __mt_write_secret "CONFLUENCE_SITE" "$site"
  __mt_write_secret "CONFLUENCE_EMAIL" "$email"
  __mt_write_secret "CONFLUENCE_API_TOKEN" "$token"
  export CONFLUENCE_SITE="$site"
  export CONFLUENCE_EMAIL="$email"
  export CONFLUENCE_API_TOKEN="$token"
  __MT_CONFLUENCE_GATEWAY_URL=""
  python3 "$SECRETS_MANAGER" register "CONFLUENCE_API_TOKEN" "$expiry"
  echo -e "${CB_GREEN}🎉 Confluence credentials saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# System: Interactively add or update your Docker Hub credentials,
# paired with the account username -- Docker Hub authenticates pushes
# via 'docker login -u <username> --password-stdin', so both are always
# collected and stored together, same reasoning as Bitbucket's
# email+token pairing.
# Usage: mt-add-dockerhub-secret
# Globals:
#   Writes to ~/secrets/secrets.sh (never touches config.yaml or git)
#   and exports DOCKERHUB_USERNAME/DOCKERHUB_TOKEN into the current
#   shell immediately.
#######################################
mt-add-dockerhub-secret() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local username
  read -r -p "🐳 Docker Hub username: " username < /dev/tty
  if [ -z "$username" ]; then
    echo -e "${CB_YELLOW}⚠️  No username entered. Aborted.${C_RESET}"
    return 1
  fi

  local token
  read -r -s -p "🔑 Enter your Docker Hub access token (input hidden): " token < /dev/tty
  echo
  if [ -z "$token" ]; then
    echo -e "${CB_YELLOW}⚠️  No token entered. Aborted.${C_RESET}"
    return 1
  fi

  local expiry
  read -r -p "📅 Token expiry date, YYYY-MM-DD (leave blank if unknown): " expiry < /dev/tty
  if [ -n "$expiry" ] && ! [[ "$expiry" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    echo -e "${CB_YELLOW}⚠️  '$expiry' doesn't look like YYYY-MM-DD -- saving without an expiry date.${C_RESET}"
    expiry=""
  fi

  __mt_write_secret "DOCKERHUB_USERNAME" "$username"
  __mt_write_secret "DOCKERHUB_TOKEN" "$token"
  export DOCKERHUB_USERNAME="$username"
  export DOCKERHUB_TOKEN="$token"
  python3 "$SECRETS_MANAGER" register "DOCKERHUB_TOKEN" "$expiry"
  echo -e "${CB_GREEN}🎉 Docker Hub credentials saved to ~/secrets/secrets.sh and loaded into this shell.${C_RESET}"
}

#######################################
# System: Print the framework's supported-secrets registry as a
# colorized status table -- never displays secret values, only whether
# each is configured plus its tracked metadata (system, description,
# created/expiry/last-used dates).
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_print_table() {
  printf "\n${CB_BLUE}%-20s %-22s %-16s %-12s %-10s${C_RESET}\n" "SECRET" "SYSTEM" "STATUS" "EXPIRY" "LAST USED"
  echo -e "${CB_BLUE}--------------------------------------------------------------------------------${C_RESET}"

  local name system desc configured created expiry status days last_used
  while IFS='|' read -r name system desc configured created expiry status days last_used; do
    local status_label status_color
    if [ "$configured" != "true" ]; then
      status_label="Not Configured"
      status_color="${C_DIM}"
    else
      case "$status" in
        expired)
          status_label="EXPIRED"
          status_color="${CB_RED}"
          ;;
        expiring)
          status_label="Expires in ${days}d"
          status_color="${CB_YELLOW}"
          ;;
        *)
          status_label="Active"
          status_color="${CB_GREEN}"
          ;;
      esac
    fi
    printf "%-20s %-22s ${status_color}%-16s${C_RESET} %-12s %-10s\n" "$name" "$system" "$status_label" "${expiry:--}" "${last_used:--}"
  done < <(python3 "$SECRETS_MANAGER" list)

  echo -e "\n${C_DIM}Secret values are never shown. Use 'Add / Update' or 'Delete' from the mt-secrets menu to manage them.${C_RESET}"
}

#######################################
# System: fzf-pick one secret NAME from the full registry (configured or
# not), printing "NAME System" pairs but only ever returning the NAME
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_pick_name() {
  python3 "$SECRETS_MANAGER" list | awk -F'|' '{print $1 "\t" $2}' | fzf --delimiter="\t" --with-nth=1,2 --prompt="Select Secret > " | cut -f1
}

#######################################
# System: Add or update a secret -- fzf-picks any registered secret type
# (whether currently configured or not) and delegates to its own
# mt-add-*-key/mt-add-*-secret command, since each type may need
# different prompts (e.g. Bitbucket's paired email).
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_add_or_update() {
  local name
  name=$(__mt_secrets_pick_name)
  [ -z "$name" ] && return 0

  local desc_line add_cmd
  desc_line=$(python3 "$SECRETS_MANAGER" describe "$name")
  add_cmd="${desc_line%%|*}"
  "$add_cmd"
}

#######################################
# System: Delete a configured secret (and its paired variable, if any)
# by name, with no confirmation prompt of its own -- the caller (the
# interactive menu, or mt-secrets --delete) is responsible for
# confirming first. Silently no-ops if the name isn't in the registry.
# Arguments:
#   $1 - Secret variable name (e.g. GEMINI_API_KEY)
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_delete_by_name() {
  local name="$1"
  [ -z "$name" ] && return 1

  local desc_line paired
  desc_line=$(python3 "$SECRETS_MANAGER" describe "$name") || return 1
  paired="${desc_line#*|}"
  __mt_delete_secret "$name" "$paired" || return 1
  echo -e "${CB_GREEN}✅ ${name} removed.${C_RESET}"
}

#######################################
# System: fzf-pick a configured secret, confirm, then delete it via
# __mt_secrets_delete_by_name. The interactive counterpart to
# `mt-secrets --delete <name>`.
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_delete() {
  local name
  name=$(python3 "$SECRETS_MANAGER" list | awk -F'|' '$4=="true"{print $1"\t"$2}' | fzf --delimiter="\t" --with-nth=1,2 --prompt="Select Secret to Delete > " | cut -f1)
  [ -z "$name" ] && return 0

  echo -e "${CB_YELLOW}⚠️  This will remove ${name} (and its paired variable, if any) from secrets.sh.${C_RESET}"
  local reply
  read -r -p "Proceed? [y/N] " -n 1 reply < /dev/tty
  echo
  if [[ ! $reply =~ ^[Yy]$ ]]; then
    echo -e "${CB_YELLOW}🛑 Aborted.${C_RESET}"
    return 0
  fi

  __mt_secrets_delete_by_name "$name"
}

#######################################
# System: Run the real mt-add-*-key/mt-add-*-secret command for one
# registered secret name -- the non-interactive-selection counterpart
# to __mt_secrets_add_or_update (which fzf-picks the name itself). The
# add command it dispatches to still reads its value from /dev/tty, so
# this only works with a real attached terminal.
# Arguments:
#   $1 - Secret variable name (e.g. GEMINI_API_KEY)
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_add_by_name() {
  local name="$1"
  [ -z "$name" ] && return 1

  local desc_line add_cmd
  desc_line=$(python3 "$SECRETS_MANAGER" describe "$name") || return 1
  add_cmd="${desc_line%%|*}"
  "$add_cmd"
}

#######################################
# System: Show full metadata for one secret (system, features using it,
# expiry, last used) -- never the value itself
# Globals:
#   SECRETS_MANAGER
#######################################
__mt_secrets_info() {
  local name
  name=$(__mt_secrets_pick_name)
  [ -z "$name" ] && return 0

  local line
  line=$(python3 "$SECRETS_MANAGER" list | grep "^${name}|")
  local n system desc configured created expiry status days last_used
  IFS='|' read -r n system desc configured created expiry status days last_used <<< "$line"

  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e "${CB_CYAN} 🔐 ${n}${C_RESET}"
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e " ${CB_CYAN}System        ${C_RESET}: ${system}"
  echo -e " ${CB_CYAN}Used by       ${C_RESET}: ${desc}"
  if [ "$configured" = "true" ]; then
    echo -e " ${CB_CYAN}Configured    ${C_RESET}: ${CB_GREEN}Yes${C_RESET} (added ${created:-unknown})"
    local expiry_color="${CB_GREEN}" expiry_label="${expiry:-No expiry}"
    case "$status" in
      expired)
        expiry_color="${CB_RED}"
        expiry_label="${expiry} (EXPIRED)"
        ;;
      expiring)
        expiry_color="${CB_YELLOW}"
        expiry_label="${expiry} (${days}d remaining)"
        ;;
    esac
    echo -e " ${CB_CYAN}Expiry        ${C_RESET}: ${expiry_color}${expiry_label}${C_RESET}"
    echo -e " ${CB_CYAN}Last Used     ${C_RESET}: ${last_used:-Never}"
  else
    echo -e " ${CB_CYAN}Configured    ${C_RESET}: ${CB_YELLOW}No${C_RESET}"
  fi
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
}

#######################################
# System: Print up to SECRETS_NEAR_MISS_MAX exported variable names that
# resemble the given name, comma separated. Names are compared uppercased
# with underscores removed; equal names rank before containing ones, and
# containment needs a shorter name of at least SECRETS_NEAR_MISS_MIN_LENGTH.
# Arguments:
#   $1 - Variable name to match
# Globals:
#   SECRETS_NEAR_MISS_MAX, SECRETS_NEAR_MISS_MIN_LENGTH
# Outputs:
#   Comma separated names, or nothing
#######################################
__mt_secrets_near_misses() {
  local __wanted="$1" __wanted_key __candidate __key
  local __exact=() __partial=() __matches=()
  __wanted_key="${__wanted^^}"
  __wanted_key="${__wanted_key//_/}"
  [ -z "$__wanted_key" ] && return 0

  while IFS= read -r __candidate; do
    [ "$__candidate" = "$__wanted" ] && continue
    __key="${__candidate^^}"
    __key="${__key//_/}"
    [ -z "$__key" ] && continue
    if [ "$__key" = "$__wanted_key" ]; then
      __exact+=("$__candidate")
    elif ((${#__key} >= SECRETS_NEAR_MISS_MIN_LENGTH && ${#__wanted_key} >= SECRETS_NEAR_MISS_MIN_LENGTH)) &&
      [[ "$__key" == *"$__wanted_key"* || "$__wanted_key" == *"$__key"* ]]; then
      __partial+=("$__candidate")
    fi
  done < <(compgen -e)

  __matches=("${__exact[@]}" "${__partial[@]}")
  [ "${#__matches[@]}" -eq 0 ] && return 0

  local __joined
  printf -v __joined '%s, ' "${__matches[@]:0:SECRETS_NEAR_MISS_MAX}"
  printf '%s\n' "${__joined%, }"
}

#######################################
# System: Report whether each named variable is set after sourcing
# $SECRETS_FILE in a subshell. Values are never expanded or printed.
# Arguments:
#   $@ - Variable names
# Globals:
#   SECRETS_FILE, SECRETS_VAR_NAME_REGEX
# Returns:
#   0 if every name is set, 1 if any is empty or missing, or on bad usage
# Outputs:
#   name<TAB>set|empty|missing[<TAB>did you mean: A, B]
#######################################
__mt_secrets_check() {
  if [ "$#" -eq 0 ]; then
    echo -e "${CB_RED}🚨 Usage: mt-secrets --check <NAME>...${C_RESET}" >&2
    return 1
  fi

  local __name
  for __name in "$@"; do
    if ! [[ "$__name" =~ $SECRETS_VAR_NAME_REGEX ]]; then
      echo -e "${CB_RED}🚨 Invalid variable name: ${__name}${C_RESET}" >&2
      return 1
    fi
  done

  if [ ! -f "$SECRETS_FILE" ]; then
    echo -e "${CB_YELLOW}⚠️  ${SECRETS_FILE} not found -- checking the current environment only.${C_RESET}" >&2
  elif [ ! -r "$SECRETS_FILE" ]; then
    echo -e "${CB_YELLOW}⚠️  ${SECRETS_FILE} is not readable -- checking the current environment only.${C_RESET}" >&2
  fi

  (
    __names=("$@")
    # shellcheck disable=SC1090
    [ -r "$SECRETS_FILE" ] && source "$SECRETS_FILE" > /dev/null 2>&1

    __result=0
    for __name in "${__names[@]}"; do
      if [ -n "${!__name:+x}" ]; then
        printf '%s\tset\n' "$__name"
        continue
      fi
      __state="missing"
      [ -n "${!__name+x}" ] && __state="empty"
      __result=1
      __hint=$(__mt_secrets_near_misses "$__name")
      printf '%s\t%s%s\n' "$__name" "$__state" "${__hint:+$'\t'did you mean: ${__hint}}"
    done
    exit "$__result"
  )
}

#######################################
# System: Prompt for space separated variable names and check them
# Globals:
#   SECRETS_FILE
#######################################
__mt_secrets_check_prompt() {
  local names=()
  read -r -a names -p "Variable names (space separated): " < /dev/tty
  if [ "${#names[@]}" -eq 0 ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  __mt_secrets_check "${names[@]}"
}

#######################################
# System: Interactive menu for managing the framework's supported
# secrets (currently Gemini, Claude, Bitbucket, Docker Hub) -- add/update, delete,
# and view metadata (system, features using it, expiry, last used).
# Secret VALUES are never displayed, only whether each is configured.
# Usage: mt-secrets [--add <name>] [--delete <name>] [--check <NAME>...]
# Options:
#   --add <name>      Run the real add/update command for one registered
#                      secret name directly (no fzf picker) -- still
#                      prompts for the value itself on /dev/tty, so this
#                      needs a real attached terminal.
#   --delete <name>   Delete one configured secret by name, no fzf
#                      picker and no confirmation prompt of its own --
#                      the caller is responsible for confirming first.
#   --check <NAME>... Report each variable as set, empty or missing after
#                      sourcing secrets.sh in a subshell, suggesting
#                      similarly named variables. Non-interactive; takes
#                      every remaining argument as a name.
#   -h, --help        Show this help menu
# Returns:
#   --check: 0 if every name is set, 1 if any is empty or missing, or on
#   bad usage
# Outputs:
#   --check: name<TAB>set|empty|missing[<TAB>did you mean: A, B]
#######################################
mt-secrets() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local add_name="" delete_name=""
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --add)
        add_name="$2"
        shift
        ;;
      --delete)
        delete_name="$2"
        shift
        ;;
      --check)
        shift
        __mt_secrets_check "$@"
        return $?
        ;;
      *)
        echo -e "${CB_RED}🚨 Unknown option: $1${C_RESET}"
        return 1
        ;;
    esac
    shift
  done

  if [ -n "$add_name" ]; then
    __mt_secrets_add_by_name "$add_name"
    return $?
  fi

  if [ -n "$delete_name" ]; then
    __mt_secrets_delete_by_name "$delete_name"
    return $?
  fi

  __mt_menu_submenu "🔐 Secrets Manager" \
    "List Secrets" __mt_secrets_print_table \
    "Add / Update a Secret" __mt_secrets_add_or_update \
    "Delete a Secret" __mt_secrets_delete \
    "View Secret Info" __mt_secrets_info \
    "Check Secret Variables (mt-secrets --check)" __mt_secrets_check_prompt
}
