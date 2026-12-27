## clispec — one declarative description of a command line.
##
## ``clispec/model`` is the typed model of a command tree; ``clispec/dsl``
## parses the ``cli:`` description language into it at compile time.
## ``clispec/program`` generates a program's typed configuration object, its
## argv parser (``clispec/parser``), its help (``clispec/help``) and its
## shell completion (``clispec/completion``, ``clispec/completion_scripts``)
## from a
## description, through the run-time tables of ``clispec/grammar``. See the
## README for the language, the generated API and how a consumer attaches
## its own declarations through the model's extension slots.
## ``clispec/completion_install`` says where each shell loads an installed
## completion script from, for a program's installer, and
## ``clispec/completion_register`` writes and removes those files and the
## rc or profile blocks that load them. ``clispec/redact`` gives the form
## in which an error quotes a word that holds a URL, with its login, query
## values and fragment hidden (``cliRedactWord``); ``cliShownWord`` of
## ``clispec/errors`` escapes the control characters after it.
##
## This module and every module it re-exports need nothing beyond the
## standard library. ``clispec/program_note`` (``cliOwnCommandLine``),
## which names the description that is the program's own command line and
## lists ``complete-request/1`` in the program's Executable Protocol Note,
## needs nim-exec-protocols, so it is not re-exported here: a program that
## writes the note imports it itself (``import clispec/program_note``).
##
## Configuration files and the environment are not read here: confutils,
## instantiated over a clispec description, adds them as sources and
## delegates the command line to this library.
import clispec/[model, dsl, errors, values, grammar, help, parser, program,
  candidates, completers, completion, completion_scripts, completion_install,
  completion_register, styles, render, config_check, splice, redact]
export model, dsl, errors, values, grammar, help, parser, program, candidates,
  completers, completion, completion_scripts, completion_install,
  completion_register, styles, render, config_check, splice, redact
