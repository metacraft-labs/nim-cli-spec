## Reports, while it is checked, whether the build holds the entry point
## ``main`` by clispec's reading of the defines (``cliOwnCommandLineInBuild``)
## and, under ``-d:probeEntrypoints``, by nim-entrypoints' own
## (``"main" in enabledEntries``). Both read the same ``-d:`` flags in one
## compile, so the test compares the two libraries' code, not a copy of
## either rule. nim-entrypoints refuses some spellings when it is imported;
## the compile then stops with its message, and the test checks clispec's
## reading in a compile without it.

import clispec/program_note

when defined(probeEntrypoints):
  import entrypoints
  static:
    echo "ENTRYPOINTS_HOLDS_MAIN ", "main" in enabledEntries

static:
  echo "CLISPEC_HOLDS_MAIN ", cliOwnCommandLineInBuild
