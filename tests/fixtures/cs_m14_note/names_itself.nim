## A library module that names ``Tool`` as its own command line, as a
## module that is also a program on its own would. Imported by another
## program (from_library.nim) it is not the main module, so it writes and
## refuses nothing there.

import clispec, clispec/program_note
import ./tool_cli

cliOwnCommandLine(Tool)

proc libraryReady*(): bool = true
