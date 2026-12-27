## pty_session: what the end-to-end tests (``e2e_*.nim``) share to start
## real shells interactively, type into them and read what they print: a
## pseudo-terminal driver (POSIX only: on Windows there is no POSIX
## pseudo-terminal, and the tests skip those legs there), the minimal
## environment a shell starts with, and finding a shell on ``PATH``.
##
## The driver starts only the processes it is asked to and ends them by
## their own pid (``stop``); it never signals anything by name. Every read
## has a deadline.

import std/[os, osproc, strutils, times]

when not defined(windows):
  import std/posix

proc e2eShellEnv*(scratch, path: string): seq[(string, string)] =
  ## A minimal environment under the directory ``scratch``: scratch home
  ## and XDG directories (created), and ``path`` as ``PATH`` (the fixture
  ## first). ``CLISPEC_E2E_PATH`` holds the same ``PATH``, for the
  ## shell to set again after its startup files (``pathCheck``).
  let home = scratch / "home"
  for d in ["home", "config", "data", "cache", "state", "work"]:
    createDir(scratch / d)
  writeFile(scratch / "inputrc", "set bell-style none\n")
  result = @[
    ("PATH", path),
    ("CLISPEC_E2E_PATH", path),
    ("HOME", home), ("USERPROFILE", home), ("ZDOTDIR", home),
    ("XDG_CONFIG_HOME", scratch / "config"),
    ("XDG_DATA_HOME", scratch / "data"),
    ("XDG_CACHE_HOME", scratch / "cache"),
    ("XDG_STATE_HOME", scratch / "state"),
    ("TERM", "xterm-256color"),
    ("LANG", (if existsEnv("LANG"): getEnv("LANG") else: "C.UTF-8")),
    ("INPUTRC", scratch / "inputrc"),
    ("PS1", "CLISPEC_PROMPT> "),
    ("POWERSHELL_TELEMETRY_OPTOUT", "1"),
    ("POWERSHELL_UPDATECHECK", "Off"),
    ("DOTNET_CLI_TELEMETRY_OPTOUT", "1"),
    ("DOTNET_NOLOGO", "1"),
  ]
  when defined(windows):
    for name in ["SystemRoot", "SYSTEMROOT", "TEMP", "TMP", "ComSpec",
        "PATHEXT", "LOCALAPPDATA", "APPDATA", "ProgramFiles", "WINDIR"]:
      if existsEnv(name):
        result.add((name, getEnv(name)))

proc findShell*(names: openArray[string]): string =
  ## The first of ``names`` on PATH, its version printed so the log names
  ## the shell that ran.
  for name in names:
    let exe = findExe(name)
    if exe.len > 0:
      # Windows PowerShell has no --version; both PowerShells answer this.
      let versionArgs = if name in ["pwsh", "powershell"]:
          @[exe, "-NoProfile", "-NonInteractive", "-Command",
            "'PowerShell ' + $PSVersionTable.PSVersion.ToString()"]
        else: @[exe, "--version"]
      let (output, code) = execCmdEx(quoteShellCommand(versionArgs))
      var version = "unknown version"
      if code == 0:
        for line in output.splitLines():
          if line.strip().len > 0:
            version = line.strip()
            break
      echo "shell: ", name, " (", exe, "): ", version
      return exe
  ""

when not defined(windows):
  proc posix_openpt(flags: cint): cint {.importc, header: "<stdlib.h>".}
  proc grantpt(fd: cint): cint {.importc, header: "<stdlib.h>".}
  proc unlockpt(fd: cint): cint {.importc, header: "<stdlib.h>".}
  proc ptsname(fd: cint): cstring {.importc, header: "<stdlib.h>".}
  proc ioctlArg(fd: cint; request: culong): cint {.importc: "ioctl",
    header: "<sys/ioctl.h>", varargs.}
  var TIOCSCTTY {.importc, header: "<sys/ioctl.h>".}: culong
  var TIOCSWINSZ {.importc, header: "<sys/ioctl.h>".}: culong
  type
    Winsize {.importc: "struct winsize", header: "<sys/ioctl.h>".} = object
      ws_row, ws_col, ws_xpixel, ws_ypixel: cushort

  type
    Session* = object
      ## One shell on a pseudo-terminal this driver opened.
      name*: string
        ## A label, used for the transcript's file name.
      pid*: Pid
      fd*: cint
        ## The master side.
      output*: string
        ## Everything read so far.
      seen*: int
        ## How much of ``output`` earlier waits consumed.
      exited*: bool

  proc spawn*(name, exe: string; args: openArray[string];
             env: openArray[(string, string)]; cwd: string): Session =
    ## Starts ``exe`` as the session leader of a new pseudo-terminal.
    let master = posix_openpt(O_RDWR or O_NOCTTY)
    doAssert master >= 0, "posix_openpt failed"
    doAssert grantpt(master) == 0 and unlockpt(master) == 0
    let slaveName = $ptsname(master)
    var size = Winsize(ws_row: 50, ws_col: 250)
    discard ioctlArg(master, TIOCSWINSZ, addr size)
    # Everything the child needs is prepared before fork: after it, the
    # child only makes system calls.
    var argvList = @[exe]
    for a in args:
      argvList.add(a)
    var envList: seq[string] = @[]
    for (k, v) in env:
      envList.add(k & "=" & v)
    let argv = allocCStringArray(argvList)
    let envp = allocCStringArray(envList)
    let cSlave = slaveName.cstring
    let cExe = exe.cstring
    let cCwd = cwd.cstring
    let pid = fork()
    doAssert pid >= 0, "fork failed"
    if pid == 0:
      discard setsid()
      let slave = posix.open(cSlave, O_RDWR)
      if slave < 0:
        exitnow(126)
      discard ioctlArg(slave, TIOCSCTTY, 0)
      # On macOS the size set on the master before any slave is open does
      # not stick, so the shell would see a 0x0 window; set it here too.
      discard ioctlArg(slave, TIOCSWINSZ, addr size)
      discard dup2(slave, 0)
      discard dup2(slave, 1)
      discard dup2(slave, 2)
      if slave > 2:
        discard close(slave)
      discard close(master)
      discard chdir(cCwd)
      discard execve(cExe, argv, envp)
      exitnow(127)
    deallocCStringArray(argv)
    deallocCStringArray(envp)
    Session(name: name, pid: pid, fd: master)

  proc send*(s: var Session; text: string) =
    var off = 0
    while off < text.len:
      let n = write(s.fd, unsafeAddr text[off], text.len - off)
      if n <= 0:
        break
      off += n

  proc answerQueries(s: var Session; fresh: string) =
    ## Terminal queries a shell waits for: the cursor position and the
    ## primary device attributes.
    if "\e[6n" in fresh:
      s.send("\e[1;1R")
    if "\e[c" in fresh or "\e[0c" in fresh:
      s.send("\e[?62;22c")

  proc pump*(s: var Session; waitMs: int): bool =
    ## Reads what is available within ``waitMs``; false when nothing came.
    var fds = [TPollfd(fd: s.fd, events: POLLIN)]
    let ready = poll(addr fds[0], 1, cint(waitMs))
    if ready <= 0:
      return false
    var buf: array[4096, char]
    let n = read(s.fd, addr buf[0], buf.len)
    if n <= 0:
      s.exited = true
      return false
    var fresh = newString(n)
    copyMem(addr fresh[0], addr buf[0], n)
    s.output.add(fresh)
    s.answerQueries(fresh)
    true

  proc waitFor*(s: var Session; marker: string; timeoutMs: int): int =
    ## Reads until ``marker`` appears after what earlier waits consumed;
    ## returns its index, or -1 at the deadline.
    let deadline = epochTime() + timeoutMs / 1000
    while true:
      let at = s.output.find(marker, s.seen)
      if at >= 0:
        s.seen = at + marker.len
        return at
      if s.exited or epochTime() > deadline:
        return -1
      discard s.pump(200)

  proc settle*(s: var Session; quietMs, timeoutMs: int) =
    ## Reads until the terminal has been quiet for ``quietMs``.
    let deadline = epochTime() + timeoutMs / 1000
    while epochTime() < deadline:
      if not s.pump(quietMs):
        return

  proc awaitPrompt*(s: var Session; timeoutMs: int) =
    ## Waits until the shell has printed its first prompt and gone quiet.
    ## Quiet alone does not mean started: a shell prints nothing while it
    ## loads its startup files, and PowerShell loses a command typed before
    ## its prompt. The prompt is taken to end in ``> ``, as ``PS1`` in
    ## ``e2eShellEnv`` and fish's and PowerShell's own do. Where a system
    ## startup file sets another one, this waits the whole ``timeoutMs`` and
    ## goes on: that costs time and fails nothing.
    discard s.waitFor("> ", timeoutMs)
    s.settle(1500, timeoutMs)

  proc lineAfter*(s: var Session; marker: string; timeoutMs: int): string =
    ## The rest of the line on which ``marker`` next appears.
    let at = s.waitFor(marker, timeoutMs)
    if at < 0:
      return ""
    discard s.waitFor("\n", timeoutMs)
    result = s.output[at ..< s.seen].strip()

  proc stop*(s: var Session) =
    ## Ends the session: ``exit``, then SIGKILL to this session's own pid
    ## if it is still running. Nothing else is signalled.
    if s.pid <= 0:
      return
    s.send("\rexit\r")
    let deadline = epochTime() + 5
    var status: cint
    while epochTime() < deadline:
      discard s.pump(100)
      if waitpid(s.pid, status, WNOHANG) == s.pid:
        s.pid = 0
        break
    if s.pid > 0:
      discard kill(s.pid, SIGKILL)
      discard waitpid(s.pid, status, 0)
      s.pid = 0
    discard close(s.fd)

  proc transcript*(s: Session): string =
    ## The terminal output, with escape sequences made visible. Also saved
    ## under ``$CLISPEC_E2E_TRANSCRIPTS`` when that names a directory.
    result = s.output.replace("\e", "<ESC>")
    let dir = getEnv("CLISPEC_E2E_TRANSCRIPTS")
    if dir.len > 0 and dirExists(dir):
      writeFile(dir / (s.name & ".transcript"), result)
