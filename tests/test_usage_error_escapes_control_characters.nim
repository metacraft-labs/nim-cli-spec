## test_usage_error_escapes_control_characters: a usage error quotes the word
## it refuses as typed, except that each control character in it (below
## 0x20, 0x7F and the C1 range) is written as an escape (``\e``, ``\r``,
## ``\n``, ``\t``, otherwise ``\xNN``), so the message stays on one line and
## carries no terminal control sequence taken from the argument; styling is
## applied after escaping.
##
## Each case drives the generated parser of a real description with a real
## argv and renders the error the way ``cliPrintError`` does, plain and
## styled. The control case (``--jbos``) is quoted exactly as typed, so the
## escaping changes nothing for ordinary words. One case holds a login and
## control characters in one word: the login is hidden first, then the rest
## is escaped, then styled (``clispec/redact`` gives the redaction).

import std/[strutils, unittest]

import clispec

cliProgram(Ex, "ex"):
  flag jobs is int, short = 'j'
  pos target is string

func controlChars(s: string): seq[char] =
  ## The control characters in ``s`` other than the line feeds that
  ## separate the blocks of an error text, and the C1 code points in it.
  for i, c in s:
    if (c < ' ' and c != '\n') or c == '\x7F':
      result.add(c)
    elif c == '\xC2' and i + 1 < s.len and s[i + 1] in {'\x80' .. '\x9F'}:
      result.add(s[i + 1])

proc refused(argv: seq[string]): ref CliUsageError =
  try:
    discard Ex.load(argv)
  except CliUsageError as e:
    return e
  checkpoint "no usage error for " & $argv
  fail()
  nil

proc firstLine(s: string): string = s.splitLines()[0]

suite "a usage error escapes the control characters of the word it refuses":
  test "an escape sequence and a carriage return are escaped":
    let e = refused(@["--x\e[2J\rforged"])
    check e.spelling == "--x\e[2J\rforged"   # the raw word stays in the object
    for styled in [false, true]:
      let text = cliErrorText(e, styled)
      let plain = cliErrorText(e, CliPlainStyle())
      check controlChars(plain).len == 0
      check firstLine(plain).contains("'--x\\e[2J\\rforged'")
      # Styled, the only escape sequences are the style's own: the word's
      # ESC byte is gone, written as the two characters \e.
      check not text.contains("\e[2J")
      check text.contains("\\e[2J\\rforged")
      # The styled span is the escaped word: styling comes after escaping.
      check text.contains("'" & cliStyled("--x\\e[2J\\rforged", ctsOffending,
                                          cliStyleOf(styled)) & "'")

  test "a line feed does not start a forged line":
    let e = refused(@["--x\nerror: forged line"])
    let text = cliErrorText(e, CliPlainStyle())
    check controlChars(text).len == 0
    check firstLine(text).contains("--x")
    check firstLine(text).contains("forged")
    for line in text.splitLines()[1 .. ^1]:
      check not line.startsWith("error: forged")

  test "tab, other C0, DEL and a C1 character are escaped":
    let e = refused(@["--a\tb\x01c\x7Fd\xC2\x9Be"])
    let text = cliErrorText(e, CliPlainStyle())
    check controlChars(text).len == 0
    check firstLine(text).contains("'--a\\tb\\x01c\\x7Fd\\x9Be'")

  test "a stray C1-range byte is escaped, other bytes kept as typed":
    let e = refused(@["build", "t\x9Bx\xFFy"])
    let text = cliErrorText(e, CliPlainStyle())
    check firstLine(text).contains("t\\x9Bx\xFFy")

  test "an invalid value is escaped too":
    let e = refused(@["--jobs=1\e]0;title\a", "t"])
    let text = cliErrorText(e, CliPlainStyle())
    check controlChars(text).len == 0
    check firstLine(text).contains("'1\\e]0;title\\x07'")

  test "control: an ordinary unknown flag is quoted as typed":
    let e = refused(@["--jbos"])
    let text = cliErrorText(e, CliPlainStyle())
    check controlChars(text).len == 0
    check firstLine(text) == "error: unknown flag '--jbos' for 'ex'"

  test "C1-range bytes of an invalid UTF-8 sequence are escaped":
    # cliEscapeWord is reached through 'when compiles', so this module also
    # builds without it, and then fails here at run time.
    when compiles(cliEscapeWord("")):
      # An overlong ESC, a surrogate and a code point above U+10FFFF are no
      # valid UTF-8 (RFC 3629): their lead byte is kept, and each byte of
      # theirs in 0x80 .. 0x9F is escaped. So is the 0x80 of a sequence cut
      # at the end of the word, and the one after an F5 lead byte.
      check cliEscapeWord("a\xE0\x80\x9Bb") == "a\xE0\\x80\\x9Bb"
      check cliEscapeWord("a\xED\xA0\x80b") == "a\xED\xA0\\x80b"
      check cliEscapeWord("a\xF4\x90\x80\x9Bb") == "a\xF4\\x90\\x80\\x9Bb"
      check cliEscapeWord("a\xE2\x80") == "a\xE2\\x80"
      check cliEscapeWord("a\xF5\x80") == "a\xF5\\x80"
      # A valid character keeps its bytes, 0x80 .. 0x9F ones included
      # (U+201B is E2 80 9B): the rule assumes a terminal that decodes UTF-8.
      check cliEscapeWord("\xE2\x80\x9B[2J") == "\xE2\x80\x9B[2J"
    else:
      checkpoint("clispec exports no cliEscapeWord")
      check false

  test "an unknown flag written with a value is escaped":
    # The spelling is shown through cliShownFlag, which compares the
    # redacted forms and then escapes the one it shows.
    let e = refused(@["--x\e[2J=v"])
    require not e.isNil
    check e.kind == cekUnknownFlag
    let text = cliErrorText(e, CliPlainStyle())
    check firstLine(text) == "error: unknown flag '--x\\e[2J' for 'ex'"
    check controlChars(text).len == 0

  test "cliEscapeWord leaves printable text, UTF-8 and backslashes alone":
    when compiles(cliEscapeWord("")):
      check cliEscapeWord("naïve ☃ a\\b") == "naïve ☃ a\\b"
      check cliEscapeWord("") == ""
    else:
      checkpoint("clispec exports no cliEscapeWord")
      check false

  test "a login is hidden first, then the rest is escaped, then styled":
    # Escaping first would write the login's \x01 as a backslash sequence,
    # which the rule for a login without a scheme refuses, and the password
    # would be shown: the order is redaction, escape, styling.
    let typed = "alice\x01:s3cret" & "@proxy.example.com/\e[2Jx"
    let shown = "***@proxy.example.com/\\e[2Jx"
    let e = refused(@["t", typed])
    check e.kind == cekUnexpectedPositional
    check e.spelling == typed   # the raw word stays in the object
    check cliShownWord(typed) == shown
    for styled in [false, true]:
      let text = cliErrorText(e, styled)
      let plain = cliErrorText(e, CliPlainStyle())
      check controlChars(plain).len == 0
      check firstLine(plain) == "error: unexpected argument '" & shown &
        "' for 'ex'"
      check "s3cret" notin text
      check "alice" notin text
      check text.contains("'" & cliStyled(shown, ctsOffending,
                                          cliStyleOf(styled)) & "'")
