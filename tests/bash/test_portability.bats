#!/usr/bin/env bats
# ------------------------------------------
# Bats: the portable stand-ins for numfmt, timeout, getent, head -n -1,
# mktemp --suffix and realpath -m
# ------------------------------------------

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
}

# A PATH holding only the named tools, so their GNU alternatives are missing
only_on_path() {
  local tool bin="$BATS_TEST_TMPDIR/only"
  mkdir -p "$bin"
  for tool in "$@"; do
    ln -sf "$(command -v "$tool")" "$bin/$tool"
  done
  echo "$bin"
}

@test "byte counts are formatted as numfmt --to=iec does" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  local case
  for case in 0:0 1000:1000 1023:1023 1024:1.0K 1025:1.1K 2048:2.0K 10137:9.9K 10138:10K \
    10240:10K 10241:11K 1047552:1023K 1047553:1.0M 1048576:1.0M 10737418240:10G 1099511627776:1.0T; do
    run __mt_gcl_format_bytes "${case%:*}"
    [ "$output" = "${case#*:}" ] || {
      echo "${case%:*} -> $output, expected ${case#*:}"
      return 1
    }
  done
  run __mt_gcl_format_bytes "n/a"
  [ "$output" = "n/a" ]
}

@test "byte sizes with IEC suffixes are parsed, anything else is refused" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  [ "$(__mt_gcl_parse_bytes 5000)" = "5000" ]
  [ "$(__mt_gcl_parse_bytes 2K)" = "2048" ]
  [ "$(__mt_gcl_parse_bytes 008M)" = "8388608" ]
  [ "$(__mt_gcl_parse_bytes 20G)" = "21474836480" ]
  [ "$(__mt_gcl_parse_bytes 3T)" = "3298534883328" ]
  local bad
  for bad in "" K 1.5G 10k 10KB -1 lots; do
    run __mt_gcl_parse_bytes "$bad"
    [ "$status" -eq 1 ]
  done
}

@test "without GNU timeout a command still returns its own code" {
  PATH=$(only_on_path python3 sh) run __mt_run_with_timeout 5 sh -c 'echo ran; exit 3'
  [ "$status" -eq 3 ]
  [ "$output" = "ran" ]
}

@test "without GNU timeout a slow command is stopped with 124" {
  PATH=$(only_on_path python3 sleep) run __mt_run_with_timeout 1 sleep 30
  [ "$status" -eq 124 ]
}

@test "without GNU timeout a command that cannot start returns 127" {
  PATH=$(only_on_path python3) run -127 __mt_run_with_timeout 5 no-such-command
}

@test "without getent a host is resolved with python" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/36-gcp-network.sh"
  PATH=$(only_on_path python3 sort) run __mt_gcl_resolve_host 127.0.0.1
  [ "$status" -eq 0 ]
  [ "$output" = "127.0.0.1" ]

  PATH=$(only_on_path python3 sort) run __mt_gcl_resolve_host no-such-host.invalid
  [ -z "$output" ]
}

@test "the model list keeps the whole response body above the status line" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/30-ai/60-ai.sh"
  CLAUDE_API_KEY="test-key"
  curl() { printf '{"data":[\n{"id":"m1","display_name":"One"}\n]}\n200'; }

  run __ai_fetch_models_claude "$BATS_TEST_TMPDIR/models.json" "$BATS_TEST_TMPDIR/ts"

  [ "$status" -eq 0 ]
  [ "$(jq -r '.[0].id' "$BATS_TEST_TMPDIR/models.json")" = "m1" ]
}

@test "tf-yaml passes terraform a .json var file and removes it afterwards" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/41-terraform-aliases.sh"
  yq() { echo '{"region":"r1"}'; }
  terraform() {
    local file="${*: -1}"
    file="${file#-var-file=}"
    echo "$file" > "$BATS_TEST_TMPDIR/var_file"
    [[ "$file" == *.json ]] && grep -q r1 "$file"
  }
  : > "$BATS_TEST_TMPDIR/config.yaml"

  run tf-yaml "$BATS_TEST_TMPDIR/config.yaml" plan

  [ "$status" -eq 0 ]
  [ ! -e "$(cat "$BATS_TEST_TMPDIR/var_file")" ]
}

@test "export cleanup only resolves directories inside the export directory" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/03-mytools/06-llm-exports.sh"
  local root="$BATS_TEST_TMPDIR/exports"
  mkdir -p "$root/one" "$BATS_TEST_TMPDIR/outside"
  ln -s "$BATS_TEST_TMPDIR/outside" "$root/link"

  run __mt_export_cleanup_resolve_targets "$root" one
  [ "$status" -eq 0 ]
  [ "$output" = "$(cd "$root/one" && pwd -P)" ]

  local bad
  for bad in ../outside link missing . "$BATS_TEST_TMPDIR/outside"; do
    run __mt_export_cleanup_resolve_targets "$root" "$bad"
    [ "$status" -eq 1 ]
  done

  run __mt_export_cleanup_resolve_targets "$BATS_TEST_TMPDIR/no-exports" "$BATS_TEST_TMPDIR/outside"
  [ "$status" -eq 1 ]
}
