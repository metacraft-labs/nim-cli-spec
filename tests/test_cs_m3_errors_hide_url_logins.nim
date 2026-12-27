## test_cs_m3_errors_hide_url_logins: a usage error that quotes a word
## holding a URL shows it without the URL's login, query values or
## fragment, and quotes every other word as typed.
##
## Terminals, CI logs and support transcripts keep what a program prints. A
## URL typed in the wrong place (without the option it belongs to, say)
## would otherwise be quoted whole, login included, by the error that
## refuses it. The rule (``clispec/redact``; README, "Errors") writes the
## login, each query value and the fragment as ``***`` and keeps the
## scheme, host, port, path and query names, so the user still recognises
## the word.
##
## Every login, password and token here is made up, on ``example.com`` or
## ``example.invalid``. The checks:
##
## 1. The word table, through a real wording. Each word is refused as an
##    extra argument of a real description and is quoted exactly as the
##    table says. None of its secret parts appears in the message, the plain
##    block, the styled block or the tip, and the styled block styles the
##    word where the message quotes it. Ordinary words with a colon
##    (``suite::name``, ``key:value``, ``C:\dir\file``, ``pkg:tool``,
##    ``12:30``), an e-mail address and a URL without a login are quoted as
##    typed. The error's ``spelling`` keeps the word as typed, for the
##    program.
## 2. Every wording that quotes a refused word: unknown subcommand and
##    unexpected argument, both also on the help path (``helpText``); an
##    invalid value of a type and of a closed set; an odd unknown flag, also
##    one the parser cuts at an ``=`` or ``:`` inside the URL's login.
## 3. The exported ``cliRedactWord`` gives the table's forms. It is reached
##    through ``when compiles``, so this module also builds against a
##    clispec without it, and then fails here instead of not building.
## 4. The configuration check's messages: a string value of the wrong type,
##    a wrong schema and an unknown key.
## 5. A real program, built with the compiler that built this test, is run
##    with the words. Neither its standard output nor its standard error
##    holds a secret part, and standard error holds the error block with
##    the hidden form, so an output that came out empty does not pass.
##
## Nothing is mocked: the parser, the printers, the configuration check and
## the program are the real ones.

import std/[os, osproc, streams, strutils, tempfiles, unittest]

import clispec

cliProgram(Tu, "tu"):
  subcmd "clone":
    flag depth is int
    flag mode is string, values = ["full", "shallow"]
    pos repo is string

# A description whose flags also take a value after ':' (colonValues).
cliProgram(Tk, "tk"):
  parsing colonValues
  flag depth is int

cliProgram(Tc, "tc"):
  configSchema "tc.config.v1"
  convention file = snakeCase
  flag poolSize is int, default = 4

const tcTable = cliConfigTableOf(Tc.cliGrammar)

type
  Word = object
    typed: string
      ## The word as typed.
    shown: string
      ## The word as an error quotes it.
    secrets: seq[string]
      ## The parts that must appear in no output.

func hidden(typed, shown: string; secrets: varargs[string]): Word =
  Word(typed: typed, shown: shown, secrets: @secrets)

func asTyped(typed: string): Word = Word(typed: typed, shown: typed)

# The made-up URLs with a login are written as two literals joined at the
# '@', so that no line of this file has the shape of a URL with credentials:
# secret scanners that read source files line by line would otherwise flag
# these test values. The words the tests use are the joined strings.
let words = @[
  # A login with and without a password.
  hidden("https://alice:s3cretpw" &
      "@example.com/repo.git",
    "https://***@example.com/repo.git", "alice", "s3cretpw"),
  hidden("https://alice@example.com/repo.git",
    "https://***@example.com/repo.git", "alice"),
  # Percent-encoded characters, and an '@' inside the password.
  hidden("https://al%40ice:p%23ss%2Fw" &
      "@example.com/x",
    "https://***@example.com/x", "al%40ice", "p%23ss%2Fw", "%40", "%23"),
  hidden("https://alice:p" &
      "@ssw0rd@example.com/x",
    "https://***@example.com/x", "alice", "p@ssw0rd", "ssw0rd"),
  # Several query values; a name without a value; an empty value; ';'.
  hidden("https://example.com/api?sig=t0ken&user=b0b&flag",
    "https://example.com/api?sig=***&user=***&flag", "t0ken", "b0b"),
  hidden("https://example.com/api?debug&key=v4lue1;sig=v4lue2&empty=",
    "https://example.com/api?debug&key=***;sig=***&empty=", "v4lue1",
    "v4lue2"),
  # A query item without '=' that holds '@' or ':' is hidden whole.
  hidden("https://example.com/api?mail=a@example.org&alice:s3cret",
    "https://example.com/api?mail=***&***", "a@example.org", "s3cret"),
  # A URL inside a longer word; an upper-case scheme.
  hidden("name=https://alice:s3cretpw" &
      "@example.invalid/x",
    "name=https://***@example.invalid/x", "alice", "s3cretpw"),
  hidden("HTTPS://ALICE:S3CRETPW" &
      "@EXAMPLE.COM/X",
    "HTTPS://***@EXAMPLE.COM/X", "ALICE", "S3CRETPW"),
  # The scp form: its user is the login.
  hidden("alice@example.com:org/repo.git", "***@example.com:org/repo.git",
    "alice"),
  hidden("url=alice@example.com:org/repo.git",
    "url=***@example.com:org/repo.git", "alice"),
  # A '?' or a '#' in the password, and a login with no '@' at all.
  hidden("https://alice:p?ss" &
      "@example.com/x", "https://***@example.com/x",
    "alice", "p?ss"),
  hidden("https://alice:p#ss" &
      "@example.com/x", "https://***@example.com/x",
    "alice", "p#ss"),
  hidden("https://alice:s3cretpw", "https://***", "alice", "s3cretpw"),
  # An IPv6 host with a port, without and with a login.
  hidden("https://[2001:db8::1]:8443/p?k=v4lue",
    "https://[2001:db8::1]:8443/p?k=***", "v4lue"),
  hidden("https://alice:s3cretpw" &
      "@[2001:db8::1]:8443/p",
    "https://***@[2001:db8::1]:8443/p", "alice", "s3cretpw"),
  # A port, and an '@' that only a query value holds.
  hidden("https://example.com:8080/p?mail=a@example.org",
    "https://example.com:8080/p?mail=***", "a@example.org"),
  # Two URLs in one word: read as one, so the first host goes too.
  hidden("a=https://u1x:pw1x" & "@one.example.com/x," &
      "b=https://u2x:pw2x" & "@two.example.com/y",
    "a=https://***@two.example.com/y", "u1x", "pw1x", "u2x", "pw2x"),
  # A fragment.
  hidden("https://example.com/cb#access_token=t0ken",
    "https://example.com/cb#***", "t0ken"),
  # Odd or broken URLs: the safe side hides more.
  hidden("https:/alice:s3cretpw@example.com", "https:/***@example.com",
    "alice", "s3cretpw"),
  hidden("https://[2001:db8::1/x?u=s3cret", "https://***", "s3cret"),
  hidden("https://alice:s3cretpw" &
      "@", "https://***@", "alice", "s3cretpw"),
  hidden("ftp://example.com:/x?u=s3cret", "ftp://***", "s3cret"),
  # The scp form with an absolute path or an IPv4 host: the host is not
  # read as a scheme.
  hidden("alice@example.com:/srv/repo.git", "***@example.com:/srv/repo.git",
    "alice"),
  hidden("alice@10.0.0.1:/etc", "***@10.0.0.1:/etc", "alice"),
  # Logins without a scheme.
  hidden("alice:s3cretpw@host.example.com:/path",
    "***@host.example.com:/path", "alice", "s3cretpw"),
  hidden("alice:s3cretpw@proxy.example.com:3128",
    "***@proxy.example.com:3128", "alice", "s3cretpw"),
  hidden("alice:s3cretpw@tcp(db.example.com:3306)/app",
    "***@tcp(db.example.com:3306)/app", "alice", "s3cretpw"),
  hidden("https:alice:s3cretpw@example.com", "***@example.com", "alice",
    "s3cretpw"),
  # A '?' or '#' after a password of digits, and a '?' in the user.
  hidden("https://alice:1234#abcd" &
      "@example.com/x",
    "https://***@example.com/x", "alice", "1234#abcd"),
  hidden("https://alice:12?x" &
      "@example.com/", "https://***@example.com/",
    "alice", "12?x"),
  hidden("https://ali?ce@example.com", "https://***@example.com", "ali?ce"),
  # A package pinned to a URL (pip, uv, yarn): the scheme after the '@'.
  hidden("pkg@git+https://alice:t0ken" & "@github.com/org/repo.git",
    "pkg@git+https://***@github.com/org/repo.git", "alice", "t0ken"),
  hidden("foo@https://alice:t0ken" & "@example.com/x.tgz",
    "foo@https://***@example.com/x.tgz", "alice", "t0ken"),
  # A password with '=' (base64), and a host with only a port.
  hidden("alice:dGVzdA==@proxy.example.com:3128",
    "***@proxy.example.com:3128", "alice", "dGVzdA=="),
  hidden("alice:pa=ss@proxy.example.com:3128", "***@proxy.example.com:3128",
    "alice", "pa=ss"),
  hidden("alice:s3cretpw@db:5432", "***@db:5432", "alice", "s3cretpw"),
  hidden("alice:s3cretpw@10.0.0.1", "***@10.0.0.1", "alice", "s3cretpw"),
  hidden("https://alice:pa/ss" & "@example.com/x",
    "https://***@example.com/x", "alice", "pa/ss"),
  # Ordinary words, quoted as typed.
  asTyped("frobnicate"),
  asTyped("alice@example.com"),
  asTyped("suite::name"),
  asTyped("key:value"),
  asTyped("C:\\dir\\file"),
  asTyped("C:/dir/file"),
  asTyped("pkg:tool"),
  asTyped("12:30"),
  asTyped("https://example.com/repo.git"),
  asTyped("https://example.com:8080/p"),
  # An '@' that starts a path segment is not a login.
  asTyped("https://registry.npmjs.org/@scope/pkg"),
  asTyped("https://example.com/@alice/post"),
  # Words of build and package tools.
  asTyped("hdf5@1.10:1.12"),
  asTyped("python@3.11:"),
  asTyped("nginx@sha256:abcd"),
  asTyped("foo@npm:bar@1"),
  asTyped("nixpkgs#hello"),
  asTyped("github:org/repo"),
  asTyped("github:org/repo?dir=x"),
  asTyped("registry:5000/img:tag"),
  asTyped("file:///p"),
  asTyped("@repo//pkg:target"),
  asTyped("12:30-13:00"),
  # Versions and image digests after a colon form, and an '@' in the path
  # of a plain host (a package on a CDN).
  asTyped("npm:chalk@5.3.0"),
  asTyped("npm:chalk@5.x"),
  asTyped("npm:@types/node"),
  asTyped("jsr:@std/path"),
  # A drive letter after the separator is a path.
  asTyped("file:///C:/work/proj"),
  asTyped("jsr:@std/path@^1.0"),
  asTyped("nginx:1.25@sha256:" & repeat("ab", 32)),
  asTyped("https://cdn.example.com/npm/react@18.3.1/umd/react.js"),
  asTyped("https://unpkg.example.com/lodash@4.17.21"),
  asTyped("https://example.com/u/alice@example.org"),
]

proc refused(argv: seq[string]): ref CliUsageError =
  ## The usage error ``argv`` produces, or nil.
  try:
    discard Tu.load(argv)
  except CliUsageError as e:
    return e
  except CliHelpRequest:
    discard
  nil

proc refusedByHelp(path: seq[string]): ref CliUsageError =
  ## The usage error the help of the command at ``path`` raises, or nil.
  try:
    discard Tu.helpText(path)
  except CliUsageError as e:
    return e
  nil

func leaks(text: string; secrets: openArray[string]): seq[string] =
  ## The secret parts ``text`` holds.
  for s in secrets:
    if s in text:
      result.add(s)

proc outputs(e: ref CliUsageError): seq[string] =
  ## Every text clispec makes of ``e`` for a person to read.
  @[e.msg, cliErrorText(e), cliErrorText(e, styled = true),
    cliTipText(e.kind, e.suggestions)]

const
  url = "https://alice:s3cretpw" &
      "@example.invalid/r?sig=t0ken"
  urlShown = "https://***@example.invalid/r?sig=***"
  urlSecrets = ["alice", "s3cretpw", "t0ken"]
  flagWord = "--https://alice:s3cretpw" &
      "@example.invalid/r"
  flagShown = "--https://***@example.invalid/r"
  flagEqWord = "--https://t0kenusr=@example.invalid/r"
    ## Cut by the parser at its '=', so the login's '@' is in the value.
  flagEqShown = "--https://***"

const
  testsDir = currentSourcePath().parentDir()
  srcDir = testsDir.parentDir() / "src"
  programSource = """
import std/os
import clispec

cliProgram(Tu, "tu"):
  subcmd "clone":
    flag depth is int
    flag mode is string, values = ["full", "shallow"]
    pos repo is string

proc main(): int =
  let args = commandLineParams()
  try:
    if args.len > 0 and args[0] == "@@help":
      discard Tu.helpText(args[1 .. ^1])
    else:
      discard Tu.load(args)
  except CliHelpRequest as e:
    Tu.printHelp(e)
    return 0
  except CliUsageError as e:
    Tu.printError(e)
    return e.exitCode
  echo "parsed"
  0

quit main()
"""

proc compilerExe(): string =
  result = getCurrentCompilerExe()
  if not fileExists(result):
    result = findExe("nim")

suite "test_cs_m3_errors_hide_url_logins":

  test "each word is quoted as the rule shows it":
    for word in words:
      checkpoint(word.typed)
      let e = refused(@["clone", "app", word.typed])
      require not e.isNil
      check e.kind == cekUnexpectedPositional
      check e.msg == "unexpected argument '" & word.shown & "' for 'tu clone'"
      check e.spelling == word.typed
      for text in outputs(e):
        check leaks(text, word.secrets).len == 0
      check cliStyled(word.shown, ctsOffending, cliStyleOf(true)) in
        cliErrorText(e, styled = true)

  test "every wording that quotes a word hides the login":
    let cases = [
      (refused(@[url]), cekUnknownSubcommand,
        "unknown subcommand '" & urlShown & "' for 'tu'"),
      (refused(@["clone", "app", url]), cekUnexpectedPositional,
        "unexpected argument '" & urlShown & "' for 'tu clone'"),
      (refusedByHelp(@[url]), cekUnknownSubcommand,
        "unknown subcommand '" & urlShown & "' for 'tu'"),
      (refusedByHelp(@["clone", url]), cekUnexpectedPositional,
        "unexpected argument '" & urlShown & "' for 'tu clone'"),
      (refused(@["clone", "--depth", url, "app"]), cekInvalidValue,
        "invalid value '" & urlShown & "' for '--depth' of 'tu clone'; " &
        "expected an integer"),
      (refused(@["clone", "--mode=" & url, "app"]), cekInvalidValue,
        "invalid value '" & urlShown & "' for '--mode' of 'tu clone'; " &
        "expected one of: full, shallow"),
      (refused(@["clone", flagWord, "app"]), cekUnknownFlag,
        "unknown flag '" & flagShown & "' for 'tu clone'"),
      (refused(@["clone", flagEqWord, "app"]), cekUnknownFlag,
        "unknown flag '" & flagEqShown & "' for 'tu clone'"),
    ]
    for (e, kind, message) in cases:
      checkpoint(message)
      require not e.isNil
      check e.kind == kind
      check e.msg == message
      for text in outputs(e):
        check leaks(text, @urlSecrets & "t0kenusr").len == 0
      # The fields keep the word as typed, for the program.
      let raw = if kind == cekInvalidValue: e.value
                else: e.spelling & "=" & e.value
      check "s3cretpw" in raw or "t0kenusr" in raw

  test "an unknown flag keeps its name unless its login spans the cut":
    # Cut at '=': the value holds the '@'; the flag's name is still shown.
    for (word, shown) in [("--emial=alice@example.com", "--emial"),
        ("--remot=git@github.com:org/repo.git", "--remot"),
        ("--file=@payload.json", "--file"),
        ("--image=nginx@sha256:abcd", "--image")]:
      checkpoint(word)
      let e = refused(@["clone", word, "app"])
      require not e.isNil
      check e.kind == cekUnknownFlag
      check e.msg == "unknown flag '" & shown & "' for 'tu clone'"
      # The field is new; this module also builds without it (and then
      # fails on the messages above).
      when compiles(e.separator):
        check e.separator == "="
    # Cut at ':' under colonValues, inside a login: the whole word is hidden.
    var e: ref CliUsageError = nil
    try:
      discard Tk.load(@["--alice:s3cretpw" & "@host.example.com"])
    except CliUsageError as x:
      e = x
    require not e.isNil
    check e.kind == cekUnknownFlag
    when compiles(e.separator):
      check e.separator == ":"
    check e.msg == "unknown flag '***' for 'tk'"
    for text in outputs(e):
      check leaks(text, ["alice", "s3cretpw"]).len == 0

  test "cliRedactWord is exported and gives the same forms":
    when compiles(cliRedactWord("")):
      for word in words:
        checkpoint(word.typed)
        check cliRedactWord(word.typed) == word.shown
      check CliRedactedMark == "***"
      # An unknown flag is redacted as the word it was typed as: joined by
      # the separator the parser cut it at, and by no other.
      check cliShownFlag("--alice", "s3cret@host.example.com", ":") == "***"
      check cliShownFlag("--emial", "alice@example.com") == "--emial"
    else:
      checkpoint("clispec exports no cliRedactWord")
      check false

  test "the configuration check shows a string value redacted":
    let value = CliConfigValue(kind: ccvString, text: url)
    let wrong = cliCheckEntry(tcTable, ["pool_size"], value)
    check wrong.kind == cikWrongType
    let wrongText = cliConfigIssueText(wrong)
    checkpoint(wrongText)
    check "pool_size" in wrongText
    check "\"" & urlShown & "\"" in wrongText
    check leaks(wrongText, urlSecrets).len == 0
    check leaks(cliConfigIssueMessage(wrong, "tc.toml"), urlSecrets).len == 0
    let doc = CliConfigDocument(entries: @[
      CliConfigEntry(key: @["schema"], value: value, line: 1)])
    let issues = cliValidateDocument(tcTable, doc)
    require issues.len > 0
    check issues[0].kind == cikWrongSchema
    let schemaText = cliConfigIssueText(issues[0])
    checkpoint(schemaText)
    check "declares schema \"" & urlShown & "\"" in schemaText
    check leaks(schemaText, urlSecrets).len == 0
    # A key is shown the same way.
    let unknown = cliCheckEntry(tcTable, [url], CliConfigValue(kind: ccvInteger,
      text: "1"))
    check unknown.kind == cikUnknownKey
    let keyText = cliConfigIssueText(unknown)
    checkpoint(keyText)
    check keyText == "unknown key '\"" & urlShown & "\"'"
    check leaks(keyText, urlSecrets).len == 0
    # The key is redacted before the quoting escapes it, so a login with a
    # character the quoting escapes is still hidden.
    let escapedKey = cliCheckEntry(tcTable, ["alice:p\xC3\xA4ss" &
      "@proxy.example.com"], CliConfigValue(kind: ccvInteger, text: "1"))
    checkpoint(cliConfigIssueText(escapedKey))
    check "***@proxy.example.com" in cliConfigIssueText(escapedKey)
    check "alice" notin cliConfigIssueText(escapedKey)

  test "a real program prints no secret part on standard output or error":
    let dir = createTempDir("clispec_url_", "")
    defer: removeDir(dir)
    let source = dir / "tu_prog.nim"
    let exe = dir / "tu_prog".addFileExt(ExeExt)
    writeFile(source, programSource)
    let compiled = execCmdEx(quoteShellCommand(@[compilerExe(), "c",
      "--hints:off", "--skipParentCfg", "--skipUserCfg", "--path:" & srcDir,
      "--nimcache:" & (dir / "cache"), "-o:" & exe, source]))
    checkpoint(compiled.output)
    require compiled.exitCode == 0
    var runs: seq[tuple[args, secrets: seq[string], shown: string]] = @[]
    for word in words:
      if word.secrets.len > 0:
        runs.add((@["clone", "app", word.typed], word.secrets, word.shown))
    runs.add((@[url], @urlSecrets, urlShown))
    runs.add((@["@@help", "clone", url], @urlSecrets, urlShown))
    runs.add((@["clone", "--depth", url, "app"], @urlSecrets, urlShown))
    runs.add((@["clone", flagWord, "app"], @urlSecrets, flagShown))
    runs.add((@["clone", flagEqWord, "app"], @["t0kenusr"], flagEqShown))
    for run in runs:
      checkpoint(run.args.join(" "))
      let p = startProcess(exe, args = run.args, options = {})
      let code = p.waitForExit()
      let output = p.outputStream.readAll()
      let errors = p.errorStream.readAll()
      p.close()
      check code == 2
      check output.len == 0
      # Styling (a forced colour in the environment) does not decide it:
      # the text is compared without its escape sequences, and the secrets
      # are looked for in the raw bytes.
      let plain = cliStripStyles(errors)
      check "error: " in plain
      check run.shown in plain
      check leaks(errors, run.secrets).len == 0
      check leaks(plain, run.secrets).len == 0
      check leaks(output, run.secrets).len == 0
