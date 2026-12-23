#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-secret-consumers in .bash.d/10-infra/38-gcp-secret-consumers.sh
# ------------------------------------------
# gcloud is a stub with one fixture per workload shape. $PLAIN is a variable
# value that must never reach the output or an argument.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  export PLAIN="sekrit-value"
  : > "$CALLS"

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
project=""
for arg in "$@"; do
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
if [ -n "${STUB_DENY:-}" ] && [[ "$*" == *$STUB_DENY* ]]; then
  echo "ERROR: PERMISSION_DENIED: Permission denied" >&2
  exit 1
fi
if [ -n "${STUB_DISABLED:-}" ] && [[ "$*" == *$STUB_DISABLED* ]]; then
  echo "ERROR: (gcloud.functions.list) PERMISSION_DENIED: Cloud Functions API has not been used in project 111 before or it is disabled. Enable it by visiting https://console.developers.google.com/apis/api/cloudfunctions.googleapis.com/overview?project=111 then retry." >&2
  exit 1
fi
[ "$1 $2" = "projects describe" ] && { echo 111; exit 0; }
[ "$project" = "proj-b" ] && case "$1 $2" in
  "functions list") echo '[]'; exit 0 ;;
  "run jobs") echo '[]'; exit 0 ;;
  "run services")
    echo '[{"metadata":{"name":"other","labels":{"cloud.googleapis.com/location":"us-central1"}},
      "spec":{"template":{"spec":{"containers":[{"env":[{"name":"API_KEY","value":"x"}]}]}}}}]'
    exit 0
    ;;
esac
case "$1 $2 $3" in
  "functions list "*)
    cat << JSON
[{"name":"projects/proj-a/locations/europe-west1/functions/gen1fn",
  "environmentVariables":{"API_KEY_NAME":"$PLAIN","OTHER":"y"},
  "secretEnvironmentVariables":[{"key":"TOKEN","projectId":"111","secret":"api-key","version":"3"}]},
 {"name":"projects/proj-a/locations/europe-west1/functions/gen2fn","environment":"GEN_2",
  "serviceConfig":{"service":"projects/proj-a/locations/europe-west1/services/gen2fn",
   "secretVolumes":[{"mountPath":"/etc/keys","projectId":"999","secret":"Api-Key","versions":[]}]}}]
JSON
    ;;
  "run services list")
    cat << JSON
[{"metadata":{"name":"web","labels":{"cloud.googleapis.com/location":"europe-west1"}},
  "spec":{"template":{"metadata":{"annotations":{"run.googleapis.com/secrets":"shared:projects/222/secrets/shared-api-key"}},
   "spec":{"containers":[{"env":[{"name":"API_KEY","value":"$PLAIN"},
     {"name":"DB","valueFrom":{"secretKeyRef":{"name":"api-key","key":"latest"}}},
     {"name":"FAR","valueFrom":{"secretKeyRef":{"name":"shared","key":"2"}}},
     {"name":"UNRELATED","value":"z"}]}]}}}},
 {"metadata":{"name":"gen2fn","labels":{"cloud.googleapis.com/location":"europe-west1"}},
  "spec":{"template":{"spec":{"containers":[{"env":[{"name":"API_KEY_MIRROR","value":"$PLAIN"}]}]}}}}]
JSON
    ;;
  "run jobs list")
    echo '[{"metadata":{"name":"nightly","labels":{"cloud.googleapis.com/location":"europe-west1"}},
      "spec":{"template":{"spec":{"template":{"spec":{
        "containers":[{"volumeMounts":[{"name":"v","mountPath":"/secrets/key"}]}],
        "volumes":[{"name":"v","secret":{"secretName":"api-key"}}]}}}}}}]'
    ;;
  "secrets get-iam-policy "*)
    echo '{"bindings":[{"role":"roles/secretmanager.secretAccessor","members":["serviceAccount:sa@proj-a.test"]}]}'
    ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/38-gcp-secret-consumers.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
}

assert_no_value() {
  [[ "$output${stderr:-}" != *"$PLAIN"* ]] || return 1
  run -1 grep -q "$PLAIN" "$CALLS"
}

row() {
  local IFS=$'\t'
  echo "$*"
}

@test "each workload shape is listed once with its kind and source" {
  run --separate-stderr gcl-secret-consumers api

  [ "$status" -eq 0 ]
  [ "$output" = "$(
    row proj-a function europe-west1 gen1fn API_KEY_NAME PLAIN
    row proj-a function europe-west1 gen1fn TOKEN secret:api-key:3
    row proj-a function europe-west1 gen2fn /etc/keys secret-volume:projects/999/secrets/Api-Key
    row proj-a run-job europe-west1 nightly /secrets/key secret-volume:api-key
    row proj-a run-service europe-west1 web API_KEY PLAIN
    row proj-a run-service europe-west1 web DB secret:api-key:latest
    row proj-a run-service europe-west1 web FAR secret:projects/222/secrets/shared-api-key:2
  )" ]
  [[ "$stderr" == *"7 match(es) in 1 project(s)"* ]]
  assert_no_value
}

@test "matching ignores case and reaches mount paths" {
  run --separate-stderr gcl-secret-consumers /ETC/

  [ "$output" = "$(row proj-a function europe-west1 gen2fn /etc/keys secret-volume:projects/999/secrets/Api-Key)" ]
}

@test "--json never carries a value" {
  run --separate-stderr gcl-secret-consumers API --json

  [ "$status" -eq 0 ]
  [ "$(jq '.consumers | length' <<< "$output")" -eq 7 ]
  [ "$(jq -c '.consumers[0] | keys' <<< "$output")" = '["env_or_mount","kind","name","project","region","source"]' ]
  [ "$(jq -c '.accessors' <<< "$output")" = "[]" ]
  assert_no_value
}

@test "--accessors reads each listed project's secrets and marks the others" {
  run --separate-stderr gcl-secret-consumers api-key --accessors

  [ "$status" -eq 0 ]
  [[ "$output" == *"$(row projects/proj-a/secrets/api-key roles/secretmanager.secretAccessor serviceAccount:sa@proj-a.test)"* ]]
  [[ "$output" == *"$(row projects/222/secrets/shared-api-key - -)"* ]]
  [ "$(grep -c 'get-iam-policy' "$CALLS")" -eq 1 ]
  assert_no_value
}

@test "a denied project exits 5 and still prints the others" {
  STUB_DENY="--project=proj-a" run --separate-stderr gcl-secret-consumers api -p proj-a -p proj-b

  [ "$status" -eq 5 ]
  [ "$output" = "$(row proj-b run-service us-central1 other API_KEY PLAIN)" ]
  [[ "$stderr" == *INCOMPLETE* ]]
}

@test "when functions cannot be listed, their services are still shown" {
  STUB_DENY="functions list" run --separate-stderr gcl-secret-consumers mirror

  [ "$status" -eq 5 ]
  [ "$output" = "$(row proj-a run-service europe-west1 gen2fn API_KEY_MIRROR PLAIN)" ]
}

@test "a project without the Cloud Functions API is complete, not denied" {
  STUB_DISABLED="functions list" run --separate-stderr gcl-secret-consumers api_key -p proj-b

  [ "$status" -eq 0 ]
  [ "$output" = "$(row proj-b run-service us-central1 other API_KEY PLAIN)" ]
  [[ "$stderr" == *"Skipped listing functions in proj-b: its API is not enabled"* ]]
  [[ "$stderr" != *INCOMPLETE* && "$stderr" != *"Permission denied"* ]]
}

@test "regions that did not answer make the result incomplete" {
  # shellcheck disable=SC2317
  gcloud() {
    command gcloud "$@"
    local rc=$?
    [ "$1 $2" = "run services" ] && echo "WARNING: The following Cloud Run regions did not respond: x." >&2
    return "$rc"
  }
  export -f gcloud

  run --separate-stderr gcl-secret-consumers api

  [ "$status" -eq 1 ]
  [[ "$output" == *"run-service"* ]]
  [[ "$stderr" == *"some regions did not answer"* ]]
}

@test "bad usage makes no call" {
  run gcl-secret-consumers ""
  [ "$status" -eq 1 ]
  local args
  for args in "" "-p proj-a" "a b" "a --nope" "a -p" "a -p BAD_PROJECT"; do
    # shellcheck disable=SC2086
    run gcl-secret-consumers $args
    [ "$status" -eq 1 ]
  done
  [ ! -s "$CALLS" ]
}
