## What an error shows of a word that holds a URL.
##
## Terminals, CI logs and support transcripts keep what a program prints. A
## URL typed in the wrong place, say without the option it belongs to, would
## otherwise put its login on the screen and into those logs when an error
## quotes the word it refuses. ``cliRedactWord`` returns the word as an error
## shows it: the URL's login, its query values and its fragment written as
## ``***``, and everything that lets the user recognise the word (scheme,
## host, port, path, query names) as typed. A word that holds no URL is
## returned unchanged.
##
## The rule
## ========
##
## * **Where a URL starts.** At the first scheme in the word that is
##   followed by ``:`` and a ``/``: two or more letters, digits, ``+``, ``-``
##   or ``.``, the first a letter, in any case (RFC 3986 § 3.1,
##   https://www.rfc-editor.org/rfc/rfc3986#section-3.1). So ``HTTPS://…``
##   and ``name=https://…`` hold one, and a drive letter (``C:/dir``) does
##   not. A run that follows an ``@`` and is followed by a single ``/`` is
##   a host, not a scheme (``alice@example.com:/srv``); with ``//`` it stays
##   a scheme (``pkg@git+https://…``). The URL runs to the end of the word. A
##   word holding several URLs is therefore read as one, from the first
##   scheme on, which hides more rather than less.
## * **The login.** The part after the separator (the ``:`` and its
##   slashes) up to the last ``@`` before the first ``?`` or ``#`` is
##   written ``***``. An ``@`` that directly follows a ``/`` starts a path
##   segment (``/@scope/pkg``, ``/@alice``) and is not counted, and neither
##   is an ``@`` after the first ``/`` when the authority before that ``/``
##   is a plain host with at most a port (``https://cdn.example/npm/react@18``):
##   both are path text, not a login. Where no
##   ``@`` stands there, the hidden part runs instead to the last ``@`` of
##   the word, or to its end when there is none, in two cases. One, the
##   colon after the host (after a bracketed IPv6 address) is followed by
##   anything but a port number, one or more digits up to the next ``/``,
##   ``?``, ``#`` or the end: the word is a login whose password holds
##   ``?`` or ``#``, or a login with no ``@`` at all
##   (``https://user:secret``). An unclosed bracket counts as this case.
##   Two, the host (and its port) is followed directly by the ``?`` or
##   ``#``, not by a ``/``, and an ``@`` stands after it: a login with a
##   ``?`` or ``#`` in it.
##   A drive letter after the separator (``file:///C:/Users``) is a path,
##   not a host with a port.
## * **The query and the fragment.** After the login, each non-empty query
##   value (items separated by ``&`` or ``;``) is written ``***`` and each
##   name stays. An item without ``=`` stays unless it holds ``@`` or
##   ``:``, when it is written ``***``. A non-empty fragment is written
##   ``***``.
## * **Logins without a scheme.** In a word with no such URL, the part
##   before its first ``@`` (the whole word, or what follows a leading
##   ``name=`` whose name is letters, digits, ``_``, ``-`` or ``.``) is a
##   login when it holds no ``/`` or ``\`` and either holds a ``:``
##   (``user:password@host``) or is the user of the scp form
##   ``user@host:path``. The scp form needs a host with a ``.`` and a path
##   that does not start with a digit, so a package and version range
##   (``hdf5@1.10:1.12``) or a digest (``nginx@sha256:…``) is not one. A
##   ``user:password`` form is not one either when nothing follows its
##   colon (``npm:@types/node``: a prefix), or when what follows its last
##   ``@`` is a version (``npm:chalk@5.3.0``, ``npm:chalk@5.x``,
##   ``jsr:@std/path@^1.0``; an IPv4 address is a host, not a version) or
##   an image digest (``nginx:1.25@sha256:…``). A dist-tag
##   (``npm:react@next``) reads like a host and is hidden. The login is written ``***`` up to the last
##   ``@`` of the word that does not directly follow a ``/``. A plain e-mail
##   address has no colon after its host and stays as typed.
##
## Every other word is unchanged, among them ordinary words with a colon:
## ``suite::name``, ``key:value``, ``C:\dir\file``, ``pkg:tool``, ``12:30``.
## Nothing is decoded: a percent-encoded character (RFC 3986 § 2.1) is
## hidden or shown with the part it belongs to.
##
## The function is pure and imports nothing (``find`` and ``in`` are the
## system module's); ``clispec/errors`` and
## ``clispec/config_check`` call it for every word they quote. A program
## that prints a usage error's ``spelling`` or ``value`` itself calls
## ``cliShownWord`` (``clispec/errors``), which applies this rule and then
## escapes the control characters.

const
  CliRedactedMark* = "***"
    ## What stands in a redacted word for each hidden part.

const
  schemeChars = {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '+', '-', '.'}
  letters = {'a' .. 'z', 'A' .. 'Z'}

func findFrom(w: string; chars: set[char]; start: int): int =
  ## The index of the first character of ``chars`` at or after ``start``,
  ## or ``w.len`` when there is none.
  result = start
  while result < w.len and w[result] notin chars:
    inc result

func lastAt(w: string; first, stop: int): int =
  ## The index of the last ``@`` in ``w[first ..< stop]`` that does not
  ## directly follow a ``/`` (see "The login"), or -1.
  result = -1
  var k = stop - 1
  while k >= first:
    if w[k] == '@' and (k == 0 or w[k - 1] != '/'):
      return k
    dec k

func urlSeparatorEnd(w: string): int =
  ## The index right after the separator (the ``:`` and its slashes) of the
  ## first URL in ``w``, or -1 when ``w`` holds none (see "The rule").
  for i in 0 ..< w.len - 1:
    if w[i] == ':' and w[i + 1] == '/':
      # The scheme is the run of scheme characters before the colon, from
      # its first letter on.
      var j = i
      while j > 0 and w[j - 1] in schemeChars:
        dec j
      # After an '@', a run followed by ":/" is a host and its path; one
      # followed by "://" is still a scheme (pkg@git+https://...).
      let afterAt = j > 0 and w[j - 1] == '@' and
        not (i + 2 < w.len and w[i + 2] == '/')
      while j < i and w[j] notin letters:
        inc j
      if i - j >= 2 and not afterAt:
        var k = i + 1
        while k < w.len and w[k] == '/':
          inc k
        return k
  -1

func redactTail(t: string): string =
  ## ``t``, the rest of a URL after its login: the query values and the
  ## fragment written as ``CliRedactedMark``, the rest as it is.
  let q = findFrom(t, {'?', '#'}, 0)
  result = t[0 ..< q]
  var i = q
  if i < t.len and t[i] == '?':
    result.add('?')
    let stop = findFrom(t, {'#'}, i + 1)
    var start = i + 1
    while true:
      let e = findFrom(t, {'&', ';', '#'}, start)
      let item = t[start ..< min(e, stop)]
      let eq = item.find('=')
      if eq >= 0:
        result.add(item[0 .. eq])
        if eq + 1 < item.len:
          result.add(CliRedactedMark)
      elif '@' in item or ':' in item:
        result.add(CliRedactedMark)
      else:
        result.add(item)
      if e >= stop:
        break
      result.add(t[e])
      start = e + 1
    i = stop
  if i < t.len:
    # t[i] is the '#' that starts the fragment.
    result.add('#')
    if i + 1 < t.len:
      result.add(CliRedactedMark)

func plainHost(w: string; s: int): bool =
  ## Whether the authority that starts at ``s`` (up to the next ``/``, ``?``
  ## or ``#``) is a host with at most a port: no ``@``, and after the host
  ## (or a closed bracketed IPv6 address) nothing, or a ``:`` and one or
  ## more digits.
  let e = findFrom(w, {'/', '?', '#'}, s)
  for k in s ..< e:
    if w[k] == '@':
      return false
  var h = s
  if h < e and w[h] == '[':
    let closing = findFrom(w, {']'}, h)
    if closing >= e:
      return false # an unclosed bracket: read as a login, hide it
    h = closing + 1
  let c = findFrom(w, {':'}, h)
  if c >= e:
    return true
  if c == s + 1 and w[s] in letters and c + 1 == e:
    return true # a drive letter (file:///C:/dir): a path, not a host
  if c + 1 >= e:
    return false
  for k in c + 1 ..< e:
    if w[k] notin {'0' .. '9'}:
      return false
  true

func hostTakesLogin(w: string; s, q: int): bool =
  ## Whether, with no ``@`` before the first ``?`` or ``#`` (at ``q``), the
  ## authority that starts at ``s`` is still read as a login (see "The
  ## login"): it is not a plain host (a colon after the host followed by
  ## anything but one or more digits, or an unclosed bracket), or the host
  ## is followed directly by ``?`` or ``#`` with an ``@`` after it.
  not plainHost(w, s) or
    (q < w.len and findFrom(w, {'/'}, s) > q and lastAt(w, q, w.len) >= 0)

func redactUrl(w: string; s: int): string =
  ## ``w`` with its URL redacted; ``s`` is the index right after the URL's
  ## separator.
  let q = findFrom(w, {'?', '#'}, s)
  var at = lastAt(w, s, q)
  if at > findFrom(w, {'/'}, s) and plainHost(w, s):
    at = -1 # an '@' in the path of a plain host is path text
  if at >= 0:
    return w[0 ..< s] & CliRedactedMark & redactTail(w[at .. ^1])
  if not hostTakesLogin(w, s, q):
    return w[0 ..< s] & redactTail(w[s .. ^1])
  let last = lastAt(w, s, w.len)
  if last < 0:
    w[0 ..< s] & CliRedactedMark
  else:
    w[0 ..< s] & CliRedactedMark & redactTail(w[last .. ^1])

func versionOrDigest(t: string): bool =
  ## Whether ``t`` is a version (``5.3.0``, ``^1.0``, ``~2``, ``>=1.2``,
  ## ``5.x``, ``*``, ``1.2.3-rc.1``, up to the end or a ``/``) that is not an
  ## IPv4 address, or an image
  ## digest (``sha256:<hex>``: a name, ``:`` and 32 or more hex digits, to
  ## the end; fewer digits are read as a host and its port).
  var k = 0
  while k < t.len and t[k] in letters + {'0' .. '9'}:
    inc k
  if k > 0 and k < t.len and t[k] == ':' and t.len - (k + 1) >= 32:
    var hex = true
    for m in k + 1 ..< t.len:
      if t[m] notin {'0' .. '9', 'a' .. 'f', 'A' .. 'F'}:
        hex = false
    if hex and t[0] in letters:
      return true
  var i = 0
  var numeric = true
  while i < t.len and t[i] in {'^', '~', '>', '<', '='}:
    numeric = false
    inc i
  var parts = 0
  while true:
    let start = i
    if i < t.len and t[i] in {'x', 'X', '*'}:
      numeric = false
      inc i
    else:
      while i < t.len and t[i] in {'0' .. '9'}:
        inc i
    if i == start:
      return false
    inc parts
    if i < t.len and t[i] == '.' and i + 1 < t.len and
        t[i + 1] in {'0' .. '9', 'x', 'X', '*'}:
      inc i
      continue
    break
  if i < t.len and t[i] in {'-', '+'}:
    numeric = false
    while i < t.len and t[i] in letters + {'0' .. '9', '.', '-', '+'}:
      inc i
  if i < t.len and t[i] != '/':
    return false
  not (numeric and parts == 4)

func redactLogin(w: string): string =
  ## ``w`` with a login that has no scheme redacted (see "Logins without a
  ## scheme"); any other word as it is.
  let at = w.find('@')
  if at < 0:
    return w
  # A leading name= (a key of letters, digits, '_', '-' or '.') is kept.
  var b = 0
  var k = 0
  while k < at and w[k] in letters + {'0' .. '9', '_', '-', '.'}:
    inc k
  if k > 0 and k < at and w[k] == '=':
    b = k + 1
  if b == at:
    return w
  var colon = false
  for k in b ..< at:
    if w[k] in {'/', '\\'}:
      return w
    if w[k] == ':':
      colon = true
  if colon and w[at - 1] == ':':
    return w # nothing after the colon: a prefix (npm:@scope/pkg), not a password
  if not colon:
    # The scp form: a host with a '.', then ':' and a path that does not
    # start with a digit.
    let e = findFrom(w, {':', '/', '@'}, at + 1)
    if e >= w.len or w[e] != ':' or e + 1 >= w.len or
        w[e + 1] in {'0' .. '9'}:
      return w
    var dot = false
    for k in at + 1 ..< e:
      if w[k] == '.':
        dot = true
    if not dot:
      return w
  let last = max(lastAt(w, b, w.len), at)
  if colon and versionOrDigest(w[last + 1 .. ^1]):
    return w
  w[0 ..< b] & CliRedactedMark & w[last .. ^1]

func cliRedactWord*(word: string): string =
  ## ``word`` as an error shows it: the login, the query values and the
  ## fragment of a URL in it written as ``CliRedactedMark``, the user of an
  ## scp-form word too, and any other word unchanged (see "The rule").
  let s = urlSeparatorEnd(word)
  if s >= 0: redactUrl(word, s)
  else: redactLogin(word)
