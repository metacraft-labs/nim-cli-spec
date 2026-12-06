## A program that answers no completion request: it names its command line
## with ``disableCompletionEntry = true`` and passes the same option to
## ``load``.

import std/os
import clispec, clispec/program_note
import ./tool_cli

cliOwnCommandLine(Tool, disableCompletionEntry = true)

stderr.write("body\n")
quit runTool(commandLineParams(), CliOptions(disableCompletionEntry: true))
