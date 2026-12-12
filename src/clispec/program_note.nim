## The program's own command line, and the note that says it answers
## completion requests.
##
## A program can carry, in its own file, the list of the machine protocols it
## answers beside its ordinary command line: the Executable Protocol Note
## that `nim-exec-protocols <https://github.com/metacraft-labs/nim-exec-protocols>`_
## writes and reads. A tool reads the note without running the program, so
## it learns, for example, that the program answers shell completion
## requests (the protocol ``complete-request/1``) before it starts it.
##
## Clispec describes many command lines: the program's own, and those of the
## external tools a program runs. Only the program's own command line
## answers completion requests for the program, so the main module names
## that one description, once, after the description and before the code
## that parses the command line:
##
## .. code-block:: nim
##   import clispec
##   import clispec/program_note
##
##   cliProgram(Tool, "tool"):
##     flag jobs is int, default = 4
##
##   cliOwnCommandLine(Tool)
##
##   try:
##     discard Tool.load()
##   except CliHelpRequest as e:   # help and completion requests
##     Tool.printHelp(e)
##   except CliUsageError as e:
##     Tool.printError(e)
##     quit e.exitCode
##
## ``cliOwnCommandLine(Tool)`` then does three things in the program, in
## every build that holds the entry point ``main`` (see "Builds without
## ``main``" below):
##
## * It declares the program's own command line as the entry point
##   ``main`` in nim-exec-protocols' registry (``addProgramEntry``), as one
##   that can be combined with other entry points in one executable. Every
##   library that puts an entry point in a program declares it there, and
##   an entry point that cannot be combined with any other (a test
##   framework that owns a test program's arguments, say) stops the compile
##   when it meets this one, in either order, with a message that names
##   both. nim-entrypoints' ``main:`` declares the same ``main``, and the
##   two are one entry.
## * It lists ``complete-request/1`` in the program's one note. It adds the
##   id to the program's ids in nim-exec-protocols' registry
##   (``addProgramProtocol``), which the libraries that answer protocols on
##   the program's first argument share. When a library owns the note
##   (nim-entrypoints claims it when it is imported, and writes it in
##   ``main:``), that library writes the note with the id. Otherwise clispec
##   writes the note itself, listing the program's ids.
## * When clispec writes the note, it refuses, with exit code 64
##   (``EX_USAGE``) and a message on standard error, a first argument
##   ``--exec-protocol=<id>`` whose id the note does not list, before the
##   program's code below the statement runs. When a library owns the note,
##   that library refuses it.
##
## The request itself, ``<program> --exec-protocol=complete-request/1
## <shell> <arguments...>``, is answered by the generated ``load``
## (``clispec/completion``), as it answers the completion word
## ``__complete``, with the same options and the same answer.
##
## ``cliOwnCommandLine(Tool, disableCompletionEntry = true)`` is for a
## program that answers completion requests itself, or not at all, and
## passes ``CliOptions(disableCompletionEntry: true)`` to ``load``: the id
## is not added, so the note does not list it (written by clispec, it lists
## no protocol), and ``--exec-protocol=complete-request/1`` is refused like
## any other id. The two settings must agree: the note is written when the
## program is compiled, the option is read when it runs.
##
## Where to write it:
##
## * In the main module. Written in any other module it does nothing, so a
##   module that is a program on its own and is also imported by another
##   program (a test, say) names its command line only when it is the
##   program.
## * With nim-entrypoints, anywhere before ``main:``; after
##   ``import entrypoints`` is best. Written before that import, the
##   statement cannot know that nim-entrypoints will come (the compiler
##   reads the program in order and runs nothing at the end), so clispec
##   writes the note. ``main:`` then writes nothing more when the binary
##   answers exactly the ids that note lists (``main`` alone), and the
##   program still carries one note. When the binary would answer more (an
##   entry's id, such as the tests entry's ``test/2``), the compile stops at
##   ``main:`` with a message that names this statement and says to import
##   ``entrypoints`` before it. ``main:`` itself refuses an id added after
##   it.
##
## Builds without ``main``
## =======================
##
## An entry point is declared only when the build compiles it in. A build
## chooses its entries with nim-entrypoints' defines, and clispec reads them
## the way nim-entrypoints does (``cliBuildHoldsMain``): the build holds
## ``main`` when it names no entries (no ``-d:entrypoint``), when its
## ``-d:entrypoint=<name>[,<name>...]`` list names ``main``
## (``-d:entrypoint=main,tests`` included), and under
## ``-d:entrypointRuntime=off`` without a list. A test-only build
## (``-d:entrypoint=tests``, or ``-d:testutils_test_build`` without
## ``-d:entrypoint``) holds no ``main``: its arguments belong to its tests
## entry. In such a build
## ``cliOwnCommandLine`` declares no entry, adds no id, writes no note and
## refuses nothing, so a test framework whose tests entry cannot be combined
## with any other entry point compiles with it, and the program's note is
## the test framework's, or nim-entrypoints'. This holds with or without
## nim-entrypoints in the program. A bare ``-d:entrypoint`` names no entry
## and stops the compile at the statement. ``load`` does not read these
## defines: it answers the completion word, and
## ``--exec-protocol=complete-request/1``, in every build, wherever the
## program calls it.
##
## A program that imports nim-entrypoints and has no ``main:`` block has no
## note. A description that is not named this way (another program's
## command line) writes nothing and refuses nothing.
##
## This is the one module of clispec that needs another package,
## nim-exec-protocols, so the umbrella ``clispec`` does not re-export it: a
## program that names its own command line imports it itself, and a program
## that does not needs only clispec on its path.
##
## Imports: ``std/[macros, os, strutils]``; ``exec_protocols/ids`` for the
## protocol ids and the invocation form, and ``exec_protocols/registry``
## for the program's one note.

import std/[macros, os, strutils]
import exec_protocols/[ids, registry]

func cliProtocolRefusal*(argv, answered: openArray[string];
                         program: string): string =
  ## The message with which a program refuses ``argv`` (its arguments,
  ## without the program name) when it starts with ``--exec-protocol=<id>``
  ## and ``id`` is not in ``answered``; empty when the program goes on (no
  ## protocol argument first, or one it answers).
  if argv.len == 0:
    return ""
  var id = ""
  if not parseExecProtocolArgument(argv[0], id) or id in answered:
    return ""
  let which =
    if answered.len > 0: "it answers: " & answered.join(", ") &
      " (its Executable Protocol Note lists them)"
    else: "it answers no protocol"
  program & ": this program does not answer the protocol '" & id & "'; " &
    which

proc cliRefuseUnansweredProtocol*(answered: openArray[string];
                                  program: string) =
  ## Ends the process with 64 (``EX_USAGE``), after writing
  ## ``cliProtocolRefusal``'s message to standard error, when the process's
  ## arguments start with ``--exec-protocol=<id>`` and ``id`` is not in
  ## ``answered``; returns otherwise. ``cliOwnCommandLine`` calls it when the
  ## program starts.
  let message = cliProtocolRefusal(commandLineParams(), answered, program)
  if message.len > 0:
    try:
      stderr.writeLine(message)
      stderr.flushFile()
    except IOError:
      discard
    quit(exitUsage)

func cliBuildHoldsMain*(entrypoint, entrypointRuntime: string;
                        testutilsTestBuild: bool): bool =
  ## Whether a build holds the entry point ``main``, given the values of its
  ## defines ``-d:entrypoint`` and ``-d:entrypointRuntime`` ("" when not
  ## given) and whether it has ``-d:testutils_test_build``. The rule is
  ## nim-entrypoints' (its ``enabledEntries``), so the two libraries agree
  ## on every build:
  ##
  ## * a ``-d:entrypoint`` list holds ``main`` when one of its names,
  ##   stripped of whitespace, is ``main`` (``main``, ``main,tests``, ...),
  ##   and not otherwise (``tests``); the list decides whatever else is
  ##   given;
  ## * without a list, ``-d:entrypointRuntime=off`` is
  ##   ``-d:entrypoint=main``;
  ## * ``-d:testutils_test_build`` without either is
  ##   ``-d:entrypoint=tests``;
  ## * a build that names no entries holds ``main``.
  ##
  ## nim-entrypoints refuses some spellings when a program imports it (an
  ## empty or repeated name in the list, a list of several names without
  ## ``main``, ``-d:entrypointRuntime`` with any value but ``off`` or beside
  ## a list other than ``main``, a bare ``-d:entrypoint``). This function
  ## refuses none of them and reads each by the rules above, so a program
  ## without nim-entrypoints compiles with them. ``cliOwnCommandLine``
  ## refuses only a bare ``-d:entrypoint``, whose value (``true``) names no
  ## entry and would otherwise read as a build without ``main``.
  if entrypoint.len > 0:
    for part in entrypoint.split(','):
      if part.strip() == "main":
        return true
    return false
  if entrypointRuntime == "off":
    return true
  not testutilsTestBuild

const
  cliEntrypointDefine {.strdefine: "entrypoint".} = ""
    ## nim-entrypoints' ``-d:entrypoint=<name>[,<name>...]``.
  cliEntrypointRuntimeDefine {.strdefine: "entrypointRuntime".} = ""
    ## nim-entrypoints' ``-d:entrypointRuntime=off``.
  cliOwnCommandLineInBuild* = cliBuildHoldsMain(cliEntrypointDefine,
    cliEntrypointRuntimeDefine, defined(testutils_test_build))
    ## Whether this build holds the entry point ``main``, so that
    ## ``cliOwnCommandLine`` declares it, adds its id and writes the note
    ## (``cliBuildHoldsMain`` over this build's defines).

const cliOwnCommandLineBy* =
  "clispec's cliOwnCommandLine (clispec/program_note)"
  ## How ``cliOwnCommandLine`` names itself when it declares the entry
  ## ``main`` in nim-exec-protocols' registry: one text at every
  ## declaration, as the registry asks.

macro cliOwnNote(completion: static bool; T: untyped): untyped =
  ## The part of ``cliOwnCommandLine`` that runs in the main module only
  ## (the statement emits it under ``when isMainModule``, so in any other
  ## module it is never expanded and adds nothing to the program's ids).
  ## Declares the entry ``main``, then adds the ids to the program's ids
  ## and, when no library owns the note, writes it and refuses the ids it
  ## does not list. In a build that does not hold ``main`` it does none of
  ## this (``cliOwnCommandLineInBuild``).
  when cliEntrypointDefine == "true":
    # What Nim gives a bare `-d:entrypoint`; nim-entrypoints refuses it with
    # the same words, and a program without nim-entrypoints must not read
    # it as a build without `main` in silence.
    error("-d:entrypoint needs a name: -d:entrypoint=<name>[,<name>...]", T)
  if not cliOwnCommandLineInBuild:
    # A build without `main` (a test-only build): the program's arguments
    # belong to another entry, so clispec declares no entry, adds no id
    # and writes no note. An entry is declared only when it is compiled in.
    # (`if`, not `when`: a `when` would leave the rest of this body
    # unreachable in such a build, and the compiler would warn about it in
    # every program that imports this module.)
    return newStmtList()
  # The program's own command line is its `main` entry point, and it can
  # share the executable with other entry points: nim-entrypoints' `main`
  # is the same entry. It is declared first, before any id is added or the
  # note is written, so a program that combines it with an entry point
  # that cannot be combined (a test framework's entry that owns the
  # program's arguments) stops with the registry's message naming both.
  addProgramEntry("main", cliOwnCommandLineBy, true, T)
  let by = "clispec's cliOwnCommandLine(" & T.repr & ")"
  if completion:
    addProgramProtocol(completeRequestProtocol, by, T)
  if programNoteOwner() != "":
    # nim-entrypoints (or another owner) writes the note, with these ids,
    # and refuses the ids nobody answers.
    return newStmtList()
  let answered = programProtocols()
  result = newStmtList(programNote(by, answered, T))
  # An array literal of the ids; an empty one has no element type, so an
  # empty list is written as a typed empty sequence.
  var idList = nnkBracket.newTree()
  for id in answered:
    idList.add(newLit(id))
  let ids =
    if answered.len > 0: idList
    else: newCall(nnkBracketExpr.newTree(ident"newSeq", ident"string"))
  let program = newDotExpr(newCall(ident"cliGrammar", T), ident"program")
  result.add(newCall(bindSym"cliRefuseUnansweredProtocol", ids, program))

macro cliOwnCommandLine*(args: varargs[untyped]): untyped =
  ## Names the description ``T`` as the program's own command line:
  ## ``cliOwnCommandLine(T)`` or ``cliOwnCommandLine(T,
  ## disableCompletionEntry = true)``. See the module documentation.
  if args.len < 1 or args[0].kind notin {nnkIdent, nnkSym}:
    error("clispec: cliOwnCommandLine is written cliOwnCommandLine(<Type>" &
      "[, disableCompletionEntry = true]), naming the type of a cliProgram " &
      "description", args)
  let T = args[0]
  var completion = true
  for i in 1 ..< args.len:
    let a = args[i]
    if a.kind == nnkExprEqExpr and a[0].eqIdent("disableCompletionEntry"):
      if a[1].eqIdent("true"): completion = false
      elif a[1].eqIdent("false"): completion = true
      else:
        error("clispec: disableCompletionEntry must be true or false, got: " &
          a[1].repr, a[1])
    else:
      error("clispec: cliOwnCommandLine takes a type and " &
        "`disableCompletionEntry = true`, got: " & a.repr, a)
  let notDescription = "clispec: cliOwnCommandLine(" & T.repr & "): " &
    T.repr & " is not a clispec description visible here (no " &
    "cliGrammar(" & T.repr & ")); name the type a cliProgram generated, " &
    "with exported = true when it is generated in another module"
  result = nnkWhenStmt.newTree(nnkElifBranch.newTree(ident"isMainModule",
    newStmtList(
      nnkWhenStmt.newTree(
        nnkElifBranch.newTree(
          prefix(newCall(ident"compiles", newCall(ident"cliGrammar", T)),
            "not"),
          newStmtList(nnkPragma.newTree(nnkExprColonExpr.newTree(
            ident"error", newLit(notDescription))))),
        nnkElse.newTree(newCall(bindSym"cliOwnNote", newLit(completion),
          T))))))
