#!/usr/bin/env bats
# ------------------------------------------
# Bats: disabled-API handling and the billing quota project in
# __mt_gcl_read_filtered (.bash.d/10-infra/33-gcp-read-only.sh)
# ------------------------------------------
# gcloud is a stub whose "widgets list" fails with a disabled-API error naming
# $STUB_NAMED_PROJECT in its activation URL; "config get-value" serves $STUB_CONFIG_QUOTA.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "config get-value") echo "${STUB_CONFIG_QUOTA:-}"; exit 0 ;;
  "widgets list")
    echo "ERROR: (gcloud.widgets.list) API [widgets.googleapis.com] not enabled on project [${STUB_NAMED_PROJECT}]. Enable it by visiting https://console.developers.google.com/apis/api/widgets.googleapis.com/overview?project=${STUB_NAMED_PROJECT} then retry." >&2
    exit 1
    ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/gcloud"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  unset CLOUDSDK_BILLING_QUOTA_PROJECT
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
}

@test "an API disabled in the target project is a skip with exit 0" {
  STUB_NAMED_PROJECT=target run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped listing widgets"* ]]
}

@test "an API disabled in the quota project from the environment is a failure naming both projects and the workaround" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"quota project quotap"* && "$stderr" == *"target could not be read"* ]]
  [[ "$stderr" == *"CLOUDSDK_BILLING_QUOTA_PROJECT=CURRENT_PROJECT"* ]]
  [[ "$stderr" != *"Skipped"* ]]
}

@test "the quota project is also read from gcloud config" {
  STUB_CONFIG_QUOTA=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"quota project quotap"* ]]
}

@test "CURRENT_PROJECT as the quota project is not a quota project" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=CURRENT_PROJECT STUB_NAMED_PROJECT=other run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped"* ]]
}

@test "the failure names the API that is disabled" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [[ "$stderr" == *"widgets.googleapis.com is disabled in the quota project quotap"* ]]
}

@test "a read with no project at all and an error naming the quota project is a failure" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"widgets.googleapis.com is disabled in the quota project quotap, so the data could not be read"* ]]
  [[ "$stderr" != *"Skipped"* ]]
}

@test "--project <p> as two arguments is the target, for a skip and for a quota failure" {
  STUB_NAMED_PROJECT=target run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project target
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped"* ]]

  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project target
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"so target could not be read"* ]]
}

@test "CLOUDSDK_CORE_PROJECT is the target when no flag is given" {
  CLOUDSDK_CORE_PROJECT=quotap CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped"* ]]

  CLOUDSDK_CORE_PROJECT=target CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=quotap run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list
  [ "$status" -eq 1 ]
}

@test "an API named for a project that is neither the target nor the quota project is still a skip" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap STUB_NAMED_PROJECT=third run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped"* ]]
}

@test "the target being the quota project is a skip, since the API really is disabled there" {
  CLOUDSDK_BILLING_QUOTA_PROJECT=target STUB_NAMED_PROJECT=target run --separate-stderr __mt_gcl_read_filtered "listing widgets" -c . -- widgets list --project=target

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Skipped"* ]]
}

@test "the check returns 0, 1 or 2 for a skip, an unrelated error and a quota-project error" {
  run __mt_gcl_api_disabled_in_target target "Enable it by visiting https://console.cloud.google.com/apis/api/x/overview?project=target"
  [ "$status" -eq 0 ]
  run __mt_gcl_api_disabled_in_target target "PERMISSION_DENIED"
  [ "$status" -eq 1 ]
  CLOUDSDK_BILLING_QUOTA_PROJECT=quotap run __mt_gcl_api_disabled_in_target target "Enable it by visiting https://console.cloud.google.com/apis/api/x/overview?project=quotap"
  [ "$status" -eq 2 ]
}
