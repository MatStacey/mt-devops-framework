#!/usr/bin/env bats
# ------------------------------------------
# Bats: __mt_deprecated in .bash.d/02-utilities/99-utils.sh and every
# deprecated command and flag that uses it
# ------------------------------------------
# Each forwarding function is read out of its real source file and run
# against a stub of its replacement.

bats_require_minimum_version 1.5.0

# "old:new:source file under .bash.d"
DEPRECATED_COMMANDS=(
  "mt-hub:mt-radar:20-vcs/53-vcs-insight.sh"
  "mt-serve:mt-http-server:02-utilities/31-http-server.sh"
  "mt-setup-system:mt-wizard-system:00-system/00-config.sh"
  "mt-setup-ai:mt-wizard-ai:00-system/00-config.sh"
  "mt-setup-exports:mt-wizard-exports:00-system/00-config.sh"
  "mt-setup-paths:mt-wizard-paths:00-system/00-config.sh"
  "mt-setup-git:mt-wizard-git:00-system/00-config.sh"
  "mt-setup-cicd:mt-wizard-cicd:00-system/00-config.sh"
  "mt-setup-docker:mt-wizard-docker:00-system/00-config.sh"
  "shfmtlw:sh-fmt-all:02-utilities/20-aliases.sh"
  "tf-iam:tf-ai-iam:10-infra/47-terraform-ai.sh"
  "gcp-login:gcl-login:10-infra/30-gcp-config.sh"
  "gcp-login-adc:gcl-login-adc:10-infra/30-gcp-config.sh"
  "gcp-set-project:gcl-set-project:10-infra/30-gcp-config.sh"
  "gcp-crf-ls:gcl-crf-ls:10-infra/31-gcp-services.sh"
  "gcp-iam-show:gcl-iam-show:10-infra/31-gcp-services.sh"
  "gcp-get-secret:gcl-get-secret:10-infra/31-gcp-services.sh"
  "gcp-crf-logs:gcl-crf-logs:10-infra/31-gcp-services.sh"
  "gcp-gar-docker:gcl-gar-docker:10-infra/31-gcp-services.sh"
  "gcp-ps-pull:gcl-ps-pull:10-infra/31-gcp-services.sh"
)

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  CACHE_DIR="$BATS_TEST_TMPDIR/cache"
  mkdir -p "$HOME" "$CACHE_DIR"
  ln -s "$repo_root/.bash.d" "$HOME/.bash.d"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_CYAN="" CB_YELLOW="" C_WHITE="" C_RESET="" C_DIM=""
}

# Define the real forwarding function and a stub of its replacement that
# prints its arguments as JSON lines and returns 7
load_shim() {
  local old="$1" new="$2" file="$3" body
  body=$(sed -n "/^${old}() {\$/,/^}\$/p" "$repo_root/.bash.d/$file")
  [ -n "$body" ] || return 1
  eval "$body"
  eval "${new}() { printf '{\"arg\":\"%s\"}\n' \"\$@\"; return 7; }"
}

@test "every deprecated command forwards its arguments, exit code and stdout unchanged" {
  local entry old new file expected
  for entry in "${DEPRECATED_COMMANDS[@]}"; do
    IFS=: read -r old new file <<< "$entry"
    load_shim "$old" "$new" "$file"

    run --separate-stderr "$new" --json "two words" ""
    expected="$output"
    run --separate-stderr "$old" --json "two words" ""

    [ "$status" -eq 7 ]
    [ "$output" = "$expected" ]
    [ "$stderr" = "⚠️  '$old' is deprecated; use '$new'. It will be removed in the next major release." ]
  done
}

@test "the table lists every function documented as deprecated" {
  local documented listed
  documented=$(find "$repo_root/.bash.d" -name '*.sh' -not -path '*/40-private/*' -not -path '*/private/*' -exec \
    awk '/^# Deprecated: use / { pending = 1 } pending && /^[a-zA-Z0-9_-]+\(\)/ { sub(/\(.*/, ""); print; pending = 0 }' {} + | sort)
  listed=$(printf '%s\n' "${DEPRECATED_COMMANDS[@]%%:*}" | sort)

  [ "$documented" = "$listed" ]
}

@test "the warning prints once per shell for each name" {
  load_shim mt-hub mt-radar 20-vcs/53-vcs-insight.sh
  load_shim tf-iam tf-ai-iam 10-infra/47-terraform-ai.sh

  {
    mt-hub || true
    mt-hub || true
    tf-iam || true
  } > /dev/null 2> "$BATS_TEST_TMPDIR/err"

  [ "$(grep -c "'mt-hub' is deprecated" "$BATS_TEST_TMPDIR/err")" -eq 1 ]
  [ "$(grep -c "'tf-iam' is deprecated" "$BATS_TEST_TMPDIR/err")" -eq 1 ]
}

@test "__mt_deprecated writes nothing to stdout" {
  run --separate-stderr __mt_deprecated old-name new-name

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "mt-dump --private warns and still behaves as --internal" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/03-mytools/05-mytools.sh"
  # shellcheck disable=SC2317
  __open_path_gui() { :; }

  run --separate-stderr mt-dump -d "$BATS_TEST_TMPDIR/out" --private

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"'--private' is deprecated; use '--internal'"* ]]
  grep -q "Internal Framework Helpers" "$BATS_TEST_TMPDIR/out/TECHNICAL_REFERENCE.md"
}

@test "deprecated names are left out of mt-list and COMMANDS.md but replacements stay" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/03-mytools/05-mytools.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/20-vcs/51-git-ai.sh"
  __rebuild_mytools_cache

  run mt-list --func
  local listing="$output"
  __git_sync_generate_commands_md "$BATS_TEST_TMPDIR" > /dev/null

  local entry old new rest
  for entry in "${DEPRECATED_COMMANDS[@]}"; do
    IFS=: read -r old new rest <<< "$entry"
    run ! grep -qE "• ${old} " <<< "$listing"
    run ! grep -qF "| \`${old}\` |" "$BATS_TEST_TMPDIR/COMMANDS.md"
    grep -qF "| \`${new}\` |" "$BATS_TEST_TMPDIR/COMMANDS.md"
  done
}

@test "mt-help still renders a deprecated command" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/03-mytools/05-mytools.sh"

  run mt-help mt-hub

  [ "$status" -eq 0 ]
  [[ "$output" == *"Deprecated: use mt-radar"* ]]
}

@test "loading the aliases file replaces the old alias forms with functions" {
  run bash -c 'shopt -s expand_aliases
alias sh-fmt-all="shfmt -l -w ."
alias shfmtlw=sh-fmt-all
source "$1"
alias shfmtlw sh-fmt-all 2> /dev/null && exit 1
type -t shfmtlw sh-fmt-all' _ "$repo_root/.bash.d/02-utilities/20-aliases.sh"

  [ "$status" -eq 0 ]
  [ "$output" = $'function\nfunction' ]
}

@test "framework code names the old gcp commands only in their shims" {
  local names='gcp-(iam-show|get-secret|crf-logs|crf-ls|gar-docker|ps-pull|login-adc|login|set-project)'
  local shim="^[^:]+:(# Deprecated: use gcl-|# Usage: ${names}|${names}\\(\\) \\{|  __mt_deprecated ${names} |unalias gcp-crf-ls )"
  local leftovers
  leftovers=$(cd "$repo_root" && git ls-files -z .bash.d | xargs -0 grep -HE "(^|[^A-Za-z0-9_-])${names}([^A-Za-z0-9_-]|\$)" | grep -vE "$shim" || true)

  [ -z "$leftovers" ] || {
    echo "$leftovers"
    false
  }
}

@test "the renamed gcp commands keep their tab completion" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/30-gcp-config.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/31-gcp-services.sh"
  # shellcheck disable=SC2317
  gcloud() { printf 'alpha-one\nbeta-two\n'; }

  local entry cmd completer
  for entry in gcl-set-project:_gcp_set_project_completions gcpp:_gcp_set_project_completions \
    gcl-get-secret:_gcp_sec_read_completions gcl-crf-logs:_gcp_crf_logs_completions; do
    cmd="${entry%%:*}"
    completer="${entry#*:}"
    [[ "$(complete -p "$cmd")" == *"-F $completer"* ]]
    COMP_WORDS=("$cmd" al)
    COMP_CWORD=1
    "$completer"
    [ "${COMPREPLY[*]}" = "alpha-one" ]
  done
}
