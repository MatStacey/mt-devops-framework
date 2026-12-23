#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-dataflow-inventory in .bash.d/10-infra/50-gcp-dataflow-inventory.sh
# ------------------------------------------
# gcloud is a stub that logs its argv and serves jobs and Cloud Asset results;
# STUB_* variables make single sources fail.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  : > "$CALLS"

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
project=""
for arg in "$@"; do
  case "$arg" in
    --project=*) project="${arg#--project=}" ;;
    --scope=projects/*) project="${arg#--scope=projects/}" ;;
  esac
done
denied() {
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'x.y.list' denied" >&2
  exit 1
}
job() { printf '{"id":"%s","name":"%s","type":"%s","state":"Running","location":"%s"}' "$1" "$2" "$3" "$4"; }
job_asset() {
  printf '{"name":"//dataflow.googleapis.com/projects/%s/locations/%s/jobs/%s","versionedResources":[{"resource":{"environment":{"userAgent":%s}}}]}' "$1" "$2" "$3" "$4"
}
instance_asset() {
  printf '{"name":"//compute.googleapis.com/projects/%s/zones/z/instances/%s","labels":{"dataflow_job_id":"%s"},"versionedResources":[{"resource":{"machineType":"https://www.googleapis.com/compute/v1/projects/%s/zones/z/machineTypes/%s"}}]}' "$1" "$2" "$3" "$1" "$4"
}
case "$1 $2 $3" in
  "dataflow jobs list")
    [ "$project" != "${STUB_JOBS_DENIED:-}" ] || denied
    case "$project" in
      proj-a) echo "[$(job j1 stream-a Streaming europe-west1),$(job j2 batch-b Batch us-central1),$(job j3 prime-c Streaming europe-west1),$(job j4 stream-a Streaming us-central1)]" ;;
      proj-c) echo "[$(job k1 only-c Batch europe-west1)]" ;;
      *) echo '[]' ;;
    esac
    ;;
  "asset search-all-resources"*)
    [ "$project" != "${STUB_ASSET_DENIED:-}" ] || denied
    if [ "$project" = "${STUB_ASSET_DISABLED:-}" ]; then
      echo "ERROR: API not enabled. Enable it by visiting https://console.cloud.google.com/apis/api/cloudasset.googleapis.com/overview?project=$project" >&2
      exit 1
    fi
    if [[ "$*" == *dataflow.googleapis.com/Job* ]]; then
      if [ "$project" = proj-a ]; then
        echo "[$(job_asset proj-a europe-west1 j1 '{"name":"Apache Beam SDK for Java","version":"2.50.0","java.version":"11.0.20"}'),$(job_asset proj-a us-central1 j2 '{"name":"Apache Beam Python 3.11 SDK","version":"2.51.0"}'),$(job_asset proj-a europe-west1 j3 '{"name":"Apache Beam SDK for Java","version":"2.49.0"}')]"
      else
        echo '[]'
      fi
    else
      if [ "$project" = proj-a ]; then
        echo "[$(instance_asset proj-a w1 j1 n2-standard-4),$(instance_asset proj-a w2 j1 n2-standard-4),$(instance_asset proj-a w3 j1 n2-standard-4),$(instance_asset proj-a p1 j3 n2-highmem-8),$(instance_asset proj-a p2 j3 n2-highmem-8),$(instance_asset proj-a p3 j3 n2-standard-2)]"
      else
        echo '[]'
      fi
    fi
    ;;
  "projects list "*)
    [ -z "${STUB_PROJECTS_DENIED:-}" ] || denied
    echo '[{"projectId":"proj-a"},{"projectId":"proj-c"}]'
    ;;
  *) echo '[]' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/32-gcp-survey.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/50-gcp-dataflow-inventory.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
}

row() { grep -F "$1" <<< "$output" | head -1; }

@test "every region is listed with one jobs list call per project and no worker VM reads" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a -p proj-c

  [ "$status" -eq 0 ]
  [ "$(grep -c 'dataflow jobs list' "$CALLS")" -eq 2 ]
  [[ "$(row j1)" == $'proj-a\teurope-west1\tstream-a\tj1\tstreaming\t2.50.0\tjava:11.0.20\tn2-standard-4×3\t3' ]]
  [[ "$(row j2)" == $'proj-a\tus-central1\tbatch-b\tj2\tbatch\t2.51.0\tpython:3.11\tnone\t0' ]]
  [[ "$output" == *$'proj-c\teurope-west1\tonly-c\tk1\tbatch\tunknown\tunknown\tnone\t0'* ]]
  run -1 grep -q -- '--region' "$CALLS"
  run -1 grep -qE 'compute instances|dataflow jobs describe' "$CALLS"
}

@test "a Prime worker that exists only in Asset Inventory is counted" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a

  [[ "$(row j3)" == *$'\tn2-highmem-8×2,n2-standard-2×1\t3' ]]
}

@test "a missing java.version is unknown, never blank" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a

  [[ "$(row j3)" == *$'\t2.49.0\tunknown\t'* ]]
  run -1 grep -qE $'\t\t|\t$' <<< "$output"
}

@test "a job with no asset has unknown SDK and runtime" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a

  [[ "$(row j4)" == $'proj-a\tus-central1\tstream-a\tj4\tstreaming\tunknown\tunknown\tnone\t0' ]]
}

@test "a project whose job list is denied still lets the others print, and exits 5" {
  STUB_JOBS_DENIED=proj-a run --separate-stderr gcl-dataflow-inventory -p proj-a -p proj-c

  [ "$status" -eq 5 ]
  [[ "$output" == *"only-c"* ]]
  [[ "$output" != *"stream-a"* ]]
  [[ "$stderr" == *"Permission denied"* ]]
}

@test "a denied asset search leaves the runtime columns unknown and exits 5" {
  STUB_ASSET_DENIED=proj-a run --separate-stderr gcl-dataflow-inventory -p proj-a

  [ "$status" -eq 5 ]
  [[ "$(row j1)" == $'proj-a\teurope-west1\tstream-a\tj1\tstreaming\tunknown\tunknown\tunknown\tunknown' ]]
}

@test "a disabled Cloud Asset API leaves the columns unknown" {
  STUB_ASSET_DISABLED=proj-a run --separate-stderr gcl-dataflow-inventory -p proj-a

  [ "$status" -eq 0 ]
  [[ "$(row j1)" == *$'unknown\tunknown\tunknown\tunknown' ]]
}

@test "a job name active in two regions is flagged" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a

  [[ "$stderr" == *"proj-a/stream-a: europe-west1, us-central1"* ]]
}

@test "--json prints the same rows" {
  run --separate-stderr gcl-dataflow-inventory -p proj-a --json

  [ "$(jq -r '.[] | select(.id == "j1") | .machine_types' <<< "$output")" = "n2-standard-4×3" ]
  [ "$(jq -r '.[] | select(.id == "j1") | .workers' <<< "$output")" = "3" ]
}

@test "--all-projects lists the projects first" {
  run --separate-stderr gcl-dataflow-inventory --all-projects

  [ "$status" -eq 0 ]
  grep -q 'projects list' "$CALLS"
  [[ "$output" == *"only-c"* ]]
  [[ "$output" == *"stream-a"* ]]
}

@test "--all-projects with a denied project listing prints nothing and exits 5" {
  STUB_PROJECTS_DENIED=1 run --separate-stderr gcl-dataflow-inventory --all-projects

  [ "$status" -eq 5 ]
  [ -z "$output" ]
}

@test "bad usage makes no gcloud call" {
  run gcl-dataflow-inventory -p 'bad project!'
  [ "$status" -eq 1 ]
  run gcl-dataflow-inventory --all-projects -p proj-a
  [ "$status" -eq 1 ]
  run gcl-dataflow-inventory -p
  [ "$status" -eq 1 ]
  run gcl-dataflow-inventory stray
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}
