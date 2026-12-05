## The completion scripts: one small script per shell that registers
## completion for a program and asks the program itself for the candidates
## (the protocol of ``clispec/completion``).
##
## The scripts hold no knowledge of the command line: they pass the words
## being completed to ``<program> __complete <shell> ...`` and hand what it
## prints to the shell. So completion always matches the installed program,
## its dynamic values included, and a script never needs regenerating when
## the command line changes.
##
## Each script is safe with any word the user types: words reach the program
## as separate arguments (PowerShell's encoded, see ``clispec/completion``),
## and the program's answer is read line by line as data; nothing it prints
## is evaluated.
##
## How each script is installed by hand:
##
## * **Bash**: ``source <(tool completion bash)`` in ``~/.bashrc``, or the
##   script saved as ``~/.local/share/bash-completion/completions/tool``.
## * **Zsh**: the script saved as ``_tool`` in a directory of ``$fpath``
##   before ``compinit`` runs (``~/.local/share/zsh/site-functions``, put on
##   ``$fpath`` in ``~/.zshrc``); or ``source <(tool completion zsh)`` after
##   ``compinit`` in ``~/.zshrc``.
## * **Fish**: the script saved as ``~/.config/fish/completions/tool.fish``.
## * **PowerShell**: ``tool completion powershell | Out-String |
##   Invoke-Expression`` in ``$PROFILE``.
##
## ``clispec/completion_install`` gives every per-user and system-wide
## location, per shell and platform, for a program's own installer.
##
## The PowerShell script is meant to be evaluated with ``Invoke-Expression``,
## not dot-sourced (an installer that saves it evaluates the file's text the
## same way): on Windows the execution policy governs script
## files (the profile among them) but not commands, so the generated text
## needs no signature under any policy; only ``$PROFILE`` itself must be
## allowed to load (``Restricted``, the effective policy on a Windows client
## when no scope sets one, refuses it), see
## https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies.
## The library itself never writes a script file.
##
## Handing a command back
## ======================
##
## The Bash, Zsh and Fish scripts run the program with
## ``CLISPEC_COMPLETION_FEATURES=command`` set for that one run, and
## understand the hand-back answer of ``clispec/completion``: the rest of
## the line is another command's (``tool exec -- git che``). Each then
## completes it with the shell's own machinery, so every command the shell
## completes (``git``, another clispec program, a program with a completion
## script of its own) completes there, and a command with none completes
## file names:
##
## * **Bash** rebuilds ``COMP_WORDS``, ``COMP_CWORD``, ``COMP_LINE`` and
##   ``COMP_POINT`` as if the handed-back command line had been typed, then
##   calls bash-completion's ``_comp_command_offset 0`` (``_command_offset
##   0`` before bash-completion 2.12). Without bash-completion it calls the
##   command's own ``complete -F`` function, applying that registration's
##   ``-o`` options, when one is registered; otherwise readline completes
##   file names (``compopt -o default``). The command word itself completes
##   to command names (``compgen -c``).
## * **Zsh** replaces ``words`` and ``CURRENT`` with the handed-back command
##   line and calls ``_normal``, as zsh's own ``_precommand`` does.
## * **Fish** asks ``complete -C`` for the handed-back command line.
##
## The PowerShell script announces nothing, so a program answers it with
## candidates (the positional's own values) and, when there are none,
## PowerShell completes file names. Handing back there would mean calling
## ``TabExpansion2`` again from inside an argument completer, which the
## library does not do.

import std/strutils

import ./[parser, completion]

func functionName(program: string): string =
  ## A shell function name derived from the program name.
  result = "_clispec_complete_"
  for ch in program:
    result.add(if ch in {'a'..'z', 'A'..'Z', '0'..'9', '_'}: ch else: '_')

func posixQuote(s: string): string =
  ## ``s`` as one word for bash, zsh and fish: as is when it holds only
  ## safe characters, else single-quoted (bash and zsh close the quote around
  ## an embedded ``'``; fish escapes it inside the quotes).
  var plain = s.len > 0
  for ch in s:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.', '/', '+', ':',
        '@', ',', '%'}:
      plain = false
  if plain: s else: "'" & s.replace("'", "'\\''") & "'"

func fishQuote(s: string): string =
  var plain = s.len > 0
  for ch in s:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.', '/', '+', ':',
        '@', ',', '%'}:
      plain = false
  if plain: s
  else: "'" & s.replace("\\", "\\\\").replace("'", "\\'") & "'"

func powerShellLiteral(s: string): string =
  ## ``s`` as a PowerShell single-quoted string. PowerShell also reads the
  ## typographic single quotes (U+2018 to U+201B) as quote characters, so
  ## each of those is doubled too
  ## (https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_quoting_rules).
  cliPowerShellSingleQuote(s)

func commentSafe(s: string): string =
  ## ``s`` for a comment line of a script: control characters (a line
  ## break would end the comment) become spaces.
  result = s
  for ch in result.mitems:
    if ch < ' ' or ch == '\x7f':
      ch = ' '

const
  bashTemplate = """
# bash completion for $PROGRAM, generated by clispec.
# Install: source <($PROGRAM completion bash) in ~/.bashrc, or save this as
# ~/.local/share/bash-completion/completions/$PROGRAM.
$FUNCTION() {
    local reply candidate
    # The program reads the command line up to the cursor itself, with
    # bash's quoting, and answers with what replaces the word being
    # completed, already quoted for bash: one candidate per line. The
    # variable tells it this script also understands a hand-back.
    reply=$(CLISPEC_COMPLETION_FEATURES=command command $COMMAND $ENTRY bash "$COMP_WORDBREAKS" "${COMP_LINE:0:COMP_POINT}" 2>/dev/null) || return 0
    COMPREPLY=()
    # Two tabs first: the rest of the line is another command's.
    if [[ $reply == $'\t\tcommand\t'* ]]; then
        $FUNCTION_hand_back "$reply"
        return 0
    fi
    while IFS= read -r candidate; do
        [[ -n $candidate ]] && COMPREPLY+=("$candidate")
    done <<< "$reply"
    # A lone `--flag=` or directory is completed further, not ended.
    if (( ${#COMPREPLY[@]} == 1 )) && [[ ${COMPREPLY[0]} == *[=/] ]]; then
        compopt -o nospace 2>/dev/null
    fi
    return 0
}
$FUNCTION_find_word() {
    # Sets i to the index in COMP_WORDS of the word that starts at byte
    # $1 of $2, the line up to the cursor that the program read; tail to
    # the line from there and before to the part of it before the cursor.
    # i is -1 when no word starts there. Bytes, not characters: the
    # program counts bytes, so the locale is C here (and only here).
    local LC_ALL=C text=$2 word
    i=0 used=0
    while :; do
        while [[ $text == [$' \t\n']* ]]; do
            text=${text:1}; (( used++ ))
        done
        (( i >= COMP_CWORD )) && break
        word=${COMP_WORDS[i]}
        # Anything else between two words (a line continuation).
        while [[ -n $text && $text != "$word"* ]]; do
            text=${text:1}; (( used++ ))
        done
        (( used >= $1 )) && break
        text=${text#"$word"}; (( used += ${#word} )); (( i++ ))
    done
    (( used == $1 )) || i=-1
    tail=${COMP_LINE:used}
    before=${2:used}
}
$FUNCTION_hand_back() {
    # The program's answer: `<TAB><TAB>command<TAB><byte offset>`, then the
    # words that come first, one per line. Complete the line as the
    # command line of those words followed by the line from that offset,
    # with the shell's own completion for that command.
    local header offset word head='' i used tail before
    local -a lead=()
    {
        IFS= read -r header
        while IFS= read -r word; do
            printf -v word '%q' "$word"
            lead+=("$word")
        done
    } <<< "$1"
    offset=${header##*$'\t'}
    [[ $offset =~ ^[0-9]+$ ]] || return 0
    $FUNCTION_find_word "$offset" "${COMP_LINE:0:COMP_POINT}"
    (( i >= 0 )) || return 0
    (( ${#lead[@]} )) && printf -v head '%s ' "${lead[@]}"
    # The shifted state, in locals the called completion sees.
    local -a shifted=("${lead[@]}" "${COMP_WORDS[@]:i}")
    local cword=$(( COMP_CWORD - i + ${#lead[@]} ))
    before="$head$before"
    local COMP_LINE="$head$tail" COMP_POINT=${#before} COMP_CWORD=$cword
    local -a COMP_WORDS=()
    COMP_WORDS=("${shifted[@]}")
    if declare -F _comp_command_offset >/dev/null; then
        _comp_command_offset 0      # bash-completion 2.12 and later
    elif declare -F _command_offset >/dev/null; then
        _command_offset 0           # older bash-completion
    else
        # No bash-completion: the command's own completion function when
        # one is registered, else file names (readline's default).
        local cur=${COMP_WORDS[COMP_CWORD]} spec func opt
        if (( COMP_CWORD == 0 )); then
            local IFS=$'\n'
            COMPREPLY=($(compgen -c -- "$cur"))
            return 0
        fi
        spec=$(complete -p -- "${COMP_WORDS[0]}" 2>/dev/null) ||
            spec=$(complete -p -- "${COMP_WORDS[0]##*/}" 2>/dev/null)
        if [[ $spec == *' -F '* ]]; then
            func=${spec#* -F }
            func=${func%% *}
            while [[ $spec == *' -o '* ]]; do
                spec=${spec#* -o }
                opt=${spec%% *}
                compopt -o "$opt" 2>/dev/null
            done
            "$func" "${COMP_WORDS[0]}" "$cur" "${COMP_WORDS[COMP_CWORD-1]}"
        else
            compopt -o default 2>/dev/null
        fi
    fi
    return 0
}
complete -F $FUNCTION $NAME
"""

  zshTemplate = """
#compdef $NAME
# zsh completion for $PROGRAM, generated by clispec.
# Install: save this as _$PROGRAM in a directory of $fpath (before compinit
# runs), or source <($PROGRAM completion zsh) after compinit in ~/.zshrc.
$FUNCTION() {
    local reply line value described=0
    local -a lines plain plainShown open openShown
    # The words after the program name, up to and including the one being
    # completed, unquoted; the answer is one `value<TAB>description` per line.
    # The variable tells the program this script also understands a
    # hand-back.
    reply="$(CLISPEC_COMPLETION_FEATURES=command command $COMMAND $ENTRY zsh "${(@Q)words[2,CURRENT]}" 2>/dev/null)" || return 1
    lines=("${(@f)reply}")
    if [[ $lines[1] == $'\t\tcommand\t'* ]]; then
        # The rest of the line is another command's: `<TAB><TAB>command<TAB>`
        # and the index of its first word among the words passed (0 for
        # words[2]), then the words that come before it, one per line.
        # Complete the line as that command line, as zsh completes it.
        local resume=${lines[1]##*$'\t'}
        [[ $resume == <-> ]] && (( resume + 2 <= CURRENT )) || return 1
        local -a lead
        lead=("${(@)lines[2,-1]}")
        words=("${(@q)lead}" "${(@)words[resume+2,-1]}")
        (( CURRENT = CURRENT - resume - 1 + ${#lead} ))
        _normal
        return
    fi
    for line in "${lines[@]}"; do
        [[ -z $line ]] && continue
        value="${line%%$'\t'*}"
        if [[ $line == *$'\t'* ]]; then
            described=1
            line="$value  -- ${line#*$'\t'}"
        fi
        # A `--flag=` or a directory is completed further, not ended.
        if [[ $value == *[=/] ]]; then
            open+=("$value"); openShown+=("$line")
        else
            plain+=("$value"); plainShown+=("$line")
        fi
    done
    local -a layout
    (( described )) && layout=(-l)
    (( ${#plain} )) && compadd "${layout[@]}" -d plainShown -a plain
    (( ${#open} )) && compadd "${layout[@]}" -S '' -d openShown -a open
    return 0
}
if [[ "${zsh_eval_context[-1]}" == loadautofunc ]]; then
    # Autoloaded from $fpath as _$PROGRAM (compinit): this body runs again on
    # every later call, outside the autoload, so register the function
    # itself now and complete this time.
    compdef $FUNCTION $NAME
    $FUNCTION "$@"
else
    compdef $FUNCTION $NAME
fi
"""

  fishTemplate = """
# fish completion for $PROGRAM, generated by clispec.
# Install: save this as ~/.config/fish/completions/$PROGRAM.fish.
function $FUNCTION
    # The words after the program name, unescaped, then the word being
    # completed; the answer is one `value<TAB>description` per line, which
    # is fish's own format.
    # (`-x` needs fish 3.8 or later; `-o` is its older spelling.)
    set -l words (commandline -xpc 2>/dev/null)
    or set words (commandline -opc)
    set -e words[1]
    set -l current (commandline -ct | string unescape --style=script)
    # The variable tells the program this script also understands a
    # hand-back.
    set -l reply (CLISPEC_COMPLETION_FEATURES=command command $COMMAND $ENTRY fish $words "$current" 2>/dev/null)
    if string match -q -- \t\tcommand\t'*' "$reply[1]"
        # The rest of the line is another command's: `<TAB><TAB>command<TAB>`
        # and the index of its first word among the words passed (0 for the
        # first after the program name), then the words that come before
        # it, one per line. Complete that command line as fish does.
        set -l resume (string split \t -- $reply[1])[4]
        string match -qr '^[0-9]+$' -- "$resume"; or return
        set -l line
        if test (count $reply) -ge 2
            set line (string escape -- $reply[2..-1])
        end
        set -l first (math $resume + 1)
        if test $first -le (count $words)
            set -a line (string escape -- $words[$first..-1])
        else if test $first -gt (math (count $words) + 1)
            return
        end
        complete -C (string join ' ' -- $line (commandline -ct))
        return
    end
    string join \n -- $reply
end
complete -c $NAME -e
complete -c $NAME -f -a '($FUNCTION)'
"""

  powerShellTemplate = """
# PowerShell completion for $PROGRAM, generated by clispec.
# Install: $PROGRAM completion powershell | Out-String | Invoke-Expression
# in $PROFILE.
Register-ArgumentCompleter -Native -CommandName $NAME -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    # The words after the program name up to the cursor, then the word being
    # completed. Each is passed as ':' and the base64 of its UTF-8 bytes,
    # because some PowerShell versions drop empty arguments and mangle quotes
    # when they call a native program. (This script announces no
    # CLISPEC_COMPLETION_FEATURES, so the program answers with candidates
    # only, never a command hand-back.)
    $words = [System.Collections.Generic.List[string]]::new()
    $current = ''
    $elements = $commandAst.CommandElements
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element.Extent.StartOffset -ge $cursorPosition) { break }
        if ($element.Extent.EndOffset -ge $cursorPosition) {
            $current = $wordToComplete
            if ($current.Length -ge 1 -and $current[0] -eq "'") {
                # Inside single quotes `''` is one quote; a lone `'` at the
                # end closes the string.
                $m = [regex]::Match($current.Substring(1), "^((?:[^']|'')*)'?$")
                if ($m.Success) { $current = $m.Groups[1].Value.Replace("''", "'") }
            } elseif ($current.Length -ge 1 -and $current[0] -eq '"') {
                $current = $current.Substring(1).TrimEnd('"')
            }
            break
        }
        if ($element -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
            $words.Add($element.Value)
        } else {
            $words.Add($element.Extent.Text)
        }
    }
    $words.Add($current)
    $encoded = @($words | ForEach-Object {
        ':' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($_))
    })
    $previousEncoding = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try {
        $reply = @(& $COMMAND $ENTRY powershell @encoded 2>$null)
    } finally {
        try { [Console]::OutputEncoding = $previousEncoding } catch { }
    }
    # One `completion text<TAB>list text<TAB>tooltip` per line; the
    # completion text is already quoted for PowerShell.
    foreach ($line in $reply) {
        if (-not $line) { continue }
        $fields = $line -split "`t", 3
        if ($fields.Count -lt 3) { continue }
        [System.Management.Automation.CompletionResult]::new(
            $fields[0], $fields[1], 'ParameterValue', $fields[2])
    }
}
"""

func fill(tmpl: string; pairs: openArray[(string, string)]): string =
  ## ``tmpl`` with each ``$KEY`` placeholder replaced, in one pass over the
  ## template, so a value that happens to contain ``$KEY`` text is never
  ## substituted again. Placeholders are upper-case, so the shells' own
  ## ``$name`` variables are left alone.
  var i = if tmpl.startsWith("\n"): 1 else: 0
  while i < tmpl.len:
    var matched = false
    if tmpl[i] == '$':
      for (key, value) in pairs:
        if tmpl.continuesWith(key, i + 1):
          result.add(value)
          i += key.len + 1
          matched = true
          break
    if not matched:
      result.add(tmpl[i])
      inc i

func cliCompletionScript*(shell: CliShell; program: string;
                          command = ""; options = CliOptions()): string =
  ## The completion script of ``shell`` for the program named ``program``
  ## (the command name completion is registered for). ``command`` is what
  ## the script runs to ask for candidates, ``program`` when empty; the
  ## script passes it the completion entry word of ``options``
  ## (``__complete`` by default).
  let cmd = if command.len > 0: command else: program
  let entry = cliCompletionEntry(options)
  case shell
  of cshBash:
    fill(bashTemplate, [("FUNCTION", functionName(program)),
      ("COMMAND", posixQuote(cmd)), ("ENTRY", posixQuote(entry)),
      ("NAME", posixQuote(program)), ("PROGRAM", commentSafe(program))])
  of cshZsh:
    fill(zshTemplate, [("FUNCTION", functionName(program)),
      ("COMMAND", posixQuote(cmd)), ("ENTRY", posixQuote(entry)),
      ("NAME", posixQuote(program)), ("PROGRAM", commentSafe(program))])
  of cshFish:
    fill(fishTemplate, [("FUNCTION", functionName(program)),
      ("COMMAND", fishQuote(cmd)), ("ENTRY", fishQuote(entry)),
      ("NAME", fishQuote(program)), ("PROGRAM", commentSafe(program))])
  of cshPowerShell:
    fill(powerShellTemplate, [("COMMAND", powerShellLiteral(cmd)),
      ("ENTRY", powerShellLiteral(entry)),
      ("NAME", powerShellLiteral(program)),
      ("PROGRAM", commentSafe(program))])
