#!/usr/bin/env bats
# ------------------------------------------
# Bats: tf-state-summary in .bash.d/10-infra/40-terraform-k8s.sh
# ------------------------------------------
# gcloud is replaced by a stub on PATH that logs its argv, serves listings
# and state files from fixtures/tf_state/, and denies gs://tf-bkt/denied/*.
# Every fixture state hides the marker "hunter2-fixture" in attributes,
# outputs or private data; it must never be printed.

# SC2154: $stderr is set by `run`. SC2317: stubs are called indirectly.
# shellcheck disable=SC2154,SC2317
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  export CACHE_DIR="$BATS_TEST_TMPDIR/cache" # the module caches completions at load
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export FIXTURES="$BATS_TEST_DIRNAME/fixtures/tf_state" GCLOUD_LOG="$BATS_TEST_TMPDIR/gcloud.log"
  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GCLOUD_LOG"
url="$4"
[ "$1 $2" = "storage cat" ] && url="$3"
if [[ "$url" == gs://tf-bkt/denied/* ]]; then
  echo "ERROR: (gcloud) HTTPError 403: me@example.test does not have storage.objects.get access to the Google Cloud Storage object. Permission 'storage.objects.get' denied" >&2
  exit 1
fi
case "$1 $2" in
  "storage objects")
    case "$url" in
      "gs://tf-bkt/env/**") cat "$FIXTURES/listing_env.json" ;;
      "gs://tf-bkt/evil/**") echo '[{"name":"evil/\u001b[31m\\033.tfstate","size":1}]' ;;
      gs://tf-bkt/missing.tfstate) echo "[]" ;;
      gs://tf-bkt/*.tfstate)
        printf '[{"name":"%s","size":10,"update_time":"2026-11-05T09:00:00+0000"}]' "${url#gs://tf-bkt/}"
        ;;
      *) echo "[]" ;;
    esac
    exit 0
    ;;
  "storage cat")
    case "$url" in
      gs://tf-bkt/env/dev/*) cat "$FIXTURES/state_dev.json" ;;
      gs://tf-bkt/env/copy/*) cat "$FIXTURES/state_copy.json" ;;
      gs://tf-bkt/env/prod/*) cat "$FIXTURES/state_prod.json" ;;
      gs://tf-bkt/env/empty/*) cat "$FIXTURES/state_empty.json" ;;
      gs://tf-bkt/old.tfstate) cat "$FIXTURES/state_old.json" ;;
      gs://tf-bkt/broken.tfstate) cat "$FIXTURES/state_broken.txt" ;;
      *)
        echo "ERROR: (gcloud) The following URLs matched no objects" >&2
        exit 1
        ;;
    esac
    exit 0
    ;;
esac
exit 1
STUB
  # The module sources kubectl's completion at load: keep the host's out
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/kubectl"
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud" "$BATS_TEST_TMPDIR/bin/kubectl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/40-terraform-k8s.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  mt-help() { echo "help called"; }
  gcl-get-user() { echo "me@example.test"; }
  gcl-auth-check() { return 0; }
}

@test "a prefix lists only .tfstate objects, one row each" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<< "$output")" -eq 4 ]
  [[ "$output" != *".tflock"* ]]
  [[ "$output" != *".backup"* ]]
  [[ "$output" == *$'gs://tf-bkt/env/prod/default.tfstate\t9\t1.7.0\tbbbb-2222\t2026-11-02T09:00:00+0000\t1024\t1\t-'* ]]
}

@test "an empty state is EMPTY and two states sharing a lineage are both DUP_LINEAGE" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env
  [[ "$output" == *$'gs://tf-bkt/env/empty/default.tfstate\t1\t1.7.0\tcccc-3333\t2026-11-04T09:00:00+0000\t150\t0\tEMPTY'* ]]
  [[ "$output" == *$'gs://tf-bkt/env/dev/default.tfstate\t42\t1.6.2\taaaa-1111\t2026-11-01T09:00:00+0000\t2048\t5\tDUP_LINEAGE'* ]]
  [[ "$output" == *$'gs://tf-bkt/env/copy/default.tfstate\t40\t1.6.2\taaaa-1111\t2026-11-03T09:00:00+0000\t2000\t5\tDUP_LINEAGE'* ]]
}

@test "--resources renders module, data, count and for_each addresses" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env/dev/default.tfstate --resources
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\n  module.network.google_compute_network.vpc'* ]]
  [[ "$output" == *$'\n  data.google_project.current'* ]]
  [[ "$output" == *$'\n  google_storage_bucket.logs[0]\n  google_storage_bucket.logs[1]'* ]]
  [[ "$output" == *$'\n  google_secret_manager_secret_version.api["primary"]'* ]]
}

@test "the secret marker never appears in any output mode" {
  local mode
  for mode in "" "--resources" "--json" "--json --resources"; do
    # shellcheck disable=SC2086
    run --separate-stderr tf-state-summary gs://tf-bkt/env gs://tf-bkt/old.tfstate gs://tf-bkt/broken.tfstate $mode
    [[ "$output$stderr" != *"hunter2-fixture"* ]] || {
      echo "leaked in mode: $mode"
      return 1
    }
    [[ "$output$stderr" != *"aHVudGVyMi1maXh0dXJl"* ]]
  done
}

@test "a malformed state is reported without echoing its content" {
  run --separate-stderr tf-state-summary gs://tf-bkt/broken.tfstate
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Could not summarise gs://tf-bkt/broken.tfstate (not a readable state file)."* ]]
  [[ "$stderr" != *"hunter2-fixture"* ]]
  [[ "$stderr" != *"jq"* ]]
}

@test "a v3 state is reported unsupported without failing the run" {
  run --separate-stderr tf-state-summary gs://tf-bkt/old.tfstate gs://tf-bkt/env/prod/default.tfstate --resources
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"gs://tf-bkt/old.tfstate: unsupported state format v3"* ]]
  [[ "$output" == *$'gs://tf-bkt/old.tfstate\t-\t-\t-\t2026-11-05T09:00:00+0000\t10\t-\tUNSUPPORTED'* ]]
  [[ "$output" == *$'\n  google_pubsub_topic.events'* ]]
}

@test "--json prints an array of the same fields" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env --json
  [ "$status" -eq 0 ]
  jq -e 'type == "array" and length == 4' <<< "$output"
  jq -e 'all(.[]; keys == ["flags", "lineage", "object", "resources", "serial", "size", "tf_version", "updated"])' <<< "$output"
  jq -e '[.[] | select(.object | endswith("/empty/default.tfstate"))][0].flags == "EMPTY"' <<< "$output"
}

@test "an empty prefix is a note, not an error" {
  run --separate-stderr tf-state-summary gs://tf-bkt/nothing-here
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"ℹ️  No .tfstate objects under gs://tf-bkt/nothing-here"* ]]
}

@test "a denied object exits 5 and the other objects still print" {
  run --separate-stderr tf-state-summary gs://tf-bkt/denied/x.tfstate gs://tf-bkt/env/prod/default.tfstate
  [ "$status" -eq 5 ]
  [[ "$stderr" == *"Permission denied"* ]]
  [[ "$output" == *"gs://tf-bkt/env/prod/default.tfstate"* ]]
}

@test "the raw state is streamed, never passed on a command line" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env/dev/default.tfstate
  grep -q "storage cat gs://tf-bkt/env/dev/default.tfstate" "$GCLOUD_LOG"
  [ "$(grep -c "hunter2-fixture" "$GCLOUD_LOG")" -eq 0 ]
}

@test "an argument without gs:// exits 1 with no gcloud call" {
  local args
  for args in "tf-bkt/env" "s3://bucket/x.tfstate" "gs://" "" "--bogus"; do
    # shellcheck disable=SC2086
    run tf-state-summary $args
    [ "$status" -eq 1 ] || {
      echo "args: $args -> $status"
      return 1
    }
  done
  [ ! -f "$GCLOUD_LOG" ]
}

@test "old versions in a versioned bucket are left out" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env
  [ "$(grep -c 'env/dev/default.tfstate' <<< "$output")" -eq 1 ]
  [[ "$output" != *"2026-10-01"* ]]
}

@test "an object named twice is listed once and is not its own duplicate" {
  run --separate-stderr tf-state-summary gs://tf-bkt/env/prod/default.tfstate gs://tf-bkt/env/prod/default.tfstate
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<< "$output")" -eq 1 ]
  [[ "$output" != *DUP_LINEAGE* ]]
}

@test "a missing object exits 1" {
  run --separate-stderr tf-state-summary gs://tf-bkt/missing.tfstate
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No state object at gs://tf-bkt/missing.tfstate"* ]]
}

@test "escape sequences in an object name are not interpreted or passed through" {
  run --separate-stderr tf-state-summary 'gs://tf-bkt/a\033]0;x' $'gs://tf-bkt/b\033[31m' gs://tf-bkt/evil
  [[ "$stderr" == *'under gs://tf-bkt/a\033]0;x'* ]]
  [[ "$stderr" == *'gs://tf-bkt/evil/[31m\033.tfstate'* ]]
  [[ "$output$stderr" != *$'\033'* ]]
}
