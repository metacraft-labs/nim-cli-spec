## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## `completeAs` on a `repeated` positional applies to the words after
## `--`, which the command's `rest` positional takes instead.
## expect: clispec: parameter 'args': completeAs on a repeated positional applies to the words after --, but 'tail' takes them (it is rest)

import clispec

const model {.used.} = plainCliModel:
  subcmd "record":
    pos program is string
    pos args is seq[string], repeated = true, required = false, completeAs = argumentsOf(program)
    pos tail is seq[string], rest = true  # clispec-invalid
