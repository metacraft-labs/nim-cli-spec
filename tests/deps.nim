## Where the tests find the packages beside clispec: nim-exec-protocols,
## the dependency of the opt-in ``clispec/program_note`` (clispec's core
## needs none), which the tests import and add to the Nim path of the
## programs they build with that module, and nim-entrypoints, which one
## test builds programs with.
## Each is named by an environment variable (the dev shell sets both), else
## found as a checkout beside this one. A test that needs one and cannot find
## it fails, naming the variable; nothing is skipped.

import std/os

const repoDir = currentSourcePath().parentDir().parentDir()

proc depSrc(envVar, sibling, module: string): string =
  ## The ``src`` directory of a package: ``envVar``, else
  ## ``../<sibling>/src``; it must hold ``module``.
  result = getEnv(envVar)
  if result.len == 0:
    result = repoDir.parentDir() / sibling / "src"
  doAssert fileExists(result / module), sibling & " is not at " & result &
    ": set " & envVar & " to its src directory, or run inside the dev " &
    "shell (nix develop), which sets it"

proc execProtocolsSrc*(): string =
  ## nim-exec-protocols' ``src``: ``CLISPEC_EXEC_PROTOCOLS_PATH``, else a
  ## checkout beside this one.
  depSrc("CLISPEC_EXEC_PROTOCOLS_PATH", "nim-exec-protocols",
    "exec_protocols.nim")

proc entrypointsSrc*(): string =
  ## nim-entrypoints' ``src``: ``CLISPEC_ENTRYPOINTS_PATH``, else a checkout
  ## beside this one.
  depSrc("CLISPEC_ENTRYPOINTS_PATH", "nim-entrypoints", "entrypoints.nim")
