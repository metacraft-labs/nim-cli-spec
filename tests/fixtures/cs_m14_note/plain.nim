## A program whose own command line is a clispec description, without
## nim-entrypoints: it names the description, so it writes the note itself
## and refuses an unanswered ``--exec-protocol=<id>``. A second description
## (another program's command line) is in it too and is not named.

import std/os
import clispec, clispec/program_note
import ./tool_cli

cliProgram(Other, "other"):
  flag level is int, values = [1, 2]

cliOwnCommandLine(Tool)

stderr.write("body\n")
discard Other.load(@["--level", "1"])
quit runTool(commandLineParams())
