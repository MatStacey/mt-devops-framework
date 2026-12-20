#!/usr/bin/env bats
# ------------------------------------------
# Bats: docker-mounts in .bash.d/02-utilities/30-docker.sh
# ------------------------------------------
# docker is a stub serving inspect and /proc/self/mounts fixtures and logging its argv.

# shellcheck disable=SC2154  # stderr is set by run --separate-stderr
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  ln -s "$repo_root/.bash.d" "$HOME/.bash.d"
  fake_bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$fake_bin"
  PATH="$fake_bin:$PATH"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  : > "$CALLS"

  cat > "$fake_bin/docker" << 'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$CALLS"
case "$1" in
  ps) printf 'proxy\nweb\n' ;;
  inspect)
    case "$2" in
      proxy) echo '[{"Name":"/proxy","Config":{"Labels":{"com.docker.compose.project":"edge"}},"Mounts":[
        {"Type":"bind","Source":"/d/data","Destination":"/data"},
        {"Type":"bind","Source":"/d/my files","Destination":"/my files"},
        {"Type":"volume","Source":"/v","Destination":"/vol"}]}]' ;;
      web) echo '[{"Name":"/web","Config":{"Labels":null},"Mounts":[{"Type":"bind","Source":"/srv","Destination":"/srv"},{"Type":"bind","Source":"/gone","Destination":"/gone"}]}]' ;;
      evil) printf '[{"Name":"/evil","Config":{"Labels":{"com.docker.compose.project":"x\\u001b[2Jy"}},"Mounts":[{"Type":"bind","Source":"/s","Destination":"/s"}]}]' ;;
      sock) echo '[{"Name":"/sock","Config":{},"Mounts":[{"Type":"bind","Source":"/s","Destination":"/var/run/x.sock"},{"Type":"bind","Source":"/h","Destination":"/etc/hosts"}]}]' ;;
      twice) echo '[{"Name":"/twice","Config":{},"Mounts":[{"Type":"bind","Source":"/t","Destination":"/t"}]}]' ;;
      hostfs) printf '[{"Name":"/hostfs","Config":{},"Mounts":[{"Type":"bind","Source":"%s","Destination":"/s"}]}]' "$HOSTSRC" ;;
      bare) echo '[{"Name":"/bare","Config":{},"Mounts":null}]' ;;
      *) exit 1 ;;
    esac ;;
  exec)
    [ "$2" = "${STUB_EXEC_FAILS:-}" ] && exit 126
    [ "$3" = sh ] && [ -n "${STUB_NO_SH:-}" ] && exit 127
    mounts="$BATS_TEST_TMPDIR/mounts.$2"
    case "$2" in
      proxy) printf 'overlay / overlay rw 0 0\ntmpfs /data tmpfs rw 0 0\next4 /my\\040files ext4 rw 0 0\n' ;;
      evil | hostfs) printf 'tmpfs /s tmpfs rw 0 0\n' ;;
      web) printf 'ext4 /srv ext4 rw 0 0\n' ;;
      sock) printf 'ext4 /run/x.sock ext4 rw 0 0\next4 /etc/hosts ext4 rw 0 0\n' ;;
      twice) printf 'ext4 /t ext4 rw 0 0\ntmpfs /t tmpfs rw 0 0\n' ;;
    esac > "$mounts"
    if [ "$3" = sh ]; then
      # The real script, run by a real sh, reading the fixture and the fake readlink
      script="$5"
      shift 5
      PATH="$FAKE_CONTAINER_BIN:$PATH" sh -c "${script//\/proc\/self\/mounts/$mounts}" "$@"
    else
      cat "$mounts"
    fi ;;
esac
STUB
  chmod +x "$fake_bin/docker"

  # readlink inside the container: /var/run is a symlink to /run
  export FAKE_CONTAINER_BIN="$BATS_TEST_TMPDIR/container-bin"
  mkdir -p "$FAKE_CONTAINER_BIN"
  cat > "$FAKE_CONTAINER_BIN/readlink" << 'STUB'
#!/usr/bin/env bash
path="${!#}"
case "$path" in /var/run/*) echo "/run/${path#/var/run/}" ;; *) echo "$path" ;; esac
STUB
  chmod +x "$FAKE_CONTAINER_BIN/readlink"

  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/30-docker.sh"
  export DOCKER_MOUNTS_SEPARATOR
  # shellcheck disable=SC2317
  __docker_ensure_running() { return 0; }
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_YELLOW="" CB_BLUE="" CB_CYAN="" C_RESET=""
}

execs() { grep -c '^docker exec' "$CALLS"; }

@test "flags a tmpfs and a missing mount, with the Compose project hint" {
  run --separate-stderr docker-mounts

  [ "$status" -eq 0 ]
  [ "$output" = $'proxy\t/data\t/d/data\ttmpfs\tTMPFS\nweb\t/gone\t/gone\t-\tMISSING' ]
  [[ "$stderr" == *"edge: recreate with docker-reboot edge once the drive is available"* ]]
  [[ "$stderr" == *"2 of 4 bind mounts flagged across 2 containers"* ]]
  [ "$(execs)" -eq 2 ]
}

@test "--all shows healthy mounts too, and a space matches its \\040 entry" {
  run --separate-stderr docker-mounts --all proxy

  [[ "$output" == *$'proxy\t/my files\t/d/my files\text4\tok'* ]]
  [[ "$output" == *$'proxy\t/data\t/d/data\ttmpfs\tTMPFS'* ]]
  [[ "$output" != *"/vol"* ]]
}

@test "--json prints an array" {
  run --separate-stderr docker-mounts --json --all web

  [ "$(jq -c '[.[] | [.destination, .flag]]' <<< "$output")" = '[["/srv","ok"],["/gone","MISSING"]]' ]
}

@test "--json with nothing flagged is an empty array" {
  run --separate-stderr docker-mounts --json web
  [ "$(jq -c 'map(select(.destination == "/srv"))' <<< "$output")" = "[]" ]
  run --separate-stderr docker-mounts --json bare
  [ "$output" = "[]" ]
}

@test "an exec failure marks that container UNCHECKED and the other is still checked" {
  STUB_EXEC_FAILS=proxy run --separate-stderr docker-mounts

  [ "$status" -eq 0 ]
  [[ "$output" == *$'proxy\t/data\t/d/data\t-\tUNCHECKED'* ]]
  [[ "$output" == *$'web\t/gone\t/gone\t-\tMISSING'* ]]
  [[ "$stderr" == *"Could not read the mounts inside proxy"* ]]
  [[ "$stderr" != *"docker-reboot edge"* ]]
  [ "$(execs)" -eq 3 ]
}

@test "an unknown container exits 1 before any exec" {
  run docker-mounts web nope

  [ "$status" -eq 1 ]
  [[ "$output" == *"No such container: nope"* ]]
  [ "$(execs)" -eq 0 ]
}

@test "a container without bind mounts needs no exec" {
  run --separate-stderr docker-mounts bare

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"0 of 0 bind mounts flagged across 1 containers"* ]]
  [ "$(execs)" -eq 0 ]
}

@test "a Compose label that is not a project name is never printed or hinted" {
  run --separate-stderr docker-mounts evil

  [[ "$stderr" != *$'\033'* && "$stderr" != *"docker-reboot"* ]]
  [ "$output" = $'evil\t/s\t/s\ttmpfs\tTMPFS' ]
}

@test "a destination behind a symlink is matched by its real path, with one exec" {
  run --separate-stderr docker-mounts --all sock

  [ "$output" = $'sock\t/var/run/x.sock\t/s\text4\tok\nsock\t/etc/hosts\t/h\text4\tok' ]
  [ "$(execs)" -eq 1 ]
}

@test "without a shell the plain mounts are read, and a MISSING one carries a symlink note" {
  STUB_NO_SH=1 run --separate-stderr docker-mounts --all sock

  [ "$output" = $'sock\t/var/run/x.sock\t/s\t-\tMISSING\nsock\t/etc/hosts\t/h\text4\tok' ]
  [[ "$stderr" == *"has no shell"*"symlink"* ]]
  grep -q 'docker exec sock cat /proc/self/mounts' "$CALLS"
}

@test "when a path is mounted over twice, the last mount decides" {
  run --separate-stderr docker-mounts twice

  [ "$output" = $'twice\t/t\t/t\ttmpfs\tTMPFS' ]
}

# Stubs uname (as $1) and stat (reporting $2) on the host
host_is() {
  printf '#!/usr/bin/env bash\necho "%s"\n' "$1" > "$fake_bin/uname"
  printf '#!/usr/bin/env bash\necho "%s"\n' "$2" > "$fake_bin/stat"
  chmod +x "$fake_bin/uname" "$fake_bin/stat"
  mkdir -p "$BATS_TEST_TMPDIR/hostsrc"
}

@test "a tmpfs inside is ok when the source is on tmpfs on this Linux host" {
  host_is Linux tmpfs
  HOSTSRC="$BATS_TEST_TMPDIR/hostsrc" run --separate-stderr docker-mounts --all hostfs

  [ "$output" = "$(printf 'hostfs\t/s\t%s\ttmpfs\tok' "$BATS_TEST_TMPDIR/hostsrc")" ]
}

@test "a tmpfs inside is still flagged when the host source is on another filesystem" {
  host_is Linux ext2/ext3
  HOSTSRC="$BATS_TEST_TMPDIR/hostsrc" run --separate-stderr docker-mounts hostfs

  [[ "$output" == *$'\ttmpfs\tTMPFS' ]]
}

@test "a tmpfs inside is still flagged when the source does not exist here, or the host is not Linux" {
  host_is Linux tmpfs
  HOSTSRC="$BATS_TEST_TMPDIR/nowhere" run --separate-stderr docker-mounts hostfs
  [[ "$output" == *$'\ttmpfs\tTMPFS' ]]

  host_is Darwin tmpfs
  HOSTSRC="$BATS_TEST_TMPDIR/hostsrc" run --separate-stderr docker-mounts hostfs
  [[ "$output" == *$'\ttmpfs\tTMPFS' ]]
}

@test "bad usage and a stopped daemon exit 1" {
  run docker-mounts --nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: docker-mounts"* ]]

  # shellcheck disable=SC2317
  __docker_ensure_running() { return 1; }
  run docker-mounts
  [ "$status" -eq 1 ]
  [ ! -s "$CALLS" ]
}
