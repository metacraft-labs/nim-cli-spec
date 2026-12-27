## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## expect: clispec: parameter 'command': completeAs is `command`, `values` or `argumentsOf(<positional>)`, got: shell

import clispec

const model {.used.} = plainCliModel:
  pos command is seq[string], afterSeparator = true, completeAs = shell  # clispec-invalid
  pos other is seq[string], afterSeparator = true, completeAs = command
