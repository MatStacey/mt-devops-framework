# shellcheck shell=bash
# ~/.bashrc: executed by bash(1) for non-login shells.
# see /usr/share/doc/bash/examples/startup-files (in the package bash-doc)
# for examples

###=============================================================================
### LOAD CUSTOM MODULES (interactive AND non-interactive shells)
###=============================================================================
# Runs before the "not interactive, don't do anything" guard below, on
# purpose: .bash.d holds real command definitions (mt-*), not just
# interactive-shell cosmetics, and a non-interactive shell (a `bash -c`
# tool call, an `ssh host command` invocation, anything sourcing this
# file via BASH_ENV) is exactly where those commands are most useful to
# have available without a manual `bash -ic` wrapper. Recursively
# sources all script files, enforcing sorted execution order.
#
# Numbering scheme: `find | sort` sorts by full path, so the DIRECTORY
# prefix (00-system, 01-ui, 02-utilities, 03-mytools, 10-infra, 20-vcs,
# 25-atlassian, 30-ai, ...) is what determines load order across the framework — gaps
# between e.g. 03 and 10 are deliberate, reserved for future categories.
# A file's own leading number only breaks ties *within* its directory and
# has no effect on cross-directory order, so it does not need to relate
# to its directory's number (e.g. 10-infra/30-gcp-config.sh is correct —
# it just means "loads before 10-infra/40-terraform-k8s.sh").

# The framework needs this Bash major version or later (macOS /bin/bash is 3.2)
MT_MIN_BASH_MAJOR=4
if [ "${BASH_VERSINFO[0]}" -lt "$MT_MIN_BASH_MAJOR" ]; then
    echo "MT DevOps Framework needs Bash ${MT_MIN_BASH_MAJOR}+ (this is ${BASH_VERSION}); nothing was loaded. Install it, e.g. 'brew install bash' on macOS." >&2
    return
fi

if [ -d "$HOME/.bash.d" ]; then
    # Hidden folders belong to other tools. The list is read in full first and
    # modules get no stdin, so a module cannot change which modules load.
    mt_modules=()
    while IFS= read -r -d '' f; do
        mt_modules+=("$f")
    done < <(find -L "$HOME/.bash.d" -mindepth 1 -type d -name ".*" -prune -o -type f -name "*.sh" -not -path "*/config/themes/*" -not -name "install.sh" -print0 | LC_ALL=C sort -z)
    for f in "${mt_modules[@]}"; do
        [ -r "$f" ] && source "$f" < /dev/null
    done
    unset mt_modules f
fi

# If not running interactively, stop here -- skip the prompt/history/
# completion setup and the banner/uv-completion calls below, none of
# which matter (or should print/execute) for a non-interactive shell.
# mt-* commands are already loaded above regardless.
case $- in
    *i*) ;;
      *) return;;
esac

# don't put duplicate lines or lines starting with space in the history.
# See bash(1) for more options

# Append to the history file, don't overwrite it
shopt -s histappend

# Massive history size
HISTSIZE=100000
HISTFILESIZE=200000

# Ignore duplicates and spaces
HISTCONTROL=ignoreboth:erasedups

# Add timestamps to history (e.g., "2023-10-27 14:32:10 tf apply")
HISTTIMEFORMAT="%F %T "

# check the window size after each command and, if necessary,
# update the values of LINES and COLUMNS.
shopt -s checkwinsize

# If set, the pattern "**" used in a pathname expansion context will
# match all files and zero or more directories and subdirectories.
#shopt -s globstar

# make less more friendly for non-text input files, see lesspipe(1)
#[ -x /usr/bin/lesspipe ] && eval "$(SHELL=/bin/sh lesspipe)"

# set variable identifying the chroot you work in (used in the prompt below)
if [ -z "${debian_chroot:-}" ] && [ -r /etc/debian_chroot ]; then
    debian_chroot=$(cat /etc/debian_chroot)
fi

# set a fancy prompt (non-color, unless we know we "want" color)
case "$TERM" in
    xterm-color|*-256color) color_prompt=yes;;
esac

# uncomment for a colored prompt, if the terminal has the capability; turned
# off by default to not distract the user: the focus in a terminal window
# should be on the output of commands, not on the prompt
# force_color_prompt=yes

if [ -n "$force_color_prompt" ]; then
    if [ -x /usr/bin/tput ] && tput setaf 1 >&/dev/null; then
    color_prompt=yes
    else
    color_prompt=
    fi
fi

if [ "$color_prompt" = yes ]; then
    # Injects the dynamic prompt right before the $ symbol without outer wrapper escapes
    PS1='${debian_chroot:+($debian_chroot)}\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\] $(__cloud_ps1)\$ '
else
    PS1='${debian_chroot:+($debian_chroot)}\u@\h:\w $(__cloud_ps1)\$ '
fi
unset color_prompt force_color_prompt

# If this is an xterm set the title to user@host:dir
case "$TERM" in
xterm*|rxvt*)
    PS1="\[\e]0;${debian_chroot:+($debian_chroot)}\u@\h: \w\a\]$PS1"
    ;;
*)
    ;;
esac

# enable color support of ls and also add handy aliases
if [ -x /usr/bin/dircolors ]; then
    test -r ~/.dircolors && eval "$(dircolors -b ~/.dircolors)" || eval "$(dircolors -b)"
    alias ls='ls --color=auto'
fi

if [ -f ~/.bash_aliases ]; then
    . ~/.bash_aliases
fi

# enable programmable completion features
if ! shopt -oq posix; then
  if [ -f /usr/share/bash-completion/bash_completion ]; then
    . /usr/share/bash-completion/bash_completion
  elif [ -f /etc/bash_completion ]; then
    . /etc/bash_completion
  elif [ -f /opt/homebrew/etc/profile.d/bash_completion.sh ]; then
    # macOS (Apple Silicon) Homebrew bash-completion
    . /opt/homebrew/etc/profile.d/bash_completion.sh
  elif [ -f /usr/local/etc/profile.d/bash_completion.sh ]; then
    # macOS (Intel) Homebrew bash-completion
    . /usr/local/etc/profile.d/bash_completion.sh
  fi
fi

# Notify successful load (Green text, resets color afterwards)
echo -e "\033[0;32m✅ Custom Bash Environment Loaded\033[0m"
eval "$(uv generate-shell-completion bash)"
eval "$(uvx --generate-shell-completion bash)"

# Personal additions go in ~/.bashrc.local (or modules in ~/.bash.d/40-private):
# updates replace this file only while it is unmodified
if [ -f ~/.bashrc.local ]; then
    . ~/.bashrc.local
fi
