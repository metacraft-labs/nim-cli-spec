## The program's own command line (``main``, combinable), then a
## non-combinable ``tests`` entry from another library: the compile stops
## at the library's ``suite``, naming both.

import std/os
import clispec, clispec/program_note
import ./tool_cli, ./sole_tests

cliOwnCommandLine(Tool)

suite "s":
  echo "SOLE"

quit runTool(commandLineParams())
