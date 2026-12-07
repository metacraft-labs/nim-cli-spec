## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## expect: clispec: parameter 'target': completeAs hands the rest of the command line to another command, so it applies to a `rest` or `afterSeparator` positional, or to a `repeated` one for the words after --

import clispec

const model {.used.} = plainCliModel:
  pos target is string, completeAs = command  # clispec-invalid
  pos targets is seq[string], afterSeparator = true, completeAs = command
