## The program's own command line with ``std/unittest`` tests and no other
## library. Under a compiler whose ``std/unittest`` has a test-only mode,
## a ``-d:entrypoint=tests`` build makes the first ``suite`` declare the
## entry ``tests``, which cannot be combined with any other: the program
## holds no ``main`` then, so ``cliOwnCommandLine`` declares nothing and
## the program compiles, its note listing ``std/unittest``'s test protocol
## alone. A classic build (no define) declares ``main`` and lists
## ``complete-request/1``. Prints the entry points the program declared
## (``ENTRY <name> combinable=<bool> by=<by>``) while it is compiled.

import std/unittest
import clispec, clispec/program_note
import exec_protocols/registry
import ./tool_cli

cliOwnCommandLine(Tool)

suite "unittest_tests":
  test "passes":
    check true

static:
  for e in programEntries():
    echo "ENTRY ", e.name, " combinable=", e.combinable, " by=", e.by
