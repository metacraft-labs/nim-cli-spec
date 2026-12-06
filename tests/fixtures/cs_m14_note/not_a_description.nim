## nim check fails: the name is not a clispec description.
import clispec

type NotOne = object

cliOwnCommandLine(NotOne)
