## The command line the cs_m14_note fixtures share, in a module of its own
## (``exported = true``), as a program whose description lives beside its
## main module has it. Naming it the program's own command line is the main
## module's business (``cliOwnCommandLine``), not this module's.

import clispec

cliProgram(Tool, "tool", exported = true):
  help "A fixture program"
  boolFlag verbose is bool, short = 'v', help = "Talk more"
  subcmd "build", help = "Build a project":
    flag mode is string, values = ["debug", "release"], help = "Build mode"
    pos target is string, required = false, help = "What to build"

proc runTool*(argv: seq[string]; options = CliOptions()): int =
  ## The fixtures' ``main``: parses ``argv`` with ``Tool``, prints ``ran``
  ## for a command line it accepts, the text of a help or completion
  ## request (and, for a completion request, ``answered by load`` on
  ## standard error, so a test sees which code answered), and a usage
  ## error's block with its exit code.
  try:
    discard Tool.load(argv, options)
    stdout.write("ran\n")
  except CliCompletionRequest as e:
    stderr.write("answered by load\n")
    stdout.write(e.text)
  except CliHelpRequest as e:
    stdout.write(e.text)
  except CliUsageError as e:
    Tool.printError(e)
    return e.exitCode
