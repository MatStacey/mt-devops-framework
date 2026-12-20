#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-get in .bash.d/10-infra/30-gcp-config.sh
# ------------------------------------------
# A fake HOME holds the gcloud configuration; no gcloud is run.

# shellcheck disable=SC2030,SC2031,SC2034,SC2154  # per-test exports; prompt globals
setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  gcloud_dir="$HOME/.config/gcloud"
  mkdir -p "$gcloud_dir/configurations"
  unset CLOUDSDK_CONFIG CLOUDSDK_ACTIVE_CONFIG_NAME CLOUDSDK_CORE_PROJECT CLOUDSDK_CORE_ACCOUNT \
    CLOUDSDK_COMPUTE_REGION CLOUDSDK_COMPUTE_ZONE
  printf 'default' > "$gcloud_dir/active_config"
  printf '[core]\naccount = me@example.test\nproject = file-proj\n\n[compute]\nregion = europe-west1\nzone = europe-west1-b\n' \
    > "$gcloud_dir/configurations/config_default"
  printf '[core]\nproject = other-proj\n' > "$gcloud_dir/configurations/config_other"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/30-gcp-config.sh"
}

@test "with no variables set, the active configuration's values are read" {
  [ "$(gcl-get project)" = "file-proj" ]
  [ "$(gcl-get user)" = "me@example.test" ]
  [ "$(gcl-get region)" = "europe-west1" ]
  [ "$(gcl-get zone)" = "europe-west1-b" ]
  [ "$(gcl-get-project)" = "file-proj" ]
}

@test "CLOUDSDK_<SECTION>_<KEY> variables win over the file" {
  export CLOUDSDK_CORE_PROJECT=env-proj CLOUDSDK_CORE_ACCOUNT=env@example.test
  export CLOUDSDK_COMPUTE_REGION=us-east1 CLOUDSDK_COMPUTE_ZONE=us-east1-c

  [ "$(gcl-get-project)" = "env-proj" ]
  [ "$(gcl-get user)" = "env@example.test" ]
  [ "$(gcl-get region)" = "us-east1" ]
  [ "$(gcl-get zone)" = "us-east1-c" ]
}

@test "a set but empty variable hides the file's value, as in gcloud" {
  export CLOUDSDK_CORE_PROJECT=
  run gcl-get-project

  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "the prompt shows the project and account gcloud would use" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/01-ui/10-prompt.sh"
  CB_GREEN="G" CB_YELLOW="Y" CB_RED="R"
  __prompt_gcp_info
  [ "$__prompt_gcp_proj" = "file-proj" ]
  [ "$__prompt_gcp_color" = "Y" ]

  export CLOUDSDK_CORE_PROJECT=web-prod CLOUDSDK_CORE_ACCOUNT=env@example.test
  touch "$gcloud_dir/application_default_credentials.json"
  __prompt_gcp_info
  [ "$__prompt_gcp_proj" = "web-prod" ]
  [ "$__prompt_gcp_acct" = "env@example.test" ]
  [ "$__prompt_gcp_color" = "G" ]
  __prompt_is_prod_project "$__prompt_gcp_proj"
}

@test "the prompt reads CLOUDSDK_CONFIG, and falls back to the file when gcl-get is not loaded" {
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/01-ui/10-prompt.sh"
  mkdir -p "$BATS_TEST_TMPDIR/alt/configurations"
  printf '[core]\nproject = alt-proj\naccount = alt@example.test\n' > "$BATS_TEST_TMPDIR/alt/configurations/config_default"
  touch "$BATS_TEST_TMPDIR/alt/application_default_credentials.json"
  CB_GREEN="G" CB_YELLOW="Y" CB_RED="R"
  export CLOUDSDK_CONFIG="$BATS_TEST_TMPDIR/alt"
  __prompt_gcp_info
  [ "$__prompt_gcp_proj" = "alt-proj" ]
  [ "$__prompt_gcp_color" = "G" ]

  unset -f __get_gcp_config_val
  __prompt_gcp_proj="" __prompt_gcp_acct=""
  __prompt_gcp_info
  [ "$__prompt_gcp_proj" = "alt-proj" ]
  [ "$__prompt_gcp_acct" = "alt@example.test" ]
}

@test "CLOUDSDK_ACTIVE_CONFIG_NAME picks the configuration, over active_config" {
  export CLOUDSDK_ACTIVE_CONFIG_NAME=other
  [ "$(gcl-get-project)" = "other-proj" ]
}

@test "CLOUDSDK_CONFIG picks the directory" {
  mkdir -p "$BATS_TEST_TMPDIR/alt/configurations"
  printf '[core]\nproject = alt-proj\n' > "$BATS_TEST_TMPDIR/alt/configurations/config_default"
  export CLOUDSDK_CONFIG="$BATS_TEST_TMPDIR/alt"

  [ "$(gcl-get-project)" = "alt-proj" ]
}

@test "a key under another section, or before any section, is ignored" {
  printf 'project = bare-proj\n[compute]\nproject = wrong-proj\n[core]\naccount = me@example.test\n' \
    > "$gcloud_dir/configurations/config_default"

  run gcl-get-project
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "values are trimmed, and a missing configuration gives nothing" {
  printf '  [core]\n  project   =   spaced-proj  \n' > "$gcloud_dir/configurations/config_default"
  [ "$(gcl-get-project)" = "spaced-proj" ]

  rm "$gcloud_dir/configurations/config_default"
  run gcl-get-project
  [ "$status" -eq 1 ]
}

@test "an unknown property is a usage error" {
  run gcl-get nope
  [ "$status" -eq 1 ]
}
