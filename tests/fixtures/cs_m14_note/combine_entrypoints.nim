## The program's own command line with nim-entrypoints, whose ``main:``
## declares ``main`` too: the program has one entry, ``main``. Prints the
## entry points the program declared (``ENTRY <name> combinable=<bool>
## by=<by>``) while it is compiled.

import clispec, clispec/program_note, entrypoints
import exec_protocols/registry
import ./tool_cli

cliOwnCommandLine(Tool)

main:
  stderr.write("body\n")
  quit runTool(entryArgs())

static:
  for e in programEntries():
    echo "ENTRY ", e.name, " combinable=", e.combinable, " by=", e.by
