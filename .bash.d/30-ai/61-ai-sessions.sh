# shellcheck shell=bash
# ------------------------------------------
# AI Workflows & LLM API Integration
# ------------------------------------------
# ~/.bash.d/30-ai/61-ai-sessions.sh

AI_SESSION_ROOT="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
AI_SESSION_LIST_DEFAULT=20
AI_SESSION_TITLE_CHARS=80
AI_SESSION_ID_REGEX='^[A-Za-z0-9-]+$'
AI_SESSION_USAGE="Usage: ai-session [-l|--list] [-s|--search <regex>] [-n <count>]
       ai-session [--tools] [--json] <session-id|path>"

#######################################
# AI: Print the conversation in a session file as {ts, role, text, command}
# objects, one per line. A half-written last line is skipped.
# Arguments:
#   $1 - Session file
#   $2 - "true" to include tool call names (optional)
#   $3... - Further jq arguments for the filter, e.g. --arg role user
#######################################
__ai_session_extract() {
  jq -R 'fromjson? // empty' "$1" |
    jq -c --argjson tools "${2:-false}" "${@:3}" -f "$HOME/.bash.d/lib/jq/ai_session_text.jq"
}

#######################################
# AI: Print a session's first prompt on one line, cut to
# AI_SESSION_TITLE_CHARS. Reading stops there; a slash command is used only
# when nothing else was typed.
# Arguments:
#   $1 - Session file
#######################################
__ai_session_title() {
  local title
  title=$(__ai_session_extract "$1" 2> /dev/null |
    jq -n 'first(inputs | select(.role == "user" and (.command | not)) | .text)')
  [ -n "$title" ] || title=$(__ai_session_extract "$1" | jq -n 'first(inputs | select(.role == "user") | .text)')
  jq -r --argjson chars "$AI_SESSION_TITLE_CHARS" 'gsub("\\s+"; " ") | .[0:$chars]' <<< "$title"
}

#######################################
# AI: List sessions, newest first
# Arguments:
#   $1 - Most sessions to print
#   $2 - Extended regex the conversation must match (optional)
# Outputs:
#   "modified<TAB>project<TAB>session-id<TAB>first prompt" per session;
#   a note on stderr if there are none
#######################################
__ai_session_list() {
  local count="$1" pattern="${2:-}" shown=0 modified path project title rows="" row
  while IFS=$'\t' read -r modified path; do
    [ "$shown" -ge "$count" ] && break
    if [ -n "$pattern" ]; then
      __ai_session_extract "$path" | jq -r '.text' | grep -E -- "$pattern" > /dev/null || continue
    fi
    project="${path%/*}"
    title=$(__ai_session_title "$path")
    path="${path##*/}"
    printf -v row '%s\t%s\t%s\t%s\n' "$modified" "${project##*/}" "${path%.jsonl}" "$title"
    rows+="$row"
    shown=$((shown + 1))
  done < <(python3 "$HOME/.bash.d/lib/python/list_by_mtime.py" "$AI_SESSION_ROOT")

  if [ -z "$rows" ]; then
    echo "No matching sessions." >&2
    return 0
  fi
  printf '%s' "$rows" | __mt_strip_control_chars
}

#######################################
# AI: Find the file of a session given by path, ID or ID prefix
# Arguments:
#   $1 - Path, session ID or ID prefix
# Returns:
#   0 and the file path, 1 if none or several match
#######################################
__ai_session_find() {
  local wanted="$1" file
  if [[ "$wanted" == */* || "$wanted" == *.jsonl ]]; then
    [ -f "$wanted" ] && echo "$wanted" && return 0
    echo -e "${CB_RED}❌ No such session file.${C_RESET}" >&2
    return 1
  fi
  if [[ ! "$wanted" =~ $AI_SESSION_ID_REGEX ]]; then
    echo -e "${CB_RED}❌ A session ID holds only letters, digits and dashes.${C_RESET}" >&2
    return 1
  fi

  local -a matches=()
  for file in "$AI_SESSION_ROOT"/*/"$wanted"*.jsonl; do
    [ -f "$file" ] || continue
    [ "${file##*/}" = "${wanted}.jsonl" ] && echo "$file" && return 0
    matches+=("$file")
  done
  case "${#matches[@]}" in
    1) echo "${matches[0]}" ;;
    0)
      echo -e "${CB_RED}❌ No session matches '${wanted}'.${C_RESET}" >&2
      return 1
      ;;
    *)
      echo -e "${CB_RED}❌ '${wanted}' matches ${#matches[@]} sessions:${C_RESET}" >&2
      for file in "${matches[@]}"; do
        file="${file#"$AI_SESSION_ROOT"/}"
        echo "  ${file%.jsonl}" >&2
      done
      return 1
      ;;
  esac
}

#######################################
# AI: Read past Claude Code sessions: list or search them, or print one as a
# conversation (your text, Claude's text and the questions it asked). Runs
# locally and sends nothing anywhere. Transcripts can hold secrets that
# appeared in tool output, so tool input and output are never printed.
# Usage: ai-session [-l|--list] [-s|--search <regex>] [-n <count>]
# Usage: ai-session [--tools] [--json] <session-id|path>
# Arguments:
#   <session-id|path>     Session to print: an ID, an ID prefix or a .jsonl file
# Options:
#   -l, --list            List sessions, newest first (the default with no session)
#   -s, --search <regex>  List the sessions whose conversation matches (extended regex)
#   -n <count>            Most sessions to list (default: 20)
#   --tools               Also name each tool call
#   --json                Print {ts, role, text} objects, one per line
#   -h, --help            Show this help menu
# Globals:
#   AI_SESSION_ROOT (${CLAUDE_CONFIG_DIR:-~/.claude}/projects)
# Returns:
#   0 on success, 1 on bad usage, no sessions directory, or no single matching session
# Outputs:
#   "modified<TAB>project<TAB>session-id<TAB>first prompt" rows, or the
#   conversation under "## <role> <timestamp>" headings, with terminal control
#   characters removed
#######################################
ai-session() {
  local list="" pattern="" count="" tools="false" as_json="" session=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -l | --list) list="1" ;;
      -s | --search | -n)
        if [ -z "${2:-}" ]; then
          echo "$AI_SESSION_USAGE" >&2
          return 1
        fi
        if [ "$1" = "-n" ]; then count="$2"; else pattern="$2"; fi
        shift
        ;;
      --tools) tools="true" ;;
      --json) as_json="1" ;;
      -*)
        echo -e "${CB_RED}❌ Unknown option: $1${C_RESET}" >&2
        return 1
        ;;
      *)
        if [ -n "$session" ]; then
          echo "$AI_SESSION_USAGE" >&2
          return 1
        fi
        session="$1"
        ;;
    esac
    shift
  done

  if { [ -n "$session" ] && [ -n "${list}${pattern}${count}" ]; } ||
    { [ -z "$session" ] && { [ "$tools" = "true" ] || [ -n "$as_json" ]; }; } ||
    { [ -n "$count" ] && [[ ! "$count" =~ ^[1-9][0-9]*$ ]]; }; then
    echo "$AI_SESSION_USAGE" >&2
    return 1
  fi
  if [ -n "$pattern" ]; then
    local grep_rc=0
    grep -E -- "$pattern" < /dev/null > /dev/null 2>&1 || grep_rc=$?
    if [ "$grep_rc" -gt 1 ]; then
      echo -e "${CB_RED}❌ Invalid search regex.${C_RESET}" >&2
      return 1
    fi
  fi
  if [ ! -d "$AI_SESSION_ROOT" ] && [[ "$session" != */* && "$session" != *.jsonl ]]; then
    echo -e "${CB_RED}❌ No Claude Code sessions found: ${AI_SESSION_ROOT} does not exist.${C_RESET}" >&2
    return 1
  fi

  if [ -z "$session" ]; then
    __ai_session_list "${count:-$AI_SESSION_LIST_DEFAULT}" "$pattern"
    return
  fi

  local file
  file=$(__ai_session_find "$session") || return 1
  if [ -n "$as_json" ]; then
    __ai_session_extract "$file" "$tools" | jq -c '{ts, role, text}'
    return
  fi
  __ai_session_extract "$file" "$tools" |
    jq -rs -f "$HOME/.bash.d/lib/jq/ai_session_render.jq" |
    __mt_strip_control_chars
}
