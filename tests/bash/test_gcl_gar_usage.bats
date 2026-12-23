#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-gar-usage in .bash.d/10-infra/49-gcp-gar-usage.sh
# ------------------------------------------
# gcloud and mt-http are stubs that log their arguments and serve fixtures.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  : > "$CALLS"
  REG="us-docker.pkg.dev/proj-a/repo1"
  D1="sha256:$(printf 'a%.0s' {1..64})"
  D2="sha256:$(printf 'b%.0s' {1..64})"
  D3="sha256:$(printf 'c%.0s' {1..64})"
  D4="sha256:$(printf 'd%.0s' {1..64})"
  D5="sha256:$(printf '5%.0s' {1..64})"
  DI="sha256:$(printf 'e%.0s' {1..64})"
  C1="sha256:$(printf '1%.0s' {1..64})"
  C2="sha256:$(printf '2%.0s' {1..64})"
  export REG D1 D2 D3 D4 D5 DI C1 C2

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
project=""
for arg in "$@"; do
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
if [ -n "${STUB_DENY:-}" ] && [[ "$1 $2" == *"$STUB_DENY"* ]] && [ "$project" = "${STUB_DENY_PROJECT:-proj-a}" ]; then
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'x.y.list' denied" >&2
  exit 1
fi
image() {
  printf '{"package":"%s/%s","version":"%s","createTime":"2026-01-0%s","tags":%s,"metadata":{"mediaType":"%s"}}' \
    "$REG" "$1" "$2" "$3" "$4" "${5:-application/vnd.docker.distribution.manifest.v2+json}"
}
revision() {
  printf '{"metadata":{"name":"%s","labels":{"cloud.googleapis.com/location":"%s","serving.knative.dev/service":"%s"}},"spec":{"containers":[{"image":"%s"}]}}' "$1" "$2" "$3" "$4"
}
service() {
  printf '{"metadata":{"name":"%s","labels":{"cloud.googleapis.com/location":"%s"}},"spec":{"template":{"spec":{"containers":[{"image":"gcr.io/other/x"}]}}}}' "$1" "$2"
}
case "$1 $2 $3" in
  "artifacts repositories list")
    if [ "$project" = proj-a ]; then
      echo '[{"name":"projects/proj-a/locations/us/repositories/repo1","format":"DOCKER"},{"name":"projects/proj-a/locations/us/repositories/jars","format":"MAVEN"}]'
    else
      echo '[]'
    fi
    ;;
  "artifacts docker images")
    echo "["
    image app "$D1" 1 '["latest"]'
    echo ,
    image app "$D2" 2 '["v2"]'
    echo ,
    image app "$D3" 3 '[]'
    echo ,
    image app "$D4" 4 '[]'
    echo ,
    image app "$D5" 6 '[]'
    echo ,
    image multi "$DI" 5 '["rel"]' application/vnd.oci.image.index.v1+json
    echo ,
    image multi "$C1" 5 '[]' application/vnd.oci.image.manifest.v1+json
    echo ,
    image multi "$C2" 5 '[]' application/vnd.oci.image.manifest.v1+json
    echo "]"
    ;;
  "run services list")
    if [ "$project" = proj-a ]; then
      echo "[$(service svc us-central1),$(service fn1 us-central1),$(service svc-eu europe-west1)]"
    else
      echo "[$(service svc-b europe-west1)]"
    fi
    ;;
  "run revisions list")
    region=""
    for arg in "$@"; do
      case "$arg" in --region=*) region="${arg#--region=}" ;; esac
    done
    if [ -z "$region" ]; then
      echo "ERROR: (gcloud.run.revisions.list) You must specify a region." >&2
      exit 1
    fi
    case "$project/$region" in
      proj-a/us-central1) echo "[$(revision rev-1 us-central1 svc "$REG/app@$D1"),$(revision fn1-00001 us-central1 fn1 "$REG/app@$D4")]" ;;
      proj-a/europe-west1) echo "[$(revision rev-eu europe-west1 svc-eu "$REG/app@$D5")]" ;;
      proj-b/europe-west1) echo "[$(revision rev-b europe-west1 svc-b "$REG/multi@$DI"),$(revision rev-other europe-west1 svc-b "europe-docker.pkg.dev/other/repo/x@$D3")]" ;;
      *) echo '[]' ;;
    esac
    ;;
  "run jobs list")
    [ "$project" = proj-a ] || { echo '[]'; exit 0; }
    echo "[{\"metadata\":{\"name\":\"job-1\",\"labels\":{\"cloud.googleapis.com/location\":\"us-central1\"}},\"spec\":{\"template\":{\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"image\":\"$REG/app:v2\"}]}}}}}}]"
    ;;
  "functions list --v2")
    [ "$project" = proj-a ] || { echo '[]'; exit 0; }
    echo '[{"name":"projects/proj-a/locations/us-central1/functions/fn1","environment":"GEN_2","serviceConfig":{"service":"projects/proj-a/locations/us-central1/services/fn1"}}]'
    ;;
  "app versions list")
    echo "ERROR: (gcloud.app.versions.list) The project [$project] does not contain an App Engine application." >&2
    exit 1
    ;;
  "auth print-access-token") echo "token-value" ;;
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
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/49-gcp-gar-usage.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-project() { echo "proj-a"; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
  # shellcheck disable=SC2317
  mt-http() {
    echo "mt-http $*" >> "$CALLS"
    if [ -n "${STUB_MANIFEST_FAIL:-}" ]; then
      echo "🚨 HTTP 403" >&2
      return 4
    fi
    echo "{\"manifests\":[{\"digest\":\"$C1\"},{\"digest\":\"$C2\"}]}"
  }
}

row() { grep -F "$1" <<< "$output" | head -1; }

@test "digest, tag-only and function references mark images in use; the rest are unreferenced" {
  run --separate-stderr gcl-gar-usage -p proj-a

  [ "$status" -eq 0 ]
  [[ "$(row "$D1")" == *$'latest\t2026-01-01\tin-use (1 refs, run-revision)\trun-revision:us-central1/rev-1'* ]]
  [[ "$(row "$D2")" == *$'v2\t2026-01-02\tin-use (1 refs, run-job)\trun-job:us-central1/job-1'* ]]
  [[ "$(row "$D4")" == *$'in-use (1 refs, function)\tfunction:us-central1/fn1'* ]]
  [[ "$(row "$D3")" == *$'\tunreferenced\t'* ]]
}

@test "the children of a referenced index are in use, never unreferenced" {
  run --separate-stderr gcl-gar-usage -p proj-a --consumer-project proj-b

  [ "$status" -eq 0 ]
  [[ "$(row "$DI")" == *"in-use (1 refs, run-revision, 1 cross-project)"* ]]
  [[ "$(row "$C1")" == *"in-use (1 refs, run-revision, 1 cross-project, via index)"* ]]
  [[ "$(row "$C2")" == *"via index"* ]]
  grep -q "manifests/$DI" "$CALLS"
}

@test "an index nobody references leaves its children unreferenced and is not fetched" {
  run --separate-stderr gcl-gar-usage -p proj-a

  [[ "$(row "$C1")" == *$'\tunreferenced\t'* ]]
  run -1 grep -q 'mt-http' "$CALLS"
}

@test "references from a project that was not read are not seen" {
  run --separate-stderr gcl-gar-usage -p proj-a

  [[ "$(row "$DI")" == *$'\tunreferenced\t'* ]]
}

@test "a permission denial on one source makes unreferenced images unknown and exits 5" {
  STUB_DENY="functions list" run --separate-stderr gcl-gar-usage -p proj-a

  [ "$status" -eq 5 ]
  [[ "$(row "$D1")" == *"in-use (1 refs, run-revision)"* ]]
  [[ "$(row "$D3")" == *$'\tunknown\t'* ]]
  [[ "$output" != *unreferenced* ]]
  [[ "$stderr" == *"images without a reference are \"unknown\""* ]]
}

@test "a denial in a consumer project also makes unreferenced images unknown" {
  STUB_DENY="run jobs" STUB_DENY_PROJECT=proj-b run --separate-stderr gcl-gar-usage -p proj-a --consumer-project proj-b

  [ "$status" -eq 5 ]
  [[ "$(row "$D3")" == *$'\tunknown\t'* ]]
}

@test "an unreadable index manifest makes unreferenced images unknown" {
  STUB_MANIFEST_FAIL=1 run --separate-stderr gcl-gar-usage -p proj-a --consumer-project proj-b

  [ "$status" -ne 0 ]
  [[ "$(row "$C1")" == *$'\tunknown\t'* ]]
  [[ "$(row "$D1")" == *"in-use"* ]]
}

@test "--unused-only prints only unreferenced images" {
  run --separate-stderr gcl-gar-usage -p proj-a --unused-only

  [ "$status" -eq 0 ]
  [[ "$output" == *"$D3"* ]]
  [[ "$output" != *"$D1"* ]]
  [[ "$output" != *"in-use"* ]]
}

@test "--unused-only prints nothing when a source could not be read" {
  STUB_DENY="functions list" run --separate-stderr gcl-gar-usage -p proj-a --unused-only

  [ "$status" -eq 5 ]
  [ -z "$output" ]
  [[ "$stderr" == *"not unreferenced"* ]]
}

@test "--json prints the rows as objects" {
  run --separate-stderr gcl-gar-usage -p proj-a --json

  [ "$(jq -r --arg d "$D1" '.[] | select(.digest == $d) | .status' <<< "$output")" = "in-use" ]
  [ "$(jq -r --arg d "$D3" '.[] | select(.digest == $d) | .status' <<< "$output")" = "unreferenced" ]
  [ "$(jq -r --arg d "$D1" '.[] | select(.digest == $d) | .users[0]' <<< "$output")" = "run-revision:us-central1/rev-1" ]
}

@test "a project without an App Engine application is not a failed read" {
  run --separate-stderr gcl-gar-usage -p proj-a

  [ "$status" -eq 0 ]
  grep -q 'app versions list --project=proj-a --billing-project=proj-a' "$CALLS"
}

@test "only Docker repositories are listed and nothing is ever deleted" {
  run --separate-stderr gcl-gar-usage -p proj-a --consumer-project proj-b

  grep -q "images list us-docker.pkg.dev/proj-a/repo1" "$CALLS"
  run -1 grep -q 'jars' "$CALLS"
  run -1 grep -qiE 'delete|remove|--clean' "$CALLS"
}

@test "--all-projects with no projects listed is a failure, not an empty all-clear" {
  run --separate-stderr gcl-gar-usage --all-projects

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No projects were listed"* ]]
}

@test "bad usage makes no gcloud call" {
  run gcl-gar-usage -p 'bad project!'
  [ "$status" -eq 1 ]
  run gcl-gar-usage --all-projects -p proj-a
  [ "$status" -eq 1 ]
  run gcl-gar-usage --consumer-project
  [ "$status" -eq 1 ]
  run gcl-gar-usage stray
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}

@test "revisions are read per region taken from the services, always with an explicit region" {
  run --separate-stderr gcl-gar-usage -p proj-a

  [ "$status" -eq 0 ]
  [[ "$(row "$D5")" == *"in-use (1 refs, run-revision)"* ]]
  grep -q 'run revisions list --project=proj-a --region=us-central1' "$CALLS"
  grep -q 'run revisions list --project=proj-a --region=europe-west1' "$CALLS"
  if grep 'run revisions list' "$CALLS" | grep -qv -- '--region='; then false; fi
}

@test "a revision region that cannot be read makes unreferenced images unknown" {
  STUB_DENY="run revisions" run --separate-stderr gcl-gar-usage -p proj-a

  [ "$status" -eq 5 ]
  [[ "$(row "$D3")" == *$'\tunknown\t'* ]]
}

@test "a registry host outside pkg.dev gets no manifest request and no token" {
  __mt_gcl_gar_join() { printf '%s\t%s\n' "evil.example.com/proj-a/repo1/multi" "$D1"; }
  work="$BATS_TEST_TMPDIR/work"
  mkdir -p "$work"
  run __mt_gcl_gar_index_children "$work" "$work/edges.jsonl"

  [ "$status" -eq 1 ]
  run -1 grep -q 'mt-http' "$CALLS"
}
