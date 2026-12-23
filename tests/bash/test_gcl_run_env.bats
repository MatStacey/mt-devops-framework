#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-run-env in .bash.d/10-infra/39-gcp-run-env.sh
# ------------------------------------------
# gcloud is a stub that logs its argv. $PLAIN is the value that must never
# reach the output or an argument, and neither must its hash.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  export PLAIN="fixture-plain-value"
  : > "$CALLS"

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
denied() {
  echo "ERROR: PERMISSION_DENIED: Permission 'secretmanager.versions.access' denied" >&2
  exit 1
}
revision() { # name, created, env entry
  printf '{"metadata":{"name":"%s","creationTimestamp":"%s"},"spec":{"containers":[{"env":[%s]}]}}' "$1" "$2" "$3"
}
plain="{\"name\":\"API_KEY\",\"value\":\"$PLAIN\"}"
ref='{"name":"API_KEY","valueFrom":{"secretKeyRef":{"name":"s9","key":"latest"}}}'
case "$1 $2 $3" in
  "run services describe")
    env="${STUB_LIVE_ENV:-$plain}"
    moved=""
    [ -n "${STUB_MOVES:-}" ] && [ "$(grep -c 'services describe' "$CALLS")" -gt 1 ] &&
      moved=',{"revisionName":"svc-00002","percent":10}'
    printf '{"spec":{"template":{"spec":{"containers":[{"env":[%s]}]}},"traffic":[%s]},"status":{"latestCreatedRevisionName":"%s","traffic":[{"revisionName":"%s","percent":100},{"revisionName":"svc-00001","tag":"old"}%s]}}' \
      "$env" "${STUB_SPEC_TRAFFIC:-}" "${STUB_LATEST_CREATED:-svc-00004}" "${STUB_TRAFFIC_TO:-svc-00004}" "$moved"
    ;;
  "run revisions list")
    printf '[%s,%s,%s,%s]' \
      "$(revision svc-00004 2026-04-01T00:00:00Z "$ref")" \
      "$(revision svc-00001 2026-01-01T00:00:00Z "$plain")" \
      "$(revision svc-00002 2026-02-01T00:00:00Z "$plain")" \
      "$(revision svc-00003 2026-03-01T00:00:00Z "$ref")"
    ;;
  "run revisions delete")
    [ "$4" != "${STUB_DELETE_FAILS:-}" ] || { echo "ERROR: boom" >&2; exit 1; }
    ;;
  "secrets list "*) for name in ${STUB_SECRETS:-s1 s2 other}; do echo "projects/1/secrets/$name"; done ;;
  "secrets versions describe") echo "projects/1/secrets/x/versions/7" ;;
  "secrets versions access")
    case "$*" in
      *--secret=s1*) printf '%s' "$PLAIN" ;;
      *--secret=locked*) denied ;;
      *--secret=missing*) echo "ERROR: NOT_FOUND" >&2; exit 1 ;;
      *) printf 'something-else' ;;
    esac
    ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/39-gcp-run-env.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
  SERVICE=(svc -r europe-west1 --env API_KEY)
}

# Neither the value nor its hash in the output or in any logged argument
assert_nothing_leaked() {
  local hash
  hash=$(printf '%s' "$PLAIN" | __mt_gcl_run_env_sha256)
  hash="${hash%% *}"
  [[ "$output${stderr:-}" != *"$PLAIN"* && "$output${stderr:-}" != *"$hash"* ]] || return 1
  run -1 grep -qe "$PLAIN" -e "$hash" "$CALLS"
}

deletes() { grep -o 'revisions delete [^ ]*' "$CALLS" | awk '{print $3}' | tr '\n' ' '; }
accesses() { grep -c 'versions access' "$CALLS"; }

@test "match names the secret holding the live value, without showing it" {
  run --separate-stderr gcl-run-env match "${SERVICE[@]}" --secret s1 --secret s2

  [ "$status" -eq 0 ]
  [ "$output" = $'s1\t7\tMATCH\ns2\t7\tdiffers' ]
  assert_nothing_leaked
}

@test "match takes secrets from a name pattern" {
  run --separate-stderr gcl-run-env match "${SERVICE[@]}" --secret-filter '^s[0-9]$'

  [ "$output" = $'s1\t7\tMATCH\ns2\t7\tdiffers' ]
  assert_nothing_leaked
}

@test "a pattern matching too many secrets reads none of them" {
  STUB_SECRETS="$(printf 's%s ' $(seq 1 21))" run gcl-run-env match "${SERVICE[@]}" --secret-filter '^s'

  [ "$status" -eq 1 ]
  [[ "$output" == *"Narrow the pattern"* ]]
  [ "$(accesses)" -eq 0 ]
}

@test "a variable that is already a reference, or missing, reads no secret" {
  STUB_LIVE_ENV='{"name":"API_KEY","valueFrom":{"secretKeyRef":{"name":"s9","key":"latest"}}}' \
    run gcl-run-env match "${SERVICE[@]}" --secret s1
  [ "$status" -eq 1 ]
  [[ "$output" == *"already a secret reference to s9"* ]]

  run gcl-run-env match svc -r europe-west1 --env NOPE --secret s1
  [ "$status" -eq 1 ]
  [[ "$output" == *"(missing)"* ]]

  [ "$(accesses)" -eq 0 ]
}

@test "a denied secret is marked and returns 5, a missing one returns 1" {
  run --separate-stderr gcl-run-env match "${SERVICE[@]}" --secret locked --secret s1
  [ "$status" -eq 5 ]
  [ "$output" = $'locked\t7\tdenied\ns1\t7\tMATCH' ]
  [[ "$stderr" == *"Permission denied for reading secret locked"* ]]
  assert_nothing_leaked

  run gcl-run-env match "${SERVICE[@]}" --secret missing
  [ "$status" -eq 1 ]
  [[ "$output" != *differs* && "$output" != *MATCH* ]]
}

@test "revisions shows which hold the value and which serve" {
  run --separate-stderr gcl-run-env revisions "${SERVICE[@]}"

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'svc-00001\t2026-01-01T00:00:00Z\tyes\tyes' ]
  [ "${lines[1]}" = $'svc-00002\t2026-02-01T00:00:00Z\tno\tyes' ]
  [ "${lines[2]}" = $'svc-00003\t2026-03-01T00:00:00Z\tno\tno' ]
  [ "${lines[3]}" = $'svc-00004\t2026-04-01T00:00:00Z\tyes\tno' ]
  [ -z "$(deletes)" ]
  assert_nothing_leaked
}

@test "--delete --yes deletes only the unused revision that holds the value" {
  run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --yes

  [ "$status" -eq 0 ]
  [ "$(deletes)" = "svc-00002 " ]
  [[ "$output" == *"Deleted 1 of 1: svc-00002"* ]]
  assert_nothing_leaked
}

# Writes a script that loads the modules and runs
# `gcl-run-env revisions --delete`, for the cases that need their own terminal
write_delete_driver() {
  printf '%s\n' \
    "source '$repo_root/.bash.d/02-utilities/39-http-client.sh'" \
    "source '$repo_root/.bash.d/02-utilities/99-utils.sh'" \
    "source '$repo_root/.bash.d/10-infra/33-gcp-read-only.sh'" \
    "source '$repo_root/.bash.d/10-infra/39-gcp-run-env.sh'" \
    'gcl-auth-check() { return 0; }' \
    'gcl-get-project() { echo proj-a; }' \
    'gcl-run-env revisions svc -r europe-west1 --env API_KEY --delete' > "$BATS_TEST_TMPDIR/driver.sh"
}

@test "--delete warns when a serving revision still holds the value, and changes nothing else" {
  STUB_TRAFFIC_TO=svc-00003 run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"to delete"*"svc-00002"* ]]
  [ -z "$(deletes)" ]

  STUB_TRAFFIC_TO=svc-00001 run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --dry-run
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"API_KEY is still a plain value in serving revision(s) svc-00001"* ]]
  [[ "$stderr" == *"Move it to a secret reference first"* ]]
  [ -z "$(deletes)" ]
}

@test "--delete --yes prints the live-value warning too, and no warning without --delete or when only a tag holds it" {
  STUB_TRAFFIC_TO=svc-00001 run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --yes
  [[ "$stderr" == *"still a plain value"* ]]

  STUB_TRAFFIC_TO=svc-00001 run --separate-stderr gcl-run-env revisions "${SERVICE[@]}"
  [[ "$stderr" != *"still a plain value"* ]]

  run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --dry-run
  [[ "$stderr" != *"still a plain value"* ]]
}

# Runs the driver on a terminal, typing $1 at the prompt
delete_typing() {
  write_delete_driver
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" type "$1" bash "$BATS_TEST_TMPDIR/driver.sh"
}

@test "a revision a rollout is moving traffic to counts as serving" {
  STUB_SPEC_TRAFFIC='{"revisionName":"svc-00002","percent":5}' \
    run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --yes
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = $'svc-00002\t2026-02-01T00:00:00Z\tyes\tyes' ]

  STUB_SPEC_TRAFFIC='{"latestRevision":true,"percent":100}' STUB_LATEST_CREATED=svc-00002 \
    run --separate-stderr gcl-run-env revisions "${SERVICE[@]}" --delete --yes
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = $'svc-00002\t2026-02-01T00:00:00Z\tyes\tyes' ]

  [ -z "$(deletes)" ]
}

@test "--dry-run, and no terminal without --yes, delete nothing" {
  run gcl-run-env revisions "${SERVICE[@]}" --delete --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"to delete"*"svc-00002"* ]]

  write_delete_driver
  run python3 "$repo_root/tests/bash/helpers/run_with_tty.py" none bash "$BATS_TEST_TMPDIR/driver.sh" < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"pass --yes"* ]]

  [ -z "$(deletes)" ]
}

@test "on a terminal, only typing the service name deletes" {
  delete_typing yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cancelled"* ]]
  [ -z "$(deletes)" ]

  delete_typing svc
  [ "$status" -eq 0 ]
  [ "$(deletes)" = "svc-00002 " ]
}

@test "a revision that starts serving after the list is skipped" {
  STUB_MOVES=1 run gcl-run-env revisions "${SERVICE[@]}" --delete --yes

  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipped svc-00002"* ]]
  [ -z "$(deletes)" ]
}

@test "a failed delete stops and says what is left" {
  STUB_DELETE_FAILS=svc-00002 run gcl-run-env revisions "${SERVICE[@]}" --delete --yes

  [ "$status" -eq 1 ]
  [[ "$output" == *"Deleted 0 of 1"*"Not deleted: svc-00002"* ]]
}

@test "bad usage makes no call" {
  local args
  for args in "" "match" "nope svc -r r --env A" "match svc -r r --env A" "match svc -r r --secret s1" \
    "match svc -r r --env A --secret s1 --secret-filter x" "match svc -r r --env A --secret s1 --delete" \
    "revisions svc -r r --env A --secret s1" "revisions svc -r r --env A --dry-run" \
    "revisions svc -r r --env A --yes" "revisions svc --env A"; do
    # shellcheck disable=SC2086
    run gcl-run-env $args
    [ "$status" -eq 1 ]
  done
  [ ! -s "$CALLS" ]
}
