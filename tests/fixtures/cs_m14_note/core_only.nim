## A clispec program that does not write the note: it imports `clispec`
## alone, and is built with nothing but clispec's `src` on the Nim path, so
## it shows that clispec's core needs no other package. It still answers
## the completion request in both forms, which `load` recognises without
## nim-exec-protocols.

import std/os
import clispec

cliProgram(Tool, "tool"):
  boolFlag verbose is bool, short = 'v', help = "Talk more"
  subcmd "build", help = "Build a project":
    flag mode is string, values = ["debug", "release"], help = "Build mode"

try:
  discard Tool.load(commandLineParams())
  stdout.write("ran\n")
except CliCompletionRequest as e:
  stdout.write(e.text)
except CliHelpRequest as e:
  stdout.write(e.text)
except CliUsageError as e:
  Tool.printError(e)
  quit e.exitCode
