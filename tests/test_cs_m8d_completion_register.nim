## test_cs_m8d_completion_register: ``clispec/completion_register`` writes a
## program's completion files and rc or profile blocks where
## ``clispec/completion_install`` locates them, leaves a second run
## unchanged, removes exactly what it wrote, and never edits what is not its
## own.
##
## Every case runs against real files in a fresh temporary directory, which
## stands in for the home directory (``HOME``, ``XDG_*`` and ``ZDOTDIR``
## point into it) or, for a system-wide registration, for the machine's root
## (``systemRoot``). Nothing is mocked: the writes, the symlinks, the
## permissions and the encodings are the file system's. That the shells then
## load what was written is ``e2e_cs_m5_real_shell_completion``'s
## "registered" legs, which run real bash, zsh and fish.

import std/[os, osproc, sequtils, strutils, tempfiles, times, unittest]

import clispec

const program = "shx"

var scratch = ""

proc removeTree(path: string) =
  ## ``removeDir``, made safe when ``path`` holds a directory symlink (the
  ## escape test's). ``os.removeDir`` recurses into a ``pcLinkToDir`` entry
  ## through ``removeFile``, which cannot delete a reparse point on
  ## Windows ("Access is denied") and, called on the link itself instead,
  ## silently deletes the files behind it; unlink it without recursing
  ## (plain ``rmdir``, no ``/s``) instead.
  when defined(windows):
    if dirExists(path):
      for kind, p in walkDir(path):
        case kind
        of pcDir: removeTree(p)
        of pcLinkToDir: discard execCmd("cmd /c rmdir \"" & p & "\"")
        of pcFile, pcLinkToFile: removeFile(p)
    removeDir(path)
  else:
    removeDir(path)

proc fresh(name: string): string =
  ## An empty directory for one case.
  result = scratch / name
  if dirExists(result):
    removeTree(result)
  createDir(result)

proc envAt(home: string): CliInstallEnv =
  CliInstallEnv(home: home, xdgDataHome: home / ".local" / "share",
    xdgConfigHome: home / ".config", zdotdir: home)

proc shells(list: varargs[CliShell]): seq[CliFoundShell] =
  for s in list:
    result.add CliFoundShell(shell: s, edition: cpePwsh,
      executable: "/usr/bin/" & $s)

proc userReg(home: string; list: seq[CliFoundShell] =
               shells(cshBash, cshZsh, cshFish, cshPowerShell)):
    CliCompletionRegistration =
  CliCompletionRegistration(program: program, scope: cisUser, shells: list,
    env: envAt(home), user: "nobody-" & $getCurrentProcessId(),
    systemRoot: home / "no-system")

proc outcomes(entries: seq[CliRegisterEntry]): seq[string] =
  for e in entries:
    result.add $e.shell & " " & $e.target & " " & $e.outcome

proc only(entries: seq[CliRegisterEntry]; outcome: CliRegisterOutcome): bool =
  for e in entries:
    if e.outcome != outcome:
      return false
  entries.len > 0

proc tag(): string = "# >>> clispec-completion:" & program & " >>>"
proc endTag(): string = "# <<< clispec-completion:" & program & " <<<"

proc dropDrive(path: string): string =
  ## ``path`` without a leading drive letter, as ``completion_register``'s
  ## own ``rooted`` drops one before joining under a test root.
  if path.len >= 2 and path[1] == ':': path[2 .. ^1] else: path

suite "test_cs_m8d_completion_register":

  setup:
    if scratch.len == 0:
      scratch = createTempDir("clispec_register_", "")

  test "per user: every shell's file and the blocks that load it":
    let home = fresh("user")
    let entries = cliRegisterCompletion(userReg(home))
    checkpoint($entries.outcomes)
    check entries.only(crInstalled)
    check cliRegisterExitCode(entries) == 0
    for shell in [cshBash, cshZsh, cshFish, cshPowerShell]:
      for t in cliUserCompletionTargets(shell, program, envAt(home)):
        checkpoint(t.path)
        check fileExists(t.path)
        if t.kind == ctkFile:
          check readFile(t.path) == cliCompletionScript(shell, program)
        else:
          let text = readFile(t.path)
          check tag() in text and endTag() in text
          check cliProfileBlockBody(shell, program, t.script) in
            text.replace("\xEF\xBB\xBF", "")
    # Fish needs no block; PowerShell's new profile is UTF-8 with a BOM.
    check readFile(home / ".config" / "powershell" / "profile.ps1").startsWith(
      "\xEF\xBB\xBF")
    check readFile(home / ".bashrc").startsWith(tag() & "\n")

  test "a second run writes nothing":
    let home = fresh("again")
    discard cliRegisterCompletion(userReg(home))
    let bashrc = home / ".bashrc"
    let past = getTime() - initDuration(hours = 1)
    setLastModificationTime(bashrc, past)
    let entries = cliRegisterCompletion(userReg(home))
    checkpoint($entries.outcomes)
    check entries.only(crUnchanged)
    check getLastModificationTime(bashrc).toUnix == past.toUnix

  test "reinstall rewrites what is current":
    let home = fresh("reinstall")
    discard cliRegisterCompletion(userReg(home))
    var reg = userReg(home)
    reg.reinstall = true
    check cliRegisterCompletion(reg).only(crInstalled)

  test "removal takes out exactly what was written":
    let home = fresh("remove")
    let before = "# my bashrc\nalias ll='ls -l'\n"
    let zshBefore = "autoload -Uz compinit && compinit\r\nsetopt no_beep"
    writeFile(home / ".bashrc", before)
    writeFile(home / ".zshrc", zshBefore)
    setFilePermissions(home / ".bashrc", {fpUserRead, fpUserWrite})
    # What the platform actually reports back right after setting it: on
    # Windows, where os' permission bits are emulated from the read-only
    # attribute alone, that is every bit, not just user read/write.
    let bashrcPerms = getFilePermissions(home / ".bashrc")
    check cliRegisterCompletion(userReg(home)).only(crInstalled)
    let bashrc = readFile(home / ".bashrc")
    check bashrc.startsWith(before & tag() & "\n")
    # A CRLF file gets CRLF lines; an unterminated last line is ended first.
    let zshrc = readFile(home / ".zshrc")
    check zshrc.startsWith(zshBefore & "\r\n" & tag() & "\r\n")
    check getFilePermissions(home / ".bashrc") == bashrcPerms
    let removed = cliUnregisterCompletion(userReg(home))
    checkpoint($removed.outcomes)
    check cliRegisterExitCode(removed) == 0
    check readFile(home / ".bashrc") == before
    check readFile(home / ".zshrc") == zshBefore & "\r\n"
    check getFilePermissions(home / ".bashrc") == bashrcPerms
    for shell in [cshBash, cshZsh, cshFish, cshPowerShell]:
      check not fileExists(cliUserCompletionTargets(shell, program,
        envAt(home))[0].path)
    # The PowerShell profile held only the block: it is gone.
    check not fileExists(home / ".config" / "powershell" / "profile.ps1")
    # A second removal finds nothing.
    check cliUnregisterCompletion(userReg(home)).only(crAbsent)

  test "the user's edits outside the block survive a re-registration":
    let home = fresh("edits")
    discard cliRegisterCompletion(userReg(home, shells(cshBash)))
    writeFile(home / ".bashrc", "export A=1\n" & readFile(home / ".bashrc") &
      "export B=2\n")
    var reg = userReg(home, shells(cshBash))
    reg.reinstall = true
    discard cliRegisterCompletion(reg)
    let text = readFile(home / ".bashrc")
    check text.startsWith("export A=1\n" & tag())
    check text.endsWith(endTag() & "\nexport B=2\n")
    check text.count(tag()) == 1
    discard cliUnregisterCompletion(reg)
    check readFile(home / ".bashrc") == "export A=1\nexport B=2\n"

  test "another program's file is never replaced or removed":
    let home = fresh("foreign")
    let bashFile = cliUserCompletionTargets(cshBash, program,
      envAt(home))[0].path
    createDir(parentDir(bashFile))
    writeFile(bashFile, "complete -W 'mine' shx\n")
    let entries = cliRegisterCompletion(userReg(home))
    checkpoint($entries.outcomes)
    check cliRegisterExitCode(entries) == 1
    check readFile(bashFile) == "complete -W 'mine' shx\n"
    # No block loads a file that was not written; the other shells go on.
    check not fileExists(home / ".bashrc")
    check fileExists(home / ".zshrc")
    var bashOutcomes: seq[CliRegisterOutcome] = @[]
    for e in entries:
      if e.shell == cshBash:
        bashOutcomes.add e.outcome
    check bashOutcomes == @[crRefusedForeign]
    let removed = cliUnregisterCompletion(userReg(home))
    check readFile(bashFile) == "complete -W 'mine' shx\n"
    var kept = false
    for e in removed:
      if e.path == bashFile:
        kept = e.outcome == crKeptForeign
    check kept

  test "an rc file that is a symlink is written through, unless another tool owns it":
    let home = fresh("symlink")
    let real = home / "dotfiles" / "bashrc"
    createDir(parentDir(real))
    writeFile(real, "# managed by me\n")
    createSymlink(real, home / ".bashrc")
    check cliRegisterCompletion(userReg(home, shells(cshBash))).only(crInstalled)
    check symlinkExists(home / ".bashrc")
    check tag() in readFile(real)
    discard cliUnregisterCompletion(userReg(home, shells(cshBash)))
    check readFile(real) == "# managed by me\n"
    check symlinkExists(home / ".bashrc")
    # Into a Nix store, or to a read-only file: refused, nothing written.
    for (name, makeTarget) in [("store", true), ("readonly", false)]:
      let h = fresh("symlink-" & name)
      let target =
        if makeTarget: h / "nix" / "store" / "abc-hm-bashrc"
        else: h / "ro" / "bashrc"
      createDir(parentDir(target))
      writeFile(target, "# generated\n")
      if not makeTarget:
        setFilePermissions(target, {fpUserRead})
      createSymlink(target, h / ".bashrc")
      let entries = cliRegisterCompletion(userReg(h, shells(cshBash)))
      checkpoint($entries.outcomes)
      var blockOutcome = crInstalled
      var managed = false
      for e in entries:
        if e.target == ctkProfileBlock:
          blockOutcome = e.outcome
          managed = cliRegisterManagedElsewhere(e)
          checkpoint(e.detail)
      check blockOutcome == crRefusedForeign
      # Only the store's file is another tool's configuration; a read-only
      # file is not (its fix is the file it is generated from).
      check managed == makeTarget
      check readFile(target) == "# generated\n"
    # A file in the store itself (not a link to one) is too.
    let hs = fresh("in-store")
    let inStore = hs / "nix" / "store" / "abc-home" / ".bashrc"
    createDir(parentDir(inStore))
    writeFile(inStore, "# generated\n")
    let direct = cliEnsureProfileBlock(inStore, "clispec-completion:x", "echo",
      powerShell = false)
    checkpoint(direct.detail)
    check direct.outcome == crRefusedForeign
    check cliRegisterManagedElsewhere(CliRegisterEntry(
      outcome: direct.outcome, detail: direct.detail))
    # Any other refusal, and a failure carrying the same words, is not.
    check not cliRegisterManagedElsewhere(CliRegisterEntry(
      outcome: crRefusedForeign, detail: "it is not a ct completion script"))
    check not cliRegisterManagedElsewhere(CliRegisterEntry(outcome: crFailed,
      detail: "managed by another tool (Home Manager, a dotfiles manager)"))

  test "a file under a directory that links into the Nix store is another tool's":
    when defined(windows):
      skip()
    else:
      # Home Manager can link a whole directory, `~/.config/fish ->
      # /nix/store/...-hm-fish/`: neither the file nor its path is then a
      # symlink or in the store as written, yet the file is the store's.
      let h = fresh("store-dir")
      let storeDir = h / "nix" / "store" / "abc-hm-fish"
      createDir(storeDir)
      writeFile(storeDir / "config.fish", "# generated\n")
      setFilePermissions(storeDir / "config.fish", {fpUserRead})
      createDir(h / ".config")
      createSymlink(storeDir, h / ".config" / "fish")
      # The completion file (its directory missing below the link) and an
      # rc block in the linked file: both refused as another tool's.
      let file = cliEnsureCompletionFile(
        h / ".config" / "fish" / "completions" / "ct.fish", "x", cshFish, "ct")
      checkpoint(file.detail)
      check file.outcome == crRefusedForeign
      check cliRegisterManagedElsewhere(CliRegisterEntry(
        outcome: file.outcome, detail: file.detail))
      let rc = cliEnsureProfileBlock(h / ".config" / "fish" / "config.fish",
        "clispec-completion:ct", "echo")
      checkpoint(rc.detail)
      check rc.outcome == crRefusedForeign
      check cliRegisterManagedElsewhere(CliRegisterEntry(
        outcome: rc.outcome, detail: rc.detail))
      check readFile(storeDir / "config.fish") == "# generated\n"
      check not dirExists(storeDir / "completions")
      # Negative control: the same layout with the directory linked
      # somewhere outside a store is written through, not refused.
      let o = fresh("plain-dir")
      createDir(o / "dotfiles" / "fish")
      createDir(o / ".config")
      createSymlink(o / "dotfiles" / "fish", o / ".config" / "fish")
      let plain = cliEnsureProfileBlock(o / ".config" / "fish" / "config.fish",
        "clispec-completion:ct", "echo")
      checkpoint(plain.detail)
      check plain.outcome == crInstalled
      check "clispec-completion:ct" in readFile(o / "dotfiles" / "fish" /
        "config.fish")

  test "a chain of rc symlinks is written through to its end; a dangling one is refused":
    # ~/.bashrc -> a link a dotfiles manager keeps (relative) -> the real
    # file: every link stays a link, and the block goes in the real file.
    let home = fresh("symlink-chain")
    let real = home / "dotfiles" / "bash" / "bashrc"
    createDir(parentDir(real))
    writeFile(real, "# managed by me\n")
    setFilePermissions(real, {fpUserRead, fpUserWrite})
    createDir(home / "links")
    createSymlink("../dotfiles/bash/bashrc", home / "links" / "bashrc")
    createSymlink(home / "links" / "bashrc", home / ".bashrc")
    check cliRegisterCompletion(userReg(home, shells(cshBash))).only(crInstalled)
    check symlinkExists(home / ".bashrc")
    check symlinkExists(home / "links" / "bashrc")
    check tag() in readFile(real)
    when not defined(windows):
      check getFilePermissions(real) == {fpUserRead, fpUserWrite}
    check cliRegisterExitCode(cliUnregisterCompletion(
      userReg(home, shells(cshBash)))) == 0
    check readFile(real) == "# managed by me\n"
    check symlinkExists(home / "links" / "bashrc")
    # A link whose chain ends at nothing: refused, and nothing is created
    # where it points.
    let h = fresh("symlink-dangling")
    createSymlink(h / "not-cloned" / "dotfiles" / "bashrc", h / ".bashrc")
    let entries = cliRegisterCompletion(userReg(h, shells(cshBash)))
    checkpoint($entries.outcomes)
    var blockOutcome = crInstalled
    for e in entries:
      if e.target == ctkProfileBlock:
        blockOutcome = e.outcome
    check blockOutcome == crRefusedForeign
    check not dirExists(h / "not-cloned")
    check symlinkExists(h / ".bashrc")

  test "a block present twice, or never closed, is refused":
    let home = fresh("twice")
    let doubled = tag() & "\nx\n" & endTag() & "\n" & tag() & "\ny\n" &
      endTag() & "\n"
    writeFile(home / ".bashrc", doubled)
    let entries = cliRegisterCompletion(userReg(home, shells(cshBash)))
    check cliRegisterExitCode(entries) == 1
    check readFile(home / ".bashrc") == doubled
    writeFile(home / ".bashrc", "a\n" & tag() & "\nb\n")
    check cliRegisterExitCode(cliRegisterCompletion(
      userReg(home, shells(cshBash)))) == 1
    check readFile(home / ".bashrc") == "a\n" & tag() & "\nb\n"

  test "PowerShell profiles keep their encoding":
    let home = fresh("encodings")
    let profile = home / ".config" / "powershell" / "profile.ps1"
    createDir(parentDir(profile))
    let reg = userReg(home, shells(cshPowerShell))
    # UTF-16LE with a BOM and a non-ASCII line: still UTF-16LE after, and
    # the removal gives back the same bytes.
    var utf16 = "\xFF\xFE"
    for c in "Set-Alias g git\r\n":
      utf16.add c
      utf16.add '\x00'
    utf16.add "\xE9\x00\r\x00\n\x00"   # "é\r\n"
    writeFile(profile, utf16)
    check cliRegisterCompletion(reg).only(crInstalled)
    let written = readFile(profile)
    check written.startsWith(utf16)
    check written.len mod 2 == 0
    check "c\x00l\x00i\x00s\x00p\x00e\x00c\x00" in written
    discard cliUnregisterCompletion(reg)
    check readFile(profile) == utf16
    # ASCII without a BOM stays so while the block is ASCII.
    writeFile(profile, "Set-Alias g git\n")
    check cliRegisterCompletion(reg).only(crInstalled)
    check not readFile(profile).startsWith("\xEF\xBB\xBF")
    discard cliUnregisterCompletion(reg)
    check readFile(profile) == "Set-Alias g git\n"
    # A non-ASCII path in the block makes an ASCII profile UTF-8 with a BOM.
    var uhome = home / "h\xC3\xA9"
    createDir(uhome)
    let uprofile = uhome / ".config" / "powershell" / "profile.ps1"
    createDir(parentDir(uprofile))
    writeFile(uprofile, "Set-Alias g git\n")
    check cliRegisterCompletion(userReg(uhome,
      shells(cshPowerShell))).only(crInstalled)
    check readFile(uprofile).startsWith("\xEF\xBB\xBFSet-Alias g git\n")
    # Non-ASCII without a BOM, and UTF-32: left as they are.
    for bytes in ["# caf\xC3\xA9\n", "\xFF\xFE\x00\x00#\x00\x00\x00"]:
      writeFile(profile, bytes)
      let entries = cliRegisterCompletion(reg)
      checkpoint($entries.outcomes)
      check cliRegisterExitCode(entries) == 1
      check readFile(profile) == bytes

  test "a pre-existing UTF-8-BOM, CRLF profile keeps both, byte for byte":
    let home = fresh("utf8-bom-crlf")
    let profile = home / ".config" / "powershell" / "profile.ps1"
    createDir(parentDir(profile))
    let before = "\xEF\xBB\xBF" & "Set-Alias g git\r\n" & "# caf\xC3\xA9\r\n"
    writeFile(profile, before)
    let reg = userReg(home, shells(cshPowerShell))
    check cliRegisterCompletion(reg).only(crInstalled)
    let written = readFile(profile)
    check written.startsWith(before)
    check written.startsWith("\xEF\xBB\xBF")
    check tag() & "\r\n" in written and endTag() & "\r\n" in written
    check cliRegisterCompletion(reg).only(crUnchanged)
    discard cliUnregisterCompletion(reg)
    check readFile(profile) == before

  test "a shell registered system-wide gets nothing per user":
    let home = fresh("registered-once")
    var reg = userReg(home, shells(cshBash, cshFish))
    reg.systemRoot = home / "root"
    let packaged = reg.systemRoot /
      "usr/share/bash-completion/completions" / program
    createDir(parentDir(packaged))
    writeFile(packaged, cliCompletionScript(cshBash, program))
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check entries[0].shell == cshBash
    check entries[0].outcome == crAlreadyRegisteredSystem
    check entries[0].path == packaged
    check not fileExists(home / ".bashrc")
    check fileExists(home / ".config" / "fish" / "completions" /
      (program & ".fish"))

  test "with bash-completion installed, Bash needs no ~/.bashrc block":
    let home = fresh("loader")
    var reg = userReg(home, shells(cshBash))
    reg.bashCompletionInstalled = true
    let entries = cliRegisterCompletion(reg)
    check entries.len == 1
    check entries[0].target == ctkFile
    check not fileExists(home / ".bashrc")

  test "macOS: the login block goes in the file a login Bash reads":
    let home = fresh("macos")
    writeFile(home / ".profile", "export EDITOR=vi\n")
    var reg = userReg(home, shells(cshBash))
    reg.macos = true
    check cliRegisterCompletion(reg).only(crInstalled)
    check not fileExists(home / ".bash_profile")
    check "__clispec_completion_" & program in readFile(home / ".profile")
    check "__clispec_completion_" & program in readFile(home / ".bashrc")
    discard cliUnregisterCompletion(reg)
    check readFile(home / ".profile") == "export EDITOR=vi\n"
    check not fileExists(home / ".bashrc")

  test "system-wide, under a test root: the local administrator's locations":
    let base = fresh("system")
    let root = base / "root"
    createDir(root)
    # A PowerShell outside the root, its $PSHOME found by the assembly
    # beside it and re-rooted like every system path.
    let pwshDir = base / "opt" / "powershell"
    createDir(pwshDir)
    writeFile(pwshDir / "pwsh", "")
    writeFile(pwshDir / "System.Management.Automation.dll", "")
    var reg = CliCompletionRegistration(program: program, scope: cisSystem,
      shells: shells(cshBash, cshZsh, cshFish) & @[CliFoundShell(
        shell: cshPowerShell, edition: cpePwsh,
        executable: pwshDir / "pwsh")],
      family: cpfLinuxLocal, systemRoot: root)
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check entries.only(crInstalled)
    check readFile(root / "usr/local/share/bash-completion/completions" /
      program) == cliCompletionScript(cshBash, program)
    check fileExists(root / "usr/local/share/zsh/site-functions" /
      ("_" & program))
    check fileExists(root / "etc/fish/completions" / (program & ".fish"))
    check fileExists(root / "usr/local/share" / program / "completions" /
      (program & ".ps1"))
    # The writer takes $PSHOME from the executable's real path
    # (``cliPowerShellHome`` resolves symlinks, as pwsh does for its own
    # $PSHOME), so the expected profile is under the resolved directory: on
    # macOS the temporary directory is reached through a symlink (``/tmp``
    # and ``/var`` are links into ``/private``), and the unresolved path
    # names a file the writer rightly never wrote.
    let allUsers = root / dropDrive(expandFilename(pwshDir)).strip(
      trailing = false, chars = {'/', '\\'}) / "profile.ps1"
    check tag() in readFile(allUsers)
    check cliRegisterCompletion(reg).only(crUnchanged)
    let removed = cliUnregisterCompletion(reg)
    checkpoint($removed.outcomes)
    check cliRegisterExitCode(removed) == 0
    check not fileExists(allUsers)
    check not fileExists(root / "etc/fish/completions" / (program & ".fish"))

  test "system-wide: a target that leads out of the root is not touched":
    let base = fresh("escape")
    let root = base / "root"
    let outside = base / "outside"
    createDir(root / "usr")
    createDir(outside)
    createSymlink(outside, root / "usr" / "local")
    let reg = CliCompletionRegistration(program: program, scope: cisSystem,
      shells: shells(cshBash), family: cpfLinuxLocal, systemRoot: root)
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check cliRegisterExitCode(entries) == 1
    check not dirExists(outside / "share")

  test "system-wide: a symlink in the middle of a target's path is followed":
    # The link is a directory partway down, and the target's own existing
    # parent beyond it is a real directory: resolving only the last
    # component (or trusting Windows' expandFilename) would see a path under
    # the root and write outside it.
    let base = fresh("escape-mid")
    let root = base / "root"
    let outside = base / "outside"
    createDir(root)
    createDir(outside / "local" / "share" / "bash-completion" / "completions")
    createSymlink(outside, root / "usr")
    let reg = CliCompletionRegistration(program: program, scope: cisSystem,
      shells: shells(cshBash), family: cpfLinuxLocal, systemRoot: root)
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check cliRegisterExitCode(entries) == 1
    check toSeq(walkDir(outside / "local" / "share" / "bash-completion" /
      "completions")).len == 0

  test "system-wide: a dangling symlink out of the root is refused":
    # The link cannot be followed (its target does not exist yet), so the
    # nearest existing ancestor of the target is past it; the link itself
    # must still be checked, or a write that creates its target lands
    # outside the root.
    let base = fresh("escape-dangling")
    let root = base / "root"
    let outside = base / "outside"
    createDir(root / "usr" / "local" / "share" / "bash-completion")
    createDir(outside)
    createSymlink(outside / "missing",
      root / "usr" / "local" / "share" / "bash-completion" / "completions")
    let reg = CliCompletionRegistration(program: program, scope: cisSystem,
      shells: shells(cshBash), family: cpfLinuxLocal, systemRoot: root)
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check cliRegisterExitCode(entries) == 1
    check entries.anyIt("outside the system root" in it.detail)
    check toSeq(walkDir(outside)).len == 0

  test "system-wide: a chain of more symlinks than the limit is refused":
    # 41 links, the last one leading back INTO the root, so the path would
    # pass the root check if it were followed to its end: only the limit
    # refuses it. On POSIX the kernel's own limit (ELOOP) would fail the
    # write too, so the check below names the limit's refusal, not just the
    # exit code.
    let base = fresh("escape-limit")
    let root = base / "root"
    let inner = root / "inner"
    createDir(root / "usr")
    createDir(inner)
    let hops = base / "hops"
    createDir(hops)
    createSymlink(inner, hops / "l41")
    for i in countdown(40, 1):
      createSymlink(hops / ("l" & $(i + 1)), hops / ("l" & $i))
    createSymlink(hops / "l1", root / "usr" / "local")
    let reg = CliCompletionRegistration(program: program, scope: cisSystem,
      shells: shells(cshBash), family: cpfLinuxLocal, systemRoot: root)
    let entries = cliRegisterCompletion(reg)
    checkpoint($entries.outcomes)
    check cliRegisterExitCode(entries) == 1
    check entries.anyIt("more than 40 symlinks to follow" in it.detail)
    check not dirExists(inner / "share")

  test "the report line names the program's own command":
    let e = CliRegisterEntry(shell: cshZsh, scope: cisUser,
      target: ctkProfileBlock, path: "/h/.zshrc", outcome: crInstalled)
    check cliRegisterReportLine(e, "shx install") ==
      ("shx install: registered zsh completion block at /h/.zshrc", false)
    var refused = e
    refused.outcome = crRefusedForeign
    refused.detail = "why"
    check cliRegisterReportLine(refused, "shx install").toStderr

  test "clean up":
    removeTree(scratch)
