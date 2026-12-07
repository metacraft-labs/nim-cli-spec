## The program test_cs_m8d_command_hand_back and e2e_cs_m8d_shell_hand_back
## complete: its command-line tails hand completion back to the shell.
##
## ``hbk exec [-q] -- <command> <args>...`` and ``hbk run <command>
## <args>...`` take another command line (``completeAs = command``);
## ``hbk record [--out <file>] <program> -- <args>...`` takes the arguments
## of ``<program>`` (``completeAs = argumentsOf(program)``). ``hbk capture
## [--out <file>] <program> <args>... [-- <args>...]`` takes them in a
## ``repeated`` positional, so its words after ``--`` only are handed back
## (``completeAs = argumentsOf(program)`` on a ``repeated`` positional).
##
## ``hbk completion <shell>`` prints the shell's completion script. Any
## other command line is parsed and its words are printed as
## ``ARGV:<word><word>...`` followed by ``OK`` or the usage error, which is
## what the end-to-end test reads to see what the shell completed.

import std/os

import clispec

cliProgram(Hbk, "hbk", exported = true):
  help "A command hand-back fixture"
  subcmd "exec", help = "Run a command":
    boolFlag quiet is bool, short = 'q', help = "Say nothing"
    pos command is seq[string], afterSeparator = true, completeAs = command,
      help = "The command line to run"
  subcmd "record", help = "Record a program":
    flag out is string, help = "Where the trace goes"
    pos program is string, help = "The program to record"
    pos args is seq[string], afterSeparator = true, required = false,
      completeAs = argumentsOf(program), help = "The program's arguments"
  subcmd "capture", help = "Capture a program":
    flag out is string, help = "Where the capture goes"
    pos program is string, help = "The program to capture"
    pos args is seq[string], repeated = true, required = false,
      completeAs = argumentsOf(program), help = "The program's arguments"
  subcmd "run", help = "Run the rest of the line":
    pos command is seq[string], rest = true, completeAs = command

proc main(): int =
  let args = commandLineParams()
  if args.len == 2 and args[0] == "completion":
    var shell: CliShell
    if not cliParseShell(args[1], shell):
      stderr.writeLine "hbk: unknown shell ", args[1]
      return 2
    stdout.write Hbk.completionScript(shell)
    return 0
  var shown = "ARGV:"
  for a in args:
    shown.add("<" & a & ">")
  try:
    discard Hbk.load(args)
  except CliHelpRequest as e:
    stdout.write e.text
    return 0
  except CliUsageError as e:
    echo shown, " ERROR ", e.msg
    return e.exitCode
  echo shown, " OK"
  0

when isMainModule:
  quit main()
