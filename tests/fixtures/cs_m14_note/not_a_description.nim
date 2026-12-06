## nim check fails: the name is not a clispec description.
import clispec, clispec/program_note

type NotOne = object

cliOwnCommandLine(NotOne)
