## The control of the combining fixtures: the non-combinable library
## without clispec's own command line builds, and prints the entry points
## the program declared (``ENTRY <name> combinable=<bool> by=<by>``) while
## it is compiled.

import exec_protocols/registry
import ./sole_tests

suite "a":
  echo "SOLE a"

static:
  for e in programEntries():
    echo "ENTRY ", e.name, " combinable=", e.combinable, " by=", e.by
