#!/usr/bin/env bats
# ------------------------------------------
# Bats: gcl-lb-tls-audit in .bash.d/10-infra/36-gcp-network.sh
# ------------------------------------------
# gcloud, openssl and getent are stubs that log their argv, timeout is a stub. Fixtures come from
# tests/bash/fixtures/gcl_lb_tls with expiry dates filled in relative to today.
# STUB_DENY=<word> makes that gcloud call fail with a permission error.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  CALLS="$BATS_TEST_TMPDIR/calls"
  PROBES="$BATS_TEST_TMPDIR/probe_calls"
  FIXTURES="$BATS_TEST_TMPDIR/fixtures"
  SERVED="$BATS_TEST_TMPDIR/served"
  export CALLS PROBES FIXTURES SERVED
  cp -r "$repo_root/tests/bash/fixtures/gcl_lb_tls" "$FIXTURES"
  local soon later
  soon=$(jq -nr 'now + 10 * 86400 + 3600 | strftime("%Y-%m-%dT%H:%M:%S.000+00:00")')
  later=$(jq -nr 'now + 200 * 86400 | strftime("%Y-%m-%dT%H:%M:%SZ")')
  sed -i.bak "s/@IN_10_DAYS@/$soon/;s/@IN_200_DAYS@/$later/" "$FIXTURES"/*.json

  cat > "$BATS_TEST_TMPDIR/bin/gcloud" << 'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >> "$CALLS"
if [ -n "${STUB_DENY:-}" ] && [[ " $* " == *" $STUB_DENY "* ]]; then
  echo "ERROR: (gcloud) PERMISSION_DENIED: Permission 'compute.sslCertificates.list' denied on resource" >&2
  exit 1
fi
case "$1 $2 $3" in
  "compute forwarding-rules list") cat "$FIXTURES/forwarding_rules.json" ;;
  "compute target-https-proxies list")
    if [ -n "${STUB_NO_MAP:-}" ]; then
      jq 'map(select(.certificateMap | not))' "$FIXTURES/https_proxies.json"
    else
      cat "$FIXTURES/https_proxies.json"
    fi ;;
  "compute ssl-certificates list") cat "$FIXTURES/ssl_certificates.json" ;;
  "compute url-maps list") cat "$FIXTURES/url_maps.json" ;;
  "certificate-manager maps entries") cat "$FIXTURES/cm_entries.json" ;;
  "certificate-manager certificates list") cat "$FIXTURES/cm_certificates.json" ;;
  *) echo '[]' ;;
esac
STUB
  # s_client names the requested host; x509 prints $SERVED/<host> or fails.
  cat > "$BATS_TEST_TMPDIR/bin/openssl" << 'STUB'
#!/usr/bin/env bash
echo "openssl $*" >> "$PROBES"
if [ "$1" = "s_client" ]; then
  while [ "$#" -gt 0 ]; do
    [ "$1" = "-servername" ] && echo "$2"
    shift
  done
else
  read -r host
  [ -f "$SERVED/$host" ] || exit 1
  cat "$SERVED/$host"
fi
STUB
  # macOS has no timeout: run the command that follows the duration
  printf '#!/bin/sh\nshift\nexec "$@"\n' > "$BATS_TEST_TMPDIR/bin/timeout"
  cat > "$BATS_TEST_TMPDIR/bin/getent" << 'STUB'
#!/usr/bin/env bash
echo "getent $*" >> "$PROBES"
case "$2" in
  api.example.com) ip=203.0.113.10 ;;
  shop.example.net) ip=203.0.113.20 ;;
  *) ip=198.51.100.9 ;;
esac
echo "$ip STREAM $2"
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/"*
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"

  mkdir -p "$SERVED"
  printf 'notAfter=Mar  1 12:00:00 2020 GMT\nX509v3 Subject Alternative Name: \n    DNS:*.example.com\n' > "$SERVED/api.example.com"
  printf 'notAfter=Mar  1 12:00:00 2099 GMT\nX509v3 Subject Alternative Name: \n    DNS:default.example.org, DNS:alt.example.org\n' > "$SERVED/shop.example.net"
  printf 'notAfter=Mar  1 12:00:00 2099 GMT\nX509v3 Subject Alternative Name: \n    DNS:other.example.org\n' > "$SERVED/other.example.org"

  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/99-utils.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/33-gcp-read-only.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/10-infra/36-gcp-network.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET="" C_DIM=""
  # shellcheck disable=SC2317
  mt-help() { echo "help called"; }
  gcl-get-project() { echo "proj-a"; }
  gcl-get-user() { echo "me@example.test"; }
  gcl-auth-check() { return 0; }
}

# Flags column of the row for forwarding rule $1 and certificate $2
flags_of() { awk -F'\t' -v rule="$1" -v cert="$2" '$2 == rule && $4 == cert {print $9}' <<< "$output"; }

@test "lb tls audit flags an expiring self-managed certificate and an inactive managed one" {
  run --separate-stderr gcl-lb-tls-audit

  [ "$status" -eq 0 ]
  [[ "$(flags_of fr-classic self-soon)" == EXPIRING,* ]]
  [[ "$(flags_of fr-classic managed-bad)" == "NOT_ACTIVE:www.example.com=FAILED_NOT_VISIBLE,"* ]]
  [[ "$output" == *$'proj-a\tfr-classic\t203.0.113.10:443\tself-soon\tSELF_MANAGED\t'*$'\t10\t*.example.com\t'* ]]
  [[ "$output" != *fr-http* ]]
  [[ "$stderr" == *"3 certificates on 2 HTTPS forwarding rules; 2 flagged"* ]]
}

@test "lb tls audit applies wildcard SANs to exactly one label" {
  run --separate-stderr gcl-lb-tls-audit

  local flags
  flags=$(flags_of fr-classic self-soon)
  [[ "$flags" == *"UNCOVERED_HOST:other.example.org"* ]]
  [[ "$flags" == *"UNCOVERED_HOST:a.b.example.com"* ]]
  [[ "$flags" != *"UNCOVERED_HOST:api.example.com"* ]]
}

@test "lb tls audit resolves a certificate map proxy through its entries" {
  run --separate-stderr gcl-lb-tls-audit

  [[ "$output" == *$'fr-map\t203.0.113.20:443\tcm-shop\tMANAGED\t'* ]]
  [ "$(flags_of fr-map cm-shop)" = "-" ]
  grep -q 'certificate-manager maps entries list --map=map-a --location=global' "$CALLS"
}

@test "lb tls audit makes no certificate-manager call when no proxy uses it" {
  STUB_NO_MAP=1 run --separate-stderr gcl-lb-tls-audit

  [ "$status" -eq 0 ]
  run ! grep -q certificate-manager "$CALLS"
}

@test "lb tls audit never runs openssl or getent without --probe" {
  run --separate-stderr gcl-lb-tls-audit

  [ ! -e "$PROBES" ]
}

@test "lb tls audit --probe reports served expiry, mismatch, DNS and failures" {
  run --separate-stderr gcl-lb-tls-audit --probe

  [ "$status" -eq 0 ]
  local classic
  classic=$(flags_of fr-classic self-soon)
  [[ "$classic" == *"SERVED_EXPIRED:api.example.com"* ]]
  [[ "$classic" == *"DNS_ELSEWHERE:other.example.org"* ]]
  [[ "$classic" != *"DNS_ELSEWHERE:api.example.com"* ]]
  [[ "$classic" == *"PROBE_FAILED:a.b.example.com"* ]]
  [ "$(flags_of fr-map cm-shop)" = "SERVED_MISMATCH:shop.example.net" ]
  grep -q 'openssl s_client -connect 203.0.113.20:443 -servername shop.example.net' "$PROBES"
}

@test "lb tls audit --json prints one array across repeated projects" {
  run --separate-stderr gcl-lb-tls-audit -p proj-a -p proj-b --json

  [ "$status" -eq 0 ]
  [ "$(jq 'length' <<< "$output")" -eq 6 ]
  [ "$(jq -r '[.[].project] | unique | join(",")' <<< "$output")" = "proj-a,proj-b" ]
}

@test "lb tls audit prints the other rows and exits 5 when ssl-certificates list is denied" {
  STUB_DENY=ssl-certificates run --separate-stderr gcl-lb-tls-audit

  [ "$status" -eq 5 ]
  [ "$(flags_of fr-classic self-soon)" = "UNRESOLVED" ]
  [ "$(flags_of fr-map cm-shop)" = "-" ]
  [[ "$stderr" == *"Permission denied"* ]]
}

@test "lb tls audit marks a certificate map it cannot read as unresolved" {
  STUB_DENY=entries run --separate-stderr gcl-lb-tls-audit

  [ "$status" -eq 5 ]
  [ "$(flags_of fr-map map-a)" = "UNRESOLVED" ]
}

@test "lb tls audit rejects a bad --warn-days, project or option before calling gcloud" {
  local args
  for args in "--warn-days 0" "--warn-days abc" "--warn-days" "-p BAD_PROJECT" "--nope"; do
    # shellcheck disable=SC2086
    run gcl-lb-tls-audit $args
    [ "$status" -eq 1 ]
  done
  [ ! -e "$CALLS" ]
}

@test "lb tls audit --probe without openssl exits 1 with an install hint" {
  # shellcheck disable=SC2317
  command() {
    [ "$*" = "-v openssl" ] && return 1
    builtin command "$@"
  }

  run gcl-lb-tls-audit --probe

  [ "$status" -eq 1 ]
  [[ "$output" == *"needs openssl"*"Install"* ]]
  [ ! -e "$CALLS" ]
}
