#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-credential-audit in .bash.d/10-infra/53-gcp-credential-audit.sh
# ------------------------------------------
# gcloud and mt-http are stubs that log their argv. pa has SA keys with and without auth events,
# a disabled SA and two API keys; pb has Monitoring denied; pc has an API key and no apikey:
# credential series at all.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls" HTTP_LOG="$BATS_TEST_TMPDIR/http.log"
  : > "$CALLS"
  : > "$HTTP_LOG"

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
project=""
for arg in "$@"; do
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
key() { printf '{"name":"projects/%s/serviceAccounts/%s/keys/%s","validAfterTime":"%s","validBeforeTime":"9999-12-31T23:59:59Z","keyType":"USER_MANAGED","privateKeyData":"SECRET-KEY-MATERIAL"}' "$project" "$1" "$2" "$3"; }
case "$1 $2 $3" in
  "iam service-accounts list")
    [ "$project" != pd ] || { echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'iam.serviceAccounts.list' denied" >&2; exit 1; }
    case "$project" in
      pa) echo '[{"email":"app@pa.iam","disabled":false},{"email":"old@pa.iam","disabled":true}]' ;;
      pb) echo '[{"email":"app@pb.iam","disabled":false}]' ;;
      *) echo '[]' ;;
    esac
    ;;
  "iam service-accounts keys")
    case "$*" in
      *--iam-account=app@pa.iam*) echo "[$(key app@pa.iam KEY1 2024-01-01T00:00:00Z),$(key app@pa.iam KEY2 2024-02-01T00:00:00Z),$(key app@pa.iam KEYNEW "${STUB_NEW_KEY_DATE:-2024-03-01T00:00:00Z}")]" ;;
      *--iam-account=app@pb.iam*) echo "[$(key app@pb.iam KEYB 2024-01-01T00:00:00Z)]" ;;
      *--iam-account=old@pa.iam*) echo "[$(key old@pa.iam KEY3 2023-01-01T00:00:00Z)]" ;;
    esac
    ;;
  "services api-keys list")
    case "$project" in
      pa) echo '[{"name":"projects/1/locations/global/keys/U1","uid":"U1","displayName":"web","createTime":"2024-01-01T00:00:00.123456Z","keyString":"AIza-SECRET","restrictions":{"apiTargets":[{"service":"maps.googleapis.com"}],"browserKeyRestrictions":{"allowedReferrers":["a.test/*","b.test/*"]}}},{"name":"projects/1/locations/global/keys/U2","uid":"U2","displayName":"legacy","createTime":"2024-01-01T00:00:00Z","keyString":"AIza-SECRET2"},{"name":"projects/1/locations/global/keys/U3","uid":"U3","displayName":"gone","createTime":"2024-01-01T00:00:00Z","deleteTime":"2025-01-01T00:00:00Z"}]' ;;
      pc) echo '[{"name":"projects/3/locations/global/keys/U9","uid":"U9","displayName":"solo","createTime":"2024-01-01T00:00:00Z"}]' ;;
      *) echo '[]' ;;
    esac
    ;;
  "auth print-access-token"*) echo "token" ;;
  "projects list"*) echo '[{"projectId":"pa"},{"projectId":"pc"}]' ;;
  *) echo '[]' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/34-gcp-observability.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/53-gcp-credential-audit.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "pa"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
  # shellcheck disable=SC2317
  mt-http() {
    local joined="$*"
    echo "$joined" >> "$HTTP_LOG"
    if [[ "$joined" == *"projects/pb/"* ]]; then
      echo "HTTP 403: Permission monitoring.timeSeries.list denied" >&2
      return 4
    fi
    case "$joined" in
      *authn_events_count*)
        [[ "$joined" == *"projects/pa/"* ]] || {
          echo '{}'
          return 0
        }
        echo '{"timeSeries":[{"metric":{"labels":{"key_id":"KEY1"}},"points":[{"interval":{"endTime":"2026-12-20T00:00:00Z"},"value":{"int64Value":"0"}},{"interval":{"endTime":"2026-12-18T00:00:00Z"},"value":{"int64Value":"4"}}]}]}'
        ;;
      *request_count*)
        [[ "$joined" == *"projects/pa/"* ]] || {
          echo '{}'
          return 0
        }
        echo '{"timeSeries":[{"metric":{"labels":{"response_code":"200"}},"resource":{"labels":{"credential_id":"apikey:U1"}},"points":[{"interval":{"endTime":"2026-12-19T00:00:00Z"},"value":{"int64Value":"9"}}]},{"metric":{"labels":{"credential_id":"apikey:U2"}},"resource":{"labels":{}},"points":[{"interval":{"endTime":"2026-12-19T00:00:00Z"},"value":{"int64Value":"5"}}]}]}'
        ;;
    esac
  }
}

row() { grep -F "$1" <<< "$output" | head -1; }

@test "a key with auth events is used and shows its last seen day, one with none is unused" {
  run --separate-stderr gcl-credential-audit -p pa --days 30

  [ "$status" -eq 0 ]
  [[ "$(row KEY1)" == $'pa\tsa_key\tapp@pa.iam\tKEY1\t2024-01-01T00:00:00Z\t9999-12-31T23:59:59Z\t-\t-\tused (2026-12-18)' ]]
  [[ "$(row KEY2)" == *$'\tunused 30d' ]]
}

@test "a key younger than the window is unused for its age, and a disabled account is shown" {
  STUB_NEW_KEY_DATE=$(__mt_gcl_rfc3339 $(($(date +%s) - 5 * 86400))) run --separate-stderr gcl-credential-audit -p pa --days 30

  [[ "$(row KEYNEW)" == *$'\tunused 5d' ]]
  [[ "$(row KEY3)" == *$'\tsa-disabled\t-\tunused 30d' ]]
}

@test "a --days beyond Monitoring retention says unused within the retention window" {
  run --separate-stderr gcl-credential-audit -p pa

  [[ "$(row KEY2)" == *$'\tunused 42d (retention window)' ]]
  [[ "$stderr" == *"retention window"* ]]
  [[ "$(grep -c 'interval.startTime' "$HTTP_LOG")" -ge 2 ]]
}

@test "a project with Monitoring denied gives unknown, the others still print and the exit is 5" {
  run --separate-stderr gcl-credential-audit -p pa -p pb --days 30

  [ "$status" -eq 5 ]
  [[ "$(row KEY1)" == *"used (2026-12-18)" ]]
  [[ "$(row KEYB)" == *$'\tunknown' ]]
  [[ "$stderr" == *"Permission denied"* ]]
}

@test "an unreadable inventory leaves that project out but the exit is 5 and the others print" {
  run --separate-stderr gcl-credential-audit -p pd -p pa --days 30

  [ "$status" -eq 5 ]
  [[ "$output" == *KEY1* ]]
}

@test "a denied Monitoring read makes that project's credentials unknown" {
  run --separate-stderr gcl-credential-audit -p pb --days 30
  [ "$status" -eq 5 ]
  [[ "$(row KEYB)" == $'pb\tsa_key\tapp@pb.iam\tKEYB\t2024-01-01T00:00:00Z\t9999-12-31T23:59:59Z\t-\t-\tunknown' ]]
}

@test "an API key with series is used; with none in a project that has apikey series it is unused" {
  run --separate-stderr gcl-credential-audit -p pa --days 30

  [[ "$(row U1)" == $'pa\tapi_key\tweb\tU1\t2024-01-01T00:00:00.123456Z\t-\t-\tapis=1,referrers=2\tused (2026-12-19)' ]]
  [[ "$(row U2)" == *$'\tunrestricted\tunused 30d' ]]
  [[ "$output" != *$'\tgone\t'* ]]
}

@test "API key usage is read from consumed_api grouped by the resource label, and a metric-label-only series does not count" {
  run --separate-stderr gcl-credential-audit -p pa --days 30

  grep -q 'resource.type="consumed_api"' "$HTTP_LOG"
  grep -q 'groupByFields=resource.labels.credential_id' "$HTTP_LOG"
  [[ "$(row U2)" == *$'\tunused 30d' ]]
}

@test "an API key in a project with no apikey credential series at all is unknown, never unused" {
  run --separate-stderr gcl-credential-audit -p pc --days 30

  [ "$status" -eq 0 ]
  [[ "$(row U9)" == *$'\tunknown' ]]
}

@test "key material and API key strings never reach the output or the work files" {
  run --separate-stderr gcl-credential-audit -p pa -p pc --days 30 --json

  [[ "$output$stderr" != *SECRET-KEY-MATERIAL* && "$output$stderr" != *AIza-SECRET* ]]
  [ "$(jq 'length' <<< "$output")" -eq 7 ]
  [ "$(jq -r '.[] | select(.id == "U1") | .status' <<< "$output")" = "used (2026-12-19)" ]
}

@test "service account keys are listed user-managed only, and nothing is changed" {
  run --separate-stderr gcl-credential-audit -p pa --days 30

  [ "$(grep -c -- '--managed-by=user' "$CALLS")" -eq 2 ]
  run -1 grep -qE ' (delete|disable|enable|create|update|patch) ' "$CALLS"
  run -1 grep -qiE 'POST|DELETE|PATCH' "$HTTP_LOG"
}

@test "--all-projects reads every listed project" {
  run --separate-stderr gcl-credential-audit --all-projects --days 30

  [[ "$output" == *KEY1* && "$output" == *U9* ]]
}

@test "bad usage makes no call" {
  run gcl-credential-audit --days 0
  [ "$status" -eq 1 ]
  run gcl-credential-audit --days abc
  [ "$status" -eq 1 ]
  run gcl-credential-audit --days
  [ "$status" -eq 1 ]
  run gcl-credential-audit -p 'bad project!'
  [ "$status" -eq 1 ]
  run gcl-credential-audit --all-projects -p pa
  [ "$status" -eq 1 ]
  run gcl-credential-audit stray
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
  [ ! -s "$HTTP_LOG" ]
}
