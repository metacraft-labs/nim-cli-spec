## As entrypoints_after.nim, with the tests entry: built with
## ``-d:entrypoint=main,tests`` the binary also answers the test protocol,
## which the note clispec already wrote does not list, so the compile stops at
## ``main:`` and says to import ``entrypoints`` before the statement. Built
## with ``main`` alone it compiles (the tests entry is not in the binary).

import clispec, clispec/program_note
import ./tool_cli

cliOwnCommandLine(Tool)

import entrypoints
import entrypoints/tests

testCase "one":
  doAssert true

main:
  stderr.write("body\n")
  quit runTool(entryArgs())
