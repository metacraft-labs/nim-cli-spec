## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## expect: clispec: parameter 'args': completeAs = argumentsOf(program), but 'program' is not a positional that takes one word

import clispec

const model {.used.} = plainCliModel:
  subcmd "record":
    flag program is string
    pos args is seq[string], afterSeparator = true, completeAs = argumentsOf(program)  # clispec-invalid
  subcmd "replay":
    pos program is string
    pos args is seq[string], afterSeparator = true, completeAs = argumentsOf(program)
