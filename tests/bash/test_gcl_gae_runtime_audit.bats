#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-gae-runtime-audit in .bash.d/10-infra/54-gcp-gae-runtime-audit.sh
# ------------------------------------------
# gcloud is a stub that logs its argv. pa has App Engine with mixed runtimes and versions, pb has no
# App Engine app, pc denies reads, pd has the App Engine API disabled, pe denies only the versions list.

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
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
denied() { echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'appengine.applications.get' denied" >&2; exit 1; }
version() {
  printf '{"environment":"standard","id":"%s","last_deployed_time":{"datetime":"x"},"project":"%s","service":"%s","traffic_split":%s,"version":{"id":"%s","runtime":"%s","servingStatus":"%s","createTime":"%s","env":"standard","envVariables":{"SECRET":"VALUE"}}}' "$1" "$project" "$2" "$3" "$1" "$4" "$5" "$6"
}
case "$1 $2 $3" in
  "app describe "*)
    case "$project" in
      pb) echo "ERROR: (gcloud.app.describe) NOT_FOUND: The Application does not exist." >&2; exit 1 ;;
      pc) denied ;;
      pd) echo "ERROR: (gcloud) API [appengine.googleapis.com] not enabled. Enable it by visiting https://console.developers.google.com/apis/api/appengine.googleapis.com/overview?project=pd" >&2; exit 1 ;;
      *) echo "$project" ;;
    esac
    ;;
  "app versions list")
    [ "$project" != pe ] || denied
    echo "[$(version v1 default 0.0 python37 SERVING 2020-01-01T00:00:00Z),$(version v2 default 1.0 python312 SERVING 2099-01-01T00:00:00Z),$(version v3 api 0.0 python311 STOPPED 2020-06-01T00:00:00Z),$(version v4 web 0.5 python39 SERVING 2024-01-01T00:00:00.123Z),$(version v5 flex 1.0 custom SERVING 2099-01-01T00:00:00Z)]"
    ;;
  "app runtimes list")
    echo '[{"name":"python37","stage":"END_OF_SUPPORT","environment":"STANDARD"},{"name":"python39","stage":"DEPRECATED","environment":"STANDARD"},{"name":"python311","stage":"GA","environment":"STANDARD"},{"name":"python312","stage":"GA","environment":"STANDARD"}]'
    ;;
  "auth print-access-token"*) echo "token" ;;
  "projects list"*) echo '[{"projectId":"pa"},{"projectId":"pb"}]' ;;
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
  source "$repo_root/.bash.d/10-infra/54-gcp-gae-runtime-audit.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "pa"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
}

row() { grep -F "$1" <<< "$output" | head -1; }

@test "mixed runtimes and versions: stage, traffic, age and flags per version" {
  run --separate-stderr gcl-gae-runtime-audit -p pa

  [ "$status" -eq 0 ]
  [[ "$(row v1)" == $'pa\tok\tdefault\tv1\tpython37\tEND_OF_SUPPORT\tstandard\tSERVING\t0%\t2020-01-01T00:00:00Z\t'[0-9]*$'\tUNSUPPORTED,STALE' ]]
  [[ "$(row v2)" == $'pa\tok\tdefault\tv2\tpython312\tGA\tstandard\tSERVING\t100%\t2099-01-01T00:00:00Z\t0\t-' ]]
  [[ "$(row v3)" == *$'\tpython311\tGA\t'*$'\tSTOPPED\t'*$'\t-' ]]
  [[ "$(row v4)" == *$'\tpython39\tDEPRECATED\t'*$'\tDEPRECATED,STALE' ]]
  [[ "$(row v5)" == *$'\tcustom\tunknown\t'*$'\tUNKNOWN-RUNTIME' ]]
}

@test "a stopped old version is not STALE, and --stale-days moves the threshold" {
  run --separate-stderr gcl-gae-runtime-audit -p pa --stale-days 3650

  [[ "$(row v1)" == *$'\tUNSUPPORTED' ]]
  [[ "$(row v4)" == *$'\tDEPRECATED' ]]
}

@test "a project with no App Engine app shows its own state and exits 0" {
  run --separate-stderr gcl-gae-runtime-audit -p pb

  [ "$status" -eq 0 ]
  [[ "$output" == $'pb\tno-app-engine\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-' ]]
  run -1 grep -q 'app versions list' "$CALLS"
}

@test "a project whose API is not enabled is also no-app-engine" {
  run --separate-stderr gcl-gae-runtime-audit -p pd

  [ "$status" -eq 0 ]
  [[ "$output" == pd$'\t'no-app-engine$'\t'* ]]
}

@test "a denied read shows state denied, the other projects still print, and the exit is 5" {
  run --separate-stderr gcl-gae-runtime-audit -p pa -p pc

  [ "$status" -eq 5 ]
  [[ "$(row v2)" == *python312* ]]
  [[ "$(row pc)" == pc$'\t'denied$'\t'* ]]
  [[ "$stderr" == *"Permission denied"* ]]
}

@test "a denied versions list on an existing app is denied too, not an error that hides the rest" {
  run --separate-stderr gcl-gae-runtime-audit -p pe -p pa

  [ "$status" -eq 5 ]
  [[ "$(row pe)" == pe$'\t'denied$'\t'* ]]
  [[ "$output" == *python312* ]]
}

@test "mixed projects print every state together" {
  run --separate-stderr gcl-gae-runtime-audit -p pa -p pb -p pc

  [ "$status" -eq 5 ]
  [[ "$output" == *$'pa\tok'* && "$output" == *$'pb\tno-app-engine'* && "$output" == *$'pc\tdenied'* ]]
}

@test "--json prints objects with the state and flags" {
  run --separate-stderr gcl-gae-runtime-audit -p pa -p pb --json

  [ "$(jq -r '.[] | select(.version == "v1") | .flags | join(",")' <<< "$output")" = "UNSUPPORTED,STALE" ]
  [ "$(jq -r '.[] | select(.project == "pb") | .state' <<< "$output")" = "no-app-engine" ]
}

@test "environment variables in the version resource never reach the output" {
  run --separate-stderr gcl-gae-runtime-audit -p pa --json

  [[ "$output$stderr" != *VALUE* && "$output$stderr" != *SECRET* ]]
}

@test "--all-projects reads every listed project" {
  run --separate-stderr gcl-gae-runtime-audit --all-projects

  [[ "$output" == *$'pa\tok'* && "$output" == *$'pb\tno-app-engine'* ]]
}

@test "nothing but reads is called" {
  run --separate-stderr gcl-gae-runtime-audit -p pa
  run -1 grep -qE ' (delete|stop|start|deploy|migrate|set-traffic|update|create) ' "$CALLS"
}

@test "bad usage makes no call" {
  run gcl-gae-runtime-audit --stale-days 0
  [ "$status" -eq 1 ]
  run gcl-gae-runtime-audit --stale-days abc
  [ "$status" -eq 1 ]
  run gcl-gae-runtime-audit --stale-days
  [ "$status" -eq 1 ]
  run gcl-gae-runtime-audit -p 'bad project!'
  [ "$status" -eq 1 ]
  run gcl-gae-runtime-audit --all-projects -p pa
  [ "$status" -eq 1 ]
  run gcl-gae-runtime-audit stray
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}
