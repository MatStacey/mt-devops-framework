# shellcheck shell=bash
# ------------------------------------------
# Keeping ~/.bashrc in step with the framework's copy
# ------------------------------------------
# ~/.bash.d/00-system/06-bashrc.sh
# Sourced by the loader and by install.sh, so it only defines things.

# A function name every framework .bashrc has used
# shellcheck disable=SC2034  # read by install.sh
MT_BASHRC_MARKER="__cloud_ps1"
# `cksum` of every released .bashrc, relative to the repo root
MT_BASHRC_VERSIONS=".bash.d/lib/registry/bashrc_versions.txt"

#######################################
# System: Compare ~/.bashrc with a framework .bashrc
# Arguments:
#   $1 - The framework's .bashrc, in a checkout or extracted release
# Outputs:
#   "current", "missing", "stale" (an unmodified earlier version) or "edited"
#######################################
__mt_bashrc_state() {
  local reference="$1" installed="$HOME/.bashrc" sum
  if [ ! -e "$installed" ]; then
    echo "missing"
  elif cmp -s "$installed" "$reference"; then
    echo "current"
  elif sum=$(cksum < "$installed") && [ ! -L "$installed" ] &&
    grep -qxF "$sum" "${reference%/*}/$MT_BASHRC_VERSIONS" 2> /dev/null; then
    echo "stale"
  else
    echo "edited"
  fi
}

#######################################
# System: Bring ~/.bashrc up to date without losing local changes. An
# unmodified earlier copy is backed up and replaced; an edited one is left
# alone, with the new copy written beside it as ~/.bashrc.mt-new
# Arguments:
#   $1 - The framework's .bashrc, in a checkout or extracted release
# Returns:
#   0 on success, 1 if a file could not be written
#######################################
__mt_bashrc_refresh() {
  local reference="$1" backup
  case "$(__mt_bashrc_state "$reference")" in
    missing) cp "$reference" "$HOME/.bashrc" || return 1 ;;
    stale)
      backup="$HOME/.bashrc.bak.$(date +%Y%m%d%H%M%S)"
      cp -p "$HOME/.bashrc" "$backup" && cp "$reference" "$HOME/.bashrc" || return 1
      echo -e "${CB_GREEN}♻️  Updated ~/.bashrc to the framework's copy (previous one: ${backup}).${C_RESET}"
      ;;
    edited)
      cp "$reference" "$HOME/.bashrc.mt-new" || return 1
      echo -e "${CB_YELLOW}⚠️  ~/.bashrc has local changes, so it was not updated. Move them to ~/.bashrc.local, then run: mv ~/.bashrc.mt-new ~/.bashrc${C_RESET}"
      ;;
  esac
}
