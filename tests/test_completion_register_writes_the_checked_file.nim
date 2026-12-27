## test_completion_register_writes_the_checked_file: the private steps of
## ``clispec/completion_register`` (the module is included, so they can be
## driven one at a time) write, replace and remove only the file that was
## checked, whatever is put on its way afterwards.
##
## * Between the check and the write (``holdFile``, then the write): when the
##   path no longer leads to the checked file or directory, a read, a write
##   and a removal are each refused and nothing is written anywhere; the same
##   plan writes once the path is restored (the control).
## * The file judged is the one replaced or removed: a file with the same
##   bytes put at the name after the read is refused, and a writer that
##   recomputes takes the new file instead (the control).
## * The rename replaces only what was read: the same regular file, or
##   nothing (``renameIntoPlace``, driven directly).
## * The owner rule comes before anything is created: a write beside a file
##   in a root-owned ``/`` is refused by it, not by the file system.
## * The trusted-link rule, as a decision (``linkDecision``) over the facts
##   of a component (the writer's uid; is it a link; the owner of the link and
##   of the directory that holds it; is that directory ``/``, closed to other
##   writers, sticky), tested by a table on every host: the
##   Homebrew case, the staff case, another user's link in ``/tmp``, and the
##   links that must be followed.
## * A link another account owns is not followed: run as root, a link that
##   another account owns, in a directory it owns, leading to a directory
##   root owns, is refused at the hold, and nothing is written where it
##   leads (skipped otherwise: only root can set it up). Links this account
##   owns are followed, as the other cases show.
## * A taken temporary name is never opened: the next random name is used,
##   and a write whose every name is taken is refused.
## * A private file keeps its mode.
## * Which errors mean "no exclusive rename here" or "a link was met".
##
## These steps' signatures changed with the fix, so against the previous
## code this module fails to compile: it is red there at compile time only.
## The cases the public entry points allow are in
## ``test_completion_register_through_the_public_api``, which compiles
## against the previous code and fails there at run time. Not tested: the
## owner rule for a removal (it needs a second account), the fallback after
## an unavailable exclusive rename (no file system here refuses it), and the
## Windows writer (``nim check --os:windows`` in ``just lint`` compiles it).
##
## Real files, links and directories under a scratch directory made with
## ``createTempDir`` (a new directory of its own, never a predictable name in
## a shared temporary directory); nothing is mocked. POSIX only: creating a
## link on Windows needs a privilege.

import std/[algorithm, os, strutils, tempfiles, unittest]

include clispec/completion_register

when not defined(windows):
  # A new directory of this run's own (mkdtemp): nothing at a predictable
  # name in a shared temporary directory is ever followed or removed.
  # The trusted-link rule refuses a link in a directory a group other than
  # root's may write, so the scratch directories are made under umask 022
  # whatever the runner's umask is (002 on user-private-group systems).
  discard umask(Mode(0o022))
  let scratch = expandFilename(createTempDir("clispec-held-", ""))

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

  suite "completion_register writes the file it checked":

    test "reads, writes and removals reach only the checked file":
      let d = newCase()
      writeFile(d / ".bashrc", "# mine\n")
      writeFile(d / "other", "untouched\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let (prior, judged) = readHeldState(held)
      removeFile(d / ".bashrc")
      createSymlink(d / "other", d / ".bashrc")
      expect CliRegisterError:
        discard readHeld(held)
      expect CliRegisterError:
        replaceAtomically(held, "replaced\n", prior, judged)
      expect CliRegisterError:
        removeHeld(held, prior, judged)
      check readFile(d / "other") == "untouched\n"
      check symlinkExists(d / ".bashrc")
      check entries(d) == @[".bashrc", "other"]

    test "a write goes only into the checked directory":
      let d = newCase()
      createDir(d / "home/.config/fish")
      createDir(d / "elsewhere/fish")
      let held = holdFile(d / "home/.config/fish/config.fish",
        d / "home/.config/fish/config.fish")
      moveDir(d / "home/.config", d / "home/.config.old")
      createSymlink(d / "elsewhere", d / "home/.config")
      expect CliRegisterError:
        replaceAtomically(held, "set x 1\n", "", HeldState())
      check entries(d / "elsewhere") == @["fish"]
      check entries(d / "home/.config.old") == @["fish"]

    test "a write whose directory is no longer the checked one writes nothing":
      let d = newCase()
      createDir(d / "home")
      let held = holdFile(d / "home/.bashrc", d / "home/.bashrc")
      moveDir(d / "home", d / "home.old")
      createDir(d / "home")
      expect CliRegisterError:
        replaceAtomically(held, "x\n", "", HeldState())
      check entries(d / "home").len == 0
      check entries(d / "home.old").len == 0

    test "missing directories are created only where they were checked":
      let d = newCase()
      createDir(d / "home")
      createDir(d / "elsewhere")
      let held = holdFile(d / "home/.config/fish/config.fish",
        d / "home/.config/fish/config.fish")
      check held.missing == @[".config", "fish"]
      createSymlink(d / "elsewhere", d / "home/.config")
      expect CliRegisterError:
        replaceAtomically(held, "set x 1\n", "", HeldState())
      check entries(d / "elsewhere").len == 0
      # Control: with the link gone the same plan writes, creating both
      # directories, and leaves no temporary file.
      removeFile(d / "home/.config")
      replaceAtomically(held, "set x 1\n", "", HeldState(),
        mode = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead})
      check readFile(d / "home/.config/fish/config.fish") == "set x 1\n"
      check entries(d / "home") ==
        @[".config", ".config/fish", ".config/fish/config.fish"]
      check getFilePermissions(d / "home/.config/fish/config.fish") ==
        {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead}

    test "a private rc file keeps its mode, and its block comes out cleanly":
      let d = newCase()
      writeFile(d / ".zshrc", "# mine\n")
      setFilePermissions(d / ".zshrc", {fpUserRead, fpUserWrite})
      check cliEnsureProfileBlock(d / ".zshrc", tag, "echo hi\n").outcome ==
        crInstalled
      check getFilePermissions(d / ".zshrc") == {fpUserRead, fpUserWrite}
      check cliRemoveProfileBlock(d / ".zshrc", tag).outcome == crRemoved
      check readFile(d / ".zshrc") == "# mine\n"
      check getFilePermissions(d / ".zshrc") == {fpUserRead, fpUserWrite}
      check entries(d) == @[".zshrc"]

    proc stateOf(path: string): HeldState =
      var st: Stat
      doAssert lstat(path.cstring, st) == 0
      HeldState(exists: true, dev: uint64(st.st_dev), ino: uint64(st.st_ino),
        uid: int(st.st_uid))

    proc openDir(path: string): cint =
      result = posix.open(path.cstring, O_RDONLY)
      doAssert result >= 0

    test "a rename replaces only the file that was read":
      let d = newCase()
      writeFile(d / ".bashrc", "read\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let read = stateOf(d / ".bashrc")
      # Another file takes the name (an editor's save renames over it).
      writeFile(d / ".bashrc.new", "saved\n")
      moveFile(d / ".bashrc.new", d / ".bashrc")
      writeFile(d / "tmp", "ours\n")
      let dirfd = openDir(d)
      defer: discard posix.close(dirfd)
      expect CliRegisterError:
        renameIntoPlace(held, dirfd, "tmp", read)
      check readFile(d / ".bashrc") == "saved\n"
      # Control: the file that is there now is accepted.
      renameIntoPlace(held, dirfd, "tmp", stateOf(d / ".bashrc"))
      check readFile(d / ".bashrc") == "ours\n"

    test "a new file does not replace what appeared after the read":
      let d = newCase()
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      writeFile(d / ".bashrc", "appeared\n")
      writeFile(d / "tmp", "ours\n")
      let dirfd = openDir(d)
      defer: discard posix.close(dirfd)
      expect CliRegisterError:
        renameIntoPlace(held, dirfd, "tmp", HeldState())
      check readFile(d / ".bashrc") == "appeared\n"

    test "a write into a directory another user owns is refused":
      var root: Stat
      if geteuid() == 0 or lstat("/", root) != 0 or root.st_uid != 0 or
          access("/", W_OK) == 0:
        echo "skipped: needs an unprivileged user and a root-owned '/' it " &
          "cannot write (not so in a user-namespace sandbox)"
        skip()
      else:
        let dir = "/clispec-register-owner-" & $getCurrentProcessId()
        let held = holdFile(dir / "rc", dir / "rc")
        check held.anchor == "/"
        try:
          replaceAtomically(held, "x\n", "", HeldState())
          checkpoint "the write was not refused"
          fail()
        except CliRegisterError as e:
          check "owned by uid 0" in e.msg
        check not dirExists(dir)

    test "the owner rule comes before the temporary file":
      # Beside a file in '/', which only root may write: the owner rule
      # refuses the write (CliRegisterError) before a temporary file is
      # created, which would fail with EACCES (an OSError) instead.
      var root: Stat
      if geteuid() == 0 or lstat("/", root) != 0 or root.st_uid != 0 or
          access("/", W_OK) == 0:
        echo "skipped: needs an unprivileged user and a root-owned '/' it " &
          "cannot write"
        skip()
      else:
        let path = "/clispec-owner-first-" & randomTempSuffix() & ".rc"
        let held = holdFile(path, path)
        check held.missing.len == 0
        try:
          replaceAtomically(held, "x\n", "", HeldState())
          checkpoint "the write was not refused"
          fail()
        except CliRegisterError as e:
          check "owned by uid 0" in e.msg
        except OSError as e:
          checkpoint "refused only by the file system: " & e.msg
          fail()
        check not fileExists(path)

    test "the file judged is the one replaced":
      let d = newCase()
      writeFile(d / ".bashrc", "judged\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let (prior, judged) = readHeldState(held)
      check judged.exists
      # Another file takes the name after the read (an editor's save), with
      # the same bytes: only its identity tells it from the file judged.
      writeFile(d / ".bashrc.new", "judged\n")
      moveFile(d / ".bashrc.new", d / ".bashrc")
      expect CliRegisterError:
        replaceAtomically(held, "ours\n", prior, judged)
      check readFile(d / ".bashrc") == "judged\n"
      check entries(d) == @[".bashrc"]
      # Control: a writer that recomputes judges the new file and writes.
      let recompute = proc (current: string): string = current & "ours\n"
      replaceAtomically(held, "judged\nours\n", prior, judged, recompute)
      check readFile(d / ".bashrc") == "judged\nours\n"
      check entries(d) == @[".bashrc"]

    test "the file judged is the one removed":
      let d = newCase()
      writeFile(d / ".bashrc", "judged\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let (prior, judged) = readHeldState(held)
      # The same bytes, another file.
      writeFile(d / ".bashrc.new", "judged\n")
      moveFile(d / ".bashrc.new", d / ".bashrc")
      expect CliRegisterError:
        removeHeld(held, prior, judged)
      check readFile(d / ".bashrc") == "judged\n"
      # The same file, edited in place after the read: its bytes differ.
      let (bytes, now) = readHeldState(held)
      writeFile(d / ".bashrc", "edited\n")
      expect CliRegisterError:
        removeHeld(held, bytes, now)
      check readFile(d / ".bashrc") == "edited\n"
      # Control: the file and bytes that are there now are removed.
      let (bytes2, now2) = readHeldState(held)
      removeHeld(held, bytes2, now2)
      check entries(d).len == 0

    test "which errors mean no exclusive rename, and which a link":
      for e in [EINVAL, ENOSYS, ENOTSUP, EOPNOTSUPP, EPERM]:
        check noExclusiveRename(OSErrorCode(e))
      for e in [EEXIST, EACCES, ENOENT, EXDEV]:
        check not noExclusiveRename(OSErrorCode(e))
      for e in [ELOOP, EMLINK, ENOTDIR]:
        check linkMet(OSErrorCode(e))
      check not linkMet(OSErrorCode(ENOENT))

    test "a taken temporary name is never opened; the next name is used":
      let d = newCase()
      writeFile(d / "other", "untouched\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let taken = "." & ".bashrc.clispec-" & repeat('a', 16) & ".tmp"
      createSymlink(d / "other", d / taken)
      var calls = 0
      let suffix = proc (): string =
        inc calls
        if calls == 1: repeat('a', 16) else: repeat('b', 16)
      let dirfd = openDir(d)
      defer: discard posix.close(dirfd)
      let (fd, name) = createTemp(held, dirfd, 0o644, suffix)
      discard posix.close(fd)
      check name == "." & ".bashrc.clispec-" & repeat('b', 16) & ".tmp"
      check name == tempName(held, repeat('b', 16))
      check readFile(d / "other") == "untouched\n"
      check symlinkExists(d / taken)
      # Every name taken: refused after the last try.
      let same = proc (): string = repeat('a', 16)
      expect CliRegisterError:
        discard createTemp(held, dirfd, 0o644, same)
      check readFile(d / "other") == "untouched\n"
      check randomTempSuffix() != randomTempSuffix()
      check randomTempSuffix().len == 16

    test "the trusted-link rule, as a table of facts":
      # Per row: the writer's uid; is the component a link; the link's owner;
      # the owner of the directory holding it; is that directory /; is its
      # mode closed to other writers (no world write, group write only for
      # root's group); is it sticky; and the decision. uid 0 is root; 501
      # owns Homebrew's directories (Intel macOS); 1001 is in a group that
      # may write a root-owned directory (Debian's staff, /usr/local 2775);
      # 65534 is the overflow uid, as / shows in a user namespace.
      const rows = [
        (0, false, 501, 501, false, true, false, ldAccept),             # not a link
        (0, true, 0, 0, false, true, false, ldAccept),                  # root's link, root's directory
        (0, true, 501, 501, false, true, false, ldRefuseDirOwner),      # Homebrew's link, Homebrew's directory
        (0, true, 0, 501, false, true, false, ldRefuseDirOwner),        # root's link, Homebrew may replace it
        (0, true, 1001, 0, false, true, false, ldRefuseLinkOwner),      # planted in a root directory it may not write
        (0, true, 0, 0, false, false, false, ldRefuseDirOpen),          # staff may rename a root link into /usr/local
        (0, true, 1001, 0, false, false, false, ldRefuseDirOpen),       # staff's own link in /usr/local
        (1000, true, 1000, 1000, false, true, false, ldAccept),         # the user's own dotfiles link
        (1000, true, 0, 0, false, true, false, ldAccept),               # a system link
        (1000, true, 1000, 0, false, false, true, ldAccept),            # the user's link in /tmp (sticky)
        (1000, true, 1001, 0, false, false, true, ldRefuseLinkOwner),   # another user's link in /tmp
        (1000, true, 1000, 1001, false, true, false, ldRefuseDirOwner), # the user's link in another's directory
        (1000, true, 65534, 65534, true, true, false, ldAccept),        # /bin or /home in a user namespace
        (0, true, 0, 0, true, false, false, ldRefuseDirOpen),           # a / anyone may write
        (0, true, 1001, 0, true, false, true, ldRefuseLinkOwner),       # an open sticky /: no exemption
        (1000, true, 1000, 1000, false, false, false, ldRefuseDirOpen), # a 0775 user-private-group directory
        (1000, true, 1000, 1001, false, false, true, ldRefuseDirOwner), # a sticky directory another account owns
      ]
      for (writer, isLink, linkOwner, dirOwner, isRoot, closed, sticky, want) in rows:
        checkpoint $writer & " " & $isLink & " " & $linkOwner & " " & $dirOwner &
          " " & $isRoot & " " & $closed & " " & $sticky
        check linkDecision(writer, isLink, linkOwner, dirOwner, isRoot, closed,
          sticky) == want

    test "a directory's mode, judged for the trusted-link rule":
      check dirModeTrusted(0, 0o755)
      check dirModeTrusted(0, 0o775)        # group write, root's group
      check not dirModeTrusted(50, 0o2775)  # Debian's root:staff /usr/local
      check not dirModeTrusted(0, 0o1777)   # /tmp: open, sticky (decided apart)
      check dirModeTrusted(1000, 0o700)

    test "the trusted-link rule is read from the directory's mode":
      # Not root: a link of this account's own in a directory anyone may
      # write is refused, the same directory made sticky is accepted, and
      # closed again it is accepted (the control).
      let d = newCase()
      createDir(d / "real")
      createDir(d / "open")
      createSymlink(d / "real", d / "open/link")
      setFilePermissions(d / "open", {fpUserRead, fpUserWrite, fpUserExec,
        fpGroupRead, fpGroupWrite, fpGroupExec, fpOthersRead, fpOthersWrite,
        fpOthersExec})
      try:
        discard holdFile(d / "open/link/.bashrc", "prog")
        checkpoint "the hold followed a link in an open directory"
        fail()
      except CliRegisterError as e:
        check "which accounts other than its owner and root can change" in e.msg
      doAssert chmod((d / "open").cstring, Mode(0o1777)) == 0
      check holdFile(d / "open/link/.bashrc", "prog").path ==
        expandFilename(d / "real") / ".bashrc"
      doAssert chmod((d / "open").cstring, Mode(0o755)) == 0
      check holdFile(d / "open/link/.bashrc", "prog").path ==
        expandFilename(d / "real") / ".bashrc"

    test "a link another account owns is not followed":
      if geteuid() != 0:
        skip()   # needs root, to give a link to another account
      else:
        let d = newCase()
        createDir(d / "theirs")
        createDir(d / "target")
        createSymlink(d / "target", d / "theirs/completions")
        if lchown((d / "theirs/completions").cstring, Uid(65534),
            Gid(65534)) != 0 or
            chown((d / "theirs").cstring, Uid(65534), Gid(65534)) != 0:
          skip()   # uid 65534 is not mapped here (a user namespace)
        else:
          try:
            discard holdFile(d / "theirs/completions/_prog", "prog")
            checkpoint "the hold followed the link"
            fail()
          except CliRegisterError as e:
            check "is a link owned by uid 65534" in e.msg
          check entries(d / "target").len == 0

    test "clean up":
      removeDir(scratch)
      check not dirExists(scratch)

else:
  suite "completion_register writes the file it checked":
    test "POSIX only":
      echo "skipped: creating a link on Windows needs a privilege; the " &
        "Windows writer is the by-name one"
      skip()
