{.push raises: [].}

import std/macros
import std/posix

import chame/htmlparser
import config/conftypes
import config/history
import css/box
import css/cell
import css/color
import css/csstree
import css/cssvalues
import css/layout
import css/lunit
import css/render
import encoding/charset
import encoding/decoder
import encoding/decodercore
import encoding/encoder
import html/catom
import html/chadombuilder
import html/dom
import html/env
import html/event
import html/form
import html/xml
import io/chafile
import io/console
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import io/timeout
import js/fromjs
import js/jsbind
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/libregexp
import js/quickjs
import local/bufferiface
import local/select
import server/blob
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/cowstr
import utils/lrewrap
import utils/luwrap
import utils/opt
import utils/strwidth
import utils/tabutil
import utils/twtstr

type
  InputData {.final.} = ref object of MapData

  PagerHandle {.final.} = ref object of MapData
    tasks: array[BufferCommand, int]
    reportedLoad: LoadResult
    onReshapeImmediately: bool
    prevHover: Element
    next: PagerHandle
    hoverText: array[HoverType, Str]

  BufferContext {.final.} = ref object of RootObj
    firstBufferRead: bool
    headlessLoading: bool
    ishtml: bool
    needsBOMSniff: bool
    savetask: bool
    state: BufferState
    charset: Charset
    bgcolor: CellColor
    attrs: WindowAttributes
    bytesRead: uint64
    cacheId: int
    charsetStack: seq[Charset]
    config: BufferConfig
    ctx: TextDecoderContext
    htmlParser: HTML5ParserWrapper
    images: seq[PosBitmap]
    linkHintChars: ref seq[uint32]
    schemes: seq[Str]
    lines: FlexibleGrid
    loader: FileLoader
    navigateUrl: URL # stored when JS tries to navigate
    outputId: int
    clickResult: ClickResult
    rootBox: BlockBox
    window: Window
    luctx: LUContext
    nhints: int
    handlesHead: PagerHandle

  CommandResult = enum
    cmdrDone, cmdrEOF

# Forward declarations
proc click(bc: BufferContext; clickable: Element): ClickResult
proc submitForm(bc: BufferContext; form: HTMLFormElement;
  submitter: HTMLElement; jsSubmitCall = false): Request

iterator handles(bc: BufferContext): PagerHandle =
  var it = bc.handlesHead
  while it != nil:
    yield it
    it = it.next

template document(bc: BufferContext): Document =
  bc.window[].document

template withPacketWriterReturnEOF(stream: PosixStream; w, body: untyped) =
  stream.withPacketWriter w:
    body
  do:
    return cmdrEOF

# For each proxied command, we create a proxy proc to read packets in
# buffer, call proxied proc, and send back the result (nameCmd).
type ProxyFlag = enum
  pfNone, pfTask

macro proxyt(flag: static ProxyFlag; fun: typed) =
  let name = fun.name # sym
  let params = fun.params # formalParams
  let cmd = strictParseEnum[BufferCommand](name.strVal).get
  let stmts = newStmtList()
  let r = ident("r")
  let packetid = ident("packetid")
  let call = newCall(name, ident("bc"), ident("handle"))
  for i in 3 ..< params.len:
    let param = params[i]
    for i in 0 ..< param.len - 2:
      let id = ident(param[i].strVal)
      let typ = param[^2]
      stmts.add(quote do:
        var `id`: `typ`
        `r`.assert(`r`.sread(`id`))
      )
      call.add(id)
  let hasRes = params[0].kind == nnkEmpty
  if hasRes:
    stmts.add(call)
  else:
    stmts.add(quote do:
      let retval {.inject.} = `call`)
  let resolve = if hasRes:
    quote do:
      handle.stream.withPacketWriterReturnEOF wt:
        wt.swrite(`packetid`)
  else:
    quote do:
      handle.stream.withPacketWriterReturnEOF wt:
        wt.swrite(`packetid`)
        wt.swrite(retval)
  case flag
  of pfTask:
    stmts.add(quote do:
      if bc.savetask:
        bc.savetask = false
        handle.tasks[BufferCommand(`cmd`)] = `packetid`
      else:
        `resolve`
    )
  of pfNone:
    stmts.add(resolve)
  let nameId = ident(name.strVal & "Cmd")
  quote do:
    `fun`
    proc `nameId`(bc {.inject.}: BufferContext; handle {.inject.}: PagerHandle;
        `r`: var PacketReader; `packetid`: int): CommandResult =
      `stmts`
      cmdrDone

template proxy(fun: untyped) =
  proxyt(pfNone, fun)

template proxy(flag, fun: untyped) =
  proxyt(flag, fun)

proc getTitleAttr(bc: BufferContext; element: Element): Str =
  if element != nil:
    for element in element.branchElems:
      if element.attrb(satTitle):
        return element.attr(satTitle)
  return str("")

const ClickableElements = {
  ttA, ttInput, ttOption, ttButton, ttTextarea, ttLabel, ttVideo, ttAudio,
  ttIframe, ttFrame, ttSummary
}

proc isClickable(element: Element): bool =
  if element.asEventTarget.hasEventListener(satClick.view()):
    return true
  if (let anchor = element as HTMLAnchorElement; anchor != nil):
    return anchor.asElement.reinitURL().isOk
  if element.isButton() and FormAssociatedElement(element).form == nil:
    return false
  return element.tagType in ClickableElements

proc getClickable(element: Element): Element =
  for element in element.branchElems:
    if element.isClickable():
      return element
  return Element(nil)

proc canSubmitOnClick(fae: FormAssociatedElement): bool =
  if fae.form == nil:
    return false
  fae.asElement.isSubmitButton() or fae.form.canSubmitImplicitly()

proc getImageHover(bc: BufferContext; element: Element): Str =
  if (let image = element as HTMLImageElement; image != nil):
    let src = image.asElement.attr(satSrc)
    if src != "":
      let url = image.asNode.document.parseURL0(src)
      if url != nil:
        return url.toStr()
  str("")

proc getClickHover(bc: BufferContext; element: Element): Str =
  let clickable = element.getClickable()
  if clickable != nil:
    case clickable.tagType
    of ttA:
      if url := clickable.reinitURL():
        return url.toStr()
    of ttOption:
      return str("<option>")
    of ttVideo, ttAudio:
      let (src, _) = HTMLElement(clickable).getSrc()
      if src != "":
        let url = clickable.asNode.document.parseURL0(src)
        if url != nil:
          return url.toStr()
    of ttFrame, ttIframe:
      let src = clickable.attr(satSrc)
      if src != "":
        let url = clickable.asNode.document.parseURL0(src)
        if url != nil:
          return url.toStr()
    elif clickable of FormAssociatedElement:
      let fae = FormAssociatedElement(clickable)
      if fae.canSubmitOnClick():
        let req = bc.submitForm(fae.form, fae.asHTMLElement)
        if req != nil:
          return req.url.toStr()
      return initStrM('<', clickable.tagType.toStr(), '>')
  str("")

proc getCachedImageHover(bc: BufferContext; element: Element): Str =
  if element of HTMLImageElement:
    let image = HTMLImageElement(element)
    if image.bitmap != nil and image.bitmap.cacheId != 0:
      return initStrM(image.bitmap.cacheId, ' ', image.bitmap.contentType)
  elif element of SVGSVGElement:
    let image = SVGSVGElement(element)
    if image.bitmap != nil and image.bitmap.cacheId != 0:
      return initStrM(image.bitmap.cacheId, ' ', image.bitmap.contentType)
  str("")

proc getCursorElement(bc: BufferContext; cursorx, cursory: int): Element =
  if cursory < 0 or cursory >= bc.lines.len:
    return Element(nil)
  let i = bc.lines[cursory].findFormatN(cursorx) - 1
  if i >= 0:
    return bc.lines[cursory].formats[i].node
  return Element(nil)

proc getCursorClickable(bc: BufferContext; cursorx, cursory: int): Element =
  let element = bc.getCursorElement(cursorx, cursory)
  if element != nil:
    return element.getClickable()
  return Element(nil)

proc cursorBytes(bc: BufferContext; y, cc: int): int =
  let line {.cursor.} = bc.lines[y].str
  var w = 0
  var i = 0
  while i < line.len and w < cc:
    let u = line.nextUTF8(i)
    w += u.width()
  return i

proc navigate(bc: RootRef; url: URL) {.exportc: "cha_$1".} =
  let bc = BufferContext(bc)
  bc.navigateUrl = url
  discard chaStderr.writeLine(str("navigate to "), url.toStr())

#TODO rewrite findPrevLink, findNextLink to use the box tree instead
proc findPrevLink(bc: BufferContext; handle: PagerHandle;
    cursorx, cursory, n: int): tuple[x, y: int] {.proxy.} =
  if cursory >= bc.lines.len:
    return (-1, -1)
  var found = 0
  var i = bc.lines[cursory].findFormatN(cursorx) - 1
  var link: Element
  if cursorx == int.high:
    # Special case for when we want to jump to the last link on this
    # line (for cursorLinkNavUp).
    i = bc.lines[cursory].formats.len
  elif i >= 0:
    link = bc.lines[cursory].formats[i].node.getClickable()
  dec i
  var ly = 0 # last y
  var lx = 0 # last x
  for y in countdown(cursory, 0):
    let line {.cursor.} = bc.lines[y]
    if y != cursory:
      i = line.formats.len - 1
    while i >= 0:
      let format = line.formats[i]
      let fl = format.node.getClickable()
      if fl != nil and fl != link:
        # go to beginning of link
        ly = y
        lx = format.pos
        # on the current line
        while i >= 0:
          let format = line.formats[i]
          let nl = format.node.getClickable()
          if nl == fl:
            lx = format.pos
          dec i
        # on previous lines
        for iy in countdown(ly - 1, 0):
          let line {.cursor.} = bc.lines[iy]
          i = line.formats.len - 1
          let oly = iy
          let olx = lx
          while i >= 0:
            let format = line.formats[i]
            let nl = format.node.getClickable()
            if nl == fl:
              ly = iy
              lx = format.pos
            dec i
          if iy == oly and olx == lx:
            # Assume all multiline anchors are placed on consecutive
            # lines.
            # This is not true, but otherwise we would have to loop
            # through the entire document.
            # TODO: find an efficient and correct way to do this.
            break
        inc found
        if found == n:
          return (lx, ly)
        link = fl
      dec i
  return (-1, -1)

proc findNextLink(bc: BufferContext; handle: PagerHandle;
    cursorx, cursory, n: int): tuple[x, y: int] {.proxy.} =
  if cursory >= bc.lines.len:
    return (-1, -1)
  var found = 0
  var i = bc.lines[cursory].findFormatN(cursorx) - 1
  var link: Element
  if i >= 0:
    link = bc.lines[cursory].formats[i].node.getClickable()
  inc i
  for j, line in bc.lines.toOpenArray(cursory, bc.lines.high).mypairs:
    while i < line.formats.len:
      let format = line.formats[i]
      let fl = format.node.getClickable()
      if fl != nil and fl != link:
        inc found
        if found == n:
          return (format.pos, cursory + j)
        link = fl
      inc i
    i = 0
  return (-1, -1)

proc findNextParagraph(bc: BufferContext; handle: PagerHandle;
    cursory, n: int): int {.proxy.} =
  var y = cursory
  if n < 0:
    for i in 0 ..< -n:
      while y >= 0 and bc.lines[y].str.toOpenArray().onlyWhitespace():
        dec y
      while y >= 0 and not bc.lines[y].str.toOpenArray().onlyWhitespace():
        dec y
  else:
    for i in 0 ..< n:
      while y < bc.lines.len and bc.lines[y].str.toOpenArray()
          .onlyWhitespace():
        inc y
      while y < bc.lines.len and not bc.lines[y].str.toOpenArray()
          .onlyWhitespace():
        inc y
  return y

proc findRevNthLink(bc: BufferContext; handle: PagerHandle; i: int):
    tuple[x, y: int] {.proxy.} =
  if i == 0:
    return (-1, -1)
  var k = 0
  var link: Element
  for y in countdown(bc.lines.high, 0):
    for format in bc.lines[y].formats.ritems:
      let fl = format.node.getClickable()
      if fl != nil and fl != link:
        inc k
        if k == i:
          return (format.pos, y)
        link = fl
  return (-1, -1)

proc findNextMatch(bc: BufferContext; handle: PagerHandle; regex: Regex;
    x, y, endy: int; wrap: bool; n: int): BufferMatch {.proxy.} =
  if n == int.low or x < 0 or y < 0 or y >= bc.lines.len:
    return BufferMatch(x: -1, y: -1)
  var y = y
  var n = n
  let forward = n > 0
  if not forward:
    n = -n
  var b = if forward: bc.cursorBytes(y, x + 1) else: bc.cursorBytes(y, x)
  var first = true
  while true:
    if forward and y >= bc.lines.len or not forward and y < 0:
      if not wrap:
        break
      y = if forward: 0 else: bc.lines.high
    let s {.cursor.} = bc.lines[y].str
    if not forward and b < 0:
      b = s.len
    let cap = if forward:
      regex.matchFirst(s.toOpenArray(), b)
    else:
      regex.matchLast(s.toOpenArray(0, b - 1), 0)
    if cap.s >= 0:
      let x = s.toOpenArray().width(0, cap.s)
      let w = s.toOpenArray(cap.s, cap.e - 1).width()
      dec n
      if n == 0:
        return BufferMatch(x: x, y: y, w: w)
    if y == endy and not first:
      break
    first = false
    if forward:
      b = 0
      inc y
    else:
      b = -1
      dec y
  BufferMatch(x: -1, y: -1)

proc gotoAnchor(bc: BufferContext; handle: PagerHandle; anchor: Str;
    autofocus, target: bool): GotoAnchorResult {.proxy.} =
  if bc.document == nil:
    return GotoAnchorResult(x: -1, y: -1)
  if anchor.len > 0 and anchor[0] == 'L' and not bc.ishtml:
    let y = parseIntP(anchor.toOpenArray(1, anchor.high)).get(-1)
    if y > 0:
      return GotoAnchorResult(x: 0, y: y - 1)
  var element = bc.document.findAnchor(anchor)
  if element == nil:
    let s = percentDecode(anchor)
    if s != anchor:
      element = bc.document.findAnchor(s)
  if target and element != nil:
    bc.document.setTarget(element)
  var focus = initClickResult()
  # Do not use bc.config.autofocus when we just want to check if the
  # anchor can be found.
  if autofocus:
    let autofocus = bc.document.findAutoFocus()
    if autofocus != nil:
      if element == nil:
        element = autofocus # jump to autofocus instead
      let res = bc.click(autofocus)
      if res.t in ClickResultReadLine:
        focus = res
  if element == nil or element.box == nil:
    return GotoAnchorResult(x: -1, y: -1)
  let offset = CSSBox(element.box).render.offset
  let x = max(offset.x div bc.attrs.ppc.toLUnit(), 0'lu).toInt
  let y = max(offset.y div bc.attrs.ppl.toLUnit(), 0'lu).toInt
  return GotoAnchorResult(x: x, y: y, focus: focus)

proc checkRefresh(bc: BufferContext; handle: PagerHandle): CheckRefreshResult
    {.proxy.} =
  if bc.navigateUrl != nil:
    let url = move(bc.navigateUrl)
    return (n: 0, url: url)
  if bc.document == nil:
    return (n: -1, url: URL(nil))
  let element = bc.document.findMetaRefresh()
  if element == nil:
    return (n: -1, url: URL(nil))
  return parseRefresh(element.asElement.attr(satContent), bc.document.url)

proc hasTask(handle: PagerHandle; cmd: BufferCommand): bool =
  return handle.tasks[cmd] != 0

proc resolveTask(handle: PagerHandle; cmd: BufferCommand) =
  let packetid = handle.tasks[cmd]
  chaAssert packetid != 0
  handle.stream.withPacketWriterFire wt:
    wt.swrite(packetid)
  handle.tasks[cmd] = 0

proc resolveTask[T](handle: PagerHandle; cmd: BufferCommand; res: T) =
  let packetid = handle.tasks[cmd]
  chaAssert packetid != 0
  handle.stream.withPacketWriterFire wt:
    wt.swrite(packetid)
    wt.swrite(res)
  handle.tasks[cmd] = 0

proc resolveLoad(bc: BufferContext; handle: PagerHandle; n, len: uint64) =
  let res = (n: n, len: len, bs: bc.state)
  handle.reportedLoad = res
  handle.resolveTask(bcLoad, res)

proc maybeReshape(bc: BufferContext; suppressFouc = false) =
  let document = bc.document
  if document == nil or not document.invalid:
    return # not parsed yet, or no change between previous layout
  let rootElement = document.documentElement
  if rootElement == nil:
    # lost all elements (e.g. document.documentElement.remove() called)
    bc.lines.setLen(0)
  else:
    let (stack, fixedHead) = rootElement.buildTree(bc.rootBox,
      bc.config.markLinks, bc.nhints, bc.linkHintChars)
    bc.rootBox = BlockBox(stack.box)
    bc.rootBox.layout(bc.attrs, fixedHead, bc.luctx)
    bc.lines.render(bc.bgcolor, stack, bc.attrs, bc.images)
  # We don't want a FOUC on automatic reshape, but we still want to allow
  # the user to override this and interact with the page (useful if e.g. a
  # sheet really doesn't want to load).
  if not suppressFouc or bc.window.loadedSheetNum == bc.window.remoteSheetNum:
    for handle in bc.handles:
      if handle.hasTask(bcOnReshape):
        handle.resolveTask(bcOnReshape)
      else:
        handle.onReshapeImmediately = true
  document.invalid = false

proc ensureLayout(bc: RootRef; element: Element) {.exportc: "cha_$1".} =
  let bc = BufferContext(bc)
  bc.maybeReshape(suppressFouc = true)

proc processData0(bc: BufferContext; data: UnsafeSlice): bool =
  if bc.ishtml:
    if bc.htmlParser.parseBuffer(data.toOpenArray()) == pcrStop:
      bc.charsetStack = @[bc.htmlParser.builder.charset]
      return false
  else:
    var plaintext = bc.document.findFirst(ttPlaintext)
    if plaintext == nil:
      const s = "<plaintext>"
      chaAssert bc.htmlParser.parseBuffer(s) != pcrStop
      plaintext = bc.document.findFirst(ttPlaintext)
    if data.len > 0:
      let lastText = plaintext.asParentNode.lastChild as Text
      if lastText != nil:
        lastText.data.asStr &= data.toOpenArray()
      else:
        let text = bc.document.createTextNode(
          initStr(data.toOpenArray()).asDOMString)
        if text != nil:
          plaintext.asParentNode.append(bc.window.jsctx, text.asNode)
      plaintext.asElement.invalidate()
  true

proc canSwitch(bc: BufferContext): bool {.inline.} =
  return bc.htmlParser.builder.confidence == ccTentative and
    bc.charsetStack.len > 0

const BufferSize = 16384

proc initDecoder(bc: BufferContext) =
  bc.ctx = initTextDecoderContext(bc.charset, demFatal)

proc switchCharset(bc: BufferContext) =
  bc.charset = bc.charsetStack.pop()
  bc.initDecoder()
  bc.htmlParser.restart(bc.charset)
  bc.document.applyUASheet()
  bc.document.applyUserSheets(bc.config.userStyle)
  bc.document.invalid = true

proc bomSniff(bc: BufferContext; iq: openArray[uint8]): int =
  if iq[0] == 0xFE and iq[1] == 0xFF:
    bc.charsetStack = @[csUtf16be]
    bc.switchCharset()
    return 2
  if iq[0] == 0xFF and iq[1] == 0xFE:
    bc.charsetStack = @[csUtf16le]
    bc.switchCharset()
    return 2
  if iq[0] == 0xEF and iq[1] == 0xBB and iq[2] == 0xBF:
    bc.charsetStack = @[csUtf8]
    bc.switchCharset()
    return 3
  return 0

proc processData(bc: BufferContext; iq: openArray[uint8]): bool =
  var si = 0
  if bc.needsBOMSniff:
    if iq.len >= 3: # ehm... TODO
      si += bc.bomSniff(iq)
    bc.needsBOMSniff = false
  if not bc.canSwitch():
    bc.ctx.errorMode = demReplacement
  for chunk in bc.ctx.decode(iq.toOpenArray(si, iq.high), finish = false):
    if not bc.processData0(chunk):
      bc.switchCharset()
      return false
  if bc.ctx.failed:
    bc.switchCharset()
    return false
  true

const HoverFun = [
  htTitle: getTitleAttr,
  htLink: getClickHover,
  htImage: getImageHover,
  htCachedImage: getCachedImageHover
]
proc updateHover(bc: BufferContext; handle: PagerHandle;
    cursorx, cursory: int): UpdateHoverResult {.proxy.} =
  let thisNode = bc.getCursorElement(cursorx, cursory)
  var hover = newSeq[tuple[t: HoverType, s: Str]]()
  var repaint = false
  let prevHover = handle.prevHover
  if thisNode != prevHover:
    var oldHover = newSeq[Element]()
    for element in prevHover.branchElems:
      if element.hover:
        oldHover.add(element)
    for ht in HoverType:
      let s = HoverFun[ht](bc, thisNode)
      if handle.hoverText[ht] != s:
        hover.add((ht, s))
        handle.hoverText[ht] = s
    for element in thisNode.branchElems:
      if not element.hover:
        element.setHover(true)
        repaint = true
      elif (let i = oldHover.find(element); i >= 0):
        # branches converged
        oldHover.setLen(i)
        break
    for element in oldHover:
      element.setHover(false)
      repaint = true
  if repaint:
    bc.maybeReshape()
  handle.prevHover = thisNode
  move(hover)

proc rewind(bc: BufferContext; data: InputData; offset: uint64): bool =
  let url = parseURL0(initStrM("cache:", bc.cacheId, '?', offset))
  let response = bc.loader.doRequest(newRequest(url))
  if response.stream == nil:
    return false
  bc.loader.resume(response.outputId)
  bc.loader.unregister(data)
  data.stream.sclose()
  response.stream.setBlocking(false)
  let data = InputData(stream: response.stream)
  bc.loader.register(data, POLLIN)
  bc.bytesRead = offset
  return true

proc addPagerHandle(bc: BufferContext; stream: PosixStream) =
  let handle = PagerHandle(stream: stream)
  bc.loader.put(handle)
  bc.loader.pollData.register(stream.fd, POLLIN)
  var it = bc.handlesHead
  if it == nil:
    bc.handlesHead = handle
  else:
    while it.next != nil:
      it = it.next
    it.next = handle

# returns true if there are still other handles, false otherwise
proc removePagerHandle(bc: BufferContext; handle: PagerHandle): bool =
  bc.loader.unregister(handle)
  handle.stream.sclose()
  if bc.handlesHead == handle:
    bc.handlesHead = bc.handlesHead.next
  else:
    var it = bc.handlesHead
    while it.next != handle:
      it = it.next
    it.next = it.next.next
  bc.handlesHead != nil

proc cloneCmd(bc: BufferContext; handle: PagerHandle; r: var PacketReader;
    packetid: int): CommandResult =
  var newurl: URL
  r.assert(r.sread(newurl))
  let pstream = newPosixStream(r.recvFd().get)
  bc.addPagerHandle(pstream)
  let target = bc.document.findAnchor(newurl.hash)
  bc.document.setTarget(target)
  handle.stream.withPacketWriterReturnEOF w:
    w.swrite(packetid)
  cmdrDone

proc dispatchLoadEvent(bc: BufferContext) =
  let window = bc.window
  let event = newTrustedEvent(satLoad, window.document.asEventTarget,
    bubbles = false, cancelable = false)
  discard window.jsctx.dispatch(window.asEventTarget, event,
    targetOverride = true)
  bc.maybeReshape()

proc finishLoad(bc: BufferContext; data: InputData) =
  if bc.ctx.td.charset != csUnknown:
    for chunk in bc.ctx.decode([], finish = true):
      chaAssert bc.processData0(chunk)
  bc.htmlParser.finish()
  bc.document.readyState = rsInteractive
  bc.loader.unregister(data)
  bc.loader.removeCachedItem(bc.cacheId)
  bc.cacheId = -1
  bc.outputId = -1
  data.stream.sclose()

proc headlessMustWait(bc: BufferContext): bool =
  let rt = JS_GetRuntime(bc.window.jsctx)
  return bc.config.scripting != smFalse and
      (not bc.window.timeouts.empty or rt.hasTasksOrJobs()) or
    bc.loader.hasFds()

proc imagesLoaded(bc: BufferContext) =
  bc.maybeReshape()
  bc.state = bsLoaded
  bc.document.readyState = rsComplete
  if bc.config.scripting != smFalse:
    bc.dispatchLoadEvent()
    for ctx in bc.window.pendingCanvasCtls:
      ctx.ps.sclose()
      ctx.ps = nil
    bc.window.pendingCanvasCtls.setLen(0)
  for handle in bc.handles:
    if handle.hasTask(bcGetTitle):
      handle.resolveTask(bcGetTitle, bc.document.title)
    if handle.hasTask(bcLoad):
      if bc.config.headless == hmTrue and bc.headlessMustWait():
        #TODO might want to move this to handle too
        bc.headlessLoading = true
      else:
        bc.resolveLoad(handle, 0, 0)

proc sheetsLoaded(bc: BufferContext) =
  if bc.window.loadedImageNum < bc.window.remoteImageNum:
    bc.maybeReshape()
    bc.state = bsLoadingImages
    for handle in bc.handles:
      if handle.hasTask(bcLoad):
        bc.resolveLoad(handle, bc.window.loadedImageNum,
          bc.window.remoteImageNum)
  else:
    bc.imagesLoaded()

proc sheetLoaded(bc: RootRef) {.exportc: "cha_$1".} =
  let bc = BufferContext(bc)
  if bc.state == bsLoadingStyle:
    for handle in bc.handles:
      if handle.hasTask(bcLoad):
        bc.resolveLoad(handle, bc.window.loadedSheetNum,
          bc.window.remoteSheetNum)
    if bc.window.loadedSheetNum == bc.window.remoteSheetNum:
      bc.sheetsLoaded()

proc imageLoaded(bc: RootRef) {.exportc: "cha_$1".} =
  let bc = BufferContext(bc)
  for handle in bc.handles:
    if bc.state == bsLoadingImages and handle.hasTask(bcLoad):
      bc.resolveLoad(handle, bc.window.loadedImageNum,
        bc.window.remoteImageNum)
    if handle.hasTask(bcToggleImages):
      handle.resolveTask(bcToggleImages, bc.config.images)
  if bc.window.loadedImageNum == bc.window.remoteImageNum:
    if bc.state == bsLoadingImages:
      bc.imagesLoaded()
    elif bc.state == bsLoaded:
      bc.maybeReshape()

# Returns:
# * -1 if loading is done
# * a positive number for reporting the number of bytes loaded and that the page
#   has been partially rendered.
proc load(bc: BufferContext; handle: PagerHandle): LoadResult {.
    proxy: pfTask.} =
  var n = 0'u64
  var len = 0'u64
  let bs = bc.state
  case bs
  of bsLoaded:
    if bc.config.headless == hmTrue and bc.headlessMustWait():
      # suppress load event until all scripts have finished
      # (obviously, this might never happen)
      bc.savetask = true
      bc.headlessLoading = true
  of bsLoadingImages:
    n = bc.window.loadedImageNum
    len = bc.window.remoteImageNum
  of bsLoadingStyle:
    n = bc.window.loadedSheetNum
    len = bc.window.remoteSheetNum
  of bsLoadingPage:
    n = bc.bytesRead
    #TODO the problem here is that content-length is for compressed size,
    # but we already uncompress inside CGI so it's impossible to compare
    # the two
    # probably we'll need some reporting mechanism in BGI
    if n > handle.reportedLoad.n:
      bc.maybeReshape(suppressFouc = true)
  let old = handle.reportedLoad
  let res = (n: n, len: len, bs: bs)
  if bs != bsLoaded and old.bs == bs and n == old.n:
    # drop this result, resolve in onload instead
    bc.savetask = true
  else:
    handle.reportedLoad = res
  res

proc onload(bc: BufferContext; data: InputData) =
  if bc.state != bsLoadingPage:
    # We've been called from onError, but we've already seen EOF here.
    # Nothing to do.
    return
  var reprocess = false
  var iq {.noinit.}: array[BufferSize, uint8]
  var n = 0
  while true:
    if not reprocess:
      n = data.stream.read(iq)
      if n < 0:
        break
      bc.bytesRead += uint64(n)
    if n != 0:
      if not bc.processData(iq.toOpenArray(0, n - 1)):
        if not bc.firstBufferRead:
          reprocess = true
          continue
        if bc.rewind(data, 0):
          continue
      bc.firstBufferRead = true
      reprocess = false
    else: # EOF
      bc.finishLoad(data)
      if bc.window.loadedSheetNum < bc.window.remoteSheetNum:
        bc.state = bsLoadingStyle
        for handle in bc.handles:
          if handle.hasTask(bcLoad):
            bc.resolveLoad(handle, bc.window.loadedSheetNum,
              bc.window.remoteSheetNum)
      else:
        bc.sheetsLoaded()
      return # skip incr render
  # incremental rendering: only if we cannot read the entire stream in one
  # pass
  if bc.config.headless == hmFalse:
    for handle in bc.handles:
      if handle.hasTask(bcLoad):
        # only makes sense when not in dump mode (and the user has requested
        # a load)
        bc.maybeReshape(suppressFouc = true)
        if handle.hasTask(bcGetTitle):
          handle.resolveTask(bcGetTitle, bc.document.title)
        bc.resolveLoad(handle, bc.bytesRead, 0) #TODO content-length

proc getTitle(bc: BufferContext; handle: PagerHandle): Str {.proxy: pfTask.} =
  if bc.document != nil:
    let title = bc.document.findFirst(ttTitle)
    if title != nil:
      return title.asParentNode.childTextContent.stripAndCollapse()
    if bc.state == bsLoaded:
      return str("") # title no longer expected
  bc.savetask = true
  return str("")

proc forceReshape(bc: BufferContext; handle: PagerHandle) {.proxy.} =
  if bc.document != nil and bc.document.documentElement != nil:
    bc.document.documentElement.invalidate()
  bc.rootBox = nil
  if bc.document != nil:
    bc.document.invalid = true
  bc.maybeReshape()

proc windowChange(bc: BufferContext; handle: PagerHandle;
    attrs: WindowAttributes; x, y: int): PagePos {.proxy.} =
  let element = bc.getCursorElement(x, y)
  let box = if element != nil: CSSBox(element.box) else: nil
  let offset = if box != nil: box.render.offset else: offset(0'lu, 0'lu)
  let ppc = attrs.ppc.toLUnit()
  let ppl = attrs.ppl.toLUnit()
  let dx = x - (offset.x div ppc).toInt()
  let dy = y - (offset.y div ppl).toInt()
  bc.attrs = attrs
  bc.window.windowChange()
  bc.maybeReshape()
  if element != nil and element.box != nil:
    let offset = CSSBox(element.box).render.offset
    let x = (offset.x div ppc).toInt() + dx
    let y = (offset.y div ppl).toInt() + dy
    return (x, y)
  return (x, y)

proc cancel(bc: BufferContext; handle: PagerHandle) {.proxy.} =
  if bc.state == bsLoaded:
    return
  for it in bc.loader.data:
    if it of PagerHandle:
      continue
    bc.loader.unregister(it)
    it.stream.sclose()
    if it of InputData:
      bc.loader.removeCachedItem(bc.cacheId)
      bc.cacheId = -1
      bc.outputId = -1
      bc.htmlParser.finish()
  bc.document.readyState = rsInteractive
  bc.state = bsLoaded
  bc.maybeReshape()

proc serializePlainTextFormData(kvs: seq[(Str, Str)]): Str =
  var buf = initGrowbuf()
  for (name, value) in kvs:
    buf.addM(name, '=', value, "\r\n")
  buf.toStr()

proc getOutputEncoding(charset: Charset): Charset =
  if charset in {csReplacement, csUtf16be, csUtf16le}:
    return csUtf8
  return charset

proc pickCharset(form: HTMLFormElement): Charset =
  if form.asElement.attrb(satAcceptCharset):
    let input = form.asElement.attr(satAcceptCharset)
    for label in input.split(AsciiWhitespace):
      let charset = getCharset(label)
      if charset != csUnknown:
        return charset.getOutputEncoding()
    return csUtf8
  return form.asNode.document.charset.getOutputEncoding()

# https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#multipart/form-data-encoding-algorithm
proc makeCRLF(s: Str): Str =
  var buf = initGrowbufOfCap(s.len)
  var i = 0
  let L = s.len - 1
  while i < L:
    let c1 = s[i]
    let c2 = s[i + 1]
    buf &= c1
    if c1 == '\r' and c2 != '\n':
      buf &= '\n'
    elif c1 != '\r' and c2 == '\n':
      buf &= '\r'
      buf &= '\n'
      inc i
    inc i
  if i < s.len:
    if s[i] == '\r':
      buf &= '\r'
      buf &= '\n'
    else:
      buf &= s[i]
  buf.toStr()

proc toNameValuePairs(list: seq[FormDataEntry]): seq[tuple[name, value: Str]] =
  var pairs = newSeq[tuple[name, value: Str]]()
  for entry in list:
    if entry.isstr:
      pairs.add((entry.name, entry.svalue))
    else:
      pairs.add((entry.name, entry.name))
  pairs

# entryList is consumed
proc makeFormRequest(bc: BufferContext; parsedAction: URL;
    httpMethod: HttpMethod; entryList: var seq[FormDataEntry];
    enctype: FormEncodingType; charset: Charset): Request =
  chaAssert httpMethod in {hmGet, hmPost}
  case parsedAction.schemeType
  of stFtp, stJavascript:
    return newRequest(parsedAction) # get action URL
  of stData:
    if httpMethod == hmGet:
      # mutate action URL
      let kvlist = entryList.toNameValuePairs()
      parsedAction.setSearch(serializeFormURLEncoded(kvlist, charset,
        questionMark = true))
      return newRequest(parsedAction, httpMethod)
    return newRequest(parsedAction) # get action URL
  of stMailto:
    if httpMethod == hmGet:
      # mailWithHeaders
      let kvlist = entryList.toNameValuePairs()
      parsedAction.setSearch(serializeFormURLEncoded(kvlist, charset,
        spaceAsPlus = false, questionMark = true))
      return newRequest(parsedAction, httpMethod)
    # mail as body
    let kvlist = entryList.toNameValuePairs()
    let body = if enctype == fetTextPlain:
      percentEncode(serializePlainTextFormData(kvlist), PathPercentEncodeSet)
    else:
      serializeFormURLEncoded(kvlist, charset)
    var search = initGrowbufSink(move(parsedAction.search))
    if search == "":
      search &= '?'
    if search.len > 1:
      search &= '&'
    search &= "body="
    search &= body
    parsedAction.search = search.toStr()
    return newRequest(parsedAction, httpMethod)
  else:
    if httpMethod == hmGet:
      # mutate action URL
      let kvlist = entryList.toNameValuePairs()
      let search = serializeFormURLEncoded(kvlist, charset,
        questionMark = true)
      parsedAction.setSearch(search)
      return newRequest(parsedAction, httpMethod)
    # submit as entity body
    var contentType = enctype.toStr()
    let body = case enctype
    of fetUrlencoded:
      let kvlist = entryList.toNameValuePairs()
      RequestBody(t: rbtString, s: serializeFormURLEncoded(kvlist, charset))
    of fetMultipart:
      let formData = newFormData0(bc.window.urandom)
      if formData == nil:
        return Request(nil)
      formData.entries = move(entryList)
      for entry in formData.entries.mitems:
        if charset != csUtf8:
          entry.name = entry.name.encodeAll(charset)
          if entry.isstr:
            entry.svalue = entry.svalue.encodeAll(charset)
        entry.name = makeCRLF(entry.name)
      contentType = formData.getContentType()
      RequestBody(t: rbtMultipart, multipart: formData)
    of fetTextPlain:
      let kvlist = entryList.toNameValuePairs()
      var text = serializePlainTextFormData(kvlist)
      if charset != csUtf8:
        text = text.encodeAll(charset)
      RequestBody(t: rbtString, s: text)
    let headers = newHeaders(hgRequest, @{
      byteStr("Content-Type"): contentType.asByteString
    })
    return newRequest(parsedAction, httpMethod, headers, body)

proc baseURL(bc: BufferContext): URL =
  return bc.document.baseURL

proc evalJSURL(bc: BufferContext; url: URL; contentType: Str): URL =
  if bc.config.scripting == smFalse:
    return URL(nil)
  let surl = url.toStr()
  let source = surl.substr("javascript:".len).percentDecode()
  let ctx = bc.window.jsctx
  let val = ctx.eval(source, bc.baseURL.toStr(), JS_EVAL_TYPE_GLOBAL)
  if JS_IsException(val.vc):
    bc.window.console.writeException(ctx)
    return URL(nil) # error
  if JS_IsUndefined(val.vc):
    # maybe JS wants to go somewhere?
    return move(bc.navigateUrl)
  var res: Str
  let code = ctx.fromJSFree(val, res)
  bc.maybeReshape()
  if code == fjErr:
    return URL(nil)
  # Navigate to result.
  return parseURL0(initStrM("data:", contentType, ',', res))

# https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#form-submission-algorithm
proc submitForm(bc: BufferContext; form: HTMLFormElement;
    submitter: HTMLElement; jsSubmitCall = false): Request =
  if form.constructingEntryList:
    return Request(nil)
  if not jsSubmitCall and bc.config.scripting != smFalse:
    if form.firing:
      return Request(nil)
    form.firing = true
    #TODO user validity/validity constraints
    let jsSubmitter = if submitter != form:
      submitter.asEventTarget
    else:
      EventTarget(nil)
    let event = newSubmitEvent(satSubmit.view(), SubmitEventInit(
      submitter: EventTargetHTMLElement(jsSubmitter),
      bubbles: true,
      cancelable: true
    )).asEvent
    if event != nil:
      event.setTrusted()
      let canceled = bc.window.jsctx.dispatch(form.asEventTarget, event)
      form.firing = false
      if canceled:
        return Request(nil)
  let charset = form.pickCharset()
  var entryList = form.constructEntryList(submitter, charset)
  let subAction = submitter.asElement.getFormAction()
  let document = form.asNode.document
  let action = if subAction != "":
    subAction
  else:
    document.url.toStr()
  let parsedAction = document.parseURL0(action)
  if parsedAction == nil:
    return Request(nil)
  let enctype = submitter.asElement.getFormEnctype()
  let formMethod = submitter.asElement.getFormMethod()
  let httpMethod = case formMethod
  of fmDialog: return Request(nil) #TODO
  of fmGet: hmGet
  of fmPost: hmPost
  #let target = if submitter.isSubmitButton() and submitter.attrb("formtarget"):
  #  submitter.attr("formtarget")
  #else:
  #  submitter.target()
  #let noopener = true #TODO
  return bc.makeFormRequest(parsedAction, httpMethod, entryList, enctype,
    charset)

# like submitForm, but also executes JS; use it on click only
proc submitFormClick(bc: BufferContext; form: HTMLFormElement;
    submitter: HTMLElement; jsSubmitCall = false): Request =
  let request = bc.submitForm(form, submitter, jsSubmitCall)
  if request != nil and request.url.schemeType == stJavascript:
    let url = bc.evalJSURL(request.url, str("text/plain"))
    if url == nil:
      return Request(nil)
    return newRequest(url, hmGet)
  return request

proc setFocus(bc: BufferContext; e: Element) =
  bc.document.setFocus(e)
  bc.maybeReshape()

proc restoreFocus(bc: BufferContext) =
  bc.document.setFocus(Element(nil))
  bc.maybeReshape()

proc implicitSubmit(bc: BufferContext; input: HTMLInputElement): Request =
  let form = input.form
  if form != nil and form.canSubmitImplicitly():
    return bc.submitFormClick(form, form.asHTMLElement)
  return Request(nil)

proc updateInput(bc: BufferContext; element: Element; s: Str;
    isFile: bool) =
  if bc.config.scripting != smFalse:
    let window = bc.window
    if isFile:
      window.fireEvent(satInput, element.asEventTarget, bubbles = true,
        cancelable = true)
    else:
      let inputEvent = newInputEvent(satInput.view(),
        InputEventInit(
          data: DOMStringNil(StrNil(s)),
          inputType: DOMString(str("insertText")),
          bubbles: true,
          cancelable: true
        )
      ).asEvent
      if inputEvent != nil:
        inputEvent.setTrusted()
        window.fireEvent(inputEvent, element.asEventTarget)
    bc.window.fireEvent(satChange, element.asEventTarget, bubbles = true,
      cancelable = true)
  bc.maybeReshape()

proc readSuccess0(bc: BufferContext; s: Str; fd: cint): Request =
  if bc.document.focus != nil:
    let focus = bc.document.focus
    bc.restoreFocus()
    case focus.tagType
    of ttInput:
      let input = HTMLInputElement(focus)
      case input.inputType
      of itFile:
        let file = newWebFile(s, fd)
        input.addFile(file)
      else:
        input.setValue(s)
      bc.updateInput(focus, s, input.inputType == itFile)
      return bc.implicitSubmit(input)
    of ttTextarea:
      let textarea = HTMLTextAreaElement(focus)
      textarea.setValue(s.asDOMString)
      if bc.config.scripting != smFalse:
        bc.window.fireEvent(satChange, textarea.asEventTarget, bubbles = true,
          cancelable = true)
      bc.updateInput(focus, s, isFile = false)
    else: discard
  return Request(nil)

proc readSuccessCmd(bc: BufferContext; handle: PagerHandle; r: var PacketReader;
    packetid: int): CommandResult =
  var s: Str
  var hasfd: bool
  r.assert(r.sread(s))
  r.assert(r.sread(hasfd))
  let fd = if hasfd: r.recvFd().get(-1) else: -1
  let request = bc.readSuccess0(s, fd)
  let clickResult = initClickResult(request)
  handle.stream.withPacketWriterReturnEOF w:
    w.swrite(packetid)
    w.swrite(clickResult)
  cmdrDone

proc click(bc: BufferContext; label: HTMLLabelElement): ClickResult =
  let control = label.control
  if control != nil:
    return bc.click(control.asElement)
  return initClickResult()

proc click(bc: BufferContext; select: HTMLSelectElement): ClickResult =
  if select.asElement.attrb(satMultiple):
    return initClickResult()
  bc.setFocus(select.asElement)
  var options: seq[SelectOption] = @[]
  var selected = -1
  var i = 0
  for option in select.options:
    #TODO: add nop options for each optgroup
    let text = option.asNode.textContent
    options.add(SelectOption(s: text.asStr.stripAndCollapse()))
    if selected == -1 and option.selected:
      selected = i
    inc i
  return initClickResult(move(options), selected)

proc click(bc: BufferContext; anchor: HTMLAnchorElement): ClickResult =
  bc.restoreFocus()
  if url := anchor.asElement.reinitURL():
    if url.schemeType == stJavascript:
      url = bc.evalJSURL(url, str("text/html"))
      if url == nil:
        return initClickResult()
    if bc.window.history != nil:
      bc.window.history.addRaw(url.toStr())
      #TODO we should invalidate all anchors, but looping through all
      # elements is too slow...
      anchor.flags.incl(efVisited)
      anchor.asElement.invalidate()
      bc.maybeReshape()
    return initClickResult(newRequest(url, hmGet))
  return initClickResult()

proc click(bc: BufferContext; option: HTMLOptionElement): ClickResult =
  let select = option.select
  if select != nil:
    if select.asElement.attrb(satMultiple):
      option.setSelected(not option.selected)
      if bc.config.scripting != smFalse:
        bc.window.fireEvent(satChange, select.asEventTarget, bubbles = true,
          cancelable = true)
      bc.maybeReshape()
      return initClickResult()
    return bc.click(select)
  return initClickResult()

proc click(bc: BufferContext; button: HTMLButtonElement): ClickResult =
  if button.form != nil:
    case button.buttonType
    of btSubmit:
      let open = bc.submitFormClick(button.form, button.asHTMLElement)
      bc.setFocus(button.asElement)
      return initClickResult(open)
    of btReset:
      button.form.resetForm(nil)
    of btButton: discard
    bc.setFocus(button.asElement)
  return initClickResult()

proc click(bc: BufferContext; textarea: HTMLTextAreaElement): ClickResult =
  bc.setFocus(textarea.asElement)
  ClickResult(t: crtReadArea, value: textarea.value.asStr)

proc click(bc: BufferContext; audio: HTMLAudioElement): ClickResult =
  bc.restoreFocus()
  let (src, contentType) = audio.asHTMLElement.getSrc()
  if src != "":
    let url = audio.asNode.document.parseURL0(src)
    if url != nil:
      return initClickResult(newRequest(url), contentType)
  return initClickResult()

proc click(bc: BufferContext; video: HTMLVideoElement): ClickResult =
  bc.restoreFocus()
  let (src, contentType) = video.asHTMLElement.getSrc()
  if src != "":
    let url = video.asNode.document.parseURL0(src)
    if url != nil:
      return initClickResult(newRequest(url), contentType)
  return initClickResult()

# Used for frame, ifframe
proc clickFrame(bc: BufferContext; frame: Element): ClickResult =
  bc.restoreFocus()
  let src = frame.attr(satSrc)
  if src != "":
    let url = frame.asNode.document.parseURL0(src)
    if url != nil:
      return initClickResult(newRequest(url))
  return initClickResult()

const InputTypePrompt = [
  itText: "TEXT",
  itButton: "",
  itCheckbox: "",
  itColor: "Color",
  itDate: "Date",
  itDatetimeLocal: "Local date/time",
  itEmail: "E-Mail",
  itFile: "",
  itHidden: "",
  itImage: "Image",
  itMonth: "Month",
  itNumber: "Number",
  itPassword: "Password",
  itRadio: "Radio",
  itRange: "Range",
  itReset: "",
  itSearch: "Search",
  itSubmit: "",
  itTel: "Telephone number",
  itTime: "Time",
  itURL: "URL input",
  itWeek: "Week"
]

proc click(bc: BufferContext; input: HTMLInputElement): ClickResult =
  bc.restoreFocus()
  return case input.inputType
  of itFile:
    #TODO we should somehow extract the path name from the current file
    bc.setFocus(input.asElement)
    ClickResult(t: crtReadFile)
  of itCheckbox:
    input.setChecked(not input.checked)
    if bc.config.scripting != smFalse:
      # Note: not an InputEvent.
      bc.window.fireEvent(satInput, input.asEventTarget, bubbles = true,
        cancelable = true)
      bc.window.fireEvent(satChange, input.asEventTarget, bubbles = true,
        cancelable = true)
    bc.maybeReshape()
    initClickResult()
  of itRadio:
    let wasChecked = input.checked
    input.setChecked(true)
    if not wasChecked and bc.config.scripting != smFalse:
      # See above.
      bc.window.fireEvent(satInput, input.asEventTarget, bubbles = true,
        cancelable = true)
      bc.window.fireEvent(satChange, input.asEventTarget, bubbles = true,
        cancelable = true)
    bc.maybeReshape()
    initClickResult()
  of itReset:
    if input.form != nil:
      input.form.resetForm(nil)
      bc.maybeReshape()
    initClickResult()
  of itSubmit, itButton:
    if input.form != nil:
      return initClickResult(bc.submitFormClick(input.form,
        input.asHTMLElement))
    initClickResult()
  else:
    # default is text.
    var prompt = initGrowbuf(InputTypePrompt[input.inputType])
    if input.inputType == itRange:
      prompt.addM(" (", input.asElement.attr(satMin), "..",
        input.asElement.attr(satMax), ')')
    prompt &= ": "
    bc.setFocus(input.asElement)
    if input.inputType == itPassword:
      ClickResult(t: crtReadPassword, prompt: prompt.toStr(),
        value: input.value)
    else:
      ClickResult(t: crtReadText, prompt: prompt.toStr(), value: input.value)

proc click(bc: BufferContext; clickable: Element): ClickResult =
  case clickable.tagType
  of ttLabel:
    return bc.click(HTMLLabelElement(clickable))
  of ttSelect:
    return bc.click(HTMLSelectElement(clickable))
  of ttA:
    return bc.click(HTMLAnchorElement(clickable))
  of ttOption:
    return bc.click(HTMLOptionElement(clickable))
  of ttButton:
    return bc.click(HTMLButtonElement(clickable))
  of ttTextarea:
    return bc.click(HTMLTextAreaElement(clickable))
  of ttInput:
    return bc.click(HTMLInputElement(clickable))
  of ttAudio:
    return bc.click(HTMLAudioElement(clickable))
  of ttVideo:
    return bc.click(HTMLVideoElement(clickable))
  of ttSummary:
    HTMLElement(clickable).clickSummary(bc.window.jsctx)
    bc.restoreFocus()
    return ClickResult()
  of ttIframe, ttFrame:
    return bc.clickFrame(clickable)
  else:
    bc.restoreFocus()
    return ClickResult()

proc initMouseEventInit(bc: BufferContext; button: int16; buttons: uint16;
    x, y, detail: int): MouseEventInit =
  let x = if bc.config.scripting == smApp and x <= int32.high div bc.attrs.ppc:
    int32(x * bc.attrs.ppc)
  else:
    0
  let y = if bc.config.scripting == smApp and y <= int32.high div bc.attrs.ppl:
    int32(y * bc.attrs.ppl)
  else:
    0
  MouseEventInit(
    bubbles: true,
    cancelable: true,
    button: button,
    buttons: buttons,
    view: EventTargetWindowNull(bc.window),
    clientX: x,
    clientY: y,
    screenX: x,
    screenY: y,
    detail: int32(clamp(detail, 0, int32.high))
  )

proc click(bc: BufferContext; handle: PagerHandle;
    cursorx, cursory, n: int): ClickResult {.proxy.} =
  if bc.lines.len <= cursory: return ClickResult()
  var canceled = false
  let clickable = bc.getCursorClickable(cursorx, cursory)
  if bc.config.scripting != smFalse:
    let element = bc.getCursorElement(cursorx, cursory)
    if element != nil:
      bc.clickResult = initClickResult()
      let window = bc.window
      let init = bc.initMouseEventInit(0, 0, cursorx, cursory, n)
      let event = newMouseEvent(satClick.view(), init).asEvent
      if event != nil:
        event.setTrusted()
        canceled = window.jsctx.dispatch(element.asEventTarget, event)
        if n == 2:
          let init = bc.initMouseEventInit(0, 0, cursorx, cursory, n)
          let event = newMouseEvent(satDblclick.view(), init).asEvent
          if event != nil:
            event.setTrusted()
            discard window.jsctx.dispatch(element.asEventTarget, event)
      bc.maybeReshape()
      if bc.clickResult.t != crtNone:
        return bc.clickResult
  let url = move(bc.navigateUrl)
  if not canceled and clickable != nil:
    return bc.click(clickable)
  if url != nil:
    return initClickResult(newRequest(url, hmGet))
  return initClickResult()

proc clickCallback(bc: RootRef; element: HTMLElement) {.exportc: "cha_$1".} =
  let bc = BufferContext(bc)
  #TODO not sure if this is the right behavior for app mode.
  # (for normal mode it's the right design, I think.)
  bc.clickResult = bc.click(element.asElement)

proc contextMenu(bc: BufferContext; handle: PagerHandle;
    cursorx, cursory: int): bool {.proxy.} =
  var canceled = false
  if bc.config.scripting != smFalse:
    let element = bc.getCursorElement(cursorx, cursory)
    if element != nil:
      bc.clickResult = initClickResult()
      let window = bc.window
      let init = bc.initMouseEventInit(2, 2, cursorx, cursory, 1)
      let event = newMouseEvent(satContextmenu.view(), init).asEvent
      if event != nil:
        event.setTrusted()
        canceled = window.jsctx.dispatch(element.asEventTarget, event)
      bc.maybeReshape()
  canceled

proc select(bc: BufferContext; handle: PagerHandle; selected: int32):
    ClickResult {.proxy.} =
  let select = bc.document.focus as HTMLSelectElement
  if select != nil:
    if selected != -1 and select.selectedIndex != selected:
      select.setSelectedIndex(selected)
      if bc.config.scripting != smFalse:
        bc.window.fireEvent(satChange, select.asEventTarget, bubbles = true,
          cancelable = true)
    bc.restoreFocus()
    bc.maybeReshape()
  return initClickResult()

proc readCanceled(bc: BufferContext; handle: PagerHandle) {.proxy.} =
  bc.restoreFocus()

# hack: avoid writing element in FormatCell by hand-rolling a serialization
# function that matches SimpleFlexibleLine
# (TODO: elements really don't belong in FormatCell...)
proc swrite(w: var PacketWriter; x: FlexibleLine) =
  w.swrite(x.str.toOpenArray())
  w.swrite(x.formats.len)
  for f in x.formats:
    w.swrite(f.format)
    w.swrite(f.pos)

proc getLinesCmd(bc: BufferContext; handle: PagerHandle; r: var PacketReader;
    packetid: int): CommandResult =
  var slice: Slice[int]
  r.assert(r.sread(slice))
  if slice.b < 0 or slice.b > bc.lines.high:
    slice.b = bc.lines.high
  handle.stream.withPacketWriterReturnEOF w:
    w.swrite(packetid)
    w.swrite(slice.a) # lineShift
    w.swrite(bc.lines.len) # numLines
    w.swrite(bc.bgcolor) # bgcolor
    w.swrite(slice.len) # lines.len
    for y in slice: # lines.data
      w.swrite(bc.lines[y])
    var images: seq[PosBitmap]
    if bc.config.images:
      let ppl = bc.attrs.ppl
      for image in bc.images:
        let ey = image.y + (image.height + ppl - 1) div ppl # ceil
        if image.width > 0 and image.height > 0 and
            image.y <= slice.b and ey >= slice.a:
          images.add(image)
    w.swrite(images) # images
  cmdrDone

proc getSelectionText(bc: BufferContext; handle: PagerHandle;
    sx, sy, ex, ey: int; t: SelectionType): Str {.proxy.} =
  var s = initGrowbuf()
  let sy = max(sy, 0)
  let ey = min(bc.lines.high, ey)
  case t
  of stNormal:
    if sy == ey:
      let si = bc.lines[sy].str.toOpenArray().findColBytes(sx)
      let ei = bc.lines[ey].str.toOpenArray().findColBytes(ex + 1, sx, si) - 1
      s.addExpandPUATabsHard(bc.lines[sy].str.toOpenArray(si, ei))
    else:
      let si = bc.lines[sy].str.toOpenArray().findColBytes(sx)
      let ei = bc.lines[ey].str.toOpenArray().findColBytes(ex + 1) - 1
      s.addExpandPUATabsHard(bc.lines[sy].str
        .toOpenArray(si, bc.lines[sy].str.high))
      s &= '\n'
      for y in sy + 1 .. ey - 1:
        s.addExpandPUATabsHard(bc.lines[y].str.toOpenArray())
        s &= '\n'
      s.addExpandPUATabsHard(bc.lines[ey].str.toOpenArray(0, ei))
  of stBlock:
    for y in sy .. ey:
      let si = bc.lines[y].str.toOpenArray().findColBytes(sx)
      let ei = bc.lines[y].str.toOpenArray().findColBytes(ex + 1, sx, si) - 1
      if y > sy:
        s &= '\n'
      s.addExpandPUATabsHard(bc.lines[y].str.toOpenArray(si, ei))
  of stLine:
    for y in sy .. ey:
      if y > sy:
        s &= '\n'
      s.addExpandPUATabsHard(bc.lines[y].str.toOpenArray())
  s.toStr()

proc getLinks(bc: BufferContext; handle: PagerHandle): seq[Str] {.proxy.} =
  var res = newSeq[Str]()
  if bc.document != nil:
    for element in bc.window.displayedElements:
      if element.tagType == ttA and element.attrb(satHref):
        if url := element.reinitURL():
          res.add(url.toStr())
        else:
          res.add(element.attr(satHref))
  move(res)

proc onReshape(bc: BufferContext; handle: PagerHandle) {.proxy: pfTask.} =
  if handle.onReshapeImmediately:
    # We got a reshape before the container even asked us for the event.
    # This variable prevents the race that would otherwise occur if
    # the buffer were to be reshaped between two onReshape requests.
    handle.onReshapeImmediately = false
    return
  chaAssert handle.tasks[bcOnReshape] == 0
  bc.savetask = true

proc markURL(bc: BufferContext; handle: PagerHandle) {.proxy.} =
  if bc.document == nil:
    return
  let body = bc.document.findFirst(ttBody)
  if body == nil:
    return
  let rebuf = block:
    var buf = initGrowbuf('(')
    for i, scheme in bc.schemes.mypairs:
      if i > 0:
        buf &= '|'
      buf &= scheme
    buf &= r"):(//[\w%:.-]+)?[\w/@%:.~-]*\??[\w%:~.=&-]*#?[\w:~.=-]*[\w/~=-]"
    buf.toStr()
  var regex: Regex
  chaAssert compileRegex(rebuf, {LRE_FLAG_GLOBAL}, regex)
  # Dummy element for the fragment parsing algorithm. We can't just use parent
  # there, because e.g. plaintext would not parse the text correctly.
  let ctx = bc.window.jsctx
  let html = bc.document.newHTMLElement(ctx, ttDiv)
  var stack = @[body]
  while stack.len > 0:
    let element = stack.pop()
    var texts = newSeq[Text]()
    var lastText: Text
    for node in element.asParentNode.safeChildList:
      if (let text = node as Text; text != nil):
        if lastText != nil:
          lastText.data.asStr &= text.data.asStr
          text.asNode.remove(ctx)
        else:
          texts.add(text)
          lastText = text
      elif (let element = node as HTMLElement; element != nil):
        if element.tagType in {ttNobr, ttWbr}:
          element.asNode.remove(ctx)
        elif element.tagType notin {ttHead, ttScript, ttStyle, ttA}:
          stack.add(element)
          lastText = Text(nil)
        else:
          lastText = Text(nil)
      else:
        lastText = Text(nil)
    for text in texts:
      var data = initGrowbuf()
      var j = 0
      for cap in regex.matchCap(text.data.toOpenArray(), 0):
        let capLen = cap.e - cap.s
        while j < cap.s:
          case (let c = text.data.asStr[j]; c)
          of '<':
            data &= "&lt;"
          of '>':
            data &= "&gt;"
          of '\'':
            data &= "&apos;"
          of '"':
            data &= "&quot;"
          of '&':
            data &= "&amp;"
          else:
            data &= c
          inc j
        let hi = j + capLen - 1
        data &= "<a href=\""
        data &= text.data.asStr.toOpenArray(j, hi)
        data &= "\">"
        data &= text.data.asStr.toOpenArray(j, hi).htmlEscape()
        data &= "</a>"
        j += capLen
      if data.len > 0:
        while j < text.data.len:
          case (let c = text.data.asStr[j]; c)
          of '<': data &= "&lt;"
          of '>': data &= "&gt;"
          of '\'': data &= "&apos;"
          of '"': data &= "&quot;"
          of '&': data &= "&amp;"
          else: data &= c
          inc j
        let replacement = ctx.parseFragment(html.asParentNode,
          data.toOpenArray())
        if replacement != nil:
          discard element.asParentNode.replaceChildWith(ctx, text.asNode,
            replacement.asNode)
  bc.maybeReshape()

proc toggleImages(bc: BufferContext; handle: PagerHandle): bool {.
    proxy: pfTask.} =
  bc.config.images = not bc.config.images
  bc.window.settings.images = bc.config.images
  bc.window.svgCache.clear()
  for element in bc.document.asParentNode.descendants:
    if (let img = element as HTMLImageElement; img != nil):
      bc.window.loadImage(img)
    elif (let svg = element as SVGSVGElement; svg != nil):
      bc.window.loadSVG(svg)
  if not bc.config.images or bc.window.remoteImageNum == 0:
    # if images were enabled, we reshape after imageLoaded (unless there
    # are no images at all)
    bc.maybeReshape()
  else:
    bc.savetask = true
  return bc.config.images

proc findLeaf(box: CSSBox; element: Element): CSSBox =
  for it in box.children:
    if it.element == element or
        it.element.asNode.parentNode == element and
        not it.element.isClickable():
      let box = it.findLeaf(it.element)
      if box.computed{"visibility"} == VisibilityVisible and
          box of InlineTextBox:
        return box
  return box

proc showHints(bc: BufferContext; handle: PagerHandle; sx, sy, ex, ey: int):
    HintResult {.proxy.} =
  var hints = HintResult.default
  bc.maybeReshape()
  let ppc = bc.attrs.ppc.toLUnit()
  let ppl = bc.attrs.ppl.toLUnit()
  let so = offset(x = sx.toLUnit() * ppc, y = sy.toLUnit() * ppl)
  let eo = offset(x = ex.toLUnit() * ppc, y = ey.toLUnit() * ppl)
  for element in bc.window.displayedElements:
    if element.box != nil and element.isClickable():
      let box = CSSBox(element.box).findLeaf(element)
      let offset = box.render.offset
      if offset >= so and offset < eo:
        hints.add(CursorXY(
          x: (offset.x div ppc).toInt(),
          y: (offset.y div ppl).toInt()
        ))
        element.setHint(true)
  bc.nhints = hints.len
  bc.maybeReshape()
  move(hints)

proc submitForm(bc: BufferContext; handle: PagerHandle; cursorx, cursory: int):
    ClickResult {.proxy.} =
  var element = bc.getCursorElement(cursorx, cursory)
  var form: HTMLFormElement
  while element != nil:
    form = element as HTMLFormElement
    if form != nil:
      break
    if (let fae = element as FormAssociatedElement; fae != nil):
      form = fae.form
      break
    element = element.asNode.parentElement
  if form == nil:
    return ClickResult()
  #TODO maybe use element as submitter?
  let open = bc.submitFormClick(form, form.asHTMLElement)
  return initClickResult(open)

proc hideHints(bc: BufferContext; handle: PagerHandle) {.proxy.} =
  for element in bc.window.document.asParentNode.elementDescendants:
    element.setHint(false)
  bc.maybeReshape()

# Note: these functions are automatically generated by the .proxy macro.
const ProxyMap = [
  bcCancel: cancelCmd,
  bcCheckRefresh: checkRefreshCmd,
  bcClick: clickCmd,
  bcClone: cloneCmd,
  bcContextMenu: contextMenuCmd,
  bcFindNextLink: findNextLinkCmd,
  bcFindNextMatch: findNextMatchCmd,
  bcFindNextParagraph: findNextParagraphCmd,
  bcFindPrevLink: findPrevLinkCmd,
  bcFindRevNthLink: findRevNthLinkCmd,
  bcForceReshape: forceReshapeCmd,
  bcGetLines: getLinesCmd,
  bcGetLinks: getLinksCmd,
  bcGetSelectionText: getSelectionTextCmd,
  bcGetTitle: getTitleCmd,
  bcGotoAnchor: gotoAnchorCmd,
  bcHideHints: hideHintsCmd,
  bcLoad: loadCmd,
  bcMarkURL: markURLCmd,
  bcOnReshape: onReshapeCmd,
  bcReadCanceled: readCanceledCmd,
  bcReadSuccess: readSuccessCmd,
  bcSelect: selectCmd,
  bcShowHints: showHintsCmd,
  bcSubmitForm: submitFormCmd,
  bcToggleImages: toggleImagesCmd,
  bcUpdateHover: updateHoverCmd,
  bcWindowChange: windowChangeCmd,
]

proc readCommand(bc: BufferContext; data: PagerHandle): CommandResult =
  var res = cmdrDone
  data.stream.withPacketReader r:
    var cmd: BufferCommand
    var packetid: int
    r.assert(r.sread(cmd))
    r.assert(r.sread(packetid))
    res = ProxyMap[cmd](bc, data, r, packetid)
  do: # EOF, pager died
    return cmdrEOF
  res

proc handleRead(bc: BufferContext; fd: cint): bool =
  if fd in bc.loader.unregistered:
    discard # ignore (see pager handleError for explanation)
  elif (let data = bc.loader.get(fd); data != nil):
    if data of PagerHandle:
      let handle = PagerHandle(data)
      case bc.readCommand(handle)
      of cmdrDone: discard
      of cmdrEOF:
        if not bc.removePagerHandle(handle):
          return false
    elif data of InputData:
      bc.onload(InputData(data))
    else:
      bc.loader.onRead(fd)
  else:
    chaAssert false
  true

proc handleError(bc: BufferContext; fd: cint): bool =
  if fd in bc.loader.unregistered:
    discard # ignore (see pager handleError for explanation)
  elif (let data = bc.loader.get(fd); data != nil):
    if data of InputData:
      bc.onload(InputData(data))
    elif data of PagerHandle:
      if not bc.removePagerHandle(PagerHandle(data)):
        return false
    else:
      if not bc.loader.onError(fd):
        #TODO handle connection error
        chaAssert false, fd.toStr()
  else:
    chaAssert false, fd.toStr()
  true

proc getPollTimeout(bc: BufferContext): cint =
  if bc.config.scripting != smFalse:
    return bc.window.timeouts.sortAndGetTimeout()
  return -1

proc runBuffer(bc: BufferContext) =
  var alive = true
  while alive:
    if bc.headlessLoading and not bc.headlessMustWait():
      bc.headlessLoading = false
      for handle in bc.handles:
        bc.resolveLoad(handle, 0, 0) # already set to bsLoad
    let timeout = bc.getPollTimeout()
    bc.loader.pollData.poll(timeout)
    bc.loader.blockRegister()
    for fd, revents in bc.loader.pollData.events:
      let fd = fd
      if (revents and POLLIN) != 0:
        if not bc.handleRead(fd):
          alive = false
          break
      if (revents and POLLERR) != 0 or (revents and POLLHUP) != 0:
        if not bc.handleError(fd):
          alive = false
          break
    bc.loader.unregistered.setLen(0)
    bc.loader.unblockRegister()
    if bc.config.scripting != smFalse:
      let rt = JS_GetRuntime(bc.window.jsctx)
      discard bc.window.timeouts.run(bc.window.jsctx, bc.window.console)
      while (let task = rt.popTask(); task != nil):
        if task.cb(task.ctx, task.env).isErr:
          #TODO not convinced that this is actually needed
          bc.window.console.error(initStrM("Exception in task from source ",
            task.source, ": ", task.ctx.getExceptionMsg()))
        rt.runMicrotasks()
      bc.maybeReshape(suppressFouc = true)

proc launchBuffer*(rt: JSRuntime; config: BufferConfig; url: sink URL;
    attrs: WindowAttributes; ishtml: bool; charsetStack: sink seq[Charset];
    loader: FileLoader; pstream, istream, urandom: PosixStream; cacheId: int;
    contentType: Str; linkHintChars: sink seq[uint32];
    schemes: sink seq[Str]; history: History) =
  let confidence = if config.charsetOverride == csUnknown:
    ccTentative
  else:
    ccCertain
  var ctx: JSContext
  block:
    let url = move(url) # so the leak check works
    let bc = BufferContext(
      attrs: attrs,
      config: config,
      ishtml: ishtml,
      loader: loader,
      needsBOMSniff: config.charsetOverride == csUnknown,
      charsetStack: charsetStack,
      cacheId: cacheId,
      outputId: -1,
      luctx: LUContext(),
      schemes: schemes
    )
    bc.linkHintChars = new(seq[uint32])
    bc.linkHintChars[] = linkHintChars
    bc.window = newWindow(
      rt,
      config.scripting,
      config.images,
      config.styling,
      config.autofocus,
      config.headless,
      addr bc.attrs,
      loader,
      url,
      urandom,
      config.imageTypes,
      config.userAgent,
      config.referrer,
      contentType,
      history
    )
    bc.window.bc = bc
    bc.charset = bc.charsetStack.pop()
    istream.setBlocking(false)
    bc.loader.put(InputData(stream: istream))
    bc.loader.pollData.register(istream.fd, POLLIN)
    bc.addPagerHandle(pstream)
    bc.initDecoder()
    bc.htmlParser = newHTML5ParserWrapper(bc.window, url, confidence,
      bc.charset)
    if bc.htmlParser == nil:
      discard chaStderr.writeLine("out of memory")
      quit(1)
    bc.document.applyUASheet()
    bc.document.applyUserSheets(bc.config.userStyle)
    bc.runBuffer()
    bc.window.bc = nil # break cycle
    ctx = bc.window.jsctx
  deinitCAtomFactory()
  let rt = JS_GetRuntime(ctx)
  ctx.free()
  rt.free()
  quit(0)

{.pop.} # raises: []
