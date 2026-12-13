# shellcheck shell=bash disable=SC2119,SC2120
# ------------------------------------------
# MyTools Documentation & Runner
# ------------------------------------------
# ~/.bash.d/03-mytools/05-mytools.sh

#######################################
# System: Run find over the framework's shell scripts, leaving out hidden
# folders: other tools write there, and the loader in .bashrc skips them too
# Arguments:
#   $1 - Base directory path (.bash.d)
#   $2... - Further find tests and the action; an action is required
# Returns:
#   find's exit code
#######################################
__mt_find_bashd_scripts() {
  local dir="$1"
  shift
  find -L "$dir" -mindepth 1 -type d -name '.*' -prune -o -type f -name '*.sh' "$@"
}

#######################################
# System: Get latest modification timestamp across all shell scripts
# Arguments:
#   $1 - Base directory path (.bash.d)
# Outputs:
#   Prints highest epoch timestamp to STDOUT
#######################################
__bashd_latest_mod() {
  local bashd_dir="$1"
  if [ "$OS_FAMILY" = "macos" ]; then
    __mt_find_bashd_scripts "$bashd_dir" -exec stat -f '%m' {} \; 2> /dev/null | sort -n | tail -1
  else
    __mt_find_bashd_scripts "$bashd_dir" -printf '%T@\n' 2> /dev/null | sort -n | tail -1
  fi
}

#######################################
# System: Rebuild mytools TSV index and formatted cache
#######################################
__rebuild_mytools_cache() {
  local bashd_dir="$HOME/.bash.d"
  mkdir -p "$CACHE_DIR" 2> /dev/null
  local cache_file="$CACHE_DIR/.mt_cache"
  local tsv_index="$CACHE_DIR/.mt_data.tsv"
  local time_file="${cache_file}.time"

  local raw_tsv
  raw_tsv=$(__mt_find_bashd_scripts "$bashd_dir" -exec awk -f "$bashd_dir/lib/awk/mytools.awk" {} +)

  echo "$raw_tsv" | sort -t$'\t' -k1,1r -k2,2f -k3,3f > "$tsv_index"

  {
    echo -e "${CB_BLUE}==========================================================${C_RESET}"
    echo -e "${CB_BLUE}                   MY CUSTOM BASH TOOLS                   ${C_RESET}"
    echo -e "${CB_BLUE}==========================================================${C_RESET}\n"

    local current_cat="" current_type=""

    # The TSV has a 5th column (source FILENAME, used elsewhere for flag
    # completion) that this listing never displays -- naming it here
    # (rather than leaving read to fold it onto $desc, its default
    # behavior when a line has more fields than named variables) is what
    # actually keeps every file path off this output.
    while IFS=$'\t' read -r type cat name desc _source_file; do
      [ -z "$name" ] && continue

      if [ "$type" != "$current_type" ]; then
        current_type="$type"
        current_cat=""
        [ "$type" = "func" ] && echo -e "${CB_BLUE}▶ FUNCTIONS${C_RESET}" || echo -e "\n${CB_BLUE}▶ ALIASES${C_RESET}"
      fi

      if [ "$cat" != "$current_cat" ]; then
        current_cat="$cat"
        echo -e "\n  ${CB_YELLOW}[${cat}]${C_RESET}"
      fi

      printf "    ${C_DIM}•${C_RESET} ${CB_CYAN}%-24s${C_RESET} ${C_DIM}→${C_RESET} ${C_WHITE}%s${C_RESET}\n" "$name" "$desc"
    done < "$tsv_index"
    echo ""
  } > "$cache_file"

  local latest_mod
  latest_mod=$(__bashd_latest_mod "$bashd_dir")
  echo "$latest_mod" > "$time_file"
}

#######################################
# MyTools: Primary runner and documentation index
#######################################
mytools() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }

  local bashd_dir="$HOME/.bash.d"
  local cache_file="$CACHE_DIR/.mt_cache"
  local time_file="${cache_file}.time"
  local latest_mod
  latest_mod=$(__bashd_latest_mod "$bashd_dir")

  if [ ! -f "$cache_file" ] || [ ! -f "$time_file" ] || [ "$(command cat "$time_file" 2> /dev/null)" != "$latest_mod" ]; then
    __rebuild_mytools_cache
  fi
  cat "$cache_file"
}

#######################################
# MyTools: Central dispatcher -- run any framework command as `mt <name>`
# instead of typing its full `mt-<name>` form. Bare `mt` (no arguments)
# keeps today's behavior and prints the full command listing via mytools.
# Usage: mt <subcommand> [args...]
#######################################
mt() {
  if [ $# -eq 0 ]; then
    mytools
    return $?
  fi

  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "mt"
    return 0
  fi

  local subcmd="$1"
  shift

  if [[ ! "$subcmd" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]; then
    echo -e "${CB_RED}🚨 Error: invalid subcommand '$subcmd'.${C_RESET}"
    return 1
  fi

  local target_cmd="mt-${subcmd}"
  local kind
  kind=$(type -t "$target_cmd" 2> /dev/null)

  case "$kind" in
    function)
      "$target_cmd" "$@"
      ;;
    alias)
      # target_cmd was just built from a regex-validated, alnum/-/_-only
      # subcmd and confirmed by `type -t` to be a real registered alias,
      # so it is safe to re-parse here -- this is the only way to invoke
      # an alias whose name is held in a variable (bash does not expand
      # aliases through indirection).
      eval "$target_cmd \"\$@\""
      ;;
    *)
      echo -e "${CB_RED}🚨 Error: Framework command '${target_cmd}' not found.${C_RESET}"
      echo -e "${C_DIM}Run 'mt lookup ${subcmd}' or 'mt cat' to discover available tools.${C_RESET}"
      return 1
      ;;
  esac
}

#######################################
# MyTools: Try delegating `mt <subcmd> <TAB>` completion to a dedicated
# completion function already registered on the target command (e.g.
# `mt lookup <TAB>` delegates to _mt_lookup_completions)
# Arguments:
#   $1 - Resolved target command name (e.g. mt-lookup)
# Returns:
#   0 if delegation ran and COMPREPLY was populated, 1 if nothing to delegate to
#######################################
__mt_dispatcher_delegate_completion() {
  local target_cmd="$1"
  local comp_spec
  comp_spec=$(complete -p "$target_cmd" 2> /dev/null) || return 1

  local comp_func="" prev="" word
  for word in $comp_spec; do
    [ "$prev" = "-F" ] && comp_func="$word"
    prev="$word"
  done
  [ -z "$comp_func" ] && return 1
  type "$comp_func" > /dev/null 2>&1 || return 1

  local -a orig_words=("${COMP_WORDS[@]}")
  local orig_cword="$COMP_CWORD"

  COMP_WORDS=("$target_cmd" "${orig_words[@]:2}")
  COMP_CWORD=$((orig_cword - 1))

  "$comp_func"

  COMP_WORDS=("${orig_words[@]}")
  COMP_CWORD="$orig_cword"
  return 0
}

#######################################
# MyTools: Scrape one specific command's "Options:" doc-comment block for
# its flag tokens -- a completion fallback for commands with no dedicated
# completion function registered. Scoped to the exact target (mirroring
# mt-help's own boundary technique) since a file can define several
# commands, each with its own Options block.
# Arguments:
#   $1 - Path to the .sh file containing the command's definition
#   $2 - Exact command/alias name to scope the scrape to (e.g. mt-export)
#######################################
__mt_dispatcher_scrape_flags() {
  local file_path="$1" target_cmd="$2"
  local awk_script="$HOME/.bash.d/lib/awk/scrape_command_flags.awk"
  awk -v target="$target_cmd" -f "$awk_script" "$file_path" 2> /dev/null
}

#######################################
# MyTools: Tab-completion for the `mt` subcommand dispatcher. Completes the
# subcommand name itself at word 1, then either delegates to the target
# command's own completion function or falls back to scraping its
# "# Options:" doc block for flags
#######################################
_mt_dispatcher_completions() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  local tsv="$CACHE_DIR/.mt_data.tsv"

  if [ "$COMP_CWORD" -eq 1 ]; then
    [ -f "$tsv" ] || return 0
    local subcmds
    subcmds=$(awk -F'\t' '$1 == "func" || $1 == "alias" { print $3 }' "$tsv" | grep '^mt-' | sed 's/^mt-//' | sort -u)
    mapfile -t COMPREPLY < <(compgen -W "$subcmds" -- "$cur")
    return 0
  fi

  local subcmd="${COMP_WORDS[1]}"
  local target_cmd="mt-${subcmd}"
  type "$target_cmd" > /dev/null 2>&1 || return 0

  __mt_dispatcher_delegate_completion "$target_cmd" && return 0

  if [[ "$cur" == -* ]] && [ -f "$tsv" ]; then
    local file_path
    file_path=$(awk -F'\t' -v n="$target_cmd" '$3 == n { print $5; exit }' "$tsv")
    if [ -n "$file_path" ] && [ -f "$file_path" ]; then
      local flags
      flags=$(__mt_dispatcher_scrape_flags "$file_path" "$target_cmd")
      mapfile -t COMPREPLY < <(compgen -W "$flags" -- "$cur")
    fi
  fi
}
complete -F _mt_dispatcher_completions mt

#######################################
# MyTools: List all available command categories
#######################################
#######################################
# MyTools: List categories, functions, aliases, or a specific category's tools
# Usage: mt-list [category] [-f|--func] [-a|--alias]
# Arguments:
#   [category]   Category name -- list tools within it
#   -f, --func   List all documented shell functions
#   -a, --alias  List all documented shell aliases
#   (none)       List all available categories
#######################################
mt-list() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mytools > /dev/null

  case "$1" in
    "")
      echo -e "\n${CB_BLUE}▶ AVAILABLE CATEGORIES${C_RESET}"
      cut -f2 "$CACHE_DIR/.mt_data.tsv" 2> /dev/null | sort -u | while read -r cat; do
        [ -n "$cat" ] && echo -e "  ${CB_YELLOW}[${cat}]${C_RESET}"
      done
      echo ""
      ;;
    -f | --func)
      echo -e "\n${CB_BLUE}▶ FUNCTIONS${C_RESET}\n"
      awk -F'\t' -v dim="$C_DIM" -v cyan="$CB_CYAN" -v yellow="$CB_YELLOW" -v white="$C_WHITE" -v rst="$C_RESET" '$1 == "func" { printf "  %s•%s %s%-24s%s (%s%s%s) %s→%s %s%s%s\n", dim, rst, cyan, $3, rst, yellow, $2, rst, dim, rst, white, $4, rst }' "$CACHE_DIR/.mt_data.tsv"
      echo ""
      ;;
    -a | --alias)
      echo -e "\n${CB_BLUE}▶ ALIASES${C_RESET}\n"
      awk -F'\t' -v dim="$C_DIM" -v cyan="$CB_CYAN" -v yellow="$CB_YELLOW" -v white="$C_WHITE" -v rst="$C_RESET" '$1 == "alias" { printf "  %s•%s %s%-24s%s (%s%s%s) %s→%s %s%s%s\n", dim, rst, cyan, $3, rst, yellow, $2, rst, dim, rst, white, $4, rst }' "$CACHE_DIR/.mt_data.tsv"
      echo ""
      ;;
    *)
      local target_cat="${1,,}"
      echo -e "\n${CB_BLUE}▶ CATEGORY: ${1}${C_RESET}\n"
      awk -F'\t' -v target="$target_cat" -v dim="$C_DIM" -v cyan="$CB_CYAN" -v white="$C_WHITE" -v rst="$C_RESET" 'tolower($2) == target { printf "  %s•%s %s%-24s%s %s→%s %s%s%s\n", dim, rst, cyan, $3, rst, dim, rst, white, $4, rst }' "$CACHE_DIR/.mt_data.tsv"
      echo ""
      ;;
  esac
}

#######################################
# MyTools: List all available command categories (shortcut for `mt-list`)
#######################################
mt-cats() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mt-list
}

#######################################
# MyTools: List all tools within a specific category (shortcut for `mt-list <category>`)
# Arguments:
#   $1 - Category name
#######################################
mt-cat() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  [ -z "$1" ] && {
    echo "Usage: mt-cat <category>"
    mt-cats
    return 1
  }
  mt-list "$1"
}

#######################################
# MyTools: List all documented shell functions (shortcut for `mt-list --func`)
#######################################
mt-funcs() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mt-list --func
}

#######################################
# MyTools: List all documented shell aliases (shortcut for `mt-list --alias`)
#######################################
mt-aliases() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mt-list --alias
}

#######################################
# MyTools: Interactive fuzzy-finder to select and execute a command
#######################################
mt-run() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mytools > /dev/null
  local selected
  selected=$(awk -F'\t' '{ printf "%-24s │ %-20s │ %s\n", $3, $2, $4 }' "$CACHE_DIR/.mt_data.tsv" | fzf --ansi --prompt="Run Tool > " --header="COMMAND                  │ CATEGORY             │ DESCRIPTION")
  if [ -n "$selected" ]; then
    local cmd_name
    cmd_name=$(echo "$selected" | awk '{print $1}')
    echo -e "${CB_GREEN}🚀 Executing:${C_RESET} ${cmd_name}"
    eval "$cmd_name"
  fi
}

#######################################
# MyTools: Search through available mytools commands with tab-completion
# Usage: mt-lookup [-i|--interactive] [-v|--verbose] [keyword]
# Arguments:
#   -i, --interactive  Open an fzf menu to select a tool
#   -v, --verbose      Open interactive menu and print the full code using mt-help -v
#   $1                 Search term or command name
#######################################
mt-lookup() {
  local interactive=false
  local verbose=false
  local query=""

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -i | --interactive) interactive=true ;;
      -v | --verbose) verbose=true ;;
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -*)
        echo -e "${CB_RED}🚨 Unknown option: $1${C_RESET}"
        echo "Usage: mt-lookup [-i|--interactive] [-v|--verbose] [keyword]"
        return 1
        ;;
      *) query="$1" ;;
    esac
    shift
  done

  mytools > /dev/null
  local tsv_file="$CACHE_DIR/.mt_data.tsv"

  # Trigger the menu if -i or -v is passed
  if [ "$interactive" = true ] || [ "$verbose" = true ]; then
    local selected
    if [ -n "$query" ]; then
      selected=$(awk -F'\t' -v q="${query,,}" 'tolower($0) ~ q { printf "%-24s │ %-20s │ %s\n", $3, $2, $4 }' "$tsv_file" | fzf --ansi --prompt="Select Tool > " --header="COMMAND                  │ CATEGORY             │ DESCRIPTION")
    else
      selected=$(awk -F'\t' '{ printf "%-24s │ %-20s │ %s\n", $3, $2, $4 }' "$tsv_file" | fzf --ansi --prompt="Select Tool > " --header="COMMAND                  │ CATEGORY             │ DESCRIPTION")
    fi

    if [ -n "$selected" ]; then
      local cmd_name
      cmd_name=$(echo "$selected" | awk '{print $1}')
      if [ "$verbose" = true ]; then
        mt-help -v "$cmd_name"
      else
        mt-help "$cmd_name"
      fi
    fi
  else
    if [ -z "$query" ]; then
      echo "Usage: mt-lookup [-i|--interactive] [-v|--verbose] <keyword|command>"
      return 1
    fi
    # Standard non-interactive output
    awk -F'\t' -v q="${query,,}" -v dim="$C_DIM" -v cyan="$CB_CYAN" -v yellow="$CB_YELLOW" -v white="$C_WHITE" -v rst="$C_RESET" 'tolower($0) ~ q { printf "  %s•%s %s%-24s%s (%s%s%s) %s→%s %s%s%s\n", dim, rst, cyan, $3, rst, yellow, $2, rst, dim, rst, white, $4, rst }' "$tsv_file"
  fi
}

#######################################
# MyTools: Search through available mytools commands (Alias)
#######################################
alias mt-search='mt-lookup'

_mt_lookup_completions() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  local tsv="$CACHE_DIR/.mt_data.tsv"
  if [ -f "$tsv" ]; then
    local candidates
    candidates=$(awk -F'\t' '{print $3 "\n" $2}' "$tsv" | sort -u)
    mapfile -t COMPREPLY < <(compgen -W "$candidates" -- "$cur")
  fi
}
complete -F _mt_lookup_completions mt-lookup mt-search

#######################################
# MyTools: Interactive fuzzy-finder to search for a command
#######################################
mt-fzf() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  mytools > /dev/null
  local selected
  selected=$(awk -F'\t' '{ printf "%-24s │ %-20s │ %s\n", $3, $2, $4 }' "$CACHE_DIR/.mt_data.tsv" | fzf --ansi --prompt="Search MyTools > " --header="COMMAND                  │ CATEGORY             │ DESCRIPTION")
  [ -n "$selected" ] && echo "$selected" | awk '{print $1}'
}

#######################################
# MyTools: Display active framework configuration variables
#######################################
mt-config() {
  [[ "$1" == "-h" || "$1" == "--help" ]] && {
    mt-help "${FUNCNAME[0]}"
    return 0
  }
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e "${CB_BLUE}                ACTIVE CONFIGURATION                      ${C_RESET}"
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e " ${CB_CYAN}DEFAULT_AI        ${C_RESET}: ${DEFAULT_AI:-gemini}"
  echo -e " ${CB_CYAN}GEMINI_VERSION    ${C_RESET}: ${GEMINI_VERSION:-gemini-1.5-pro}"
  echo -e " ${CB_CYAN}CLAUDE_VERSION    ${C_RESET}: ${CLAUDE_VERSION:-claude-sonnet-5}"
  echo -e " ${CB_CYAN}CLAUDE_CODE_MODEL ${C_RESET}: ${CLAUDE_CODE_VERSION:-<claude CLI default>}"
  echo -e " ${CB_CYAN}VCS_ROOT          ${C_RESET}: ${VCS_ROOT}"
  echo -e " ${CB_CYAN}VCS_PERSONAL      ${C_RESET}: ${VCS_PERSONAL}"
  echo -e " ${CB_CYAN}DOTFILES_DIR      ${C_RESET}: ${DOTFILES_DIR:-$SYNC_REPO_DIR}"
  echo -e " ${CB_CYAN}AI_WORKSPACE      ${C_RESET}: ${AI_WORKSPACE_DIR}"
  echo -e " ${CB_CYAN}EXPORT_DIR        ${C_RESET}: ${EXPORT_DIR:-/tmp/exports}"
  echo -e " ${CB_CYAN}BACKUP_DIR        ${C_RESET}: ${BACKUP_DIR:-~/backups}"
  echo -e " ${CB_CYAN}AUTO_CLEANUP      ${C_RESET}: ${AUTO_CLEANUP_EXPORTS:-false} (${AUTO_CLEANUP_DAYS:-7} days)"
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
}

#######################################
# MyTools: Display detailed help and source code for a command
# Usage: mt-help [-v|--verbose] <command>
# Arguments:
#   $1 - Command name or keyword
#######################################
mt-help() {
  local show_code=false
  local target=""

  # Parse Arguments
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -v | --verbose) show_code=true ;;
      -h | --help)
        echo -e "${CB_BLUE}Usage:${C_RESET} mt-help [-v|--verbose] <command>"
        return 0
        ;;
      -*)
        echo -e "${CB_RED}🚨 Unknown option: $1${C_RESET}"
        echo "Usage: mt-help [-v|--verbose] <command>"
        return 1
        ;;
      *) target="$1" ;;
    esac
    shift
  done

  [ -z "$target" ] && {
    echo "Usage: mt-help [-v|--verbose] <command>"
    return 1
  }

  __render_help() {
    local cmd="$1"
    local fpath="$2"
    local show_code="$3"

    echo -e "${CB_BLUE}==========================================================${C_RESET}"
    echo -e "${CB_CYAN} 🛠️  ${cmd}${C_RESET}"
    echo -e "${CB_BLUE}==========================================================${C_RESET}"
    echo -e "${CB_YELLOW} 📄 File: ${C_RESET} $(wslpath -m "$fpath" 2> /dev/null || echo "$fpath")"
    echo -e "${CB_BLUE}----------------------------------------------------------${C_RESET}"

    # Use AWK to cleanly separate the docstring from the codeblock
    local raw_data
    raw_data=$(awk -v target="$cmd" -f "$HOME/.bash.d/lib/awk/mt_render_help.awk" "$fpath")

    local docstring="${raw_data%%---MT_CODE_DELIMITER---*}"
    local codeblock="${raw_data#*---MT_CODE_DELIMITER---}"

    # Parse and colorize the documentation string
    local section="desc"
    while IFS= read -r line; do
      [ -z "$line" ] && continue

      # Catch Headers (Usage:, Options:, Arguments:, etc.)
      if [[ "$line" =~ ^(Usage|Options|Arguments|Returns|Outputs|Globals): ]]; then
        echo -e "\n${CB_CYAN}▶ ${line}${C_RESET}"
        section="details"
      elif [ "$section" = "desc" ]; then
        # Main description text is standard white
        echo -e "${C_WHITE}${line}${C_RESET}"
      else
        # In details sections, look for flags starting with a dash
        if [[ "$line" =~ ^[[:space:]]*- ]]; then
          # Color the flag yellow, and the description dim text
          echo -e "  ${CB_YELLOW}${line%%  *}${C_RESET}  ${C_DIM}${line#*  }${C_RESET}"
        else
          echo -e "  ${C_DIM}${line}${C_RESET}"
        fi
      fi
    done <<< "$docstring"

    # Only show source code if the flag was provided
    if [ "$show_code" = true ] && [ -n "$codeblock" ]; then
      echo -e "\n${CB_BLUE}▶ SOURCE CODE${C_RESET}"
      echo -e "${CB_BLUE}----------------------------------------------------------${C_RESET}"
      if command -v "$BAT_BIN" > /dev/null 2>&1; then
        echo "$codeblock" | "$BAT_BIN" --language=bash --style=plain --paging=never 2> /dev/null
      else
        echo -e "${C_DIM}${codeblock}${C_RESET}"
      fi
    fi
    echo -e "${CB_BLUE}==========================================================${C_RESET}"
  }

  local file_path
  file_path=$(grep -rlE "^(alias ${target}=|${target}\(\)[ \t]*\{)" "$HOME/.bash.d/" 2> /dev/null | head -n 1)
  if [ -n "$file_path" ]; then
    __render_help "$target" "$file_path" "$show_code"
    return 0
  fi

  mytools > /dev/null
  local tsv_file="$CACHE_DIR/.mt_data.tsv"
  local candidates=()

  if [ -f "$tsv_file" ]; then
    while read -r match; do
      [ -n "$match" ] && candidates+=("$match")
    done < <(awk -F'\t' -v q="${target,,}" 'tolower($3) ~ q { print $3 }' "$tsv_file" | sort -u)
  fi

  local count="${#candidates[@]}"

  if [ "$count" -eq 1 ]; then
    local single_target="${candidates[0]}"
    file_path=$(grep -rlE "^(alias ${single_target}=|${single_target}\(\)[ \t]*\{)" "$HOME/.bash.d/" 2> /dev/null | head -n 1)
    if [ -n "$file_path" ]; then
      __render_help "$single_target" "$file_path" "$show_code"
      return 0
    fi
  elif [ "$count" -gt 1 ]; then
    echo -e "${CB_YELLOW}⚠️  No exact match found for '${target}'. Did you mean one of these?${C_RESET}\n"
    for cand in "${candidates[@]}"; do
      echo -e "  ${C_DIM}•${C_RESET} ${CB_CYAN}${cand}${C_RESET}"
    done
    echo ""
    return 0
  fi

  echo -e "${CB_RED}🚨 Error: '${target}' is not a recognized custom MyTools command.${C_RESET}"
  return 1
}

_mt_cat_completions() {
  local IFS=$'\n'
  local cats
  cats=$(cut -f2 "$CACHE_DIR/.mt_data.tsv" 2> /dev/null | sort -u)
  mapfile -t COMPREPLY < <(compgen -W "$cats" -- "${COMP_WORDS[COMP_CWORD]}")
}
complete -F _mt_cat_completions mt-cat mt-list

_mt_help_completions() {
  local tools
  tools=$(cut -f3 "$CACHE_DIR/.mt_data.tsv" 2> /dev/null)
  mapfile -t COMPREPLY < <(compgen -W "$tools" -- "${COMP_WORDS[COMP_CWORD]}")
}
complete -F _mt_help_completions mt-help

#######################################
# System: Print the current local version of the terminal profile
#######################################
mt-get-version() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  if [ -f "$VERSION_FILE" ]; then
    local current_version
    current_version=$(command cat "$VERSION_FILE")
    echo -e "${CB_CYAN}Profile Version:${C_RESET} ${current_version}"
  elif [ -n "$DOTFILES_DIR" ] && [ -d "$DOTFILES_DIR/.git" ] && command -v git > /dev/null 2>&1; then
    local current_version
    current_version=$(git -C "$DOTFILES_DIR" describe --tags --abbrev=0 2> /dev/null || echo "Local")
    echo -e "${CB_CYAN}Profile Version:${C_RESET} ${current_version}"
  elif [ -n "$SYNC_REPO_DIR" ] && [ -d "$SYNC_REPO_DIR/.git" ] && command -v git > /dev/null 2>&1; then
    local current_version
    current_version=$(git -C "$SYNC_REPO_DIR" describe --tags --abbrev=0 2> /dev/null || echo "Local")
    echo -e "${CB_CYAN}Profile Version:${C_RESET} ${current_version}"
  else
    echo -e "${CB_CYAN}Profile Version:${C_RESET} Local (Unversioned/Standalone)"
  fi
}

#######################################
# System: Forcefully clear and rebuild all background caches (.env, mytools, updates)
#######################################
mt-refresh-caches() {
  # Self-heal missing cache directories (e.g., after clean git clone or update)
  mkdir -p "$CACHE_DIR" "$LOG_DIR" "$CONFIG_DIR"

  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  echo -e "${CB_YELLOW}🧹 Clearing background caches...${C_RESET}"
  rm -f "$CACHE_DIR/.env.cache"
  rm -f "$HOME/.bash.d/config/.env.cache" # stray pre-fix location, harmless no-op once cleaned up
  # Legacy pre-migration cache locations (harmless no-op post-migration)
  rm -f "$HOME/.bash.d/.mt_cache" "$HOME/.bash.d/.mt_cache.time" "$HOME/.bash.d/.mt_data.tsv" 2> /dev/null
  rm -f "$HOME/.bash.d/.zoxide_cache.sh" "$HOME/.bash.d/.update_check_cache" "$HOME/.bash.d/.update_pending" 2> /dev/null
  rm -f "$HOME/.bash.d/.profile_update_cache" "$HOME/.bash.d/.profile_update_pending" 2> /dev/null
  rm -f "$CACHE_DIR/.mt_cache" "$CACHE_DIR/.mt_cache.time" "$CACHE_DIR/.mt_data.tsv"
  rm -f "$CACHE_DIR/.update_check_cache" "$CACHE_DIR/.update_pending"
  rm -f "$CACHE_DIR/.zoxide_cache.sh"
  rm -f "$CACHE_DIR/.profile_update_cache" "$CACHE_DIR/.profile_update_pending"
  rm -f "$CACHE_DIR/.kubectl_completion.bash"
  rm -f "$CACHE_DIR/.deps_check_cache" "$CACHE_DIR/.deps_pending"

  echo -e "${CB_BLUE}🔄 Rebuilding configurations and tool indexes...${C_RESET}"
  if [ -f "$HOME/.bash.d/lib/python/config_manager.py" ]; then
    mkdir -p "$CACHE_DIR" "$LOG_DIR" "$CONFIG_DIR"
    python3 "$HOME/.bash.d/lib/python/config_manager.py" load-env > "$CACHE_DIR/.env.cache"
    chmod 600 "$CACHE_DIR/.env.cache" 2> /dev/null
  fi

  __rebuild_mytools_cache

  source "$HOME/.bashrc"
  echo -e "${CB_GREEN}✅ All system caches refreshed successfully.${C_RESET}"
}

#######################################
# System: Display a unified health check and status dashboard
# Usage: mt-status [-j|--json]
# Options:
#   -j, --json   Print the same data as one JSON object instead of the
#                colorized dashboard (for scripts/editor integrations)
#   -h, --help   Show this help menu
#######################################
mt-status() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  local json_mode=false
  [[ "$1" == "-j" || "$1" == "--json" ]] && json_mode=true

  local current_version="Local"
  [ -f "$VERSION_FILE" ] && current_version=$(tr -d '[:space:]' < "$VERSION_FILE")

  local repo_dir="${DOTFILES_DIR:-$SYNC_REPO_DIR}"
  local repo_initialized=false repo_branch="" repo_changes=0
  if [ -n "$repo_dir" ] && [ -d "$repo_dir/.git" ]; then
    repo_initialized=true
    repo_branch=$(git -C "$repo_dir" branch --show-current 2> /dev/null)
    repo_changes=$(git -C "$repo_dir" status --porcelain 2> /dev/null | wc -l)
  fi

  local docker_running=false docker_containers_running=0 docker_containers_total=0
  if command -v docker > /dev/null 2>&1 && docker info > /dev/null 2>&1; then
    docker_running=true
    docker_containers_running=$(docker ps -q 2> /dev/null | wc -l)
    docker_containers_total=$(docker ps -aq 2> /dev/null | wc -l)
  fi

  local os_updates_pending=0
  [ -f "$CACHE_DIR/.update_pending" ] && os_updates_pending=$(tr -d '[:space:]' < "$CACHE_DIR/.update_pending")

  local framework_update_available=""
  [ -f "$CACHE_DIR/.profile_update_pending" ] && framework_update_available=$(tr -d '[:space:]' < "$CACHE_DIR/.profile_update_pending")

  if [ "$json_mode" = true ]; then
    jq -n \
      --arg version "$current_version" \
      --arg theme "${BASH_THEME:-default}" \
      --argjson ai_enabled "$([ "${AI_ENABLED:-true}" = "true" ] && echo true || echo false)" \
      --arg ai_provider "${DEFAULT_AI:-gemini}" \
      --argjson repo_initialized "$repo_initialized" \
      --arg repo_path "$repo_dir" \
      --arg repo_branch "$repo_branch" \
      --argjson repo_uncommitted "$repo_changes" \
      --argjson docker_running "$docker_running" \
      --argjson docker_containers_running "$docker_containers_running" \
      --argjson docker_containers_total "$docker_containers_total" \
      --argjson os_updates_pending "$os_updates_pending" \
      --arg fw_update "$framework_update_available" \
      '{framework: {version: $version, theme: $theme, ai_enabled: $ai_enabled, ai_provider: $ai_provider}, sync_repo: {initialized: $repo_initialized, path: $repo_path, branch: $repo_branch, uncommitted_files: $repo_uncommitted}, docker: {daemon_running: $docker_running, containers_running: $docker_containers_running, containers_total: $docker_containers_total}, updates: {os_packages_pending: $os_updates_pending, framework_update_available: (if ($fw_update | length) > 0 then $fw_update else null end)}}'
    return 0
  fi

  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e "${CB_BLUE}                 MT DEVOPS DASHBOARD                      ${C_RESET}"
  echo -e "${CB_BLUE}==========================================================${C_RESET}"

  echo -e "${CB_YELLOW}▶ FRAMEWORK${C_RESET}"
  echo -e "  ${CB_CYAN}Version       ${C_RESET}: ${current_version}"
  echo -e "  ${CB_CYAN}Theme         ${C_RESET}: ${BASH_THEME:-default}"
  echo -e "  ${CB_CYAN}AI Enabled    ${C_RESET}: ${AI_ENABLED:-true} (${DEFAULT_AI:-gemini})"

  echo -e "\n${CB_YELLOW}▶ PROFILE SYNC REPO${C_RESET}"
  if [ "$repo_initialized" = true ]; then
    echo -e "  ${CB_CYAN}Path          ${C_RESET}: ${repo_dir}"
    echo -e "  ${CB_CYAN}Branch        ${C_RESET}: ${repo_branch}"
    if [ "$repo_changes" -gt 0 ]; then
      echo -e "  ${CB_CYAN}Uncommitted   ${C_RESET}: ${CB_RED}${repo_changes} file(s) (Run mt-push-update)${C_RESET}"
    else
      echo -e "  ${CB_CYAN}Uncommitted   ${C_RESET}: ${CB_GREEN}Clean${C_RESET}"
    fi
  else
    echo -e "  ${CB_RED}Not initialized or not a Git repository. Run mt-setup to configure.${C_RESET}"
  fi

  echo -e "\n${CB_YELLOW}▶ DOCKER ENVIRONMENT${C_RESET}"
  if [ "$docker_running" = true ]; then
    echo -e "  ${CB_CYAN}Daemon        ${C_RESET}: ${CB_GREEN}Running${C_RESET}"
    echo -e "  ${CB_CYAN}Containers    ${C_RESET}: ${docker_containers_running} running / ${docker_containers_total} total"
  else
    echo -e "  ${CB_CYAN}Daemon        ${C_RESET}: ${CB_RED}Stopped or Not Installed${C_RESET}"
  fi

  echo -e "\n${CB_YELLOW}▶ SYSTEM UPDATES${C_RESET}"
  if [ "$os_updates_pending" -gt 0 ]; then
    echo -e "  ${CB_CYAN}OS Packages   ${C_RESET}: ${CB_RED}${os_updates_pending} available (Run sys-install)${C_RESET}"
  else
    echo -e "  ${CB_CYAN}OS Packages   ${C_RESET}: ${CB_GREEN}Up to date${C_RESET}"
  fi

  if [ -n "$framework_update_available" ]; then
    echo -e "  ${CB_CYAN}Framework     ${C_RESET}: ${CB_RED}${framework_update_available} available (Run mt-get-update)${C_RESET}"
  else
    echo -e "  ${CB_CYAN}Framework     ${C_RESET}: ${CB_GREEN}Up to date${C_RESET}"
  fi

  echo -e "${CB_BLUE}==========================================================${C_RESET}"
}

#######################################
# MyTools: Print the default output directory for mt-dump: docs/ inside the
# framework repo checkout when there is one, otherwise ~/.bash.d/docs.
# Globals:
#   DOTFILES_DIR, SYNC_REPO_DIR
# Outputs:
#   Directory path on stdout
#######################################
__mt_dump_default_dir() {
  local repo_dir="${DOTFILES_DIR:-${SYNC_REPO_DIR:-}}"
  if [ -n "$repo_dir" ] && [ -d "$repo_dir/.git" ]; then
    echo "$repo_dir/docs"
  else
    echo "$HOME/.bash.d/docs"
  fi
}

#######################################
# MyTools: Print mytools TSV rows whose source file is not under 40-private/ or lib/private/
# Usage: __mt_dump_public_rows <tsv_file>
# Arguments:
#   tsv_file   Path to the mytools TSV index (5th column is the source file)
# Outputs:
#   Public rows on stdout
#######################################
__mt_dump_public_rows() {
  awk -F'\t' '$5 !~ /\/(40-private|lib\/private)\//' "$1"
}

#######################################
# MyTools: Generate a detailed technical Markdown dump of all functions and aliases
# Usage: mt-dump [OPTIONS]
# Options:
#   -d, --dir <path>       Specify export directory (default: docs/ in the framework
#                          repo checkout, else ~/.bash.d/docs)
#   --internal             Include internal framework helper functions (starting with _ or __)
#   --private              Deprecated alias for --internal
#   -h, --help             Show this help menu
# Notes:
#   Anything under 40-private/ or lib/private/ is never written to the output.
#######################################
mt-dump() {
  local export_dir
  export_dir=$(__mt_dump_default_dir)
  local include_internal=false

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -d | --dir)
        export_dir="$2"
        shift
        ;;
      --internal)
        include_internal=true
        ;;
      --private)
        __mt_deprecated --private --internal
        include_internal=true
        ;;
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      *)
        echo "Usage: mt-dump [-d <export_dir>] [--internal]"
        return 1
        ;;
    esac
    shift
  done

  mkdir -p "$export_dir"
  local out_file="${export_dir}/TECHNICAL_REFERENCE.md"

  echo -e "${CB_BLUE}📝 Generating technical reference manual...${C_RESET}"

  cat << HDR > "$out_file"
# 🛠️ MT DevOps Framework - Technical Command Reference

> **Auto-generated Reference Document**  
> Generated: $(date)  
> Environment: $(uname -s) ($(uname -m))

---

HDR

  local tsv_index="$CACHE_DIR/.mt_data.tsv"
  mytools > /dev/null

  if [ -f "$tsv_index" ]; then
    # shellcheck disable=SC2129  # part of a long, loop/conditional-heavy markdown generator; grouping would require restructuring control flow
    echo "" >> "$out_file"
    echo "## 🔗 Shell Aliases" >> "$out_file"
    echo "" >> "$out_file"
    __mt_dump_public_rows "$tsv_index" | awk -F'\t' '$1 == "alias" { printf "- **`%s`** *(%s)*: %s\n", $3, $2, $4 }' >> "$out_file"
    echo "" >> "$out_file"
    echo "---" >> "$out_file"
    echo "" >> "$out_file"
    echo "## 🛠️ Public Functions" >> "$out_file"
    echo "" >> "$out_file"

    local current_cat=""
    # Same 5-column-TSV/4-variable-read mismatch as __rebuild_mytools_cache
    # above -- without naming the 5th (FILENAME) column here, read folds it
    # onto the end of $desc, leaking a source path into the "> $desc" line
    # below.
    while IFS=$'\t' read -r type cat name desc _source_file; do
      [ "$type" != "func" ] && continue

      if [ "$cat" != "$current_cat" ]; then
        current_cat="$cat"
        # shellcheck disable=SC2129
        echo "" >> "$out_file"
        echo "### 📂 ${current_cat}" >> "$out_file"
        echo "" >> "$out_file"
      fi

      # shellcheck disable=SC2129
      echo "" >> "$out_file"
      echo "#### \`$name\`" >> "$out_file"
      echo "" >> "$out_file"
      echo "> $desc" >> "$out_file"
      echo "" >> "$out_file"

      local src_file
      src_file=$(grep -rlE --exclude-dir=40-private --exclude-dir=private "^${name}\(\)[ \t]*\{" "$HOME/.bash.d/" 2> /dev/null | head -n 1)
      if [ -n "$src_file" ]; then
        # shellcheck disable=SC2129
        echo "\`\`\`bash" >> "$out_file"
        awk -v target="$name" -f "$HOME/.bash.d/lib/awk/mt_help.awk" "$src_file" >> "$out_file"
        echo "\`\`\`" >> "$out_file"
      fi
    done < <(__mt_dump_public_rows "$tsv_index" | sort -t$'\t' -k2,2 -k3,3)
  fi

  if [ "$include_internal" = true ]; then
    # shellcheck disable=SC2129
    echo "" >> "$out_file"
    echo "---" >> "$out_file"
    echo "" >> "$out_file"
    echo "## 🔒 Internal Framework Helpers (Internal Functions)" >> "$out_file"
    echo "" >> "$out_file"
    echo "Internal functions prefixed with \`_\` or \`__\` used internally by the framework." >> "$out_file"

    __mt_find_bashd_scripts "$HOME/.bash.d" -not -path "*/40-private/*" -not -path "*/lib/private/*" -exec grep -HnE "^_{1,2}[a-zA-Z0-9_-]+\(\)[ \t]*\{" {} + | while read -r line; do
      local fpath
      fpath=$(echo "$line" | cut -d: -f1)
      local func_name
      func_name=$(echo "$line" | grep -oE "_{1,2}[a-zA-Z0-9_-]+")

      [ -z "$func_name" ] && continue
      local rel_fpath="${fpath#"$HOME"/.bash.d/}"

      # shellcheck disable=SC2129
      echo "" >> "$out_file"
      echo "### \`$func_name\` *(File: \`00-system/${rel_fpath}\`)*" >> "$out_file"
      echo "" >> "$out_file"
      echo "\`\`\`bash" >> "$out_file"
      awk -v target="$func_name" -f "$HOME/.bash.d/lib/awk/mt_help.awk" "$fpath" >> "$out_file"
      echo "\`\`\`" >> "$out_file"
    done
  fi

  echo -e "${CB_GREEN}✅ Technical reference generated at:${C_RESET} ${out_file}"

  if type __open_path_gui > /dev/null 2>&1; then
    __open_path_gui "$export_dir" 2> /dev/null || true
  fi
}

_mt_dump_completions() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  mapfile -t COMPREPLY < <(compgen -W "-d --dir --internal -h --help" -- "$cur")
}
complete -F _mt_dump_completions mt-dump
