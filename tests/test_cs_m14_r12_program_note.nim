## test_cs_m14_r12_program_note: a program whose own command line is a
## clispec description lists ``complete-request/1`` in its Executable
## Protocol Note and answers ``--exec-protocol=complete-request/1`` as it
## answers its completion word; any other description writes nothing.
##
## The fixtures in ``tests/fixtures/cs_m14_note/`` share one description
## (``tool_cli.nim``, exported from a module of its own) and are built with
## the compiler that built this test; each built binary's note is read back
## with nim-exec-protocols' reader, never by running the binary, and the
## binaries are then run:
##
## * ``plain``: names the description (``cliOwnCommandLine(Tool)``) without
##   nim-entrypoints. One note, read from its section, listing
##   ``complete-request/1``. Its answer to
##   ``--exec-protocol=complete-request/1 <shell> ...`` equals its answer to
##   ``__complete <shell> ...`` byte for byte, for every shell, and is not
##   empty (so the equality is not two empty answers). An id it does not
##   answer (another protocol, another major of this one, an empty id) as
##   the first argument exits 64 (``EX_USAGE``) before the program's code
##   below the statement runs, naming the id and what it answers on standard
##   error, with nothing on standard output, as the note's spec sets for a
##   producer. The protocol argument later on the command line is an
##   ordinary argument (a usage error, 2).
## * ``disabled``: ``cliOwnCommandLine(Tool, disableCompletionEntry =
##   true)`` with the same option given to ``load``: one note listing no
##   protocol, and both ``--exec-protocol=complete-request/1`` (64) and
##   ``__complete`` (an ordinary, rejected word) get no completion answer.
## * ``unnamed`` (negative control of ``plain``): the same program without
##   the statement. No note, and an unanswered protocol id is an ordinary
##   unknown flag (2), so the note and the 64 come from the statement.
## * ``from_library``: the statement written in an imported module
##   (``names_itself.nim``), not the main module: no note.
## * ``with_entrypoints``: nim-entrypoints' ``main:`` owns the note. Exactly
##   one note, listing the id once; the request reaches clispec's parser
##   (``load`` answers it, which the fixture reports on standard error), with
##   the completion word's answer; an unanswered id exits 64.
## * ``entrypoints_after``: the statement BEFORE ``import entrypoints``.
##   clispec writes the note, and ``main:`` (``main`` alone, which answers
##   exactly that note's ids) writes nothing more: exactly one note, the id
##   once, answered by clispec's parser byte for byte, an unanswered id 64.
##   ``entrypoints_after_tests``, the same with the tests entry built in:
##   the compile stops at ``main:``, naming the statement and the fix
##   (import ``entrypoints`` before it); built with ``main`` alone it
##   compiles, with one note (control). Negative control of the order: the
##   same program with the import first (``with_entrypoints``).
## * ``imported_with_entrypoints``: the statement in an imported module of
##   a program with nim-entrypoints adds nothing: its one note lists no
##   protocol, and the id is refused with 64.
## * ``with_describe``: nim-entrypoints with its ``complete`` entry
##   (``-d:entrypoint=main,complete``): one note, the id once, answered by
##   the entry with the same text; built with ``main`` alone, ``main``
##   answers through clispec's parser.
##
## Combining entry points: ``cliOwnCommandLine`` declares the entry point
## ``main``, combinable, in nim-exec-protocols' registry, before it adds an
## id or writes the note, in every build (no define, and
## ``-d:entrypoint=tests``):
##
## * ``combine_entries``: one entry, ``main``, combinable, declared by
##   clispec, also with ``disableCompletionEntry = true``.
## * ``combine_entrypoints``: with nim-entrypoints, whose ``main:`` declares
##   ``main`` too, one entry, ``main`` (clispec's, the first), and the
##   program builds and runs.
## * ``combine_sole_after`` and ``combine_sole_before``: a non-combinable
##   ``tests`` entry from another library (``sole_tests.nim``), after and
##   before the statement: the compile stops, the message names both
##   entries, both declaring statements and their places, and no binary is
##   left. Control: ``combine_sole_alone``, the library without the
##   statement, builds with one entry. ``sole_tests.nim`` stands in for a
##   test framework whose tests entry cannot be combined (the one such
##   framework is a compiler's standard library, which clispec's tests
##   cannot depend on): it makes the registry calls such a framework makes,
##   and the registry and the compiler are real.
##
## Compile-time refusals: a type that is not a description, and a value of
## ``disableCompletionEntry`` other than ``true`` or ``false``.
##
## Clispec's core needs nothing beyond itself: ``core_only`` (``import
## clispec``, no note) is built and run with only clispec's ``src`` on the
## Nim path, and answers the protocol word as its completion word; every
## module of ``src/clispec/`` but ``program_note``, and the umbrella, pass
## ``nim check`` with that path. Negative control: the same path cannot
## build ``plain``, which imports ``clispec/program_note``, and the compiler
## names the missing ``exec_protocols``. ``CompleteRequestArgument``, which
## clispec writes out, equals nim-exec-protocols' spelling.
##
## The note's format and the reader are nim-exec-protocols'; the processes,
## files and the compiler are real, so nothing is mocked.

import std/[base64, os, osproc, streams, strutils, tempfiles, unittest]
import ./deps
import clispec, clispec/program_note
import exec_protocols

const
  testsDir = currentSourcePath().parentDir()
  srcDir = testsDir.parentDir() / "src"
  fixturesDir = testsDir / "fixtures" / "cs_m14_note"
  protocolWord = "--exec-protocol=complete-request/1"
  bashWordBreaks = " \t\n\"'><=;|&(:"

type Run = object
  output, errors: string
  code: int

proc compilerExe(): string =
  result = getCurrentCompilerExe()
  if not fileExists(result):
    result = findExe("nim")

let scratch = createTempDir("clispec_cs_m14_note_", "")

proc nimArgs(command, name: string; entrypoints: bool;
             defines: openArray[string] = [];
             execProtocols = true): seq[string] =
  ## The compiler's command line: clispec's ``src``, nim-exec-protocols
  ## unless ``execProtocols`` is false, and nim-entrypoints when asked.
  result = @[compilerExe(), command, "--hints:off", "--skipParentCfg",
    "--skipUserCfg", "--path:" & srcDir]
  if execProtocols:
    result.add("--path:" & execProtocolsSrc())
  if entrypoints:
    result.add("--path:" & entrypointsSrc())
  for d in defines:
    result.add("-d:" & d)
  result.add("--nimcache:" & (scratch / ("nimcache_" & name & "_" &
    $defines.len)))

proc build(name: string; entrypoints = false;
           defines: openArray[string] = []; output = name): string =
  ## Builds the fixture ``name`` into the scratch directory as ``output``.
  result = scratch / addFileExt(output, ExeExt)
  let (text, code) = execCmdEx(quoteShellCommand(
    nimArgs("c", output, entrypoints, defines) &
    @["-o:" & result, fixturesDir / (name & ".nim")]))
  checkpoint(text)
  doAssert code == 0, "the fixture " & name & " does not compile:\n" & text

proc run(exe: string; args: varargs[string]): Run =
  ## Runs ``exe``; its outputs are small, so reading one pipe after the
  ## other cannot stall it.
  let p = startProcess(exe, args = @args, options = {})
  p.inputStream.close()
  result.output = p.outputStream.readAll()
  result.errors = p.errorStream.readAll()
  result.code = p.waitForExit()
  p.close()

const
  clispecBy = "clispec's cliOwnCommandLine (clispec/program_note)"
  soleBy = "sole_tests' suite (sole_tests)"

type Compiled = object
  text: string
    ## The compiler's output.
  code: int
  entries: seq[string]
    ## The ``ENTRY ...`` lines the fixture printed while it was compiled.

proc entryLine(name: string; combinable: bool; by: string): string =
  "ENTRY " & name & " combinable=" & $combinable & " by=" & by

proc compiled(name: string; entrypoints: bool;
              defines: openArray[string] = []): Compiled =
  ## Compiles the fixture ``name`` into the scratch directory, whatever the
  ## outcome (a binary an earlier run left is removed first).
  let exe = scratch / addFileExt(name, ExeExt)
  if fileExists(exe):
    removeFile(exe)
  (result.text, result.code) = execCmdEx(quoteShellCommand(
    nimArgs("c", name, entrypoints, defines) &
    @["-o:" & exe, fixturesDir / (name & ".nim")]))
  checkpoint(result.text)
  for line in result.text.splitLines():
    if line.startsWith("ENTRY "):
      result.entries.add(line)

# The checking helpers below are templates, not procedures: `check` marks
# the test that runs it as failed only when it expands inside the test's
# body (in a procedure it only sets the exit code, and the test reads OK).

template note(exe: string): ExecProtocols =
  ## The binary's note, read from its file.
  block:
    let found = readExecProtocols(exe)
    checkpoint("note of " & exe & ": ids " & $found.ids & ", documents " &
      $found.documents.len & ", diagnostics " & $found.diagnosticLines)
    check found.diagnostics.len == 0
    found

proc requests(): seq[seq[string]] =
  ## One completion request per shell, each with a non-empty answer from the
  ## fixture's description (the value of ``--mode`` starting with ``r``).
  @[@["bash", bashWordBreaks, "tool build --mode r"],
    @["zsh", "build", "--mode", "r"],
    @["fish", "build", "--mode", "r"],
    @["powershell", ":" & encode("build"), ":" & encode("--mode"),
      ":" & encode("r")],
    @["pwsh", ":" & encode("build"), ":" & encode("--mode"),
      ":" & encode("r")]]

template checkSameAnswers(exe: string; byLoad: bool) =
  ## The protocol form answers each request with the completion word's
  ## answer, byte for byte; ``byLoad``: clispec's parser answered it.
  for request in requests():
    let byWord = run(exe, @["__complete"] & request)
    let byProtocol = run(exe, @[protocolWord] & request)
    checkpoint(request[0] & ": word " & byWord.output.escape & ", protocol " &
      byProtocol.output.escape & byProtocol.errors.escape)
    check byWord.code == 0
    check byProtocol.code == 0
    check byWord.output.len > 0
    check "release" in byProtocol.output
    check byProtocol.output == byWord.output
    check ("answered by load" in byProtocol.errors) == byLoad
  # An unknown shell: an empty answer and 0.
  check run(exe, protocolWord, "tcsh", "x") == Run(code: 0,
    errors: (if byLoad: "body\nanswered by load\n" else: ""))

template checkRefused(exe, id: string; answered: string) =
  ## ``--exec-protocol=<id>`` first: 64, before the program's code runs.
  let r = run(exe, "--exec-protocol=" & id, "zsh", "x")
  checkpoint(r.errors)
  check r.code == 64
  check r.output == ""
  check ("'" & id & "'") in r.errors
  check answered in r.errors
  check "body" notin r.errors

suite "test_cs_m14_r12_program_note":

  test "the protocol word is a completion request in-process":
    check CompleteRequestArgument == execProtocolArgument(
      completeRequestProtocol)
    check cliIsCompletionRequest([protocolWord, "zsh"])
    check cliIsCompletionRequest(["__complete", "zsh"])
    check not cliIsCompletionRequest([protocolWord, "zsh"],
      CliOptions(disableCompletionEntry: true))
    check not cliIsCompletionRequest(["x", protocolWord])
    check not cliIsCompletionRequest(["--exec-protocol=help-json/1"])
    check cliIsCompletionRequest([protocolWord, "zsh"],
      CliOptions(completionEntry: "__other"))
    check cliProtocolRefusal([protocolWord], ["complete-request/1"],
      "t") == ""
    check cliProtocolRefusal(["build"], [], "t") == ""
    check cliProtocolRefusal([], [], "t") == ""
    check cliProtocolRefusal(["--exec-protocol=test/1"],
      ["complete-request/1"], "t") == "t: this program does not answer " &
      "the protocol 'test/1'; it answers: complete-request/1 (its " &
      "Executable Protocol Note lists them)"
    check cliProtocolRefusal([protocolWord], [], "t") ==
      "t: this program does not answer the protocol " &
      "'complete-request/1'; it answers no protocol"

  test "a plain clispec program lists complete-request/1 and answers it":
    let exe = build("plain")
    let n = note(exe)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    if n.documents.len == 1:
      check n.documents[0].ids == @["complete-request/1"]
      check n.documents[0].source != nsScan
    checkSameAnswers(exe, byLoad = true)

  test "a plain clispec program refuses an id it does not answer with 64":
    let exe = build("plain")
    for id in ["help-json/1", "test/1", "complete-request/2", "", "x"]:
      checkRefused(exe, id, "it answers: complete-request/1")
    # Not the first argument: an ordinary argument, rejected as such.
    let later = run(exe, "build", "--exec-protocol=help-json/1")
    check later.code == 2
    check "body" in later.errors
    # The program still runs with its ordinary arguments.
    check run(exe, "build", "--mode", "debug").output == "ran\n"

  test "disableCompletionEntry: a note listing nothing, no protocol answer":
    let exe = build("disabled")
    let n = note(exe)
    check n.ids.len == 0
    check n.documents.len == 1
    if n.documents.len == 1:
      check n.documents[0].ids.len == 0
    checkRefused(exe, "complete-request/1", "it answers no protocol")
    let byWord = run(exe, "__complete", "zsh", "build", "--mode", "r")
    check byWord.code == 2
    check "release" notin byWord.output

  test "negative control: the same program without the statement":
    let exe = build("unnamed")
    let n = note(exe)
    check n.ids.len == 0
    check n.documents.len == 0
    # Nothing refuses the id: the parser rejects an unknown flag.
    let r = run(exe, "--exec-protocol=help-json/1")
    check r.code == 2
    check "body" in r.errors
    # The parser still takes the protocol word as a completion request.
    let answer = run(exe, protocolWord, "zsh", "build", "--mode", "r")
    check answer.output == "release\n"

  test "the statement in a module that is not the main module does nothing":
    let exe = build("from_library")
    let n = note(exe)
    check n.ids.len == 0
    check n.documents.len == 0
    check run(exe, "--exec-protocol=help-json/1").code == 2

  test "with nim-entrypoints: one note, and main's parser answers":
    let exe = build("with_entrypoints", entrypoints = true)
    let n = note(exe)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    if n.documents.len == 1:
      check n.documents[0].ids == @["complete-request/1"]
    checkSameAnswers(exe, byLoad = true)
    # nim-entrypoints refuses the ids nobody answers.
    let r = run(exe, "--exec-protocol=help-json/1")
    check r.code == 64
    check "body" notin r.errors
    check run(exe, "build").output == "ran\n"

  test "the statement before `import entrypoints`: still one note":
    let exe = build("entrypoints_after", entrypoints = true)
    let n = note(exe)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    if n.documents.len == 1:
      check n.documents[0].ids == @["complete-request/1"]
      check n.documents[0].source != nsScan
    checkSameAnswers(exe, byLoad = true)
    # The answer is the plain program's, byte for byte.
    let plain = build("plain")
    for request in requests():
      check run(exe, @[protocolWord] & request).output ==
        run(plain, @[protocolWord] & request).output
    for id in ["help-json/1", "test/1", "complete-request/2"]:
      checkRefused(exe, id, "it answers: complete-request/1")
    check run(exe, "build").output == "ran\n"

  test "before `import entrypoints`, an entry's id stops the compile":
    let name = "entrypoints_after_tests"
    let (text, code) = execCmdEx(quoteShellCommand(
      nimArgs("c", name & "_tests", true, ["entrypoint=main,tests"]) &
      @["-o:" & (scratch / addFileExt(name & "_tests", ExeExt)),
        fixturesDir / (name & ".nim")]))
    checkpoint(text)
    check code != 0
    check "nim-entrypoints writes this program's Executable Protocol " &
      "Note, listing test/1, complete-request/1, but clispec's " &
      "cliOwnCommandLine(Tool) already wrote it at " in text
    check (name & ".nim(10, 19), listing complete-request/1") in text
    check "import entrypoints (or a module that imports it) before " in text
    # Control: built with `main` alone, it compiles with one note.
    let mainOnly = build(name, entrypoints = true, output = name & "_main")
    let n = note(mainOnly)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1

  test "the statement in an imported module of a nim-entrypoints program":
    let exe = build("imported_with_entrypoints", entrypoints = true)
    let n = note(exe)
    check n.ids.len == 0
    check n.documents.len == 1
    checkRefused(exe, "complete-request/1", "it answers no protocol")

  test "with nim-entrypoints' complete entry: one note, the id once":
    let both = build("with_describe", entrypoints = true,
      ["entrypoint=main,complete"], output = "with_describe_complete")
    var n = note(both)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    if n.documents.len == 1:
      check n.documents[0].ids == @["complete-request/1"]
    # The entry answers, with the text clispec's parser would give.
    checkSameAnswers(both, byLoad = false)
    let mainOnly = build("with_describe", entrypoints = true,
      output = "with_describe_main")
    n = note(mainOnly)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    checkSameAnswers(mainOnly, byLoad = true)

  test "the statement declares main, combinable, in every build":
    # The last: with `disableCompletionEntry = true`, which adds no id
    # (`entrypoint=main` only keeps the scratch cache of each build apart).
    for defines in [newSeq[string](), @["entrypoint=tests"],
                    @["entrypoint=main", "combineNoCompletion"]]:
      checkpoint($defines)
      let e = compiled("combine_entries", false, defines)
      check e.code == 0
      check e.entries == @[entryLine("main", true, clispecBy)]

  test "with nim-entrypoints' main: one entry, main":
    let e = compiled("combine_entrypoints", true)
    check e.code == 0
    check e.entries == @[entryLine("main", true, clispecBy)]
    let exe = scratch / addFileExt("combine_entrypoints", ExeExt)
    check run(exe, "build").output == "ran\n"
    check note(exe).ids == @["complete-request/1"]

  test "a non-combinable entry with the statement stops, either order":
    for (name, line) in [("combine_sole_after", "(11, 7)"),
                         ("combine_sole_before", "(9, 7)")]:
      for defines in [newSeq[string](), @["entrypoint=tests"]]:
        checkpoint(name & " " & $defines)
        let r = compiled(name, false, defines)
        check r.code != 0
        check not fileExists(scratch / addFileExt(name, ExeExt))
        let (newBy, newName, oldBy, oldName) =
          if name == "combine_sole_after":
            (soleBy, "tests", clispecBy, "main")
          else:
            (clispecBy, "main", soleBy, "tests")
        check (newBy & " declares the entry point '" & newName & "' at ") in
          r.text
        check (", but " & oldBy & " already declared the entry point '" &
          oldName & "' at ") in r.text
        check (name & ".nim" & line) in r.text
        check ("'tests' (" & soleBy & ") cannot be combined with any other " &
          "entry point in one executable; give it an executable of its " &
          "own, one that does not also have the entry point 'main' " &
          "declared by " & clispecBy) in r.text

  test "the control: the non-combinable library alone builds":
    let e = compiled("combine_sole_alone", false, ["entrypoint=tests"])
    check e.code == 0
    check e.entries == @[entryLine("tests", false, soleBy)]
    let exe = scratch / addFileExt("combine_sole_alone", ExeExt)
    check note(exe).ids == @["test/1"]
    check run(exe).output == "SOLE a\n"

  test "the statement refuses what is not a description at compile time":
    for (name, message) in [
        ("not_a_description", "NotOne is not a clispec description"),
        ("bad_argument", "disableCompletionEntry must be true or false")]:
      let (text, code) = execCmdEx(quoteShellCommand(
        nimArgs("check", name, false) & @[fixturesDir / (name & ".nim")]))
      checkpoint(text)
      check code != 0
      check message in text

suite "clispec's core needs nothing beyond itself":

  test "a program without the note builds with clispec alone on the path":
    let exe = scratch / addFileExt("core_only", ExeExt)
    let (text, code) = execCmdEx(quoteShellCommand(
      nimArgs("c", "core_only", false, execProtocols = false) &
      @["-o:" & exe, fixturesDir / "core_only.nim"]))
    checkpoint(text)
    check code == 0
    check "exec_protocols" notin text
    if code == 0:
      check note(exe).documents.len == 0
      let words = @["zsh", "build", "--mode", "r"]
      let byProtocol = run(exe, @[protocolWord] & words)
      check byProtocol.code == 0
      check byProtocol.output == "release\n"
      check byProtocol.output == run(exe, @["__complete"] & words).output

  test "every module but program_note checks with clispec alone":
    var modules = @[srcDir / "clispec.nim"]
    for f in walkFiles(srcDir / "clispec" / "*.nim"):
      if f.extractFilename != "program_note.nim":
        modules.add(f)
    check modules.len >= 18
    for m in modules:
      let (text, code) = execCmdEx(quoteShellCommand(
        nimArgs("check", "core_check", false, execProtocols = false) & @[m]))
      checkpoint(m & ":\n" & text)
      check code == 0

  test "negative control: the note module needs nim-exec-protocols":
    let (text, code) = execCmdEx(quoteShellCommand(
      nimArgs("check", "note_without_dep", false, execProtocols = false) &
      @[fixturesDir / "plain.nim"]))
    checkpoint(text)
    check code != 0
    check "cannot open file: exec_protocols" in text

removeDir(scratch)
