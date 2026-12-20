#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-mig-diagnose in .bash.d/10-infra/48-gcp-compute.sh
# ------------------------------------------
# gcloud is a stub that logs its argv; gcl-metric-read is a function stub.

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
denied() {
  echo "ERROR: PERMISSION_DENIED: Permission denied" >&2
  exit 1
}
BASE="https://www.googleapis.com/compute/v1/projects/p"
case "$1 $2 $3 $4" in
  "compute instance-groups managed describe")
    printf '{"targetSize":3,"versions":[{"instanceTemplate":"%s/global/instanceTemplates/web-tpl"}],"autoHealingPolicies":[{"healthCheck":"%s/global/healthChecks/web-hc","initialDelaySec":30}],"updatePolicy":{"type":"PROACTIVE"}}' "$BASE" "$BASE"
    ;;
  "compute health-checks describe web-hc")
    echo '{"type":"HTTP","httpHealthCheck":{"port":8080,"requestPath":"/healthz"},"checkIntervalSec":10,"timeoutSec":5,"healthyThreshold":2,"unhealthyThreshold":3}'
    ;;
  "compute instance-templates describe web-tpl")
    echo '{"properties":{"machineType":"e2-small"}}'
    ;;
  "compute instance-groups managed list-errors")
    printf '[%s,%s,%s]' \
      '{"timestamp":"2026-12-01T10:00:00Z","error":{"code":"WAITING_FOR_HEALTHY_TIMEOUT_EXCEEDED"},"instanceActionDetails":{"instance":"https://x/instances/web-a"}}' \
      '{"timestamp":"2026-12-02T10:00:00Z","error":{"code":"WAITING_FOR_HEALTHY_TIMEOUT_EXCEEDED"},"instanceActionDetails":{"instance":"https://x/instances/web-b"}}' \
      '{"timestamp":"2026-12-03T10:00:00Z","error":{"code":"QUOTA_EXCEEDED"},"instanceActionDetails":{"instance":"https://x/instances/web-b"}}'
    ;;
  "compute instance-groups managed list-instances")
    echo '[{"id":"111","instance":"https://x/instances/web-a","instanceStatus":"RUNNING","currentAction":"RECREATING","instanceHealth":[{"detailedHealthState":"UNHEALTHY"}],"lastAttempt":{"errors":{"errors":[{"code":"X_ERR"}]}}},{"id":"222","instance":"https://x/instances/web-b","instanceStatus":"RUNNING","currentAction":"NONE","instanceHealth":[{"detailedHealthState":"HEALTHY"}]}]'
    ;;
  "logging read "*)
    [ -z "${STUB_LOGGING_DENIED:-}" ] || denied
    if [ -n "${STUB_OOM:-}" ]; then
      echo '[{"timestamp":"2026-12-02T01:00:00Z","resource":{"labels":{"instance_id":"111"}}},{"timestamp":"2026-12-03T01:00:00Z","resource":{"labels":{"instance_id":"111"}}}]'
    else
      echo '[]'
    fi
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
  source "$repo_root/.bash.d/10-infra/48-gcp-compute.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
  # shellcheck disable=SC2317
  gcl-metric-read() {
    echo "gcl-metric-read $*" >> "$CALLS"
    [ -z "${STUB_MEMORY_DENIED:-}" ] || return 5
    [ -n "${STUB_MEMORY:-}" ] || return 0
    printf 'metric.type=x,instance_id=111\t2026-12-02T00:00:00Z\t%s\nmetric.type=x,instance_id=222\t2026-12-02T00:00:00Z\t40.5\n' "$STUB_MEMORY"
  }
}

@test "an out-of-memory group shows the counts and the memory-exhaustion hint" {
  STUB_OOM=1 STUB_MEMORY=97.2 run --separate-stderr gcl-mig-diagnose web -r europe-west1

  [ "$status" -eq 0 ]
  [[ "$output" == *"targetSize=3"*"template=web-tpl"*"initialDelaySec=30"*"updatePolicy=PROACTIVE"* ]]
  [[ "$output" == *"machineType=e2-small"* ]]
  [[ "$output" == *"protocol=HTTP"*"port=8080"*"path=/healthz"*"interval=10s"* ]]
  [[ "$output" == *$'2\tWAITING_FOR_HEALTHY_TIMEOUT_EXCEEDED'* ]]
  [[ "$output" == *$'web-a\tRUNNING\tRECREATING\tUNHEALTHY\tX_ERR'* ]]
  [[ "$output" == *$'111\t2\t2026-12-03T01:00:00Z'* ]]
  [[ "$output" == *$'111\t97.2%'* ]]
  [[ "$output" == *$'222\t40.5%'* ]]
  [[ "$output" == *"likely memory exhaustion" ]]
  grep -q 'instance-groups managed describe web --region=europe-west1 --project=proj-a' "$CALLS"
  grep -q 'health-checks describe web-hc' "$CALLS"
}

@test "health errors with no OOM lines and no metrics point at the health check" {
  run --separate-stderr gcl-mig-diagnose web -z europe-west1-b -p other-proj

  [ "$status" -eq 0 ]
  [[ "$output" == *"no kernel OOM lines (requires Ops Agent syslog collection)"* ]]
  [[ "$output" == *"Ops Agent memory metrics not found"* ]]
  [[ "$output" == *"check health-check HTTP:8080/healthz and initialDelaySec=30s against the app's start time" ]]
  grep -q 'describe web --zone=europe-west1-b --project=other-proj' "$CALLS"
}

@test "errors are read only from inside the --since window" {
  run --separate-stderr gcl-mig-diagnose web -z europe-west1-b --since 2d

  [ "$status" -eq 0 ]
  [[ "$output" == *"== Errors (2d) =="* ]]
  grep -Eq 'list-errors web --zone=europe-west1-b --project=[^ ]+ --filter=timestamp>=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z' "$CALLS"
}

@test "the latest errors list newest first and at most the configured count" {
  run --separate-stderr gcl-mig-diagnose web -r europe-west1

  latest="${output#*-- latest 5:}"
  [[ "$latest" == *$'2026-12-03T10:00:00Z\tweb-b\tQUOTA_EXCEEDED'*$'2026-12-02T10:00:00Z\tweb-b'*$'2026-12-01T10:00:00Z\tweb-a'* ]]
}

@test "usage errors make no call" {
  run gcl-mig-diagnose web -r r1 -z z1
  [ "$status" -eq 1 ]
  run gcl-mig-diagnose web
  [ "$status" -eq 1 ]
  run gcl-mig-diagnose -r r1
  [ "$status" -eq 1 ]
  run gcl-mig-diagnose 'bad;name' -r r1
  [ "$status" -eq 1 ]
  run gcl-mig-diagnose web -r r1 --since 5x
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}

@test "a denied logging read still prints the other sections and exits 5" {
  STUB_LOGGING_DENIED=1 run --separate-stderr gcl-mig-diagnose web -r europe-west1

  [ "$status" -eq 5 ]
  [[ "$output" == *"== Configuration: web =="* ]]
  [[ "$output" == *"== Instances =="* ]]
  [[ "$output" == *"Memory used"* ]]
  [[ "$output" != *"no kernel OOM lines"* ]]
  [[ "$stderr" == *"Permission denied"* || "$stderr" == *"denied"* ]]
}

@test "a denied memory read exits 5 and still ends with a hint" {
  STUB_MEMORY_DENIED=1 run --separate-stderr gcl-mig-diagnose web -r europe-west1

  [ "$status" -eq 5 ]
  [[ "$output" == *"check health-check"* ]]
}
