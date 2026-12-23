# shellcheck shell=bash
# ------------------------------------------
# Windows: screenshot one window from WSL
# ------------------------------------------
# ~/.bash.d/02-utilities/41-win-screenshot.sh

MT_WIN_SHOT_POWERSHELL="$HOME/.bash.d/lib/windows/win_window_capture.ps1"
MT_WIN_SHOT_TIMEOUT_SECONDS=30
MT_WIN_SHOT_TEMP_COMMAND='$env:TEMP'
MT_WIN_SHOT_TEMP_PREFIX="mt-win-shot"
MT_WIN_SHOT_TEMP_PNG="capture.png"
MT_WIN_SHOT_GLOB_MAX_LENGTH=200
MT_WIN_SHOT_USAGE="Usage: mt-win-screenshot <title-glob> [-o <out.png>] [--list] [--index <n>]"
MT_WIN_SHOT_EXIT_MINIMISED=3

#######################################
# Windows: Run the capture helper on the Windows host and print its output
# Arguments:
#   $@ - Helper arguments (values only; nothing is interpolated into script text)
# Returns:
#   The helper's exit code (124 if it timed out)
# Outputs:
#   The helper's stdout with carriage returns removed; its stderr on failure
#######################################
__mt_win_shot_ps() {
  local out err_file rc=0
  err_file=$(mktemp) || return 1
  out=$(timeout "$MT_WIN_SHOT_TIMEOUT_SECONDS" powershell.exe -NoProfile -ExecutionPolicy Bypass \
    -File "$(wslpath -w "$MT_WIN_SHOT_POWERSHELL")" "$@" 2> "$err_file") || rc=$?
  if [ "$rc" -ne 0 ]; then
    tr -d '\r' < "$err_file" | __mt_strip_control_chars >&2
  fi
  rm -f "$err_file"
  [ "$rc" -eq 0 ] && tr -d '\r' <<< "$out"
  return "$rc"
}

#######################################
# Windows: Capture one window into a per-run Windows temp directory and copy the
# PNG out. Runs in a subshell so its traps (which remove the directory on every
# exit, INT and TERM) never outlive the call.
# Arguments:
#   $1 - Window handle (digits), $2 - Output PNG path
# Returns:
#   0 on success, 1 if the temp directory, the capture or the copy fails or the window is minimised
# Outputs:
#   The output path on success; a warning on stderr for an all-black capture
#######################################
__mt_win_shot_capture() (
  local hwnd="$1" output="$2" windows_temp temp_dir result rc=0 captured_black
  windows_temp=$(timeout "$MT_WIN_SHOT_TIMEOUT_SECONDS" powershell.exe -NoProfile -Command "$MT_WIN_SHOT_TEMP_COMMAND" | tr -d '\r') || windows_temp=""
  [ -n "$windows_temp" ] && windows_temp=$(wslpath -u "$windows_temp")
  if [ -z "$windows_temp" ] || [ ! -d "$windows_temp" ]; then
    echo -e "${CB_RED}❌ Could not find the Windows temp directory.${C_RESET}" >&2
    return 1
  fi
  temp_dir=$(mktemp -d "${windows_temp}/${MT_WIN_SHOT_TEMP_PREFIX}.XXXXXX") || return 1
  # shellcheck disable=SC2064
  trap "rm -rf -- '$temp_dir'" EXIT
  trap 'exit 1' INT TERM

  result=$(__mt_win_shot_ps -Hwnd "$hwnd" -OutputPath "$(wslpath -w "${temp_dir}/${MT_WIN_SHOT_TEMP_PNG}")") || rc=$?
  if [ "$rc" -eq "$MT_WIN_SHOT_EXIT_MINIMISED" ]; then
    echo -e "${CB_RED}❌ That window is minimised and can't be captured; restore it first.${C_RESET}" >&2
    return 1
  fi
  if [ "$rc" -ne 0 ] || [ ! -s "${temp_dir}/${MT_WIN_SHOT_TEMP_PNG}" ]; then
    echo -e "${CB_RED}❌ The capture failed.${C_RESET}" >&2
    return 1
  fi
  cp -- "${temp_dir}/${MT_WIN_SHOT_TEMP_PNG}" "$output" || {
    echo -e "${CB_RED}❌ Could not write ${output}.${C_RESET}" >&2
    return 1
  }
  captured_black=$(awk -F'\t' '$1 == "captured" {print $5}' <<< "$result")
  [ "$captured_black" = "1" ] && echo -e "${CB_YELLOW}⚠️  The capture is all black; the window may not support PrintWindow.${C_RESET}" >&2
  echo "$output"
)

#######################################
# Windows: Screenshot one window of the Windows desktop from WSL, with
# PrintWindow (PW_RENDERFULLCONTENT) through powershell.exe -- X11 capture
# inside WSLg returns black for apps like Qt. It never captures the full
# desktop: exactly one window matching the title glob is captured; several
# matches are listed and need --index. The title glob is passed to PowerShell
# base64-encoded, never as script text. The PNG is written to a per-run
# Windows temp directory, copied to the output path and removed there, also on
# failure. A minimised window can't render and is refused.
# Usage: mt-win-screenshot <title-glob> [-o <out.png>] [--list] [--index <n>]
# Arguments:
#   <title-glob>         Window title pattern, matched case-insensitively with * and ? (e.g. "*Notepad*")
# Options:
#   -o, --output <file>  Output PNG (default: ./win-screenshot-<timestamp>.png)
#   --list               Print the matched windows (hwnd, title, bounds, state) and the screen bounds; capture nothing
#   --index <n>          Capture the nth match (1-based) when several windows match
#   -h, --help           Show this help menu
# Returns:
#   0 on success, 1 on bad usage, not running on WSL, no powershell.exe, no match,
#   several matches without --index, a missing helper, a minimised window or a failed capture
# Outputs:
#   With --list: "hwnd<TAB>title<TAB>left,top,right,bottom<TAB>state" rows, then "screen<TAB>bounds".
#   Otherwise the output path.
# Globals:
#   OS_FAMILY
# Example: mt-win-screenshot "*Notepad*" -o /tmp/notepad.png
#######################################
mt-win-screenshot() {
  local glob="" output="" list_only="" index=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -o | --output | --index)
        if [ -z "${2:-}" ]; then
          echo "$MT_WIN_SHOT_USAGE" >&2
          return 1
        fi
        case "$1" in
          --index) index="$2" ;;
          *) output="$2" ;;
        esac
        shift
        ;;
      --list) list_only="1" ;;
      -*)
        echo "$MT_WIN_SHOT_USAGE" >&2
        return 1
        ;;
      *)
        if [ -n "$glob" ]; then
          echo "$MT_WIN_SHOT_USAGE" >&2
          return 1
        fi
        glob="$1"
        ;;
    esac
    shift
  done
  if [ -z "$glob" ] || [ "${#glob}" -gt "$MT_WIN_SHOT_GLOB_MAX_LENGTH" ] || [[ "$glob" == *[[:cntrl:]]* ]]; then
    echo "$MT_WIN_SHOT_USAGE" >&2
    return 1
  fi
  if [ -n "$index" ] && [[ ! "$index" =~ ^[1-9][0-9]*$ ]]; then
    echo -e "${CB_RED}❌ --index must be a positive whole number.${C_RESET}" >&2
    return 1
  fi
  if [ "${OS_FAMILY:-linux}" != "wsl" ]; then
    echo -e "${CB_RED}❌ mt-win-screenshot only works from WSL.${C_RESET}" >&2
    return 1
  fi
  local tool
  for tool in powershell.exe wslpath timeout base64; do
    command -v "$tool" > /dev/null 2>&1 || {
      echo -e "${CB_RED}❌ ${tool} not found: windows screenshots run through the Windows host.${C_RESET}" >&2
      return 1
    }
  done

  [ -f "$MT_WIN_SHOT_POWERSHELL" ] || {
    echo -e "${CB_RED}❌ Helper not found: ${MT_WIN_SHOT_POWERSHELL}${C_RESET}" >&2
    return 1
  }

  local encoded listing
  encoded=$(printf '%s' "$glob" | base64 | tr -d '\n')
  listing=$(__mt_win_shot_ps -List -TitleGlobBase64 "$encoded") || {
    echo -e "${CB_RED}❌ Could not list the Windows windows.${C_RESET}" >&2
    return 1
  }
  local -a hwnds=() titles=() bounds=() states=()
  local kind hwnd title rect state screen=""
  while IFS=$'\t' read -r kind hwnd title rect state; do
    case "$kind" in
      window)
        hwnds+=("$hwnd")
        titles+=("$title")
        bounds+=("$rect")
        states+=("$state")
        ;;
      screen) screen="$hwnd" ;;
    esac
  done <<< "$listing"

  local count="${#hwnds[@]}" position
  if [ -n "$list_only" ] || [ "$count" -gt 1 ]; then
    for ((position = 0; position < count; position++)); do
      printf '%s\t%s\t%s\t%s\n' "${hwnds[position]}" "${titles[position]}" "${bounds[position]}" "${states[position]}" | __mt_strip_control_chars
    done
    printf 'screen\t%s\n' "$screen"
  fi
  [ -n "$list_only" ] && return 0
  if [ "$count" -eq 0 ]; then
    echo -e "${CB_RED}❌ No visible window matches the title glob.${C_RESET}" >&2
    return 1
  fi
  if [ "$count" -gt 1 ] && [ -z "$index" ]; then
    echo -e "${CB_RED}❌ ${count} windows match; pick one with --index <n> (1-${count}).${C_RESET}" >&2
    return 1
  fi
  position=$(("${index:-1}" - 1))
  if [ "$position" -ge "$count" ]; then
    echo -e "${CB_RED}❌ --index ${index} is out of range (1-${count}).${C_RESET}" >&2
    return 1
  fi
  if [ "${states[position]}" = "minimised" ]; then
    echo -e "${CB_RED}❌ That window is minimised and can't be captured; restore it first.${C_RESET}" >&2
    return 1
  fi
  [[ "${hwnds[position]}" =~ ^[0-9]+$ ]] || {
    echo -e "${CB_RED}❌ The Windows host returned an unexpected window handle.${C_RESET}" >&2
    return 1
  }
  [ -n "$output" ] || output="./win-screenshot-$(date +%Y%m%d-%H%M%S).png"
  [ -d "$(dirname -- "$output")" ] || {
    echo -e "${CB_RED}❌ The output directory does not exist.${C_RESET}" >&2
    return 1
  }

  __mt_win_shot_capture "${hwnds[position]}" "$output"
}
