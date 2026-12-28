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
## * A link another account owns is not followed. Run as root, two cases:
##   a link another account owns in root's own directory is refused naming
##   the link's owner; one in a directory that account owns as well is
##   refused naming the directory's owner, which is judged first. Nothing is
##   written where either leads (skipped otherwise: only root can set them
##   up). Links this account owns are followed, as the other cases show.
## * The end of a link chain is the person's: removing the block that was
##   all ``~/.zshrc -> dotfiles/zshrc`` held leaves ``dotfiles/zshrc`` empty;
##   a file reached directly is removed (the control).
## * A replacement keeps the file's group (skipped without a second group);
##   a group the account cannot give is refused, naming it (skipped as
##   root).
## * An exclusive rename refused with ``EPERM`` refuses the write; a missing
##   one (``EINVAL``) takes the re-checked plain rename (``renameIntoPlace``
##   with its exclusive rename passed in).
## * The directory written in is closed to other accounts: writable by every
##   account (sticky or not), an ACL entry for another account (setfacl;
##   skipped without it), or a group another account can use is refused; a
##   group-writable directory of the account's private group is written, as
##   under umask 002 (a new file still 0644). A new rc file gets 0644 less
##   the umask's bits. The deepest existing directory
##   is judged again at the write, and its identity is the one the hold
##   walked (``afterAnchorWalk``). A file made read-only after it was
##   judged is refused.
## * A group is private only to the account the listing shows alone:
##   ``groupIsPrivate`` over listings the case builds, both answers
##   (incomplete, the account missing, another primary or member, a second
##   line with the same gid), and ``privateGroup`` through its listing seam.
## * The end of a link chain stays after a concurrent edit that leaves only
##   the block (``removeProfileBlockHeld`` with an edit made during the
##   write); a file reached directly is removed (the control).
## * A group is private only where every account can be listed: the
##   nsswitch.conf parser over its cases (malformed lines and
##   ``initgroups:`` included), and ``privateGroup`` over files of the
##   test's own.
## * The trusted-link rule takes the private-group exception for a writer
##   that is not root; root refuses a link in a directory of its own
##   private group (the container run plants that group; skipped
##   elsewhere).
## * A temporary file stays ``0600`` until its text is complete, its mode
##   given last; a failure there leaves no temporary file and the old bytes.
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
## owner rule for a removal (it needs a second account) and the Windows
## writer (``nim check --os:windows`` in ``just lint`` compiles it).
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
        uid: int(st.st_uid), gid: int(st.st_gid))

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
      for e in [EINVAL, ENOSYS, ENOTSUP, EOPNOTSUPP]:
        check noExclusiveRename(OSErrorCode(e))
      # EPERM: the rename was refused, and so is the write.
      for e in [EPERM, EEXIST, EACCES, ENOENT, EXDEV]:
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
      let (fd, name) = createTemp(held, dirfd, suffix)
      discard posix.close(fd)
      check name == "." & ".bashrc.clispec-" & repeat('b', 16) & ".tmp"
      check name == tempName(held, repeat('b', 16))
      check readFile(d / "other") == "untouched\n"
      check symlinkExists(d / taken)
      # Every name taken: refused after the last try.
      let same = proc (): string = repeat('a', 16)
      expect CliRegisterError:
        discard createTemp(held, dirfd, same)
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
      # An ACL: on Linux the group bits are then its mask, on macOS an
      # allow entry granting a modifying right counts whatever the mode.
      check not dirModeTrusted(0, 0o775, hasAcl = true)
      check dirModeTrusted(0, 0o755, hasAcl = true)
      check not dirModeTrusted(0, 0o755, aclGrantsModify = true)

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
      # The link alone is another account's; its directory is root's own
      # (0755), so the refusal names the link's owner.
      if geteuid() != 0:
        skip()   # needs root, to give a link to another account
      else:
        let d = newCase()
        createDir(d / "ours")
        createDir(d / "target")
        createSymlink(d / "target", d / "ours/completions")
        if lchown((d / "ours/completions").cstring, Uid(65534),
            Gid(65534)) != 0:
          skip()   # uid 65534 is not mapped here (a user namespace)
        else:
          try:
            discard holdFile(d / "ours/completions/_prog", "prog")
            checkpoint "the hold followed the link"
            fail()
          except CliRegisterError as e:
            check "is a link owned by uid 65534" in e.msg
          check entries(d / "target").len == 0

    test "a link in a directory another account owns is not followed":
      # The link and its directory are another account's: the directory's
      # owner is judged first, and the refusal names it.
      if geteuid() != 0:
        skip()   # needs root, to give a directory to another account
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
            check ("is a link in " & d / "theirs" & ", which uid 65534 owns") in
              e.msg
          check entries(d / "target").len == 0

    proc refusalOf(path, content: string): string =
      ## The refusal's message when ``content`` is written to ``path`` as a
      ## new file, or "" when the write went through.
      try:
        let held = holdFile(path, path)
        replaceAtomically(held, content, "", HeldState())
      except CliRegisterError as e:
        return e.msg

    proc secondGroup(): int =
      ## A group of this account's that is neither its effective nor its
      ## passwd primary group (they differ under sg), or -1.
      let pw = getpwuid(geteuid())
      var groups: array[0..255, Gid]
      let n = getgroups(256, addr groups)
      for k in 0 ..< max(n, 0):
        if groups[k] != getegid() and (pw == nil or groups[k] != pw.pw_gid):
          return int(groups[k])
      -1

    test "removing the last block empties the end of a link chain":
      # ~/.zshrc -> dotfiles/zshrc, which held only the block: the chain and
      # its end are the person's, so the end is left empty, not removed
      # (which would leave ~/.zshrc dangling).
      let d = newCase()
      createDir(d / "dotfiles")
      writeFile(d / "dotfiles/zshrc", "")
      createSymlink(d / "dotfiles/zshrc", d / ".zshrc")
      check cliEnsureProfileBlock(d / ".zshrc", tag, "echo hi\n").outcome ==
        crInstalled
      check readFile(d / "dotfiles/zshrc").len > 0
      check cliRemoveProfileBlock(d / ".zshrc", tag).outcome == crRemoved
      check symlinkExists(d / ".zshrc")
      check fileExists(d / "dotfiles/zshrc")
      check readFile(d / "dotfiles/zshrc") == ""
      # Control: a file reached directly that held only the block goes.
      check cliEnsureProfileBlock(d / ".bashrc", tag, "echo hi\n").outcome ==
        crInstalled
      check cliRemoveProfileBlock(d / ".bashrc", tag).outcome == crRemoved
      check not fileExists(d / ".bashrc")

    test "a replacement keeps the file's group":
      let other = secondGroup()
      if other < 0:
        skip()   # this account has no second group to give the file
      else:
        let d = newCase()
        writeFile(d / ".bashrc", "mine\n")
        doAssert chown(cstring(d / ".bashrc"), getuid(), Gid(other)) == 0
        let held = holdFile(d / ".bashrc", d / ".bashrc")
        let (prior, judged) = readHeldState(held)
        replaceAtomically(held, "x\n", prior, judged)
        var st: Stat
        doAssert lstat(cstring(d / ".bashrc"), st) == 0
        check readFile(d / ".bashrc") == "x\n"
        check int(st.st_gid) == other

    test "a group this account cannot give is refused, naming it":
      if geteuid() == 0:
        skip()   # root may give any group
      else:
        var groups: array[0..255, Gid]
        let n = getgroups(256, addr groups)
        var foreign = -1
        for g in 0 .. 65533:
          var mine = Gid(g) == getegid()
          for k in 0 ..< max(n, 0):
            if groups[k] == Gid(g): mine = true
          if not mine:
            foreign = g
            break
        let d = newCase()
        let held = holdFile(d / ".bashrc", d / ".bashrc")
        let dirfd = openDir(d)
        defer: discard posix.close(dirfd)
        let (fd, tmp) = createTemp(held, dirfd)
        defer:
          discard posix.close(fd)
          discard c_unlinkat(dirfd, tmp.cstring, 0)
        var msg = ""
        try:
          keepGroup(held, fd, tmp, foreign)
        except CliRegisterError as e:
          msg = e.msg
        check "belongs to the group" in msg
        check ("gid " & $foreign) in msg

    test "an exclusive rename refused with EPERM refuses the write":
      let d = newCase()
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let dirfd = openDir(d)
      defer: discard posix.close(dirfd)
      let (fd, tmp) = createTemp(held, dirfd)
      discard posix.close(fd)
      let eperm: RenameExclusive =
        proc (dirfd: cint; src, dst: string): OSErrorCode = OSErrorCode(EPERM)
      expect CliRegisterError:
        renameIntoPlace(held, dirfd, tmp, HeldState(), eperm)
      check not fileExists(d / ".bashrc")
      # The exclusive rename missing (EINVAL): the re-checked plain rename.
      let einval: RenameExclusive =
        proc (dirfd: cint; src, dst: string): OSErrorCode = OSErrorCode(EINVAL)
      renameIntoPlace(held, dirfd, tmp, HeldState(), einval)
      check fileExists(d / ".bashrc")

    test "a directory every account may write is refused, sticky or not":
      for mode in [0o777, 0o1777, 0o757]:
        let d = newCase()
        createDir(d / "home")
        doAssert chmod(cstring(d / "home"), Mode(mode)) == 0
        check "may be written by every account" in
          refusalOf(d / "home/.bashrc", "x\n")
        check entries(d / "home").len == 0
        # Nor a file whose own directory does not exist yet: the deepest
        # existing directory is judged by the same rule.
        check "may be written by every account" in
          refusalOf(d / "home/.config/fish/x.fish", "x\n")
        check entries(d / "home").len == 0

    test "the anchor is judged again when the write creates directories":
      # Held while ~/.config/fish does not exist: the anchor is home. Made
      # writable by every account after the hold, it is refused at the write.
      let d = newCase()
      createDir(d / "home")
      let held = holdFile(d / "home/.config/fish/x.fish", "x.fish")
      doAssert chmod(cstring(d / "home"), Mode(0o777)) == 0
      var msg = ""
      try:
        replaceAtomically(held, "x\n", "", HeldState())
      except CliRegisterError as e:
        msg = e.msg
      check "may be written by every account" in msg
      check entries(d / "home").len == 0

    test "the anchor's identity is the directory the walk judged":
      # The directory is swapped right after the hold walked it
      # (``afterAnchorWalk``). The hold keeps the identity of the directory
      # it judged, so the write is refused; the swapped-in directory and the
      # judged one are both left as they were.
      let d = newCase()
      createDir(d / "home")
      writeFile(d / "home/.bashrc", "mine\n")
      let swap = proc (anchor: string) {.gcsafe.} =
        {.cast(gcsafe).}:  # the case's own variables, one thread
          moveDir(d / "home", d / "home.judged")
          createDir(d / "home")
      let held = holdFile(d / "home/.bashrc", d / "home/.bashrc",
        afterAnchorWalk = swap)
      expect CliRegisterError:
        replaceAtomically(held, "x\n", "", HeldState())
      check entries(d / "home").len == 0
      check readFile(d / "home.judged/.bashrc") == "mine\n"

    test "a file made read-only after it was judged is refused":
      let d = newCase()
      writeFile(d / ".bashrc", "mine\n")
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let (prior, judged) = readHeldState(held)
      doAssert chmod(cstring(d / ".bashrc"), Mode(0o444)) == 0
      var msg = ""
      try:
        replaceAtomically(held, "x\n", prior, judged)
      except CliRegisterError as e:
        msg = e.msg
      check "is read-only" in msg
      check readFile(d / ".bashrc") == "mine\n"

    test "a group-writable directory is refused unless its group is private":
      let other = secondGroup()
      if other >= 0:
        let d = newCase()
        createDir(d / "home")
        doAssert chown(cstring(d / "home"), getuid(), Gid(other)) == 0
        doAssert chmod(cstring(d / "home"), Mode(0o775)) == 0
        check not privateGroup(other)
        let msg = refusalOf(d / "home/.bashrc", "x\n")
        check "may be written by the group" in msg
        check "cannot be confirmed as this account's alone" in msg
        check entries(d / "home").len == 0
      let own = newCase()
      createDir(own / "home")
      doAssert chmod(cstring(own / "home"), Mode(0o775)) == 0
      let msg = refusalOf(own / "home/.bashrc", "x\n")
      if privateGroup(int(getegid())):
        check msg == ""
        check readFile(own / "home/.bashrc") == "x\n"
      else:
        check "may be written by the group" in msg
        check entries(own / "home").len == 0

    test "a new rc file follows the umask, a named mode and an old file do not":
      let d = newCase()
      createDir(d / "home")
      writeFile(d / "home/.zshrc", "old\n")
      doAssert chmod(cstring(d / "home/.zshrc"), Mode(0o644)) == 0
      let old = umask(Mode(0o077))
      defer: discard umask(old)
      proc modeOf(name: string): int =
        var st: Stat
        doAssert lstat(cstring(d / "home" / name), st) == 0
        int(st.st_mode) and 0o7777
      check cliEnsureProfileBlock(d / "home/.bashrc", tag, "echo hi\n").outcome ==
        crInstalled
      check modeOf(".bashrc") == 0o600
      check cliEnsureProfileBlock(d / "home/.zshrc", tag, "echo hi\n").outcome ==
        crInstalled
      check modeOf(".zshrc") == 0o644
      let named = holdFile(d / "home/named", d / "home/named")
      replaceAtomically(named, "x\n", "", HeldState(),
        mode = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead})
      check modeOf("named") == 0o644
      # Reading the umask left it as it was.
      check int(umask(Mode(0o077))) == 0o077

    test "under umask 002 a user-private group's directories are written":
      # The layout a umask of 002 makes (Debian, Fedora): every directory is
      # group-writable, and the group is the user's own. Written when that
      # group is private, refused otherwise; a new file still gets 0644,
      # not the 0664 the umask would give it.
      let old = umask(Mode(0o002))
      defer: discard umask(old)
      let d = newCase()
      createDir(d / "home")
      var st: Stat
      doAssert lstat(cstring(d / "home"), st) == 0
      check (int(st.st_mode) and 0o777) == 0o775
      let msg = refusalOf(d / "home/.config/fish/x.fish", "x\n")
      # The file's own directory, made under the same umask: judged when the
      # file is written, not only as the deepest existing directory.
      createDir(d / "home/.bashrc.d")
      let own = refusalOf(d / "home/.bashrc.d/prog.sh", "y\n")
      if privateGroup(int(getegid())):
        check msg == ""
        doAssert lstat(cstring(d / "home/.config/fish/x.fish"), st) == 0
        check (int(st.st_mode) and 0o777) == 0o644
        check own == ""
        check readFile(d / "home/.bashrc.d/prog.sh") == "y\n"
      else:
        check "may be written by the group" in msg
        check "may be written by the group" in own
        check entries(d / "home") == @[".bashrc.d"]

    test "a directory with an ACL entry for another account is refused":
      # setfacl gives one named user write; the group bits become the mask.
      let setfacl = findExe("setfacl")
      if setfacl.len == 0:
        skip()   # setfacl is not on PATH
      else:
        let d = newCase()
        createDir(d / "home")
        if execShellCmd(quoteShell(setfacl) & " -m u:nobody:rwx " &
            quoteShell(d / "home")) != 0:
          skip()   # this file system takes no ACL
        else:
          check "carries an ACL" in refusalOf(d / "home/.bashrc", "x\n")
          check entries(d / "home").len == 0

    test "only sources whose accounts can all be listed make a group private":
      check nsswitchListsLocalOnly(
        "passwd: files systemd\ngroup: files [success=merge] systemd\n")
      check nsswitchListsLocalOnly(
        "# passwd: sss\npasswd: files\ngroup:\tfiles\n")
      # An action in brackets names no source.
      check nsswitchListsLocalOnly(
        "passwd: files [NOTFOUND=return] systemd\ngroup: files\n")
      check not nsswitchListsLocalOnly(
        "passwd: files [NOTFOUND=return] sss\ngroup: files\n")
      check not nsswitchListsLocalOnly("passwd: files sss\ngroup: files sss\n")
      check not nsswitchListsLocalOnly("passwd: files ldap\ngroup: files\n")
      check not nsswitchListsLocalOnly("passwd: files winbind\ngroup: files\n")
      check not nsswitchListsLocalOnly("passwd: nis\ngroup: nis\n")
      check not nsswitchListsLocalOnly("passwd: compat\ngroup: compat\n")
      # A malformed line: a bracket left open, one closed without being
      # opened, one opened inside another.
      check not nsswitchListsLocalOnly("passwd: files\ngroup: files [ sss\n")
      check not nsswitchListsLocalOnly(
        "passwd: files ] systemd\ngroup: files\n")
      check not nsswitchListsLocalOnly(
        "passwd: files [[NOTFOUND=return]] systemd\ngroup: files\n")
      # initgroups: decides an account's other groups when it is there.
      check nsswitchListsLocalOnly(
        "passwd: files\ngroup: files\ninitgroups: files systemd\n")
      check not nsswitchListsLocalOnly(
        "passwd: files\ngroup: files\ninitgroups: sss\n")
      check not nsswitchListsLocalOnly(
        "passwd: files\ngroup: files\n" &
        "initgroups: files [SUCCESS=continue] sss\n")
      # A missing line, a line without a source, no file at all.
      check not nsswitchListsLocalOnly("passwd: files\n")
      check not nsswitchListsLocalOnly("passwd:\ngroup: files\n")
      check not nsswitchListsLocalOnly("")

    test "a group is private only to the account the listing shows alone":
      # groupIsPrivate over listings this case builds, so both answers are
      # checked on every host. alice is uid 1000 with gid 1000; bob is 1001.
      let base = AccountListing(complete: true,
        accounts: @[("alice", 1000, 1000), ("bob", 1001, 1001)],
        groups: @[("alice", 1000, newSeq[string]()),
                  ("bob", 1001, newSeq[string]())])
      check groupIsPrivate(1000, 1000, base)
      # Her own name listed as a member is still hers alone.
      var own = base
      own.groups[0].members = @["alice"]
      check groupIsPrivate(1000, 1000, own)
      # A listing that ended with an error proves nothing.
      var cut = base
      cut.complete = false
      check not groupIsPrivate(1000, 1000, cut)
      # The account itself missing from the listing.
      check not groupIsPrivate(1000, 1002, base)
      # Not her primary group.
      check not groupIsPrivate(1001, 1000, base)
      # Another account with it as its primary group.
      var shared = base
      shared.accounts.add(("carol", 1002, 1000))
      check not groupIsPrivate(1000, 1000, shared)
      # Another member on its line.
      var member = base
      member.groups[0].members = @["bob"]
      check not groupIsPrivate(1000, 1000, member)
      # A second line with the same gid (groupadd -o) that lists another
      # member: initgroups reads every line.
      var second = base
      second.groups.add(("devs", 1000, @["bob"]))
      check not groupIsPrivate(1000, 1000, second)
      # No group line for the gid at all.
      var lineless = base
      lineless.groups = @[("bob", 1001, newSeq[string]())]
      check not groupIsPrivate(1000, 1000, lineless)
      # privateGroup through its listing: this account private by a listing
      # the case builds, with local sources, and not with sss.
      let d = newCase()
      writeFile(d / "local.conf", "passwd: files\ngroup: files\n")
      writeFile(d / "sss.conf", "passwd: files sss\ngroup: files sss\n")
      let mine: AccountLister = proc (): AccountListing =
        result = AccountListing(complete: true,
          accounts: @[("me", int(geteuid()), 4242)],
          groups: @[("me", 4242, newSeq[string]())])
      check privateGroup(4242, d / "local.conf", mine)
      check not privateGroup(4242, d / "sss.conf", mine)
      check not privateGroup(4243, d / "local.conf", mine)

    test "the end of a link chain stays after a concurrent edit too":
      # The block is taken out of a file that holds more, and while it is
      # written an editor leaves only the block: the write starts again from
      # what the file holds now, which leaves nothing. A file reached through
      # a link is then left empty; one reached directly is removed (the
      # control).
      let d = newCase()
      discard cliEnsureProfileBlock(d / "block-only", tag, "echo hi\n")
      let blockOnly = readFile(d / "block-only")
      for viaLink in [true, false]:
        let target = d / (if viaLink: "dotfiles-zshrc" else: ".bashrc")
        writeFile(target, "# mine\n")
        let asked = if viaLink: d / ".zshrc" else: target
        if viaLink:
          createSymlink(target, asked)
        check cliEnsureProfileBlock(asked, tag, "echo hi\n").outcome ==
          crInstalled
        let (writePath, links) = rcWritePathLinks(asked)
        var held = holdFile(writePath, asked)
        held.followedLinks = links
        var edited = false
        let edit = proc () {.gcsafe.} =
          {.cast(gcsafe).}:  # the case's own variables, one thread
            if not edited:
              edited = true
              writeFile(target, blockOnly)
        check removeProfileBlockHeld(held, asked, tag, false, edit)
        check edited
        if viaLink:
          check symlinkExists(asked)
          check fileExists(target)
          check readFile(target) == ""
        else:
          check not fileExists(target)

    test "an nsswitch.conf that names another source or cannot be read":
      # privateGroup reads the file it is given. With one that names only
      # files the account's own group is judged by the listing alone;
      # another source, a missing file or an unreadable one makes it not
      # private, whatever the listing says.
      let d = newCase()
      let pw = getpwuid(geteuid())
      doAssert pw != nil
      let own = int(pw.pw_gid)
      writeFile(d / "local.conf", "passwd: files\ngroup: files\n")
      writeFile(d / "sss.conf", "passwd: files sss\ngroup: files sss\n")
      writeFile(d / "unreadable.conf", "passwd: files\ngroup: files\n")
      doAssert chmod(cstring(d / "unreadable.conf"), Mode(0o000)) == 0
      let listed = privateGroup(own, d / "local.conf")
      checkpoint "the listing alone takes gid " & $own & " as private: " &
        $listed
      check not privateGroup(own, d / "sss.conf")
      check not privateGroup(own, d / "missing.conf")
      if geteuid() != 0:
        # Root reads a 0000 file all the same.
        check not privateGroup(own, d / "unreadable.conf")

    test "a link in a directory of the writer's private group is followed":
      # Under umask 002 a user's directories are 0775 in the user's own
      # group: only the user can change a link there. For a writer that is
      # not root it is followed when that group is private, and refused
      # otherwise.
      if geteuid() == 0:
        skip()   # root never takes the private-group exception (next case)
      else:
        let d = newCase()
        createDir(d / "home")
        createDir(d / "dotfiles")
        writeFile(d / "dotfiles/zshrc", "# mine\n")
        doAssert chmod(cstring(d / "home"), Mode(0o775)) == 0
        createSymlink(d / "dotfiles/zshrc", d / "home/.zshrc")
        var st: Stat
        doAssert lstat(cstring(d / "home"), st) == 0
        let res = cliEnsureProfileBlock(d / "home/.zshrc", tag, "echo hi\n")
        check symlinkExists(d / "home/.zshrc")
        if privateGroup(int(st.st_gid)):
          check res.outcome == crInstalled
          check "echo hi" in readFile(d / "dotfiles/zshrc")
        else:
          check res.outcome != crInstalled
          check readFile(d / "dotfiles/zshrc") == "# mine\n"

    test "root does not follow a link in a directory of its own private group":
      # The private-group exception is for a writer that is not root. The
      # container run gives root a private primary group of its own; a
      # root-owned 0775 directory in that group holds a link, refused all
      # the same.
      let pw = getpwuid(0)
      # Copied at once: `privateGroup` lists the accounts, and a C library may
      # keep that listing's entry where `pw` points.
      let gid = if pw == nil: -1 else: int(pw.pw_gid)
      if geteuid() != 0:
        skip()   # this case needs root
      elif gid <= 0 or not privateGroup(gid):
        skip()   # root's primary group is root's own (gid 0) or not private
      else:
        let d = newCase()
        createDir(d / "home")
        createDir(d / "dotfiles")
        writeFile(d / "dotfiles/zshrc", "# mine\n")
        doAssert chown(cstring(d / "home"), Uid(0), Gid(gid)) == 0
        doAssert chmod(cstring(d / "home"), Mode(0o775)) == 0
        createSymlink(d / "dotfiles/zshrc", d / "home/.zshrc")
        expect CliRegisterError:
          discard holdFile(rcWritePath(d / "home/.zshrc"), d / "home/.zshrc")
        check readFile(d / "dotfiles/zshrc") == "# mine\n"

    test "a temporary file stays 0600 until its text is complete":
      # The mode comes last: root keeps a set-id bit across its own
      # write(2), so a mode given first would leave a half-written set-id
      # file under the temporary name. Looked at after the write, before the
      # group and the mode; a failure injected there leaves no temporary
      # file and the old bytes.
      let d = newCase()
      writeFile(d / ".bashrc", "mine\n")
      doAssert chmod(cstring(d / ".bashrc"), Mode(0o4755)) == 0
      var seen = -1
      let look = proc () {.gcsafe.} =
        {.cast(gcsafe).}:  # the case's own variables, one thread
          for kind, p in walkDir(d):
            if extractFilename(p).startsWith("..bashrc.clispec-"):
              var st: Stat
              doAssert lstat(cstring(p), st) == 0
              seen = int(st.st_mode) and 0o7777
      let held = holdFile(d / ".bashrc", d / ".bashrc")
      let (prior, judged) = readHeldState(held)
      replaceAtomically(held, "x\n", prior, judged, afterWrite = look)
      check seen >= 0
      check (seen and not 0o600) == 0
      var st: Stat
      doAssert lstat(cstring(d / ".bashrc"), st) == 0
      check (int(st.st_mode) and 0o7777) == 0o4755
      check readFile(d / ".bashrc") == "x\n"
      let fail = proc () {.gcsafe.} = raise newException(IOError, "injected")
      let (prior2, judged2) = readHeldState(held)
      expect IOError:
        replaceAtomically(held, "y\n", prior2, judged2, afterWrite = fail)
      check entries(d) == @[".bashrc"]
      check readFile(d / ".bashrc") == "x\n"

    test "clean up":
      removeDir(scratch)
      check not dirExists(scratch)

else:
  suite "completion_register writes the file it checked":
    test "POSIX only":
      echo "skipped: creating a link on Windows needs a privilege; the " &
        "Windows writer is the by-name one"
      skip()
