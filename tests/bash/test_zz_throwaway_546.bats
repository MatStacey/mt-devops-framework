#!/usr/bin/env bats

@test "throwaway: the macOS job must fail on a failing test" {
  [ "$(uname)" != "Darwin" ]
}
