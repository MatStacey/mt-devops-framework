#!/usr/bin/env bats
# ------------------------------------------
# Bats: mt-win-screenshot in .bash.d/02-utilities/41-win-screenshot.sh
# ------------------------------------------
# powershell.exe and wslpath are stubs on an isolated PATH. The "Windows temp"
# directory is a plain directory; STUB_WINDOWS holds the list rows to serve.

bats_require_minimum_version 1.5.0

setup() {
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.bash.d" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/tools" "$BATS_TEST_TMPDIR/wintemp" "$BATS_TEST_TMPDIR/out"
  ln -s "$repo_root/.bash.d/lib" "$HOME/.bash.d/lib"
  export CALLS="$BATS_TEST_TMPDIR/calls" WINTEMP="$BATS_TEST_TMPDIR/wintemp"
  : > "$CALLS"
  local tool
  for tool in awk date tr cat sed cp mktemp rm dirname base64 grep head cut bash env sort wc ls chmod perl; do
    ln -s "$(command -v "$tool")" "$BATS_TEST_TMPDIR/tools/$tool"
  done
  bin="$BATS_TEST_TMPDIR/bin"
  PATH="$bin:$BATS_TEST_TMPDIR/tools"

  cat > "$bin/timeout" << 'STUB'
#!/usr/bin/env bash
shift
exec "$@"
STUB
  chmod +x "$bin/timeout"
  cat > "$bin/wslpath" << 'STUB'
#!/usr/bin/env bash
case "$1" in
  -u) echo "$WINTEMP" ;;
  -w) echo "W:$2" ;;
esac
STUB
  cat > "$bin/powershell.exe" << 'STUB'
#!/usr/bin/env bash
echo "powershell.exe $*" >> "$CALLS"
case "$*" in
  *'$env:TEMP'*) printf 'C:\\Users\\me\\AppData\\Local\\Temp\r\n' ;;
  *-List*)
    printf '%b' "${STUB_WINDOWS:-}"
    printf 'screen\t0,0,2560,1440\r\n'
    ;;
  *-Hwnd*)
    [ -z "${STUB_MINIMISED:-}" ] || { echo "Window is minimised." >&2; exit 3; }
    out=""
    for ((i = 1; i <= $#; i++)); do
      [ "${!i}" = "-OutputPath" ] && { j=$((i + 1)); out="${!j#W:}"; }
    done
    printf 'PNG-BYTES' > "$out"
    [ -z "${STUB_CAPTURE_FAIL:-}" ] || { echo "boom" >&2; exit 1; }
    printf 'captured\t%s\t800\t600\t%s\r\n' "$out" "${STUB_BLACK:-0}"
    ;;
esac
STUB
  chmod +x "$bin/wslpath" "$bin/powershell.exe"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/39-http-client.sh"
  # shellcheck disable=SC1091
  source "$repo_root/.bash.d/02-utilities/41-win-screenshot.sh"
  # shellcheck disable=SC2034
  CB_RED="" CB_GREEN="" CB_BLUE="" CB_YELLOW="" C_RESET=""
  export OS_FAMILY=wsl
  ONE='window\t1001\tUntitled - Notepad\t10,20,810,620\tnormal\r\n'
  TWO="${ONE}"'window\t1002\tNotes - Notepad\t30,40,830,640\tnormal\r\n'
}

@test "one match is captured: only that window's handle is passed, and the PNG is copied out" {
  STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 0 ]
  [ "$output" = "$BATS_TEST_TMPDIR/out/n.png" ]
  [ "$(cat "$BATS_TEST_TMPDIR/out/n.png")" = "PNG-BYTES" ]
  grep -q -- '-Hwnd 1001 ' "$CALLS"
}

@test "the Windows-side temp directory is removed after a successful capture" {
  STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$WINTEMP")" ]
}

@test "several matches are listed and exit 1 without --index, and nothing is captured" {
  STUB_WINDOWS="$TWO" run --separate-stderr mt-win-screenshot '*Notepad*'

  [ "$status" -eq 1 ]
  [[ "$output" == *$'1001\tUntitled - Notepad\t10,20,810,620\tnormal'* ]]
  [[ "$output" == *$'1002\tNotes - Notepad'* ]]
  [[ "$stderr" == *"--index"* ]]
  run -1 grep -q -- '-Hwnd' "$CALLS"
}

@test "--index picks one of several matches" {
  STUB_WINDOWS="$TWO" run --separate-stderr mt-win-screenshot '*Notepad*' --index 2 -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 0 ]
  grep -q -- '-Hwnd 1002 ' "$CALLS"
}

@test "an --index past the matches is refused" {
  STUB_WINDOWS="$TWO" run --separate-stderr mt-win-screenshot '*Notepad*' --index 3

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"out of range"* ]]
}

@test "no match is a clear error" {
  STUB_WINDOWS="" run --separate-stderr mt-win-screenshot '*Nothing*'

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No visible window matches"* ]]
}

@test "--list prints the matches and the screen bounds and captures nothing" {
  STUB_WINDOWS="$TWO" run --separate-stderr mt-win-screenshot '*Notepad*' --list

  [ "$status" -eq 0 ]
  [[ "$output" == *$'1001\tUntitled - Notepad\t10,20,810,620\tnormal'* ]]
  [[ "$output" == *$'screen\t0,0,2560,1440'* ]]
  run -1 grep -q -- '-Hwnd' "$CALLS"
}

@test "--list with no match still prints the screen bounds and exits 0" {
  STUB_WINDOWS="" run --separate-stderr mt-win-screenshot '*Nothing*' --list

  [ "$status" -eq 0 ]
  [ "$output" = $'screen\t0,0,2560,1440' ]
}

@test "the title glob reaches PowerShell only as base64, never as text" {
  local glob="*'; Remove-Item -Recurse C:\\ #*"
  STUB_WINDOWS="" run --separate-stderr mt-win-screenshot "$glob" --list

  [ "$status" -eq 0 ]
  run -1 grep -q 'Remove-Item' "$CALLS"
  encoded=$(grep -o -- '-TitleGlobBase64 [^ ]*' "$CALLS" | cut -d' ' -f2)
  [ "$(printf '%s' "$encoded" | base64 -d)" = "$glob" ]
}

@test "a minimised window is refused with a plain message, and no PNG is written" {
  STUB_WINDOWS='window\t1001\tUntitled - Notepad\t-32000,-32000,-31840,-31972\tminimised\r\n' run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"minimised"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/out/n.png" ]
  run -1 grep -q -- '-Hwnd' "$CALLS"
}

@test "a window minimised after listing is refused with the same message" {
  STUB_MINIMISED=1 STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"minimised"* ]]
  [ -z "$(ls -A "$WINTEMP")" ]
}

@test "an all-black capture is saved with a warning" {
  STUB_BLACK=1 STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 0 ]
  [[ "$stderr" == *"all black"* ]]
  [ -e "$BATS_TEST_TMPDIR/out/n.png" ]
}

@test "a failed capture exits 1, writes no output and still removes the Windows temp directory" {
  STUB_CAPTURE_FAIL=1 STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"capture failed"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/out/n.png" ]
  [ -z "$(ls -A "$WINTEMP")" ]
}

@test "outside WSL it is a clear error and PowerShell is never called" {
  OS_FAMILY=linux run --separate-stderr mt-win-screenshot '*Notepad*'

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"only works from WSL"* ]]
  [ ! -s "$CALLS" ]
}

@test "without powershell.exe it is a clear error" {
  rm "$bin/powershell.exe"
  run --separate-stderr mt-win-screenshot '*Notepad*'

  [ "$status" -eq 1 ]
  [[ "$stderr" == *"powershell.exe not found"* ]]
}

@test "bad usage makes no call" {
  run mt-win-screenshot
  [ "$status" -eq 1 ]
  run mt-win-screenshot a b
  [ "$status" -eq 1 ]
  run mt-win-screenshot --nope
  [ "$status" -eq 1 ]
  run mt-win-screenshot '*x*' --index zero
  [ "$status" -eq 1 ]
  run mt-win-screenshot '*x*' -o
  [ "$status" -eq 1 ]
  run mt-win-screenshot "$(printf 'a\nb')"
  [ "$status" -eq 1 ]
  run mt-win-screenshot '*x*' -o "$BATS_TEST_TMPDIR/missing-dir/n.png"
  [ "$status" -eq 1 ]

  run -1 grep -q -- '-Hwnd' "$CALLS"
}

@test "no trap outlives the call: after a capture, a failed capture or a minimised refusal the shell's traps are unchanged" {
  local before
  before=$(trap -p)
  [ -z "$(trap -p RETURN)" ]

  STUB_WINDOWS="$ONE" mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png" > /dev/null
  [ "$(trap -p)" = "$before" ]
  [ -z "$(trap -p RETURN)" ]

  STUB_CAPTURE_FAIL=1 STUB_WINDOWS="$ONE" mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/m.png" 2> /dev/null || true
  [ "$(trap -p)" = "$before" ]
  [ -z "$(trap -p RETURN)" ]

  STUB_MINIMISED=1 STUB_WINDOWS="$ONE" mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/o.png" 2> /dev/null || true
  [ "$(trap -p)" = "$before" ]
  [ -z "$(trap -p RETURN)" ]
  [ -z "$(ls -A "$WINTEMP")" ]
}

@test "a missing helper script is an error for both --list and a capture, and PowerShell is never called" {
  MT_WIN_SHOT_POWERSHELL="$BATS_TEST_TMPDIR/missing.ps1"
  STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' --list
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Helper not found: ${BATS_TEST_TMPDIR}/missing.ps1"* ]]
  [ -z "$output" ]

  STUB_WINDOWS="$ONE" run --separate-stderr mt-win-screenshot '*Notepad*' -o "$BATS_TEST_TMPDIR/out/n.png"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Helper not found"* ]]
  [ ! -s "$CALLS" ]
}
