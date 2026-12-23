#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-iam-can in .bash.d/10-infra/37-gcp-iam-can.sh
# ------------------------------------------
# gcloud is a stub that logs its argv and serves fixtures; STUB_* variables vary them.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  : > "$CALLS"
  SA="serviceAccount:deploy@proj-a.iam.gserviceaccount.com"
  export SA

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
denied() {
  echo "ERROR: PERMISSION_DENIED: Permission denied" >&2
  exit 1
}
case "$1 $2 $3" in
  "storage buckets describe")
    if [ -n "${STUB_NO_PROJECT_NUMBER:-}" ] || [[ "$*" != *--raw* ]]; then echo '{"name":"b","location":"EU"}'; else echo '{"projectNumber":"123456"}'; fi
    ;;
  "projects describe 123456") echo '{"projectId":"proj-a"}' ;;
  "storage buckets get-iam-policy")
    [ -z "${STUB_BUCKET_DENIED:-}" ] || denied
    [ -z "${STUB_BUCKET_EMPTY:-}" ] || exit 0
    policy="${STUB_BUCKET_POLICY:-}"
    [ -n "$policy" ] || policy='{"bindings":[{"role":"roles/storage.objectViewer","members":["'"$SA"'"]}]}'
    echo "$policy"
    ;;
  "projects get-iam-policy "*)
    [ -z "${STUB_PROJECT_DENIED:-}" ] || denied
    policy="${STUB_PROJECT_POLICY:-}"
    [ -n "$policy" ] || policy='{"bindings":[]}'
    echo "$policy"
    ;;
  "projects get-ancestors-iam-policy "*)
    [ -z "${STUB_ANCESTORS_OK:-}" ] && denied
    echo '[{"id":"proj-a","type":"project","policy":{"bindings":[]}},{"id":"77","type":"folder","policy":{"bindings":[{"role":"roles/storage.admin","members":["'"$SA"'"]}]}}]'
    ;;
  "iam roles describe")
    case "$4" in
      roles/storage.objectViewer) echo '{"includedPermissions":["storage.objects.get","storage.objects.list"]}' ;;
      roles/storage.legacyBucketReader) echo '{"includedPermissions":["storage.buckets.get","storage.objects.list"]}' ;;
      roles/storage.admin) echo '{"includedPermissions":["storage.buckets.get","storage.objects.get"]}' ;;
      roles/viewer) echo '{"includedPermissions":["storage.buckets.list"]}' ;;
      roles/secret) denied ;;
      custom1) echo '{"includedPermissions":["storage.buckets.update"]}' ;;
      *) echo "ERROR: NOT_FOUND role" >&2; exit 1 ;;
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
  source "$repo_root/.bash.d/10-infra/31-gcp-services.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/37-gcp-iam-can.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
}

@test "a bucket role grants what it includes and nothing else" {
  run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 1 ]
  [[ "$output" == *$'storage.objects.get\tyes\troles/storage.objectViewer\tbucket'* ]]
  [[ "$output" == *$'storage.buckets.get\tno\t-\t-'* ]]
  grep -q 'projects describe 123456' "$CALLS"
  grep -q 'get-iam-policy gs://state-bkt' "$CALLS"
  grep -q 'get-iam-policy proj-a' "$CALLS"
}

@test "every permission granted exits 0" {
  run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --permission storage.objects.list --bucket state-bkt

  [ "$status" -eq 0 ]
}

@test "projectViewer on a bucket matches a member holding roles/viewer on the project" {
  STUB_BUCKET_POLICY='{"bindings":[{"role":"roles/storage.legacyBucketReader","members":["projectViewer:proj-a"]}]}' \
    STUB_PROJECT_POLICY="{\"bindings\":[{\"role\":\"roles/viewer\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 0 ]
  [[ "$output" == *$'storage.buckets.get\tyes\troles/storage.legacyBucketReader\tbucket'* ]]
}

@test "projectViewer does not match a member without roles/viewer" {
  STUB_BUCKET_POLICY='{"bindings":[{"role":"roles/storage.legacyBucketReader","members":["projectViewer:proj-a"]}]}' \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [[ "$output" == *$'storage.buckets.get\tno'* ]]
}

@test "a conditional binding is possible via the condition, never yes" {
  STUB_BUCKET_POLICY="{\"bindings\":[{\"role\":\"roles/storage.objectViewer\",\"members\":[\"$SA\"],\"condition\":{\"title\":\"until-2027\"}}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --bucket state-bkt

  [ "$status" -eq 1 ]
  [[ "$output" == *$'storage.objects.get\tpossible (via condition: until-2027)\troles/storage.objectViewer\tbucket'* ]]
}

@test "a group or domain binding is possible, never yes" {
  STUB_BUCKET_POLICY='{"bindings":[{"role":"roles/storage.objectViewer","members":["group:devs@example.test"]},{"role":"roles/storage.legacyBucketReader","members":["domain:example.test"]}]}' \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --permission storage.buckets.get --bucket state-bkt

  [[ "$output" == *$'storage.objects.get\tpossible (via group)'* ]]
  [[ "$output" == *$'storage.buckets.get\tpossible (via domain)'* ]]
  [[ "$output" != *$'\tyes\t'* ]]
}

@test "a role that cannot be described gives unknown, not no" {
  STUB_BUCKET_POLICY="{\"bindings\":[{\"role\":\"roles/missing\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 1 ]
  [[ "$output" == *$'storage.buckets.get\tunknown\troles/missing\tbucket'* ]]
}

@test "a denied role description exits 5 and the answer is unknown" {
  STUB_BUCKET_POLICY="{\"bindings\":[{\"role\":\"roles/secret\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 5 ]
  [[ "$output" == *$'storage.buckets.get\tunknown'* ]]
}

@test "a denied bucket policy exits 5 and the project policy is still read" {
  STUB_BUCKET_DENIED=1 STUB_PROJECT_POLICY="{\"bindings\":[{\"role\":\"roles/storage.objectViewer\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 5 ]
  [[ "$output" == *$'storage.objects.get\tyes\troles/storage.objectViewer\tproject'* ]]
  [[ "$output" == *$'storage.buckets.get\tunknown'* ]]
}

@test "unreadable ancestors give the note and do not change the result" {
  run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --bucket state-bkt

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Folder and organization policies were not checked"* ]]
}

@test "readable ancestors add folder grants and drop the ancestor note" {
  STUB_ANCESTORS_OK=1 run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 0 ]
  [[ "$output" == *$'storage.buckets.get\tyes\troles/storage.admin\tfolder:77'* ]]
  [[ "$stderr" != *"Folder and organization policies were not checked"* ]]
}

@test "a project check reads no bucket" {
  STUB_PROJECT_POLICY="{\"bindings\":[{\"role\":\"roles/viewer\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.list -p proj-a

  [ "$status" -eq 0 ]
  [[ "$output" == *$'storage.buckets.list\tyes\troles/viewer\tproject'* ]]
  run -1 grep -q 'storage buckets' "$CALLS"
}

@test "--json prints the same answers" {
  run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --bucket state-bkt --json

  [ "$(jq -r '.[0].status' <<< "$output")" = "yes" ]
  [ "$(jq -r '.[0].scope' <<< "$output")" = "bucket" ]
}

@test "bad usage makes no gcloud call" {
  run gcl-iam-can -m "$SA" --bucket b
  [ "$status" -eq 1 ]
  run gcl-iam-can -m 'bad member!' --permission a.b.c --bucket state-bkt
  [ "$status" -eq 1 ]
  run gcl-iam-can -m "$SA" --permission 'not a perm' --bucket state-bkt
  [ "$status" -eq 1 ]
  run gcl-iam-can -m "$SA" --permission a.b.c
  [ "$status" -eq 1 ]
  run gcl-iam-can -m "$SA" --permission a.b.c --bucket 'Bad_Bucket'
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}

@test "a bucket whose project cannot be resolved gives unknown, not no" {
  STUB_NO_PROJECT_NUMBER=1 run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 1 ]
  [[ "$output" == *$'storage.buckets.get\tunknown'* ]]
  [[ "$stderr" == *"bucket's project is unknown"* ]]
}

@test "a policy read that returns nothing is unread, not an empty policy" {
  STUB_BUCKET_EMPTY=1 run --separate-stderr gcl-iam-can -m "$SA" --permission storage.buckets.get --bucket state-bkt

  [ "$status" -eq 1 ]
  [[ "$output" == *$'storage.buckets.get\tunknown'* ]]
}

@test "every answer yes exits 0 even when another role cannot be read" {
  STUB_BUCKET_POLICY="{\"bindings\":[{\"role\":\"roles/storage.objectViewer\",\"members\":[\"$SA\"]},{\"role\":\"roles/secret\",\"members\":[\"$SA\"]}]}" \
    run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --bucket state-bkt

  [ "$status" -eq 0 ]
  [[ "$output" == *$'storage.objects.get\tyes'* ]]
  [[ "$stderr" == *"Permission denied"* ]]
}

@test "the bucket description asks for the raw resource" {
  run --separate-stderr gcl-iam-can -m "$SA" --permission storage.objects.get --bucket state-bkt

  grep -q 'storage buckets describe gs://state-bkt --raw' "$CALLS"
}
