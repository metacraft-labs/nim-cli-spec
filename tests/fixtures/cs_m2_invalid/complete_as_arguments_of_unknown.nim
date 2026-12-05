## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## expect: clispec: parameter 'args': completeAs = argumentsOf(programme), which is not a positional of

import clispec

const model {.used.} = plainCliModel:
  subcmd "record":
    pos program is string
    pos args is seq[string], afterSeparator = true, completeAs = argumentsOf(programme)  # clispec-invalid
  subcmd "replay":
    pos program is string
    pos args is seq[string], afterSeparator = true, completeAs = argumentsOf(program)
