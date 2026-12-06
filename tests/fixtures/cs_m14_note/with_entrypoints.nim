## A program with nim-entrypoints: ``main:`` owns the first argument and
## writes the program's one note, so ``cliOwnCommandLine`` hands it
## ``complete-request/1`` (written after ``import entrypoints`` and before
## ``main:``).

import clispec, clispec/program_note, entrypoints
import ./tool_cli

cliOwnCommandLine(Tool)

main:
  stderr.write("body\n")
  quit runTool(entryArgs())
