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
