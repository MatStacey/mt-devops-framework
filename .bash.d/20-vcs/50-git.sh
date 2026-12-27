# shellcheck shell=bash
# ------------------------------------------
# Version Control (Git) - Core Helpers
# ------------------------------------------
# ~/.bash.d/20-vcs/50-git.sh

#######################################
# Git: Create and checkout a new feature branch
# Globals:
#   GIT_FEATURE_PREFIX
# Arguments:
#   $1 - Jira ticket ID or branch descriptor suffix
# Usage: git-new-feature <PROJ-123|suffix>
#######################################
git-new-feature() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  [ -z "$1" ] && {
    echo -e "🚨 Error: Jira ID / branch suffix cannot be empty.\nUsage: git-new-feature PROJ-123"
    return 1
  }

  git checkout -b "${GIT_FEATURE_PREFIX:-feature/}$1"
}

#######################################
# Git: List any currently tracked file (at HEAD/the index) at or above
# GitHub's 100MB hard push limit -- checked before git-create-repo ever
# calls 'gh repo create --push', since a push rejected for oversized
# blobs (GH001) still leaves the just-created GitHub repo sitting there
# empty. Only scans the current tree, not full history -- good enough to
# catch the common case (an IDE/build cache accidentally swept up by
# 'git add -A'), not a substitute for a real history audit.
# Outputs:
#   One "path (NNNMB)" line per oversized file, nothing if none found
#######################################
__git_create_repo_find_large_files() {
  local file size_bytes
  git ls-files -z | while IFS= read -r -d '' file; do
    [ -f "$file" ] || continue
    size_bytes=$(stat -c%s "$file" 2> /dev/null || stat -f%z "$file" 2> /dev/null)
    [ -n "$size_bytes" ] && [ "$size_bytes" -ge 104857600 ] && echo "$file ($((size_bytes / 1048576))MB)"
  done
}

#######################################
# Git: Generate a .gitignore and README.md for the current directory --
# via mt-ai-gitignore/mt-ai-readme if the directory has other files for
# the AI to analyze, or a blank placeholder file if it's empty (nothing
# for the AI to work from) or the AI call fails (e.g. quota exhausted).
# Never touches either file if it already exists: mt-ai-gitignore/
# mt-ai-readme have their own overwrite-confirmation prompt, but its
# result isn't distinguishable from success via exit code alone, so a
# pre-existing file is left untouched rather than risking a blank file
# silently clobbering real content.
#######################################
__git_create_repo_generate_docs() {
  local has_files=false
  if find . -mindepth 1 -type f -not -path './.git/*' -not -name '.gitignore' -not -name 'README.md' 2> /dev/null | grep -q .; then
    has_files=true
  fi

  if [ ! -f .gitignore ]; then
    if [ "$has_files" = true ]; then
      echo -e "${CB_BLUE}🤖 Generating .gitignore...${C_RESET}"
      mt-ai-gitignore
    fi
    if [ ! -f .gitignore ]; then
      echo -e "${CB_YELLOW}⚠️  Falling back to a blank .gitignore.${C_RESET}"
      touch .gitignore
    fi
  fi

  if [ ! -f README.md ]; then
    if [ "$has_files" = true ]; then
      echo -e "${CB_BLUE}🤖 Generating README.md...${C_RESET}"
      mt-ai-readme
    fi
    if [ ! -f README.md ]; then
      echo -e "${CB_YELLOW}⚠️  Falling back to a blank README.md.${C_RESET}"
      touch README.md
    fi
  fi
}

#######################################
# Git: Create a new GitHub repository for the current directory and wire
# it up as the 'origin' remote -- for a directory that isn't a Git repo
# yet, or is one but has no remote configured. Initializes Git if needed,
# optionally generates a .gitignore/README.md, creates an initial commit
# if there's no history yet (gh needs something to push), then creates
# the GitHub repo via 'gh repo create --source=. --remote=origin
# --push'. Refuses to run if 'origin' is already configured -- this is
# a one-time bootstrap, not something meant to reconfigure an existing
# remote.
# Usage: git-create-repo [-n|--name <name>] [-d|--description <text>] [--private|--public] [--docs]
# Options:
#   -n, --name <name>          Repository name (default: current directory's name)
#   -d, --description <text>   Repository description
#   --private                  Create as a private repository
#   --public                   Create as a public repository
#   --docs                     Generate a .gitignore and README.md first (AI-generated if
#                              the directory has files, blank placeholders if not)
#   -h, --help                 Show this help
#######################################
git-create-repo() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local repo_name="" description="" visibility="" generate_docs=false

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -n | --name)
        repo_name="$2"
        shift
        ;;
      -d | --description)
        description="$2"
        shift
        ;;
      --private) visibility="--private" ;;
      --public) visibility="--public" ;;
      --docs) generate_docs=true ;;
      *)
        echo "Usage: git-create-repo [-n|--name <name>] [-d|--description <text>] [--private|--public] [--docs]" >&2
        return 1
        ;;
    esac
    shift
  done

  if ! command -v gh > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 GitHub CLI ('gh') is required but not installed.${C_RESET}"
    echo -e "Install it from ${CB_CYAN}https://cli.github.com${C_RESET} and re-run this command."
    return 1
  fi

  __mt_ensure_gh_auth || return 1

  local existing_remote
  existing_remote=$(git config --get remote.origin.url 2> /dev/null)
  if [ -n "$existing_remote" ]; then
    echo -e "${CB_YELLOW}⚠️  This directory already has an 'origin' remote configured:${C_RESET}"
    echo -e "${C_DIM}${existing_remote}${C_RESET}"
    echo -e "${CB_YELLOW}Nothing to do -- git-create-repo only bootstraps a fresh repo/remote.${C_RESET}"
    return 1
  fi

  if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo -e "${CB_BLUE}📦 Initializing Git repository...${C_RESET}"
    git init -q
  fi

  local repo_had_commits=true
  git rev-parse HEAD > /dev/null 2>&1 || repo_had_commits=false

  if [ "$generate_docs" = true ]; then
    __git_create_repo_generate_docs
  fi

  local created_initial_commit=false
  if [ "$repo_had_commits" = false ]; then
    echo -e "${CB_YELLOW}⚠️  No commits yet -- an initial commit is needed before pushing to GitHub.${C_RESET}"
    git status --short
    local reply
    read -r -p "Stage everything and create an initial commit now? [Y/n] " -n 1 reply < /dev/tty || reply="y"
    echo
    if [[ -n "$reply" && ! "$reply" =~ ^[Yy]$ ]]; then
      echo -e "${CB_RED}🚨 Aborted -- commit your work first, then re-run git-create-repo.${C_RESET}"
      return 1
    fi
    git add -A
    git commit -q -m "Initial commit"
    created_initial_commit=true
  elif [ "$generate_docs" = true ] && git status --porcelain -- .gitignore README.md 2> /dev/null | grep -q .; then
    git add -- .gitignore README.md
    git commit -q -m "chore: add generated .gitignore and README.md"
  fi

  local large_files
  large_files=$(__git_create_repo_find_large_files)
  if [ -n "$large_files" ]; then
    echo -e "${CB_RED}🚨 Found file(s) at or above GitHub's 100MB push limit -- this would be rejected mid-push:${C_RESET}"
    echo "  ${large_files//$'\n'/$'\n  '}"
    if [ "$created_initial_commit" = true ]; then
      git update-ref -d HEAD
      echo -e "${CB_YELLOW}Undid the initial commit so nothing oversized got committed.${C_RESET}"
    else
      echo -e "${CB_YELLOW}These are already committed in this repo's history -- untrack them (git rm --cached) and add a .gitignore entry, or use Git LFS, before retrying.${C_RESET}"
    fi
    echo -e "${CB_YELLOW}Tip: run 'mt-ai-gitignore' to generate a .gitignore for this project, then re-run git-create-repo.${C_RESET}"
    return 1
  fi

  repo_name="${repo_name:-$(basename "$PWD")}"

  if [ -z "$visibility" ]; then
    local vis_choice
    vis_choice=$(printf '%s\n' private public | fzf --prompt="📦 Repository Visibility > " --height=~10 --layout=reverse --border)
    if [ -z "$vis_choice" ]; then
      echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
      return 0
    fi
    visibility="--${vis_choice}"
  fi

  local -a gh_args=(repo create "$repo_name" "$visibility" --source=. --remote=origin --push)
  [ -n "$description" ] && gh_args+=(--description "$description")

  echo -e "${CB_BLUE}🚀 Creating GitHub repository '${repo_name}' (${visibility#--})...${C_RESET}"
  if gh "${gh_args[@]}"; then
    echo -e "${CB_GREEN}✅ Repository created and pushed.${C_RESET}"
    git config --get remote.origin.url
    return 0
  fi

  echo -e "${CB_RED}🚨 Failed to create the GitHub repository.${C_RESET}"
  if git config --get remote.origin.url > /dev/null 2>&1; then
    echo -e "${CB_YELLOW}'gh' had already created the GitHub repo and added 'origin' before the failure -- it may now exist but be empty.${C_RESET}"
    echo -e "${CB_YELLOW}Removing the local 'origin' remote so a retry isn't blocked; delete the empty GitHub repo yourself if 'gh' didn't already roll it back.${C_RESET}"
    git remote remove origin
  fi
  return 1
}

#######################################
# Git: Determine the routing key mt-git-clone uses to pick a default
# clone destination for a repository URL -- "bitbucket" for a Bitbucket
# host (its clone URL never encodes the workspace/project grouping, so
# BITBUCKET_SERVER/BITBUCKET_WORKSPACE are used instead of anything
# parsed here), or otherwise the path segment immediately before the
# repo name (e.g. "octocat" for github.com/octocat/repo.git -- the same
# position GitLab's immediate (sub)group falls in too).
# Arguments:
#   $1 - Repository clone URL (SSH scp-like, ssh://, or https://)
# Outputs:
#   "bitbucket", or the parsed owner/workspace segment
# Returns:
#   1 if the URL doesn't look like a recognizable owner/repo host URL
#######################################
__mt_git_clone_parse_owner() {
  local url="$1"
  local host path

  if [[ "$url" =~ ^[A-Za-z0-9_.+-]+@([^:/]+):(.+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    path="${BASH_REMATCH[2]}"
  elif [[ "$url" =~ ^[A-Za-z]+://([^/]+)/(.+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    path="${BASH_REMATCH[2]}"
  else
    return 1
  fi

  if [[ "${host,,}" == *bitbucket* ]]; then
    echo "bitbucket"
    return 0
  fi

  path="${path%.git}"
  path="${path%/}"
  local owner="${path%/*}"
  owner="${owner##*/}"
  [ -z "$owner" ] && return 1
  echo "$owner"
}

#######################################
# Git: Clone a repository into a sensibly routed default location
# instead of leaving it wherever the current directory happens to be --
# ~/vcs/personal/<owner>/<repo> for GitHub/GitLab/etc (the owner read
# straight off the clone URL), or
# ~/vcs/work/bitbucket/<BITBUCKET_SERVER>/<BITBUCKET_WORKSPACE>/<repo>
# for Bitbucket, since a Bitbucket clone URL never encodes the
# workspace/project grouping the way GitHub/GitLab encode the owner.
# Refuses to clone over an already-existing destination. The routed
# default can be overridden entirely (--path), or swapped for the
# current directory (--here).
# Usage: mt-git-clone <repo-url> [-p|--path <dir>] [--here] [--ide]
#        [-e|--explore] [-fr|--fetch-remote] [-c|--checkout <branch>]
# Options:
#   -p, --path <dir>          Clone into this exact directory instead of the routed default
#   --here                    Clone into the current directory instead of the routed default
#   --ide                     Open the cloned repo in the default IDE afterward
#   -e, --explore             Open the cloned repo's directory in the file manager afterward
#   -fr, --fetch-remote       Fetch every remote branch after cloning
#   -c, --checkout <branch>   Create and check out a new local branch from the default branch
#   -h, --help                 Show this help
# Globals:
#   VCS_PERSONAL, VCS_ROOT, BITBUCKET_SERVER, BITBUCKET_WORKSPACE, DEFAULT_IDE
#######################################
mt-git-clone() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local usage="Usage: mt-git-clone <repo-url> [-p|--path <dir>] [--here] [--ide] [-e|--explore] [-fr|--fetch-remote] [-c|--checkout <branch>]"
  local repo_url="" override_path="" clone_here=false
  local open_ide=false open_explorer=false fetch_remote=false checkout_branch=""

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -p | --path)
        override_path="$2"
        shift
        ;;
      --here) clone_here=true ;;
      --ide) open_ide=true ;;
      -e | --explore) open_explorer=true ;;
      -fr | --fetch-remote) fetch_remote=true ;;
      -c | --checkout)
        checkout_branch="$2"
        shift
        ;;
      -*)
        echo "$usage" >&2
        return 1
        ;;
      *) repo_url="$1" ;;
    esac
    shift
  done

  if [ -z "$repo_url" ]; then
    echo "$usage" >&2
    return 1
  fi

  local repo_name
  repo_name=$(basename "$repo_url" .git)

  local target_dir
  if [ -n "$override_path" ]; then
    target_dir="$override_path"
  elif [ "$clone_here" = true ]; then
    target_dir="${PWD}/${repo_name}"
  else
    local owner
    owner=$(__mt_git_clone_parse_owner "$repo_url")
    if [ -z "$owner" ]; then
      echo -e "${CB_RED}🚨 Couldn't determine an owner/workspace from that URL. Use --path to specify a destination directly.${C_RESET}"
      return 1
    fi
    if [ "$owner" = "bitbucket" ]; then
      if [ -z "$BITBUCKET_SERVER" ] || [ -z "$BITBUCKET_WORKSPACE" ]; then
        echo -e "${CB_RED}🚨 BITBUCKET_SERVER/BITBUCKET_WORKSPACE aren't configured -- set them via mt-wizard-git, or clone with --path instead.${C_RESET}"
        return 1
      fi
      target_dir="${VCS_ROOT:-$HOME/vcs}/work/bitbucket/${BITBUCKET_SERVER}/${BITBUCKET_WORKSPACE}/${repo_name}"
    else
      target_dir="${VCS_PERSONAL:-$HOME/vcs/personal}/${owner}/${repo_name}"
    fi
  fi

  if [ -e "$target_dir" ]; then
    echo -e "${CB_YELLOW}⚠️  ${repo_name} already exists at: ${target_dir}${C_RESET}"
    return 1
  fi

  mkdir -p "$(dirname "$target_dir")"

  echo -e "${CB_BLUE}📥 Cloning ${repo_name} into ${target_dir}...${C_RESET}"
  if ! git clone "$repo_url" "$target_dir"; then
    echo -e "${CB_RED}🚨 Clone failed.${C_RESET}"
    return 1
  fi
  echo -e "${CB_GREEN}✅ Cloned to ${target_dir}${C_RESET}"

  if [ "$fetch_remote" = true ]; then
    echo -e "${CB_BLUE}🔄 Fetching all remote branches...${C_RESET}"
    git -C "$target_dir" fetch --all
  fi

  if [ -n "$checkout_branch" ]; then
    local default_branch
    default_branch=$(__mt_git_default_branch "$target_dir")
    if [ -z "$default_branch" ]; then
      echo -e "${CB_YELLOW}⚠️  Couldn't determine the default branch -- skipping checkout of '${checkout_branch}'.${C_RESET}"
    else
      echo -e "${CB_BLUE}🌱 Creating branch '${checkout_branch}' from ${default_branch}...${C_RESET}"
      git -C "$target_dir" checkout -b "$checkout_branch" "$default_branch"
    fi
  fi

  [ "$open_explorer" = true ] && __open_path_gui "$target_dir"

  if [ "$open_ide" = true ]; then
    local selected_ide="${DEFAULT_IDE:-vscode}"
    echo -e "${CB_BLUE}🚀 Opening in ${selected_ide}...${C_RESET}"
    if [ "$selected_ide" = "intellij" ]; then
      __launch_intellij "$target_dir" || echo -e "${CB_YELLOW}⚠️  Could not launch IntelliJ. Ensure 'idea' is on PATH.${C_RESET}"
    else
      code -n "$target_dir"
    fi
  fi
}

#######################################
# Git: Open current repository remote URL in default web browser
#######################################
git-view-remote() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  local origin_url
  origin_url=$(git config --get remote.origin.url 2> /dev/null)

  [ -z "$origin_url" ] && {
    echo "🚨 Error: No remote 'origin' found for the current repository."
    return 1
  }

  local web_url="$origin_url"
  if [[ "$web_url" == git@* ]]; then
    web_url="${web_url#git@}"
    web_url="${web_url/:/\//}"
    web_url="https://${web_url}"
  fi

  web_url="${web_url%.git}"
  web_url=$(echo "$web_url" | sed -E 's#([^:])//+#\1/#g')
  echo "🌐 Opening $web_url in browser..."
  __open_url "$web_url"
}

#######################################
# Git: Print a clean, color-coded, single-line log graph
#######################################
git-pretty-log() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  git log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(auto)%d%C(reset)' --all
}

#######################################
# Git: Print a repository's remote default branch name (e.g. main).
# Tries the local, already-cached ref first (refs/remotes/origin/HEAD)
# since it's instant, falling back to asking the remote directly (git
# remote show origin) only if that's unset -- the remote query is a
# real network round-trip and noticeably slower.
# Arguments:
#   $1 - Optional repo directory (defaults to the current directory)
# Outputs:
#   Prints the default branch name to STDOUT, or nothing if neither
#   method can determine one (e.g. no 'origin' remote)
#######################################
__mt_git_default_branch() {
  local repo_dir="${1:-.}"
  local branch
  branch=$(git -C "$repo_dir" symbolic-ref refs/remotes/origin/HEAD 2> /dev/null | sed 's@^refs/remotes/origin/@@')
  if [ -z "$branch" ]; then
    branch=$(git -C "$repo_dir" remote show origin 2> /dev/null | awk '/HEAD branch/ {print $NF}')
  fi
  echo "$branch"
}

#######################################
# Git: Delete local and remote branches merged into the default branch
#######################################
git-clean-merged() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local default_branch
  default_branch=$(__mt_git_default_branch)
  default_branch="${default_branch:-main}"

  echo -e "${CB_BLUE}🧹 Fetching latest remote state and pruning tracking branches...${C_RESET}"
  git fetch origin --prune

  echo -e "${CB_BLUE}🔄 Switching to ${default_branch} and pulling latest...${C_RESET}"
  git checkout "$default_branch" && git pull origin "$default_branch"

  echo -e "\n${CB_YELLOW}🔍 Scanning for fully merged local branches...${C_RESET}"
  local merged_branches
  merged_branches=$(git branch --merged | grep -v "\*" | grep -v -E "^[[:space:]]*${default_branch}$" | tr -d ' ' || true)

  if [ -z "$merged_branches" ]; then
    echo -e "${CB_GREEN}✅ Workspace is clean. No merged local branches found.${C_RESET}"
  else
    echo "$merged_branches" | xargs -n 1 git branch -d
    echo -e "${CB_GREEN}✅ Local branch cleanup complete.${C_RESET}"
  fi

  echo -e "\n${CB_YELLOW}🔍 Scanning for fully merged remote branches...${C_RESET}"
  local remote_merged
  remote_merged=$(git branch -r --merged "origin/$default_branch" | grep -v "\*" | grep -v HEAD | grep -v -E "origin/${default_branch}$" | sed 's/origin\///' | tr -d ' ' || true)

  if [ -z "$remote_merged" ]; then
    echo -e "${CB_GREEN}✅ No merged remote branches found on origin.${C_RESET}"
  else
    for r_branch in $remote_merged; do
      read -r -p "Delete remote branch 'origin/$r_branch'? [y/N] " -n 1 < /dev/tty
      echo
      if [[ $REPLY =~ ^[Yy]$ ]]; then
        git push origin --delete "$r_branch"
      fi
    done
    echo -e "${CB_GREEN}✅ Remote cleanup complete.${C_RESET}"
  fi
}

#######################################
# Git: Delete local and remote branches merged into default branch
#######################################
alias git-clean-local='git-clean-merged'

#######################################
# Git: Fetch the target branch and merge it into the current branch, saying
# whether a merge commit was made
# Globals (read, set by git-raise-pr):
#   current_branch, target_branch
# Returns:
#   0 once the branch contains the target, 1 on a conflict, a merge already
#   in progress or any other merge failure
#######################################
__git_raise_pr_sync_with_target() {
  # A later 'merge --abort' would throw away the caller's own unfinished merge
  if git rev-parse -q --verify MERGE_HEAD > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 A merge is already in progress. Commit or abort it, then run 'git-raise-pr' again.${C_RESET}"
    return 1
  fi

  echo -e "${CB_BLUE}🔄 Fetching latest from origin...${C_RESET}"
  if ! git fetch origin "$target_branch" > /dev/null 2>&1; then
    echo -e "${CB_YELLOW}⚠️  Could not fetch origin/${target_branch}; merging the last fetched copy.${C_RESET}"
  fi

  echo -e "${CB_BLUE}🔄 Ensuring ${current_branch} is up to date with origin/${target_branch}...${C_RESET}"
  local before after merge_output
  before=$(git rev-parse HEAD)
  if ! merge_output=$(git merge "origin/$target_branch" --no-edit 2>&1); then
    if git rev-parse -q --verify MERGE_HEAD > /dev/null 2>&1; then
      echo -e "${CB_RED}💥 Merge conflict detected with origin/${target_branch}!${C_RESET}"
      echo -e "${CB_YELLOW}The process has been gracefully aborted to preserve your code. Please resolve the conflicts manually, commit, and run 'git-raise-pr' again.${C_RESET}"
      git merge --abort > /dev/null 2>&1
    else
      echo -e "${CB_RED}🚨 Could not merge origin/${target_branch}:${C_RESET}"
      printf '%s\n' "$merge_output" >&2
    fi
    return 1
  fi

  after=$(git rev-parse HEAD)
  if [ "$before" = "$after" ]; then
    echo -e "${CB_GREEN}✅ Branch is up to date with origin/${target_branch}.${C_RESET}"
  else
    echo -e "${CB_YELLOW}🔀 Merged origin/${target_branch} into ${current_branch} (new commit $(git rev-parse --short HEAD)).${C_RESET}"
  fi
}

#######################################
# Git: Print the commit a push just sent, so a caller can wait on that SHA
# Globals (read, set by git-raise-pr):
#   current_branch
# Outputs:
#   One line with the branch and its full commit SHA
#######################################
__git_raise_pr_report_pushed() {
  echo -e "${CB_GREEN}📌 Pushed ${current_branch} at $(git rev-parse "$current_branch").${C_RESET}"
}

#######################################
# Git: Detect a dead (merged/closed) PR on the current branch and offer to
# recreate it under a new branch name; push directly if a PR is already open.
# Globals (read, set by git-raise-pr):
#   current_branch, target_branch
# Globals (written):
#   is_github, origin_url, current_branch (renamed if the branch is recreated)
#   __git_raise_pr_dead_pr_action -- "continue" | "done" | "error"
#######################################
__git_raise_pr_handle_dead_pr() {
  __git_raise_pr_dead_pr_action="continue"

  is_github=false
  origin_url=$(git config --get remote.origin.url)
  [[ "$origin_url" == *"github.com"* ]] && is_github=true

  local pr_state="NONE"
  if [ "$is_github" = true ] && command -v gh > /dev/null 2>&1; then
    pr_state=$(gh pr view "$current_branch" --json state -q .state 2> /dev/null || echo "NONE")
  fi

  if [ "$pr_state" = "OPEN" ]; then
    echo -e "${CB_GREEN}✅ An open PR already exists for this branch.${C_RESET}"
    echo -e "${CB_BLUE}🚀 Pushing latest changes to origin...${C_RESET}"
    if git push origin "$current_branch"; then
      __git_raise_pr_report_pushed
      __git_raise_pr_dead_pr_action="done"
    else
      __git_raise_pr_dead_pr_action="error"
    fi
  elif [ "$pr_state" = "MERGED" ] || [ "$pr_state" = "CLOSED" ]; then
    if ! __mt_has_tty; then
      echo -e "${CB_YELLOW}⚠️  This branch has a ${pr_state} PR. Run git-raise-pr from a terminal to recycle it, or check out a new branch.${C_RESET}"
      __git_raise_pr_dead_pr_action="error"
      return
    fi
    echo -e "${CB_YELLOW}⚠️  This branch has a ${pr_state} PR (Dead Branch).${C_RESET}"
    read -r -p "Would you like to delete this branch locally and checkout a new one? [Y/n] " -n 1 < /dev/tty || REPLY="n"
    echo
    if [ "$REPLY" = "y" ] || [ "$REPLY" = "Y" ] || [ -z "$REPLY" ]; then
      read -r -p "Delete the remote branch 'origin/$current_branch' as well? [Y/n] " -n 1 < /dev/tty || REPLY="n"
      echo
      if [ "$REPLY" = "y" ] || [ "$REPLY" = "Y" ] || [ -z "$REPLY" ]; then
        echo -e "${CB_BLUE}🗑️  Deleting remote branch...${C_RESET}"
        git push origin --delete "$current_branch" 2> /dev/null || echo -e "${CB_YELLOW}⚠️  Remote branch already deleted or unreachable.${C_RESET}"
      fi

      read -r -p "Enter new branch name: " new_branch < /dev/tty
      if [ -z "$new_branch" ]; then
        echo -e "${CB_RED}🚨 Aborted.${C_RESET}"
        __git_raise_pr_dead_pr_action="error"
        return
      fi
      git checkout -b "$new_branch"
      git branch -D "$current_branch"
      current_branch="$new_branch"
    else
      echo -e "${CB_RED}🚨 Aborted. Cannot raise a new PR on a branch with a closed/merged PR in GitHub without recreating it.${C_RESET}"
      __git_raise_pr_dead_pr_action="error"
    fi
  fi
}

#######################################
# Git: Push the current branch to origin, with fork-specific guidance on failure
# Globals (read, set by git-raise-pr):
#   current_branch, origin_url
#######################################
__git_raise_pr_push_branch() {
  echo -e "${CB_BLUE}🚀 Pushing ${current_branch} to origin...${C_RESET}"
  if ! git push -u origin "$current_branch"; then
    echo -e "\n${CB_RED}🚨 Error: Failed to push branch to origin.${C_RESET}"
    if [[ "$origin_url" == *"${UPSTREAM_REPO_PATH}"* ]]; then
      echo -e "${CB_YELLOW}💡 External Developer Detected: You do not have write access to the upstream repository.${C_RESET}"
      echo -e "To contribute updates, run ${CB_CYAN}mt-become-collaborator${C_RESET} to fork the repo and configure your sync URL automatically."
    fi
    return 1
  fi
  __git_raise_pr_report_pushed
}

#######################################
# Git: Ask [Y/n] whether to open a Pull Request in the browser,
# defaulting to yes on Enter. No terminal or a failed read means no,
# without a prompt. Returns success/failure rather than taking a URL
# directly so callers can defer computing the URL (e.g. an extra `gh`
# API call) until the user has actually confirmed they want it.
# Returns:
#   0 if the user confirmed (or accepted the default), 1 otherwise
#######################################
__git_raise_pr_confirm_open_browser() {
  __mt_has_tty || return 1
  local REPLY
  read -r -p "🌐 View Pull Request in browser? [Y/n] " -n 1 REPLY < /dev/tty || REPLY="n"
  echo
  [ "$REPLY" = "y" ] || [ "$REPLY" = "Y" ] || [ -z "$REPLY" ]
}

#######################################
# Git: Create the PR via GitHub CLI, or open the appropriate web compare URL
# for GitHub/GitLab/Bitbucket when 'gh' isn't available.
# GitHub rejects PR titles over 256 characters outright -- a hand-typed
# or AI-generated commit message easily exceeds that while still being a
# perfectly good PR title, so this truncates defensively rather than
# fail PR creation over it. The full original title is never lost, it's
# preserved as the first line of the PR body.
# Globals (read, set by git-raise-pr):
#   is_github, target_branch, pr_title, pr_body, origin_url, current_branch,
#   pr_close_source (Bitbucket only: "true" or "false"; empty = BITBUCKET_PR_CLOSE_SOURCE_DEFAULT),
#   pr_draft ("true" opens the PR as a draft; GitHub and Bitbucket API only)
#######################################
__git_raise_pr_create_or_open() {
  if [ "$is_github" = true ] && command -v gh > /dev/null 2>&1; then
    echo -e "${CB_BLUE}🛠️  Creating Pull Request via GitHub CLI...${C_RESET}"

    local repo_flag=() draft_flag=()
    [ -n "$UPSTREAM_REPO_PATH" ] && repo_flag=("--repo" "$UPSTREAM_REPO_PATH")
    [ "$pr_draft" = true ] && draft_flag=("--draft")

    # Check whether an open PR already exists for this branch.
    # This can happen when mt-push-update is run again after the PR has
    # already been created. In that case, the existing PR is the correct
    # destination for the newly pushed commits and should not be treated
    # as a failure.
    local existing_pr_url=""
    if [ "$is_github" = true ]; then
      local github_user
      github_user=$(gh api user --jq '.login' 2> /dev/null || true)

      if [ -n "$github_user" ]; then
        existing_pr_url=$(gh api \
          "repos/${UPSTREAM_REPO_PATH}/pulls?state=open&per_page=100" \
          --jq ".[] | select(.head.repo.full_name == \"${github_user}/$(basename "$UPSTREAM_REPO_PATH")\" and .head.ref == \"$current_branch\") | .html_url" \
          2> /dev/null | head -n 1)
      fi
    fi

    if [ -n "$existing_pr_url" ]; then
      echo -e "${CB_GREEN}✅ Open Pull Request found. Latest changes have been pushed to the existing PR.${C_RESET}"
      [ "$pr_draft" = true ] && echo -e "${CB_YELLOW}⚠️  -d not applied: an open PR for this branch already exists; mark it as a draft there.${C_RESET}"
      __git_raise_pr_confirm_open_browser && __open_url "$existing_pr_url"
      return 0
    fi

    if [ -n "$pr_title" ] && [ "${#pr_title}" -gt 250 ]; then
      pr_body="Full title: ${pr_title}
${pr_body}"
      pr_title="${pr_title:0:247}..."
    fi

    local pr_success=0
    local pr_url=""

    if [ -n "$pr_title" ]; then
      pr_url=$(gh pr create \
        --base "$target_branch" \
        "${repo_flag[@]}" \
        "${draft_flag[@]}" \
        --title "$pr_title" \
        --body "$pr_body") || pr_success=1
    else
      pr_url=$(gh pr create \
        --base "$target_branch" \
        "${repo_flag[@]}" \
        "${draft_flag[@]}" \
        --fill) || pr_success=1
    fi

    if [ $pr_success -ne 0 ]; then
      echo -e "${CB_RED}🚨 Pull Request creation failed.${C_RESET}"
      return 1
    fi

    echo -e "${CB_GREEN}✅ Pull Request created successfully!${C_RESET}"
    echo "$pr_url"

    __git_raise_pr_confirm_open_browser && __open_url "$pr_url"
  else
    if [[ "$origin_url" == *bitbucket.org* ]]; then
      local bitbucket_repo bitbucket_pr_url
      echo -e "${CB_BLUE}🛠️  Creating Pull Request via Bitbucket API...${C_RESET}"
      bitbucket_repo=$(__mt_bb_resolve_repo)
      if bitbucket_pr_url=$(__mt_bb_create_pull_request "$bitbucket_repo" "$current_branch" "$target_branch" "$pr_title" "$pr_body" "$pr_close_source" "$pr_draft") && [ -n "$bitbucket_pr_url" ]; then
        echo -e "${CB_GREEN}✅ Pull Request ready:${C_RESET}"
        echo "$bitbucket_pr_url"
        __git_raise_pr_confirm_open_browser && __open_url "$bitbucket_pr_url"
        return 0
      fi
      echo -e "${CB_YELLOW}⚠️  Bitbucket API request failed. Falling back to the browser...${C_RESET}"
    fi
    echo -e "${CB_YELLOW}⚠️  'gh' CLI not found or using non-GitHub repository. Opening browser to create PR manually...${C_RESET}"
    [ "$pr_draft" = true ] && echo -e "${CB_YELLOW}⚠️  -d cannot be applied from the browser; mark the PR as a draft there.${C_RESET}"

    local web_url="$origin_url"

    if [[ "$web_url" == git@* ]]; then
      web_url="${web_url#git@}"
      web_url="${web_url/:/\/}"
      web_url="https://${web_url}"
    fi

    web_url="${web_url%.git}"

    if [[ "$web_url" == *"bitbucket.org"* ]]; then
      web_url="${web_url}/pull-requests/new?source=${current_branch}&dest=${target_branch}"
    elif [[ "$web_url" == *"gitlab.com"* ]]; then
      web_url="${web_url}/-/merge_requests/new?merge_request[source_branch]=${current_branch}&merge_request[target_branch]=${target_branch}"
    elif [[ "$web_url" == *"github.com"* ]]; then
      web_url="${web_url}/compare/${target_branch}...${current_branch}?expand=1"
    fi

    __open_url "$web_url"
  fi

  return 0
}

#######################################
# Git: Push current branch and raise a Pull Request (GitHub/GitLab/Bitbucket).
# GitHub uses the gh CLI; Bitbucket uses the API when credentials are set
# (reusing an already-open PR for the branch); everything else opens the browser.
# The target branch is merged into the current one before pushing (see -n).
# Usage: git-raise-pr [-b target_branch] [-t pr_title] [-m pr_body] [-k] [-d] [-n]
# Options:
#   -b <branch>   Target branch to merge into (defaults to default branch)
#   -t <title>    Pull Request title
#   -m <message>  Pull Request body or description
#   -k            Bitbucket only: keep the source branch after merge (default: close it).
#                 Ignored on GitHub, where branch deletion is a repository setting
#   -d            Open the Pull Request as a draft (GitHub and the Bitbucket API; with the browser
#                 fallback, or when an open PR for the branch already exists, it is not applied)
#   -n            Do not fetch or merge the target; push the branch as it is
# Returns:
#   0 on success, 1 on bad usage, a failed merge or a failed push
# Outputs:
#   What the sync did, then the pushed branch and its commit SHA
#######################################
git-raise-pr() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local target_branch="" pr_title="" pr_body="" pr_close_source=true pr_draft=false skip_sync=false

  local OPTIND opt
  while getopts "b:t:m:kdn" opt; do
    case ${opt} in
      b) target_branch="$OPTARG" ;;
      t) pr_title="$OPTARG" ;;
      m) pr_body="$OPTARG" ;;
      k) pr_close_source=false ;;
      d) pr_draft=true ;;
      n) skip_sync=true ;;
      \?)
        echo "Usage: git-raise-pr [-b <target_branch>] [-t <pr_title>] [-m <pr_body>] [-k] [-d] [-n]" >&2
        return 1
        ;;
    esac
  done
  shift $((OPTIND - 1))

  local default_branch
  default_branch=$(__mt_git_default_branch)
  default_branch="${default_branch:-main}"
  target_branch="${target_branch:-$default_branch}"

  local current_branch
  current_branch=$(git branch --show-current)

  if [ -z "$current_branch" ]; then
    echo -e "${CB_RED}🚨 Error: Not currently on any branch.${C_RESET}"
    return 1
  fi

  if [ "$current_branch" = "$target_branch" ]; then
    echo -e "${CB_RED}🚨 Error: You are currently on the target branch ($target_branch). Please checkout a new feature branch first.${C_RESET}"
    return 1
  fi

  if [ "$skip_sync" = false ]; then
    __git_raise_pr_sync_with_target || return 1
  fi

  local is_github=false
  local origin_url=""
  local __git_raise_pr_dead_pr_action="continue"
  __git_raise_pr_handle_dead_pr
  case "$__git_raise_pr_dead_pr_action" in
    done) return 0 ;;
    error) return 1 ;;
  esac

  __git_raise_pr_push_branch || return 1
  __git_raise_pr_create_or_open
}

#######################################
# Git: Fetch upstream origin and rebase current branch onto default branch
#######################################
git-default-rebase() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local current_branch
  current_branch=$(git branch --show-current)

  local default_branch
  default_branch=$(__mt_git_default_branch)
  default_branch="${default_branch:-main}"

  if [ "$current_branch" = "$default_branch" ]; then
    echo "You are already on the default branch (${default_branch}). Pulling latest..."
    git pull origin "$default_branch"
    return 0
  fi

  echo -e "${CB_BLUE}🔄 Fetching remote and rebasing ${current_branch} onto origin/${default_branch}...${C_RESET}"
  git fetch origin
  git rebase "origin/$default_branch"
}

#######################################
# Git: Hard reset local branch to upstream state and wipe untracked files
#######################################
git-nuke() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local current_branch
  current_branch=$(git branch --show-current)

  if [ -z "$current_branch" ]; then
    echo "🚨 Error: Not currently on any branch."
    return 1
  fi

  echo -e "${CB_RED}⚠️  WARNING: This will DESTROY all local uncommitted changes AND untracked files.${C_RESET}"
  read -r -p "Reset '${current_branch}' to origin/${current_branch}? [y/N] " -n 1 < /dev/tty
  echo

  if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo "💥 Nuking local environment..."
    git fetch origin > /dev/null 2>&1
    if ! git ls-remote --exit-code --heads origin "$current_branch" > /dev/null 2>&1; then
      echo -e "${CB_RED}🚨 Error: Upstream branch 'origin/$current_branch' does not exist. Cannot safely reset.${C_RESET}"
      return 1
    fi
    git reset --hard "origin/$current_branch"
    git clean -fd
    echo -e "${CB_GREEN}✅ Branch reset to upstream state.${C_RESET}"
  else
    echo "🛑 Aborted."
  fi
}

#######################################
# Git: Change directory to the current repository's top-level root,
# regardless of how deep the working directory is nested inside it
# Usage: cd-repo-root
#######################################
cd-repo-root() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local repo_root
  repo_root=$(git rev-parse --show-toplevel 2> /dev/null)
  if [ -z "$repo_root" ]; then
    echo -e "${CB_RED}🚨 Not inside a Git repository.${C_RESET}"
    return 1
  fi

  cd "$repo_root" || return 1
}

#######################################
# Git: Stage all files, commit with provided message, and push
# Usage: git-push-all "commit message"
# Arguments:
#   $1 - Commit message string (Required)
#######################################
git-push-all() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local commit_msg="${1:-}"

  if [ -z "$commit_msg" ]; then
    echo -e "${CB_RED}🚨 Error: A commit message is required.${C_RESET}"
    echo -e "Usage: git-push-all \"Your commit message\""
    return 1
  fi

  git add .

  if git diff --staged --quiet; then
    echo -e "${CB_GREEN}✅ No changes staged to commit.${C_RESET}"
    return 0
  fi

  echo -e "${CB_BLUE}📦 Committing changes...${C_RESET}"
  git commit -m "$commit_msg"

  echo -e "${CB_BLUE}🚀 Pushing changes to remote...${C_RESET}"
  git push
}

#######################################
# Git: Language-aware automatic code formatter (Shell, Python, Terraform, Prettier)
# Arguments:
#   $1 - Target directory path (default: .)
#######################################
__git_auto_format() {
  local target_dir="${1:-.}"

  if [ "${GIT_FORMAT_ON_PUSH:-true}" = "false" ]; then
    return 0
  fi

  echo "🧹 Running language auto-formatters..."

  if command -v shfmt > /dev/null 2>&1; then
    if find "$target_dir" -type f \( -name "*.sh" -o -name "*.bash" \) | read -r; then
      shfmt -i 2 -ci -sr -w "$target_dir" > /dev/null 2>&1 || true
    fi
  fi

  if find "$target_dir" -type f -name "*.py" | read -r; then
    if command -v ruff > /dev/null 2>&1; then
      ruff check --select I --fix "$target_dir" > /dev/null 2>&1 || true
      ruff format "$target_dir" > /dev/null 2>&1 || true
    fi
    if command -v yapf > /dev/null 2>&1; then
      yapf -r -i --style="{based_on_style: google, column_limit: 88, spaces_before_comment: 2}" "$target_dir" > /dev/null 2>&1 || true
    fi
  fi

  if command -v terraform > /dev/null 2>&1; then
    if find "$target_dir" -type f -name "*.tf" | read -r; then
      terraform fmt -recursive "$target_dir" > /dev/null 2>&1 || true
    fi
  fi

  if command -v prettier > /dev/null 2>&1; then
    if find "$target_dir" -type f \( -name "*.yml" -o -name "*.yaml" -o -name "*.json" -o -name "*.md" \) | read -r; then
      prettier --write "$target_dir/**/*.{yml,yaml,json,md}" > /dev/null 2>&1 || true
    fi
  fi
}

#######################################
# Git: Find every git repository under a search root
# Arguments:
#   $1 - Root directory to search
# Outputs:
#   Prints one repository's absolute path per line
#######################################
__mt_vcs_find_repos() {
  local search_dir="$1"
  find "$search_dir" -type d -exec test -d "{}/.git" \; -prune -print
}

#######################################
# Git: Break a repo's absolute path down into its VCS_ROOT-relative
# scope/provider/workspace/project segments. Work-scope repos are five
# levels deep, VCS_ROOT/work/<provider>/<workspace>/<project>/<repo> --
# a Bitbucket/GitHub "project" is a grouping of many individual repos,
# not a repo itself (e.g. platform groups 50+ real repos under it).
# Personal-scope repos have no such grouping: VCS_ROOT/personal/<project>
# is just two levels, and the project IS the repo.
# Arguments:
#   $1 - Absolute repo path
# Outputs:
#   Prints "scope|provider|workspace|project" -- provider/workspace are
#   always empty for personal scope, and project is empty only if the
#   scope itself doesn't match personal or work.
#######################################
__mt_vcs_path_context() {
  local repo_path="$1"
  local vcs_root_dir="${VCS_ROOT:-$HOME/vcs}"
  local rel_path="${repo_path#"$vcs_root_dir"/}"

  local -a parts
  IFS='/' read -ra parts <<< "$rel_path"

  local scope="${parts[0]:-}"
  local provider="" workspace="" project=""
  if [ "$scope" = "work" ]; then
    provider="${parts[1]:-}"
    workspace="${parts[2]:-}"
    project="${parts[3]:-}"
  elif [ "$scope" = "personal" ]; then
    project="${parts[1]:-}"
  fi

  echo "${scope}|${provider}|${workspace}|${project}"
}

#######################################
# Git: Test whether a repo's path matches the given scope/provider/
# workspace/project filters (see __mt_vcs_path_context for the tree
# layout this assumes). An empty filter always matches; a provider/
# workspace/project filter can never match a personal-scope repo (that
# layout has no such path segments), which correctly excludes them
# rather than erroring.
# Arguments:
#   $1 - Absolute repo path
#   $2 - Scope filter (work|personal|"")
#   $3 - Provider filter ("" or exact name)
#   $4 - Workspace filter ("" or exact name)
#   $5 - Project filter ("" or exact project/repo folder name)
# Returns:
#   0 if the repo matches every given filter, 1 otherwise
#######################################
__mt_vcs_matches_filter() {
  local repo_path="$1" scope="$2" provider="$3" workspace="$4" project="$5"
  local context
  context=$(__mt_vcs_path_context "$repo_path")
  local repo_scope repo_provider repo_workspace repo_project
  IFS='|' read -r repo_scope repo_provider repo_workspace repo_project <<< "$context"

  [ -n "$scope" ] && [ "$repo_scope" != "$scope" ] && return 1
  [ -n "$provider" ] && [ "$repo_provider" != "$provider" ] && return 1
  [ -n "$workspace" ] && [ "$repo_workspace" != "$workspace" ] && return 1
  [ -n "$project" ] && [ "$repo_project" != "$project" ] && return 1
  return 0
}

#######################################
# Git: Scan VCS root and list all local repositories, optionally
# narrowed to a scope/provider/workspace/project -- useful on its own
# now that a single work-scope project can group 50+ repos (see
# __mt_vcs_path_context).
# Usage: mt-repos [-s work|personal] [-p provider] [-w workspace]
#                 [-pr project]
# Options:
#   -s, --scope <work|personal>   Only list repos under this scope
#   -p, --provider <name>         Only list repos under this provider (work scope only, e.g. bitbucket)
#   -w, --workspace <name>        Only list repos under this workspace (work scope only, e.g. acme-corp)
#   -pr, --project <name>         Only list repos under this project (work scope; e.g. platform groups many repos) or this exact repo (personal scope)
#   -h, --help                    Show this help
# Globals:
#   VCS_ROOT, WSL_DISTRO_NAME
#######################################
mt-repos() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local scope="" provider="" workspace="" project=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -s | --scope)
        scope="${2,,}"
        if [[ "$scope" != "work" && "$scope" != "personal" ]]; then
          echo "mt-repos: --scope must be 'work' or 'personal'" >&2
          return 1
        fi
        shift 2 || shift
        ;;
      -p | --provider)
        provider="$2"
        shift 2 || shift
        ;;
      -w | --workspace)
        workspace="$2"
        shift 2 || shift
        ;;
      -pr | --project)
        project="$2"
        shift 2 || shift
        ;;
      *)
        echo "Usage: mt-repos [-s work|personal] [-p provider] [-w workspace] [-pr project]" >&2
        return 1
        ;;
    esac
  done

  local search_dir="${VCS_ROOT:-$HOME/vcs}"
  if [ ! -d "$search_dir" ]; then
    echo -e "${CB_RED}🚨 Error: VCS root directory '$search_dir' not found.${C_RESET}"
    return 1
  fi

  echo -e "${CB_BLUE}🔍 Scanning '$search_dir' for Git repositories...${C_RESET}"

  local tmp_out
  tmp_out=$(mktemp)

  local repo_path total=0 matched=0
  while IFS= read -r repo_path; do
    [ -z "$repo_path" ] && continue
    ((++total))
    __mt_vcs_matches_filter "$repo_path" "$scope" "$provider" "$workspace" "$project" || continue
    ((++matched))

    local repo_name
    repo_name=$(basename "$repo_path")

    local context
    context=$(__mt_vcs_path_context "$repo_path")
    local repo_scope repo_provider repo_workspace repo_project
    IFS='|' read -r repo_scope repo_provider repo_workspace repo_project <<< "$context"

    local repo_type="Root"
    [ -n "$repo_scope" ] && repo_type="$(tr '[:lower:]' '[:upper:]' <<< "${repo_scope:0:1}")${repo_scope:1}"

    local context_disp="--"
    [ "$repo_scope" = "work" ] && context_disp="${repo_provider}/${repo_workspace}/${repo_project}"

    local branch
    branch=$(git -C "$repo_path" branch --show-current 2> /dev/null || echo "HEAD detached")
    [ -z "$branch" ] && branch="No commits"

    local remote
    remote=$(git -C "$repo_path" config --get remote.origin.url 2> /dev/null || echo "No remote")

    echo "${repo_type}|${context_disp}|${repo_name}|${branch}|${remote}|${repo_path}" >> "$tmp_out"
  done < <(__mt_vcs_find_repos "$search_dir")

  if [ "$matched" -eq 0 ]; then
    if [ "$total" -eq 0 ]; then
      echo -e "${CB_YELLOW}⚠️ No Git repositories found in $search_dir.${C_RESET}"
    else
      echo -e "${CB_YELLOW}⚠️  No repositories matched the given filters (${total} scanned).${C_RESET}"
    fi
    rm -f "$tmp_out"
    return 0
  fi

  echo -e "\n${CB_CYAN}📦 Found $matched repositories in $search_dir:${C_RESET}\n"

  sort -t'|' -k1,1 -k2,2 -k3,3 "$tmp_out" -o "$tmp_out"

  local awk_script="$HOME/.bash.d/lib/awk/mt_repos_table.awk"
  awk -F'|' -v home="$HOME" -v wsl_distro="${WSL_DISTRO_NAME:-Debian}" -v blue="$CB_BLUE" -v green="$CB_GREEN" -v yellow="$CB_YELLOW" -v dim="$C_DIM" -v rst="$C_RESET" -v magenta="$CB_MAGENTA" -v cyan="$CB_CYAN" -f "$awk_script" "$tmp_out"

  echo ""
  rm -f "$tmp_out"
}

#######################################
# Git: Run a git subcommand across every repo matching mt-repos' own
# scope/provider/workspace/project filters (see __mt_vcs_matches_filter)
# -- a targeted tracked-file check ('ls-files -- path'), a one-line
# HEAD summary ('log -1 --format=%H'), or any other read query, without
# a manual loop over mt-repos' own output. Read-only by convention: this
# doesn't guard against a destructive git subcommand -- it's exactly as
# dangerous as running that subcommand yourself in each matched repo.
# Usage: mt-repos-run [-s work|personal] [-p provider] [-w workspace]
#                     [-pr project] -- <git-subcommand> [args...]
# Options:
#   -s, --scope <work|personal>   Only run in repos under this scope
#   -p, --provider <name>         Only run in repos under this provider (work scope only)
#   -w, --workspace <name>        Only run in repos under this workspace (work scope only)
#   -pr, --project <name>         Only run in repos under this project (work scope) or this exact repo (personal scope)
#   -h, --help                    Show this help
# Globals:
#   VCS_ROOT
#######################################
mt-repos-run() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local scope="" provider="" workspace="" project=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -s | --scope)
        scope="${2,,}"
        if [[ "$scope" != "work" && "$scope" != "personal" ]]; then
          echo "mt-repos-run: --scope must be 'work' or 'personal'" >&2
          return 1
        fi
        shift 2 || shift
        ;;
      -p | --provider)
        provider="$2"
        shift 2 || shift
        ;;
      -w | --workspace)
        workspace="$2"
        shift 2 || shift
        ;;
      -pr | --project)
        project="$2"
        shift 2 || shift
        ;;
      --)
        shift
        break
        ;;
      *)
        echo "Usage: mt-repos-run [-s work|personal] [-p provider] [-w workspace] [-pr project] -- <git-subcommand> [args...]" >&2
        return 1
        ;;
    esac
  done

  if [ "$#" -eq 0 ]; then
    echo "Usage: mt-repos-run [-s work|personal] [-p provider] [-w workspace] [-pr project] -- <git-subcommand> [args...]" >&2
    return 1
  fi

  local search_dir="${VCS_ROOT:-$HOME/vcs}"
  if [ ! -d "$search_dir" ]; then
    echo -e "${CB_RED}🚨 Error: VCS root directory '$search_dir' not found.${C_RESET}"
    return 1
  fi

  local repo_path matched=0
  while IFS= read -r repo_path; do
    [ -z "$repo_path" ] && continue
    __mt_vcs_matches_filter "$repo_path" "$scope" "$provider" "$workspace" "$project" || continue
    ((++matched))
    echo -e "${CB_CYAN}▶ $(basename "$repo_path")${C_RESET}"
    git -C "$repo_path" "$@"
    echo
  done < <(__mt_vcs_find_repos "$search_dir")

  if [ "$matched" -eq 0 ]; then
    echo -e "${CB_YELLOW}⚠️  No repositories matched the given filters.${C_RESET}"
  fi
}

GREP_REPOS_REMOTE_REFS_PREFIX="refs/remotes/"
GREP_REPOS_REFS_AWK="$HOME/.bash.d/lib/awk/grep_refs.awk"

#######################################
# Git: Search file contents on the remote-tracking branches of one repo
# without checking anything out (no fetch -- refs are as fresh as the last one)
# Arguments:
#   $1 - Repository path, $2 - path shown in the output (relative to the VCS root)
#   $3 - Remote-tracking ref glob relative to refs/remotes/ (empty: all)
#   $4 - Extended regex, $5 - file-name glob (may be empty)
#   $6 - 1 to print file paths only, $7 - 1 to merge identical hits across refs
# Outputs:
#   "repo/ref:path:line:text" lines ("repo/ref:path" with files-only)
#######################################
__mt_grep_repo_refs() {
  local repo_path="$1" display_path="$2" ref_glob="$3" pattern="$4" file_glob="$5" files_only="$6" unique="$7"
  local -a refs=() grep_args=(-I -E)
  mapfile -t refs < <(git -C "$repo_path" for-each-ref --format='%(refname)' "${GREP_REPOS_REMOTE_REFS_PREFIX}${ref_glob}" 2> /dev/null | grep -v '/HEAD$')
  [ "${#refs[@]}" -eq 0 ] && return 0
  if [ "$files_only" -eq 1 ]; then
    grep_args+=(-l)
  else
    grep_args+=(-n)
  fi
  local -a pathspec=()
  [ -n "$file_glob" ] && pathspec=(-- ":(glob)**/${file_glob}")
  git -C "$repo_path" grep "${grep_args[@]}" -e "$pattern" "${refs[@]}" "${pathspec[@]}" 2> /dev/null |
    awk -v repo="$display_path" -v strip="$GREP_REPOS_REMOTE_REFS_PREFIX" -v unique="$unique" -f "$GREP_REPOS_REFS_AWK"
}

#######################################
# Git: Search file contents and/or file names across every local repo
# under VCS_ROOT, optionally narrowed to a scope/provider/workspace/
# project -- a multi-repo replacement for hand-rolled 'grep -rIl' +
# 'find' loops. Skips .git, node_modules, .terraform and virtualenvs.
# Usage: mt-grep-repos [-s work|personal] [-p provider] [-w workspace]
#                      [-pr project] [-g <glob>] [-l] [-N <name-glob>]
#                      [-b <ref-glob> | -B] [-u] [<pattern>]
# Arguments:
#   <pattern>                     Extended regex to search file contents for
# Options:
#   -s, --scope <work|personal>   Only search repos under this scope
#   -p, --provider <name>         Only search repos under this provider (work scope only)
#   -w, --workspace <name>        Only search repos under this workspace (work scope only)
#   -pr, --project <name>         Only search repos under this project (work scope) or this exact repo (personal scope)
#   -g, --glob <glob>             Only search files whose name matches this glob (e.g. '*.tf')
#   -l, --files-only              Print matching file paths only, not matching lines
#   -N, --name <name-glob>        List files whose name matches this glob (no <pattern> needed)
#   -b, --branches <ref-glob>     Search remote-tracking branches instead of the working tree, e.g. 'origin/*'
#                                 or 'origin/release/*' (no fetch: refs are as fresh as the last fetch,
#                                 see mt-bulk-update); output is repo/ref:path:line:text
#   -B, --all-branches            Search every remote-tracking branch
#   -u, --unique                  With -b/-B, merge identical hits found on several branches into one
#                                 line: repo/ref1,ref2:path:line:text
#   -h, --help                    Show this help
# Globals:
#   VCS_ROOT
# Returns:
#   0 if anything matched, 1 otherwise (also on bad usage, e.g. -N with -b/-B)
#######################################
mt-grep-repos() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local scope="" provider="" workspace="" project="" glob="" name_glob="" files_only=0 ref_glob="" search_refs=0 unique=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -s | --scope)
        scope="${2,,}"
        if [[ "$scope" != "work" && "$scope" != "personal" ]]; then
          echo "mt-grep-repos: --scope must be 'work' or 'personal'" >&2
          return 1
        fi
        shift 2 || shift
        ;;
      -p | --provider)
        provider="$2"
        shift 2 || shift
        ;;
      -w | --workspace)
        workspace="$2"
        shift 2 || shift
        ;;
      -pr | --project)
        project="$2"
        shift 2 || shift
        ;;
      -g | --glob)
        glob="$2"
        shift 2 || shift
        ;;
      -N | --name)
        name_glob="$2"
        shift 2 || shift
        ;;
      -l | --files-only)
        files_only=1
        shift
        ;;
      -b | --branches)
        ref_glob="$2"
        search_refs=1
        shift 2 || shift
        ;;
      -B | --all-branches)
        ref_glob=""
        search_refs=1
        shift
        ;;
      -u | --unique)
        unique=1
        shift
        ;;
      *)
        break
        ;;
    esac
  done

  local pattern="${1:-}"
  if [ -z "$pattern" ] && [ -z "$name_glob" ]; then
    echo "Usage: mt-grep-repos [filters] [-g <glob>] [-l] [-N <name-glob>] [-b <ref-glob> | -B] [-u] [<pattern>]" >&2
    return 1
  fi
  if [ "$search_refs" -eq 1 ] && { [ -n "$name_glob" ] || [ -z "$pattern" ]; }; then
    echo "mt-grep-repos: -b/-B search file contents and need a <pattern>; -N is not supported with them" >&2
    return 1
  fi
  if [ "$unique" -eq 1 ] && [ "$search_refs" -eq 0 ]; then
    echo "mt-grep-repos: --unique needs -b or -B" >&2
    return 1
  fi

  local search_dir="${VCS_ROOT:-$HOME/vcs}"
  if [ ! -d "$search_dir" ]; then
    echo -e "${CB_RED}🚨 Error: VCS root directory '$search_dir' not found.${C_RESET}"
    return 1
  fi

  local -a prune_dirs=(.git node_modules .terraform .venv venv __pycache__)
  local -a grep_args=(-rIE --color=never)
  local prune_dir
  for prune_dir in "${prune_dirs[@]}"; do
    grep_args+=(--exclude-dir="$prune_dir")
  done
  [ -n "$glob" ] && grep_args+=(--include="$glob")
  if [ "$files_only" -eq 1 ]; then
    grep_args+=(-l)
  else
    grep_args+=(-n)
  fi

  local repo_path found=0
  while IFS= read -r repo_path; do
    [ -z "$repo_path" ] && continue
    __mt_vcs_matches_filter "$repo_path" "$scope" "$provider" "$workspace" "$project" || continue
    if [ "$search_refs" -eq 1 ]; then
      local ref_hits
      ref_hits=$(__mt_grep_repo_refs "$repo_path" "${repo_path#"$search_dir"/}" "$ref_glob" "$pattern" "$glob" "$files_only" "$unique")
      if [ -n "$ref_hits" ]; then
        echo "$ref_hits"
        found=1
      fi
      continue
    fi
    if [ -n "$name_glob" ]; then
      local name_hits
      name_hits=$(find "$repo_path" \( -name .git -o -name node_modules -o -name .terraform -o -name .venv -o -name venv -o -name __pycache__ \) -prune -o -type f -name "$name_glob" -print)
      if [ -n "$name_hits" ]; then
        echo "$name_hits"
        found=1
      fi
    fi
    if [ -n "$pattern" ]; then
      local content_hits
      content_hits=$(grep "${grep_args[@]}" -e "$pattern" "$repo_path" 2> /dev/null)
      if [ -n "$content_hits" ]; then
        echo "$content_hits"
        found=1
      fi
    fi
  done < <(__mt_vcs_find_repos "$search_dir")

  [ "$found" -eq 1 ]
}

#######################################
# Git: Quick orientation for starting a code review -- current branch
# and uncommitted-file status plus a clean file tree, so there's no
# need to fall back to raw 'git status' and 'find'/tree-clean's own eza
# call separately before reading through a repo's structure.
# Usage: git-review-start [-d <depth>]
# Options:
#   -d, --depth <n>   Tree depth passed to eza --tree (default: 3)
#######################################
git-review-start() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local depth=3
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -d | --depth)
        depth="$2"
        shift 2 || shift
        ;;
      *)
        echo "Usage: git-review-start [-d <depth>]" >&2
        return 1
        ;;
    esac
  done

  if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 Not inside a git repository.${C_RESET}"
    return 1
  fi

  echo -e "${CB_BLUE}🌿 Branch & Status${C_RESET}"
  git status --short --branch

  echo -e "\n${CB_BLUE}🌳 File Tree (depth ${depth})${C_RESET}"
  eza --tree --level "$depth" -I ".git|node_modules|__pycache__|.terraform|venv|.venv|.mt_cache*|target"
}

#######################################
# Git: List the open pull requests for the current repo, or show the
# diff of one PR / the current branch against its base branch -- the
# review companion to git-review-start.
# Usage: git-review-prs [-n <pr>] [-b [<base>]] [-s]
# Options:
#   -n, --pr <number>    Show this pull request's diff (via gh, or bb-pr on Bitbucket Cloud remotes)
#   -b, --base <branch>  Show HEAD's diff against this branch (merge-base diff);
#                        defaults to the repo's default branch when omitted
#   -s, --stat           Show a diffstat instead of the full diff
#   -h, --help           Show this help
# With no -n or -b, lists open pull requests.
# Supports both GitHub (gh) and Bitbucket Cloud (bb-pr) origin remotes.
# Returns:
#   0 on success, 1 on usage errors or when not in a git repository
#######################################
git-review-prs() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local pr_number="" base_branch="" use_base=0 stat_only=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -n | --pr)
        pr_number="$2"
        shift 2 || shift
        ;;
      -b | --base)
        use_base=1
        if [ -n "${2:-}" ] && [[ "$2" != -* ]]; then
          base_branch="$2"
          shift
        fi
        shift
        ;;
      -s | --stat)
        stat_only=1
        shift
        ;;
      *)
        echo "Usage: git-review-prs [-n <pr>] [-b [<base>]] [-s]" >&2
        return 1
        ;;
    esac
  done

  if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 Not inside a git repository.${C_RESET}"
    return 1
  fi

  local is_bitbucket=0
  [[ "$(git remote get-url origin 2> /dev/null)" == *bitbucket.org* ]] && is_bitbucket=1

  if [ -n "$pr_number" ]; then
    if [ "$is_bitbucket" -eq 1 ]; then
      if [ "$stat_only" -eq 1 ]; then
        bb-pr --diffstat "$pr_number"
      else
        bb-pr --diff "$pr_number"
      fi
    elif [ "$stat_only" -eq 1 ]; then
      gh pr diff "$pr_number" --name-only
    else
      gh pr diff "$pr_number"
    fi
    return $?
  fi

  if [ "$use_base" -eq 1 ]; then
    if [ -z "$base_branch" ]; then
      base_branch=$(git symbolic-ref --short refs/remotes/origin/HEAD 2> /dev/null)
      base_branch="${base_branch:-origin/main}"
    fi
    if [ "$stat_only" -eq 1 ]; then
      git diff --stat "${base_branch}...HEAD"
    else
      git diff "${base_branch}...HEAD"
    fi
    return $?
  fi

  echo -e "${CB_BLUE}🔀 Open Pull Requests${C_RESET}"
  if [ "$is_bitbucket" -eq 1 ]; then
    bb-pr --list
  else
    gh pr list
  fi
}

#######################################
# Git: Show every uncommitted change (staged, unstaged and untracked files)
# as one diff against HEAD. Uses a scratch copy of the index, so the real
# index and working tree are never modified.
# Usage: git-diff-all [--stat] [-- <pathspec>...]
# Options:
#   --stat       Show a diffstat instead of the full diff
#   -h, --help   Show this help menu
# Arguments:
#   pathspec     Limit the diff to these paths
# Returns:
#   0 on success, 1 outside a git repository or on a git failure
# Outputs:
#   Unified diff (or diffstat) on STDOUT; untracked files honour .gitignore
#######################################
git-diff-all() {
  local diff_flag=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      --stat) diff_flag="--stat" ;;
      --)
        shift
        break
        ;;
      *) break ;;
    esac
    shift
  done

  if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 Not inside a git repository.${C_RESET}"
    return 1
  fi

  local scratch_index real_index base_ref rc=0
  scratch_index=$(mktemp -u)
  real_index=$(git rev-parse --git-path index)
  [ -f "$real_index" ] && cp "$real_index" "$scratch_index"
  base_ref=$(git rev-parse --verify --quiet HEAD || git hash-object -t tree /dev/null)

  GIT_INDEX_FILE="$scratch_index" git ls-files --others --exclude-standard -z -- "$@" |
    GIT_INDEX_FILE="$scratch_index" xargs -0 -r git add --intent-to-add --
  GIT_INDEX_FILE="$scratch_index" git diff ${diff_flag:+"$diff_flag"} "$base_ref" -- "$@" || rc=1

  rm -f "$scratch_index" "$scratch_index.lock"
  return "$rc"
}
