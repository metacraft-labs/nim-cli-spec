## A fixture of test_cs_m2_invalid_declarations_fail_to_compile: the line
## marked ``clispec-invalid`` makes this description invalid; the test
## compiles this file and expects the error below, then compiles it again
## without that line and expects success.
## expect: clispec: parameter 'files': repeated takes one occurrence per list element, so its type is a list (a seq), not string

import clispec

const model {.used.} = plainCliModel:
  pos name is string
  pos files is string, repeated = true  # clispec-invalid
