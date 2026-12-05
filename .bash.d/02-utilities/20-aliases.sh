# shellcheck shell=bash
# ------------------------------------------
# System & Navigation Aliases
# ------------------------------------------
# ~/.bash.d/02-utilities/20-aliases.sh

#######################################
# System: Change directory to ~/.bash.d
#######################################
alias cd-bashd='cd ~/.bash.d'

#######################################
# System: Change directory to ~/vcs
#######################################
alias cd-git-home='cd "$VCS_ROOT"'

#######################################
# System: Change directory to ~/vcs/personal
#######################################
alias cd-git-personal='cd "$VCS_PERSONAL"'

#######################################
# System: Pipe output to the system clipboard (e.g. cat file | clip)
#######################################
clip() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __clip_copy
}

#######################################
# System: Reload Bash profile and caches
#######################################
alias reload='mt-refresh-caches'

#######################################
# System: Reload Bash profile and caches
#######################################
alias refresh='mt-refresh-caches'

#######################################
# System: Update, Upgrade, Boostrap, and Reload
#######################################
alias sys-update-install='sys-update;bootstrap;reload'

#######################################
# System: Open a directory in the platform's native file manager
# Usage: win [sync|ai|docker|export|vcs]
# Globals:
#   DOTFILES_DIR, SYNC_REPO_DIR, AI_WORKSPACE_DIR, DOCKER_ROOT_DIR, VCS_EXPORTS, VCS_ROOT
#######################################
win() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  local target="$PWD"
  case "$1" in
    "") ;;
    sync) target="${DOTFILES_DIR:-$SYNC_REPO_DIR}" ;;
    ai) target="$AI_WORKSPACE_DIR" ;;
    docker) target="$DOCKER_ROOT_DIR" ;;
    export) target="$VCS_EXPORTS" ;;
    vcs) target="$VCS_ROOT" ;;
    *)
      echo "Usage: win [sync|ai|docker|export|vcs]" >&2
      return 1
      ;;
  esac
  __open_path_gui "$target"
}

#######################################
# System: Open ~/vcs/personal/exports in the platform's native file manager (shortcut for `win export`)
#######################################
win-export() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  win export
}

#######################################
# System: Open ~/vcs in the platform's native file manager (shortcut for `win vcs`)
#######################################
win-vcs() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  win vcs
}

# ------------------------------------------
# Development & Build Tools
# ------------------------------------------

#######################################
# Dev: Spring Boot - Run application
#######################################
alias boot-run='./mvnw spring-boot:run'

#######################################
# Dev: Maven - Clean and Install
#######################################
alias mci='./mvnw clean install'

#######################################
# Dev: Python - Install pip requirements
#######################################
alias pip-load='pip install -r requirements.txt'

#######################################
# Dev: Python - Save pip requirements
#######################################
alias pip-save='pip freeze > requirements.txt'

#######################################
# Dev: Python - Format Python files and imports using Ruff (recursive, rewrites files; see ruff-check)
#######################################
alias ruff-fmt='ruff check --select I --fix . && ruff format .'

# Drop the alias forms left in a shell that loaded an older version
unalias sh-fmt-all shfmtlw 2> /dev/null || true

#######################################
# Dev: Shell - Format all shell scripts in current directory (recursive)
# Usage: sh-fmt-all [any shfmt argument]
#######################################
sh-fmt-all() {
  shfmt -l -w . "$@"
}

#######################################
# Deprecated: use sh-fmt-all. Forwards every argument to sh-fmt-all.
# Usage: shfmtlw [any shfmt argument]
#######################################
shfmtlw() {
  __mt_deprecated shfmtlw sh-fmt-all
  sh-fmt-all "$@"
}

#######################################
# Dev: Python - Create & active Python venv
#######################################
alias venv-make='python3 -m venv venv && source venv/bin/activate'

#######################################
# Dev: Python - Activate existing Python venv
#######################################
alias venv-up='source venv/bin/activate'

# ------------------------------------------
# Modern CLI Replacements
# ------------------------------------------

#######################################
# CLI: bat - Print file contents with syntax highlighting
#######################################
# shellcheck disable=SC2139
alias cat="$BAT_BIN --style=plain"

#######################################
# CLI: bat - Print file contents with line numbers & Git gutters
#######################################
# shellcheck disable=SC2139
alias ccat="$BAT_BIN"

#######################################
# CLI: jq - Pretty-print JSON stream
#######################################
alias json-fmt='jq .'

#######################################
# CLI: eza - Detailed list with Git status
#######################################
alias ll='eza -la --color=auto --group-directories-first --git'

#######################################
# CLI: eza - List files with directories first
#######################################
alias ls='eza --color=auto --group-directories-first'

#######################################
# CLI: rg - Search with smart case, include hidden, ignore .git
#######################################
alias rg='rg --smart-case --hidden --glob "!.git/*"'

#######################################
# CLI: eza - Display directory structure as a tree
#######################################
alias tree='eza --tree'

#######################################
# CLI: eza - Display directory structure ignoring bloat (.git, node_modules, etc)
#######################################
alias tree-clean='eza --tree -I ".git|node_modules|__pycache__|.terraform|venv|.venv|.mt_cache*|target"'

#######################################
# CLI: yq - Pretty-print YAML stream
#######################################
alias yaml-fmt='yq -P'

# ------------------------------------------
# Zoxide (Smart cd replacement)
# ------------------------------------------
if command -v zoxide > /dev/null 2>&1; then
  mkdir -p "$CACHE_DIR" 2> /dev/null
  ZOXIDE_CACHE="$CACHE_DIR/.zoxide_cache.sh"
  if [ ! -f "$ZOXIDE_CACHE" ]; then
    zoxide init bash > "$ZOXIDE_CACHE"
  fi
  # __zoxide_doctor (baked into the cached init script itself, re-checked
  # on every 'z'/'cd' call, not just once at generation time) warns
  # whenever it runs before PROMPT_COMMAND already contains
  # __zoxide_hook -- true for any 'cd' (aliased to 'z' below) that a
  # framework function runs internally before this file's own source
  # line finishes appending that hook. A pre-existing false positive,
  # not something this ordering caused; _ZO_DOCTOR=0 (exported, so it's
  # visible to that runtime check) silences it rather than the
  # generation-time env var alone, which the doctor check never reads.
  export _ZO_DOCTOR=0
  # shellcheck disable=SC1090
  source "$ZOXIDE_CACHE"

  #######################################
  # CLI: zoxide - Smart directory navigation
  #######################################
  alias cd='z'
fi

#######################################
# System: Forcefully clear and rebuild all background caches and reload profile
#######################################
alias mt-hard-reload='mt-load-config && mt-refresh-caches'

#######################################
# MT-Framework: Update the DevOps-MT-Framework with Shellcheck and Backup Creation
#######################################

#######################################
# MT Devops Framework: Index Personal Git repositories in VCS Home
#######################################
alias mtindp='mt-radar --index -t personal'

#######################################
# Version Control (Git) - Profile Synchronisation: Auto-sync framework with Shellcheck, Backup, AI Commit-Grouping/README Summary, and Auto-Merge
#######################################
alias mtupd='mt-push-update -s -b -g'

#######################################
# Version Control (Git) - Fast Update: Update Framework with Shellcheck, Backup and Auto-Merge, skipping AI commit-grouping/README summarization
#######################################
alias mtupd-fast='mt-push-update -s -b -m -g'
