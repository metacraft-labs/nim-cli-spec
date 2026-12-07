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
##   file only when nothing is left in it. A file holding the block twice,
##   or a block without its closing line, is refused rather than guessed at.
## * **Atomic.** A file is replaced by writing a temporary file in the same
##   directory, flushing it to disk, and renaming it over the target, so a
##   reader sees the old bytes or the new ones and never a mix. The file
##   keeps its permission bits. Just before the rename the target is read
##   again; if it changed since it was read (an editor saved it), the new
##   content is computed again from what it holds now, so that edit is not
##   lost (an edit saved in the instant between that read and the rename
##   still is). The temporary file gets the target's permission bits before
##   any byte is written to it, so a private rc file's text is never
##   readable by others, even briefly.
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

when defined(windows):
  import std/[winlean, widestrs]
else:
  import std/posix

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
# Writing a file atomically.
# ---------------------------------------------------------------------------

proc flushToDisk(f: File) =
  ## Flushes ``f`` from the process and from the operating system's cache.
  flushFile(f)
  when defined(windows):
    if flushFileBuffers(getOsFileHandle(f)) == 0:
      raiseOSError(osLastError())
  else:
    if fsync(getOsFileHandle(f)) != 0:
      raiseOSError(osLastError())

proc syncDir(dir: string) =
  ## POSIX: flushes ``dir``'s entries, so a rename survives a crash. Best
  ## effort: some file systems refuse to open a directory for it.
  when not defined(windows):
    let fd = posix.open(dir.cstring, O_RDONLY)
    if fd >= 0:
      discard fsync(fd)
      discard posix.close(fd)

var tempCounter = 0

proc readOrEmpty(path: string): string =
  if fileExists(path): readFile(path) else: ""

proc replaceAtomically(path, content: string; prior: string;
                       recompute: proc (current: string): string = nil;
                       mode: set[FilePermission] = {}) =
  ## Replaces (or creates) ``path`` with ``content`` through a temporary
  ## file in its directory and a rename. ``prior`` is what ``path`` held
  ## (or "") when ``content`` was computed; if it holds something else just
  ## before the rename and ``recompute`` is given, the content is computed
  ## again from what it holds now and the write retried (a few times);
  ## without ``recompute`` the write goes ahead. An existing file's
  ## permission bits are kept; a new one gets ``mode`` (when not empty).
  let dir = parentDir(path)
  createDir(dir)
  var content = content
  var prior = prior
  for attempt in 0 ..< 5:
    inc tempCounter
    let tmp = dir / ("." & extractFilename(path) & ".clispec-" &
      $getCurrentProcessId() & "-" & $tempCounter & ".tmp")
    try:
      var f: File
      if not open(f, tmp, fmWrite):
        raise newException(IOError, "cannot create " & tmp)
      try:
        # The mode first, while the file is still empty: created from the
        # umask, it may be readable by others, and a private rc file's text
        # must not be, not even until the rename.
        when not defined(windows):
          if fileExists(path):
            setFilePermissions(tmp, getFilePermissions(path))
          elif mode != {}:
            setFilePermissions(tmp, mode)
        f.write(content)
        flushToDisk(f)
      finally:
        close(f)
      let now = readOrEmpty(path)
      if now != prior and recompute != nil and attempt < 4:
        # Changed under us: start again from what it holds now.
        removeFile(tmp)
        prior = now
        content = recompute(now)
        if content == now:
          return
        continue
      moveFile(tmp, path)
      syncDir(dir)
      return
    except CatchableError:
      try:
        if fileExists(tmp): removeFile(tmp)
      except CatchableError:
        discard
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

proc rcWritePath(path: string; root = ""): string =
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
      target = expandSymlink(link)
      if not target.isAbsolute:
        target = parentDir(link) / target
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
    try:
      target = expandFilename(target)
    except OSError:
      discard
    if storeOwned(target):
      raise newException(CliRegisterError, path &
        " is a symlink into the Nix store (" & target & "), " &
        managedElsewhere & "; add the block to that configuration instead")
    if not writableFile(target):
      raise newException(CliRegisterError, path &
        " is a symlink to a read-only file (" & target & "); add the " &
        "block to the file it is generated from instead")
    return target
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
  path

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
    if fileExists(writePath):
      let existing = readFile(writePath)
      if existing == content and not reinstall:
        return (crUnchanged, "")
      if not cliIsGeneratedCompletionScript(existing, shell, program):
        return (crRefusedForeign, "it is not a " & program &
          " completion script generated by clispec; remove or move it " &
          "and run this again")
    replaceAtomically(writePath, content, readOrEmpty(writePath),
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
    if symlinkExists(path) or
        not cliIsGeneratedCompletionScript(readFile(path), shell, program):
      return (crKeptForeign, "it is not a " & program &
        " completion script generated by clispec")
    removeFile(path)
    syncDir(parentDir(path))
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
    let isNew = not fileExists(writePath)
    proc compute(current: string): string =
      if powerShell:
        let (enc, text) =
          if current.len == 0: (teUtf8Bom, "") else: decodeProfile(current)
        let next = withBlock(text, tag, body, path)
        if next == text and not reinstall: current
        else: encodeProfile(enc, next)
      else:
        withBlock(current, tag, body, path)
    let prior = readOrEmpty(writePath)
    let current =
      if powerShell and prior.len > 0: decodeProfile(prior).text else: prior
    let found = blockBody(current, tag, path)
    if found.found and not reinstall and
        found.body.strip(leading = false, chars = {'\n'}) ==
          body.replace("\r\n", "\n").strip(leading = false, chars = {'\n'}):
      return (crUnchanged, "")
    let next = compute(prior)
    if next != prior or isNew:
      replaceAtomically(writePath, next, prior, compute,
        mode = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead})
    (crInstalled, "")
  except CliRegisterError as err:
    (crRefusedForeign, err.msg)
  except CatchableError as err:
    (crFailed, err.msg)

proc cliRemoveProfileBlock*(path, tag: string; powerShell = false;
                            root = ""): tuple[outcome: CliRegisterOutcome;
                                              detail: string] =
  ## Takes ``tag``'s block (its sentinel lines included) out of ``path``,
  ## keeping every other byte, and deletes the file when nothing else is
  ## left in it (a byte-order mark alone counts as nothing).
  try:
    if not fileExists(path):
      return (crAbsent, "")
    let writePath = rcWritePath(path, root)
    requireUnderRoot(root, writePath)
    let prior = readFile(writePath)
    let (enc, text) =
      if powerShell: decodeProfile(prior) else: (teAscii, prior)
    if not blockBody(text, tag, path).found:
      return (crAbsent, "")
    proc compute(current: string): string =
      if powerShell:
        let (e, t) = decodeProfile(current)
        let rest = withoutBlock(t, tag, path)
        if rest.len == 0: "" else: encodeProfile(e, rest)
      else:
        withoutBlock(current, tag, path)
    let rest = withoutBlock(text, tag, path)
    if rest.len == 0:
      removeFile(writePath)
      syncDir(parentDir(writePath))
    else:
      let next = if powerShell: encodeProfile(enc, rest) else: rest
      replaceAtomically(writePath, next, prior, compute)
      # A concurrent edit that left nothing else: the file goes.
      if readOrEmpty(writePath).len == 0:
        removeFile(writePath)
    (crRemoved, "")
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
