## Registering a program's shell completion: writing the script files and the
## rc or profile blocks that ``clispec/completion_install`` locates, and
## removing exactly what was written.
##
## ``clispec/completion_install`` says *where* each shell loads completion
## from and is pure. This module does the writes, so that every program on
## clispec registers its completion the same way and a program's installer
## does not carry a copy of its own:
##
## * ``cliRegisterCompletion`` writes, for every shell of a
##   ``CliCompletionRegistration``, the script file and (where the shell
##   needs one) the block that loads it, per user (``cisUser``) or for every
##   user of the machine (``cisSystem``); ``cliUnregisterCompletion`` takes
##   them out again. Each returns one ``CliRegisterEntry`` per target.
## * ``cliCompletionRegistration`` fills a registration from the running
##   process (its environment, the shells on ``PATH``, the platform).
## * The single-target operations (``cliEnsureCompletionFile``,
##   ``cliEnsureProfileBlock``, ``cliRemoveCompletionFile``,
##   ``cliRemoveProfileBlock``) are exported for an installer that decides
##   its targets itself.
##
## The rules every write follows:
##
## * **Idempotent.** A file already holding the script, or a block already
##   holding its text, is not written again (``crUnchanged``), so its
##   modification time is kept.
## * **Only its own files.** A script file is replaced or removed only when
##   it is a clispec-generated script for the same program and shell
##   (``cliIsGeneratedCompletionScript``). Any other file at that path is
##   left byte for byte (``crRefusedForeign`` on install, ``crKeptForeign``
##   on removal).
## * **Only its own block, and every other byte kept.** A block is the lines
##   between ``# >>> <tag> >>>`` and ``# <<< <tag> <<<``; the tag is
##   ``clispec-completion:<program>`` (``cliCompletionBlockTag``), the
##   marker reprobuild's generated MSI already writes in PowerShell
##   profiles, so a later registration replaces the block instead of adding
##   a second. A new block goes directly after the file's last line; its
##   lines use the file's line ending (CRLF when the first line ends with
##   one). Removing it removes those lines and nothing else, and deletes the
##   file only when nothing is left in it, unless the file was reached
##   through a link: then it is left empty, so the person's link keeps its
##   target. A file holding the block twice,
##   or a block without its closing line, is refused rather than guessed at.
## * **Atomic.** A file is replaced by writing a temporary file in the same
##   directory, flushing it to disk, and renaming it over the target, so a
##   reader sees the old bytes or the new ones and never a mix. The file
##   keeps its permission bits. Just before the rename the target is read
##   again; if it changed since it was read (an editor saved it), an rc or
##   profile block is computed again from what it holds now, so that edit is
##   not lost, and a completion script is refused, since the file judged to
##   be clispec's is no longer the one there. Just before a file is
##   replaced or removed, its name is checked again to hold the file that
##   was read. The temporary file is open to the writer alone (``0600``)
##   until its bytes are written and synced, so a private rc file's text is
##   never readable by others, even briefly; it then gets the target's
##   group and, last, its permission bits, and is synced again.
## * **Never through a file another tool owns.** An rc file that is a
##   symlink is written through to the file at the end of its chain of
##   links (every link resolved, so no link in the chain is replaced by a
##   file), unless a link leads into the Nix store or the file is not
##   writable (a Home Manager or dotfiles-managed ``~/.bashrc``): that is
##   refused with the remedy, because replacing a symlink by a file would
##   silently detach it from the configuration that produces it. A symlink
##   whose chain ends at nothing is refused too, rather than creating
##   directories wherever it points. A read-only rc file is refused the same
##   way.
## * **Written where it was checked.** Once a file is chosen, every read,
##   write and removal of it goes through directory descriptors opened
##   without following a link (POSIX): a path is checked again just before
##   it is used, and refused when it no longer leads to the checked file;
##   the temporary file is always a new file (``HeldFile``). A new file is
##   renamed exclusively; where the file system has no exclusive rename a
##   re-checked plain rename takes its place, and one that is refused
##   (``EPERM``) stops the write.
## * **Only in a directory closed to other accounts** (POSIX). The directory
##   written in, or its deepest existing directory while it is still to be
##   made, judged when it is written, must not be writable by every account
##   (sticky or not), must carry no ACL entry that may let another account
##   change it, and may be writable by its group only when that group is the
##   writer's private one: its primary group, with no other member and no
##   other account's primary group, on a system whose ``/etc/nsswitch.conf``
##   takes accounts and groups from ``files`` and ``systemd`` alone
##   (``dirOpenness``). That is decided from a listing of every account and
##   every group line (``listAccounts``), taken under this module's lock and
##   used only when both listings ended without an error and hold the
##   writer's own account (``groupIsPrivate``). The lock orders this
##   module's own lookups; a lookup another library in the same process
##   makes at the same moment is outside it. The trusted-link rule shares
##   that judgement: a writer that is not root also follows a link in a
##   directory of its own private group. Each refusal names the directory
##   and the remedy.
## * **PowerShell profiles keep their encoding** (as reprobuild's generated
##   MSI does): ASCII stays without a byte-order mark while it stays ASCII;
##   UTF-8 and UTF-16 (either byte order) with a byte-order mark keep it; a
##   new profile, or an ASCII one the block makes non-ASCII, is UTF-8 with a
##   byte-order mark (Windows PowerShell 5.1 reads a file without one in the
##   ANSI code page, about_Character_Encoding,
##   https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_character_encoding).
##   A profile holding non-ASCII text without a byte-order mark (its
##   encoding cannot be known), text its encoding cannot decode, or UTF-32
##   is left as it is and reported ``crRefusedForeign``.
## * **Registered once.** Per user, a shell whose system-wide location (the
##   local administrator's, a native package's or a Nix profile's) already
##   holds the program's script gets nothing (``crAlreadyRegisteredSystem``),
##   so the user does not end up with a second copy, or a second
##   registration through an rc block.
## * **No block without its file.** When a shell's script file cannot be
##   written, its blocks are not written either: a block would load another
##   tool's script, or nothing.
##
## This module depends only on the standard library and on clispec's own
## ``completion``, ``completion_scripts`` and ``completion_install``.

import std/[os, strutils]

import std/sysrand

when defined(windows):
  import std/[winlean, widestrs]
else:
  import std/[locks, posix]

import ./[completion, completion_scripts, completion_install]

export completion_install

type
  CliRegisterOutcome* = enum
    ## What happened to one target. ``cliRegisterFailed`` is true for the
    ## refusals and ``crFailed``.
    crInstalled = "installed"
    crUnchanged = "unchanged"
    crAlreadyRegisteredSystem = "already-registered-system"
    crRefusedForeign = "refused-foreign"
    crRefusedUnwritable = "refused-unwritable"
    crFailed = "failed"
    crRemoved = "removed"
    crKeptForeign = "kept-foreign"
    crAbsent = "absent"

  CliRegisterEntry* = object
    ## One target of a registration or its removal.
    shell*: CliShell
    scope*: CliInstallScope
    target*: CliTargetKind
    path*: string
    outcome*: CliRegisterOutcome
    detail*: string          ## why, for a refusal or a failure

  CliFoundShell* = object
    ## A shell found on the machine (``cliDetectShells``).
    shell*: CliShell
    edition*: CliPowerShellEdition  ## PowerShell: which one
    executable*: string             ## where it was found

  CliCompletionRegistration* = object
    ## Everything a registration or its removal depends on. Fill it with
    ## ``cliCompletionRegistration`` from the running process, or by hand in
    ## a test.
    program*: string
      ## The command completion is registered for, as the user types it.
    scope*: CliInstallScope
    shells*: seq[CliFoundShell]
      ## The shells to register for. Removal covers every shell whatever
      ## this says, so a shell uninstalled since keeps no files; for the
      ## system-wide PowerShell blocks it needs the PowerShells, to find
      ## their ``$PSHOME``.
    env*: CliInstallEnv              ## per user: where the files go
    windows*: bool                   ## Windows' locations and rules
    macos*: bool                     ## macOS's Bash blocks
    bashCompletionInstalled*: bool
      ## Per user: bash-completion is installed, so Bash needs no
      ## ``~/.bashrc`` block (``cliBashCompletionInstalled``).
    family*: CliPlatformFamily
      ## System-wide: whose locations (``cliLocalFamily``, or
      ## ``cpfWindows``).
    prefix*: string
      ## System-wide: the installation prefix; "" for the family's default.
      ## Required for ``cpfWindows``: the directory whose
      ## ``share\<program>\completions`` holds the script.
    sysconfDir*: string              ## system-wide: "" for ``/etc``
    systemRoot*: string
      ## Prefixes every system path written or consulted (the system-wide
      ## targets, ``$PSHOME``, and the locations "registered once" reads),
      ## so a test can register system-wide without touching the machine.
      ## A system-wide target that resolves outside it is not touched.
    user*: string
      ## The user's name, for the Nix per-user profile that "registered
      ## once" consults (``/etc/profiles/per-user/<user>``).
    reinstall*: bool                 ## rewrite even what is current
    blockTag*: proc (shell: CliShell): string {.closure.}
      ## The tag of the block for a shell; nil for
      ## ``cliCompletionBlockTag(program)``, the same for every shell (one
      ## file holds one shell's block). A program that wrote blocks under
      ## tags of its own before passes them, so its blocks are replaced
      ## rather than added beside.
    script*: proc (shell: CliShell): string {.closure.}
      ## The script to install for a shell; nil for clispec's own
      ## (``cliCompletionScript(shell, program)``, what the program's
      ## ``completion <shell>`` prints).

  CliRegisterError = object of CatchableError
    ## A target this module refuses to write (reported, never raised to the
    ## caller).

# ---------------------------------------------------------------------------
# Small helpers.
# ---------------------------------------------------------------------------

func cliCompletionBlockTag*(program: string): string =
  ## The tag of ``program``'s completion block: ``clispec-completion:<program>``.
  ## One file holds one shell's block for a program, so the shell is not part
  ## of it.
  "clispec-completion:" & program

func openLine(tag: string): string = "# >>> " & tag & " >>>"
func closeLine(tag: string): string = "# <<< " & tag & " <<<"

func cliRegisterFailed*(outcome: CliRegisterOutcome): bool =
  ## Whether ``outcome`` is a refusal or a failure.
  outcome in {crRefusedForeign, crRefusedUnwritable, crFailed}

func cliRegisterExitCode*(entries: openArray[CliRegisterEntry]): int =
  ## 1 when any target was refused or failed, else 0.
  for e in entries:
    if e.outcome.cliRegisterFailed:
      return 1
  0

func cliRegisterReportLine*(e: CliRegisterEntry; prefix: string):
    tuple[text: string; toStderr: bool] =
  ## The line a program prints for ``e``, starting with ``prefix`` (its own
  ## name and command, ``"ct install"``), and whether it goes to stderr.
  let what = $e.shell & " completion" &
    (if e.target == ctkProfileBlock: " block" else: "")
  let p = prefix & ": "
  case e.outcome
  of crInstalled: (p & "registered " & what & " at " & e.path, false)
  of crUnchanged: (p & what & " at " & e.path & " is unchanged", false)
  of crAlreadyRegisteredSystem:
    (p & $e.shell & " completion is already registered system-wide at " &
      e.path & "; nothing written for this user", false)
  of crRemoved: (p & "removed " & what & " from " & e.path, false)
  of crAbsent: (p & "no " & what & " at " & e.path, false)
  of crKeptForeign: (p & "left " & e.path & " in place: " & e.detail, false)
  of crRefusedForeign, crRefusedUnwritable:
    (p & "REFUSED " & what & " at " & e.path & ": " & e.detail, true)
  of crFailed:
    (p & "could NOT write " & what & " at " & e.path & ": " & e.detail, true)

proc rooted(root, path: string): string =
  ## ``path`` under ``root`` ("" leaves it as it is); a drive letter is
  ## dropped first.
  if root.len == 0:
    return path
  var rest = path
  if rest.len >= 2 and rest[1] == ':':
    rest = rest[2 .. ^1]
  root / rest.strip(trailing = false, chars = {'/', '\\'})

proc exists(path: string): bool =
  fileExists(path) or symlinkExists(path)

# ---------------------------------------------------------------------------
# Finding the shells and their completion loaders.
# ---------------------------------------------------------------------------

proc findOnPath(command, pathEnv: string; windows: bool): string =
  ## The first executable ``command`` in ``pathEnv``, or "".
  let names =
    if windows: @[command & ".exe", command & ".cmd", command & ".bat",
                  command]
    else: @[command]
  for dir in pathEnv.split(if windows: ';' else: ':'):
    if dir.len == 0:
      continue
    for name in names:
      let candidate = dir / name
      if fileExists(candidate):
        when defined(windows):
          return candidate
        else:
          try:
            let perms = getFilePermissions(candidate)
            if perms * {fpUserExec, fpGroupExec, fpOthersExec} != {}:
              return candidate
          except OSError:
            discard
  ""

proc cliDetectShells*(pathEnv: string; etcShells = "";
                      windows = defined(windows)): seq[CliFoundShell] =
  ## The shells on the machine: ``bash``, ``zsh``, ``fish`` and ``pwsh``
  ## (and on Windows ``powershell``, Windows PowerShell 5.1) found in
  ## ``pathEnv``, else listed in the ``/etc/shells``-style file
  ## ``etcShells`` (when not ""), which a system-wide registration consults
  ## because root's ``PATH`` may lack a user's shell. One entry per
  ## executable found.
  var listed: seq[string] = @[]
  if etcShells.len > 0 and fileExists(etcShells):
    try:
      for raw in readFile(etcShells).splitLines():
        let line = raw.strip()
        if line.len > 0 and not line.startsWith("#"):
          listed.add(line)
    except IOError, OSError:
      listed = @[]
  var commands = @[("bash", cshBash, cpePwsh), ("zsh", cshZsh, cpePwsh),
    ("fish", cshFish, cpePwsh), ("pwsh", cshPowerShell, cpePwsh)]
  if windows:
    commands.add(("powershell", cshPowerShell, cpeWindows))
  for (command, shell, edition) in commands:
    var found = findOnPath(command, pathEnv, windows)
    if found.len == 0:
      for entry in listed:
        if extractFilename(entry) == command:
          found = entry
          break
    if found.len > 0:
      result.add CliFoundShell(shell: shell, edition: edition,
        executable: found)

proc cliBashCompletionInstalled*(root = ""): bool =
  ## Whether bash-completion is installed (one of
  ## ``cliBashCompletionLoaders`` exists, under ``root``), so that it loads
  ## the per-user completion directory on its own.
  for loader in cliBashCompletionLoaders():
    if fileExists(rooted(root, loader)):
      return true
  false

proc cliPowerShellHome*(executable: string;
                        edition: CliPowerShellEdition): string =
  ## The ``$PSHOME`` of the PowerShell at ``executable``, found without
  ## running it.
  ##
  ## * PowerShell 7 (``pwsh``): the directory that holds
  ##   ``System.Management.Automation.dll``: the executable's own (symlinks
  ##   resolved) or, for a wrapper script, ``../share/powershell`` beside it
  ##   (nixpkgs). "" when neither does, which is what an MSIX install's App
  ##   Execution Alias gives; its real ``$PSHOME`` is not writable anyway.
  ## * Windows PowerShell 5.1 (``powershell``): the directory of
  ##   ``powershell.exe``, the directory it was started from
  ##   (about_Automatic_Variables,
  ##   https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_automatic_variables#pshome);
  ##   its assembly is in the global assembly cache, not beside it.
  const marker = "System.Management.Automation.dll"
  var exe = executable
  try:
    exe = expandFilename(executable)
  except OSError:
    discard
  let dir = parentDir(exe)
  if edition == cpeWindows:
    return dir
  if fileExists(dir / marker):
    return dir
  let shared = parentDir(dir) / "share" / "powershell"
  if fileExists(shared / marker):
    return shared
  ""

func cliLocalFamily*(macos: bool): CliPlatformFamily =
  ## The family of a system-wide registration outside any package manager:
  ## the local administrator's (``cpfMacosLocal``, ``cpfLinuxLocal``, else
  ## ``cpfLocal`` on the BSDs).
  if macos: cpfMacosLocal
  elif defined(linux): cpfLinuxLocal
  else: cpfLocal

proc cliSystemRegistrationPaths*(shell: CliShell; program: string;
                                 macos: bool; user = "";
                                 root = ""): seq[string] =
  ## Every system-wide script file of ``program`` for ``shell`` that counts
  ## as an existing registration (under ``root``): the local
  ## administrator's, this platform's native packages', and the Nix
  ## profiles' (NixOS's and nix-darwin's system profile, the default
  ## profile, and the per-user profile of ``user``).
  var families = @[(cliLocalFamily(macos), "")]
  if macos:
    families.add @[(cpfMacosPkg, ""), (cpfHomebrew, "/opt/homebrew"),
      (cpfHomebrew, "/usr/local")]
  elif defined(freebsd):
    families.add((cpfFreeBsd, ""))
  elif defined(openbsd) or defined(netbsd):
    families.add @[(cpfOpenBsd, ""), (cpfOpenBsd, "/usr/pkg")]
  else:
    families.add @[(cpfDebian, ""), (cpfRpm, "")]
  for prefix in ["/run/current-system/sw", "/nix/var/nix/profiles/default"]:
    families.add((cpfNix, prefix))
  if user.len > 0:
    families.add((cpfNix, "/etc/profiles/per-user/" & user))
  for (family, prefix) in families:
    for t in cliSystemCompletionTargets(shell, program, family, prefix):
      if t.kind == ctkFile:
        let p = rooted(root, t.path)
        if p notin result:
          result.add(p)

when defined(windows):
  proc shGetFolderPathW(hwnd: pointer; csidl: cint; token: pointer;
                        flags: uint32; path: ptr Utf16Char): int32
    {.stdcall, dynlib: "shell32.dll", importc: "SHGetFolderPathW".}

proc cliWindowsDocumentsDir*(): string =
  ## Windows: the user's Documents folder as Windows reports it
  ## (``CSIDL_PERSONAL``, what ``[Environment]::GetFolderPath('MyDocuments')``
  ## returns), which folder redirection can move away from
  ## ``%USERPROFILE%\Documents``
  ## (https://learn.microsoft.com/windows/win32/api/shlobj_core/nf-shlobj_core-shgetfolderpathw);
  ## "" when it cannot be read, and on every other platform.
  when defined(windows):
    const csidlPersonal = 5'i32
    var buf: array[261, Utf16Char]
    if shGetFolderPathW(nil, csidlPersonal, nil, 0, addr buf[0]) == 0:
      result = $cast[WideCString](addr buf[0])
  else:
    result = ""

proc cliCompletionRegistration*(program: string; scope: CliInstallScope;
    script: proc (shell: CliShell): string {.closure.} = nil;
    prefix = ""; systemRoot = ""): CliCompletionRegistration =
  ## A registration for ``program`` filled from the running process: the
  ## per-user locations from its environment (``cliInstallEnv``; on Windows
  ## the Documents folder from the system), the shells on its ``PATH`` (and,
  ## system-wide, in ``/etc/shells``), the platform, whether bash-completion
  ## is installed, the user's name, and for ``cisSystem`` the local
  ## administrator's family (``cpfWindows`` on Windows, where ``prefix``
  ## must be given). ``systemRoot`` is ``CliCompletionRegistration``'s own
  ## field of that name, passed through so a caller's ``cisSystem``
  ## registration can be exercised under a test root (the real shells found
  ## on ``PATH``, their ``$PSHOME`` re-rooted) without touching the machine.
  let windows = defined(windows)
  let macos = defined(macosx)
  result = CliCompletionRegistration(program: program, scope: scope,
    windows: windows, macos: macos, prefix: prefix, script: script,
    systemRoot: systemRoot)
  result.env = cliInstallEnv(proc (n: string): string = getEnv(n),
    cliWindowsDocumentsDir())
  result.shells = cliDetectShells(getEnv("PATH"),
    if scope == cisSystem and not windows: "/etc/shells" else: "", windows)
  result.bashCompletionInstalled = cliBashCompletionInstalled()
  result.family = if windows: cpfWindows else: cliLocalFamily(macos)
  result.user = getEnv("USER", getEnv("USERNAME"))

# ---------------------------------------------------------------------------
# A file held from its check to its write.
#
# ``rcWritePath`` decides which file a write goes to and that it may be
# written, by resolving paths. A write that then opened that path again by
# name would resolve it a second time, and could reach a different file than
# the one that was checked. So the decision is turned
# into a ``HeldFile`` once (``holdFile``): the file's path with every
# directory resolved, the deepest directory of it that exists (the anchor)
# and that directory's identity (device and inode). Every read, write and
# removal then goes through descriptors (POSIX):
#
# * the anchor is opened one component at a time from ``/`` with
#   ``O_NOFOLLOW|O_DIRECTORY`` and must still be the directory ``holdFile``
#   saw; the directories below it are created and opened relative to it the
#   same way;
# * the file is read with ``openat(O_NOFOLLOW)``; a link where the file was
#   is refused;
# * a new version goes to a temporary file created
#   ``O_CREAT|O_EXCL|O_NOFOLLOW`` and ``0600`` in the same directory
#   descriptor, written and synced, then given the file's group and, last,
#   its final mode (``fchmod``), synced again and ``renameat``ed over the
#   file; it is removed on every failure;
# * a removal is an ``unlinkat`` there.
#
# ``openat(2)``, ``renameat(2)``, ``unlinkat(2)``:
# https://pubs.opengroup.org/onlinepubs/9799919799/functions/openat.html.
# Windows has no ``openat``; there the held path is written by name: the
# temporary file is still created exclusively with a random name, and the
# file's identity (volume serial number and file index) is checked before
# the move and the removal. The owner rule is POSIX only.
# ---------------------------------------------------------------------------

type
  HeldFile = object
    asked: string         ## the path the caller named, for messages
    path: string          ## the file, every directory on it resolved
    anchor: string        ## its deepest existing directory, resolved
    missing: seq[string]  ## the directories below ``anchor`` to create
    dev, ino: uint64      ## ``anchor``'s identity (POSIX)
    uid: int              ## ``anchor``'s owner (POSIX; -1 on Windows)
    followedLinks: int    ## links followed from ``asked`` to ``path``

  HeldState = object
    ## The held file as one look found it: absent, or a regular file with
    ## this identity (device and inode; on Windows the volume serial number
    ## and the file index), owner and group (POSIX; -1 on Windows).
    exists: bool
    dev, ino: uint64
    uid, gid: int
    mode: int     ## permission bits (POSIX; -1 on Windows)

func sameFile(a, b: HeldState): bool =
  ## Whether two looks found the same thing: both nothing, or the same file.
  a.exists == b.exists and (not a.exists or (a.dev == b.dev and a.ino == b.ino))

proc moved(h: HeldFile; what: string) {.noreturn.} =
  raise newException(CliRegisterError, h.asked & ": " & what &
    " changed after it was checked (a link, a file or another directory " &
    "was put there); nothing written")

type
  LinkDecision = enum
    ## What the trusted-link rule decides for one component on the way.
    ldAccept = "accept"
    ldRefuseDirOpen = "refuse: an account other than its owner or root " &
      "can change the directory holding the link"
    ldRefuseDirOwner = "refuse: another account owns the directory " &
      "holding the link"
    ldRefuseLinkOwner = "refuse: another account owns the link"

func linkDecision(writer: int; isLink: bool; linkOwner, dirOwner: int;
                  dirIsRoot, dirModeTrusted, dirSticky: bool): LinkDecision =
  ## The trusted-link rule as a decision over the facts of one component on
  ## the way to a write. A component that is not a link is accepted here
  ## (the owner rule judges the directories written in). A link is followed
  ## only when its owner, its directory's owner and that directory's mode
  ## pass these checks:
  ## * the directory that holds it is not open to other writers
  ## (``dirModeTrusted``: not world-writable, not writable by a group other
  ## than root's), unless it is sticky, where an entry can be renamed or
  ## replaced only by its owner (``/tmp``); otherwise any of those writers
  ## could rename another root-owned link into that name;
  ## * root or the writer owns that directory, except ``/`` itself, which
  ## belongs to the operating system (in a user namespace its owner shows
  ## as the overflow uid); and
  ## * root or the writer owns the link (again except in ``/``), so that a
  ## link planted by a group member or in a sticky directory is refused.
  ## Pure, so that the rule is tested by a table on every host.
  # `/` is exempt from the owner checks only when its mode, as read for this
  # decision, lets no one else write it.
  let rootExempt = dirIsRoot and dirModeTrusted
  if not isLink:
    ldAccept
  elif not dirModeTrusted and not dirSticky:
    ldRefuseDirOpen
  elif not rootExempt and dirOwner != 0 and dirOwner != writer:
    ldRefuseDirOwner
  elif not rootExempt and linkOwner != 0 and linkOwner != writer:
    ldRefuseLinkOwner
  else:
    ldAccept

func dirModeTrusted(gid, mode: int; hasAcl = false;
                    aclGrantsModify = false): bool =
  ## Whether a directory's mode lets no account but its owner and root
  ## change its entries: not world-writable, group-writable only for root's
  ## group (gid 0) and only when no Linux ACL widens it (with one the group
  ## bits are the mask of the named entries, so any group-write bit admits
  ## an unknown writer), and no macOS ACL entry granting a modifying right
  ## (``aclGrantsModify``).
  if (mode and 0o002) != 0 or aclGrantsModify:
    return false
  if (mode and 0o020) != 0 and (gid != 0 or hasAcl):
    return false
  true

when not defined(windows):
  var
    rDirectory {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
    rNoFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
    rCloExec {.importc: "O_CLOEXEC", header: "<fcntl.h>".}: cint
    rAtNoFollow {.importc: "AT_SYMLINK_NOFOLLOW", header: "<fcntl.h>".}: cint
  when defined(linux):
    var rPath {.importc: "O_PATH", header: "<fcntl.h>".}: cint
  proc r_openat(dirfd: cint; path: cstring; flags: cint; mode: Mode): cint
    {.importc: "openat", header: "<fcntl.h>", varargs.}
  proc r_fstatat(dirfd: cint; path: cstring; st: var Stat; flags: cint): cint
    {.importc: "fstatat", header: "<sys/stat.h>".}
  proc r_readlinkat(dirfd: cint; path: cstring; buf: cstring;
                    size: csize_t): int
    {.importc: "readlinkat", header: "<unistd.h>".}

  proc openDirAt(dirfd: cint; name: string): cint =
    ## The directory ``name`` below ``dirfd``, opened without following a
    ## link: for search only on Linux (``O_PATH``), for reading elsewhere.
    when defined(linux):
      r_openat(dirfd, name.cstring, rPath or rDirectory or rNoFollow or
        rCloExec, Mode(0))
    else:
      r_openat(dirfd, name.cstring, O_RDONLY or rDirectory or rNoFollow or
        rCloExec, Mode(0))

  proc linkAt(dirfd: cint; name: string): string =
    ## The target of the link ``name`` in ``dirfd`` (``readlinkat``).
    var size = 256
    while true:
      result = newString(size)
      let n = r_readlinkat(dirfd, name.cstring, result.cstring, csize_t(size))
      if n < 0:
        raiseOSError(osLastError(), name)
      if n < size:
        result.setLen(n)
        return
      size = size * 2

  # The ACL of a directory, as reprobuild's ``nofollow_write`` reads it:
  # on Linux whether it carries a POSIX.1e access ACL (``acl(5)``: its group
  # bits are then the mask of the named entries), on macOS whether its
  # extended ACL (``acl(3)``) holds an allow entry granting a right that
  # changes the directory's entries or who controls it.
  when defined(linux):
    proc c_fgetxattr(fd: cint; name: cstring; value: pointer;
                     size: csize_t): int
      {.importc: "fgetxattr", header: "<sys/xattr.h>".}
    proc hasAccessAcl(fd: cint): bool =
      ## An ACL that cannot be read counts as one: only "no such attribute"
      ## (``ENODATA``) or "no ACLs here" (``ENOTSUP``, ``EOPNOTSUPP``) mean
      ## none.
      if c_fgetxattr(fd, "system.posix_acl_access", nil, 0) >= 0:
        return true
      let err = osLastError()
      err != OSErrorCode(ENODATA) and err != OSErrorCode(ENOTSUP) and
        err != OSErrorCode(EOPNOTSUPP)
    proc aclGrantsModify(fd: cint): bool = false
  elif defined(macosx):
    type AclT = pointer
    var
      aclTypeExtended {.importc: "ACL_TYPE_EXTENDED",
                        header: "<sys/acl.h>".}: cint
      aclFirstEntry {.importc: "ACL_FIRST_ENTRY", header: "<sys/acl.h>".}: cint
      aclNextEntry {.importc: "ACL_NEXT_ENTRY", header: "<sys/acl.h>".}: cint
      aclExtendedAllow {.importc: "ACL_EXTENDED_ALLOW",
                         header: "<sys/acl.h>".}: cint
      aclAddFile {.importc: "ACL_ADD_FILE", header: "<sys/acl.h>".}: cint
      aclAddSubdirectory {.importc: "ACL_ADD_SUBDIRECTORY",
                           header: "<sys/acl.h>".}: cint
      aclDeleteChild {.importc: "ACL_DELETE_CHILD",
                       header: "<sys/acl.h>".}: cint
      aclDelete {.importc: "ACL_DELETE", header: "<sys/acl.h>".}: cint
      aclWriteSecurity {.importc: "ACL_WRITE_SECURITY",
                         header: "<sys/acl.h>".}: cint
      aclChangeOwner {.importc: "ACL_CHANGE_OWNER",
                       header: "<sys/acl.h>".}: cint
    proc c_acl_get_fd_np(fd: cint; kind: cint): AclT
      {.importc: "acl_get_fd_np", header: "<sys/acl.h>".}
    proc c_acl_get_entry(acl: AclT; entryId: cint; entry: ptr pointer): cint
      {.importc: "acl_get_entry", header: "<sys/acl.h>".}
    proc c_acl_get_tag_type(entry: pointer; tag: ptr cint): cint
      {.importc: "acl_get_tag_type", header: "<sys/acl.h>".}
    proc c_acl_get_permset(entry: pointer; permset: ptr pointer): cint
      {.importc: "acl_get_permset", header: "<sys/acl.h>".}
    proc c_acl_get_perm_np(permset: pointer; perm: cint): cint
      {.importc: "acl_get_perm_np", header: "<sys/acl.h>".}
    proc c_acl_free(obj: pointer): cint
      {.importc: "acl_free", header: "<sys/acl.h>".}
    proc hasAccessAcl(fd: cint): bool = false
    proc aclGrantsModify(fd: cint): bool =
      ## An allow entry granting ``add_file``, ``add_subdirectory``,
      ## ``delete_child``, ``delete``, ``writesecurity`` or ``chown``; its
      ## principal is not resolved, and deny entries grant nothing. An ACL
      ## that cannot be read counts as granting: only ``ENOENT`` from
      ## ``acl_get_fd_np`` means none, and an entry whose tag or rights
      ## cannot be read grants.
      let acl = c_acl_get_fd_np(fd, aclTypeExtended)
      if acl == nil:
        return osLastError() != OSErrorCode(ENOENT)
      defer: discard c_acl_free(acl)
      var entry: pointer
      var which = aclFirstEntry
      while c_acl_get_entry(acl, which, addr entry) == 0:
        which = aclNextEntry
        var tag: cint
        if c_acl_get_tag_type(entry, addr tag) != 0:
          return true                  # unreadable: assume the worst
        if tag != aclExtendedAllow:
          continue
        var perms: pointer
        if c_acl_get_permset(entry, addr perms) != 0:
          return true                  # unreadable: assume the worst
        for perm in [aclAddFile, aclAddSubdirectory, aclDeleteChild,
                     aclDelete, aclWriteSecurity, aclChangeOwner]:
          if c_acl_get_perm_np(perms, perm) != 0:
            return true                # set, or unreadable (-1)
      # No more entries is ``EINVAL``; anything else left some unread.
      osLastError() != OSErrorCode(EINVAL)
  else:
    proc hasAccessAcl(fd: cint): bool = false
    proc aclGrantsModify(fd: cint): bool = false

  proc dirAcl(dirfd: cint): tuple[acl, grants, readable: bool] =
    ## The ACL of the directory open at ``dirfd``, read through a
    ## descriptor opened for reading: whether it carries a Linux access ACL
    ## and whether a macOS entry grants a modifying right. A directory that
    ## cannot be opened so counts as having one: on Linux the mode bits
    ## bound a POSIX ACL, and ``acl = true`` distrusts a group-write bit;
    ## only on macOS does ``aclGrantsModify`` read anything beyond the mode,
    ## so only there does an unreadable directory count as granting.
    ## ``readable`` tells the two apart.
    result = (true, defined(macosx), false)
    let rfd = r_openat(dirfd, ".", O_RDONLY or rDirectory or rCloExec, Mode(0))
    if rfd >= 0:
      result = (hasAccessAcl(rfd), aclGrantsModify(rfd), true)
      discard posix.close(rfd)

  var accountsLock: Lock
    ## Held around every lookup of accounts and groups in the C library
    ## (``getpwent(3)``, ``getgrent(3)``, ``getgrgid(3)``): their listings
    ## share one cursor and their answers one buffer per process, so two
    ## threads of this module never interleave them.
  initLock(accountsLock)

  proc groupName(gid: int): string =
    ## The group's name and number for a message, or its number alone when
    ## it has no name.
    withLock accountsLock:
      let g = getgrgid(Gid(gid))
      result =
        if g == nil or g.gr_name == nil: "gid " & $gid
        else: $g.gr_name & " (gid " & $gid & ")"

  const nsswitchConf = "/etc/nsswitch.conf"
    ## The name service switch's configuration (nsswitch.conf(5)).

  func nsswitchListsLocalOnly(conf: string): bool =
    ## Whether the nsswitch.conf(5) text ``conf`` takes accounts
    ## (``passwd:``) and groups (``group:``) from no source but ``files``
    ## and ``systemd``, whose entries can all be listed (``getpwent``): then
    ## an account ``privateGroup`` did not list does not exist. Any other
    ## source (``sss``, ``ldap``, ``winbind``, ``nis``, ``compat``, ...) may
    ## hold accounts no listing shows, and so may a missing line (its
    ## default is the C library's). An ``initgroups:`` line, when there is
    ## one, says where an account's supplementary groups come from instead
    ## of ``group:`` (glibc's ``initgroups(3)`` and ``getgrouplist(3)``), so
    ## its sources must be local too; without one nothing changes. An action
    ## in brackets (``[NOTFOUND=return]``, ``[success=merge]``) names no
    ## source and is skipped; a bracket left open, closed without being
    ## opened, or opened inside another makes the line malformed, and
    ## refused. A ``#`` starts a comment.
    var seenPasswd, seenGroup = false
    for raw in conf.splitLines():
      var line = raw
      let hash = line.find('#')
      if hash >= 0:
        line.setLen(hash)
      let colon = line.find(':')
      if colon < 0:
        continue
      let key = line[0 ..< colon].strip().toLowerAscii()
      if key != "passwd" and key != "group" and key != "initgroups":
        continue
      var sources = ""
      var inBracket = false
      for c in line[colon + 1 .. ^1]:
        if c == '[':
          if inBracket:
            return false
          inBracket = true
        elif c == ']':
          if not inBracket:
            return false
          inBracket = false
        elif not inBracket:
          sources.add(c)
      if inBracket:
        return false
      let named = sources.splitWhitespace()
      if named.len == 0:
        return false
      for source in named:
        if source != "files" and source != "systemd":
          return false
      if key == "passwd": seenPasswd = true
      elif key == "group": seenGroup = true
    seenPasswd and seenGroup

  type
    AccountEntry = tuple[name: string; uid, gid: int]
      ## One account as the C library lists it (``getpwent(3)``).
    GroupEntry = tuple[name: string; gid: int; members: seq[string]]
      ## One group line as the C library lists it (``getgrent(3)``). A gid
      ## may have more than one line, and every line counts.
    AccountListing = object
      ## Every account and every group line, copied out of the C library's
      ## listings. ``complete`` only when both reached their end without an
      ## error.
      complete: bool
      accounts: seq[AccountEntry]
      groups: seq[GroupEntry]
    AccountLister = proc (): AccountListing {.gcsafe.}
      ## Where ``privateGroup`` takes its listing from (a test passes its
      ## own).

  proc listAccounts(): AccountListing {.gcsafe.} =
    ## Every account and group line the C library lists, copied out under
    ## ``accountsLock``. A listing that ends with an error (``errno`` other
    ## than 0 or ``ENOENT`` when the entry is NULL, getpwent(3)) is not
    ## complete.
    withLock accountsLock:
      result.complete = true
      setpwent()
      while true:
        errno = 0
        let p = getpwent()
        if p == nil:
          if errno != 0 and errno != ENOENT:
            result.complete = false
          break
        result.accounts.add(((if p.pw_name == nil: "" else: $p.pw_name),
          int(p.pw_uid), int(p.pw_gid)))
      endpwent()
      setgrent()
      while true:
        errno = 0
        let g = getgrent()
        if g == nil:
          if errno != 0 and errno != ENOENT:
            result.complete = false
          break
        var members: seq[string]
        if g.gr_mem != nil:
          var k = 0
          while g.gr_mem[k] != nil:
            members.add($g.gr_mem[k])
            inc k
        result.groups.add(((if g.gr_name == nil: "" else: $g.gr_name),
          int(g.gr_gid), members))
      endgrent()

  func groupIsPrivate(gid, uid: int; listing: AccountListing): bool =
    ## Whether ``gid`` is the private group of the account ``uid`` in
    ## ``listing``: the listing is complete and holds that account, with
    ## ``gid`` as its primary group; no other account has ``gid`` as its
    ## primary group; and at least one group line has ``gid``, while no line
    ## with ``gid`` lists a member but that account (under any of its
    ## names). A gid's every line counts, since ``initgroups(3)`` reads them
    ## all. Pure, so both answers are tested over listings a test builds.
    if not listing.complete:
      return false
    var mine: seq[string]
    var primary = false
    for a in listing.accounts:
      if a.uid == uid:
        mine.add(a.name)
        if a.gid == gid:
          primary = true
      elif a.gid == gid:
        return false
    if not primary:
      return false
    var lined = false
    for g in listing.groups:
      if g.gid == gid:
        lined = true
        for m in g.members:
          if m notin mine:
            return false
    lined

  proc privateGroup(gid: int; nsswitch = nsswitchConf;
                    listing: AccountLister = listAccounts): bool =
    ## Whether ``gid`` is this account's own primary group and no other
    ## account can use it (a user-private group, as Debian and Fedora make
    ## one for every user): every account and group can be listed
    ## (``nsswitchListsLocalOnly`` over the file ``nsswitch``, by default the
    ## system's), and the listing (``listing``, by default ``listAccounts``)
    ## shows it as this account's alone (``groupIsPrivate``). Anything that
    ## cannot be read counts as not private: on macOS, which has no
    ## nsswitch.conf, no group is.
    let conf = try: readFile(nsswitch) except CatchableError: ""
    if not nsswitchListsLocalOnly(conf):
      return false
    groupIsPrivate(gid, int(geteuid()), listing())

  type DirOpenness = enum
    ## How a directory is open to accounts other than its owner (and root).
    doClosed           ## to none of them
    doOpenToEveryone   ## every account may write it
    doAclUnreadable    ## it cannot be read, so its ACL cannot be checked
    doAcl              ## an ACL entry may let another account change it
    doOpenToGroup      ## a group another account can use may write it

  proc dirOpenness(dirfd: cint; st: Stat): DirOpenness =
    ## How the directory open at ``dirfd`` (its ``fstat`` ``st``) is open to
    ## other accounts: the one judgement the directory rule
    ## (``requireClosedDir``) and the link rule (``linkJudged``) share.
    ## Writable by every account, sticky or not; an ACL entry that may let
    ## another account change it (``dirAcl``: on Linux the group bits are
    ## then the mask of the named entries, so a group-write bit counts);
    ## writable by its group, unless that group is this account's private
    ## group (``privateGroup``).
    let mode = int(st.st_mode) and 0o7777
    if (mode and 0o002) != 0:
      return doOpenToEveryone
    let (acl, grants, readable) = dirAcl(dirfd)
    if grants or (acl and (mode and 0o020) != 0):
      return (if readable: doAcl else: doAclUnreadable)
    if (mode and 0o020) != 0 and not privateGroup(int(st.st_gid)):
      return doOpenToGroup
    doClosed

  proc linkJudged(dirfd: cint; dirIsRoot: bool; link: Stat): LinkDecision =
    ## Whether the link whose ``lstat`` is ``link``, in the directory open at
    ## ``dirfd``, may be followed: ``linkDecision`` over that directory's
    ## ``fstat`` and the link's owner. Judged through the descriptor, so the
    ## directory judged is the one the link was read from.
    var d: Stat
    if fstat(dirfd, d) != 0:
      return ldRefuseDirOpen
    # The directory's ACL (``dirAcl``). On Linux a directory this writer may
    # search but not read (``0711`` /home, seen by anyone but its owner)
    # must still pass, as the O_PATH walk lets it.
    let (acl, grants, _) = dirAcl(dirfd)
    let euid = int(geteuid())
    # The link rule's own judgement of the mode (``dirModeTrusted``: no
    # other account, and no group but root's, may write it), and for a
    # writer that is not root the directory rule's (``dirOpenness``), which
    # also takes a directory of the writer's own private group as closed:
    # only the writer can change a link there. Root never follows a link in
    # a directory a group other than root's may write.
    let modeOk = dirModeTrusted(int(d.st_gid), int(d.st_mode), acl, grants) or
      (euid != 0 and dirOpenness(dirfd, d) == doClosed)
    linkDecision(euid, S_ISLNK(link.st_mode), int(link.st_uid),
      int(d.st_uid), dirIsRoot, modeOk, (int(d.st_mode) and 0o1000) != 0)

  proc refuseLink(asked, dir, link: string; dirfd: cint; linkOwner: int;
                  why: LinkDecision) {.noreturn.} =
    ## The trusted-link rule's refusal: the link, what about it or its
    ## directory is refused, and the way out.
    var d: Stat
    let known = fstat(dirfd, d) == 0
    let du = if known: $int(d.st_uid) else: "?"
    let euid = int(geteuid())
    let reason =
      case why
      of ldRefuseDirOpen:
        " is a link in " & dir & ", which accounts other than its owner " &
          "and root can change (mode " &
          (if known: toOct(int(d.st_mode) and 0o7777, 4) else: "?") &
          ", group " & (if known: $int(d.st_gid) else: "?") & ", not " &
          "sticky); make it writable by its owner alone (chmod g-w,o-w " &
          dir & ") or replace the link with what it points to"
      of ldRefuseDirOwner:
        " is a link in " & dir & ", which uid " & du & " owns; " &
          (if euid == 0: "run it as that user without sudo, or per user " &
            "without --system"
           else: "replace the link with what it points to, or run it as " &
            "uid " & du)
      else:
        " is a link owned by uid " & $linkOwner & " in " & dir & "; " &
          (if euid == 0: "run it as that user without sudo, or per user " &
            "without --system"
           else: "replace the link with what it points to, or run it as " &
            "uid " & $linkOwner)
    raise newException(CliRegisterError, asked & ": " & link &
      reason & "; only links no account but root and this one (uid " &
      $euid & ") could have put there are followed; nothing written")

  proc resolveTrustedHeld(path, asked: string; dirSt: var Stat;
                          held: var bool): string =
    ## ``path`` (absolute) with every link on it followed as the kernel
    ## follows it, one component at a time from ``/``, each step taken from
    ## the descriptor of the directory before it (``openat`` without
    ## following a link, ``fstatat``, ``readlinkat``), so what is judged is
    ## what is read even when a directory on the way changes meanwhile.
    ## Each link is judged first (``linkJudged``); one that is not trusted
    ## is refused. A component that does not exist ends the resolution, and
    ## the rest is kept as written. At most 40 links (Linux's own limit,
    ## path_resolution(7)). When the walk ends at a directory it holds
    ## open, ``held`` is set and ``dirSt`` is that descriptor's ``fstat``: the
    ## identity of the directory judged, never of a second lookup by name.
    held = false
    var todo = path.split('/')
    var stack: seq[tuple[fd: cint; path: string]]
    let rootFd = posix.open("/", O_RDONLY or rDirectory or rCloExec)
    if rootFd < 0:
      raiseOSError(osLastError(), "/")
    stack.add((rootFd, "/"))
    defer:
      for e in stack: discard posix.close(e.fd)
    var hops = 0
    var i = 0
    while i < todo.len:
      let c = todo[i]
      inc i
      if c.len == 0 or c == ".":
        continue
      let top = stack[^1]
      if c == "..":
        if stack.len > 1:
          discard posix.close(top.fd)
          stack.setLen(stack.len - 1)
        continue
      let next = if top.path == "/": "/" & c else: top.path & "/" & c
      var st: Stat
      if r_fstatat(top.fd, c.cstring, st, rAtNoFollow) != 0:
        let err = osLastError()
        if err != OSErrorCode(ENOENT) and err != OSErrorCode(ENOTDIR):
          raiseOSError(err, next)
        # Not there yet: the write creates it. The rest stays as written.
        var rest = next
        for k in i ..< todo.len:
          if todo[k].len > 0 and todo[k] != ".": rest = rest / todo[k]
        return normalizedPath(rest)
      if S_ISLNK(st.st_mode):
        inc hops
        if hops > 40:
          raise newException(CliRegisterError, asked & ": " & "more than 40 symlinks on its path; nothing written")
        let why = linkJudged(top.fd, stack.len == 1, st)
        if why != ldAccept:
          refuseLink(asked, top.path, next, top.fd, int(st.st_uid), why)
        let target = linkAt(top.fd, c)
        todo = target.split('/') & todo[i ..< todo.len]
        i = 0
        if target.isAbsolute:
          while stack.len > 1:
            discard posix.close(stack[^1].fd)
            stack.setLen(stack.len - 1)
        continue
      if not S_ISDIR(st.st_mode):
        # A file: the end of the path (its own directory was resolved).
        var rest = next
        for k in i ..< todo.len:
          if todo[k].len > 0 and todo[k] != ".": rest = rest / todo[k]
        return normalizedPath(rest)
      let fd = openDirAt(top.fd, c)
      if fd < 0:
        let err = osLastError()
        if err == OSErrorCode(ELOOP) or err == OSErrorCode(ENOTDIR) or
            err == OSErrorCode(EMLINK):
          raise newException(CliRegisterError, asked & ": " & next & " changed while it was checked (a link was " &
            "put there); nothing written")
        raiseOSError(err, next)
      var o: Stat
      if fstat(fd, o) != 0 or o.st_dev != st.st_dev or o.st_ino != st.st_ino:
        discard posix.close(fd)
        raise newException(CliRegisterError, asked & ": " & next & " changed while it was checked; nothing written")
      stack.add((fd, next))
    if fstat(stack[^1].fd, dirSt) != 0:
      raiseOSError(osLastError(), stack[^1].path)
    held = true
    stack[^1].path

  proc resolveTrusted(path, asked: string): string =
    ## ``resolveTrustedHeld`` when only the path is needed.
    var st: Stat
    var held: bool
    resolveTrustedHeld(path, asked, st, held)

  proc resolveLinkTarget(dir, raw, asked: string): string =
    ## Where the link in the resolved directory ``dir`` with the target
    ## ``raw`` leads, resolved as the kernel resolves it: a relative target
    ## from ``dir``, its ``..`` taken after the links before it (never by
    ## spelling), every link on the way judged (``resolveTrusted``). The last
    ## component is kept as named, so that the caller follows it as the next
    ## link of the chain or reads it as the file.
    let joined = if raw.isAbsolute: raw else: dir & "/" & raw
    let k = joined.rfind('/')
    let leaf = joined[k + 1 .. ^1]
    if leaf.len == 0 or leaf == "." or leaf == "..":
      return resolveTrusted(joined, asked)
    let parent = if k <= 0: "/" else: joined[0 ..< k]
    resolveTrusted(parent, asked) / leaf

  proc chainHop(link, asked: string;
                storeOwned: proc (p: string): bool): string =
    ## One link of an rc file's chain, read as the kernel reads it: the
    ## directory it is in resolved (``resolveTrusted``) and opened again
    ## from ``/`` without following a link, the link judged through that
    ## descriptor (``linkJudged``) and its target read from it
    ## (``readlinkat``), so the link judged is the link read. Returns where
    ## it leads (``resolveLinkTarget``).
    let dir = resolveTrusted(parentDir(absolutePath(link)), asked)
    var fd = posix.open("/", O_RDONLY or rDirectory or rCloExec)
    if fd < 0:
      raiseOSError(osLastError(), "/")
    for c in dir.split('/'):
      if c.len == 0: continue
      let next = openDirAt(fd, c)
      discard posix.close(fd)
      if next < 0:
        raise newException(CliRegisterError, asked & ": " & dir & " changed while it was checked; nothing written")
      fd = next
    defer: discard posix.close(fd)
    let name = extractFilename(link)
    var st: Stat
    if r_fstatat(fd, name.cstring, st, rAtNoFollow) != 0 or
        not S_ISLNK(st.st_mode):
      raise newException(CliRegisterError, asked & ": " & link & " changed while it was checked; nothing written")
    let raw = linkAt(fd, name)
    # A link into the Nix store gets the store's refusal and remedy, not
    # the link rule's: that file belongs to the configuration that made it.
    let lexical = normalizedPath(if raw.isAbsolute: raw else: dir / raw)
    if storeOwned(lexical):
      return lexical
    let why = linkJudged(fd, dir == "/", st)
    if why != ldAccept:
      refuseLink(asked, dir, dir / name, fd, int(st.st_uid), why)
    resolveLinkTarget(dir, raw, asked)

proc holdFile(writePath, asked: string;
              afterAnchorWalk: proc (anchor: string) {.gcsafe.} = nil):
              HeldFile =
  ## ``writePath`` (``rcWritePath``'s answer, or a path that is no link)
  ## held as described above. Raises ``CliRegisterError`` when no directory
  ## of it exists or one on its way is not a directory. ``afterAnchorWalk``,
  ## when given, runs once the anchor has been walked and judged: a test
  ## changes the directory at that moment.
  result.asked = asked
  var probe = parentDir(absolutePath(writePath))
  while not dirExists(probe):
    if symlinkExists(probe) or fileExists(probe):
      raise newException(CliRegisterError, asked & ": " & probe &
        " is on its path and is not a directory; nothing written")
    let parent = parentDir(probe)
    if parent.len == 0 or parent == probe:
      raise newException(CliRegisterError, asked &
        ": no directory of its path exists; nothing written")
    result.missing.insert(extractFilename(probe), 0)
    probe = parent
  when defined(windows):
    result.anchor = try: expandFilename(probe) except OSError: probe
    result.uid = -1
  else:
    # Every link on the way judged (``linkJudged``), not only followed; the
    # anchor's identity is the one the walk held open, never a second
    # lookup by name.
    var anchorSt: Stat
    var held: bool
    result.anchor = resolveTrustedHeld(absolutePath(probe), asked, anchorSt,
      held)
    if not held:
      raise newException(CliRegisterError, asked & ": " & probe &
        " changed while it was checked; nothing written")
    result.dev = uint64(anchorSt.st_dev)
    result.ino = uint64(anchorSt.st_ino)
    result.uid = int(anchorSt.st_uid)
  if afterAnchorWalk != nil:
    afterAnchorWalk(result.anchor)
  var dir = result.anchor
  for part in result.missing: dir = dir / part
  result.path = dir / extractFilename(writePath)

const tempNames = 8
  ## How many random temporary names a write tries before it refuses.

proc randomTempSuffix(): string =
  ## 16 lowercase hexadecimal digits from the system's random source.
  const digits = "0123456789abcdef"
  for b in urandom(8):
    result.add(digits[int(b) shr 4])
    result.add(digits[int(b) and 15])

proc tempName(h: HeldFile; suffix: string): string =
  ## ``.<file>.clispec-<suffix>.tmp``, beside the held file.
  "." & extractFilename(h.path) & ".clispec-" & suffix & ".tmp"

when not defined(windows):
  var
    oDirectory {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
    oNoFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
    oCloExec {.importc: "O_CLOEXEC", header: "<fcntl.h>".}: cint
    atSymlinkNoFollow {.importc: "AT_SYMLINK_NOFOLLOW",
      header: "<fcntl.h>".}: cint
  when defined(linux):
    var oPath {.importc: "O_PATH", header: "<fcntl.h>".}: cint

  proc c_openat(dirfd: cint; path: cstring; flags: cint; mode: Mode): cint
    {.importc: "openat", header: "<fcntl.h>", varargs.}
  proc c_renameat(olddirfd: cint; oldpath: cstring; newdirfd: cint;
                  newpath: cstring): cint
    {.importc: "renameat", header: "<stdio.h>".}
  proc c_fstatat(dirfd: cint; path: cstring; st: var Stat; flags: cint): cint
    {.importc: "fstatat", header: "<sys/stat.h>".}
  proc c_unlinkat(dirfd: cint; path: cstring; flags: cint): cint
    {.importc: "unlinkat", header: "<unistd.h>".}
  proc c_mkdirat(dirfd: cint; path: cstring; mode: Mode): cint
    {.importc: "mkdirat", header: "<sys/stat.h>".}

  proc linkMet(err: OSErrorCode): bool =
    ## Whether opening a path without following links met a link (or a
    ## non-directory) on it: ``ELOOP``, ``EMLINK`` (FreeBSD's answer for a
    ## link under ``O_NOFOLLOW``) or ``ENOTDIR``. A proc, not a func:
    ## ``std/posix``'s errno names are C variables.
    err == OSErrorCode(ELOOP) or err == OSErrorCode(EMLINK) or
      err == OSErrorCode(ENOTDIR)

  proc openStep(fd: cint; part: string; final: bool): cint =
    ## The directory ``part`` below ``fd``, opened without following a link.
    ## On Linux a directory on the way is opened for search only
    ## (``O_PATH``), so a directory that grants search but not read (a
    ## ``0711`` home) is passed through; the file's own directory
    ## (``final``) is opened for reading, so that it can be ``fsync``ed, and
    ## for search only when it grants no read (its ``fsync`` then fails and
    ## is skipped). Elsewhere every directory is opened ``O_RDONLY``.
    when defined(linux):
      if final:
        result = c_openat(fd, part.cstring,
          O_RDONLY or oDirectory or oNoFollow or oCloExec, Mode(0))
        if result >= 0 or osLastError() != OSErrorCode(EACCES):
          return
      result = c_openat(fd, part.cstring,
        oPath or oDirectory or oNoFollow or oCloExec, Mode(0))
    else:
      discard final
      result = c_openat(fd, part.cstring,
        O_RDONLY or oDirectory or oNoFollow or oCloExec, Mode(0))

  proc openDirNoFollow(h: HeldFile; anchorIsFinal: bool): cint =
    ## ``h.anchor``, opened from ``/`` one component at a time without
    ## following a link (``openStep``), and still the directory ``holdFile``
    ## saw. ``anchorIsFinal``: the anchor is the file's own directory.
    var fd = posix.open("/", O_RDONLY or oDirectory or oCloExec)
    if fd < 0:
      raiseOSError(osLastError(), "/")
    var parts: seq[string] = @[]
    for part in h.anchor.split('/'):
      if part.len > 0: parts.add(part)
    var cur = ""
    for k, part in parts:
      cur.add("/" & part)
      let next = openStep(fd, part, anchorIsFinal and k == parts.high)
      let err = osLastError()
      discard posix.close(fd)
      if next < 0:
        if linkMet(err):
          h.moved(cur)
        raiseOSError(err, cur)
      fd = next
    var st: Stat
    if fstat(fd, st) != 0:
      let err = osLastError()
      discard posix.close(fd)
      raiseOSError(err, h.anchor)
    if uint64(st.st_dev) != h.dev or uint64(st.st_ino) != h.ino:
      discard posix.close(fd)
      h.moved(h.anchor)
    fd

  proc openFileDir(h: HeldFile; create: bool): cint =
    ## The directory ``h.path`` is in, reached from the anchor without
    ## following a link; the missing directories are created (``0755``)
    ## when ``create``, else -1 when one is missing.
    var fd = openDirNoFollow(h, anchorIsFinal = h.missing.len == 0)
    var cur = h.anchor
    for k, part in h.missing:
      cur = cur / part
      let final = k == h.missing.high
      var next = openStep(fd, part, final)
      if next < 0 and osLastError() == OSErrorCode(ENOENT) and create:
        if c_mkdirat(fd, part.cstring, Mode(0o755)) != 0 and
            osLastError() != OSErrorCode(EEXIST):
          let err = osLastError()
          discard posix.close(fd)
          raiseOSError(err, cur)
        next = openStep(fd, part, final)
      if next < 0:
        let err = osLastError()
        discard posix.close(fd)
        if err == OSErrorCode(ENOENT) and not create:
          return -1
        if linkMet(err):
          h.moved(cur)
        raiseOSError(err, cur)
      discard posix.close(fd)
      fd = next
      # It did not exist at the check: whoever made it since must be this
      # writer, or another account could hold a directory on the way.
      var st: Stat
      if fstat(fd, st) != 0:
        let err = osLastError()
        discard posix.close(fd)
        raiseOSError(err, cur)
      if int(st.st_uid) != int(geteuid()):
        discard posix.close(fd)
        raise newException(CliRegisterError, h.asked & ": " & cur &
          " was made by uid " & $int(st.st_uid) & " after it was checked " &
          "(it did not exist then); nothing written")
    fd

  proc leafState(h: HeldFile; dirfd: cint): tuple[mode: int; state: HeldState] =
    ## The file's mode and state through ``dirfd`` (``fstatat`` without
    ## following a link); mode -1 and no state when it is absent. Anything
    ## but a regular file (a link put there since ``holdFile``) is refused.
    var st: Stat
    if c_fstatat(dirfd, extractFilename(h.path).cstring, st,
        atSymlinkNoFollow) != 0:
      if osLastError() == OSErrorCode(ENOENT):
        return (-1, HeldState())
      raiseOSError(osLastError(), h.path)
    if not S_ISREG(st.st_mode):
      h.moved(h.path)
    (int(st.st_mode) and 0o7777, HeldState(exists: true,
      dev: uint64(st.st_dev), ino: uint64(st.st_ino), uid: int(st.st_uid),
      gid: int(st.st_gid), mode: int(st.st_mode) and 0o7777))

  proc readIn(h: HeldFile; dirfd: cint):
      tuple[content: string; state: HeldState] =
    ## The file's bytes and state through ``dirfd``; ("", absent) when it
    ## is absent.
    let fd = c_openat(dirfd, extractFilename(h.path).cstring,
      O_RDONLY or oNoFollow or oCloExec or O_NONBLOCK, Mode(0))
    if fd < 0:
      let err = osLastError()
      if err == OSErrorCode(ENOENT):
        return ("", HeldState())
      if err == OSErrorCode(ELOOP) or err == OSErrorCode(EMLINK):
        h.moved(h.path)
      raiseOSError(err, h.path)
    defer: discard posix.close(fd)
    var st: Stat
    if fstat(fd, st) != 0:
      raiseOSError(osLastError(), h.path)
    if not S_ISREG(st.st_mode):
      h.moved(h.path)
    result.state = HeldState(exists: true, dev: uint64(st.st_dev),
      ino: uint64(st.st_ino), uid: int(st.st_uid), gid: int(st.st_gid),
      mode: int(st.st_mode) and 0o7777)
    var buf = newString(65536)
    while true:
      let n = posix.read(fd, addr buf[0], buf.len)
      if n < 0:
        if osLastError() == OSErrorCode(EINTR): continue
        raiseOSError(osLastError(), h.path)
      if n == 0: break
      result.content.add(buf[0 ..< n])

  when defined(linux):
    var sysRenameat2 {.importc: "SYS_renameat2",
      header: "<sys/syscall.h>".}: clong
    proc c_syscall(number: clong): clong
      {.importc: "syscall", header: "<unistd.h>", varargs.}
    proc renameNoReplaceAt(dirfd: cint; src, dst: string): OSErrorCode =
      ## ``renameat2(RENAME_NOREPLACE)``, through ``syscall(2)``: older
      ## C libraries have no wrapper for it.
      if c_syscall(sysRenameat2, clong(dirfd), src.cstring, clong(dirfd),
          dst.cstring, 1.clong) != 0:
        return osLastError()
      OSErrorCode(0)
  elif defined(macosx):
    proc c_renameatx_np(fromfd: cint; src: cstring; tofd: cint;
                        dst: cstring; flags: cuint): cint
      {.importc: "renameatx_np", header: "<stdio.h>".}
    proc renameNoReplaceAt(dirfd: cint; src, dst: string): OSErrorCode =
      ## ``renameatx_np(RENAME_EXCL)`` (macOS 10.12 and later).
      if c_renameatx_np(dirfd, src.cstring, dirfd, dst.cstring, 0x4) != 0:
        return osLastError()
      OSErrorCode(0)
  else:
    proc renameNoReplaceAt(dirfd: cint; src, dst: string): OSErrorCode =
      ## No exclusive rename here: the ``fstatat`` re-check stands alone.
      OSErrorCode(EINVAL)

  proc noExclusiveRename(err: OSErrorCode): bool =
    ## Whether the exclusive rename is not available here: an old kernel or
    ## file system (``EINVAL``, ``ENOSYS``, ``ENOTSUP``, ``EOPNOTSUPP``). A
    ## plain rename, after the re-check, then takes its place. ``EPERM`` is
    ## not one of them: the rename was refused, and so is the write.
    err == OSErrorCode(EINVAL) or err == OSErrorCode(ENOSYS) or
      err == OSErrorCode(ENOTSUP) or err == OSErrorCode(EOPNOTSUPP)

  type RenameExclusive =
    proc (dirfd: cint; src, dst: string): OSErrorCode {.nimcall, gcsafe.}
      ## An exclusive rename in one directory; ``OSErrorCode(0)`` on success.

  proc renameIntoPlace(h: HeldFile; dirfd: cint; tmp: string;
                       expected: HeldState;
                       renameExclusive: RenameExclusive = renameNoReplaceAt) =
    ## Renames ``tmp`` over the held file in ``dirfd``, after checking
    ## again, just before the rename (``fstatat(AT_SYMLINK_NOFOLLOW)``),
    ## that its name holds ``expected``: the same regular file, or nothing.
    ## A new file is renamed exclusively (``RENAME_NOREPLACE`` /
    ## ``RENAME_EXCL``); where that is not available (``noExclusiveRename``)
    ## a plain rename follows the re-check; one that is refused (``EPERM``)
    ## refuses the write. Raises ``CliRegisterError`` when the name changed;
    ## the caller removes ``tmp``. ``renameExclusive`` is the exclusive
    ## rename (a test passes its own).
    let leaf = extractFilename(h.path)
    var st: Stat
    let found = c_fstatat(dirfd, leaf.cstring, st, atSymlinkNoFollow) == 0
    if not found and osLastError() != OSErrorCode(ENOENT):
      raiseOSError(osLastError(), h.path)
    if expected.exists:
      if not found or not S_ISREG(st.st_mode) or
          uint64(st.st_dev) != expected.dev or
          uint64(st.st_ino) != expected.ino:
        h.moved(h.path)
    else:
      if found:
        h.moved(h.path)
      let err = renameExclusive(dirfd, tmp, leaf)
      if err == OSErrorCode(0):
        return
      if err == OSErrorCode(EEXIST):
        h.moved(h.path)
      if err == OSErrorCode(EPERM):
        raise newException(CliRegisterError, h.asked &
          ": the exclusive rename into " & parentDir(h.path) &
          " was not permitted (EPERM); nothing written")
      if not noExclusiveRename(err):
        raiseOSError(err, h.path)
    if c_renameat(dirfd, tmp.cstring, dirfd, leaf.cstring) != 0:
      raiseOSError(osLastError(), h.path)

  proc refuseOwner(h: HeldFile; what: string; owner: int) {.noreturn.} =
    ## The owner rule's refusal, naming the path, its owner and the way out.
    let euid = int(geteuid())
    let wayOut =
      if euid == 0:
        "run it as that user without sudo, or register per user without " &
          "--system"
      elif owner == 0:
        "this account cannot register there; run it as uid 0 (a " &
          "system-wide registration: with sudo and --system), or register " &
          "per user"
      else:
        "this account cannot register there; run it as uid " & $owner &
          ", or register where this account owns the directory"
    raise newException(CliRegisterError, h.asked & ": " & what &
      " is owned by uid " & $owner & ", and this process runs as uid " &
      $euid & "; " & wayOut & "; nothing written")

  proc requireWritable(h: HeldFile; state: HeldState) =
    ## The check refused a read-only file; one made read-only since is
    ## refused here, on the file just before it is replaced.
    if state.exists and (state.mode and 0o200) == 0:
      raise newException(CliRegisterError, h.asked & ": " & h.path &
        " is read-only; make it writable, or edit the file it is generated " &
        "from instead; nothing written")

  proc requireClosedDir(h: HeldFile; dir: string; dirfd: cint; st: Stat) =
    ## The directory written in (open at ``dirfd``, its ``fstat`` ``st``) is
    ## closed to other accounts (``dirOpenness``); each way it is open is
    ## refused with its remedy.
    let mode = int(st.st_mode) and 0o7777
    let gid = int(st.st_gid)
    let bits = toOct(mode, 4)
    case dirOpenness(dirfd, st)
    of doClosed:
      discard
    of doOpenToEveryone:
      raise newException(CliRegisterError, h.asked & ": " & dir &
        " may be written by every account (mode " & bits & "); close it " &
        "(chmod o-w " & dir & "), then run this again; nothing written")
    of doAclUnreadable:
      raise newException(CliRegisterError, h.asked & ": " & dir &
        " cannot be read, so its ACL cannot be checked (mode " & bits &
        "); give it read permission (chmod u+r " & dir & "), then run " &
        "this again; nothing written")
    of doAcl:
      raise newException(CliRegisterError, h.asked & ": " & dir &
        " carries an ACL that may let another account change it; remove " &
        "the entry, then run this again; nothing written")
    of doOpenToGroup:
      raise newException(CliRegisterError, h.asked & ": " & dir &
        " may be written by the group " & groupName(gid) & " (mode " & bits &
        "), which cannot be confirmed as this account's alone; close it " &
        "(chmod g-w " & dir & "), then run this again; nothing written")

  proc requireOwner(h: HeldFile; state: HeldState; dirfd: cint = -1) =
    ## The writer runs as the owner of the file's directory (``dirfd``, or
    ## the anchor when the directory does not exist yet) and of the file it
    ## replaces or removes. Refused rather than ``fchown``ed: only root
    ## could, and root writing in a directory another account owns is what
    ## this guards against (that account can change the directory's entries
    ## during the write); the rename would also make the writer the owner.
    let euid = int(geteuid())
    # The directory judged: the file's own, or, while that does not exist
    # yet, the anchor, opened again (``openDirNoFollow`` checks it is the
    # one ``holdFile`` judged) and judged as it is now.
    let fd =
      if dirfd >= 0: dirfd
      else: openDirNoFollow(h, anchorIsFinal = h.missing.len == 0)
    defer:
      if dirfd < 0: discard posix.close(fd)
    var st: Stat
    if fstat(fd, st) != 0:
      raiseOSError(osLastError(), parentDir(h.path))
    let dirOwner = int(st.st_uid)
    let dirPath = if dirfd >= 0: parentDir(h.path) else: h.anchor
    # A file left by another account in a directory one of them owns: the
    # two rules would point at each other, so the way out is by hand.
    if state.exists and state.uid != dirOwner and
        (dirOwner == euid or state.uid == euid):
      raise newException(CliRegisterError, h.asked & ": " & h.path &
        " is owned by uid " & $state.uid & " in " & dirPath &
        ", which uid " & $dirOwner & " owns; remove it by hand as uid " &
        $dirOwner & ", then register as that user; nothing written")
    if dirOwner != euid:
      refuseOwner(h, dirPath, dirOwner)
    if state.exists and state.uid != euid:
      refuseOwner(h, h.path, state.uid)
    requireClosedDir(h, dirPath, fd, st)

  proc syncDir(h: HeldFile; dirfd: cint) =
    ## ``fsync`` of the file's directory, so a rename or removal survives a
    ## crash. A directory opened for search only (``O_PATH``: it grants no
    ## read) cannot be synced (``EBADF``), and a file system without a
    ## directory ``fsync`` (``EINVAL``, ``ENOTSUP``, ``EOPNOTSUPP``: legacy
    ## 9p, vboxsf) cannot either; both are skipped, as PostgreSQL's
    ## ``fsync_fname`` skips them. Any other failure is an error.
    if fsync(dirfd) != 0:
      let err = osLastError()
      if err notin [OSErrorCode(EBADF), OSErrorCode(EINVAL),
          OSErrorCode(ENOTSUP), OSErrorCode(EOPNOTSUPP)]:
        raiseOSError(err, parentDir(h.path))

  proc keepGroup(h: HeldFile; fd: cint; tmp: string; gid: int) =
    ## Gives the temporary file open at ``fd`` the group ``gid`` of the file
    ## it replaces: before its mode (a ``chown`` clears the set-id bits),
    ## and only where it differs, so a file system that refuses every
    ## ``chown`` still takes a write that keeps the group. A group this
    ## account cannot give is refused, naming it; it is never dropped.
    var st: Stat
    if fstat(fd, st) != 0:
      raiseOSError(osLastError(), parentDir(h.path) / tmp)
    if int(st.st_gid) == gid:
      return
    if fchown(fd, Uid(-1), Gid(gid)) != 0:
      let err = osLastError()
      # EPERM: a group this account is not in; EINVAL: a group with no
      # number in this user namespace (it shows as the overflow gid).
      if err == OSErrorCode(EPERM) or err == OSErrorCode(EINVAL):
        raise newException(CliRegisterError, h.asked & ": " & h.path &
          " belongs to the group " & groupName(gid) & ", which this " &
          "account cannot give the new file; nothing written")
      raiseOSError(err, parentDir(h.path) / tmp)

  proc createTemp(h: HeldFile; dirfd: cint;
                  suffix: proc (): string = randomTempSuffix):
                  tuple[fd: cint; name: string] =
    ## A new temporary file beside the held file (``tempName``), created
    ## ``O_CREAT|O_EXCL|O_NOFOLLOW`` and ``0600``: open to the writer alone
    ## until its bytes are written (``replaceAtomically`` gives the group
    ## and, last, the mode). A taken name (``EEXIST``) is never opened:
    ## another random name is tried, up to ``tempNames``, and then the
    ## write is refused.
    for _ in 0 ..< tempNames:
      let name = tempName(h, suffix())
      let fd = c_openat(dirfd, name.cstring,
        O_WRONLY or O_CREAT or O_EXCL or oNoFollow or oCloExec, Mode(0o600))
      if fd >= 0:
        return (fd, name)
      if osLastError() != OSErrorCode(EEXIST):
        raiseOSError(osLastError(), parentDir(h.path) / name)
    raise newException(CliRegisterError, h.asked & ": " & $tempNames &
      " temporary names beside " & h.path & " were all taken; nothing " &
      "written")

  proc newFileMode(): int =
    ## The mode of a new file nobody named one for: ``0644`` without the bits
    ## the process's umask takes away. umask(2) can only be read by setting
    ## it, so for a moment it is 077, which can only close another thread's
    ## new file, never open it.
    let old = umask(Mode(0o077))
    discard umask(old)
    0o644 and not int(old)

  proc permBits(mode: set[FilePermission]): int =
    const bits = [(fpUserRead, 0o400), (fpUserWrite, 0o200),
      (fpUserExec, 0o100), (fpGroupRead, 0o40), (fpGroupWrite, 0o20),
      (fpGroupExec, 0o10), (fpOthersRead, 0o4), (fpOthersWrite, 0o2),
      (fpOthersExec, 0o1)]
    for (p, b) in bits:
      if p in mode: result = result or b

else:
  const
    createNew = 1'i32
      ## ``CREATE_NEW``: fails when the name exists, whatever it is.
    fileFlagOpenReparsePoint = 0x00200000'i32
      ## ``FILE_FLAG_OPEN_REPARSE_POINT``: a link at the name is the object.
    errorFileExists = 80'i32
    errorAlreadyExists = 183'i32

  proc winState(path: string): HeldState =
    ## The file at ``path`` as one look finds it, its link not followed:
    ## absent, or its identity (volume serial number and file index).
    if not fileExists(path) and not symlinkExists(path):
      return HeldState()
    let info = getFileInfo(path, followSymlink = false)
    HeldState(exists: true, dev: cast[uint64](int64(info.id.device)),
      ino: cast[uint64](int64(info.id.file)), uid: -1, gid: -1, mode: -1)

  proc writeNew(path, content: string): bool =
    ## Creates ``path`` exclusively (``CREATE_NEW``, a link at the name not
    ## followed) and writes and flushes ``content``; false, with nothing
    ## opened, when the name exists.
    let handle = createFileW(newWideCString(path), GENERIC_WRITE, 0, nil,
      createNew, FILE_ATTRIBUTE_NORMAL or fileFlagOpenReparsePoint, 0)
    if handle == INVALID_HANDLE_VALUE:
      let err = osLastError()
      if err == OSErrorCode(errorFileExists) or
          err == OSErrorCode(errorAlreadyExists):
        return false
      raiseOSError(err, path)
    var ok = false
    try:
      var off = 0
      while off < content.len:
        var written: int32 = 0
        if writeFile(handle, unsafeAddr content[off],
            int32(content.len - off), addr written, nil) == 0:
          raiseOSError(osLastError(), path)
        off += int(written)
      if flushFileBuffers(handle) == 0:
        raiseOSError(osLastError(), path)
      ok = true
    finally:
      discard closeHandle(handle)
      if not ok:
        # The file this call created, by its name: removed on every failure.
        discard tryRemoveFile(path)
    true

  proc createTempWin(h: HeldFile; content: string): string =
    ## A new temporary file beside the held file (``tempName``) holding
    ## ``content``, created exclusively; a taken name is never opened:
    ## another random name is tried, up to ``tempNames``, and then the
    ## write is refused.
    for _ in 0 ..< tempNames:
      let tmp = parentDir(h.path) / tempName(h, randomTempSuffix())
      if writeNew(tmp, content):
        return tmp
    raise newException(CliRegisterError, h.asked & ": " & $tempNames &
      " temporary names beside " & h.path & " were all taken; nothing " &
      "written")

proc readHeldState(h: HeldFile): tuple[content: string; state: HeldState] =
  ## The held file's bytes and the identity of the file they came from;
  ## ("", absent) when it does not exist.
  when defined(windows):
    let state = winState(h.path)
    if not state.exists:
      return ("", state)
    (readFile(h.path), state)
  else:
    let dirfd = openFileDir(h, create = false)
    if dirfd < 0:
      return ("", HeldState())
    defer: discard posix.close(dirfd)
    readIn(h, dirfd)

proc readHeld(h: HeldFile): string =
  ## The held file's bytes, "" when it does not exist.
  readHeldState(h).content

proc removeHeld(h: HeldFile; prior: string; expected: HeldState) =
  ## Removes the held file, after checking again, just before the removal,
  ## that its name holds ``expected``, the file that was judged, with the
  ## bytes ``prior`` that were judged (absent is fine), and that the writer
  ## owns it and its directory (POSIX).
  when defined(windows):
    let state = winState(h.path)
    if not state.exists:
      return
    if not sameFile(state, expected) or readFile(h.path) != prior:
      h.moved(h.path)
    removeFile(h.path)
  else:
    let dirfd = openFileDir(h, create = false)
    if dirfd < 0:
      return
    defer: discard posix.close(dirfd)
    let (now, state) = readIn(h, dirfd)
    if not state.exists:
      return
    if not sameFile(state, expected) or now != prior:
      h.moved(h.path)
    requireOwner(h, state, dirfd)
    if c_unlinkat(dirfd, extractFilename(h.path).cstring, 0) != 0 and
        osLastError() != OSErrorCode(ENOENT):
      raiseOSError(osLastError(), h.path)
    syncDir(h, dirfd)

proc replaceAtomically(h: HeldFile; content, prior: string;
                       expected: HeldState;
                       recompute: proc (current: string): string = nil;
                       mode: set[FilePermission] = {};
                       afterWrite: proc () {.gcsafe.} = nil) =
  ## Replaces (or creates) the held file with ``content`` through a
  ## temporary file in its directory and a rename. ``prior`` is what it held
  ## (or "") when ``content`` was computed, and ``expected`` the file those
  ## bytes were read from (``readHeldState``), the one the caller judged.
  ## Just before the rename the name is checked again to hold that same
  ## file, or nothing when nothing was read. If it changed and ``recompute``
  ## is given, the content is computed again from what it holds now, and
  ## that file becomes the expected one (a few times); without ``recompute``
  ## the write is refused. An existing file's permission bits and group
  ## are kept; a new one gets ``mode`` as it is (a completion script, for
  ## everyone to read) or, when that is empty, ``0644`` less the umask's
  ## bits (an rc or profile file). On
  ## POSIX the owner rule (``requireOwner``) is checked before anything is
  ## created, and again just before the rename; a file made read-only since
  ## it was judged is refused; and the temporary file is ``0600`` until its
  ## bytes are written and synced, then gets the file's group (only where
  ## it differs) and, last, its mode, and is synced again (root keeps a
  ## set-id bit across its own ``write(2)``, so a mode given first would
  ## leave a half-written file with that mode under the temporary name).
  ## ``afterWrite``, when given, runs once the bytes are synced, before the
  ## group and the mode (a test looks at the file then, or fails it there).
  when defined(windows):
    createDir(parentDir(h.path))
    var content = content
    var prior = prior
    var expected = expected
    for attempt in 0 ..< 5:
      if recompute == nil and not sameFile(winState(h.path), expected):
        h.moved(h.path)
      let tmp = createTempWin(h, content)
      try:
        let state = winState(h.path)
        let now = if state.exists: readFile(h.path) else: ""
        if not sameFile(state, expected) or now != prior:
          if recompute == nil or attempt == 4:
            h.moved(h.path)
          # Changed under us: start again from what it holds now.
          removeFile(tmp)
          prior = now
          expected = state
          content = recompute(now)
          if content == now:
            return
          continue
        # A new file is moved without MOVEFILE_REPLACE_EXISTING: an entry
        # that appeared since the last look is not replaced.
        let flags =
          if expected.exists: MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH
          else: MOVEFILE_WRITE_THROUGH
        if moveFileExW(newWideCString(tmp), newWideCString(h.path), flags) == 0:
          let err = osLastError()
          # A new file whose name was taken since the last look: a changed
          # path, as EEXIST is on POSIX.
          if not expected.exists and (err == OSErrorCode(errorFileExists) or
              err == OSErrorCode(errorAlreadyExists)):
            h.moved(h.path)
          raiseOSError(err, h.path)
        return
      except CatchableError:
        try:
          if fileExists(tmp): removeFile(tmp)
        except CatchableError:
          discard
        raise
  else:
    var dirfd = openFileDir(h, create = false)
    if dirfd < 0:
      # The owner rule before any directory is created for the file.
      requireOwner(h, HeldState())
      dirfd = openFileDir(h, create = true)
    defer: discard posix.close(dirfd)
    var content = content
    var prior = prior
    var expected = expected
    for attempt in 0 ..< 5:
      let (existing, here) = leafState(h, dirfd)
      # The owner first, before the temporary file is created.
      requireOwner(h, here, dirfd)
      if recompute == nil and not sameFile(here, expected):
        h.moved(h.path)
      let final =
        if existing >= 0: existing
        elif mode != {}: permBits(mode)
        else: newFileMode()
      let (fd, tmp) = createTemp(h, dirfd)
      var done = false
      var isOpen = true
      try:
        var off = 0
        while off < content.len:
          let n = posix.write(fd, unsafeAddr content[off], content.len - off)
          if n < 0:
            if osLastError() == OSErrorCode(EINTR): continue
            raiseOSError(osLastError(), parentDir(h.path) / tmp)
          off += n
        if fsync(fd) != 0:
          raiseOSError(osLastError(), parentDir(h.path) / tmp)
        if afterWrite != nil:
          afterWrite()
        # A replacement keeps the file's group, before the mode.
        if here.exists:
          keepGroup(h, fd, tmp, here.gid)
        # The mode last of all, then synced: the first sync did not cover
        # the group or the mode.
        if fchmod(fd, Mode(final)) != 0:
          raiseOSError(osLastError(), parentDir(h.path) / tmp)
        if fsync(fd) != 0:
          raiseOSError(osLastError(), parentDir(h.path) / tmp)
        isOpen = false
        if posix.close(fd) != 0:
          raiseOSError(osLastError(), parentDir(h.path) / tmp)
        let (now, state) = readIn(h, dirfd)
        if not sameFile(state, expected) or now != prior:
          if recompute == nil or attempt == 4:
            h.moved(h.path)
          # Changed under us (an editor saved it): judge what it holds now.
          discard c_unlinkat(dirfd, tmp.cstring, 0)
          done = true
          prior = now
          expected = state
          content = recompute(now)
          if content == now:
            return
          continue
        requireOwner(h, state, dirfd)
        requireWritable(h, state)
        renameIntoPlace(h, dirfd, tmp, expected)
        done = true
        syncDir(h, dirfd)
        return
      except CatchableError:
        if isOpen:
          discard posix.close(fd)
        if not done:
          discard c_unlinkat(dirfd, tmp.cstring, 0)
        raise

# ---------------------------------------------------------------------------
# Which file to write, and whether it may be written.
# ---------------------------------------------------------------------------

const managedElsewhere =
  "managed by another tool (Home Manager, a dotfiles manager)"
  ## Part of every refusal of a file another tool's configuration produces
  ## (a link into the Nix store, or a file in it); what
  ## ``cliRegisterManagedElsewhere`` recognises.

func cliRegisterManagedElsewhere*(e: CliRegisterEntry): bool =
  ## Whether ``e`` was refused because its file is produced by another
  ## tool's configuration (a symlink into the Nix store, a file in it, or a
  ## file below a directory that links into it: Home Manager, a dotfiles
  ## manager), so the file itself must not be
  ## edited. A program that tells the user how to load completion by hand
  ## then points at that configuration, not at the file.
  e.outcome == crRefusedForeign and managedElsewhere in e.detail

proc inNixStore(path: string): bool =
  let p = path.replace('\\', '/')
  p.startsWith("/nix/store/") or "/nix/store/" in p

proc writableFile(path: string): bool =
  when defined(windows):
    try: fpUserWrite in getFilePermissions(path) except OSError: false
  else:
    access(path.cstring, W_OK) == 0

proc resolvedThroughLinks(path: string): string =
  ## ``path`` with its nearest existing part resolved (``expandFilename``:
  ## every symlink on it followed, on POSIX) and the missing rest appended
  ## as written; ``path`` itself when nothing of it can be resolved.
  var probe = path
  var tail: seq[string] = @[]
  while not (fileExists(probe) or dirExists(probe)):
    let parent = parentDir(probe)
    if parent.len == 0 or parent == probe:
      return path
    tail.insert(extractFilename(probe), 0)
    probe = parent
  result = try: expandFilename(probe) except OSError: return path
  for part in tail:
    result = result / part

proc rcWritePathLinks(path: string; root = ""):
    tuple[path: string; links: int] =
  ## The file to edit for a block in ``path``: ``path``, or the file at the
  ## end of the chain of symlinks starting at ``path``. Every link of the
  ## chain is followed, because the rename that replaces the file would
  ## turn a link it was given into a regular file (``~/.bashrc`` linking to
  ## a link a dotfiles manager keeps, which links to the real file). Raises
  ## ``CliRegisterError`` for a chain with a link into the Nix store (unless
  ## ``root``, a test root, is what puts it there), one that ends at a file
  ## that is not writable, or one that ends at nothing, and for a path that
  ## is in the store as written or through a linked directory above it.
  let realRoot =
    if root.len == 0: ""
    else: (try: expandFilename(root) except OSError: root)
  proc storeOwned(p: string): bool =
    if root.len > 0 and p.startsWith(root): inNixStore(root)
    elif realRoot.len > 0 and p.startsWith(realRoot): inNixStore(realRoot)
    else: inNixStore(p)
  if symlinkExists(path):
    const maxLinks = 40   # Linux's own limit on links followed (path_resolution(7))
    var target = path
    var links = 0
    while symlinkExists(target):
      inc links
      if links > maxLinks:
        raise newException(CliRegisterError, path & " is a chain of more " &
          "than " & $maxLinks & " symlinks; nothing written")
      let link = target
      when defined(windows):
        target = expandSymlink(link)
        if not target.isAbsolute:
          # From the directory the link is in, as the kernel reads it: that
          # directory resolved, so a ``..`` in the target leaves the real
          # directory, not the spelling of it in ``link``.
          let dir = parentDir(absolutePath(link))
          target = (try: expandFilename(dir) except OSError: dir) / target
      else:
        # From the directory the link is in, resolved as the kernel reads
        # it (so a ``..`` in the target leaves the real directory), every
        # link on the way and the link itself judged (``linkJudged``).
        target = chainHop(link, path, storeOwned)
      target = normalizedPath(target)
      if storeOwned(target):
        raise newException(CliRegisterError, path &
          " is a symlink into the Nix store (" & target & "), " &
          managedElsewhere & "; add the block to that configuration instead")
    if not fileExists(target):
      raise newException(CliRegisterError, path & " is a symlink to " &
        target & ", which does not exist; fix or remove the link and run " &
        "this again")
    # The real file, every directory link resolved too, so that the
    # temporary file is created beside it and the rename stays in its
    # directory.
    when defined(windows):
      try:
        target = expandFilename(target)
      except OSError:
        discard
    else:
      target = resolveTrusted(absolutePath(target), path)
    if storeOwned(target):
      raise newException(CliRegisterError, path &
        " is a symlink into the Nix store (" & target & "), " &
        managedElsewhere & "; add the block to that configuration instead")
    if not writableFile(target):
      raise newException(CliRegisterError, path &
        " is a symlink to a read-only file (" & target & "); add the " &
        "block to the file it is generated from instead")
    return (target, links)
  if storeOwned(path):
    raise newException(CliRegisterError, path &
      " is in the Nix store, " & managedElsewhere & "; add the block to " &
      "the configuration that produces it instead")
  # A directory above the file may be the link into the store (Home
  # Manager can link a whole ``~/.config/fish``): the path itself is then
  # neither a symlink nor in the store, but its file is. So the nearest
  # existing part of the path is resolved, every directory link followed
  # (``expandFilename`` is realpath(3) on POSIX), and judged again.
  let resolved = resolvedThroughLinks(path)
  if resolved != path and storeOwned(resolved):
    raise newException(CliRegisterError, path &
      " is in the Nix store through a linked directory (" & resolved &
      "), " & managedElsewhere & "; add the block to the configuration " &
      "that produces it instead")
  if fileExists(path) and not writableFile(path):
    raise newException(CliRegisterError, path &
      " is read-only; add the block to the file it is generated from " &
      "instead")
  (path, 0)

proc rcWritePath(path: string; root = ""): string =
  ## ``rcWritePathLinks`` when only the file is needed.
  rcWritePathLinks(path, root).path

proc requireUnderRoot(root, path: string) =
  ## With a test root, refuse ``path`` unless it resolves inside it (its
  ## nearest existing ancestor, symlinks resolved): a symlink inside the root
  ## must not carry a write onto the machine the root protects.
  if root.len == 0:
    return
  proc real(p: string): string =
    # Resolve every symlink on the path, one component at a time, so a link
    # in the MIDDLE of a path counts as well as one at its end.
    # ``expandFilename`` alone cannot be trusted for that: on Windows it
    # does not follow a directory symlink anywhere on the path (on POSIX it
    # does, via realpath, and the final call below keeps that as a
    # normalising step). A chain longer than ``maxLinks`` is refused, not
    # checked unresolved.
    const maxLinks = 40   # Linux's own limit (path_resolution(7))
    var links = 0
    var pending = (try: absolutePath(p) except OSError: p).normalizedPath
    var done = ""
    block resolve:
      while true:
        var rest: seq[string] = @[]
        for part in pending.split({DirSep, AltSep}):
          if part.len > 0: rest.add part
        # Keep the anchor: "/" on POSIX, "C:" (or a UNC prefix) on Windows.
        var head =
          when defined(windows):
            (if pending.startsWith(r"\\"): r"\\" else: "")
          else:
            (if pending.startsWith("/"): "/" else: "")
        var i = 0
        var current = head
        var restarted = false
        while i < rest.len:
          let next = if current.len == 0 or current.endsWith(DirSep) or
              current.endsWith(AltSep): current & rest[i]
            else: current & DirSep & rest[i]
          if symlinkExists(next):
            inc links
            if links > maxLinks:
              raise newException(CliRegisterError, p & " has more than " &
                $maxLinks & " symlinks to follow; nothing written")
            var target = expandSymlink(next)
            if not target.isAbsolute:
              target = parentDir(next) / target
            var tail = target
            for j in i + 1 ..< rest.len:
              tail = tail / rest[j]
            pending = tail.normalizedPath
            restarted = true
            break
          current = next
          inc i
        if not restarted:
          done = if current.len == 0: pending else: current
          break resolve
    try: expandFilename(done) except OSError: done
  # A ".." component is refused outright: the resolver above normalises
  # lexically before it follows links, but the system resolves "link/.."
  # physically, which can leave the root.
  for part in absolutePath(path).split({DirSep, AltSep}):
    if part == "..":
      raise newException(CliRegisterError, path &
        " contains a '..' component; nothing written")
  let r = real(root)
  # The nearest ancestor that exists, counting a symlink as existing even
  # when it cannot be followed (dangling, or a chain past the system's own
  # limit): stepping over such a link would leave it unchecked.
  var probe = absolutePath(path)
  while not (fileExists(probe) or dirExists(probe) or symlinkExists(probe)):
    let parent = parentDir(probe)
    if parent.len == 0 or parent == probe:
      break
    probe = parent
  let resolved = real(probe)
  if resolved != r and not resolved.startsWith(r / ""):
    raise newException(CliRegisterError, path & " resolves to " & resolved &
      ", outside the system root " & root & "; nothing written")

# ---------------------------------------------------------------------------
# Profile encodings (PowerShell).
# ---------------------------------------------------------------------------

type
  TextEncoding = enum
    teAscii, teUtf8Bom, teUtf16Le, teUtf16Be

const
  utf8Bom = "\xEF\xBB\xBF"

func isAscii(s: string): bool =
  for c in s:
    if ord(c) >= 0x80:
      return false
  true

proc utf16ToUtf8(bytes: string; bigEndian: bool): string =
  ## Decodes UTF-16 (without its byte-order mark). Raises
  ## ``CliRegisterError`` for an odd length or an unpaired surrogate.
  if bytes.len mod 2 != 0:
    raise newException(CliRegisterError, "odd number of bytes for UTF-16")
  var i = 0
  proc unit(i: int): int =
    if bigEndian: ord(bytes[i]) shl 8 or ord(bytes[i + 1])
    else: ord(bytes[i]) or ord(bytes[i + 1]) shl 8
  while i < bytes.len:
    var cp = unit(i)
    i += 2
    if cp >= 0xD800 and cp <= 0xDBFF:
      if i >= bytes.len:
        raise newException(CliRegisterError, "unpaired UTF-16 surrogate")
      let lo = unit(i)
      if lo < 0xDC00 or lo > 0xDFFF:
        raise newException(CliRegisterError, "unpaired UTF-16 surrogate")
      i += 2
      cp = 0x10000 + ((cp - 0xD800) shl 10) + (lo - 0xDC00)
    elif cp >= 0xDC00 and cp <= 0xDFFF:
      raise newException(CliRegisterError, "unpaired UTF-16 surrogate")
    if cp < 0x80:
      result.add chr(cp)
    elif cp < 0x800:
      result.add chr(0xC0 or (cp shr 6))
      result.add chr(0x80 or (cp and 0x3F))
    elif cp < 0x10000:
      result.add chr(0xE0 or (cp shr 12))
      result.add chr(0x80 or ((cp shr 6) and 0x3F))
      result.add chr(0x80 or (cp and 0x3F))
    else:
      result.add chr(0xF0 or (cp shr 18))
      result.add chr(0x80 or ((cp shr 12) and 0x3F))
      result.add chr(0x80 or ((cp shr 6) and 0x3F))
      result.add chr(0x80 or (cp and 0x3F))

proc utf8ToUtf16(text: string; bigEndian: bool): string =
  ## Encodes UTF-8 ``text`` as UTF-16 (without a byte-order mark). Raises
  ## ``CliRegisterError`` for text that is not UTF-8.
  proc put(r: var string; u: int) =
    if bigEndian:
      r.add chr(u shr 8); r.add chr(u and 0xFF)
    else:
      r.add chr(u and 0xFF); r.add chr(u shr 8)
  var i = 0
  while i < text.len:
    let b = ord(text[i])
    var cp, n: int
    if b < 0x80: (cp = b; n = 1)
    elif (b and 0xE0) == 0xC0: (cp = b and 0x1F; n = 2)
    elif (b and 0xF0) == 0xE0: (cp = b and 0x0F; n = 3)
    elif (b and 0xF8) == 0xF0: (cp = b and 0x07; n = 4)
    else: raise newException(CliRegisterError, "text is not UTF-8")
    if i + n > text.len:
      raise newException(CliRegisterError, "text is not UTF-8")
    for k in 1 ..< n:
      let c = ord(text[i + k])
      if (c and 0xC0) != 0x80:
        raise newException(CliRegisterError, "text is not UTF-8")
      cp = (cp shl 6) or (c and 0x3F)
    i += n
    if cp >= 0x10000:
      let v = cp - 0x10000
      result.put(0xD800 + (v shr 10))
      result.put(0xDC00 + (v and 0x3FF))
    else:
      result.put(cp)

proc decodeProfile(bytes: string): tuple[enc: TextEncoding; text: string] =
  ## A PowerShell profile's text and encoding. Raises ``CliRegisterError``
  ## for one this module leaves alone.
  if bytes.startsWith("\xFF\xFE\x00\x00") or bytes.startsWith("\x00\x00\xFE\xFF"):
    raise newException(CliRegisterError, "it is UTF-32, which this " &
      "registration does not edit; nothing written")
  if bytes.startsWith(utf8Bom):
    return (teUtf8Bom, bytes[3 .. ^1])
  try:
    if bytes.startsWith("\xFF\xFE"):
      return (teUtf16Le, utf16ToUtf8(bytes[2 .. ^1], false))
    if bytes.startsWith("\xFE\xFF"):
      return (teUtf16Be, utf16ToUtf8(bytes[2 .. ^1], true))
  except CliRegisterError as err:
    raise newException(CliRegisterError, "its UTF-16 text cannot be " &
      "decoded (" & err.msg & "); nothing written")
  if not isAscii(bytes):
    raise newException(CliRegisterError, "it holds non-ASCII text without " &
      "a byte-order mark, so its encoding cannot be known; nothing written")
  (teAscii, bytes)

proc encodeProfile(enc: TextEncoding; text: string): string =
  case enc
  of teAscii:
    if isAscii(text): text else: utf8Bom & text
  of teUtf8Bom: utf8Bom & text
  of teUtf16Le: "\xFF\xFE" & utf8ToUtf16(text, false)
  of teUtf16Be: "\xFE\xFF" & utf8ToUtf16(text, true)

# ---------------------------------------------------------------------------
# Blocks in text.
# ---------------------------------------------------------------------------

type BlockSpan = object
  found: bool
  openStart: int      ## start of the opening line
  bodyStart: int      ## just past the opening line's terminator
  bodyEnd: int        ## start of the closing line
  closeTextEnd: int   ## end of the closing line's text
  closeLineEnd: int   ## just past the closing line's terminator

proc locateBlock(content, tag, where: string): BlockSpan =
  ## Finds ``tag``'s block in ``content`` (a sentinel line matches after its
  ## surrounding whitespace is stripped). Raises ``CliRegisterError`` for a
  ## block that appears twice, is not closed, or closes without opening.
  let open = openLine(tag)
  let close = closeLine(tag)
  var pending = false
  var lineNo, openNo = 0
  var start = 0
  while start <= content.len:
    inc lineNo
    var stop = start
    while stop < content.len and content[stop] notin {'\r', '\n'}:
      inc stop
    var next = stop
    if next < content.len:
      if content[next] == '\r' and next + 1 < content.len and
          content[next + 1] == '\n':
        next += 2
      else:
        inc next
    let line = content[start ..< stop].strip()
    if line == open:
      if pending or result.found:
        raise newException(CliRegisterError, where & " holds the block '" &
          tag & "' twice (line " & $lineNo & "); remove one copy and run " &
          "this again")
      pending = true
      openNo = lineNo
      result.openStart = start
      result.bodyStart = next
    elif line == close:
      if not pending:
        raise newException(CliRegisterError, where & " closes the block '" &
          tag & "' on line " & $lineNo & " without opening it")
      pending = false
      result.found = true
      result.bodyEnd = start
      result.closeTextEnd = stop
      result.closeLineEnd = next
    if stop >= content.len:
      break
    start = next
  if pending:
    raise newException(CliRegisterError, where & " opens the block '" & tag &
      "' on line " & $openNo & " and never closes it")

func lineEnding(content: string): string =
  let at = content.find({'\r', '\n'})
  if at >= 0 and content.continuesWith("\r\n", at): "\r\n" else: "\n"

proc blockBody(content, tag, where: string): tuple[found: bool; body: string] =
  let span = locateBlock(content, tag, where)
  if not span.found:
    return (false, "")
  (true, content[span.bodyStart ..< span.bodyEnd].replace("\r\n", "\n"))

proc withBlock(content, tag, body, where: string): string =
  ## ``content`` once ``tag``'s block holds ``body``: the block replaced in
  ## place, or added directly after the last line.
  let eol = lineEnding(content)
  var text = body.replace("\r\n", "\n")
  if text.len > 0 and not text.endsWith("\n"):
    text.add('\n')
  var rendered = openLine(tag) & "\n" & text & closeLine(tag)
  if eol != "\n":
    rendered = rendered.replace("\n", eol)
  let span = locateBlock(content, tag, where)
  if span.found:
    return content[0 ..< span.openStart] & rendered &
      content[span.closeTextEnd .. ^1]
  result = content
  if result.len > 0 and result[^1] notin {'\n', '\r'}:
    result.add(eol)
  result.add(rendered)
  result.add(eol)

proc withoutBlock(content, tag, where: string): string =
  let span = locateBlock(content, tag, where)
  if not span.found:
    return content
  content[0 ..< span.openStart] & content[span.closeLineEnd .. ^1]

# ---------------------------------------------------------------------------
# One target.
# ---------------------------------------------------------------------------

proc cliEnsureCompletionFile*(path, content: string; shell: CliShell;
                              program: string; reinstall = false;
                              root = ""): tuple[outcome: CliRegisterOutcome;
                                                detail: string] =
  ## Writes the completion script ``content`` at ``path``: unchanged when it
  ## already holds it (unless ``reinstall``); refused when it holds a file
  ## that is not clispec's script for ``program`` and ``shell``. ``root``:
  ## see ``CliCompletionRegistration.systemRoot``.
  try:
    let writePath = rcWritePath(path, root)
    requireUnderRoot(root, writePath)
    let held = holdFile(writePath, path)
    # The file judged below is the one replaced: its identity goes with it.
    let (existing, judged) = readHeldState(held)
    if judged.exists:
      if existing == content and not reinstall:
        return (crUnchanged, "")
      if not cliIsGeneratedCompletionScript(existing, shell, program):
        return (crRefusedForeign, "it is not a " & program &
          " completion script generated by clispec; remove or move it " &
          "and run this again")
    replaceAtomically(held, content, existing, judged,
      mode = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead})
    (crInstalled, "")
  except CliRegisterError as err:
    (crRefusedForeign, err.msg)
  except CatchableError as err:
    (crFailed, err.msg)

proc cliRemoveCompletionFile*(path: string; shell: CliShell; program: string;
                              root = ""): tuple[outcome: CliRegisterOutcome;
                                                detail: string] =
  ## Removes ``path`` when it is clispec's script for ``program`` and
  ## ``shell``; a symlink or any other file is left in place.
  try:
    if not exists(path):
      return (crAbsent, "")
    requireUnderRoot(root, path)
    # A link is someone else's: kept as it is, and never followed.
    if symlinkExists(path):
      return (crKeptForeign, "it is not a " & program &
        " completion script generated by clispec")
    let held = holdFile(path, path)
    # The file judged clispec's is the one removed (``removeHeld``).
    let (existing, judged) = readHeldState(held)
    if not cliIsGeneratedCompletionScript(existing, shell, program):
      return (crKeptForeign, "it is not a " & program &
        " completion script generated by clispec")
    removeHeld(held, existing, judged)
    (crRemoved, "")
  except CatchableError as err:
    (crFailed, err.msg)

proc cliEnsureProfileBlock*(path, tag, body: string; powerShell = false;
                            reinstall = false; root = ""):
                            tuple[outcome: CliRegisterOutcome; detail: string] =
  ## Puts ``body`` between ``tag``'s sentinel lines in the rc or profile
  ## file ``path`` (created when absent), keeping every other byte; with
  ## ``powerShell``, keeping the file's encoding (see the module
  ## documentation). Unchanged when the block already holds ``body``.
  try:
    let writePath = rcWritePath(path, root)
    requireUnderRoot(root, writePath)
    let held = holdFile(writePath, path)
    proc compute(current: string): string =
      if powerShell:
        let (enc, text) =
          if current.len == 0: (teUtf8Bom, "") else: decodeProfile(current)
        let next = withBlock(text, tag, body, path)
        if next == text and not reinstall: current
        else: encodeProfile(enc, next)
      else:
        withBlock(current, tag, body, path)
    let (prior, judged) = readHeldState(held)
    let isNew = not judged.exists
    let current =
      if powerShell and prior.len > 0: decodeProfile(prior).text else: prior
    let found = blockBody(current, tag, path)
    if found.found and not reinstall and
        found.body.strip(leading = false, chars = {'\n'}) ==
          body.replace("\r\n", "\n").strip(leading = false, chars = {'\n'}):
      return (crUnchanged, "")
    let next = compute(prior)
    if next != prior or isNew:
      replaceAtomically(held, next, prior, judged, compute)
    (crInstalled, "")
  except CliRegisterError as err:
    (crRefusedForeign, err.msg)
  except CatchableError as err:
    (crFailed, err.msg)

proc removeProfileBlockHeld(held: HeldFile; path, tag: string;
                            powerShell: bool;
                            afterWrite: proc () {.gcsafe.} = nil): bool =
  ## ``cliRemoveProfileBlock`` once its file is held: takes ``tag``'s block
  ## out of ``held``, keeping every other byte; false when it holds none. A
  ## file that held only the block is removed, or left empty when a link
  ## led to it (``held.followedLinks``), and so is one a concurrent edit
  ## left with nothing else. ``afterWrite`` reaches ``replaceAtomically``
  ## (a test edits the file there).
  let (prior, judged) = readHeldState(held)
  let (enc, text) =
    if powerShell: decodeProfile(prior) else: (teAscii, prior)
  if not blockBody(text, tag, path).found:
    return false
  proc compute(current: string): string =
    if powerShell:
      let (e, t) = decodeProfile(current)
      let rest = withoutBlock(t, tag, path)
      if rest.len == 0: "" else: encodeProfile(e, rest)
    else:
      withoutBlock(current, tag, path)
  let rest = withoutBlock(text, tag, path)
  if rest.len == 0 and held.followedLinks > 0:
    # Reached through a link: emptied, never removed.
    replaceAtomically(held, "", prior, judged, compute,
      afterWrite = afterWrite)
  elif rest.len == 0:
    removeHeld(held, prior, judged)
  else:
    let next = if powerShell: encodeProfile(enc, rest) else: rest
    replaceAtomically(held, next, prior, judged, compute,
      afterWrite = afterWrite)
    # A concurrent edit that left nothing else: the file goes, the one
    # just read (unless a link led to it).
    let (after, state) = readHeldState(held)
    if after.len == 0 and held.followedLinks == 0:
      removeHeld(held, after, state)
  true

proc cliRemoveProfileBlock*(path, tag: string; powerShell = false;
                            root = ""): tuple[outcome: CliRegisterOutcome;
                                              detail: string] =
  ## Takes ``tag``'s block (its sentinel lines included) out of ``path``,
  ## keeping every other byte, and deletes the file when nothing else is
  ## left in it (a byte-order mark alone counts as nothing), unless the file
  ## was reached through a link: then it is left empty, since the link and
  ## its target are the person's and a removal would leave the link
  ## dangling.
  try:
    if not fileExists(path):
      return (crAbsent, "")
    let (writePath, links) = rcWritePathLinks(path, root)
    requireUnderRoot(root, writePath)
    var held = holdFile(writePath, path)
    held.followedLinks = links
    if removeProfileBlockHeld(held, path, tag, powerShell):
      (crRemoved, "")
    else:
      (crAbsent, "")
  except CliRegisterError as err:
    (crRefusedForeign, err.msg)
  except CatchableError as err:
    (crFailed, err.msg)

# ---------------------------------------------------------------------------
# A whole registration.
# ---------------------------------------------------------------------------

proc tagOf(reg: CliCompletionRegistration; shell: CliShell): string =
  if reg.blockTag != nil: reg.blockTag(shell)
  else: cliCompletionBlockTag(reg.program)

proc scriptOf(reg: CliCompletionRegistration; shell: CliShell): string =
  if reg.script != nil: reg.script(shell)
  else: cliCompletionScript(shell, reg.program)

proc systemTargets(reg: CliCompletionRegistration; shell: CliShell;
                   psHome = ""): seq[CliCompletionTarget] =
  ## The system-wide targets of ``shell``, every path under the test root.
  let family = if reg.windows: cpfWindows else: reg.family
  let prefix =
    if reg.prefix.len > 0: reg.prefix else: cliDefaultPrefix(family)
  if prefix.len == 0:
    return @[]
  let sysconf = if reg.sysconfDir.len > 0: reg.sysconfDir else: "/etc"
  cliSystemCompletionTargets(shell, reg.program, family,
    rooted(reg.systemRoot, prefix), psHome,
    sysconfDir = rooted(reg.systemRoot, sysconf))

proc writableDir(dir: string): bool =
  ## Whether a file can be created in ``dir`` (or, when it does not exist,
  ## its nearest existing ancestor).
  var d = dir
  while d.len > 0 and not dirExists(d):
    let parent = parentDir(d)
    if parent == d:
      break
    d = parent
  if not dirExists(d):
    return false
  when defined(windows):
    # No access(2) answers for an ACL: create a probe file, which is the
    # question being asked, and remove it.
    let probe = d / (".clispec-write-probe-" & $getCurrentProcessId())
    try:
      var f: File
      if not open(f, probe, fmWrite):
        return false
      close(f)
      removeFile(probe)
      true
    except CatchableError:
      false
  else:
    access(d.cstring, W_OK) == 0

type Wanted = object
  targets: seq[CliCompletionTarget]
  refusals: seq[tuple[path, detail: string]]

proc powerShellHomes(reg: CliCompletionRegistration):
    seq[tuple[executable, home: string]] =
  ## Each registered PowerShell with its ``$PSHOME`` ("" when it cannot be
  ## told), one entry per distinct ``$PSHOME``.
  for s in reg.shells:
    if s.shell != cshPowerShell:
      continue
    let home = cliPowerShellHome(s.executable, s.edition)
    var seen = false
    for r in result:
      if home.len > 0 and r.home == home:
        seen = true
    if not seen:
      result.add((s.executable, home))

proc wanted(reg: CliCompletionRegistration; shell: CliShell): Wanted =
  case reg.scope
  of cisUser:
    var editions: seq[CliPowerShellEdition] = @[]
    for s in reg.shells:
      if s.shell == cshPowerShell:
        editions.add(s.edition)
    for t in cliUserCompletionTargets(shell, reg.program, reg.env,
        reg.windows, reg.macos):
      if t.kind == ctkProfileBlock:
        if t.onlyWithoutLoader and reg.bashCompletionInstalled:
          continue
        if shell == cshPowerShell and t.edition notin editions:
          continue
      result.targets.add(t)
  of cisSystem:
    if shell != cshPowerShell:
      result.targets = systemTargets(reg, shell)
      return
    # One script file, then a block per PowerShell whose $PSHOME is
    # writable.
    for (exe, psHome) in powerShellHomes(reg):
      if psHome.len == 0:
        result.refusals.add((exe, "cannot tell this PowerShell's $PSHOME " &
          "(no System.Management.Automation.dll beside " & exe & ")"))
        continue
      let home = rooted(reg.systemRoot, psHome)
      var escapes = false
      try:
        requireUnderRoot(reg.systemRoot, home)
      except CliRegisterError:
        escapes = true
      if not escapes and not writableDir(home):
        result.refusals.add((cliPowerShellAllUsersProfile(home, reg.windows),
          "$PSHOME (" & psHome & ") is not writable, so its all-users " &
          "profile cannot load the script (an MSIX install, a read-only " &
          "store, or not run as an administrator); register per user " &
          "instead"))
        continue
      for t in systemTargets(reg, shell, home):
        if t.kind == ctkFile and result.targets.len > 0:
          continue
        result.targets.add(t)

proc blockFile(t: CliCompletionTarget): string =
  ## The file a block target goes in: ``t.path``, unless it does not exist
  ## and one of the files the shell reads in its place does (a login Bash
  ## reads ``~/.bash_login`` or ``~/.profile`` when there is no
  ## ``~/.bash_profile``): then the first of those, because creating
  ## ``t.path`` would make the shell stop reading it.
  if t.alternatives.len == 0 or exists(t.path):
    return t.path
  for alt in t.alternatives:
    if exists(alt):
      return alt
  t.path

proc entry(reg: CliCompletionRegistration; shell: CliShell;
           kind: CliTargetKind; path: string;
           r: tuple[outcome: CliRegisterOutcome; detail: string]):
           CliRegisterEntry =
  CliRegisterEntry(shell: shell, scope: reg.scope, target: kind, path: path,
    outcome: r.outcome, detail: r.detail)

proc cliRegisterCompletion*(reg: CliCompletionRegistration):
    seq[CliRegisterEntry] =
  ## Registers ``reg.program``'s completion for each shell of ``reg.shells``
  ## (each shell once, both PowerShells together), in ``reg.scope``. Every
  ## shell is visited even after a refusal; ``cliRegisterExitCode`` of the
  ## result is 1 when anything was refused or failed.
  var done: set[CliShell] = {}
  for s in reg.shells:
    let shell = s.shell
    if shell in done:
      continue
    done.incl(shell)
    if reg.scope == cisUser and not reg.windows:
      var registered = ""
      for p in cliSystemRegistrationPaths(shell, reg.program, reg.macos,
          reg.user, reg.systemRoot):
        try:
          if fileExists(p) and cliIsGeneratedCompletionScript(readFile(p),
              shell, reg.program):
            registered = p
            break
        except IOError, OSError:
          discard
      if registered.len > 0:
        result.add reg.entry(shell, ctkFile, registered,
          (crAlreadyRegisteredSystem, ""))
        continue
    let w = wanted(reg, shell)
    for r in w.refusals:
      result.add reg.entry(shell, ctkProfileBlock, r.path,
        (crRefusedUnwritable, r.detail))
    if w.targets.len == 0:
      continue
    let script = scriptOf(reg, shell)
    let root = if reg.scope == cisSystem: reg.systemRoot else: ""
    var fileOk = true
    for t in w.targets:
      case t.kind
      of ctkFile:
        let r = cliEnsureCompletionFile(t.path, script, shell, reg.program,
          reg.reinstall, root)
        if r.outcome.cliRegisterFailed:
          fileOk = false
        result.add reg.entry(shell, ctkFile, t.path, r)
      of ctkProfileBlock:
        if not fileOk:
          continue
        let path = blockFile(t)
        result.add reg.entry(shell, ctkProfileBlock, path,
          cliEnsureProfileBlock(path, tagOf(reg, shell),
            cliProfileBlockBody(shell, reg.program, t.script, t.runOnce),
            shell == cshPowerShell, reg.reinstall, root))

proc cliUnregisterCompletion*(reg: CliCompletionRegistration):
    seq[CliRegisterEntry] =
  ## Removes what ``cliRegisterCompletion`` writes in ``reg.scope``, for
  ## every shell (registered for or not). Files that are not clispec's
  ## script for the program are left in place. Absent targets are reported
  ## ``crAbsent``.
  let root = if reg.scope == cisSystem: reg.systemRoot else: ""
  for shell in CliShell:
    let tag = tagOf(reg, shell)
    var targets: seq[CliCompletionTarget] = @[]
    case reg.scope
    of cisUser:
      targets = cliUserCompletionTargets(shell, reg.program, reg.env,
        reg.windows, reg.macos)
    of cisSystem:
      targets = systemTargets(reg, shell)
      if shell == cshPowerShell:
        for (exe, psHome) in powerShellHomes(reg):
          if psHome.len > 0:
            for t in systemTargets(reg, shell, rooted(reg.systemRoot,
                psHome)):
              if t.kind == ctkProfileBlock:
                targets.add(t)
    for t in targets:
      case t.kind
      of ctkFile:
        result.add reg.entry(shell, ctkFile, t.path,
          cliRemoveCompletionFile(t.path, shell, reg.program, root))
      of ctkProfileBlock:
        # The block may be in any of the files the shell reads in place of
        # the target's (macOS's login file): take it out of each.
        result.add reg.entry(shell, ctkProfileBlock, t.path,
          cliRemoveProfileBlock(t.path, tag, shell == cshPowerShell, root))
        for alt in t.alternatives:
          let r = cliRemoveProfileBlock(alt, tag, shell == cshPowerShell,
            root)
          if r.outcome != crAbsent:
            result.add reg.entry(shell, ctkProfileBlock, alt, r)
