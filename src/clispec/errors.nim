## The errors a command line can produce, from one taxonomy.
##
## Every usage error a clispec parser reports is a ``CliUsageError`` whose
## ``kind`` is one ``CliErrorKind``. Each kind has exactly one wording,
## produced by ``cliErrorMessage``, and every wording names the command it is
## about (``'tool build'``), so a user can tell which command rejected the
## argument even when several share a flag. A usage error also carries the
## exit code the program should end with: the code the program declared in
## ``CliOptions.usageExitCode`` (2 unless it says otherwise, the convention of
## most Unix tools for "incorrect usage").
##
## A request for help (``--help``) is not an error; it is reported as a
## ``CliHelpRequest`` carrying the rendered help, so a program decides
## itself where to print it and how to exit. A request for the version is
## its subtype ``CliVersionRequest``. Nothing in clispec ever ends the
## process.
##
## Printing them
## =============
##
## ``cliPrintHelp(e)`` writes a help request to standard output and
## ``cliPrintError(e)`` a usage error to standard error, each deciding for
## the stream it writes to whether to style the text, in which palette, and
## (for help) how wide the page is (``clispec/styles``). Both decide with
## the build's colour configuration (``cliColorDefaults``, from the
## ``clispec_*`` defines) unless given another as their ``config``
## parameter. The ``printHelp`` and ``printError`` that ``cliProgram``
## generates for a type call them with the program's own configuration
## (its colour parameters over the defines):
##
## .. code-block:: nim
##   try:
##     let conf = Tool.load()
##     ...
##   except CliHelpRequest as e:
##     Tool.printHelp(e)    # or cliPrintHelp(e): the build's configuration
##     quit 0
##   except CliUsageError as e:
##     Tool.printError(e)   # or cliPrintError(e)
##     quit e.exitCode
##
## Under ``colors = never`` a printer renders with ``CliPlainStyle``
## (``clispec/styles``), so it compiles none of the styling code.
##
## A usage error is printed as a block (``cliErrorText``)::
##
##   error: unknown subcommand 'biuld' for 'tool'
##
##     tip: a similar subcommand exists: 'build'
##
##   Usage: tool [options] <command>
##
##   For more information, try 'tool --help'.
##
## The first line is ``msg``, the kind's one wording. An unknown subcommand's
## wording does not list the command's subcommands: the tip offers the close
## ones and the last line points at the help that lists them all (the list
## stays in the error's ``expected``). A missing subcommand's wording does
## list them (``'tool' needs a subcommand; expected one of: build, run``),
## since nothing was typed to suggest from. Both lists are the subcommands
## the command's help lists in either tier (``cliListsCommand``); where that is
## none, the missing-subcommand wording ends at ``'tool ns' needs a
## subcommand``. The tip is there when
## the error has ``suggestions``: for an unknown subcommand ``a similar
## subcommand exists: 'build'``, for an unknown flag ``a similar flag
## exists: '--jobs'`` and for a value outside a closed set ``a similar value
## exists: 'release'``; with several, ``some similar subcommands exist:
## 'build', 'bump'`` (``flags``, ``values``), closest first. ``Usage:`` is
## the usage line of the command the error is about (``usage``) and the
## last line names the command that prints its help (``helpCommand``); each
## is left out when the error does not carry it.
##
## Suggestions
## ===========
##
## The parser fills ``suggestions`` for an unknown subcommand (the names of
## the subcommands the command lists in its help, an alias that matches
## offering its command's name once), an unknown flag (the long spellings,
## as written, of the flags the command accepts and lists, ``--help`` and
## ``--version`` where they apply; compared without their leading dashes)
## and a value outside a closed value set (its values): the candidates
## within a Damerau–Levenshtein distance (``cliEditDistance``) of 2 and of
## less than half the typed word's length, closest first (declaration order
## among equals), at most three (``cliSuggest``). A ``hidden`` item and an
## ``internal`` parameter are never offered, an ``internal`` subcommand only
## inside the command that holds it. Nothing is accepted by prefix and
## nothing prompts.
##
## What a message shows of a word
## ===============================
##
## A message quotes the word it refuses as ``cliShownWord`` gives it: first
## ``cliRedactWord`` (``clispec/redact``), so the login, the query values and
## the fragment of a URL in the word are written ``***`` and a URL typed in
## the wrong place does not put its login on the terminal or in a log; then
## ``cliEscapeWord``, so each control character in it is written as an
## escape (``\e``, ``\r``, ``\n``, ``\t``, otherwise ``\xNN``) and the
## message stays on one line and carries no terminal sequence from the
## argument. Styling comes last. This holds for ``msg`` and for the printed
## block. The error object's ``spelling`` and ``value`` keep the word as
## typed, for the program; a program that prints them itself passes them
## through ``cliShownWord``. An unknown flag written with a value is
## redacted as the word it was typed as (``cliShownFlag``): the parser cuts
## it at its first ``=`` (or ``:`` under ``colonValues``), records that
## separator on the error, and a URL's login can span the cut.
##
## Retired spellings
## =================
##
## A description can declare a spelling it no longer accepts and what
## replaced it (``retired "--old", replacement = "--new"``). Such a spelling
## is still unknown: the error has the same kind (``cekUnknownFlag``, or
## ``cekUnknownSubcommand`` for a word), the same exit code, and nothing of
## it is accepted. The error then also carries the declaration that matched
## (``retired``) and its ``replacement``, the message names it after the
## command (``unknown flag '--old' for 'tool build' (a retired spelling;
## use --new)``, or ``unknown flag '--mode' for 'tool build'
## ('--mode=legacy' is a retired spelling; use --compat)`` when the
## declaration is not the spelling itself), and it has no ``suggestions``: the replacement is what
## the user meant, and an edit-distance guess beside it could only
## contradict it. A retired spelling is never itself a suggestion.

import std/strutils

import ./[redact, styles]

export redact, styles

type
  CliErrorKind* = enum
    ## The kinds of usage error. Each has one wording (``cliErrorMessage``).
    cekUnknownFlag = "unknown flag"
      ## A word that looks like a flag is no spelling of any flag the command
      ## accepts.
    cekUnknownSubcommand = "unknown subcommand"
      ## A word where a subcommand word was expected names none.
    cekMissingSubcommand = "missing subcommand"
      ## A command that runs only through one of its subcommands (it has no
      ## ``call:``) was given none.
    cekMissingValue = "missing value"
      ## A flag that needs a value was given none.
    cekInvalidValue = "invalid value"
      ## A value does not convert to the parameter's type, is outside its
      ## closed value set, or was given to a flag that takes none.
    cekUnexpectedPositional = "unexpected positional"
      ## A bare word that no positional parameter accepts.
    cekMissingRequired = "missing required parameter"
      ## A required parameter was supplied by no source; or a ``--`` that
      ## starts an ``afterSeparator`` positional declaring
      ## ``requiredAfterSeparator`` has no word after it (that positional is
      ## optional, and another source may even have given it a value; the
      ## refusal is of the bare ``--``, and ``argvIndex`` names it).
    cekSwitchFalseValue = "false value for a switch"
      ## A switch that refuses a false value (``refuseFalse``,
      ## ``switchesRefuseFalse``) was given one on the command line
      ## (``--split=false``); ``value`` is the value as written.
    cekConflictingSources = "conflicting sources"
      ## Two sources supplied different values to a parameter whose merge
      ## rule is ``errorOnConflict`` (``detail`` names both), or a combine
      ## proc rejected the values it was given (``detail`` is its message).

  CliUsageError* = object of CatchableError
    ## A command line that cannot be accepted. ``msg`` is
    ## ``cliErrorMessage`` of the other fields.
    kind*: CliErrorKind
    program*: string
      ## The program's name, as the error names it.
    commandPath*: seq[string]
      ## The subcommand words (canonical names) of the command the error is
      ## about; empty for the root command.
    argvIndex*: int
      ## The index in argv of the offending word, or -1 when the error is
      ## about something absent (a missing parameter or subcommand). One
      ## exception: a ``--`` with no word after it, refused for an
      ## ``afterSeparator`` positional that declares
      ## ``requiredAfterSeparator`` (``cekMissingRequired``), has the index of
      ## that ``--``. The same line on a ``required`` ``afterSeparator``
      ## positional is an absent parameter and has -1.
    spelling*: string
      ## The flag spelling or word the error is about (``--jobs``, ``-j``,
      ## ``frobnicate``), or the parameter's display name (``--output``,
      ## ``<target>``) for a missing one. Empty for the lone ``-`` or ``--``
      ## that ``parsing loneDashesAreFlags`` makes an unknown flag (a flag
      ## with an empty name; ``argvIndex`` locates the word).
    value*: string
      ## The rejected value (``cekInvalidValue``, ``cekSwitchFalseValue``).
      ## For ``cekUnknownFlag``, the value written with the flag
      ## (``--nope=v``, ``--nope:v`` under ``colonValues``, or the next word
      ## under ``equalsTakesNext``, ``--nope= v``), whose ``spelling`` is
      ## then the flag name alone (``--nope``); empty when none was
      ## written. The wording does not show it.
    separator*: string
      ## For ``cekUnknownFlag`` written with a value: the character the
      ## parser cut the word at, ``=``, or ``:`` under ``colonValues``;
      ## empty when the word held no value. ``cliShownFlag`` joins the
      ## spelling and the value with it to redact the word as typed.
    expected*: string
      ## What would have been accepted: ``an integer``,
      ## ``one of: red, green``, ``no value``, or for a subcommand error the
      ## list of subcommand words (which only a missing subcommand's
      ## wording shows). For a missing value, the flag's declared
      ## ``valueName`` (``path``), or empty when it declares none.
    detail*: string
      ## The sources in conflict (``cekConflictingSources``).
    source*: string
      ## Where a rejected value came from when it was not the command line
      ## (``environment variable TOOL_JOBS``, ``/etc/tool.toml:3 (layer
      ## 'system')``); empty for the command line, which ``argvIndex`` and
      ## ``spelling`` locate.
    exitCode*: int
      ## The code the program should exit with (``CliOptions.usageExitCode``).
    suggestions*: seq[string]
      ## What the user may have meant, closest first, at most three (see
      ## "Suggestions" above): subcommand names (``cekUnknownSubcommand``),
      ## flag spellings (``cekUnknownFlag``) or values
      ## (``cekInvalidValue``). Empty when nothing is close enough.
    usage*: string
      ## The usage line of the command the error is about
      ## (``tool build [options] <target>``), or empty when the error was
      ## made without its grammar.
    helpCommand*: string
      ## The command line that prints the help of the command the error is
      ## about (``tool build --help``), or empty when there is none (help is
      ## off, or the error was made without its grammar).
    color*: CliColorMode
      ## The program's ``CliOptions.color``, for ``cliPrintError``.
    colorDepth*: CliColorDepth
      ## The program's ``CliOptions.colorDepth``, for ``cliPrintError``.
    background*: CliBackground
      ## The program's ``CliOptions.background``, for ``cliPrintError``.
    retired*: string
      ## For an unknown flag or subcommand word the description declares
      ## retired, the declared spelling that matched (``--old``, or
      ## ``--mode=legacy`` when one value of a flag was retired,
      ## ``checkout``); empty otherwise.
    replacement*: string
      ## That declaration's replacement (``--new``), which the message
      ## names; empty when ``retired`` is.

  CliHelpRender* = proc (width: int; styled: bool): string {.closure,
      gcsafe, raises: [].}
    ## Renders a help request's page again for a printer: at ``width``
    ## columns when the layout leaves the width to the printer (a standard
    ## layout whose ``width`` is 0), styled in the ``portable16`` palette
    ## when ``styled`` (a classic layout only when the program set
    ## ``CliOptions.color`` to ``ccmAlways``); always plain when the parser
    ## that made it was compiled for ``colors = never``. Kept for the
    ## programs that call it; ``CliHelpStyledRender`` takes the decided
    ## style.

  CliHelpStyledRender* = proc (width: int; style: CliStyle): string {.
      closure, gcsafe, raises: [].}
    ## Renders a help request's page again for a printer, as
    ## ``CliHelpRender`` does, with ``style`` (``cliStreamStyle``,
    ## ``cliColorStyle``); a classic layout is plain unless the program set
    ## ``CliOptions.color`` to ``ccmAlways``, and every page is plain when
    ## the parser that made it was compiled for ``colors = never`` (it then
    ## holds no styling code).

  CliHelpRequest* = object of CatchableError
    ## ``--help`` (or ``-h``) was given. Not a failure: ``text`` holds the
    ## help of the command it was given to, rendered as asked (human text,
    ## or JSON for ``--help=json``), and the program prints it
    ## (``cliPrintHelp``).
    commandPath*: seq[string]
    json*: bool
    long*: bool
      ## The long page was asked for (``--help``, ``--help-all``, or the
      ## word ``help`` under ``parsing helpWord``) rather than the short one
      ## (``-h``).
    all*: bool
      ## The page lists the ``secondary`` subcommands too: ``--help-all``,
      ## or ``help --all`` under ``parsing helpWord``.
    text*: string
      ## The page, plain, at the layout's width (80 for the default
      ## layout, whose width is left to the printer): the same text
      ## wherever the program runs, for a program that captures it.
    render*: CliHelpRender
      ## Renders the page for the stream it is printed to (see
      ## ``CliHelpRender``); nil when ``text`` is printed as it is (JSON,
      ## the version text, a completion answer).
    renderStyled*: CliHelpStyledRender
      ## The same with the decided style, which ``cliPrintHelp`` calls;
      ## nil when ``render`` is (or when a library that made the request
      ## set only ``render``, which ``cliPrintHelp`` then calls).
    color*: CliColorMode
      ## The program's ``CliOptions.color``, for ``cliPrintHelp``.
    colorDepth*: CliColorDepth
      ## The program's ``CliOptions.colorDepth``, for ``cliPrintHelp``.
    background*: CliBackground
      ## The program's ``CliOptions.background``, for ``cliPrintHelp``.
    program*: string
      ## The program's name, for its ``<PROGRAM>_COLORS`` variable (empty:
      ## only ``CLISPEC_COLORS`` is read).

  CliVersionRequest* = object of CliHelpRequest
    ## ``--version`` (or, under ``parsing versionWord``, the word
    ## ``version`` where a subcommand word is expected) was given to a
    ## program that has a version text (``CliOptions.versionText``). Not a
    ## failure: ``text`` is that version text, exactly as the program gave
    ## it, and the program prints it and exits as it does for help. It is a
    ## ``CliHelpRequest``, so a program that handles help requests handles
    ## it too.

const DefaultUsageExitCode* = 2
  ## The exit code of a usage error unless the program declares another.

func cliCommandDisplay*(program: string; path: openArray[string]): string =
  ## How an error names a command: the program name and the subcommand
  ## words, quoted (``'tool build target'``).
  var words: seq[string] = @[]
  if program.len > 0:
    words.add(program)
  for word in path:
    words.add(word)
  if words.len == 0: "the root command"
  else: "'" & words.join(" ") & "'"

func cliEscapeWord*(word: string): string =
  ## ``word`` as a usage error quotes it: as typed, except that each control
  ## character in it (below ``0x20``, ``0x7F``, and the C1 range
  ## U+0080..U+009F) is written as an escape -- ``\e``, ``\r``, ``\n``,
  ## ``\t``, otherwise ``\xNN`` -- so that the message stays on one line and
  ## carries no terminal control sequence taken from the argument. The rule
  ## reads the word as UTF-8 and assumes a terminal that decodes UTF-8: a
  ## valid character is kept whatever its bytes. A byte in ``0x80 .. 0x9F``
  ## that is not part of a valid UTF-8 sequence (RFC 3629 § 4,
  ## https://www.rfc-editor.org/rfc/rfc3629#section-4: no overlong form, no
  ## surrogate, nothing above U+10FFFF) is no character at all and is escaped
  ## too, so a decoder that resynchronises on it cannot read a C1 control
  ## from it. A backslash is left as it is.
  ## Styling is applied to the escaped word, after escaping, and a URL's
  ## login is hidden before it (``cliShownWord``).
  func hex2(b: uint8): string = "\\x" & toHex(b.int, 2)
  result = newStringOfCap(word.len)
  var i = 0
  while i < word.len:
    let b = uint8(word[i])
    if b < 0x20'u8 or b == 0x7F'u8:
      result.add(case b
        of 0x1B'u8: "\\e"
        of 0x0D'u8: "\\r"
        of 0x0A'u8: "\\n"
        of 0x09'u8: "\\t"
        else: hex2(b))
      inc i
    elif b < 0x80'u8:
      result.add(word[i])
      inc i
    else:
      let n =
        if b in 0xC2'u8 .. 0xDF'u8: 2
        elif b in 0xE0'u8 .. 0xEF'u8: 3
        elif b in 0xF0'u8 .. 0xF4'u8: 4
        else: 0
      var valid = n > 0 and i + n <= word.len
      if valid:
        # RFC 3629's limits on the second byte: they rule out overlong
        # forms (E0, F0), surrogates (ED) and code points above U+10FFFF
        # (F4); every other continuation byte is 0x80 .. 0xBF.
        let second = uint8(word[i + 1])
        valid =
          case b
          of 0xE0'u8: second in 0xA0'u8 .. 0xBF'u8
          of 0xED'u8: second in 0x80'u8 .. 0x9F'u8
          of 0xF0'u8: second in 0x90'u8 .. 0xBF'u8
          of 0xF4'u8: second in 0x80'u8 .. 0x8F'u8
          else: second in 0x80'u8 .. 0xBF'u8
        for k in 2 ..< n:
          if uint8(word[i + k]) notin 0x80'u8 .. 0xBF'u8:
            valid = false
            break
      if not valid:
        # A stray byte: escaped when it is in the C1 range, kept otherwise.
        if b <= 0x9F'u8: result.add(hex2(b))
        else: result.add(word[i])
        inc i
      elif n == 2 and b == 0xC2'u8 and uint8(word[i + 1]) <= 0x9F'u8:
        # U+0080 .. U+009F, a C1 control character.
        result.add(hex2(uint8(word[i + 1])))
        inc i, 2
      else:
        result.add(word[i ..< i + n])
        inc i, n

func shownAfterRedaction(redacted: string): string =
  ## What is done to a refused word after its redaction and before it is
  ## styled: its control characters are escaped (``cliEscapeWord``). The
  ## escape comes second, because it writes a backslash, which a login
  ## without a scheme never holds: escaped first, a control character in a
  ## login would keep the login from being recognised, and shown.
  cliEscapeWord(redacted)

func cliShownWord*(word: string): string =
  ## A refused word as a message shows it (see "What a message shows of a
  ## word"): redacted (``cliRedactWord``), then ``shownAfterRedaction``.
  ## Every wording and the styling of the offending word go through it.
  shownAfterRedaction(cliRedactWord(word))

func cliShownFlag*(spelling, value: string; separator = "="): string =
  ## An unknown flag's ``spelling`` as its message shows it, given the
  ## ``value`` written with it and the ``separator`` the parser cut the
  ## word at (``=``, or ``:`` under ``colonValues``). The parser cuts the
  ## word before the error is made, so the ``@`` that ends a URL's login
  ## can land in the value, which the message does not show. The word is
  ## therefore redacted whole, as it was typed: when that hides part of the
  ## spelling, the message shows the whole word's form up to its first
  ## ``***``; otherwise the spelling as the rule shows it alone.
  let alone = cliRedactWord(spelling)
  if value.len == 0:
    return shownAfterRedaction(alone)
  let sep = if separator.len > 0: separator else: "="
  let whole = cliRedactWord(spelling & sep & value)
  if whole.startsWith(alone & sep):
    return shownAfterRedaction(alone)
  let mark = whole.find(CliRedactedMark)
  shownAfterRedaction(
    if mark >= 0: whole[0 ..< mark + CliRedactedMark.len] else: alone)

func cliRetiredNote*(spelling, retired, replacement: string): string =
  ## What an unknown spelling's message adds after the command when the
  ## spelling is retired: `` (a retired spelling; use <replacement>)``, or,
  ## when the declaration that matched is not the spelling itself (a flag
  ## retired with one value, ``--mode=legacy``, or a retired letter that
  ## starts the word), `` ('<retired>' is a retired spelling; use
  ## <replacement>)``. Empty when ``replacement`` is.
  if replacement.len == 0: ""
  elif retired.len == 0 or retired == spelling:
    " (a retired spelling; use " & replacement & ")"
  else:
    " ('" & retired & "' is a retired spelling; use " & replacement & ")"

func cliErrorMessage*(kind: CliErrorKind; program: string;
                      path: openArray[string]; spelling, value, expected,
                      detail: string; source = ""; retired = "";
                      replacement = ""; separator = ""): string =
  ## The one wording of each kind of usage error. Every wording names the
  ## command; an invalid value that did not come from the command line also
  ## names where it came from (`` (from <source>)``), and an unknown flag
  ## or subcommand word that is a retired spelling (``retired``) names its
  ## ``replacement`` (``cliRetiredNote``). The refused word and value are
  ## quoted as ``cliShownWord`` gives them.
  let command = cliCommandDisplay(program, path)
  let word = cliShownWord(spelling)
  let shownValue = cliShownWord(value)
  case kind
  of cekUnknownFlag:
    "unknown flag '" & cliShownFlag(spelling, value, separator) & "' for " &
      command &
      cliRetiredNote(spelling, retired, replacement)
  of cekUnknownSubcommand:
    # The subcommands are not listed here: the tip names the close ones
    # and the help the last line of the block points at lists them all.
    "unknown subcommand '" & word & "' for " & command &
      cliRetiredNote(spelling, retired, replacement)
  of cekMissingSubcommand:
    # Where the command's help lists none of its subcommands (all hidden,
    # or internal ones of the root) the clause is left out, not left empty.
    command & " needs a subcommand" &
      (if expected.len > 0: "; expected one of: " & expected else: "")
  of cekMissingValue:
    "flag '" & word & "' of " & command & " needs a value"
  of cekInvalidValue:
    "invalid value '" & shownValue & "' for '" & word & "' of " & command &
      (if source.len > 0: " (from " & source & ")" else: "") &
      "; expected " & expected
  of cekUnexpectedPositional:
    "unexpected argument '" & word & "' for " & command
  of cekMissingRequired:
    "missing required parameter '" & word & "' of " & command
  of cekSwitchFalseValue:
    "switch '" & word & "' of " & command & " takes no false value " &
      "(got '" & word & "=" & shownValue & "'); it is on when given and " &
      "off when omitted"
  of cekConflictingSources:
    # ``detail`` is the raiser's own text, shown as written: it is a
    # sentence, not one word, so the word rule cannot be applied to it.
    "conflicting values for '" & word & "' of " & command & ": " & detail

proc newCliUsageError*(kind: CliErrorKind; program: string;
                       path: seq[string]; argvIndex: int; spelling: string;
                       value = ""; expected = ""; detail = "";
                       exitCode = DefaultUsageExitCode;
                       source = ""; retired = "";
                       replacement = ""; separator = ""): ref CliUsageError =
  ## A usage error with its message filled in from the other fields.
  result = (ref CliUsageError)(kind: kind, program: program,
    commandPath: path, argvIndex: argvIndex, spelling: spelling,
    value: value, separator: separator, expected: expected, detail: detail,
    source: source, exitCode: exitCode, retired: retired,
    replacement: replacement)
  result.msg = cliErrorMessage(kind, program, path, spelling, value,
    expected, detail, source, retired, replacement, separator)

func cliEditDistance*(a, b: string): int =
  ## The Damerau–Levenshtein distance between ``a`` and ``b``: the fewest
  ## insertions, deletions, substitutions and transpositions of two
  ## adjacent characters that turn one into the other.
  let n = a.len
  let m = b.len
  if n == 0:
    return m
  if m == 0:
    return n
  let most = n + m
  var last: array[char, int]
    ## The last row where each character occurs in ``a``.
  var d = newSeq[seq[int]](n + 2)
  for i in 0 .. n + 1:
    d[i] = newSeq[int](m + 2)
  d[0][0] = most
  for i in 0 .. n:
    d[i + 1][0] = most
    d[i + 1][1] = i
  for j in 0 .. m:
    d[0][j + 1] = most
    d[1][j + 1] = j
  for i in 1 .. n:
    var lastCol = 0
    for j in 1 .. m:
      let i1 = last[b[j - 1]]
      let j1 = lastCol
      var cost = 1
      if a[i - 1] == b[j - 1]:
        cost = 0
        lastCol = j
      d[i + 1][j + 1] = min(min(d[i][j] + cost, d[i + 1][j] + 1),
        min(d[i][j + 1] + 1, d[i1][j1] + (i - i1 - 1) + 1 + (j - j1 - 1)))
    last[a[i - 1]] = i
  d[n + 1][m + 1]

func cliIsSimilar*(typed: string; distance: int): bool =
  ## Whether a candidate at ``distance`` from the word ``typed`` is offered:
  ## a distance of at most 2 and of less than half the word's length.
  distance <= 2 and 2 * distance < typed.len

type
  CliSuggestionCandidate* = tuple
    ## A candidate for ``cliSuggest``: the text the typed word is compared
    ## with, the text offered, and what it belongs to (two candidates with
    ## the same ``key``, a command's name and alias, offer one suggestion).
    compare, offer, key: string

func cliSuggest*(typed: string;
                 candidates: openArray[CliSuggestionCandidate]):
    seq[string] =
  ## The suggestions for ``typed``: the candidates ``cliIsSimilar`` accepts,
  ## one per ``key`` (its closest), closest first and in the given order
  ## among equals, at most three.
  var best: seq[tuple[distance, order: int, offer, key: string]] = @[]
  for k, c in candidates:
    let d = cliEditDistance(typed, c.compare)
    if not cliIsSimilar(typed, d):
      continue
    var seen = false
    for b in best.mitems:
      if b.key == c.key:
        seen = true
        if d < b.distance:
          b = (d, k, c.offer, c.key)
    if not seen:
      best.add((d, k, c.offer, c.key))
  # Insertion sort: stable, and the list is short.
  for i in 1 ..< best.len:
    var j = i
    while j > 0 and (best[j].distance, best[j].order) <
        (best[j - 1].distance, best[j - 1].order):
      swap(best[j], best[j - 1])
      dec j
  for b in best:
    if result.len == 3:
      break
    result.add(b.offer)

func suggestionNoun(kind: CliErrorKind): string =
  case kind
  of cekUnknownSubcommand: "subcommand"
  of cekUnknownFlag: "flag"
  else: "value"

func offendingWord(e: CliUsageError): string =
  ## The refused word as the message quotes it, for styling it there.
  case e.kind
  of cekInvalidValue: cliShownWord(e.value)
  of cekUnknownFlag: cliShownFlag(e.spelling, e.value, e.separator)
  else: cliShownWord(e.spelling)

template styleRenderers(S: typedesc) {.dirty.} =
  ## The error block's renderers for one style type, expanded for
  ## ``CliStyle`` and for ``CliPlainStyle`` (see ``clispec/help``): ordinary
  ## overloads, so a printer compiled for ``colors = never`` holds none of
  ## the styling helpers.

  func cliTipText*(kind: CliErrorKind; suggestions: openArray[string];
                   style: S): string =
    ## The tip after ``tip:`` (``a similar flag exists: '--jobs'``), empty
    ## when there are no suggestions; each suggestion a literal.
    if suggestions.len == 0:
      return ""
    var quoted: seq[string] = @[]
    for s in suggestions:
      quoted.add("'" & cliStyled(s, ctsLiteral, style) & "'")
    let noun = suggestionNoun(kind)
    if suggestions.len == 1:
      "a similar " & noun & " exists: " & quoted[0]
    else:
      "some similar " & noun & "s exist: " & quoted.join(", ")

  func cliErrorText*(e: ref CliUsageError; style: S): string =
    ## The block ``cliPrintError`` writes (see "Printing them" above) with
    ## ``style``: ``error:`` as the ``error`` element, the offending word as
    ## ``invalid``, ``tip:`` as ``tip``, ``Usage:`` as a heading, the usage
    ## line and the command lines as in help. Plain (``CliStyle()``) it is
    ## the same text without escape sequences. No line is broken.
    var message = e.msg
    let word = offendingWord(e[])
    if style.on and word.len > 0:
      let quoted = "'" & word & "'"
      let at = message.find(quoted)
      if at >= 0:
        message = message[0 .. at] & cliStyled(word, ctsOffending, style) &
          message[at + quoted.len - 1 .. ^1]
    var blocks = @[cliStyled("error:", ctsError, style) & " " & message]
    let tip = cliTipText(e.kind, e.suggestions, style)
    if tip.len > 0:
      blocks.add("  " & cliStyled("tip:", ctsTip, style) & " " & tip)
    if e.usage.len > 0:
      blocks.add(cliStyled("Usage:", ctsHeading, style) & " " &
        cliStyleUsage(e.usage, style))
    if e.helpCommand.len > 0:
      blocks.add("For more information, try '" &
        cliStyleUsage(e.helpCommand, style) & "'.")
    blocks.join("\n\n") & "\n"

styleRenderers(CliStyle)
styleRenderers(CliPlainStyle)

func cliTipText*(kind: CliErrorKind; suggestions: openArray[string];
                 styled = false): string =
  ## ``cliTipText`` plain, or in the ``portable16`` palette when
  ## ``styled`` (no detection).
  cliTipText(kind, suggestions, cliStyleOf(styled))

func cliErrorText*(e: ref CliUsageError; styled = false): string =
  ## ``cliErrorText`` plain, or in the ``portable16`` palette when
  ## ``styled`` (no detection: ``cliPrintError`` decides the style for its
  ## stream).
  cliErrorText(e, cliStyleOf(styled))

proc cliErrorStyle*(e: ref CliUsageError; stream = stderr;
                    config: static CliColorConfig = cliColorDefaults):
    CliStyle =
  ## The style ``cliPrintError`` renders ``e`` with on ``stream``: the
  ## program's choices ``e`` carries, decided under ``config``.
  cliStreamStyle(stream, e.color, e.colorDepth, e.background, e.program,
    config)

proc cliPrintError*(e: ref CliUsageError; stream = stderr;
                    config: static CliColorConfig = cliColorDefaults) {.
    raises: [IOError].} =
  ## Writes ``cliErrorText(e, style)`` to ``stream``, with the style
  ## decided for it (``cliErrorStyle``: whether to style, the depth, the
  ## background and the users' overrides, under ``config``).
  when config.colors == ccmNever:
    stream.write(cliErrorText(e, CliPlainStyle()))
  else:
    stream.write(cliErrorText(e, cliErrorStyle(e, stream, config)))

proc cliHelpStyle*(e: ref CliHelpRequest; stream = stdout;
                   config: static CliColorConfig = cliColorDefaults):
    CliStyle =
  ## The style ``cliPrintHelp`` renders ``e`` with on ``stream``: the
  ## program's choices ``e`` carries, decided under ``config``.
  cliStreamStyle(stream, e.color, e.colorDepth, e.background, e.program,
    config)

proc cliPrintHelp*(e: ref CliHelpRequest; stream = stdout;
                   config: static CliColorConfig = cliColorDefaults) {.
    raises: [IOError].} =
  ## Writes the page of a help request to ``stream``: rendered again
  ## (``renderStyled``) at ``cliOutputWidth(stream)`` with the style
  ## decided for it (``cliHelpStyle``, under ``config``), or ``text`` as it
  ## is when the request carries no renderer (JSON help, a version request,
  ## a completion answer). A request that carries only ``render`` (made by
  ## another library) is rendered with it, styled in the ``portable16``
  ## palette when the decided style is on.
  if e.renderStyled.isNil and e.render.isNil:
    stream.write(e.text)
  else:
    let style =
      when config.colors == ccmNever: CliStyle()
      else: cliHelpStyle(e, stream, config)
    if e.renderStyled.isNil:
      stream.write(e.render(cliOutputWidth(stream), style.on))
    else:
      stream.write(e.renderStyled(cliOutputWidth(stream), style))
