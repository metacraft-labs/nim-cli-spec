## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## A `seq` positional that is not `repeated` takes one word (a list), so
## nothing after it is another command's.
## expect: clispec: parameter 'targets': completeAs hands the rest of the command line to another command, so it applies to a `rest` or `afterSeparator` positional, or to a `repeated` one for the words after --

import clispec

const model {.used.} = plainCliModel:
  pos program is string
  pos targets is seq[string], separator = ",", completeAs = argumentsOf(program)  # clispec-invalid
  pos args is seq[string], repeated = true, required = false, completeAs = argumentsOf(program)
