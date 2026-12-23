#!/usr/bin/env bats
# ------------------------------------------
# Bats: a bare "! <command>" never fails a test
# ------------------------------------------

@test "no test file asserts with a bare '! <command>' line" {
  run grep -rnE '^[[:space:]]*![[:space:]]' "$BATS_TEST_DIRNAME" --include='*.bats'

  [ "$status" -eq 1 ]
}
