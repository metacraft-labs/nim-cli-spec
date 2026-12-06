## A program with nim-entrypoints whose statement comes BEFORE
## ``import entrypoints``: clispec cannot know nim-entrypoints will come, so
## it writes the note; ``main:`` (``main`` alone) answers exactly the ids
## that note lists, so it writes nothing more and the program carries one
## note.

import clispec, clispec/program_note
import ./tool_cli

cliOwnCommandLine(Tool)

import entrypoints

main:
  stderr.write("body\n")
  quit runTool(entryArgs())
