#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-audit-changes in .bash.d/10-infra/34-gcp-observability.sh
# and the shared helpers in 33-gcp-read-only.sh
# ------------------------------------------
# gcloud is replaced by a stub that logs its argv and serves audit-log
# fixtures per project; STUB_DENY_PROJECT makes one project fail with a
# permission error; STUB_FULL makes every project return limit entries.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  mkdir -p "$HOME/.config/gcloud/configurations"
  printf '[core]\nproject = proj-1\naccount = me@example.test\n' > "$HOME/.config/gcloud/configurations/config_default"
  CALLS="$BATS_TEST_TMPDIR/calls"
  export CALLS
  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
case "$1 $2" in
  "auth list") echo "me@example.test"; exit 0 ;;
  "auth print-access-token") echo tok; exit 0 ;;
  "config get-value") echo "proj-1"; exit 0 ;;
esac
project=""
for arg in "$@"; do
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
if [ -n "${STUB_DENY_PROJECT:-}" ] && [ "$project" = "$STUB_DENY_PROJECT" ]; then
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'logging.logEntries.list' denied" >&2
  exit 1
fi
entry() {
  printf '{"timestamp":"%s","protoPayload":{"serviceName":"run.googleapis.com","methodName":"v1.UpdateService","resourceName":"projects/p/locations/eu/services/svc","status":{},"authenticationInfo":{"principalEmail":"%s"}}}' "$1" "$2"
}
if [ -n "${STUB_FULL:-}" ]; then
  printf '[%s,%s]' "$(entry 2026-10-05T01:00:00Z a@example.test)" "$(entry 2026-10-05T02:00:00Z a@example.test)"
  exit 0
fi
case "$1 $2" in
  "monitoring policies" | "monitoring uptime" | "monitoring dashboards" | "logging metrics")
    if [ "${STUB_DENY_SECTION:-}" = "$2" ]; then
      echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'monitoring.alertPolicies.list' denied" >&2
      exit 1
    fi
    case "$2" in
      policies) echo '[{"displayName":"High latency","enabled":true,"conditions":[{},{}],"notificationChannels":["c1"]},{"displayName":"Muted","enabled":false,"conditions":[{}]}]' ;;
      uptime) echo '[{"displayName":"Home page","monitoredResource":{"labels":{"host":"app.example.test"}},"httpCheck":{"path":"/health"},"period":"300s"}]' ;;
      dashboards) printf 'Overview\t1234\n' ;;
      metrics) echo '[{"name":"errors","filter":"resource.type=\"cloud_run_revision\"\n  AND severity>=ERROR"}]' ;;
    esac
    exit 0
    ;;
esac
hit() {
  printf '{"timestamp":"%s","logName":"projects/p/logs/%s","resource":{"type":"%s","labels":{"%s":"%s"}},"textPayload":"SENSITIVE-PAYLOAD-TEXT"}' "$1" "$2" "$3" "$4" "$5"
}
if [[ "$*" == *"--format=json"* && "$*" != *"cloudaudit"* ]]; then
  case "$project" in
    proj-a) printf '[%s,%s,%s]' "$(hit 2026-10-05T01:00:00Z stdout cloud_run_revision service_name api)" "$(hit 2026-10-05T02:00:00Z stdout cloud_run_revision service_name api)" "$(hit 2026-10-05T03:00:00Z stderr cloud_function function_name fn)" ;;
    proj-b) printf '[%s]' "$(hit 2026-10-05T04:00:00Z stdout cloud_run_revision service_name api)" ;;
    *) printf '[]' ;;
  esac
  exit 0
fi
case "$project" in
  proj-a) printf '[%s,%s]' "$(entry 2026-10-05T03:00:00Z a@example.test)" "$(entry 2026-10-05T01:00:00Z b@example.test)" ;;
  proj-b) printf '[%s]' "$(entry 2026-10-05T02:00:00Z c@example.test)" ;;
  *) printf '[]' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/30-gcp-config.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/34-gcp-observability.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  mt-help() { echo "help called"; }

  HTTP_LOG="$BATS_TEST_TMPDIR/http.log"
  export HTTP_LOG
  # shellcheck disable=SC2317
  mt-http() {
    local joined="$*"
    echo "$joined" >> "$HTTP_LOG"
    if [ -n "${STUB_REST_DENY:-}" ]; then
      echo "HTTP 403: Permission monitoring.timeSeries.list denied on resource" >&2
      return 4
    fi
    case "$joined" in
      *metricDescriptors*)
        echo '{"metricDescriptors":[{"type":"dataflow.googleapis.com/job/total_vcpu_time","metricKind":"CUMULATIVE","valueType":"DOUBLE","unit":"s","description":"vCPU time.\nSecond line"}]}'
        ;;
      *"pageToken=p2"*)
        echo '{"timeSeries":[{"metric":{"labels":{"b":"2"}},"resource":{"labels":{"a":"1"}},"points":[{"interval":{"endTime":"2026-10-05T01:00:00Z"},"value":{"int64Value":"7"}}]}]}'
        ;;
      *timeSeries*)
        echo '{"timeSeries":[{"metric":{"labels":{"z":"9"}},"resource":{"labels":{"a":"1"}},"points":[{"interval":{"endTime":"2026-10-05T00:00:00Z"},"value":{"doubleValue":0}},{"interval":{"endTime":"2026-10-05T00:01:00Z"},"value":{"boolValue":false}}]}],"nextPageToken":"p2"}'
        ;;
    esac
  }
}

read_call() {
  grep 'logging read' "$CALLS" | head -1
}

@test "duration helper converts s, m, h and d and rejects anything else" {
  [ "$(__mt_gcl_duration_seconds 90s)" = "90" ]
  [ "$(__mt_gcl_duration_seconds 30m)" = "1800" ]
  [ "$(__mt_gcl_duration_seconds 6h)" = "21600" ]
  [ "$(__mt_gcl_duration_seconds 2d)" = "172800" ]
  run __mt_gcl_duration_seconds 2w
  [ "$status" -eq 1 ]
  run __mt_gcl_duration_seconds ""
  [ "$status" -eq 1 ]
}

@test "rfc3339 helper prints a UTC timestamp" {
  [ "$(__mt_gcl_rfc3339 0)" = "1970-01-01T00:00:00Z" ]
}

@test "absolute window puts both bounds, ascending order and the limit in the gcloud call" {
  run gcl-audit-changes -p proj-a --start 2026-10-05T00:00:00Z --end 2026-10-05T12:00:00Z --service run.googleapis.com --limit 50
  [ "$status" -eq 0 ]
  local call
  call="$(read_call)"
  [[ "$call" == *'timestamp>="2026-10-05T00:00:00Z" AND timestamp<="2026-10-05T12:00:00Z"'* ]]
  [[ "$call" == *'logName="projects/proj-a/logs/cloudaudit.googleapis.com%2Factivity"'* ]]
  [[ "$call" == *'protoPayload.serviceName="run.googleapis.com"'* ]]
  [[ "$call" == *"--order=asc"* ]]
  [[ "$call" == *"--limit=50"* ]]
  [[ "$call" != *"system_event"* ]]
}

@test "relative window builds an explicit timestamp filter, never --freshness" {
  run gcl-audit-changes -p proj-a --since 6h
  [ "$status" -eq 0 ]
  local call
  call="$(read_call)"
  [[ "$call" == *'timestamp>="'* ]]
  [[ "$call" != *"--freshness"* ]]
}

@test "--system adds the system_event log and --principal filters by principal" {
  run gcl-audit-changes -p proj-a --system --principal a@example.test
  [ "$status" -eq 0 ]
  local call
  call="$(read_call)"
  [[ "$call" == *"cloudaudit.googleapis.com%2Fsystem_event"* ]]
  [[ "$call" == *'protoPayload.authenticationInfo.principalEmail="a@example.test"'* ]]
}

@test "output from several projects is merged and sorted by time" {
  run gcl-audit-changes -p proj-a -p proj-b
  [ "$status" -eq 0 ]
  [ "$(wc -l <<< "$output")" -eq 3 ]
  [ "$(cut -f1 <<< "$output" | tr '\n' ' ')" = "2026-10-05T01:00:00Z 2026-10-05T02:00:00Z 2026-10-05T03:00:00Z " ]
  [ "$(sed -n 1p <<< "$output" | cut -f2-7)" = "$(printf 'proj-a\tb@example.test\trun.googleapis.com\tv1.UpdateService\teu/services/svc\t0')" ]
}

@test "a denied project is named, the others are still shown, and the exit is non-zero" {
  STUB_DENY_PROJECT=proj-b run gcl-audit-changes -p proj-a -p proj-b
  [ "$status" -eq 5 ]
  [[ "$output" == *"Permission denied"* ]]
  [[ "$output" == *"logging.logEntries.list"* ]]
  [[ "$output" == *"proj-a"* ]]
}

@test "the limit warning fires when a project returns exactly the limit" {
  STUB_FULL=1 run gcl-audit-changes -p proj-a --limit 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"reached the 2-entry limit"* ]]
}

@test "no limit warning below the limit" {
  run gcl-audit-changes -p proj-a --limit 100
  [ "$status" -eq 0 ]
  [[ "$output" != *"reached"* ]]
}

@test "invalid durations, timestamps, limits and filter values exit 1 without calling gcloud logging" {
  run gcl-audit-changes -p proj-a --since 2w
  [ "$status" -eq 1 ]
  run gcl-audit-changes -p proj-a --start yesterday
  [ "$status" -eq 1 ]
  run gcl-audit-changes -p proj-a --limit 0
  [ "$status" -eq 1 ]
  run gcl-audit-changes -p 'proj" OR 1=1'
  [ "$status" -eq 1 ]
  run gcl-audit-changes -p proj-a --service 'x" OR "y'
  [ "$status" -eq 1 ]
  run gcl-audit-changes --bogus
  [ "$status" -eq 1 ]
  run ! grep -q 'logging read' "$CALLS" 2> /dev/null
}

@test "gcl-audit-changes -h shows help" {
  run gcl-audit-changes -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"help called"* ]]
}

@test "metric read builds the timeSeries URL, filter and interval query parameters" {
  run gcl-metric-read logging.googleapis.com/byte_count -p proj-a --start 2026-10-05T00:00:00Z --end 2026-10-05T12:00:00Z --filter 'resource.type="gce_instance"'
  [ "$status" -eq 0 ]
  local call
  call="$(head -1 "$HTTP_LOG")"
  [[ "$call" == *"https://monitoring.googleapis.com/v3/projects/proj-a/timeSeries"* ]]
  [[ "$call" == *'-q filter=metric.type="logging.googleapis.com/byte_count" AND resource.type="gce_instance"'* ]]
  [[ "$call" == *"-q interval.startTime=2026-10-05T00:00:00Z"* ]]
  [[ "$call" == *"-q interval.endTime=2026-10-05T12:00:00Z"* ]]
  [[ "$call" != *"aggregation"* ]]
}

@test "metric read follows nextPageToken and prints sorted label pairs, falsy values included" {
  run gcl-metric-read some.googleapis.com/metric -p proj-a
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$HTTP_LOG")" -eq 2 ]
  [[ "$(sed -n 2p "$HTTP_LOG")" == *"-q pageToken=p2"* ]]
  [[ "$output" == *$'a=1,z=9\t2026-10-05T00:00:00Z\t0'* ]]
  [[ "$output" == *$'a=1,z=9\t2026-10-05T00:01:00Z\tfalse'* ]]
  [[ "$output" == *$'a=1,b=2\t2026-10-05T01:00:00Z\t7'* ]]
}

@test "--align window uses the whole window in seconds, with aligner, reducer and group-by" {
  run gcl-metric-read logging.googleapis.com/byte_count -p proj-a --start 2026-10-04T00:00:00Z --end 2026-10-05T00:00:00Z --align window --aligner ALIGN_SUM --reducer REDUCE_SUM --group-by resource.type,metric.type
  [ "$status" -eq 0 ]
  local call
  call="$(head -1 "$HTTP_LOG")"
  [[ "$call" == *"-q aggregation.alignmentPeriod=86400s"* ]]
  [[ "$call" == *"-q aggregation.perSeriesAligner=ALIGN_SUM"* ]]
  [[ "$call" == *"-q aggregation.crossSeriesReducer=REDUCE_SUM"* ]]
  [[ "$call" == *"-q aggregation.groupByFields=resource.type"* ]]
  [[ "$call" == *"-q aggregation.groupByFields=metric.type"* ]]
}

@test "an aligner without --align defaults the alignment period to 60s" {
  run gcl-metric-read some.googleapis.com/metric -p proj-a --aligner ALIGN_MAX
  [ "$status" -eq 0 ]
  [[ "$(head -1 "$HTTP_LOG")" == *"-q aggregation.alignmentPeriod=60s"* ]]
}

@test "--json prints the collected series as one JSON array" {
  run gcl-metric-read some.googleapis.com/metric -p proj-a --json
  [ "$status" -eq 0 ]
  [ "$(jq 'length' <<< "$output")" -eq 2 ]
}

@test "--list prints descriptors under a prefix on one line each" {
  run gcl-metric-read --list dataflow.googleapis.com/job/ -p proj-a
  [ "$status" -eq 0 ]
  [[ "$(head -1 "$HTTP_LOG")" == *'-q filter=metric.type = starts_with("dataflow.googleapis.com/job/")'* ]]
  [ "$output" = "$(printf 'dataflow.googleapis.com/job/total_vcpu_time\tCUMULATIVE\tDOUBLE\ts\tvCPU time. Second line')" ]
}

@test "a denied metric read exits 5 and names the permission" {
  STUB_REST_DENY=1 run gcl-metric-read some.googleapis.com/metric -p proj-a
  [ "$status" -eq 5 ]
  [[ "$output" == *"monitoring.timeSeries.list"* ]]
}

@test "the access token is passed as a bearer credential and never printed" {
  run gcl-metric-read some.googleapis.com/metric -p proj-a
  [ "$status" -eq 0 ]
  [[ "$output" != *"tok"* ]]
}

@test "metric read rejects bad input before any request" {
  run gcl-metric-read
  [ "$status" -eq 1 ]
  run gcl-metric-read 'bad type"' -p proj-a
  [ "$status" -eq 1 ]
  run gcl-metric-read some.googleapis.com/metric -p proj-a --aligner sum
  [ "$status" -eq 1 ]
  run gcl-metric-read some.googleapis.com/metric -p proj-a --since 2w
  [ "$status" -eq 1 ]
  run gcl-metric-read some.googleapis.com/metric -p proj-a --align soon --aligner ALIGN_SUM
  [ "$status" -eq 1 ]
  run gcl-metric-read some.googleapis.com/metric -p proj-a --aligner ALIGN_SUM --group-by 'a b'
  [ "$status" -eq 1 ]
  [ ! -s "$HTTP_LOG" ]
}

@test "the window helpers resolve and validate" {
  [ "$(__mt_gcl_window 1d 2026-10-05T00:00:00Z 2026-10-06T00:00:00Z)" = "2026-10-05T00:00:00Z 2026-10-06T00:00:00Z" ]
  [ "$(__mt_gcl_epoch 1970-01-02T00:00:00Z)" = "86400" ]
  run __mt_gcl_window 1d bad-start ""
  [ "$status" -eq 1 ]
}

@test "log search groups hits by project, resource type and service, most hits first" {
  run gcl-logging-search needle -p proj-a -p proj-b
  [ "$status" -eq 0 ]
  [ "$(wc -l <<< "$output")" -eq 3 ]
  [ "$(sed -n 1p <<< "$output")" = "$(printf 'proj-a\tcloud_run_revision\tapi\t2\t2026-10-05T01:00:00Z\t2026-10-05T02:00:00Z')" ]
  [[ "$output" == *$'proj-a\tcloud_function\tfn\t1\t'* ]]
  [[ "$output" == *$'proj-b\tcloud_run_revision\tapi\t1\t'* ]]
}

@test "log search prints counts only, never payload text" {
  run gcl-logging-search needle -p proj-a
  [ "$status" -eq 0 ]
  [[ "$output" != *SENSITIVE-PAYLOAD-TEXT* ]]
}

@test "log search quotes the term, escapes embedded quotes and backslashes, and adds the window and extra filter" {
  run gcl-logging-search 'say "hi" \ now' -p proj-a --since 6h --filter 'severity>=ERROR' --limit 50
  [ "$status" -eq 0 ]
  local call
  call="$(read_call)"
  [[ "$call" == *'"say \"hi\" \\ now" AND timestamp>="'* ]]
  [[ "$call" == *' AND (severity>=ERROR)'* ]]
  [[ "$call" == *"--limit=50"* ]]
}

@test "log search flags a project that reached the limit as a lower bound" {
  run gcl-logging-search needle -p proj-a --limit 3
  [[ "$output" == *"proj-a: reached the 3-entry limit"* ]]
  run gcl-logging-search needle -p proj-a --limit 100
  [[ "$output" != *"reached"* ]]
}

@test "log search with a denied project names the permission, still shows the others, exits 5" {
  STUB_DENY_PROJECT=proj-a run gcl-logging-search needle -p proj-a -p proj-b
  [ "$status" -eq 5 ]
  [[ "$output" == *"Permission denied"* ]]
  [[ "$output" == *$'proj-b\tcloud_run_revision\tapi\t1\t'* ]]
}

@test "log search rejects bad input before any request" {
  run gcl-logging-search
  [ "$status" -eq 1 ]
  run gcl-logging-search needle --since 2w
  [ "$status" -eq 1 ]
  run gcl-logging-search needle --limit 0
  [ "$status" -eq 1 ]
  run gcl-logging-search needle -p 'bad;proj'
  [ "$status" -eq 1 ]
  run gcl-logging-search $'bad\nterm'
  [ "$status" -eq 1 ]
  run gcl-logging-search needle --bogus
  [ "$status" -eq 1 ]
  run ! grep -q 'logging read' "$CALLS" 2> /dev/null
}

@test "inventory renders all five sections for a project" {
  run gcl-monitoring-inventory -p proj-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"== proj-a / alerts =="* && "$output" == *"== proj-a / logmetrics =="* ]]
  [[ "$output" == *$'High latency\ttrue\t2\t1'* ]]
  [[ "$output" == *$'Muted\tfalse\t1\t0'* ]]
  [[ "$output" == *$'Overview\t1234'* ]]
  [[ "$output" == *$'Home page\tapp.example.test\t/health\t300s'* ]]
  [[ "$output" == *"dataflow.googleapis.com/job/total_vcpu_time"* ]]
  [[ "$output" == *$'errors\tresource.type="cloud_run_revision" AND severity>=ERROR'* ]]
}

@test "inventory --section limits the output to one section" {
  run gcl-monitoring-inventory -p proj-a --section uptime
  [ "$status" -eq 0 ]
  [[ "$output" == *"== proj-a / uptime =="* && "$output" != *"/ alerts"* && "$output" != *"/ dashboards"* ]]
}

@test "inventory asks for custom, workload and external metric prefixes" {
  run gcl-monitoring-inventory -p proj-a --section metrics
  [ "$status" -eq 0 ]
  local call
  call="$(head -1 "$HTTP_LOG")"
  [[ "$call" == *'starts_with("custom.googleapis.com/")'* && "$call" == *'starts_with("workload.googleapis.com/")'* && "$call" == *'starts_with("external.googleapis.com/")'* ]]
}

@test "inventory: one denied section is reported, the others still run, the exit is 5" {
  STUB_DENY_SECTION=policies run gcl-monitoring-inventory -p proj-a
  [ "$status" -eq 5 ]
  [[ "$output" == *"monitoring.alertPolicies.list"* ]]
  [[ "$output" == *$'Overview\t1234'* ]]
  [[ "$output" == *$'Home page'* ]]
}

@test "inventory covers several projects with headings per project" {
  run gcl-monitoring-inventory -p proj-a -p proj-b --section dashboards
  [ "$status" -eq 0 ]
  [[ "$output" == *"== proj-a / dashboards =="*"== proj-b / dashboards =="* ]]
}

@test "inventory rejects a bad section or project" {
  run gcl-monitoring-inventory --section nope
  [ "$status" -eq 1 ]
  run gcl-monitoring-inventory -p 'bad;proj'
  [ "$status" -eq 1 ]
  run gcl-monitoring-inventory --bogus
  [ "$status" -eq 1 ]
}
