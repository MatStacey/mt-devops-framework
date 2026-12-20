#!/usr/bin/env bats
# ------------------------------------------
# Bats: mt-http in .bash.d/02-utilities/39-http-client.sh
# ------------------------------------------
# curl is replaced with a stub on PATH that records argv and stdin, then
# emits the body/status/exit code requested through STUB_* variables.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  stub_dir="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$stub_dir"
  cat > "$stub_dir/curl" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$STUB_ARGV"
cat > "$STUB_STDIN"
out=""
while [ "$#" -gt 0 ]; do
  [ "$1" = "--output" ] && out="$2"
  shift
done
printf '%s' "${STUB_BODY:-}" > "$out"
printf '%s' "${STUB_ERR:-}" >&2
printf '%s %s' "${STUB_STATUS:-200}" "${STUB_REDIRECT:-}"
exit "${STUB_EXIT:-0}"
STUB
  chmod +x "$stub_dir/curl"
  PATH="$stub_dir:$PATH"
  export STUB_ARGV="$BATS_TEST_TMPDIR/argv" STUB_STDIN="$BATS_TEST_TMPDIR/stdin"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC2317
  mt-help() { :; }
}

@test "defaults to GET and prints the body" {
  STUB_BODY='plain text' run mt-http https://example.test/x
  [ "$status" -eq 0 ]
  [ "$output" = "plain text" ]
  grep -qx "GET" "$STUB_ARGV"
}

@test "a body switches the method to POST" {
  run mt-http -d '{"a":1}' https://example.test/x
  [ "$status" -eq 0 ]
  grep -qx "POST" "$STUB_ARGV"
  grep -qx '{"a":1}' "$STUB_ARGV"
}

@test "queries are URL-encoded by curl and sent as GET" {
  run mt-http -q 'q=a b' https://example.test/x
  grep -qx -- "--get" "$STUB_ARGV"
  grep -qx -- "q=a b" "$STUB_ARGV"
}

@test "basic auth goes to curl via stdin, never argv" {
  run mt-http -u 'me:hunter2' https://example.test/x
  grep -q 'user = "me:hunter2"' "$STUB_STDIN"
  run grep -q "hunter2" "$STUB_ARGV"
  [ "$status" -eq 1 ]
}

@test "bearer auth goes to curl via stdin, never argv" {
  run mt-http -b 'tok-123' https://example.test/x
  grep -q 'Authorization: Bearer tok-123' "$STUB_STDIN"
  run grep -q "tok-123" "$STUB_ARGV"
  [ "$status" -eq 1 ]
}

@test "a credential echoed in the response body is masked" {
  STUB_BODY='your token is tok-123' run mt-http -b 'tok-123' https://example.test/x
  [[ "$output" != *tok-123* ]]
  [[ "$output" == *"***"* ]]
}

@test "HTTP 4xx returns 4 and reports the status" {
  STUB_STATUS=403 STUB_BODY='denied' run mt-http https://example.test/x
  [ "$status" -eq 4 ]
  [[ "$output" == *"HTTP 403"* ]]
  [[ "$output" == *denied* ]]
}

@test "transport failure returns 3 and masks credentials in the error" {
  STUB_EXIT=6 STUB_ERR='could not resolve host tok-123' run mt-http -b 'tok-123' https://example.test/x
  [ "$status" -eq 3 ]
  [[ "$output" == *"curl exit 6"* ]]
  [[ "$output" != *tok-123* ]]
}

@test "verbose output masks URL userinfo and credentials" {
  run mt-http -v -u 'me:hunter2' https://me:hunter2@example.test/x
  [[ "$output" != *hunter2* ]]
}

@test "Atlassian 401 with basic auth suggests the gateway" {
  STUB_STATUS=401 run mt-http -u 'a@b.c:tok' https://x.atlassian.net/wiki/rest/api/content
  [[ "$output" == *api.atlassian.com* ]]
}

@test "JSON responses are pretty-printed unless --raw" {
  command -v jq > /dev/null || skip "jq not installed"
  STUB_BODY='{"a":1}' run mt-http https://example.test/x
  [[ "$output" == *'"a": 1'* ]]
  STUB_BODY='{"a":1}' run mt-http --raw https://example.test/x
  [ "$output" = '{"a":1}' ]
}

@test "usage errors return 2" {
  run mt-http
  [ "$status" -eq 2 ]
  run mt-http -u a:b -b t https://example.test/x
  [ "$status" -eq 2 ]
  run mt-http -d x -q a=b https://example.test/x
  [ "$status" -eq 2 ]
}

@test "terminal control characters are stripped from error bodies and curl errors" {
  # shellcheck disable=SC2034
  CB_RED="" CB_YELLOW="" C_RESET=""
  STUB_STATUS=500 STUB_BODY=$'bad\033]0;x\007\xc2\x9b31m body' run mt-http https://example.test/x
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\xc2\x9b'* ]]
  [[ "$output" == *body* ]]
  STUB_EXIT=6 STUB_ERR=$'dns \033[31mfail' run mt-http https://example.test/x
  [[ "$output" != *$'\033'* ]]
}

@test "malformed UTF-8 in a response does not break output" {
  STUB_BODY=$'ok \xff\xfe tail' run mt-http --raw https://example.test/x
  [ "$status" -eq 0 ]
  [[ "$output" == *tail* ]]
}

@test "control characters cannot be spliced into a C1 sequence" {
  STUB_BODY=$'a\xc2\x01\x9bb \xc2\xc2\x9b\x9bc' run mt-http --raw https://example.test/x
  [[ "$output" != *$'\xc2\x9b'* ]]
  [[ "$output" == a* ]]
}

@test "backslashes and quotes in credentials are escaped for the curl config" {
  run mt-http -u 'me:pa\ss"w' https://example.test/x
  grep -qF 'user = "me:pa\\ss\"w"' "$STUB_STDIN"
}

@test "a credential containing a newline is refused instead of injecting config lines" {
  run mt-http -b $'tok\nurl = "https://evil.test"' https://example.test/x
  [ "$status" -eq 2 ]
  [ ! -f "$STUB_ARGV" ]
}

@test "curl gets connect and total timeouts" {
  run mt-http https://example.test/x
  grep -qx -- "--connect-timeout" "$STUB_ARGV"
  grep -qx -- "--max-time" "$STUB_ARGV"
}

@test "an empty body still makes the request a POST" {
  run mt-http -d '' https://example.test/x
  grep -qx "POST" "$STUB_ARGV"
}

@test "requests follow redirects unless --no-follow is given" {
  run mt-http https://example.test/x
  grep -qx -- "--location" "$STUB_ARGV"
  run mt-http --no-follow https://example.test/x
  run grep -qx -- "--location" "$STUB_ARGV"
  [ "$status" -eq 1 ]
}

@test "--no-follow prints only the redirect URL on a 3xx and returns 6" {
  STUB_STATUS=307 STUB_REDIRECT='https://store.example.test/f?X-Amz-Signature=abc' STUB_BODY='redirect body' \
    run --separate-stderr mt-http --no-follow -v -u 'me:hunter2' https://example.test/x

  [ "$status" -eq 6 ]
  [ "$output" = "https://store.example.test/f?X-Amz-Signature=abc" ]
  [[ "$stderr" != *"X-Amz-Signature"* ]]
}

@test "--no-follow on a 200 prints the body and returns 0" {
  STUB_BODY='the log' run mt-http --no-follow https://example.test/x
  [ "$status" -eq 0 ]
  [ "$output" = "the log" ]
}

@test "--no-follow on a 3xx without a Location behaves as before" {
  STUB_STATUS=304 STUB_BODY='' run mt-http --no-follow https://example.test/x
  [ "$status" -eq 0 ]
}
