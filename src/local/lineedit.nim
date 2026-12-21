{.push raises: [].}

import config/conftypes
import config/history
import css/cell
import css/color
import js/fromjs
import js/jsbind
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import utils/cowstr
import utils/luwrap
import utils/strwidth
import utils/twtstr

type
  LineSelectType = enum
    lstChar = "char"
    lstWord = "word"
    lstLine = "line"

  LineEditObj = object
    text: Str # public
    prompt: Str
    promptw: int
    cursorx: int # 0 ..< text.width
    cursori: int # 0 ..< text.len
    shiftx: int # 0 ..< text.width
    shifti: int # 0 ..< text.len
    padding: int # 0 or 1
    maxwidth: int
    selecti: int # start of selection
    hist: History
    currHist: HistoryEntry
    histtmp: Str
    luctx: LUContext
    selectType: LineSelectType
    redraw*: bool
    skipLast: bool
    escNext: bool
    hide: bool
    update: JSCallback
    resolve: JSCallback

  LineEdit* = JSRef[LineEditObj]

# Forward declarations
proc clearSelection(edit: LineEdit)
proc getClassID(t: typedesc[LineEdit]): JSClassID

proc isDigitAscii(u: uint32): bool =
  return u < 128 and char(u) in AsciiDigit

proc breaksWord(ctx: LUContext; u: uint32): bool =
  return not u.isDigitAscii() and u.width() != 0 and not ctx.isAlpha(u)

proc width(edit: LineEdit; u: uint32): int =
  if edit.hide:
    return 1
  return u.width()

proc width(edit: LineEdit; s: Str): int =
  if edit.hide:
    return s.toOpenArray().pointLen()
  return s.width()

# Note: capped at edit.maxwidth.
proc getDisplayWidth(edit: LineEdit): int =
  var dispw = 0
  var i = edit.shifti
  while i < edit.text.len and dispw < edit.maxwidth:
    let u = edit.text.nextUTF8(i)
    dispw += edit.width(u)
  return dispw

proc shiftView(edit: LineEdit) =
  # Shift view so it contains the cursor.
  if edit.cursorx < edit.shiftx:
    edit.shiftx = edit.cursorx
    edit.shifti = edit.cursori
  # Shift view so it is completely filled.
  if edit.shiftx > 0:
    let dispw = edit.getDisplayWidth()
    if dispw < edit.maxwidth:
      let targetx = edit.shiftx - edit.maxwidth + dispw
      if targetx <= 0:
        edit.shiftx = 0
        edit.shifti = 0
      else:
        while edit.shiftx > targetx:
          let u = edit.text.prevUTF8(edit.shifti)
          edit.shiftx -= edit.width(u)
  edit.padding = 0
  # Shift view so it contains the cursor. (act 2)
  if edit.shiftx < edit.cursorx - edit.maxwidth:
    while edit.shiftx < edit.cursorx - edit.maxwidth and
        edit.shifti < edit.text.len:
      let u = edit.text.nextUTF8(edit.shifti)
      edit.shiftx += edit.width(u)
    if edit.shiftx > edit.cursorx - edit.maxwidth:
      # skipped over a cell because of a double-width char
      edit.padding = 1

proc selectStart(edit: LineEdit): int =
  if edit.selecti == -1:
    return -1
  case edit.selectType
  of lstChar: return min(edit.selecti, edit.cursori)
  of lstWord:
    var i = min(edit.selecti, edit.cursori)
    if i < edit.text.len:
      # if we are on a word-breaking char, we stop immediately
      let pi = i
      let u = edit.text.nextUTF8(i)
      if edit.luctx.breaksWord(u):
        return pi
      i = pi
    while i > 0:
      let pi = i
      let u = edit.text.prevUTF8(i)
      if edit.luctx.breaksWord(u):
        return pi
    return i
  of lstLine: return 0

proc selectEnd(edit: LineEdit): int =
  if edit.selecti == -1:
    return -1
  case edit.selectType
  of lstChar:
    var i = max(edit.selecti, edit.cursori)
    if i < edit.text.len:
      discard edit.text.nextUTF8(i)
    return i
  of lstWord:
    var i = max(edit.selecti, edit.cursori)
    if i < edit.text.len:
      # ensure the selection is at least one char wide
      let u = edit.text.nextUTF8(i)
      if edit.luctx.breaksWord(u):
        return i
    while i < edit.text.len:
      let pi = i
      let u = edit.text.nextUTF8(i)
      if edit.luctx.breaksWord(u):
        return pi
    return i
  of lstLine: return edit.text.len

proc generateOutput*(edit: LineEdit; hlcolor: CellColor;
    grid: var FixedGrid) =
  edit.shiftView()
  var x = 0
  for u in edit.prompt.points:
    grid[x] = FixedCell(str: u.toUTF8())
    let nx = x + u.width()
    inc x
    while x < nx: # clear unset cells
      grid[x] = FixedCell()
      inc x
    if x >= grid.width:
      break
  for i in 0 ..< edit.padding:
    if x >= grid.width:
      break
    grid[x] = FixedCell(str: str(" "))
    inc x
  var i = edit.shifti
  let selectStart = edit.selectStart
  let selectEnd = edit.selectEnd
  var format = Format()
  while i < edit.text.len:
    if selectStart != -1:
      if i in selectStart ..< selectEnd:
        format.bgcolor = hlcolor
      else:
        format.bgcolor = defaultColor
    let pi = i
    let u = edit.text.nextUTF8(i)
    let w = edit.width(u)
    let nx = x + w
    if nx > grid.width:
      break
    let str = if not edit.hide:
      if u.isControlChar():
        u.controlToVisual()
      else:
        edit.text.substr(pi, i - 1)
    else:
      str("*")
    grid[x] = FixedCell(str: str, format: format)
    inc x
    while x < nx: # clear unset cells
      grid[x] = FixedCell()
      inc x
  while x < grid.width:
    grid[x] = FixedCell()
    inc x

proc resolve(ctx: JSContext; edit: LineEdit; val: JSValueConst): JSValue =
  if edit.resolve == nil:
    return JS_ThrowTypeError(ctx, "cannot resolve twice")
  let resolve = move(edit.resolve)
  ctx.invokeCallback(resolve, JS_UNDEFINED.vc, val)

proc update(ctx: JSContext; edit: LineEdit): JSValue =
  if edit.update == nil:
    return JS_UNDEFINED
  ctx.invokeCallback(edit.update, JS_UNDEFINED.vc)

proc deleteTextTo(edit: LineEdit; ei: int) =
  edit.text.delete(edit.cursori ..< ei)
  if edit.cursori < edit.selecti:
    edit.selecti -= ei - edit.cursori
    if edit.selecti <= edit.cursori:
      edit.clearSelection()
  edit.redraw = true

proc windowChange*(edit: LineEdit; attrs: WindowAttributes) =
  edit.maxwidth = attrs.width - edit.promptw - 1
  edit.redraw = true

proc readLine*(ctx: JSContext; prompt, current: sink Str; termwidth: int;
    hide: bool; hist: History; luctx: LUContext;
    update, resolve: sink JSCallback): LineEdit =
  let promptw = prompt.width()
  let cursori = current.len
  # Skip the last history entry if it's identical to the input.
  let skipLast = hist.last != nil and hist.last.getText() == current
  let edit = ctx.jsNew LineEditObj(
    prompt: prompt,
    promptw: promptw,
    text: current,
    hide: hide,
    redraw: true,
    cursori: cursori,
    # - 1, so that the cursor always has place
    maxwidth: termwidth - promptw - 1,
    selecti: -1,
    hist: hist,
    currHist: nil,
    luctx: luctx,
    skipLast: skipLast,
    update: update,
    resolve: resolve
  )
  if edit != nil:
    edit.cursorx = edit.width(edit.text)
  return edit

jsClassDef(LineEdit):
  jsget LineEdit, hide # private
  jsget LineEdit, text
  jsgetset LineEdit, escNext # private

  proc getCursorX*(edit: LineEdit): int {.jsfunc.} =
    return edit.promptw + edit.cursorx + edit.padding - edit.shiftx

  # private
  proc hasSelection(edit: LineEdit): bool {.jsfunc.} =
    return edit.selecti >= 0

  # private
  proc clearSelection(edit: LineEdit) {.jsfunc.} =
    if edit.selecti != -1:
      edit.selecti = -1
      edit.redraw = true

  # private
  proc startSelection(edit: LineEdit; t: LineSelectType) {.jsfunc.} =
    edit.selecti = edit.cursori
    edit.selectType = t
    edit.redraw = true

  # public
  proc toggleSelection(edit: LineEdit) {.jsfunc.} =
    if edit.selecti == -1:
      edit.startSelection(lstChar)
    else:
      edit.clearSelection()

  # public
  proc selectedText(edit: LineEdit): Str {.jsfget.} =
    if edit.selecti < 0:
      return str("")
    return edit.text.substr(edit.selectStart, edit.selectEnd - 1)

  proc cancel(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    ctx.resolve(edit, JS_NULL.vc)

  proc submit(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.hist.mtime == 0 and edit.text.len > 0:
      edit.hist.addInput(edit.text)
    let text = ?trace(ctx.toJS(edit.text))
    ctx.resolve(edit, text.vc)

  proc backspace(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.cursori > 0:
      let pi = edit.cursori
      let u = edit.text.prevUTF8(edit.cursori)
      edit.cursorx -= edit.width(u)
      edit.deleteTextTo(pi)
      return ctx.update(edit)
    return JS_UNDEFINED

  proc write*(ctx: JSContext; edit: LineEdit; s: Str): JSValue {.jsfunc.} =
    edit.escNext = false
    if s.len > 0:
      edit.text.insert(s, edit.cursori)
      edit.cursori += s.len
      edit.cursorx += edit.width(s)
      if edit.selecti >= edit.cursori:
        edit.selecti += s.len
      edit.redraw = true
      return ctx.update(edit)
    return JS_UNDEFINED

  proc delete(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.cursori < edit.text.len:
      let len = edit.text.toOpenArray().pointLenAt(edit.cursori)
      edit.deleteTextTo(edit.cursori + len)
      return ctx.update(edit)
    return JS_UNDEFINED

  proc escape(edit: LineEdit) {.jsfunc.} =
    edit.escNext = true

  proc clear(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    let pi = edit.cursori
    if pi > 0:
      edit.cursori = 0
      edit.cursorx = 0
      edit.deleteTextTo(pi)
      return ctx.update(edit)
    return JS_UNDEFINED

  proc kill(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.cursori < edit.text.len:
      edit.text.setLen(edit.cursori)
      edit.redraw = true
      edit.selecti = min(edit.selecti, edit.cursori)
      if edit.selecti == edit.cursori:
        edit.clearSelection()
      return ctx.update(edit)
    return JS_UNDEFINED

  proc backward(edit: LineEdit) {.jsfunc.} =
    if edit.cursori > 0:
      let u = edit.text.prevUTF8(edit.cursori)
      edit.cursorx -= edit.width(u)
      if edit.cursorx < edit.shiftx or edit.selecti != -1:
        edit.redraw = true

  proc forward(edit: LineEdit) {.jsfunc.} =
    if edit.cursori < edit.text.len:
      let u = edit.text.nextUTF8(edit.cursori)
      edit.cursorx += edit.width(u)
      if edit.cursorx >= edit.shiftx + edit.maxwidth or edit.selecti != -1:
        edit.redraw = true

  # private
  proc setAbsoluteCursorX(edit: LineEdit; x: int) {.jsfunc.} =
    let x = max(x + edit.shiftx - edit.promptw, 0)
    while edit.cursorx < x:
      let x = edit.cursorx
      edit.forward()
      if edit.cursorx == x:
        break
    while edit.cursorx > x:
      let x = edit.cursorx
      edit.backward()
      if edit.cursorx == x:
        break

  proc prevWord(edit: LineEdit) {.jsfunc.} =
    if edit.cursori == 0:
      return
    let pi = edit.cursori
    let u = edit.text.prevUTF8(edit.cursori)
    if edit.luctx.breaksWord(u):
      edit.cursorx -= edit.width(u)
    else:
      edit.cursori = pi
    while edit.cursori > 0:
      let pi = edit.cursori
      let u = edit.text.prevUTF8(edit.cursori)
      if edit.luctx.breaksWord(u):
        edit.cursori = pi
        break
      edit.cursorx -= edit.width(u)
    if edit.cursorx < edit.shiftx:
      edit.redraw = true

  proc nextWord(edit: LineEdit) {.jsfunc.} =
    while edit.cursori < edit.text.len:
      let u = edit.text.nextUTF8(edit.cursori)
      edit.cursorx += edit.width(u)
      if edit.luctx.breaksWord(u):
        if edit.cursorx >= edit.shiftx + edit.maxwidth:
          edit.redraw = true
        break

  proc clearWord(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    let pi = edit.cursori
    edit.prevWord()
    if edit.cursori != pi:
      edit.deleteTextTo(pi)
      return ctx.update(edit)
    return JS_UNDEFINED

  proc killWord(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.cursori >= edit.text.len:
      return JS_UNDEFINED
    var i = edit.cursori
    var u = edit.text.nextUTF8(i)
    if not edit.luctx.breaksWord(u):
      while i < edit.text.len:
        let pi = i
        let u = edit.text.nextUTF8(i)
        if edit.luctx.breaksWord(u):
          i = pi
          break
    edit.deleteTextTo(i)
    return ctx.update(edit)

  proc begin(edit: LineEdit) {.jsfunc.} =
    edit.cursori = 0
    edit.cursorx = 0
    if edit.shiftx > 0 or edit.selecti != -1:
      edit.redraw = true

  proc `end`(edit: LineEdit) {.jsfunc.} =
    if edit.cursori < edit.text.len:
      edit.cursori = edit.text.len
      edit.cursorx = edit.width(edit.text)
      if edit.cursorx >= edit.shiftx + edit.maxwidth or edit.selecti != -1:
        edit.redraw = true

  proc prevHist(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.currHist == nil:
      var last = edit.hist.last
      if last != nil and edit.skipLast:
        last = last.prev
      if last != nil and edit.text.len > 0:
        edit.histtmp = edit.text
      edit.currHist = last
    elif edit.currHist.prev != nil:
      edit.currHist = edit.currHist.prev
    if edit.currHist != nil:
      edit.text = edit.currHist.getText()
      edit.clearSelection()
      # The begin call is needed so the cursor doesn't get lost outside
      # the string.
      edit.begin()
      edit.end()
      edit.redraw = true
      return ctx.update(edit)
    return JS_UNDEFINED

  proc nextHist(ctx: JSContext; edit: LineEdit): JSValue {.jsfunc.} =
    if edit.currHist != nil:
      edit.currHist = edit.currHist.next
      if edit.currHist != nil:
        edit.text = edit.currHist.getText()
        if edit.currHist == edit.hist.last and edit.skipLast:
          edit.currHist = nil
      else:
        edit.text = move(edit.histtmp)
      edit.clearSelection()
      edit.begin()
      edit.end()
      edit.redraw = true
      return ctx.update(edit)
    return JS_UNDEFINED

proc addLineEditModule*(ctx: JSContext): JSCode =
  ctx.registerClass(LineEditDef)

{.pop.} # raises: []
