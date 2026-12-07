## test_cs_m8d_command_hand_back: completion inside a ``completeAs``
## positional hands the rest of the line back to the shell, and only to a
## script that says it understands that answer.
##
## The engine, the wire form of the answer for each shell, the features a
## script announces in ``CLISPEC_COMPLETION_FEATURES``, the programmatic
## API (``cliHandBack``, ``cliCompletionAnswerText``,
## ``cliCompletionRequestWords``) and the description's ``completeAs`` in
## the help JSON are checked against the fixture program
## ``tests/fixtures/cs_m8d_hand_back/hbk.nim``, imported here as a module (its ``main`` runs only as a program).
## What the shells then do with the answer is
## ``e2e_cs_m8d_shell_hand_back``'s. Nothing is mocked: the requests are
## the arguments real scripts pass.

import std/[base64, json, os, strutils, unittest]

import clispec
import ./fixtures/cs_m8d_hand_back/hbk

const mark = cliCompletionHandBackMark

# A program whose parser reads a lone `--` as an unknown flag
# (`loneDashesAreFlags`) and that splits its line at `--` itself before
# parsing: its `repeated` positional's words after `--` are handed back too.
cliProgram(Ldk, "ldk"):
  parsing loneDashesAreFlags
  subcmd "capture", help = "Capture a program":
    flag out is string, help = "Where the capture goes"
    pos program is string, help = "The program to capture"
    pos args is seq[string], repeated = true, required = false,
      completeAs = argumentsOf(program)

# A `repeated` positional declared `completeAs = command`: its words before
# `--` are the whole command line handed back, the first the command.
cliProgram(Rcm, "rcm"):
  subcmd "exec", help = "Run a command":
    boolFlag quiet is bool, short = 'q', help = "Say less"
    pos command is seq[string], repeated = true, required = false,
      completeAs = command

proc values(cs: seq[CliCompletion]): seq[string] =
  for c in cs:
    result.add c.value

suite "test_cs_m8d_command_hand_back":

  test "the engine hands back inside a completeAs = command positional":
    # After `--`: the word under the cursor and every one after `--`.
    var a = Hbk.completeAnswer(@["exec", "--", "git", "che"])
    check a.handBack
    check a.command.len == 0
    check a.resume == 2
    check a.candidates.len == 0
    # The command word itself.
    a = Hbk.completeAnswer(@["exec", "-q", "--", ""])
    check a.handBack
    check a.resume == 3
    # Before `--`, the program's own flags: no hand-back.
    a = Hbk.completeAnswer(@["exec", "-"])
    check not a.handBack
    check values(a.candidates) == @["--quiet", "-q", "--help", "-h"]
    # `--` itself is still the program's word.
    a = Hbk.completeAnswer(@["exec", "--"])
    check not a.handBack

  test "a rest = true positional hands back from its first word":
    var a = Hbk.completeAnswer(@["run", "git", "st"])
    check a.handBack and a.resume == 1 and a.command.len == 0
    a = Hbk.completeAnswer(@["run", ""])
    check a.handBack and a.resume == 1
    # A word that looks like a flag is the command's too.
    a = Hbk.completeAnswer(@["run", "git", "--no-p"])
    check a.handBack and a.resume == 1

  test "argumentsOf hands back the named positional's word first":
    var a = Hbk.completeAnswer(@["record", "./app", "--", "--v"])
    check a.handBack
    check a.command == @["./app"]
    check a.resume == 3
    a = Hbk.completeAnswer(@["record", "--out", "t.trace", "my app", "--",
      "x", ""])
    check a.handBack
    check a.command == @["my app"]
    check a.resume == 5
    # Before the program has its word there is nothing to hand back to.
    a = Hbk.completeAnswer(@["record", "--", ""])
    check not a.handBack
    # Before `--` the program's own flags and words.
    a = Hbk.completeAnswer(@["record", "./app", "--o"])
    check not a.handBack
    check values(a.candidates) == @["--out"]

  test "a repeated positional hands back only its words after --":
    # The program before `--`: every word after `--` is the positional's.
    var a = Hbk.completeAnswer(@["capture", "./app", "--", "--v"])
    check a.handBack
    check a.command == @["./app"]
    check a.resume == 3
    # The program right after `--`, then its arguments.
    a = Hbk.completeAnswer(@["capture", "--out", "t", "--", "./app", "x", ""])
    check a.handBack
    check a.command == @["./app"]
    check a.resume == 5
    # Words before `--` filled the positional: they start the handed-back
    # command line, after the program, as the program runs them
    # (`capture git commit -- --am` runs `git commit --am`); the words
    # after `--` follow from `resume`.
    a = Hbk.completeAnswer(@["capture", "./app", "a", "b", "--", "c"])
    check a.handBack
    check a.command == @["./app", "a", "b"]
    check a.resume == 5
    a = Hbk.completeAnswer(@["capture", "git", "commit", "--", "--am"])
    check a.handBack and a.command == @["git", "commit"] and a.resume == 4
    # A flag between them is the program's own, not part of the line.
    a = Hbk.completeAnswer(@["capture", "git", "--out", "t", "commit", "--",
      ""])
    check a.handBack and a.command == @["git", "commit"] and a.resume == 6
    # Only the program's word has `~` expanded.
    a = Hbk.completeAnswer(@["capture", "./app", "~/x", "--", ""])
    check a.command == @["./app", "~/x"]
    # An empty word right after `--`.
    a = Hbk.completeAnswer(@["capture", "./app", "--", ""])
    check a.handBack and a.resume == 3
    # Negative controls. Before `--` the words are the program's own: a
    # word of the positional is not handed back, and a flag is offered.
    a = Hbk.completeAnswer(@["capture", "./app", "a"])
    check not a.handBack
    a = Hbk.completeAnswer(@["capture", "./app", "a", "--o"])
    check not a.handBack
    check values(a.candidates) == @["--out"]
    # `--` itself is still the program's word.
    a = Hbk.completeAnswer(@["capture", "./app", "--"])
    check not a.handBack
    # The program's own word after `--` is not handed back to itself.
    a = Hbk.completeAnswer(@["capture", "--", "./ap"])
    check not a.handBack
    # On the wire, to a script that understands a hand-back: after `--` the
    # hand-back, before it the program's own flags.
    check Hbk.completionReply(@["zsh", "capture", "./app", "--", "-"],
      features = {ccfCommand}) == mark & "3\n./app\n"
    let own = Hbk.completionReply(@["zsh", "capture", "./app", "a", "-"],
      features = {ccfCommand})
    check own.startsWith("--out\tWhere the capture goes\n")
    check not own.startsWith(mark)
    # The words before `--` on the wire, one per line after the program.
    check Hbk.completionReply(@["zsh", "capture", "git", "commit", "--",
      "--am"], features = {ccfCommand}) == mark & "4\ngit\ncommit\n"

  test "under loneDashesAreFlags, a repeated positional's words after --":
    var a = Ldk.completeAnswer(@["capture", "./app", "--", "--v"])
    check a.handBack
    check a.command == @["./app"]
    check a.resume == 3
    a = Ldk.completeAnswer(@["capture", "--out", "t", "--", "./app", "x"])
    check a.handBack and a.command == @["./app"] and a.resume == 5
    # A `--` that is a flag's value is not the point.
    a = Ldk.completeAnswer(@["capture", "--out", "--", "./app", "x"])
    check not a.handBack
    # Negative control: before `--`, the program's own words.
    a = Ldk.completeAnswer(@["capture", "./app", "a"])
    check not a.handBack
    a = Ldk.completeAnswer(@["capture", "./app", "--o"])
    check not a.handBack
    check "--out" in values(a.candidates)
    # The positional's words before `--` start the line here too.
    a = Ldk.completeAnswer(@["capture", "git", "commit", "--", "--am"])
    check a.handBack and a.command == @["git", "commit"] and a.resume == 4

  test "under loneDashesAreFlags, a -- before the subcommand word is not the point":
    # `ldk -- capture ./app x`: the program splits only the subcommand's
    # own line, so this `--` hands nothing back.
    var a = Ldk.completeAnswer(@["--", "capture", "./app", "x"])
    check not a.handBack
    a = Ldk.completeAnswer(@["--", "capture", "./app", "--o"])
    check not a.handBack
    check "--out" in values(a.candidates)
    # Positive control: a `--` after the subcommand word still is.
    a = Ldk.completeAnswer(@["--", "capture", "./app", "--", "x"])
    check a.handBack and a.command == @["./app"] and a.resume == 4

  test "a repeated completeAs = command positional: its words before -- lead":
    var a = Rcm.completeAnswer(@["exec", "git", "commit", "--", "--am"])
    check a.handBack and a.command == @["git", "commit"] and a.resume == 4
    # The command word has `~` expanded; the words after it are kept.
    let home = getHomeDir().strip(leading = false, chars = {'/', '\\'})
    a = Rcm.completeAnswer(@["exec", "~/bin/x", "~/y", "--", ""])
    check a.command == @[home & "/bin/x", "~/y"]
    # The command right after `--`: nothing before it.
    a = Rcm.completeAnswer(@["exec", "-q", "--", "git", "che"])
    check a.handBack and a.command.len == 0 and a.resume == 3
    # Negative control: before `--`, the program's own words and flags.
    a = Rcm.completeAnswer(@["exec", "git", "-"])
    check not a.handBack
    check "--quiet" in values(a.candidates)

  test "argumentsOf hands back the command word with ~ expanded":
    let home = getHomeDir().strip(leading = false, chars = {'/', '\\'})
    var a = Hbk.completeAnswer(@["record", "~/bin/app", "--", "x"])
    check a.handBack
    check a.command == @[home & "/bin/app"]
    a = Hbk.completeAnswer(@["capture", "~", "--", "x"])
    check a.command == @[home]
    # `~user` is the user's home, which only the shell knows: kept.
    a = Hbk.completeAnswer(@["record", "~other/app", "--", "x"])
    check a.command == @["~other/app"]
    a = Hbk.completeAnswer(@["record", "./~app", "--", "x"])
    check a.command == @["./~app"]

  test "cliComplete keeps answering the positional's own values":
    check Hbk.complete(@["exec", "--", "git", "che"]).len == 0
    check values(Hbk.complete(@["re"])) == @["record"]

  test "the features a script announces":
    check cliParseCompletionFeatures("command") == {ccfCommand}
    check cliParseCompletionFeatures("  other command more ") == {ccfCommand}
    check cliParseCompletionFeatures("") == {}
    check cliParseCompletionFeatures("commands Command") == {}
    check cliCompletionFeaturesEnv == "CLISPEC_COMPLETION_FEATURES"

  test "zsh and fish: the hand-back is written only when announced":
    for shell in ["zsh", "fish"]:
      let req = @[shell, "exec", "--", "git", "che"]
      check Hbk.completionReply(req, features = {ccfCommand}) ==
        mark & "2\n"
      # The negative control: a script that announces nothing (an older
      # one) gets the candidates, here none, never the hand-back.
      check Hbk.completionReply(req, features = {}) == ""
      check Hbk.completionReply(@[shell, "record", "--out", "t", "./app",
        "--", "-"], features = {ccfCommand}) == mark & "5\n./app\n"
    check mark == "\t\tcommand\t"

  test "bash: the resume point is the byte offset of the word in the line":
    let wb = " \t\n\"'><=;|&(:"
    check Hbk.completionReply(@["bash", wb, "hbk exec -- git che"],
      features = {ccfCommand}) == mark & "12\n"
    # Word breaks inside the program's own words do not move it, nor does
    # an earlier command on the line.
    check Hbk.completionReply(@["bash", wb,
      "echo hi; hbk record --out=a:b ./app -- --v"],
      features = {ccfCommand}) == mark & "39\n./app\n"
    # Bytes, not characters: `ü` is two.
    check Hbk.completionReply(@["bash", wb, "hbk record ü -- x"],
      features = {ccfCommand}) == mark & "17\nü\n"
    # An empty word under the cursor starts at the end of the line.
    check Hbk.completionReply(@["bash", wb, "hbk exec --  "],
      features = {ccfCommand}) == mark & "13\n"
    # The command word as the user quoted it reaches the shell unquoted.
    check Hbk.completionReply(@["bash", wb, "hbk record 'my app' -- -"],
      features = {ccfCommand}) == mark & "23\nmy app\n"
    check Hbk.completionReply(@["bash", wb, "hbk exec -- git che"],
      features = {}) == ""

  test "PowerShell is never handed back":
    var req = @["powershell"]
    for w in ["exec", "--", "git", "che"]:
      req.add(":" & encode(w))
    check Hbk.completionReply(req, features = {ccfCommand}) == ""
    req = @["powershell"]
    for w in ["re"]:
      req.add(":" & encode(w))
    check Hbk.completionReply(req, features = {ccfCommand}) ==
      "record\trecord\tRecord a program\n"

  test "no candidate line can be read as a hand-back":
    # A completer value or description holding the marker: a value with a
    # tab or line break is never written, and a description's are spaces,
    # so no line of candidates starts with two tabs in any shell.
    let tricky = @[CliCompletion(value: "\t\tcommand\t0"),
      CliCompletion(value: "", description: "\tcommand\t0"),
      CliCompletion(value: "x\n\t\tcommand\t0")]
    for shell in ["zsh", "fish"]:
      let text = cliCompletionAnswerText(@[shell, "a"],
        CliCompletionAnswer(candidates: tricky), {ccfCommand})
      check text == "\t command 0\n"
      check not text.startsWith("\t\t")
    let bash = cliCompletionAnswerText(@["bash", " \t\n", "p a"],
      CliCompletionAnswer(candidates: tricky), {ccfCommand})
    check '\t' notin bash

  test "a command word that cannot be written falls back to candidates":
    check Hbk.completionReply(@["zsh", "record", "a\tb", "--", ""],
      features = {ccfCommand}) == ""
    check Hbk.completionReply(@["zsh", "record", "", "--", ""],
      features = {ccfCommand}) == ""

  test "load answers from the environment the script sets":
    let req = @["__complete", "zsh", "exec", "--", "g"]
    putEnv(cliCompletionFeaturesEnv, "command")
    try:
      discard Hbk.load(req)
      check false
    except CliCompletionRequest as e:
      check e.text == mark & "2\n"
    delEnv(cliCompletionFeaturesEnv)
    try:
      discard Hbk.load(req)
      check false
    except CliCompletionRequest as e:
      check e.text == ""

  test "a program builds and writes a hand-back itself":
    let req = @["bash", " \t\n", "launch tool sub -- x y"]
    let (ok, words) = cliCompletionRequestWords(req)
    check ok
    check words == @["tool", "sub", "--", "x", "y"]
    let answer = cliHandBack(["other", "--flag"], 3,
      fallback = [CliCompletion(value: "yes")])
    check cliCompletionAnswerText(req, answer, {ccfCommand}) ==
      mark & "19\nother\n--flag\n"
    check cliCompletionAnswerText(req, answer, {}) == "yes\n"
    # A resume point past the last word cannot be written: the fallback.
    check cliCompletionAnswerText(@["zsh", "a", "b"], answer, {ccfCommand}) ==
      "yes\n"
    # A hand-back that would not shorten the line (a program handing a
    # line back to itself unchanged, asked again forever) is answered with
    # the fallback, in every shell; one word shorter is written.
    let same = cliHandBack(["launch"], 0,
      fallback = [CliCompletion(value: "yes")])
    check cliCompletionAnswerText(@["zsh", "x", "y"], same, {ccfCommand}) ==
      "yes\n"
    check cliCompletionAnswerText(@["fish", "x", "y"], same, {ccfCommand}) ==
      "yes\n"
    check cliCompletionAnswerText(@["bash", " ", "launch x y"], same,
      {ccfCommand}) == "yes\n"
    let longer = cliHandBack(["a", "b", "c"], 2,
      fallback = [CliCompletion(value: "yes")])
    check cliCompletionAnswerText(@["zsh", "x", "y", "z"], longer,
      {ccfCommand}) == "yes\n"
    let shorter = cliHandBack(["a", "b"], 2)
    check cliCompletionAnswerText(@["zsh", "x", "y", "z"], shorter,
      {ccfCommand}) == mark & "2\na\nb\n"
    var pw = @["powershell"]
    for w in ["a", "ü"]:
      pw.add(":" & encode(w))
    check cliCompletionRequestWords(pw) == (true, @["a", "ü"])
    check cliCompletionRequestWords(@["powershell", "nope"]).ok == false
    check cliCompletionRequestWords(@["tcsh", "a"]).ok == false

  test "the help JSON names completeAs":
    let doc = parseJson(Hbk.helpJson(["record"]))
    var found = false
    for p in doc["command"]["parameters"]:
      if p["name"].getStr == "args":
        found = true
        check p["completeAs"].getStr == "argumentsOf"
        check p["completeAsOf"].getStr == "program"
      elif p["name"].getStr == "program":
        check not p.hasKey("completeAs")
    check found
    let exec = parseJson(Hbk.helpJson(["exec"]))
    for p in exec["command"]["parameters"]:
      if p["name"].getStr == "command":
        check p["completeAs"].getStr == "command"
        check not p.hasKey("completeAsOf")
