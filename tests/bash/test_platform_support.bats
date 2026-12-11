#!/usr/bin/env bats
# ------------------------------------------
# Bats: the Bash version guard in .bashrc and install.sh
# ------------------------------------------
# Bash 3 is simulated by running a copy of each file with its
# ${BASH_VERSINFO[0]} replaced by 3. The last test uses the real /bin/bash and
# runs only where that is older than 4 (macOS).

# shellcheck disable=SC2154  # $stderr is set by `run --separate-stderr`
bats_require_minimum_version 1.5.0

setup() {
  repo_root="$BATS_TEST_DIRNAME/../.."
  fake_home="$BATS_TEST_TMPDIR/home"
  mkdir -p "$fake_home/.bash.d"
  echo 'MARKER=loaded' > "$fake_home/.bash.d/10-marker.sh"
}

# Write a copy of <file> that believes it runs under Bash 3
as_bash_3() {
  sed 's/\${BASH_VERSINFO\[0\]}/3/' "$repo_root/$1" > "$BATS_TEST_TMPDIR/$1"
}

# Source <rcfile> in a clean shell and report whether the module loaded
source_rc() {
  # shellcheck disable=SC2016
  env -i HOME="$fake_home" PATH="$PATH" "${2:-bash}" --noprofile --norc -c \
    'source "$1"; echo "marker=${MARKER:-none}"' _ "$1"
}

@test ".bashrc loads the framework under Bash 4 or later" {
  run --separate-stderr source_rc "$repo_root/.bashrc"

  [ "$status" -eq 0 ]
  [ "$output" = "marker=loaded" ]
  [[ "$stderr" != *"needs Bash"* ]]
}

@test ".bashrc under Bash 3 prints one line and loads nothing" {
  as_bash_3 .bashrc

  run --separate-stderr source_rc "$BATS_TEST_TMPDIR/.bashrc"

  [ "$status" -eq 0 ]
  [ "$output" = "marker=none" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  [[ "$stderr" == *"needs Bash 4+"*"nothing was loaded"* ]]
}

@test "install.sh under Bash 3 exits 1 without touching HOME" {
  as_bash_3 install.sh
  rm -rf "$fake_home"
  mkdir -p "$fake_home"

  HOME="$fake_home" run --separate-stderr bash "$BATS_TEST_TMPDIR/install.sh"

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"needs Bash 4+"*"nothing was installed"* ]]
  [ -z "$(ls -A "$fake_home")" ]
}

@test "a real Bash 3 shell is turned away by .bashrc and install.sh" {
  # shellcheck disable=SC2016
  [ "$(/bin/bash -c 'echo "${BASH_VERSINFO[0]}"')" -lt 4 ] || skip "/bin/bash is 4 or later here"

  run --separate-stderr source_rc "$repo_root/.bashrc" /bin/bash
  [ "$output" = "marker=none" ]
  [[ "$stderr" == *"needs Bash 4+"* ]]

  HOME="$fake_home" run --separate-stderr /bin/bash "$repo_root/install.sh"
  [ "$status" -eq 1 ]
}
