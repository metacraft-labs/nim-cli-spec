## e2e_cs_m8d_shell_hand_back: real shells, driven in a pseudo-terminal,
## complete the words of a ``completeAs`` positional as the command they
## belong to, through the scripts clispec generates.
##
## The fixture (``tests/fixtures/cs_m8d_hand_back/hbk.nim``) takes another
## command line after ``hbk exec --`` and ``hbk run``, and a program's
## arguments after ``hbk record <program> --`` and, through a ``repeated``
## positional, after ``hbk capture <program> [<args>...] --`` (not before
## its ``--``, which a case checks). Its scripts receive the
## hand-back answer and give the line to the shell's own completion. For
## each shell the test starts it interactively with no startup files, as
## ``e2e_cs_m5_real_shell_completion`` does (``tests/pty_session.nim``),
## types a partial line, presses Tab, then Enter, and reads the line the
## fixture prints: the words it received, so the assertions are on what
## the shell completed. The commands handed back to:
##
## * ``git`` (``git checko`` completes to ``git checkout``), completed by
##   git's own completion: bash-completion loads it on demand; without
##   bash-completion, git's completion script is sourced as a user without
##   bash-completion does; zsh and fish ship their own;
## * ``hbk`` itself, a clispec program, through its own script;
## * in bash without bash-completion, a shell function registered with
##   ``complete -F`` (``hbtool``), the case that leg's fallback serves;
## * ``nocomp``, which nothing completes: file names (``hb-file.txt`` in the
##   working directory). A program word with a non-ASCII letter before it
##   checks that bash's script finds the word by its byte offset.
##
## The line itself, in every POSIX leg: the cursor in the middle of the
## line, runs of spaces, a file name with a space, a hand-back to a program
## that hands back in turn, a command word with a space, and shell syntax
## (``$(...)``, backticks, ``;``) in quoted words, in the command word and
## in the command's own words, which must reach the inner completion as
## text: no file the syntax would create may exist after the leg.
##
## Negative controls, per shell: before any script is loaded the same
## keystrokes complete nothing; and a script that does not announce the
## hand-back (the generated one with its ``CLISPEC_COMPLETION_FEATURES``
## assignment removed, standing for a script older than the program) gets
## the candidates instead, here none, so the word stays as typed rather
## than the answer showing up as a candidate.
##
## Legs: bash with bash-completion (``CLISPEC_E2E_BASH_COMPLETION``, the
## path of its ``bash_completion`` script, set by the dev shell); bash
## without it; zsh after ``compinit``; fish. PowerShell's script announces
## nothing, so the program answers it with candidates: through
## ``TabExpansion2`` (``tests/powershell_driver.nim``), the hand-back line
## must complete exactly as the same words after an unregistered command
## do (PowerShell's own file-name completion), and ``hbk rec`` must still
## complete, which shows the script ran.
##
## A shell (or bash-completion) that is missing is skipped with a
## ``SKIP-LOUD`` line, and fails the test when ``CLISPEC_E2E_REQUIRE``
## names it (``bash-completion`` for the first leg). On Windows the POSIX
## legs are skipped. Nothing is mocked: the shells, their completion
## systems, git's completion and the fixture are real. The test kills only
## the processes it started, by pid.

import std/[base64, os, osproc, streams, strtabs, strutils, tempfiles, times,
  unittest]

import ./[powershell_driver, pty_session]

const
  testsDir = currentSourcePath().parentDir()
  repoDir = testsDir.parentDir()
  srcDir = repoDir / "src"
  fixtureSource = testsDir / "fixtures" / "cs_m8d_hand_back" / "hbk.nim"
  readyMarker = "CLISPEC_READY"
  featureAssignment = "CLISPEC_COMPLETION_FEATURES=command "
    ## What each POSIX script puts before the program's command.

proc compilerExe(): string =
  result = getCurrentCompilerExe()
  if not fileExists(result):
    result = findExe("nim")

proc required(name: string): bool =
  name in getEnv("CLISPEC_E2E_REQUIRE").split(',')

type
  Case = object
    typed: string
      ## Typed before Tab.
    expected: string
      ## The fixture's ``ARGV:`` line after Enter.

const
  gitCases = [
    Case(typed: "hbk exec -- git checko",
      expected: "ARGV:<exec><--><git><checkout> OK"),
    Case(typed: "hbk record git -- checko",
      expected: "ARGV:<record><git><--><checkout> OK"),
    # A `repeated` positional's words after `--`, with the program before
    # `--` and after it.
    Case(typed: "hbk capture git -- checko",
      expected: "ARGV:<capture><git><--><checkout> OK"),
    Case(typed: "hbk capture -- git checko",
      expected: "ARGV:<capture><--><git><checkout> OK"),
    # The positional's words before `--` start the handed-back line, as the
    # program runs it: git completes `commit`'s `--amend`, not a top-level
    # option (`git --am` completes nothing).
    Case(typed: "hbk capture git commit -- --am",
      expected: "ARGV:<capture><git><commit><--><--amend> OK"),
  ]
  otherCases = [
    Case(typed: "hbk exec -- hbk rec",
      expected: "ARGV:<exec><--><hbk><record> OK"),
    Case(typed: "hbk run hbk ex",
      expected: "ARGV:<run><hbk><exec> OK"),
    Case(typed: "hbk exec -q -- nocomp hb-fi",
      expected: "ARGV:<exec><-q><--><nocomp><hb-file.txt> OK"),
    Case(typed: "hbk record --out=t.trace über -- hb-fi",
      expected: "ARGV:<record><--out=t.trace><über><--><hb-file.txt> OK"),
    Case(typed: "hbk capture nocomp a --out=t -- hb-fi",
      expected: "ARGV:<capture><nocomp><a><--out=t><--><hb-file.txt> OK"),
    # Before `--` the `repeated` positional's words are the program's own,
    # which it offers nothing for: no hand-back, so no file name either.
    Case(typed: "hbk capture nocomp hb-fi",
      expected: "ARGV:<capture><nocomp><hb-fi> OK"),
  ]
  lineCases = [
    # The cursor in the middle of the line (five Ctrl-B): the word before
    # it completes and the words after it stay.
    Case(typed: "hbk exec -- git checko main\x02\x02\x02\x02\x02",
      expected: "ARGV:<exec><--><git><checkout><main> OK"),
    # Runs of spaces between the words.
    Case(typed: "hbk  exec  --   nocomp   hb-fi",
      expected: "ARGV:<exec><--><nocomp><hb-file.txt> OK"),
    # A file name with a space, quoted by the shell's own completion.
    Case(typed: "hbk exec -- nocomp hb-sp",
      expected: "ARGV:<exec><--><nocomp><hb-sp ace.txt> OK"),
    # A hand-back to a program that hands back in turn.
    Case(typed: "hbk exec -- hbk record git -- checko",
      expected: "ARGV:<exec><--><hbk><record><git><--><checkout> OK"),
    # A command word with a space, which the script quotes again.
    Case(typed: "hbk record 'my app' -- hb-fi",
      expected: "ARGV:<record><my app><--><hb-file.txt> OK"),
    # Shell syntax in a quoted word reaches the inner completion as text
    # and never runs (`checkNothingRan`): in the command word, which the
    # script quotes for the shell itself, and in the command's own words.
    Case(typed: "hbk record '$(touch pwned-1)' -- hb-fi",
      expected: "ARGV:<record><$(touch pwned-1)><--><hb-file.txt> OK"),
    Case(typed: "hbk record 'x;touch pwned-2' -- hb-fi",
      expected: "ARGV:<record><x;touch pwned-2><--><hb-file.txt> OK"),
    Case(typed: "hbk record '`touch pwned-3`' -- hb-fi",
      expected: "ARGV:<record><`touch pwned-3`><--><hb-file.txt> OK"),
    Case(typed: "hbk exec -- nocomp '$(touch pwned-4)' hb-fi",
      expected: "ARGV:<exec><--><nocomp><$(touch pwned-4)><hb-file.txt> OK"),
  ]
  functionCase = Case(typed: "hbk exec -- hbtool al",
    expected: "ARGV:<exec><--><hbtool><alpha> OK")
  control = Case(typed: "hbk exec -- git checko",
    expected: "ARGV:<exec><--><git><checko> OK")

var scratch = ""
var binDir = ""
var ranShells: seq[string] = @[]
var skippedShells: seq[string] = @[]

proc intendedPath(): string =
  binDir & $PathSep & getEnv("PATH")

proc shellEnv(): seq[(string, string)] =
  e2eShellEnv(scratch, intendedPath())

proc scriptText(shell: string): string =
  ## The fixture's own ``completion <shell>`` output.
  let (output, code) = execCmdEx(quoteShellCommand(
    [binDir / addFileExt("hbk", ExeExt), "completion", shell]))
  doAssert code == 0, output
  output

proc writeScripts(shell, file, oldFile: string) =
  ## The script, and the same script announcing nothing (``oldFile``).
  let text = scriptText(shell)
  doAssert featureAssignment in text, text
  writeFile(file, text)
  writeFile(oldFile, text.replace(featureAssignment, ""))

proc gitBashCompletion(): string =
  ## Git's own bash completion script, as git installs it beside itself
  ## (``<prefix>/share/bash-completion/completions/git``), or empty.
  var git = findExe("git")
  if git.len == 0:
    return ""
  # Nix profiles and Homebrew put a link to git on PATH; the script is
  # beside the real one.
  var hops = 0
  while symlinkExists(git) and hops < 40:
    let target = expandSymlink(git)
    git = if target.isAbsolute: target else: git.parentDir / target
    inc hops
  let candidate = git.parentDir.parentDir / "share" /
    "bash-completion" / "completions" / "git"
  if fileExists(candidate): candidate else: ""

template skipLoud(name, why: string) =
  echo "SKIP-LOUD: ", name, ": ", why, "; this leg did NOT run"
  skippedShells.add(name)
  checkpoint("CLISPEC_E2E_REQUIRE=" & getEnv("CLISPEC_E2E_REQUIRE"))
  check not required(name)

when not defined(windows):
  proc runCase(s: var Session; c: Case): string =
    ## Types ``c``, Tab, Enter; the fixture's line.
    s.settle(300, 10_000)
    s.send(c.typed & "\t")
    s.settle(500, 8000)
    s.send("\r")
    result = s.lineAfter("ARGV:", 15_000)

  proc ready(s: var Session; command: string; timeoutMs: int): bool =
    s.settle(300, 10_000)
    s.send(command & "\r")
    s.waitFor(readyMarker, timeoutMs) >= 0

  type Outcome = object
    label, got, expected: string

  proc runLeg(s: var Session; pathCheck, oldSetup, setup, echoReady: string;
              cases: openArray[Case]; startMs: int): seq[Outcome] =
    ## ``PATH`` set again, the control before any script, the control
    ## under the script that announces nothing, then the script and every
    ## case.
    s.settle(1500, startMs)
    result.add(Outcome(label: "started", expected: "ready",
      got: (if s.ready(echoReady, startMs): "ready" else: "no ready marker")))
    result.add(Outcome(label: "PATH set", expected: "ready",
      got: (if s.ready(pathCheck & "; " & echoReady, startMs): "ready"
            else: "no ready marker")))
    result.add(Outcome(label: "no script: " & control.typed & " <Tab>",
      got: s.runCase(control), expected: control.expected))
    result.add(Outcome(label: "script announcing nothing loaded",
      expected: "ready", got: (if s.ready(oldSetup & "; " & echoReady,
        startMs): "ready" else: "no ready marker")))
    result.add(Outcome(label: "announcing nothing: " & control.typed &
      " <Tab>", got: s.runCase(control), expected: control.expected))
    result.add(Outcome(label: "script loaded", expected: "ready",
      got: (if s.ready(setup & "; " & echoReady, startMs): "ready"
            else: "no ready marker")))
    for c in cases:
      result.add(Outcome(label: c.typed & " <Tab>", got: s.runCase(c),
        expected: c.expected))

  template checkOutcomes(s: Session; outcomes: seq[Outcome]) =
    for o in outcomes:
      checkpoint(s.name & ": " & o.label & " -> " & o.got)
      check o.got == o.expected

  template checkNothingRan(s: Session) =
    ## No word of ``lineCases`` was run as a command by the completion.
    for kind, path in walkDir(scratch / "work"):
      checkpoint(s.name & ": " & path)
      check not path.extractFilename.startsWith("pwned-")

const
  posixPath = "export PATH=\"$CLISPEC_E2E_PATH\""
  fishPath = "set -gx PATH (string split -- : $CLISPEC_E2E_PATH)"
  posixReady = "echo CLISPEC_READ''Y"

proc tabExpansion(pwsh: string; lines: openArray[string]):
    tuple[lists: seq[seq[string]], output: string, exitCode: int] =
  ## For each line, the ``CompletionText`` of every match ``TabExpansion2``
  ## returns with the cursor at the end of the line (``powershell_driver``).
  let program = tabExpansionProgram(binDir / addFileExt("hbk", ExeExt),
    lines)
  var env = newStringTable(modeCaseSensitive)
  for (k, v) in shellEnv():
    env[k] = v
  let p = startProcess(pwsh, workingDir = scratch / "work",
    args = powerShellDriverArgs(program), env = env,
    options = {poStdErrToStdOut})
  let started = epochTime()
  var exitCode = -1
  while true:
    exitCode = p.peekExitCode()
    if exitCode != -1:
      break
    if epochTime() - started > 120:
      p.kill()
      exitCode = p.waitForExit()
      break
    sleep(100)
  result.output = p.outputStream.readAll()
  result.exitCode = exitCode
  p.close()
  var current = -1
  for l in result.output.splitLines():
    let s = l.strip(leading = false)
    if s == "CASE":
      result.lists.add(@[])
      inc current
    elif s.startsWith("CAND:") and current >= 0:
      result.lists[current].add(try: decode(s[5 .. ^1])
                                except ValueError: "<undecodable " & s & ">")

suite "e2e_cs_m8d_shell_hand_back":

  setup:
    if scratch.len == 0:
      scratch = createTempDir("clispec_e2e_hb_", "")
      binDir = scratch / "bin"
      createDir(binDir)
      let (output, code) = execCmdEx(quoteShellCommand([compilerExe(), "c",
        "--hints:off", "--skipParentCfg", "--skipUserCfg",
        "--path:" & srcDir, "--nimcache:" & (scratch / "nimcache"),
        "-o:" & (binDir / addFileExt("hbk", ExeExt)), fixtureSource]))
      checkpoint(output)
      doAssert code == 0, "the fixture does not compile:\n" & output
      discard shellEnv()   # creates the scratch directories
      writeFile(scratch / "work" / "hb-file.txt", "")
      # Git's bash completion asks `git commit --git-completion-helper` for
      # commit's options, which only answers inside a repository, and zsh's
      # offers `--amend` only when there is a commit to amend: the work
      # directory is a repository with one commit, so `git commit --am`
      # completes there as it does for a user.
      if findExe("git").len > 0:
        let work = scratch / "work"
        for args in [@["git", "init", "-q", work],
                     @["git", "-C", work, "-c", "user.name=clispec",
                       "-c", "user.email=clispec@example.invalid",
                       "-c", "commit.gpgsign=false", "commit", "-q",
                       "--allow-empty", "-m", "init"]]:
          let (gitOut, gitCode) = execCmdEx(quoteShellCommand(args))
          doAssert gitCode == 0, $args & " failed:\n" & gitOut
      writeFile(scratch / "work" / "hb-sp ace.txt", "")

  test "bash with bash-completion":
    when defined(windows):
      skipLoud("bash", "no POSIX pseudo-terminal on Windows")
    else:
      let exe = findShell(["bash"])
      let bashCompletion = getEnv("CLISPEC_E2E_BASH_COMPLETION")
      if exe.len == 0:
        skipLoud("bash", "bash is not on PATH")
      elif bashCompletion.len == 0 or not fileExists(bashCompletion):
        skipLoud("bash-completion", "CLISPEC_E2E_BASH_COMPLETION does not " &
          "name bash-completion's bash_completion script")
      else:
        let script = scratch / "hbk.bash"
        let old = scratch / "hbk-old.bash"
        writeScripts("bash", script, old)
        var s = spawn("bash-completion", exe, ["--norc", "--noprofile",
          "-i"], shellEnv(), scratch / "work")
        try:
          s.checkOutcomes(s.runLeg(posixPath,
            "source " & quoteShell(bashCompletion) & "; source " &
              quoteShell(old),
            "source " & quoteShell(script), posixReady,
            @gitCases & @otherCases & @lineCases, 30_000))
          s.checkNothingRan()
        finally:
          checkpoint(s.transcript)
          s.stop()
        ranShells.add("bash-completion")

  test "bash without bash-completion":
    when defined(windows):
      skipLoud("bash", "no POSIX pseudo-terminal on Windows")
    else:
      let exe = findShell(["bash"])
      let gitScript = gitBashCompletion()
      if exe.len == 0:
        skipLoud("bash", "bash is not on PATH")
      else:
        let script = scratch / "hbk.bash"
        let old = scratch / "hbk-old.bash"
        writeScripts("bash", script, old)
        var cases = @otherCases & @lineCases & @[functionCase]
        var setup = "_hbtool() { COMPREPLY=($(compgen -W 'alpha beta' " &
          "-- \"$2\")); }; complete -F _hbtool hbtool; source " &
          quoteShell(script)
        if gitScript.len > 0:
          # Git's script works without bash-completion and registers
          # `complete -o bashdefault -o default -o nospace -F ... git`.
          setup = "source " & quoteShell(gitScript) & "; " & setup
          cases = @gitCases & cases
        else:
          skipLoud("git", "git's bash completion script was not found " &
            "beside git")
        var s = spawn("bash-plain", exe, ["--norc", "--noprofile", "-i"],
          shellEnv(), scratch / "work")
        try:
          s.checkOutcomes(s.runLeg(posixPath, "source " & quoteShell(old),
            "declare -F _comp_command_offset _command_offset || " &
              "echo no-bash-''completion; " & setup, posixReady, cases,
            30_000))
          check "no-bash-completion" in s.output
          s.checkNothingRan()
        finally:
          checkpoint(s.transcript)
          s.stop()
        ranShells.add("bash-plain")

  test "zsh":
    when defined(windows):
      skipLoud("zsh", "no POSIX pseudo-terminal on Windows")
    else:
      let exe = findShell(["zsh"])
      if exe.len == 0:
        skipLoud("zsh", "zsh is not on PATH")
      else:
        let script = scratch / "_hbk"
        let old = scratch / "_hbk-old"
        writeScripts("zsh", script, old)
        var s = spawn("zsh", exe, ["-f", "-i"], shellEnv(), scratch / "work")
        try:
          s.checkOutcomes(s.runLeg(posixPath,
            "autoload -U compinit && compinit -u -D && source " &
              quoteShell(old),
            "source " & quoteShell(script), posixReady,
            @gitCases & @otherCases & @lineCases, 30_000))
          s.checkNothingRan()
        finally:
          checkpoint(s.transcript)
          s.stop()
        ranShells.add("zsh")

  test "fish":
    when defined(windows):
      skipLoud("fish", "no POSIX pseudo-terminal on Windows")
    else:
      let exe = findShell(["fish"])
      if exe.len == 0:
        skipLoud("fish", "fish is not on PATH")
      else:
        let script = scratch / "hbk.fish"
        let old = scratch / "hbk-old.fish"
        writeScripts("fish", script, old)
        var s = spawn("fish", exe, ["--no-config", "-i"], shellEnv(),
          scratch / "work")
        try:
          s.checkOutcomes(s.runLeg(fishPath, "source " & quoteShell(old),
            "source " & quoteShell(script), posixReady,
            @gitCases & @otherCases & @lineCases, 40_000))
          s.checkNothingRan()
        finally:
          checkpoint(s.transcript)
          s.stop()
        ranShells.add("fish")

  test "PowerShell answers with candidates":
    let pwsh = findShell(["pwsh"])
    if pwsh.len == 0:
      skipLoud("pwsh", "pwsh is not on PATH")
    else:
      let (lists, output, exitCode) = tabExpansion(pwsh, [
        "hbk exec -- nocomp hb-fi", "nocomp-unregistered hb-fi",
        "hbk exec -- git checko", "hbk rec"])
      checkpoint("TabExpansion2 output:\n" & output)
      check exitCode == 0
      check "DONE" in output
      check lists.len == 4
      if lists.len == 4:
        # PowerShell's own file-name completion, exactly as after a command
        # nothing completes.
        check lists[0].len > 0
        check lists[0] == lists[1]
        # No file matches and the program offers nothing: nothing at all,
        # in particular not the hand-back as a candidate.
        check lists[2].len == 0
        check lists[3] == @["record"]
      ranShells.add("pwsh")

  test "at least one shell ran":
    echo "shells run: ", ranShells.join(", "),
      (if skippedShells.len > 0: "; SKIPPED: " & skippedShells.join(", ")
       else: "")
    check ranShells.len > 0
    if scratch.len > 0:
      removeDir(scratch)
