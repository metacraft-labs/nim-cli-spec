## A program with nim-entrypoints' self-description entries: built with
## ``-d:entrypoint=main,complete``, or with no define (``describeProgram``
## enables its entries by default), the ``complete`` entry answers
## ``complete-request/1``; built with ``main`` alone (``-d:entrypoint=main``),
## ``main`` does, through clispec's parser. Either way the note lists the id
## once.

import clispec, clispec/program_note, entrypoints, entrypoints/[clispec, describe]

cliProgramWithEntryPoint(Tool, "tool"):
  help "A fixture program"
  boolFlag verbose is bool, short = 'v', help = "Talk more"
  subcmd "build", help = "Build a project":
    flag mode is string, values = ["debug", "release"], help = "Build mode"
    pos target is string, required = false, help = "What to build"

describeProgram(Tool)

cliOwnCommandLine(Tool)

main:
  stderr.write("body\n")
  try:
    discard Tool.load(entryArgs())
    stdout.write("ran\n")
  except CliCompletionRequest as e:
    stderr.write("answered by load\n")
    stdout.write(e.text)
  except CliHelpRequest as e:
    stdout.write(e.text)
  except CliUsageError as e:
    Tool.printError(e)
    quit e.exitCode
