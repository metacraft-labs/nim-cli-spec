## nim check fails: disableCompletionEntry takes true or false.
import clispec

cliProgram(Tool, "tool"):
  boolFlag verbose is bool

cliOwnCommandLine(Tool, disableCompletionEntry = maybe)
