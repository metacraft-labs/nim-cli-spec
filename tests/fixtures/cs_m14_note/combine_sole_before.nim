## A non-combinable ``tests`` entry from another library, then the
## program's own command line: the compile stops at ``cliOwnCommandLine``,
## naming both, before clispec adds its id to the note the library wrote.

import std/os
import clispec, clispec/program_note
import ./tool_cli, ./sole_tests

suite "s":
  echo "SOLE"

cliOwnCommandLine(Tool)

quit runTool(commandLineParams())
