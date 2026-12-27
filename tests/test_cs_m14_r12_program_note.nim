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
##   (``-d:entrypoint=main,complete``, and with no define, where
##   ``describeProgram`` enables it by default): one note, the id once,
##   answered by the entry with the same text; built with ``main`` alone
##   (``-d:entrypoint=main``), ``main`` answers through clispec's parser.
##
## Combining entry points: ``cliOwnCommandLine`` declares the entry point
## ``main``, combinable, in nim-exec-protocols' registry, before it adds an
## id or writes the note, in every build that holds ``main``, and declares,
## adds and writes nothing in a build that does not (a test-only build). The
## rule is nim-entrypoints' (``cliBuildHoldsMain``, checked as a table):
##
## * ``combine_entries``: one entry, ``main``, combinable, declared by
##   clispec, with no define, ``-d:entrypoint=main``,
##   ``-d:entrypoint=main,tests``, ``-d:entrypointRuntime=off`` and with
##   ``disableCompletionEntry = true``; no entry under ``-d:entrypoint=tests``
##   and ``-d:testutils_test_build``. ``plain`` built test-only carries no
##   note and refuses no id (the parser rejects it as an unknown flag);
##   built ``main,tests`` it lists ``complete-request/1``. A bare
##   ``-d:entrypoint`` stops the compile.
## * ``combine_entrypoints``: with nim-entrypoints, whose ``main:`` declares
##   ``main`` too, one entry, ``main`` (clispec's, the first), and the
##   program builds and runs.
## * ``combine_sole_after`` and ``combine_sole_before``: a non-combinable
##   ``tests`` entry from another library (``sole_tests.nim``), after and
##   before the statement: the compile stops, the message names both
##   entries, both declaring statements and their places, and no binary is
##   left. Built test-only (``-d:entrypoint=tests``) the same programs
##   compile: the library's ``tests`` is the only entry, and the note is the
##   library's, listing the test protocol alone. Control:
##   ``combine_sole_alone``, the library without the statement, builds with
##   one entry. ``sole_tests.nim`` stands in for a
##   test framework whose tests entry cannot be combined (the one such
##   framework is a compiler's standard library, which clispec's tests
##   cannot depend on): it makes the registry calls such a framework makes,
##   and the registry and the compiler are real.
## * ``entrypoints_tests``: nim-entrypoints with its tests entry, built
##   test-only: no ``main``, and the note lists the test protocol alone;
##   built ``main,tests``: ``main`` declared by clispec and both ids.
## * ``unittest_tests``: ``std/unittest`` tests with the statement, built
##   with each compiler of the run (this test's and those in
##   ``CLISPEC_EXTRA_NIM``). Under a compiler whose ``std/unittest`` has a
##   test-only mode (a probe asks), the test-only build compiles, its one
##   entry is ``std/unittest``'s ``tests`` and its note lists one test
##   protocol and not ``complete-request/1``; under one without the mode the
##   test-only build compiles with no entry and no note. Every compiler's
##   classic build declares ``main`` and lists ``complete-request/1``. When
##   no compiler of the run has the mode, the test prints a ``SKIP-LOUD``
##   line saying the leg did not run, and fails when
##   ``CLISPEC_TEST_REQUIRE`` (a comma-separated list) names
##   ``unittest-test-only``.
## * ``holds_main_probe``: which builds hold ``main``, by clispec's reading
##   of the defines and by nim-entrypoints' own code in the same compile,
##   for every spelling of the defines: the two agree wherever
##   nim-entrypoints accepts the spelling, and clispec's reading of the
##   ones nim-entrypoints refuses is pinned.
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

import std/[base64, hashes, os, osproc, sequtils, streams, strutils,
  tempfiles, unittest]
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
             execProtocols = true; nim = ""): seq[string] =
  ## The compiler's command line: clispec's ``src``, nim-exec-protocols
  ## unless ``execProtocols`` is false, and nim-entrypoints when asked;
  ## ``nim`` is the compiler, this test's when empty.
  result = @[(if nim.len > 0: nim else: compilerExe()), command,
    "--hints:off", "--skipParentCfg",
    "--skipUserCfg", "--path:" & srcDir]
  if execProtocols:
    result.add("--path:" & execProtocolsSrc())
  if entrypoints:
    result.add("--path:" & entrypointsSrc())
  for d in defines:
    result.add("-d:" & d)
  result.add("--nimcache:" & (scratch / ("nimcache_" & name & "_" &
    $defines.len & "_" & $hash(nim & "|" & defines.join(",")))))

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
              defines: openArray[string] = []; nim = ""): Compiled =
  ## Compiles the fixture ``name`` into the scratch directory with ``nim``
  ## (this test's compiler when empty), whatever the outcome (a binary an
  ## earlier run left is removed first).
  let exe = scratch / addFileExt(name, ExeExt)
  if fileExists(exe):
    removeFile(exe)
  (result.text, result.code) = execCmdEx(quoteShellCommand(
    nimArgs("c", name, entrypoints, defines, nim = nim) &
    @["-o:" & exe, fixturesDir / (name & ".nim")]))
  checkpoint(result.text)
  for line in result.text.splitLines():
    if line.startsWith("ENTRY "):
      result.entries.add(line)

proc compilers(): seq[string] =
  ## This test's compiler and every ``nim`` in ``CLISPEC_EXTRA_NIM``
  ## (space-separated), each once.
  result = @[compilerExe()]
  for nim in getEnv("CLISPEC_EXTRA_NIM").splitWhitespace():
    if nim notin result:
      result.add(nim)

proc unittestHasTestOnlyMode(nim: string): bool =
  ## Whether ``nim``'s ``std/unittest`` has a test-only mode: such a
  ## ``std/unittest`` declares ``unittestTestOnly`` in a
  ## ``-d:entrypoint=tests`` build. A probe compile that fails for any
  ## other reason than its own assertion stops the test.
  let dir = scratch / "unittest_mode_probe"
  createDir(dir)
  let source = dir / "probe.nim"
  writeFile(source, "import std/unittest\n" &
    "static: doAssert declared(unittestTestOnly)\n")
  let (text, code) = execCmdEx(quoteShellCommand(
    nimArgs("check", "unittest_mode_probe", false, ["entrypoint=tests"],
      nim = nim) & @[source]))
  if code == 0:
    return true
  doAssert "declared(unittestTestOnly)" in text,
    "the probe for std/unittest's test-only mode failed for another " &
    "reason:\n" & text
  false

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
      "Note, listing " & testProtocol & ", complete-request/1, but clispec's " &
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
    # No define: describeProgram's entries are on by default, so the entry
    # answers here too, and the note also lists the other three entries'
    # ids; clispec's id is still there once.
    let byDefault = build("with_describe", entrypoints = true,
      output = "with_describe_default")
    n = note(byDefault)
    check n.ids.filterIt(it == "complete-request/1").len == 1
    check n.ids.len == 4
    check n.documents.len == 1
    checkSameAnswers(byDefault, byLoad = false)
    let mainOnly = build("with_describe", entrypoints = true,
      ["entrypoint=main"], output = "with_describe_main")
    n = note(mainOnly)
    check n.ids == @["complete-request/1"]
    check n.documents.len == 1
    checkSameAnswers(mainOnly, byLoad = true)

  test "which builds hold main: nim-entrypoints' rule":
    # (entrypoint, entrypointRuntime, testutils_test_build) -> holds main
    for (entrypoint, runtime, testutils, holds) in [
        ("", "", false, true),
        ("main", "", false, true),
        ("main,tests", "", false, true),
        ("tests,main", "", false, true),
        ("main, complete", "", false, true),
        ("tests", "", false, false),
        ("complete", "", false, false),
        ("mainx", "", false, false),
        ("", "off", false, true),
        ("main", "off", false, true),
        ("", "", true, false),
        ("main,tests", "", true, true),
        ("tests", "", true, false),
        ("", "off", true, true)]:
      checkpoint(entrypoint & " / " & runtime & " / " & $testutils)
      check cliBuildHoldsMain(entrypoint, runtime, testutils) == holds
    # This test's own build names no entry.
    check cliOwnCommandLineInBuild

  test "clispec and nim-entrypoints read every build's defines alike":
    # Each row is checked twice: with nim-entrypoints in the compile, whose
    # own `enabledEntries` answers beside clispec (or which refuses the
    # spelling), and without it, where clispec's reading alone decides
    # what the statement does. "refused" marks a spelling nim-entrypoints
    # stops the compile on; clispec's reading of it is pinned too, since a
    # program without nim-entrypoints compiles with it.
    for (defines, clispecHolds, entrypoints) in [
        (newSeq[string](), true, "yes"),
        (@["entrypoint=main"], true, "yes"),
        (@["entrypoint=tests"], false, "no"),
        (@["entrypoint=main,tests"], true, "yes"),
        (@["entrypoint=tests,main"], true, "yes"),
        (@["entrypoint= main , tests "], true, "yes"),
        (@["entrypoint= tests "], false, "no"),
        (@["entrypoint=complete"], false, "no"),
        (@["entrypoint=main,complete"], true, "yes"),
        (@["entrypointRuntime=off"], true, "yes"),
        (@["entrypoint=main", "entrypointRuntime=off"], true, "yes"),
        (@["testutils_test_build"], false, "no"),
        (@["testutils_test_build", "entrypoint=main,tests"], true, "yes"),
        (@["testutils_test_build", "entrypoint=tests"], false, "no"),
        (@["testutils_test_build", "entrypointRuntime=off"], true, "yes"),
        # Spellings nim-entrypoints refuses.
        (@["entrypoint"], false, "refused"),
        (@["entrypoint=main,"], true, "refused"),
        (@["entrypoint=main,,tests"], true, "refused"),
        (@["entrypoint=tests,"], false, "refused"),
        (@["entrypoint=tests,tests"], false, "refused"),
        (@["entrypoint=main,main"], true, "refused"),
        (@["entrypoint=tests,complete"], false, "refused"),
        (@["entrypoint=tests", "entrypointRuntime=off"], false, "refused"),
        (@["entrypoint=main,tests", "entrypointRuntime=off"], true,
          "refused"),
        (@["entrypointRuntime=on"], true, "refused"),
        (@["entrypointRuntime"], true, "refused")]:
      checkpoint($defines)
      let alone = execCmdEx(quoteShellCommand(
        nimArgs("check", "holds_main_probe", false, defines) &
        @[fixturesDir / "holds_main_probe.nim"]))
      checkpoint(alone.output)
      check alone.exitCode == 0
      check ("CLISPEC_HOLDS_MAIN " & $clispecHolds) in alone.output
      let both = execCmdEx(quoteShellCommand(
        nimArgs("check", "holds_main_probe_ep", true,
          defines & @["probeEntrypoints"]) &
        @[fixturesDir / "holds_main_probe.nim"]))
      checkpoint(both.output)
      if entrypoints == "refused":
        # `nim check` goes on after an error, so the probe may still print;
        # the refusal is nim-entrypoints' error.
        check both.exitCode != 0
        check "entrypoints.nim(" in both.output
        check "Error: -d:entrypoint" in both.output
      else:
        check both.exitCode == 0
        let expected = entrypoints == "yes"
        check ("ENTRYPOINTS_HOLDS_MAIN " & $expected) in both.output
        check ("CLISPEC_HOLDS_MAIN " & $expected) in both.output

  test "the statement declares main, combinable, in a build that holds it":
    # The last: with `disableCompletionEntry = true`, which adds no id
    # (`entrypoint=main` only keeps the scratch cache of each build apart).
    for defines in [newSeq[string](), @["entrypoint=main"],
                    @["entrypoint=main,tests"], @["entrypointRuntime=off"],
                    @["entrypoint=main", "combineNoCompletion"]]:
      checkpoint($defines)
      let e = compiled("combine_entries", false, defines)
      check e.code == 0
      check e.entries == @[entryLine("main", true, clispecBy)]

  test "a build without main: no entry, no id, no note":
    for defines in [@["entrypoint=tests"], @["testutils_test_build"],
                    @["entrypoint=tests", "combineNoCompletion"]]:
      checkpoint($defines)
      let e = compiled("combine_entries", false, defines)
      check e.code == 0
      check e.entries.len == 0
      # The statement compiles to nothing without a warning about the code
      # it skips.
      check "program_note.nim" notin e.text
    for defines in [@["entrypoint=tests"], @["testutils_test_build"]]:
      checkpoint($defines)
      let exe = build("plain", defines = defines,
        output = "plain_" & defines[0].replace("=", "_"))
      let n = note(exe)
      check n.ids.len == 0
      check n.documents.len == 0
      # Nothing refuses the id: the parser rejects an unknown flag.
      let r = run(exe, "--exec-protocol=help-json/1")
      check r.code == 2
      check "body" in r.errors
    # Control: a build that names main and tests lists the id and refuses.
    let classic = build("plain", defines = ["entrypoint=main,tests"],
      output = "plain_main_tests")
    check note(classic).ids == @["complete-request/1"]
    checkRefused(classic, "help-json/1", "it answers: complete-request/1")

  test "a bare -d:entrypoint stops the compile":
    let r = compiled("combine_entries", false, ["entrypoint"])
    check r.code != 0
    check "-d:entrypoint needs a name" in r.text

  test "with nim-entrypoints' tests entry: test-only lists the test id alone":
    let tests = compiled("entrypoints_tests", true, ["entrypoint=tests"])
    check tests.code == 0
    check tests.entries.len == 1
    if tests.entries.len == 1:
      check tests.entries[0].startsWith("ENTRY tests combinable=true by=")
    let testsExe = scratch / addFileExt("entrypoints_tests", ExeExt)
    let n = note(testsExe)
    check n.ids == @[testProtocol]
    check n.documents.len == 1
    # Built with main and tests, clispec declares main and adds its id.
    let both = compiled("entrypoints_tests", true, ["entrypoint=main,tests"])
    check both.code == 0
    check entryLine("main", true, clispecBy) in both.entries
    check both.entries.len == 2
    let bothExe = scratch / addFileExt("entrypoints_tests", ExeExt)
    let ids = note(bothExe).ids
    check ids.len == 2
    check testProtocol in ids
    check "complete-request/1" in ids
    check run(bothExe, "build").output == "ran\n"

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
      for defines in [newSeq[string](), @["entrypoint=main,tests"]]:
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

  test "a test-only build with a non-combinable entry compiles, either order":
    for name in ["combine_sole_after", "combine_sole_before"]:
      checkpoint(name)
      let r = compiled(name, false, ["entrypoint=tests"])
      check r.code == 0
      check clispecBy notin r.text
      let exe = scratch / addFileExt(name, ExeExt)
      let n = note(exe)
      check n.ids == @[testProtocol]
      check n.documents.len == 1
      check run(exe).output.startsWith("SOLE\n")

  test "the control: the non-combinable library alone builds":
    let e = compiled("combine_sole_alone", false, ["entrypoint=tests"])
    check e.code == 0
    check e.entries == @[entryLine("tests", false, soleBy)]
    let exe = scratch / addFileExt("combine_sole_alone", ExeExt)
    check note(exe).ids == @[testProtocol]
    check run(exe).output == "SOLE a\n"

  test "std/unittest tests with the statement, under each compiler":
    var withMode = 0
    for nim in compilers():
      checkpoint(nim)
      let mode = unittestHasTestOnlyMode(nim)
      echo "  (", nim, ": std/unittest ",
        (if mode: "has a" else: "has no"), " test-only mode)"
      if mode:
        inc withMode
      let tests = compiled("unittest_tests", false, ["entrypoint=tests"],
        nim = nim)
      check tests.code == 0
      check clispecBy notin tests.text
      if tests.code != 0:
        continue
      let exe = scratch / addFileExt("unittest_tests", ExeExt)
      # The compiler's std/unittest may answer a test protocol this reader
      # does not know, so every well-formed id is read.
      let n = readExecProtocols(exe, ReadOptions(acceptUnknownIds: true))
      checkpoint("ids " & $n.ids & ", entries " & $tests.entries)
      echo "  (test-only build: note ", n.ids, ", entries ", tests.entries,
        ")"
      check "complete-request/1" notin n.ids
      if mode:
        check tests.entries.len == 1
        if tests.entries.len == 1:
          check tests.entries[0].startsWith("ENTRY tests combinable=false ")
        check n.ids.len == 1
        if n.ids.len == 1:
          check n.ids[0].startsWith("test/")
        check n.documents.len == 1
      else:
        check tests.entries.len == 0
        check n.documents.len == 0
      # The classic build declares main and lists the id.
      let classic = compiled("unittest_tests", false, nim = nim)
      check classic.code == 0
      check classic.entries == @[entryLine("main", true, clispecBy)]
      check note(exe).ids == @["complete-request/1"]
    echo "  (", withMode, " compiler(s) with a test-only std/unittest)"
    if withMode == 0:
      # Without such a compiler the leg above checked only that a
      # test-only build declares nothing; the combination with a
      # test-only std/unittest, whose tests entry cannot be combined, was
      # not compiled. Say so, and fail when the run requires that leg.
      echo "SKIP-LOUD: std/unittest test-only leg: no compiler of this ",
        "run has a test-only std/unittest (add one to CLISPEC_EXTRA_NIM); ",
        "this leg did NOT run"
      checkpoint("CLISPEC_TEST_REQUIRE=" & getEnv("CLISPEC_TEST_REQUIRE"))
      check "unittest-test-only" notin
        getEnv("CLISPEC_TEST_REQUIRE").split(',')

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
