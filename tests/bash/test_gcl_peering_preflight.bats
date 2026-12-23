#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-peering-preflight in .bash.d/10-infra/51-gcp-peering-preflight.sh
# ------------------------------------------
# gcloud is a stub that logs its argv and serves two networks (pa/na and pb/nb);
# STUB_* variables change the second side or make one source fail.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  export GCP_SCAN_REGIONS="us-central1"
  : > "$CALLS"

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
project=""
for arg in "$@"; do
  case "$arg" in --project=*) project="${arg#--project=}" ;; esac
done
net() { echo "https://www.googleapis.com/compute/v1/projects/$1/global/networks/$2"; }
region() { echo "https://www.googleapis.com/compute/v1/projects/$1/regions/$2"; }
denied() {
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'compute.x.list' denied" >&2
  exit 1
}
case "$1 $2 $3" in
  "compute networks describe")
    if [ "$project" = pa ]; then echo '{"peerings":[{"name":"to-third","state":"ACTIVE"},{"name":"old","state":"INACTIVE"}]}'; else echo '{"peerings":[{"name":"to-third-b","state":"ACTIVE"}]}'; fi
    ;;
  "compute networks subnets")
    if [ "$project" = pa ]; then
      echo "[{\"name\":\"sa1\",\"region\":\"$(region pa us-central1)\",\"network\":\"$(net pa na)\",\"ipCidrRange\":\"10.0.0.0/24\",\"secondaryIpRanges\":[{\"rangeName\":\"pods\",\"ipCidrRange\":\"10.100.0.0/20\"}],\"internalIpv6Prefix\":\"fd20:1:2::/64\"},{\"name\":\"elsewhere\",\"region\":\"$(region pa us-central1)\",\"network\":\"$(net pa other)\",\"ipCidrRange\":\"10.1.0.0/24\"}]"
    elif [ -n "${STUB_B_CLEAN:-}" ]; then
      echo "[{\"name\":\"sb1\",\"region\":\"$(region pb us-central1)\",\"network\":\"$(net pb nb)\",\"ipCidrRange\":\"192.168.1.0/24\"}]"
    else
      extra=""
      [ -z "${STUB_B_ROUTE_SUBNET:-}" ] || extra=",{\"name\":\"sb3\",\"region\":\"$(region pb us-central1)\",\"network\":\"$(net pb nb)\",\"ipCidrRange\":\"172.16.5.0/24\"}"
      echo "[{\"name\":\"sb1\",\"region\":\"$(region pb us-central1)\",\"network\":\"$(net pb nb)\",\"ipCidrRange\":\"10.1.0.0/24\",\"secondaryIpRanges\":[{\"rangeName\":\"pods\",\"ipCidrRange\":\"10.100.8.0/21\"}],\"internalIpv6Prefix\":\"fd20:1:2::/64\"},{\"name\":\"sb2\",\"region\":\"$(region pb us-central1)\",\"network\":\"$(net pb nb)\",\"ipCidrRange\":\"10.8.0.0/24\"}${extra}]"
    fi
    ;;
  "compute networks vpc-access")
    if [ "$project" = pa ] && [[ "$*" == *--region=us-central1* ]]; then
      echo '[{"name":"projects/pa/locations/us-central1/connectors/conn1","network":"na","ipCidrRange":"10.8.0.0/28"},{"name":"projects/pa/locations/us-central1/connectors/foreign","network":"other","ipCidrRange":"10.1.0.0/28"}]'
    else
      echo '[]'
    fi
    ;;
  "compute addresses list")
    if [ "$project" = "${STUB_FAIL_ADDRESSES:-}" ]; then
      echo "ERROR: (gcloud) backend unavailable" >&2
      exit 1
    fi
    if [ "$project" = pa ]; then
      echo "[{\"name\":\"psa-a\",\"purpose\":\"VPC_PEERING\",\"address\":\"10.50.0.0\",\"prefixLength\":16,\"network\":\"$(net pa na)\"},{\"name\":\"plain\",\"purpose\":\"GCE_ENDPOINT\",\"address\":\"10.0.0.9\",\"network\":\"$(net pa na)\"}]"
    elif [ -n "${STUB_PSA_B_SUBNET:-}" ]; then
      echo "[{\"name\":\"psa-b\",\"purpose\":\"VPC_PEERING\",\"address\":\"10.0.0.0\",\"prefixLength\":24,\"network\":\"$(net pb nb)\"}]"
    elif [ -n "${STUB_PSA_B:-}" ]; then
      echo "[{\"name\":\"psa-b\",\"purpose\":\"VPC_PEERING\",\"address\":\"10.50.4.0\",\"prefixLength\":22,\"network\":\"$(net pb nb)\"}]"
    else
      echo '[]'
    fi
    ;;
  "compute networks peerings")
    [[ "$*" == *--direction=INCOMING* ]] || exit 1
    if [ "$project" = pa ]; then echo '[{"destRange":"172.16.0.0/16"},{"destRange":"0.0.0.0/0"}]'; elif [ -z "${STUB_B_CLEAN:-}" ]; then echo '[{"destRange":"172.16.0.0/16"}]'; else echo '[]'; fi
    ;;
  "compute firewall-rules list")
    [ "$project" != "${STUB_DENY_FIREWALL:-}" ] || denied
    if [ "$project" = pa ]; then
      echo "[
 {\"name\":\"allow-corp-ssh\",\"network\":\"$(net pa na)\",\"direction\":\"INGRESS\",\"priority\":1000,\"allowed\":[{\"IPProtocol\":\"tcp\",\"ports\":[\"22\"]}],\"sourceRanges\":[\"10.0.0.0/8\"]},
 {\"name\":\"allow-any\",\"network\":\"$(net pa na)\",\"direction\":\"INGRESS\",\"priority\":65534,\"allowed\":[{\"IPProtocol\":\"all\"}],\"sourceRanges\":[\"0.0.0.0/0\"]},
 {\"name\":\"tag-only\",\"network\":\"$(net pa na)\",\"direction\":\"INGRESS\",\"priority\":1000,\"allowed\":[{\"IPProtocol\":\"tcp\"}],\"sourceTags\":[\"web\"]},
 {\"name\":\"off\",\"network\":\"$(net pa na)\",\"direction\":\"INGRESS\",\"disabled\":true,\"priority\":1000,\"allowed\":[{\"IPProtocol\":\"tcp\"}],\"sourceRanges\":[\"10.0.0.0/8\"]},
 {\"name\":\"egress\",\"network\":\"$(net pa na)\",\"direction\":\"EGRESS\",\"priority\":1000,\"allowed\":[{\"IPProtocol\":\"tcp\"}],\"destinationRanges\":[\"10.0.0.0/8\"]},
 {\"name\":\"deny-ssh\",\"network\":\"$(net pa na)\",\"direction\":\"INGRESS\",\"priority\":100,\"denied\":[{\"IPProtocol\":\"tcp\"}],\"sourceRanges\":[\"10.0.0.0/8\"]},
 {\"name\":\"other-net\",\"network\":\"$(net pa other)\",\"direction\":\"INGRESS\",\"priority\":1000,\"allowed\":[{\"IPProtocol\":\"tcp\"}],\"sourceRanges\":[\"10.0.0.0/8\"]}]"
    elif [ -n "${STUB_B_CLEAN:-}" ]; then
      echo '[]'
    else
      echo "[{\"name\":\"allow-b-web\",\"network\":\"$(net pb nb)\",\"direction\":\"INGRESS\",\"priority\":900,\"allowed\":[{\"IPProtocol\":\"tcp\",\"ports\":[\"443\"]}],\"sourceRanges\":[\"10.0.0.0/24\"]}]"
    fi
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
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/36-gcp-network.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/51-gcp-peering-preflight.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET="" C_DIM=""
  # shellcheck disable=SC2317
  gcl-auth-check() { return 0; }
  # shellcheck disable=SC2317
  gcl-get-user() { echo "me@example.test"; }
}

row() { grep -F "$1" <<< "$output" | head -1; }

@test "secondary-range and IPv6 overlaps are subnet overlaps, and the peering is not clear" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [ "$status" -eq 1 ]
  [[ "$output" == *$'SUBNET_OVERLAP\tsubnet-secondary\tsa1/pods\t10.100.0.0/20\tsubnet-secondary\tsb1/pods\t10.100.8.0/21\tcontains'* ]]
  [[ "$output" == *$'SUBNET_OVERLAP\tsubnet-ipv6\tsa1\tfd20:1:2::/64\tsubnet-ipv6\tsb1\tfd20:1:2::/64\tequal'* ]]
  [ "$(grep -c '^SUBNET_OVERLAP' <<< "$output")" -eq 2 ]
  [[ "$stderr" == *"finding(s) to resolve"* ]]
}

@test "a connector range inside the other side's subnet is a connector overlap" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" == *$'CONNECTOR_OVERLAP\tconnector\tconn1\t10.8.0.0/28\tsubnet-primary\tsb2\t10.8.0.0/24\twithin'* ]]
  [[ "$output" != *foreign* ]]
}

@test "a reserved range overlapping the other side's subnet is a PSA overlap" {
  STUB_PSA_B_SUBNET=1 run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" == *$'PSA_OVERLAP\tsubnet-primary\tsa1\t10.0.0.0/24\tpsa-range\tpsa-b\t10.0.0.0/24\tequal'* ]]
}

@test "a peered route overlapping the other side's subnet is a route overlap" {
  STUB_B_ROUTE_SUBNET=1 run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" == *$'ROUTE_OVERLAP\tpeered-route\tto-third\t172.16.0.0/16\tsubnet-primary\tsb3\t172.16.5.0/24\tcontains'* ]]
}

@test "routes imported from a third network and reserved ranges are not compared with each other" {
  STUB_PSA_B=1 run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" != *ROUTE_OVERLAP* ]]
  [[ "$output" != *PSA_OVERLAP* ]]
}

@test "an ingress allow rule whose sources hold the other side's ranges newly admits it" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" == *$'NEWLY_ADMITS\tfirewall-rule\tallow-corp-ssh\t10.0.0.0/8\tsubnet-primary\tsb1\t10.1.0.0/24\trule on A: priority=1000 tcp:22; contains'* ]]
  [[ "$output" == *$'NEWLY_ADMITS\tsubnet-primary\tsa1\t10.0.0.0/24\tfirewall-rule\tallow-b-web\t10.0.0.0/24\trule on B: priority=900 tcp:443; equal'* ]]
}

@test "a rule open to every source is already open, and tag-only, disabled, egress and deny rules are not reported" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [[ "$output" == *$'ALREADY_OPEN\tfirewall-rule\tallow-any\t0.0.0.0/0'* ]]
  [[ "$output" != *"NEWLY_ADMITS"*"allow-any"* ]]
  [[ "$output" != *tag-only* && "$output" != *$'\toff\t'* && "$output" != *egress* && "$output" != *deny-ssh* && "$output" != *other-net* ]]
  [[ "$stderr" == *"1 tag-only firewall rules skipped"* ]]
}

@test "disjoint networks are clear and exit 0" {
  STUB_B_CLEAN=1 run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [ "$status" -eq 0 ]
  [[ "$output" == *ALREADY_OPEN* ]]
  [[ "$output" != *OVERLAP* && "$output" != *NEWLY_ADMITS* ]]
  [[ "$stderr" == *"Clear: no overlap"* ]]
}

@test "a denied firewall list on one side leaves the other findings, marks the section unknown and exits 5" {
  STUB_DENY_FIREWALL=pb run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [ "$status" -eq 5 ]
  [[ "$output" == *SUBNET_OVERLAP* ]]
  [[ "$output" == *$'UNKNOWN_SECTION\tsection\tB/firewall\t-\t-\t-\t-\tdenied'* ]]
  [[ "$stderr" != *"Clear"* && "$stderr" == *"verdict is unknown"* ]]
}

@test "a denied source on an otherwise disjoint pair is never clear" {
  STUB_B_CLEAN=1 STUB_DENY_FIREWALL=pb run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [ "$status" -eq 5 ]
  [[ "$stderr" != *"Clear"* ]]
}

@test "an unreadable source that was not denied makes the verdict unknown and exits 1" {
  STUB_B_CLEAN=1 STUB_FAIL_ADDRESSES=pb run --separate-stderr gcl-peering-preflight pa/na pb/nb

  [ "$status" -eq 1 ]
  [[ "$output" == *$'UNKNOWN_SECTION\tsection\tB/addresses\t-\t-\t-\t-\tfailed'* ]]
  [[ "$stderr" != *"Clear"* ]]
}

@test "--json prints the findings as an array" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb --json

  [ "$(jq -r '[.[] | select(.finding == "CONNECTOR_OVERLAP")] | length' <<< "$output")" -eq 1 ]
}

@test "imported routes are read only from active peerings, in the subnet regions" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  grep -q 'peerings list-routes to-third --network=na --direction=INCOMING --region=us-central1 --project=pa' "$CALLS"
  run -1 grep -q 'list-routes old' "$CALLS"
}

@test "nothing is ever created or changed" {
  run --separate-stderr gcl-peering-preflight pa/na pb/nb

  run -1 grep -qE ' (create|update|delete|add-peering|remove-peering) ' "$CALLS"
}

@test "bad usage makes no gcloud call" {
  run gcl-peering-preflight pa/na
  [ "$status" -eq 1 ]
  run gcl-peering-preflight pa/na pa/na
  [ "$status" -eq 1 ]
  run gcl-peering-preflight pa na pb/nb
  [ "$status" -eq 1 ]
  run gcl-peering-preflight 'bad project!/na' pb/nb
  [ "$status" -eq 1 ]
  run gcl-peering-preflight pa/NA pb/nb
  [ "$status" -eq 1 ]
  run gcl-peering-preflight pa/na pb/nb --bogus
  [ "$status" -eq 1 ]

  [ ! -s "$CALLS" ]
}
