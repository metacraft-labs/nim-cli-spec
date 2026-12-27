## test_completion_register_through_the_public_api: the registration
## writer's fixes as its public entry points show them
## (``cliEnsureProfileBlock``), so that this module also compiles against
## the previous code and fails there at run time.
##
## * The temporary file is always a new file with an unpredictable name: a
##   link put at the name a process id and a counter would give is never
##   followed. It is the module's first write (the counter would be 1).
## * A relative rc link is read from the real directory it is in, also when
##   the rc path names that directory through a link.
## * The owner rule names the directory, its owner and the way out, and
##   leaves nothing behind (``/tmp``, owned by root and writable by anyone;
##   not run as root).
## * A directory that grants search but not read, on the way (``0100``) and
##   as the file's own (``0300``), is passed through (Linux; not as root).
##   The previous code, which wrote by path, passed this case too: it guards
##   the descriptor walk that replaced it.
##
## Against the previous code the first three fail at run time. The private
## steps are tested in ``test_completion_register_writes_the_checked_file``.
## Real files under a scratch directory made with ``createTempDir``; nothing
## is mocked. POSIX only.

import std/[algorithm, os, strutils, tempfiles, unittest]

import clispec/completion_register

when not defined(windows):
  import std/posix

  # The trusted-link rule refuses a link in a directory a group other than
  # root's may write, so the scratch directories are made under umask 022
  # whatever the runner's umask is (002 on user-private-group systems).
  discard umask(Mode(0o022))

  let scratch = expandFilename(createTempDir("clispec-public-", ""))

  var caseNo = 0
  proc newCase(): string =
    inc caseNo
    result = scratch / $caseNo
    createDir(result)

  proc entries(dir: string): seq[string] =
    ## Everything under ``dir`` (links not followed), relative and sorted.
    if not dirExists(dir):
      return
    for p in walkDirRec(dir, yieldFilter = {pcFile, pcLinkToFile, pcDir,
        pcLinkToDir}, followFilter = {pcDir}):
      result.add(p.relativePath(dir))
    result.sort()

  const tag = "clispec-completion:prog"

  suite "the registration writer through its public entry points":

    test "the temporary file is always a new file":
      let d = newCase()
      writeFile(d / ".bashrc", "# mine\n")
      writeFile(d / "other", "untouched\n")
      # The name a process id and a counter gave the first temporary file:
      # this is the module's first write, so the counter would be 1.
      let next = d / ("." & ".bashrc" & ".clispec-" & $getCurrentProcessId() &
        "-1.tmp")
      createSymlink(d / "other", next)
      let r = cliEnsureProfileBlock(d / ".bashrc", tag, "echo hi\n")
      checkpoint $r
      # The name a process id and a counter would give is not the one
      # used: the block is written, and nothing through the link.
      check r.outcome == crInstalled
      check readFile(d / "other") == "untouched\n"
      check readFile(d / ".bashrc").contains("echo hi")
      check symlinkExists(next)

    test "a relative rc link is read from the real directory it is in":
      let d = newCase()
      createDir(d / "real/h")
      createDir(d / "real/dot")
      writeFile(d / "real/dot/bashrc", "# mine\n")
      createSymlink("../dot/bashrc", d / "real/h/.bashrc")
      createSymlink(d / "real/h", d / "alias")
      let r = cliEnsureProfileBlock(d / "alias/.bashrc", tag, "echo hi\n")
      checkpoint r.detail
      check r.outcome == crInstalled
      check readFile(d / "real/dot/bashrc").contains("echo hi")
      check symlinkExists(d / "real/h/.bashrc")
      check not fileExists(d / "dot/bashrc")

    test "the owner rule names the way out and leaves nothing behind":
      # /tmp is root's and anyone may write in it: the write would succeed
      # but for the owner rule. Through the public entry point.
      var st: Stat
      if geteuid() == 0 or lstat("/tmp", st) != 0 or st.st_uid != 0 or
          access("/tmp", W_OK) != 0:
        echo "skipped: needs an unprivileged user and a root-owned, " &
          "writable /tmp"
        skip()
      else:
        let name = "clispec-owner-" & extractFilename(scratch) & ".rc"
        let r = cliEnsureProfileBlock("/tmp" / name, tag, "echo hi\n")
        checkpoint r.detail
        check r.outcome == crRefusedForeign
        check "/tmp is owned by uid 0" in r.detail
        check "register per user" in r.detail
        check "with sudo and --system" in r.detail
        check not fileExists("/tmp" / name)
        for kind, p in walkDir("/tmp"):
          check not p.extractFilename.startsWith("." & name & ".clispec-")
        # On the previous code the write went ahead: remove what it left, the
        # file of this run's own random name, by that exact path.
        if fileExists("/tmp" / name):
          removeFile("/tmp" / name)

    test "a directory that grants search but not read is passed through":
      # Through the public entry point. Linux opens such a directory O_PATH.
      when defined(linux):
        if geteuid() == 0:
          echo "skipped: run as root, no permission bit applies"
          skip()
        else:
          let d = newCase()
          createDir(d / "a/b")
          createDir(d / "c")
          writeFile(d / "a/b/.bashrc", "# mine\n")
          setFilePermissions(d / "a", {fpUserExec})      # 0100: on the way
          setFilePermissions(d / "c",                    # 0300: the file's own
            {fpUserWrite, fpUserExec})
          let r = cliEnsureProfileBlock(d / "a/b/.bashrc", tag, "echo hi\n")
          let r2 = cliEnsureProfileBlock(d / "c/.zshrc", tag, "echo hi\n")
          setFilePermissions(d / "a", {fpUserRead, fpUserWrite, fpUserExec})
          setFilePermissions(d / "c", {fpUserRead, fpUserWrite, fpUserExec})
          checkpoint r.detail & " / " & r2.detail
          check r.outcome == crInstalled
          check readFile(d / "a/b/.bashrc").contains("echo hi")
          check r2.outcome == crInstalled
          check readFile(d / "c/.zshrc").contains("echo hi")
          check entries(d / "c") == @[".zshrc"]
      else:
        echo "skipped: other systems open each directory O_RDONLY (a stated " &
          "limit)"
        skip()

    test "clean up":
      removeDir(scratch)
      check not dirExists(scratch)

else:
  suite "the registration writer through its public entry points":
    test "POSIX only":
      echo "skipped: creating a link on Windows needs a privilege"
      skip()
