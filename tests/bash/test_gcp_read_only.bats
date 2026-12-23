#!/usr/bin/env bats
# ------------------------------------------
# Bats: read-only GCP wrappers in .bash.d/10-infra/33-gcp-read-only.sh
# ------------------------------------------
# gcloud and bq are replaced by stubs that log their argv and serve
# fixtures; STUB_DENY makes the data calls fail with a permission error.

# shellcheck disable=SC2030,SC2031,SC2154  # per-test exports; stderr is set by run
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
  "auth print-access-token") [ -n "${STUB_REAUTH:-}" ] && { echo "Reauthentication failed" >&2; exit 1; }; echo tok; exit 0 ;;
  "config get-value") echo "proj-1"; exit 0 ;;
esac
if [ -n "${STUB_DENY:-}" ]; then
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'storage.objects.list' denied on resource" >&2
  exit 1
fi
case "$1 $2" in
  "storage ls")
    case "$3" in
      gs://b/pack/\*\*) printf 'gs://b/pack/a.json\ngs://b/pack/b.json\ngs://b/pack/sub/\n' ;;
      gs://b/mods/\*\*) printf 'gs://b/mods/x.json\n' ;;
      gs://b/) printf 'gs://b/pack/\ngs://b/mods/\ngs://b/readme.txt\ngs://b/evil\033]0;pwn\007\302\233x/\n' ;;
    esac ;;
  "storage du") case "$4" in */pack/) echo "2048  gs://b/pack/" ;; *) echo "1024  gs://b/mods/" ;; esac ;;
  "logging read")
    if [ -n "${STUB_LOG_DIR:-}" ]; then
      revision=$(sed -n 's/.*revision_name="\([a-z0-9-]*\)".*/\1/p' <<< "$3")
      cat "$STUB_LOG_DIR/${revision:-all}.json"
    else
      printf '[{"textPayload":"Pack 12 failed for user a@b.com"},{"jsonPayload":{"message":"Pack 99 failed for user c@d.org"}},{"textPayload":"Pack 7 failed for user e@f.io"},{"textPayload":"Started request id 3f2a1b9c-1111-2222-3333-444455556666"},{}]'
    fi ;;
  "iam workload-identity-pools") printf 'name: pool-x\033[31m\n' ;;
esac
STUB
  cat > "$BATS_TEST_TMPDIR/bin/bq" << 'STUB'
#!/usr/bin/env bash
echo "bq $*" >> "$CALLS"
if [ -n "${STUB_DENY:-}" ]; then
  echo "BigQuery error: Access Denied: Project proj-1: User does not have bigquery.jobs.create permission in project proj-1." >&2
  exit 1
fi
case "$*" in
  *--dry_run*) echo "{\"statistics\":{\"totalBytesProcessed\":\"${STUB_BYTES:-1024}\"}}"; exit 0 ;;
esac
echo "col1"
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud" "$BATS_TEST_TMPDIR/bin/bq"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/30-gcp-config.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  mt-help() { :; }
}

@test "gcs summary lists prefixes with object counts and sizes" {
  run gcl-gcs-summary gs://b
  [ "$status" -eq 0 ]
  [[ "$output" == *$'pack/\t2\t2.0K'* ]]
  [[ "$output" == *$'mods/\t1\t1.0K'* ]]
  [[ "$output" == *$'(top-level objects)\t1'* ]]
}

@test "gcs summary honours --max" {
  run gcl-gcs-summary gs://b -m 1
  [[ "$output" == *pack/* ]]
  [[ "$output" != *mods/* ]]
}

@test "gcs summary rejects a non-gs location" {
  run gcl-gcs-summary /tmp/x
  [ "$status" -eq 1 ]
}

@test "a permission denial names the missing permission and returns 5" {
  STUB_DENY=1 run gcl-gcs-summary gs://b
  [ "$status" -eq 5 ]
  [[ "$output" == *"Permission denied"* ]]
  [[ "$output" == *storage.objects.list* ]]
}

@test "an expired token stops before any data call" {
  STUB_REAUTH=1 run gcl-gcs-summary gs://b
  [ "$status" -eq 2 ]
  run grep -c "storage ls" "$CALLS"
  [ "$output" = "0" ]
}

@test "run log summary counts templates and never prints raw payloads" {
  run gcl-run-log-summary my-svc
  [ "$status" -eq 0 ]
  [[ "$output" == *$'3\tPack N failed for user EMAIL'* ]]
  [[ "$output" == *$'1\tStarted request id UUID'* ]]
  [[ "$output" != *a@b.com* ]]
}

@test "run log summary scopes to the service and severity" {
  run gcl-run-log-summary my-svc --severity ERROR --limit 5
  grep -q 'service_name="my-svc" AND severity>=ERROR' "$CALLS"
  grep -q -- '--limit=5' "$CALLS"
}

@test "run log summary rejects an injected service name" {
  run gcl-run-log-summary 'x" OR 1=1'
  [ "$status" -eq 1 ]
}

# Writes $STUB_LOG_DIR/$1.json as request log entries, one per "url status" argument
request_log() {
  local name="$1" entry
  shift
  export STUB_LOG_DIR="$BATS_TEST_TMPDIR/logs"
  mkdir -p "$STUB_LOG_DIR"
  for entry in "$@"; do
    printf '{"httpRequest":{"requestMethod":"GET","requestUrl":"%s","status":%s,"userAgent":"curl/8.1"}}\n' \
      "${entry% *}" "${entry#* }"
  done | jq -s . > "$STUB_LOG_DIR/$name.json"
}

@test "run log summary builds the window and revision into the filter" {
  run gcl-run-log-summary my-svc --revision r-2 --start 2026-12-01T00:00:00Z --end 2026-12-01T06:00:00Z

  [ "$status" -eq 0 ]
  grep -qF 'timestamp>="2026-12-01T00:00:00Z" AND timestamp<="2026-12-01T06:00:00Z" AND resource.labels.revision_name="r-2"' "$CALLS"
  [ "$(grep -c -- '--freshness' "$CALLS")" -eq 0 ]
}

@test "run log summary turns --freshness into timestamps and passes gcloud's other forms through" {
  run gcl-run-log-summary my-svc --freshness 2h
  grep -q 'logging read .*timestamp>=' "$CALLS"
  [ "$(grep -c -- '--freshness' "$CALLS")" -eq 0 ]

  run gcl-run-log-summary my-svc --freshness 1w
  [ "$status" -eq 0 ]
  grep -q -- '--freshness=1w' "$CALLS"
}

@test "run log summary --requests groups by method, masked path, status and agent" {
  request_log all "https://host.test/api/items/123?key=sekrit 200" "https://host.test/api/items/456 200" \
    "https://host.test/organisations/members/0f9a8b7c6d5e4f3a/settings 404" "https://host.test 200"

  run gcl-run-log-summary my-svc --requests

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'2\tGET\t/api/items/N\t200\tcurl/8.1' ]
  [[ "$output" == *$'1\tGET\t/organisations/members/HEX/settings\t404\tcurl/8.1'* ]]
  [[ "$output" == *$'1\tGET\t/\t200\tcurl/8.1'* ]]
  [[ "$output" != *sekrit* && "$output" != *host.test* ]]
  grep -qF 'logName="projects/proj-1/logs/run.googleapis.com%2Frequests"' "$CALLS"
}

@test "log template masks whole hex words only, including neighbours" {
  run sed -E -f "$GCL_LOG_TEMPLATE_SED" <<< "0f9a8b7c6d5e4f3a 0f9a8b7c6d5e4f3b,zz0f9a8b7c6d5e4f3a"

  [[ "$output" == "HEX HEX,zz"* && "$output" != *HEXHEX* && "$output" != "HEX HEX,zzHEX" ]]
}

@test "run log summary --by-logger counts by severity and logger name" {
  export STUB_LOG_DIR="$BATS_TEST_TMPDIR/logs"
  mkdir -p "$STUB_LOG_DIR"
  echo '[{"severity":"ERROR","jsonPayload":{"logger":"app.db"}},{"severity":"ERROR","jsonPayload":{"logger_name":"app.db"}},
    {"severity":"WARNING","jsonPayload":{"loggerName":"app.web"}},{"severity":"WARNING","textPayload":"x"}]' \
    > "$STUB_LOG_DIR/all.json"

  run gcl-run-log-summary my-svc --by-logger

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'2\tERROR\tapp.db' ]
  [[ "$output" == *$'1\tWARNING\tapp.web'* ]]
  [[ "$output" == *$'1\tWARNING\t-'* ]]
  grep -qF 'AND NOT logName=' "$CALLS"
  grep -q 'severity>=WARNING' "$CALLS"
}

@test "run log summary --compare prints both counts and each total" {
  request_log r-1 "https://h.test/a 200" "https://h.test/old 200"
  request_log r-2 "https://h.test/a 200" "https://h.test/a 200" "https://h.test/new 500"

  run --separate-stderr gcl-run-log-summary my-svc --compare r-1,r-2 --requests

  [ "$status" -eq 0 ]
  [ "$output" = $'1\t2\tGET\t/a\t200\tcurl/8.1\n0\t1\tGET\t/new\t500\tcurl/8.1\n1\t0\tGET\t/old\t200\tcurl/8.1' ]
  [[ "$stderr" == *"r-1: 2 entries read"*"r-2: 3 entries read"* ]]
}

@test "run log summary compares templates too, and says when the limit was hit" {
  export STUB_LOG_DIR="$BATS_TEST_TMPDIR/logs"
  mkdir -p "$STUB_LOG_DIR"
  echo '[{"textPayload":"job 1 done"}]' > "$STUB_LOG_DIR/r-1.json"
  echo '[]' > "$STUB_LOG_DIR/r-2.json"

  run --separate-stderr gcl-run-log-summary my-svc --compare r-1,r-2 --limit 1

  [ "$status" -eq 0 ]
  [ "$output" = $'1\t0\tjob N done' ]
  [[ "$stderr" == *"Stopped at --limit 1 for r-1"* && "$stderr" != *"for r-2"* ]]
}

@test "run log summary --compare reports a denied read" {
  STUB_DENY=1 run gcl-run-log-summary my-svc --compare r-1,r-2

  [ "$status" -eq 5 ]
}

@test "run log summary bad usage makes no gcloud call" {
  local args
  for args in "--revision R_1" "--start yesterday" "--end 2026-12-01T00:00:00Z" "--freshness abc" \
    "--revision r-1 --compare r-1,r-2" "--requests --by-logger" "--compare r-1" "--compare r-1,r-2,r-3" \
    "--compare r-1,BAD" "--revision" "--start 2026-12-01T00:00:00Z --freshness 1h"; do
    # shellcheck disable=SC2086
    run gcl-run-log-summary my-svc $args
    [ "$status" -eq 1 ]
  done
  run gcl-run-log-summary my-svc --revision 'x" OR 1=1'
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "bq query runs a SELECT" {
  run gcl-bq-query "SELECT 1"
  [ "$status" -eq 0 ]
  [[ "$output" == *col1* ]]
  grep -q -- '--project_id=proj-1' "$CALLS"
}

@test "bq query accepts WITH and a trailing semicolon" {
  run gcl-bq-query "WITH t AS (SELECT 1) SELECT * FROM t;"
  [ "$status" -eq 0 ]
}

@test "bq query rejects data-changing and multi-statement SQL without calling bq" {
  for sql in "DELETE FROM t WHERE 1=1" "SELECT 1; DROP TABLE t" "SELECT 1 UNION ALL SELECT 2; SELECT 3" "CREATE TABLE x AS SELECT 1" "INSERT INTO t SELECT 1" "SELECT '--', 1; DROP TABLE t" $'SELECT 1;\nSELECT 2' $'UNDROP SCHEMA p.d\nselect 1' $'-- hi\nDROP TABLE t'; do
    run gcl-bq-query "$sql"
    [ "$status" -eq 1 ]
  done
  run grep -q "^bq " "$CALLS"
  [ "$status" -ne 0 ]
}

@test "bq query accepts multi-line SELECT/WITH and ordinary identifiers" {
  for sql in $'SELECT\n  load, created FROM t' $'WITH\n a AS (SELECT 1)\nSELECT * FROM a' "SELECT 1 -- note" "select x from t where y LIKE '%#%'"; do
    run gcl-bq-query "$sql"
    [ "$status" -eq 0 ]
  done
}

@test "bq permission failure names bigquery.jobs.create and returns 5" {
  STUB_DENY=1 run gcl-bq-query "SELECT 1"
  [ "$status" -eq 5 ]
  [[ "$output" == *bigquery.jobs.create* ]]
}

@test "wif describe shows the pool and its providers" {
  run gcl-wif-describe pool-x
  [ "$status" -eq 0 ]
  grep -q "providers list --workload-identity-pool=pool-x" "$CALLS"
}

@test "wif describe reports a permission denial" {
  STUB_DENY=1 run gcl-wif-describe pool-x
  [ "$status" -eq 5 ]
}

@test "terminal control characters never reach the output" {
  run gcl-gcs-summary gs://b
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *$'\xc2\x9b'* ]]
  run gcl-wif-describe pool-x
  [[ "$output" != *$'\033'* ]]
}

@test "control characters in error text are stripped" {
  run __mt_gcl_report_failure "ctx" $'boom \033[31m bad'
  [[ "$output" != *$'\033'* ]]
}

@test "the executed statement is exactly the validated one" {
  run gcl-bq-query "SELECT 1 ;  "
  [ "$status" -eq 0 ]
  grep -qx "bq query --project_id=proj-1 --use_legacy_sql=false --format=pretty --maximum_bytes_billed=10737418240 SELECT 1" "$CALLS"
}

@test "literal backslash escapes in error text are not expanded into control characters" {
  run __mt_gcl_report_failure "ctx" 'name \033[2J and \e]0;x\a'
  [[ "$output" != *$'\033'* ]]
  [[ "$output" == *'\033[2J'* ]]
}

@test "log templates mask URLs and long tokens" {
  run bash -c 'printf "%s\n" "GET https://x.example/a?k=abc fetched token QWxhZGRpbjpvcGVuIHNlc2FtZQ12345 ok" | sed -E -f "$1"' _ "$repo_root/.bash.d/lib/sed/log_template.sed"
  [[ "$output" == *URL* ]]
  [[ "$output" == *TOKEN* ]]
  [[ "$output" != *QWxhZ* ]]
}

@test "bq query dry-runs first and passes the cap as --maximum_bytes_billed" {
  run gcl-bq-query "SELECT 1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Estimated scan: 1.0K (cap 10G)"* ]]
  [ "$(grep -c '^bq ' "$CALLS")" -eq 2 ]
  [[ "$(grep '^bq ' "$CALLS" | sed -n 1p)" == *"--dry_run"* ]]
  [[ "$(grep '^bq ' "$CALLS" | sed -n 2p)" == *"--maximum_bytes_billed=10737418240"* ]]
}

@test "bq query over the cap is refused and the real query never runs" {
  STUB_BYTES=20000000000 run gcl-bq-query "SELECT 1"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--max-bytes"* ]]
  [ "$(grep -c '^bq ' "$CALLS")" -eq 1 ]
  [[ "$(grep '^bq ' "$CALLS")" == *"--dry_run"* ]]
}

@test "bq query --dry-run prints the estimate and never runs the query" {
  run gcl-bq-query --dry-run "SELECT 1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Estimated scan"* ]]
  [[ "$output" != *col1* ]]
  [ "$(grep -c '^bq ' "$CALLS")" -eq 1 ]
}

@test "bq query --max-bytes overrides the configured cap and accepts IEC suffixes" {
  GCP_BQ_MAX_BYTES_BILLED=1000 STUB_BYTES=5000 run gcl-bq-query "SELECT 1"
  [ "$status" -eq 1 ]
  GCP_BQ_MAX_BYTES_BILLED=1000 STUB_BYTES=5000 run gcl-bq-query --max-bytes 1M "SELECT 1"
  [ "$status" -eq 0 ]
  grep -q -- '--maximum_bytes_billed=1048576' "$CALLS"
}

@test "bq query honours the configured cap" {
  GCP_BQ_MAX_BYTES_BILLED=2048 STUB_BYTES=4096 run gcl-bq-query "SELECT 1"
  [ "$status" -eq 1 ]
}

@test "bq query rejects an invalid --max-bytes before calling bq" {
  run gcl-bq-query --max-bytes lots "SELECT 1"
  [ "$status" -eq 1 ]
  run ! grep -q '^bq ' "$CALLS" 2> /dev/null
}

@test "bq query with a denied dry run names the missing permission and returns 5" {
  STUB_DENY=1 run gcl-bq-query --dry-run "SELECT 1"
  [ "$status" -eq 5 ]
  [[ "$output" == *bigquery.jobs.create* ]]
}

@test "bq byte-size parser handles plain numbers and suffixes" {
  [ "$(__mt_gcl_parse_bytes 500)" = "500" ]
  [ "$(__mt_gcl_parse_bytes 2K)" = "2048" ]
  [ "$(__mt_gcl_parse_bytes 1G)" = "1073741824" ]
  run __mt_gcl_parse_bytes 5X
  [ "$status" -eq 1 ]
}
