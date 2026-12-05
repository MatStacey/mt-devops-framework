#!/usr/bin/env bash
# Print every public command of the framework installed in $HOME: functions
# defined in a file under ~/.bash.d, and aliases added by loading ~/.bashrc,
# whose names don't start with "_". Run it in a clean non-interactive bash.
aliases_before=$(compgen -a | LC_ALL=C sort)
# shellcheck disable=SC1091
source "$HOME/.bashrc" > /dev/null
shopt -s extdebug
{
  while IFS= read -r name; do
    read -r _ _ source_file < <(declare -F "$name")
    [[ "$source_file" == "$HOME/.bash.d/"* ]] && printf '%s\n' "$name"
  done < <(compgen -A function)
  LC_ALL=C comm -13 <(printf '%s\n' "$aliases_before") <(compgen -a | LC_ALL=C sort)
} | grep -v '^_' | LC_ALL=C sort -u
