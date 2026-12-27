## A program with nim-entrypoints that imports names_itself.nim, whose
## statement is not in the main module: it adds nothing, so the note
## nim-entrypoints writes lists no protocol.

import entrypoints
import ./tool_cli
import ./names_itself

main:
  doAssert libraryReady()
  stderr.write("body\n")
  quit runTool(entryArgs())
