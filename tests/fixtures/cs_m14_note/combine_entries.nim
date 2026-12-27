## The program's own command line without nim-entrypoints: prints the entry
## points the program declared (``ENTRY <name> combinable=<bool> by=<by>``)
## while it is compiled. With ``-d:combineNoCompletion`` the statement
## passes ``disableCompletionEntry = true``, and ``load`` the same option.

import std/os
import clispec, clispec/program_note
import exec_protocols/registry
import ./tool_cli

when defined(combineNoCompletion):
  cliOwnCommandLine(Tool, disableCompletionEntry = true)
  let options = CliOptions(disableCompletionEntry: true)
else:
  cliOwnCommandLine(Tool)
  let options = CliOptions()

static:
  for e in programEntries():
    echo "ENTRY ", e.name, " combinable=", e.combinable, " by=", e.by

quit runTool(commandLineParams(), options)
