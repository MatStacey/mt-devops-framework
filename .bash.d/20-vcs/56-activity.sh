# shellcheck shell=bash
# ------------------------------------------
# Git: Activity Reports
# ------------------------------------------
# ~/.bash.d/20-vcs/56-activity.sh

MT_ACTIVITY_FETCH_TIMEOUT=30
MT_ACTIVITY_DATE_ONLY_REGEX='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
MT_ACTIVITY_USAGE="Usage: mt-activity --since <date> [--until <date>] [--root <dir>] [--author <pattern> | --all-authors] [--no-fetch] [--claude] [--json]"

#######################################
# Activity: Turn a date into epoch seconds, with GNU date where there is one
# Arguments:
#   $1 - Date, as `date -d` reads it
# Returns:
#   0 on success, 1 if the date is not understood
# Outputs:
#   Epoch seconds
#######################################
__mt_activity_epoch() {
  local tool
  [ -n "$1" ] || return 1
  for tool in date gdate; do
    if "$tool" -d @0 +%s > /dev/null 2>&1; then
      "$tool" -d "$1" +%s 2> /dev/null
      return
    fi
  done
  python3 "$HOME/.bash.d/lib/python/parse_date.py" "$1"
}

#######################################
# Activity: List the repositories below a directory, leaving out a worktree
# whose repository is already listed
# Arguments:
#   $1 - Root directory
# Outputs:
#   One repository path per line, sorted
#######################################
__mt_activity_repos() {
  local repo common seen=$'\n'
  local -a mains=() worktrees=()
  while IFS= read -r repo; do
    if [ -d "$repo/.git" ]; then mains+=("$repo"); else worktrees+=("$repo"); fi
  done < <(__mt_radar_find_repos "$1" 2> /dev/null)

  for repo in "${mains[@]}" "${worktrees[@]}"; do
    common=$(cd "$repo" && cd "$(git rev-parse --git-common-dir 2> /dev/null)" 2> /dev/null && pwd -P) || continue
    [[ "$seen" == *$'\n'"$common"$'\n'* ]] && continue
    seen+="$common"$'\n'
    echo "$repo"
  done | sort
}

#######################################
# Activity: Print the commits of each repository between two times
# Arguments:
#   $1 - Root directory, $2 - since, $3 - until (RFC3339), $4 - Author pattern
#   (empty for everyone), $5 - "1" if the pattern is your global email, which
#   is then matched as literal text along with the repository's own
#   user.email, $6 - "1" to fetch first, $7 - "1" for JSON
# Outputs:
#   Per repository with commits, a "## <path> (<n>)" heading and
#   "date<TAB>sha<TAB>subject" rows, or {repo, date, sha, subject} objects.
#   Fetch failures and an empty result are reported on stderr
#######################################
__mt_activity_commits() {
  local root="$1" since="$2" until="$3" author="$4" mine="$5" fetch="$6" as_json="$7"
  local repo name commits found="" own_email
  local -a repos=() filter=()
  while IFS= read -r repo; do repos+=("$repo"); done < <(__mt_activity_repos "$root")
  [ -n "$fetch" ] && echo "⏳ Fetching ${#repos[@]} repositories..." >&2

  for repo in "${repos[@]}"; do
    name="${repo#"$root"/}"
    [ "$repo" = "$root" ] && name="${root##*/}"
    if [ -n "$fetch" ] &&
      ! GIT_TERMINAL_PROMPT=0 __mt_run_with_timeout "$MT_ACTIVITY_FETCH_TIMEOUT" \
        git -C "$repo" fetch --all --quiet < /dev/null > /dev/null 2>&1; then
      echo -e "${CB_YELLOW}⚠️  Could not fetch ${name}; using its local refs.${C_RESET}" >&2
    fi
    filter=()
    [ -n "$author" ] && filter+=("--author=$author")
    if [ -n "$mine" ]; then
      own_email=$(git -C "$repo" config user.email)
      filter+=(--fixed-strings)
      [ -n "$own_email" ] && [ "$own_email" != "$author" ] && filter+=("--author=$own_email")
    fi
    # Stashes and notes are refs too, but not work to report
    commits=$(git -C "$repo" log --exclude=refs/stash --exclude='refs/notes/*' --all --no-merges \
      --since="$since" --until="$until" "${filter[@]}" \
      --format='%ad%x09%h%x09%s' --date=short 2> /dev/null | __mt_strip_control_chars)
    [ -n "$commits" ] || continue
    if [ -n "$as_json" ]; then
      jq -R -c --arg repo "$name" 'split("\t") | {repo: $repo, date: .[0], sha: .[1], subject: (.[2:] | join("\t"))}' <<< "$commits"
    else
      [ -n "$found" ] && echo
      printf '## %s (%s)\n%s\n' "$name" "$(wc -l <<< "$commits" | tr -d ' ')" "$commits"
    fi
    found="1"
  done
  [ -n "$found" ] || echo "No commits found in this period." >&2
}

#######################################
# Activity: Print the prompts typed into Claude Code sessions between two
# times, oldest first. Bare slash commands such as /clear and interruption
# notices are left out.
# Arguments:
#   $1 - since, $2 - until (RFC3339), $3 - "1" for JSON, $4 - "1" if commits
#   were printed above
# Outputs:
#   A "## Claude Code prompts" heading and "date time<TAB>project<TAB>prompt"
#   rows in local time, or {time, project, prompt} objects
#######################################
__mt_activity_prompts() {
  local since="$1" until="$2" as_json="$3" modified path project since_local rows=""
  # A session file last written before the period cannot hold a prompt from it
  since_local=$(jq -rn --arg t "$since" '$t | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M")')
  while IFS=$'\t' read -r modified path; do
    [[ "$modified" < "$since_local" ]] && continue
    project="${path%/*}"
    rows+=$(__ai_session_extract "$path" false --arg role user --arg since "$since" --arg until "$until" |
      jq -r --arg project "${project##*/}" --argjson chars "$AI_SESSION_TITLE_CHARS" '
        select((.command and (.text | contains(" ") | not)) or (.text | startswith("[Request interrupted")) | not)
        | (.text | gsub("</?pasted_content[^>]*>"; "") | split("\n") | map(select(test("\\S"))) | .[0] // "") as $line
        | select($line != "")
        | [(.ts[0:19] + "Z" | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M")), $project,
           ($line | gsub("\t"; " ") | .[0:$chars])]
        | join("\t")')$'\n'
  done < <(python3 "$HOME/.bash.d/lib/python/list_by_mtime.py" "$AI_SESSION_ROOT")

  # A resumed session repeats its history in a new file
  rows=$(sed '/^$/d' <<< "$rows" | sort -u | __mt_strip_control_chars)
  if [ -z "$rows" ]; then
    echo "No Claude Code prompts found in this period." >&2
    return 0
  fi
  if [ -n "$as_json" ]; then
    jq -R -c 'split("\t") | {time: .[0], project: .[1], prompt: (.[2:] | join("\t"))}' <<< "$rows"
    return
  fi
  [ -n "$4" ] && echo
  printf '## Claude Code prompts\n%s\n' "$rows"
}

#######################################
# Activity: Report what you did since a date: your commits in every repository
# under a folder and, with --claude, the prompts you typed into Claude Code.
# Runs locally; only git fetch uses the network. With --claude the output can
# contain anything typed into a session, including pasted secrets.
# Usage: mt-activity --since <date> [--until <date>] [--root <dir>] [--author <pattern> | --all-authors] [--no-fetch] [--claude] [--json]
# Options:
#   --since <date>       Start, e.g. 2026-12-01 or "2 weeks ago" (required). Anything
#                        `date -d` reads; without GNU date, ISO dates, today, yesterday
#                        and "<n> minutes|hours|days|weeks|months|years ago"
#   --until <date>       End (default: now); a bare YYYY-MM-DD includes that whole day
#   --root <dir>         Folder to search for repositories (default: $VCS_ROOT)
#   --author <pattern>   Author to report, as git log --author takes it
#                        (default: your global user.email, and in a repository
#                        that sets its own user.email, that one too)
#   --all-authors        Report every author
#   --no-fetch           Report local refs without fetching first
#   --claude             Add your Claude Code prompts
#   --json               Print {repo, date, sha, subject} objects, and with --claude
#                        {time, project, prompt} objects, one per line
#   -h, --help           Show this help menu
# Globals:
#   VCS_ROOT, AI_SESSION_ROOT, AI_SESSION_TITLE_CHARS, MT_ACTIVITY_FETCH_TIMEOUT
# Returns:
#   0 on success, 1 on bad usage, an unreadable date, a missing root or no author
# Outputs:
#   Commits grouped by repository, then prompts; warnings on stderr
#######################################
mt-activity() {
  local since="" until="" root="${VCS_ROOT:-}" author="" all_authors="" fetch="1" claude="" as_json=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      --since | --until | --root | --author)
        if [ -z "${2:-}" ]; then
          echo "$MT_ACTIVITY_USAGE" >&2
          return 1
        fi
        case "$1" in
          --since) since="$2" ;;
          --until) until="$2" ;;
          --root) root="$2" ;;
          --author) author="$2" ;;
        esac
        shift
        ;;
      --all-authors) all_authors="1" ;;
      --no-fetch) fetch="" ;;
      --claude) claude="1" ;;
      --json) as_json="1" ;;
      *)
        echo "$MT_ACTIVITY_USAGE" >&2
        return 1
        ;;
    esac
    shift
  done
  if [ -z "$since" ] || { [ -n "$author" ] && [ -n "$all_authors" ]; }; then
    echo "$MT_ACTIVITY_USAGE" >&2
    return 1
  fi

  local since_epoch until_epoch
  [[ "$until" =~ $MT_ACTIVITY_DATE_ONLY_REGEX ]] && until="${until} 23:59:59"
  since_epoch=$(__mt_activity_epoch "$since") && until_epoch=$(__mt_activity_epoch "${until:-now}") || {
    echo -e "${CB_RED}❌ Unreadable date.${C_RESET}" >&2
    echo "$MT_ACTIVITY_USAGE" >&2
    return 1
  }
  since=$(jq -rn --argjson t "$since_epoch" '$t | todate')
  until=$(jq -rn --argjson t "$until_epoch" '$t | todate')

  if [ -z "$root" ] || [ ! -d "$root" ]; then
    echo -e "${CB_RED}❌ No such root directory; pass --root or set VCS_ROOT.${C_RESET}" >&2
    return 1
  fi
  root="${root%/}"
  local mine=""
  if [ -z "$author" ] && [ -z "$all_authors" ]; then
    author=$(git config --global user.email) || {
      echo -e "${CB_RED}❌ git has no global user.email; pass --author or --all-authors.${C_RESET}" >&2
      return 1
    }
    mine="1"
  fi

  local report
  report=$(__mt_activity_commits "$root" "$since" "$until" "$author" "$mine" "$fetch" "$as_json")
  [ -n "$report" ] && printf '%s\n' "$report"
  [ -z "$claude" ] || __mt_activity_prompts "$since" "$until" "$as_json" "$report"
}
