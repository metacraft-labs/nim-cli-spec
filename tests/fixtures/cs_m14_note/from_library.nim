## A program that imports names_itself.nim and does not name a command line
## of its own: it carries no note.

import std/os
import ./tool_cli
import ./names_itself

doAssert libraryReady()
stderr.write("body\n")
quit runTool(commandLineParams())
