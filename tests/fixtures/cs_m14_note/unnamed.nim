## The negative control of plain.nim: the same program without
## ``cliOwnCommandLine``. It writes no note and refuses nothing.

import std/os
import clispec
import ./tool_cli

cliProgram(Other, "other"):
  flag level is int, values = [1, 2]

stderr.write("body\n")
discard Other.load(@["--level", "1"])
quit runTool(commandLineParams())
