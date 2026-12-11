#!/usr/bin/env bash
set -e

# The framework needs this Bash major version or later (macOS /bin/bash is 3.2)
MT_MIN_BASH_MAJOR=4
if [ "${BASH_VERSINFO[0]}" -lt "$MT_MIN_BASH_MAJOR" ]; then
  echo "MT DevOps Framework needs Bash ${MT_MIN_BASH_MAJOR}+ (this is ${BASH_VERSION}); nothing was installed. Install it, e.g. 'brew install bash' on macOS." >&2
  exit 1
fi

HOME_DIR="$HOME"
TARGET_BASHD="$HOME_DIR/.bash.d"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "🚀 Starting installation of MT DevOps Framework..."

# shellcheck source=.bash.d/00-system/06-bashrc.sh
source "$REPO_DIR/.bash.d/00-system/06-bashrc.sh"

# 1. Backup existing .bashrc if it exists, isn't a symlink/our file, and
# hasn't already been backed up. The "already backed up" guard matters:
# this script also runs on every mt-get-update, and without it each
# later run would overwrite the one true pre-framework backup with a
# copy of the framework's own previous .bashrc, silently destroying the
# user's real original after their very first update. A .bashrc that is
# already the framework's is refreshed only if it has no local changes.
echo "📂 Copying .bashrc and .bash.d/ structure..."
if grep -qs "$MT_BASHRC_MARKER" "$HOME_DIR/.bashrc"; then
  __mt_bashrc_refresh "$REPO_DIR/.bashrc"
else
  if [ -f "$HOME_DIR/.bashrc" ] && [ ! -L "$HOME_DIR/.bashrc" ] && [ ! -f "$HOME_DIR/.bashrc.bak" ]; then
    echo "📦 Backing up existing .bashrc to ~/.bashrc.bak..."
    cp "$HOME_DIR/.bashrc" "$HOME_DIR/.bashrc.bak"
  fi
  rsync -a "$REPO_DIR/.bashrc" "$HOME_DIR/"
fi

# 2. Sync the modular directory
mkdir -p "$TARGET_BASHD"
# --delete would otherwise wipe any local-only files matching these
# patterns (*private*.sh, *.local.sh, *.local) plus the generated env
# cache — exclude all of them alongside config.yaml. Note: API keys and
# other real secrets live entirely outside .bash.d, in
# ~/vcs/secrets/secrets.sh, so they are never touched by this sync at all.
#
# data/cache/.vcs_radar.json is also excluded: it's the accumulated result
# of `mt-radar --index` scanning the user's repos (including AI-generated
# summaries), not framework state -- unlike the other caches under
# data/cache/, it isn't cheaply auto-regenerated, so an update should
# never silently discard it.
#
# config/secrets_metadata.yaml is excluded for the same reason: it's
# mt-secrets' tracked created/expiry/last-used dates for each secret,
# genuine user state with no source to regenerate from (unlike
# config.yaml, it has no .tpl to reseed from either) -- discarding it
# silently on every update would erase a user's expiry-tracking history.
#
# 40-private/ and lib/private/ are excluded for the same reason: they're
# user-added, local-only script directories (kept out of the repo by
# .syncignore -- see syncignore.tpl) that never exist in the repo source
# by design, so --delete would otherwise erase them from the deployed
# tree on every single update. config/.syncignore itself is excluded
# too, for the same reason as config.yaml: it's gitignored user state
# this rsync runs against before the config-file migration below has
# a chance to move it out of .bash.d/config entirely.
rsync -a --delete \
  --exclude 'config/.syncignore' \
  --exclude 'config/config.yaml' \
  --exclude 'config/.env.cache' \
  --exclude 'config/*_token.sh' \
  --exclude 'config/secrets_metadata.yaml' \
  --exclude 'data/cache/.vcs_radar.json' \
  --exclude '*private*.sh' \
  --exclude '*.local.sh' \
  --exclude '*.local' \
  --exclude '40-private/' \
  --exclude 'lib/private/' \
  "$REPO_DIR/.bash.d/" "$TARGET_BASHD/"

# 3. Move config.yaml/.syncignore/secrets_metadata.yaml from the
# pre-XDG ~/.bash.d/config/ location if this install predates that
# move, then scaffold config.yaml from the template if still missing
# (a genuinely fresh install). The migration must run first: without
# it, a not-yet-migrated install would find nothing at the new
# CONFIG_FILE path and create a fresh default there, stranding the
# user's real settings unread at the old path.
python3 "$TARGET_BASHD/lib/python/config_manager.py" migrate-config-files > /dev/null
CONFIG_FILE="$(python3 "$TARGET_BASHD/lib/python/config_manager.py" get-config-path)"
TEMPLATE_FILE="$TARGET_BASHD/lib/templates/config.yaml.tpl"
if [ ! -s "$CONFIG_FILE" ] && [ -f "$TEMPLATE_FILE" ]; then
  echo "⚙️ Scaffolding initial config.yaml from template..."
  mkdir -p "$(dirname "$CONFIG_FILE")"
  cp "$TEMPLATE_FILE" "$CONFIG_FILE"

  # Automatically bind dotfiles_dir/sync_repo_dir to the directory where
  # install.sh was executed. Matches on the value itself (not a specific
  # key) so it rebinds both paths.* keys that default to this same path.
  echo "🔗 Binding sync repository path to extraction directory..."
  sed -i.bak "s|~/vcs/personal/mt-devops-framework|$REPO_DIR|g" "$CONFIG_FILE"
  rm -f "$CONFIG_FILE.bak"
fi

echo "✅ Files successfully synced to home directory."

# 4. Source OS detection + bootstrap helpers. Always runs -- both this
# script's own dependency check below and install-wizard.sh (which
# sources this file with MT_INSTALL_WIZARD=1 to reuse the sync above
# while driving its own interactive dependency selection instead) need
# OS_FAMILY/the dependency arrays/the installer functions available.
source "$TARGET_BASHD/00-system/00-os.sh"
source "$TARGET_BASHD/00-system/04-bootstrap.sh"

mkdir -p "$HOME/.bash.d/config"

if [ -z "${MT_INSTALL_WIZARD:-}" ]; then
  echo "🔍 Checking for missing system dependencies..."
  MISSING_DEPS_CHECK=()
  if [ "$OS_FAMILY" = "macos" ]; then
    MISSING_DEPS_CHECK=("${BREW_DEPENDENCIES[@]}")
  else
    MISSING_DEPS_CHECK=("${APT_DEPENDENCIES[@]}")
    MISSING_DEPS_CHECK+=("yq:yq") # Linux manually checks yq since it bypasses APT
  fi
  MISSING_DEPS_CHECK+=("${PYTHON_DEPENDENCIES[@]}" "${COMPLEX_DEPENDENCIES[@]}")

  # Utilize the framework's native checker
  MISSING_LIST=($(__get_missing_deps "${MISSING_DEPS_CHECK[@]}"))

  if [ ${#MISSING_LIST[@]} -gt 0 ]; then
    echo -e "\n\033[1;33m⚠️ Missing required dependencies detected: ${MISSING_LIST[*]}\033[0m"
    read -p "🔍 Would you like to run 'bootstrap' to install them now? [Y/n] " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]] || [[ -z $REPLY ]]; then
      bootstrap
    else
      echo "💡 You can run 'bootstrap' anytime later from your terminal."
    fi
  else
    echo "✅ All system dependencies are already satisfied."
  fi

  echo -e "\n🎉 Installation complete! Run 'source ~/.bashrc' or open a new terminal session to activate your environment."
fi
