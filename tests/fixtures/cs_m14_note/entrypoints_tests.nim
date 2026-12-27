## The program's own command line with nim-entrypoints and its tests entry
## (``import entrypoints`` first). Built test-only (``-d:entrypoint=tests``)
## the binary holds no ``main``, so ``cliOwnCommandLine`` declares no entry
## and adds no id: the note is nim-entrypoints', listing the test protocol
## alone. Built with ``-d:entrypoint=main,tests`` it declares ``main`` and
## the note lists both ids. Prints the entry points the program declared
## (``ENTRY <name> combinable=<bool> by=<by>``) while it is compiled.

import clispec, clispec/program_note, entrypoints, entrypoints/tests
import exec_protocols/registry
import ./tool_cli

cliOwnCommandLine(Tool)

testCase "one":
  doAssert true

main:
  stderr.write("body\n")
  quit runTool(entryArgs())

static:
  for e in programEntries():
    echo "ENTRY ", e.name, " combinable=", e.combinable, " by=", e.by
