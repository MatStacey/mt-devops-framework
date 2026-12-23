#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-image-lineage in .bash.d/10-infra/52-gcp-image-lineage.sh
# ------------------------------------------
# gcloud is a stub that logs its argv and serves three projects: pa (a canary MIG,
# a drifted VM, a standalone public-image VM and a snapshot-based VM), pb (an image
# from a project the caller can't read) and pc (a reused image and a deleted one).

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
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
denied() {
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'compute.images.get' denied" >&2
  exit 1
}
base="https://www.googleapis.com/compute/v1"
vm() {
  printf '{"name":"%s","zone":"%s/projects/%s/zones/us-central1-a","disks":[{"boot":true,"source":"%s/projects/%s/zones/us-central1-a/disks/%s"}],"metadata":{"items":[{"key":"startup-script","value":"SECRET-TOKEN"}%s]}}' "$1" "$base" "$2" "$base" "$2" "$1" "${3:+,$3}"
}
mig_meta() { printf '{"key":"created-by","value":"projects/111/zones/us-central1-a/instanceGroupManagers/mig-web"},{"key":"instance-template","value":"projects/111/global/instanceTemplates/%s"}' "$1"; }
disk() {
  if [ -n "${3:-}" ]; then
    printf '{"name":"%s","selfLink":"%s/projects/%s/zones/us-central1-a/disks/%s","sourceImage":"%s"}' "$1" "$base" "$2" "$1" "$3"
  else
    printf '{"name":"%s","selfLink":"%s/projects/%s/zones/us-central1-a/disks/%s","sourceSnapshot":"%s/projects/%s/global/snapshots/s1"}' "$1" "$base" "$2" "$1" "$base" "$2"
  fi
}
template() { printf '{"name":"%s","properties":{"disks":[{"boot":true,"initializeParams":{"sourceImage":"%s"}}]}}' "$1" "$2"; }
image() { printf '{"name":"%s","family":"%s","creationTimestamp":"%s","selfLink":"%s/projects/%s/global/images/%s"%s}' "$1" "$2" "$3" "$base" "$4" "$1" "${5:-}"; }
case "$1 $2 $3" in
  "compute instances list")
    case "$project" in
      pa) echo "[$(vm vm-ok pa "$(mig_meta tpl-b)"),$(vm vm-canary pa "$(mig_meta tpl-canary)"),$(vm vm-drifted pa "$(mig_meta tpl-a)"),$(vm vm-public pa),$(vm vm-snap pa)]" ;;
      pb) echo "[$(vm vm-xp pb)]" ;;
      pc) echo "[$(vm vm-reuse pc),$(vm vm-gone pc)]" ;;
      *) echo '[]' ;;
    esac
    ;;
  "compute disks list")
    [ "$project" != "${STUB_DENY_DISKS:-}" ] || denied
    case "$project" in
      pa) echo "[$(disk vm-ok pa $base/projects/pa/global/images/image-b),$(disk vm-canary pa $base/projects/pa/global/images/image-c),$(disk vm-drifted pa $base/projects/pa/global/images/image-a),$(disk vm-public pa $base/projects/debian-cloud/global/images/debian-12-v1),$(disk vm-snap pa)]" ;;
      pb) echo "[$(disk vm-xp pb $base/projects/shared-images/global/images/shared-1)]" ;;
      pc) echo "[$(disk vm-reuse pc $base/projects/pa/global/images/image-b),$(disk vm-gone pc projects/pc/global/images/image-gone)]" ;;
      *) echo '[]' ;;
    esac
    ;;
  "compute instance-templates list")
    case "$project" in
      pa) echo "[$(template tpl-a $base/projects/pa/global/images/image-a),$(template tpl-b $base/projects/pa/global/images/image-b),$(template tpl-canary $base/projects/pa/global/images/image-c),$(template tpl-fam projects/debian-cloud/global/images/family/debian-12),$(template tpl-pinned $base/projects/debian-cloud/global/images/debian-12-v1)]" ;;
      pb) echo "[$(template tpl-xp $base/projects/shared-images/global/images/shared-1)]" ;;
      *) echo '[]' ;;
    esac
    ;;
  "compute instance-groups managed")
    if [ "$project" = pa ]; then
      echo "[{\"name\":\"mig-web\",\"zone\":\"$base/projects/pa/zones/us-central1-a\",\"versions\":[{\"instanceTemplate\":\"$base/projects/pa/global/instanceTemplates/tpl-b\"},{\"instanceTemplate\":\"$base/projects/pa/global/instanceTemplates/tpl-canary\"}]}]"
    else
      echo '[]'
    fi
    ;;
  "compute images describe")
    [ "$project" != shared-images ] || denied
    case "$project/$4" in
      pa/image-a) image image-a fam-x 2020-01-01T00:00:00.000-08:00 pa ;;
      pa/image-b) image image-b fam-x 2021-06-01T00:00:00.000-08:00 pa ;;
      pa/image-c) image image-c fam-x 2022-03-01T00:00:00.000-08:00 pa ',"deprecated":{"state":"DEPRECATED"}' ;;
      debian-cloud/debian-12-v1) image debian-12-v1 debian-12 2023-05-01T00:00:00.000-07:00 debian-cloud ;;
      *) echo "ERROR: (gcloud) The resource 'projects/$project/global/images/$4' was not found" >&2; exit 1 ;;
    esac
    ;;
  "compute images describe-from-family")
    if [ "$4" = fam-x ]; then image image-c fam-x 2022-03-01T00:00:00.000-08:00 pa ',"deprecated":{"state":"DEPRECATED"}'; else image debian-12-v2 debian-12 2024-02-01T00:00:00.000-08:00 debian-cloud; fi
    ;;
  "auth print-access-token") echo "token" ;;
  "projects list"*) echo '[{"projectId":"pa"},{"projectId":"pc"}]' ;;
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
  source "$repo_root/.bash.d/10-infra/36-gcp-network.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/52-gcp-image-lineage.sh"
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

@test "a canary MIG's two template versions are both current, so only the VM on neither is drifted" {
  run --separate-stderr gcl-image-lineage -p pa

  [ "$status" -eq 0 ]
  [[ "$(row vm-ok)" == $'pa\tvm\tus-central1-a\tvm-ok\tmig-web\ttpl-b\timage-b\tfam-x\tpa\t'* ]]
  [[ "$(row vm-ok)" != *DRIFT* ]]
  [[ "$(row vm-canary)" != *DRIFT* ]]
  [[ "$(row vm-drifted)" == *$'\tmig-web\ttpl-a\timage-a\t'*$'\tDRIFT' ]]
}

@test "a deprecated image is flagged on its VM and template rows" {
  run --separate-stderr gcl-image-lineage -p pa

  [[ "$(row vm-canary)" == *$'\tdeprecated\tDEPRECATED' ]]
  [[ "$(row tpl-canary)" == *$'\tdeprecated\tDEPRECATED' ]]
}

@test "--before flags only the images created before it" {
  run --separate-stderr gcl-image-lineage -p pa --before 2021-01-01

  [[ "$(row vm-drifted)" == *BEFORE* ]]
  [[ "$(row vm-ok)" != *BEFORE* ]]
  [[ "$(row tpl-a)" == *BEFORE* ]]
}

@test "a standalone VM on a public image resolves its creation date" {
  run --separate-stderr gcl-image-lineage -p pa

  [[ "$(row vm-public)" == $'pa\tvm\tus-central1-a\tvm-public\t-\t-\tdebian-12-v1\tdebian-12\tdebian-cloud\t'[0-9]*$'\tactive\t-' ]]
}

@test "a template pinned to an image with a newer one in its family is flagged, a family reference is not" {
  run --separate-stderr gcl-image-lineage -p pa

  [[ "$(row tpl-pinned)" == *NEWER_IN_FAMILY ]]
  [[ "$(row tpl-fam)" == *$'\tdebian-12-v2\tdebian-12\tdebian-cloud\t'*$'\tactive\t-' ]]
}

@test "an image used in two projects is described once" {
  run --separate-stderr gcl-image-lineage -p pa -p pc

  [ "$(grep -c 'images describe image-b ' "$CALLS")" -eq 1 ]
  [[ "$(row vm-reuse)" == *$'\timage-b\tfam-x\tpa\t'* ]]
}

@test "an image that no longer exists is DELETED and the exit stays 0" {
  run --separate-stderr gcl-image-lineage -p pc

  [ "$status" -eq 0 ]
  [[ "$(row vm-gone)" == *$'\timage-gone\t-\tpc\t-\tdeleted\tDELETED' ]]
}

@test "a snapshot-based boot disk shows the placeholder and no image is described for it" {
  run --separate-stderr gcl-image-lineage -p pa

  [[ "$(row vm-snap)" == *$'\t(snapshot/machine image)\t-\t-\t-\t-\t-' ]]
  run ! grep -q 'images describe  ' "$CALLS"
}

@test "an image in a project that can't be read is unknown, the other rows print and the exit is 5" {
  run --separate-stderr gcl-image-lineage -p pa -p pb

  [ "$status" -eq 5 ]
  [[ "$(row vm-xp)" == *$'\tshared-1\t-\tshared-images\t-\tunknown\tUNRESOLVED' ]]
  [[ "$(row tpl-xp)" == *$'\tunknown\tUNRESOLVED' ]]
  [[ "$output" == *vm-ok* ]]
  [ "$(grep -c 'images describe shared-1' "$CALLS")" -eq 1 ]
}

@test "a denied disks list leaves the VM images unknown but still prints the templates, and exits 5" {
  STUB_DENY_DISKS=pa run --separate-stderr gcl-image-lineage -p pa

  [ "$status" -eq 5 ]
  [[ "$(row vm-ok)" == *$'\tunknown\t-\t-\t-\tunknown\tUNRESOLVED' ]]
  [[ "$(row tpl-b)" == *image-b* ]]
}

@test "metadata such as startup scripts is never written to the work files" {
  work="$BATS_TEST_TMPDIR/work"
  mkdir -p "$work"
  run __mt_gcl_image_lineage_collect pa "$work"

  [ "$status" -eq 0 ]
  [ -s "$work/instances.jsonl" ]
  run ! grep -rq 'SECRET-TOKEN\|startup-script' "$work"
  [[ "$output" != *SECRET-TOKEN* ]]
}

@test "no per-VM or per-disk describe call is made" {
  run --separate-stderr gcl-image-lineage -p pa -p pc

  run ! grep -qE 'instances describe|disks describe' "$CALLS"
  [ "$(grep -c 'compute disks list' "$CALLS")" -eq 2 ]
}

@test "--image keeps only the matching image rows" {
  run --separate-stderr gcl-image-lineage -p pa --image '^image-a$'

  [[ "$output" == *vm-drifted* && "$output" == *tpl-a* ]]
  [[ "$output" != *vm-ok* ]]
}

@test "--json prints the rows as objects" {
  run --separate-stderr gcl-image-lineage -p pa --json

  [ "$(jq -r '.[] | select(.name == "vm-drifted") | .flags[0]' <<< "$output")" = "DRIFT" ]
  [ "$(jq -r '.[] | select(.name == "vm-ok") | .image_project' <<< "$output")" = "pa" ]
}

@test "--all-projects reads every listed project" {
  run --separate-stderr gcl-image-lineage --all-projects

  [[ "$output" == *vm-reuse* && "$output" == *vm-ok* ]]
}

@test "bad usage makes no gcloud call" {
  run gcl-image-lineage -p 'bad project!'
  [ "$status" -eq 1 ]
  run gcl-image-lineage --all-projects -p pa
  [ "$status" -eq 1 ]
  run gcl-image-lineage --before yesterday
  [ "$status" -eq 1 ]
  run gcl-image-lineage --image '['
  [ "$status" -eq 1 ]
  run gcl-image-lineage --image
  [ "$status" -eq 1 ]
  run gcl-image-lineage stray
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}
