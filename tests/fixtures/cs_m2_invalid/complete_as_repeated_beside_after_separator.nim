## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## `completeAs` on a `repeated` positional applies to the words after
## `--`, which the command's `afterSeparator` positional takes instead.
## expect: clispec: parameter 'args': completeAs on a repeated positional applies to the words after --, but 'passed' takes them (it is afterSeparator)

import clispec

const model {.used.} = plainCliModel:
  subcmd "record":
    pos program is string
    pos args is seq[string], repeated = true, required = false, completeAs = argumentsOf(program)
    pos passed is seq[string], afterSeparator = true  # clispec-invalid
