{.push raises: [].}

import std/posix

import css/color
import io/chafile
import io/dynstream
import utils/assert
import utils/chaos
import utils/cowstr
import utils/opt
import utils/twtstr

type
  FormatFlag = enum
    ffBold = "bold"
    ffItalic = "italic"
    ffUnderline = "underline"
    ffReverse = "-cha-reverse"
    ffStrike = "line-through"
    ffOverline = "overline"
    ffBlink = "blink"

  Format = object
    fgcolor: CellColor
    bgcolor: CellColor
    flags: set[FormatFlag]

  AnsiCodeParseState = enum
    acpsDone, acpsStart, acpsParams, acpsInterm, acpsFinal, acpsBackspace,
    acpsInBackspaceTransition, acpsInBackspace, acpsOSC, acpsOSCEsc,
    acpsDSCS

  State = object
    os: PosixStream
    outbufIdx: int
    outbuf: array[4096, char]
    currentFmt: Format
    pendingFmt: Format
    ansiParams: Growbuf
    ansiState: AnsiCodeParseState
    backspaceDecay: int
    tmpFlags: set[FormatFlag]
    af: bool
    spanOpen: bool
    aOpen: bool
    hasPrintingBuf: bool

proc getSGRParam(state: State; i: var int; colon: var bool): Opt[uint8] =
  if i >= state.ansiParams.len:
    return ok(0)
  let j = i
  while i < state.ansiParams.len:
    let c = state.ansiParams[i]
    if c in {';', ':'}:
      colon = c == ':'
      break
    inc i
  if i == j:
    inc i
    return ok(0)
  let u = ?parseUInt8(state.ansiParams.toOpenArray(j, i - 1),
    allowSign = false)
  if i < state.ansiParams.len:
    inc i
  ok(u)

proc getSGRParam(state: State; i: var int): Opt[uint8] =
  var colon: bool
  state.getSGRParam(i, colon)

proc setColor(format: var Format; c: CellColor; isfg: bool) =
  if isfg:
    format.fgcolor = c
  else:
    format.bgcolor = c

proc parseSGRDefColor(state: State; format: var Format;
    i: var int; isfg, colon: bool): Opt[void] =
  let u = ?state.getSGRParam(i)
  if u == 2:
    let param0 = ?state.getSGRParam(i)
    if i < state.ansiParams.len:
      var r = param0
      var g = ?state.getSGRParam(i)
      var colon3 = false
      var b = ?state.getSGRParam(i, colon3)
      if colon and colon3:
        # ISO-8613-6 specifies the format to be
        #   38 : 2 : <color-space> : red : green : blue
        # however, many terminals accept
        #   38 : 2 : red : green : blue
        # as well.  So we accommodate for both.
        r = g
        g = b
        b = ?state.getSGRParam(i)
      format.setColor(cellColor(rgb(r, g, b)), isfg)
    else:
      format.setColor(cellColor(gray(param0)), isfg)
  elif u == 5:
    let param0 = ?state.getSGRParam(i)
    format.setColor(ANSIColor(param0).cellColor(), isfg)
  else:
    return err()
  ok()

proc parseSGRColor(state: State; format: var Format;
    i: var int; u: uint8; colon: bool): Opt[void] =
  if u in 30u8..37u8:
    format.fgcolor = cellColor(ANSIColor(u - 30))
  elif u == 38:
    return state.parseSGRDefColor(format, i, isfg = true, colon)
  elif u == 39:
    format.fgcolor = defaultColor
  elif u in 40u8..47u8:
    format.bgcolor = cellColor(ANSIColor(u - 40))
  elif u == 48:
    return state.parseSGRDefColor(format, i, isfg = false, colon)
  elif u == 49:
    format.bgcolor = defaultColor
  elif u in 90u8..97u8:
    format.fgcolor = cellColor(ANSIColor(u - 82))
  elif u in 100u8..107u8:
    format.bgcolor = cellColor(ANSIColor(u - 92))
  else:
    return err()
  ok()

const FormatCodes: array[FormatFlag, tuple[s, e: uint8]] = [
  ffBold: (1u8, 22u8),
  ffItalic: (3u8, 23u8),
  ffUnderline: (4u8, 24u8),
  ffReverse: (7u8, 27u8),
  ffStrike: (9u8, 29u8),
  ffOverline: (53u8, 55u8),
  ffBlink: (5u8, 25u8),
]

proc parseSGRAspect(state: State; format: var Format;
    i: var int): Opt[void] =
  var colon = false
  let u = ?state.getSGRParam(i, colon)
  if colon and u != 38 and u != 48:
    return err()
  for flag, (s, e) in FormatCodes:
    if u == s:
      format.flags.incl(flag)
      return ok()
    if u == e:
      format.flags.excl(flag)
      return ok()
  if u == 0:
    format = Format()
    return ok()
  else:
    return state.parseSGRColor(format, i, u, colon)

proc parseSGR(state: State; format: var Format) =
  if state.ansiParams.len == 0:
    format = Format()
  else:
    var i = 0
    while i < state.ansiParams.len:
      if state.parseSGRAspect(format, i).isErr:
        # colon-separated SGR colors might not have consumed the entire
        # parameter, so skip until the next comma
        if i > 0 and i - 1 < state.ansiParams.len and
            state.ansiParams[i - 1] != ';':
          while i < state.ansiParams.len and state.ansiParams[i] != ';':
            inc i
          inc i

proc parseControlFunction(state: var State; format: var Format; f: char) =
  if f == 'm':
    state.parseSGR(format)
  else:
    discard # unknown

proc flushOutbuf(state: var State) =
  if state.outbufIdx > 0:
    if state.os.writeLoop(state.outbuf.toOpenArray(0,
        state.outbufIdx - 1)).isErr:
      quit(1)
    state.outbufIdx = 0

proc putc(state: var State; c: char) {.inline.} =
  if state.outbufIdx + 4 >= state.outbuf.len: # max utf-8 char length
    state.flushOutbuf()
  state.outbuf[state.outbufIdx] = c
  inc state.outbufIdx

proc puts(state: var State; s: openArray[char]) {.inline.} =
  #TODO this is slower than it should be
  for c in s:
    state.putc(c)

proc puts(state: var State; s: Str) {.inline.} =
  state.puts(s.toOpenArray())

proc puts(state: var State; s: Growbuf) {.inline.} =
  state.puts(s.toOpenArray())

proc flushFmt(state: var State) =
  if state.pendingFmt != state.currentFmt:
    if state.spanOpen:
      state.puts("</span>")
    if state.pendingFmt == Format():
      state.currentFmt = state.pendingFmt
      state.spanOpen = false
      return
    state.spanOpen = true
    state.puts("<span style='")
    let fmt = state.pendingFmt
    var buf = initGrowbuf()
    if fmt.fgcolor.t != ctNone:
      buf &= "color:"
      case fmt.fgcolor.t
      of ctNone: discard
      of ctANSI: buf.addM("-cha-ansi(", uint8(fmt.fgcolor.ansi), ')')
      of ctRGB: buf &= fmt.fgcolor.rgb
      buf &= ';'
    if fmt.bgcolor.t != ctNone:
      buf &= "background-color:"
      case fmt.bgcolor.t
      of ctNone: discard
      of ctANSI: buf.addM("-cha-ansi(", uint8(fmt.bgcolor.ansi), ')')
      of ctRGB: buf &= fmt.bgcolor.rgb
      buf &= ';'
    const Decoration = {ffOverline, ffUnderline, ffStrike, ffBlink, ffReverse}
    if Decoration * fmt.flags != {}:
      buf &= "text-decoration:"
      for flag in [ffOverline, ffUnderline, ffStrike, ffBlink, ffReverse]:
        if flag in fmt.flags:
          buf.addM(flag, ' ')
      if buf[^1] != ' ':
        buf.setLen(buf.high)
      buf &= ';'
    if ffBold in fmt.flags:
      buf &= "font-weight:bold;"
    if ffItalic in fmt.flags:
      buf &= "font-style:italic;"
    if buf.len > 0 and buf[^1] == ';':
      buf.setLen(buf.high)
    buf &= "'>"
    state.puts(buf)
    state.currentFmt = fmt
    state.hasPrintingBuf = false

proc parseOSC(state: var State) =
  let p1 = state.ansiParams.until(';')
  let n = parseIntP(p1.toOpenArray()).get(-1)
  if n == 8: # hyperlink
    let p2start = p1.len + 1
    let p1 = state.ansiParams.until(';', p2start)
    let url = state.ansiParams.until(';', p2start + p1.len + 1)
    if state.aOpen:
      state.puts("</a>")
      state.aOpen = false
    if url != "":
      state.puts(initStrM("<a href='", url.htmlEscape(), "'>"))
      state.aOpen = true

type ParseAnsiCodeResult = enum
  pacrProcess, pacrSkip

proc parseAnsiCode(state: var State; format: var Format; c: char):
    ParseAnsiCodeResult =
  case state.ansiState
  of acpsStart:
    if c in '@'..'_':
      case c
      of '[':
        state.ansiState = acpsParams
      of ']':
        state.ansiState = acpsOSC
      else:
        state.ansiState = acpsDone
    elif c in '('..'+': # DEC set character set
      state.ansiState = acpsDSCS
    else:
      state.ansiState = acpsDone
      return pacrProcess
  of acpsParams:
    if c in '0'..'?':
      state.ansiParams &= c
    else:
      state.ansiState = acpsInterm
      return state.parseAnsiCode(format, c)
  of acpsInterm:
    if c in ' '..'/':
      discard
    else:
      state.ansiState = acpsFinal
      return state.parseAnsiCode(format, c)
  of acpsDSCS:
    #TODO we should probably support special graphics at least
    state.ansiState = acpsDone
  of acpsFinal:
    state.ansiState = acpsDone
    if c in '@'..'~':
      state.parseControlFunction(format, c)
    else:
      return pacrProcess
  of acpsDone:
    discard
  of acpsBackspace:
    # We used to emulate less here, but it seems to yield dubious benefits
    # considering that
    # a) the only place backspace-based formatting is used in is manpages
    # b) we have w3mman now, which is superior in all respects, so this is
    # pretty much never used
    # c) if we drop generality, the output can be parsed much more efficiently
    # (without having to buffer the entire line first)
    #
    # So we buffer only the last non-formatted UTF-8 char, and override it when
    # necessary.
    if not state.hasPrintingBuf:
      state.ansiState = acpsDone
      return pacrProcess
    var i = state.outbufIdx - 1
    while true:
      if i < 0:
        state.ansiState = acpsDone
        return pacrProcess
      if (int(state.outbuf[i]) and 0xC0) != 0x80:
        break
      dec i
    if state.outbuf[i] == '_' or c == '_':
      # underline for underscore overstrike
      if ffUnderline notin state.pendingFmt.flags:
        state.tmpFlags.incl(ffUnderline)
        state.pendingFmt.flags.incl(ffUnderline)
      elif c == '_' and ffBold notin state.pendingFmt.flags:
        state.tmpFlags.incl(ffBold)
        state.pendingFmt.flags.incl(ffBold)
    else:
      # represent *any* non-underline overstrike with bold.
      # it is sloppy, but enough for our purposes.
      if ffBold notin state.pendingFmt.flags:
        state.tmpFlags.incl(ffBold)
        state.pendingFmt.flags.incl(ffBold)
    state.outbufIdx = i # move back output pointer
    state.ansiState = acpsInBackspaceTransition
    state.flushFmt()
    return pacrProcess
  of acpsInBackspaceTransition:
    if (int(c) and 0xC0) != 0x80:
      # backspace char end, next char begin
      state.ansiState = acpsInBackspace
    return pacrProcess
  of acpsInBackspace:
    if (int(c) and 0xC0) != 0x80:
      # second char after backspaced char begin
      if c == '\b':
        # got backspace again, overstriking previous char. here we don't have to
        # override anything
        state.ansiState = acpsBackspace
        return pacrProcess
      # welp. we have to fixup the previous char's formatting
      var i = state.outbufIdx - 1
      while true:
        chaAssert i >= 0
        if (int(state.outbuf[i]) and 0xC0) != 0x80:
          break
        dec i
      let s = state.outbuf[i..<state.outbufIdx]
      state.outbufIdx = i
      for flag in FormatFlag:
        if flag in state.tmpFlags:
          state.pendingFmt.flags.excl(flag)
      state.tmpFlags = {}
      state.flushFmt()
      state.puts(s)
      state.ansiState = acpsDone
    return pacrProcess
  of acpsOSC:
    if c == '\a':
      state.parseOSC()
      state.ansiState = acpsDone
    elif c == '\e':
      state.ansiState = acpsOSCEsc
    else:
      state.ansiParams &= c
  of acpsOSCEsc:
    if c == '\\':
      state.parseOSC()
      state.ansiState = acpsDone
    else:
      state.ansiParams &= '\e'
      state.ansiParams &= c
  state.flushFmt()
  pacrSkip

proc processData(state: var State; buf: openArray[char]) =
  for c in buf:
    if state.ansiState != acpsDone:
      case state.parseAnsiCode(state.pendingFmt, c)
      of pacrSkip: continue
      of pacrProcess: discard
    state.hasPrintingBuf = true
    case c
    of '<': state.puts("&lt;")
    of '>': state.puts("&gt;")
    of '\'': state.puts("&apos;")
    of '"': state.puts("&quot;")
    of '&': state.puts("&amp;")
    of '\t':
      let obgcolor = state.currentFmt.bgcolor
      state.pendingFmt = state.currentFmt
      state.pendingFmt.bgcolor = defaultColor
      state.flushFmt()
      state.putc('\t')
      state.pendingFmt.bgcolor = obgcolor
      state.flushFmt()
    of '\e':
      state.ansiState = acpsStart
      state.ansiParams.setLen(0)
    of '\b': state.ansiState = acpsBackspace
    of '\0': state.puts("\uFFFD") # HTML eats NUL, so replace it here
    else: state.putc(c)

proc usage() =
  discard chaStderr.writeLine("Usage: ansi2html [-s] [-t title]")
  quit(1)

proc main*() =
  var state = State(os: newPosixStream(STDOUT_FILENO))
  # parse args
  let L = getArgvCount()
  var i = 1
  var standalone = false
  var title = str("")
  while i < L:
    let s = getArgvCString(i)
    if s[0] != '-':
      usage()
    for j, c in s:
      if j == 0:
        continue
      case c
      of 's':
        standalone = true
      of 't':
        inc i
        if i >= L: usage()
        title = getArgv(i).percentDecode()
      else:
        usage()
    inc i
  if standalone:
    state.puts("<!DOCTYPE html>\n")
  if title != "":
    state.puts(initStrM("<title>", title.htmlEscape(), "</title>\n"))
  if standalone:
    state.puts("<body>\n")
  state.puts("<pre>\n")
  let ps = newPosixStream(STDIN_FILENO)
  var buffer {.noinit.}: array[4096, char]
  while true:
    state.flushOutbuf()
    let n = ps.read(buffer)
    if n <= 0:
      break
    state.processData(buffer.toOpenArray(0, n - 1))
  if standalone:
    state.puts("</body>")
  state.flushOutbuf()

{.pop.} # raises: []
