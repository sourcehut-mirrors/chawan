{.push raises: [].}

import std/posix

import config/config
import config/conftypes
import config/cookie
import config/mimetypes
import css/cell
import css/color
import css/render
import encoding/charset
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import js/fromjs
import js/jsbind
import js/jsnull
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/libregexp
import js/quickjs
import js/tojs
import local/select
import server/blob
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/cowstr
import utils/lrewrap
import utils/opt
import utils/strwidth
import utils/twtstr

type
  BufferCommand* = enum
    bcCancel = "cancel"
    bcCheckRefresh = "checkRefresh"
    bcClick = "click"
    bcClone = "clone"
    bcContextMenu = "contextMenu"
    bcFindNextLink = "findNextLink"
    bcFindNextMatch = "findNextMatch"
    bcFindNextParagraph = "findNextParagraph"
    bcFindPrevLink = "findPrevLink"
    bcFindRevNthLink = "findRevNthLink"
    bcForceReshape = "forceReshape"
    bcGetLines = "getLines"
    bcGetLinks = "getLinks"
    bcGetSelectionText = "getSelectionText"
    bcGetStyleSets = "getStyleSets"
    bcGetTitle = "getTitle"
    bcGotoAnchor = "gotoAnchor"
    bcHideHints = "hideHints"
    bcLoad = "load"
    bcMarkURL = "markURL"
    bcOnReshape = "onReshape"
    bcReadCanceled = "readCanceled"
    bcReadSuccess = "readSuccess"
    bcSelect = "select"
    bcSetStyleSet = "setStyleSet"
    bcShowHints = "showHints"
    bcStop = "stop"
    bcSubmitForm = "submitForm"
    bcToggleImages = "toggleImages"
    bcUpdateHover = "updateHover"
    bcWindowChange = "windowChange"

  HoverType* = enum
    htLink, htTitle, htImage, htCachedImage

  UpdateHoverResult* = seq[tuple[t: HoverType, s: Str]]

  GetValueProc = proc(ctx: JSContext; iface: BufferInterface;
    r: var PacketReader): JSValue {.nimcall, raises: [].}

  BufferIfaceItem = object
    id: int
    fun: JSCallback
    get: GetValueProc

  HighlightType = enum
    hltSearch, hltSelect

  HighlightObj = object
    t: HighlightType
    selectionType: SelectionType
    mouse: bool
    x1: int
    y1: int
    x2: int
    y2: int

  Highlight = JSRef[HighlightObj]

  CachedImageState* = enum
    cisLoading, cisCanceled, cisLoaded

  CachedImage* = ref object
    state*: CachedImageState
    width*: int
    height*: int
    data*: MaybeMappedMemory # mmapped blob of image data
    cacheId*: int # cache id of the file backing "data"
    bmp*: NetworkBitmap
    # Following variables are always 0 in kitty mode; they exist to support
    # sixel cropping.
    # We can easily crop images where we just have to exclude some lines prior
    # to/after the image, but we must re-encode if
    # * offx > 0, dispw < width or
    # * offy % 6 != previous offy % 6 (currently only happens when cell height
    #   is not a multiple of 6).
    offx*: int # same as CanvasImage.offx
    dispw*: int # same as CanvasImage.dispw
    erry*: int # same as CanvasImage.offy % 6
    # whether the image has transparency, *disregarding the last row*
    transparent*: bool
    # length of introducer, raster, palette data before pixel data
    preludeLen*: int
    next: CachedImage

  ImageCache = object
    head: CachedImage
    tail: CachedImage

  BufferState* = enum
    bsLoadingPage = "loadingPage"
    bsLoadingStyle = "loadingStyle"
    bsLoadingImages = "loadingImages"
    bsLoaded = "loaded"

  LoadResult* = tuple
    n: uint64
    len: uint64
    bs: BufferState

  GotoAnchorResult* = object
    x*: int
    y*: int
    focus*: ClickResult

  PagePos* = tuple
    x: int
    y: int

  CursorXY* = object
    x*: int
    y*: int

  #TODO probably this should be PagePos instead
  HintResult* = seq[CursorXY]

  ClickResultType* = enum
    crtNone = "none"
    crtOpen = "open"
    crtReadText = "read-text"
    crtReadPassword = "read-password"
    crtReadArea = "read-area"
    crtReadFile = "read-file"
    crtSelect = "select"

  BufferMatch* = object
    x*: int
    y*: int
    w*: int

  ClickResult* = object
    case t*: ClickResultType
    of crtNone: discard
    of crtOpen:
      open*: Request
      contentType*: Str
    of crtReadArea, crtReadText, crtReadPassword, crtReadFile:
      prompt*: Str
      value*: Str
    of crtSelect:
      options*: seq[SelectOption]
      selected*: int

  SelectionType* = enum
    stNormal = "normal"
    stBlock = "block"
    stLine = "line"

  ProcessHandle* = ref object
    process*: int
    refc*: int

  CursorState = object
    cursor: PagePos
    xend: int
    fromx: int
    fromy: int
    setx: int
    setxrefresh: bool
    setxsave: bool

  BufferConfig* = object
    styling*: bool
    scripting*: ScriptingMode
    images*: bool
    headless*: HeadlessMode
    autofocus*: bool
    markLinks*: bool
    charsetOverride*: Charset
    charsets*: seq[Charset]
    imageTypes*: MimeTypesImages
    userAgent*: Str
    referrer*: Str
    userStyle*: seq[Str]
    authorStyleTitle*: Str

  BufferInitFlag* = enum
    bifSave
    bifHTML # buffer is parsed as HTML (applies for x-htmloutput too)
    bifHistory # buffer should be saved to history
    bifVisited # :visited links are matched when this buffer is
               # target & :visited is matched by this buffer
    bifTailOnLoad # jump to the last line on the next load
    bifCrashed # buffer process no longer available
    bifHasStart # buffer has/had a starting position
    bifPendingStart # buffer will jump to the starting position when possible
    bifPartialStart # starting position was outside the screen on load, so we
                    # jumped to the nearest possible line and are waiting
                    # for the actual line to load
    bifRedirected
    bifMailcapCancel
    bifForceType # override type
    bifAskDownloadDir # ask for the download directory?
    bifRefererFrom # does a click on a URL produce a Referer header?

  LoadState* = enum
    lsLoading = "loading"
    lsCanceled = "canceled"
    lsLoaded = "loaded"

  BufferConnectionResult* = enum
    bcrFail = "fail"
    bcrCancel = "cancel"
    bcrConnected = "connected"
    bcrSave = "save"
    bcrRedirect = "redirect"
    bcrUnauthorized = "unauthorized"
    bcrMailcap = "mailcap"

  Mark = object
    id: Str
    pos: PagePos

  BufferInterface* = JSRef[BufferInterfaceObj]

  BufferInterfaceObj = object
    stream*: PosixStream
    map: seq[BufferIfaceItem]
    packetid: int
    loader: FileLoader
    packetBuffer: PacketBuffer
    partialReader: PartialPacketReader
    lines: SimpleFlexibleGrid
    lineShift: int
    numLines*: int
    pos: CursorState
    highlights: seq[Highlight]
    images*: seq[PosBitmap]
    hoverText: array[HoverType, Str]
    phandle*: ProcessHandle
    imageCache: ImageCache
    attrsp: ptr WindowAttributes
    requestedLines: Slice[int]
    bgcolor*: CellColor
    lastPeek: HoverType
    registered: bool # registered for write (otherwise only for read)
    redraw*: bool
    refreshStatus*: bool
    dead*: bool
    gotLines: bool
    loadState*: LoadState
    #TODO copy marks on clone
    tmpJumpMark: PagePos
    jumpMark: PagePos
    marks: seq[Mark]
    init*: BufferInit
    updateHoverCount: int # count of queued updateHover commands
    updateHoverPromise: JSObject # promise for getHoverTextAsync
    updateHoverCallback: JSCallback

  BufferInit* = JSRef[BufferInitObj]

  BufferInitNil* = JSNullRef[BufferInitObj]

  BufferInitObj = object
    stream*: PosixStream # response stream
    config*: BufferConfig
    loaderConfig*: LoaderClientConfig
    filterCmd*: Str # filter command (called on load)
    startpos: CursorState
    title: Str
    # if set, this *overrides* any content type received from the network.
    # (this is because it stores the content type from the -T flag.)
    # beware, this string may include content type attributes, if you want
    # to match it you'll have to use shortContentType.
    contentType*: Str
    shortContentType*: Str
    loadInfo*: Str
    # Origin of the URL from which the user navigated to this history entry.
    # Note that this is set based on the `buffer.history' value,
    # *disregarding* referrer policy or `buffer.referer-from', so do not
    # use it for anything referrer-related.
    historyOrigin*: Str
    request*: Request # source request
    # note: this is not the same as request.url (but should be synced
    # with buffer.url)
    url*: URL
    # note: this is *not* the same as Buffer.cacheId. buffer has the cache ID of
    # the output, while iface holds that of the input. Thus pager can
    # re-interpret the original input, and buffer can rewind the (potentially
    # mailcap) output.
    cacheId*: int
    redirectDepth: int
    width*: int
    height*: int
    connectionState*: ConnectDataState
    flags*: set[BufferInitFlag]
    metaRefresh*: MetaRefresh
    #TODO this is inaccurate, because charsetStack can desync
    charset*: Charset
    charsetStack*: seq[Charset]
    refreshUrl: URL
    refreshMillis: int
    connected: JSCallback
    # this really doesn't belong in here, but I don't want to expose
    # PosixStream to JS so instead I'll just smuggle it through init
    ostream*: PosixStream
    istreamOutputId*: int
    ostreamOutputId*: int

  BufferInterfaceData* {.final.} = ref object of MapData
    iface*: BufferInterface

  BufferInitData* {.final.} = ref object of MapData
    init*: BufferInit

# Forward declarations
proc queueDraw*(iface: BufferInterface)
proc sendCursorPosition(iface: BufferInterface)
proc requestLinesFast*(iface: BufferInterface; force = false)
proc fromy*(iface: BufferInterface): int
proc cursorx*(iface: BufferInterface): int
proc cursory*(iface: BufferInterface): int
proc setCursorX(iface: BufferInterface; x: int; refresh, save: bool)
proc maxfromy(iface: BufferInterface): int
proc setFromY(iface: BufferInterface; y: int)
proc setCursorY(iface: BufferInterface; y: int; refresh = true)
proc getClassID*(t: typedesc[BufferInterface]): JSClassID
proc getClassID*(t: typedesc[BufferInit]): JSClassID
proc getClassID(t: typedesc[Highlight]): JSClassID

# BufferInit
proc newBufferInit*(ctx: JSContext; config: BufferConfig;
    loaderConfig: LoaderClientConfig; url: URL; request: Request;
    attrs: WindowAttributes; title: sink Str; redirectDepth: int;
    flags: set[BufferInitFlag]; contentType, filterCmd: sink Str;
    charsetStack: seq[Charset]; historyOrigin: sink Str;
    metaRefresh: MetaRefresh): BufferInit =
  let cacheId = if request.url.schemeType == stCache:
    parseInt32(request.url.pathname.toOpenArray()).get(-1)
  else:
    -1
  let host = request.url.host
  let loadInfo = if host != "":
    initStrM("Connecting to ", host, "...")
  else:
    initStrM("Loading ", request.url.toStr(), "...")
  var flags = flags
  if contentType != "":
    flags.incl(bifForceType)
  let shortContentType = contentType.untilLower(';')
  ctx.jsNew BufferInitObj(
    config: config,
    loaderConfig: loaderConfig,
    title: title,
    url: url,
    cacheId: cacheId,
    redirectDepth: redirectDepth,
    flags: flags,
    contentType: contentType,
    shortContentType: shortContentType,
    width: attrs.width,
    height: attrs.height - 1,
    request: request,
    charsetStack: charsetStack,
    loadInfo: loadInfo,
    refreshMillis: -1,
    filterCmd: filterCmd,
    istreamOutputId: -1,
    ostreamOutputId: -1,
    historyOrigin: historyOrigin,
    metaRefresh: metaRefresh
  )

# Apply data received in response.
# Note: pager must call this before checkMailcap.
proc applyResponse*(init: BufferInit; response: Response;
    mimeTypes: MimeTypes) =
  # accept cookies
  let cookieJar = init.loaderConfig.cookieJar
  if cookieJar != nil:
    let header = response.headers.getAllNoComma(byteStr("Set-Cookie"))
    cookieJar.setCookie(header, response.url,
      init.loaderConfig.cookieMode == cmSave, http = true)
  # set referrer policy, if any
  let referrerPolicy = response.getReferrerPolicy()
  if bifRefererFrom in init.flags:
    init.loaderConfig.referrerPolicy =
      referrerPolicy.get(rpStrictOriginWhenCrossOrigin)
  elif referrerPolicy.get(rpSameOrigin) == rpNoReferrer:
    init.loaderConfig.referrerPolicy = rpNoReferrer
  else:
    init.loaderConfig.referrerPolicy = rpSameOrigin
  # setup content type; note that isSome means an override so we skip it
  if init.contentType == "":
    var contentType = response
      .getLongContentType(str("application/octet-stream"))
    var shortContentType = contentType.untilLower(';')
    if shortContentType == "application/octet-stream":
      contentType = mimeTypes.guessContentType(init.url.pathname,
        str("text/plain"))
      shortContentType = contentType
    init.shortContentType = shortContentType
    init.contentType = contentType
  # setup charsets:
  # * override charset
  # * network charset
  # * default charset guesses
  # HTML may override the last two (but not the override charset).
  if init.config.charsetOverride != csUnknown:
    init.charsetStack = @[init.config.charsetOverride]
  elif (let charset = response.getCharset(csUnknown);
      charset != csUnknown):
    init.charsetStack = @[charset]
  else:
    init.charsetStack = @[]
    for charset in init.config.charsets.ritems:
      init.charsetStack.add(charset)
    if init.charsetStack.len == 0:
      init.charsetStack.add(DefaultCharset)
  init.charset = init.charsetStack[^1]
  let refresh = parseRefresh(
    response.headers.getFirst(byteStr("Refresh")).toStr(), init.realm,
    init.url)
  init.refreshUrl = refresh.url
  init.refreshMillis = refresh.n

jsClassPublicDef(BufferInit):
  jsget BufferInit, contentType
  jsget BufferInit, shortContentType
  jsget BufferInit, url
  jsget BufferInit, cacheId
  jsget BufferInit, redirectDepth
  jsget BufferInit, metaRefresh
  jsgetset BufferInit, width
  jsgetset BufferInit, height
  jsgetset BufferInit, loadInfo

  proc newBufferInit*(ctx: JSContext; url: URL; init: BufferInit): BufferInit
      {.jsctor.} =
    ctx.jsNew BufferInitObj(
      config: init.config,
      loaderConfig: init.loaderConfig,
      title: init.title,
      url: url,
      cacheId: init.cacheId,
      redirectDepth: init.redirectDepth,
      flags: init.flags,
      contentType: init.contentType,
      shortContentType: init.shortContentType,
      width: init.width,
      height: init.height,
      request: init.request,
      charsetStack: init.charsetStack,
      metaRefresh: init.metaRefresh,
      refreshMillis: -1,
      istreamOutputId: -1,
      ostreamOutputId: -1
    )

  proc copyCursorPos(ctx: JSContext; this: BufferInit; val: JSValueConst):
      Opt[void] {.jsfunc.} =
    var iface: BufferInterface
    if ctx.fromJS(val, iface).isOk:
      if bifPendingStart in iface.init.flags:
        this.startpos = iface.init.startpos
      else:
        this.startpos = iface.pos
      this.flags.incl(bifPendingStart)
    else:
      var init: BufferInit
      ?ctx.fromJS(val, init)
      this.startpos = init.startpos
      if bifPendingStart in init.flags:
        this.flags.incl(bifPendingStart)
    # set a separate flag, because startpos may be already used (and
    # therefore unset) by the time hasStart is checked
    this.flags.incl(bifHasStart)
    ok()

  proc bufferInitFlag(init: BufferInit; flag: BufferInitFlag): bool {.
      jsmfget("hasStart", bifHasStart), jsmfget("history", bifHistory),
      jsmfget("save", bifSave), jsmfget("ishtml", bifHTML),
      jsmfget("askDownloadDir", bifAskDownloadDir).} =
    flag in init.flags

  proc setBufferInitFlag(init: BufferInit; flag: BufferInitFlag; b: bool) {.
      jsmfset("save", bifSave).} =
    init.flags.toggleIf(flag, b)

  proc styling(init: BufferInit): bool {.jsfget.} =
    init.config.styling

  proc scripting(init: BufferInit): ScriptingMode {.jsfget.} =
    init.config.scripting

  proc charsetOverride(ctx: JSContext; init: BufferInit): JSValue {.jsfget.} =
    let charset = init.config.charsetOverride
    if charset != csUnknown:
      return ctx.toJS(charset)
    return JS_NULL

  proc cookie(init: BufferInit): CookieMode {.jsfget.} =
    init.loaderConfig.cookieMode

  proc headless(init: BufferInit): HeadlessMode {.jsfget.} =
    init.config.headless

  proc autofocus(init: BufferInit): bool {.jsfget.} =
    init.config.autofocus

  proc images(init: BufferInit): bool {.jsfget.} =
    init.config.images

  proc title*(init: BufferInit): Str {.jsfget.} =
    if init[].title != "":
      return init[].title
    return init.url.toStr()

  proc setTitle(init: BufferInit; title: sink Str) {.jsfset: "title".} =
    init.title = title

  proc connected*(ctx: JSContext; init: BufferInit; res: BufferConnectionResult;
      arg1: JSValueConst; force = false): JSValue =
    if init.connected == nil:
      return JS_UNDEFINED
    let this = ?trace(ctx.toJS(init))
    let arg0 = ?trace(ctx.toJS(res))
    ctx.invokeCallback(move(init.connected), this.vc, arg0.vc, arg1,
      ctx.toJSConst(force))

  proc setConnected(ctx: JSContext; init: BufferInit; connected: JSCallback):
        JSValue {.jsfunc.} =
    if init.connected != nil:
      return JS_ThrowTypeError(ctx, "connected is already set")
    init.connected = connected
    return JS_UNDEFINED

  proc closeMailcap*(init: BufferInit) {.jsfunc.} =
    if init.ostream != nil:
      init.ostream.sclose()
      init.ostream = nil
    init.istreamOutputId = -1
    init.flags.incl(bifMailcapCancel)

# BufferInterface
proc newBufferInterface*(ctx: JSContext; stream: PosixStream;
    loader: FileLoader; phandle: ProcessHandle; attrsp: ptr WindowAttributes;
    init: BufferInit): BufferInterface =
  inc phandle.refc
  ctx.jsNew BufferInterfaceObj(
    phandle: phandle,
    packetid: 1, # ids below 1 are invalid
    stream: stream,
    redraw: true,
    attrsp: attrsp,
    init: init,
    pos: CursorState(setx: -1),
    lastPeek: HoverType.high,
    packetBuffer: initPacketBuffer(),
    loader: loader
  )

proc newProcessHandle*(pid: int): ProcessHandle =
  ProcessHandle(process: pid)

proc lineWindow(iface: BufferInterface): Slice[int] =
  let height = iface.init.height
  if iface.numLines == 0: # not loaded
    return 0 .. height * 5
  let n = (height * 5) div 2
  var x = iface.fromy - n + height div 2
  var y = iface.fromy + n + height div 2
  if y >= iface.numLines:
    x -= y - iface.numLines
    y = iface.numLines
  if x < 0:
    y += -x
    x = 0
  return x .. y

proc lastVisibleLine(iface: BufferInterface): int =
  min(iface.fromy + iface.init.height, iface.numLines) - 1

proc lineLoaded(iface: BufferInterface; y: int): bool =
  let dy = y - iface.lineShift
  return dy in 0 ..< iface.lines.len

proc getLine(iface: BufferInterface; y: int): lent SimpleFlexibleLine =
  if iface.lineLoaded(y):
    return iface.lines[y - iface.lineShift]
  let line {.global.} = SimpleFlexibleLine()
  return line

proc getLineStr(iface: BufferInterface; y: int): lent seq[char] =
  return iface.getLine(y).str

# Last cell for tab, first cell for everything else (e.g. double width.)
# This is needed because moving the cursor to the 2nd cell of a double
# width character clears it on some terminals.
proc cursorDispX(iface: BufferInterface): int =
  let y = iface.cursory
  if not iface.lineLoaded(y):
    return 0
  let line {.cursor.} = iface.getLineStr(y)
  if line.len == 0:
    return 0
  var w = 0
  var pw = 0
  var i = 0
  var u = 0u32
  let cc = iface.cursorx
  while i < line.len and w <= cc:
    u = line.nextUTF8(i)
    pw = w
    w += u.width()
  if u == uint32('\t'):
    return max(w - 1, 0)
  return pw

proc getHoverText*(iface: BufferInterface): Str =
  for s in iface.hoverText:
    if s != "":
      return s
  str("")

proc clearHover*(iface: BufferInterface) =
  iface.lastPeek = HoverType.high

proc getPeekCursorStr*(iface: BufferInterface): Str =
  var p = iface.lastPeek
  while true:
    if p < HoverType.high:
      inc p
    else:
      p = HoverType.low
    if iface.hoverText[p] != "" or p == iface.lastPeek:
      break
  let s = iface.hoverText[p]
  iface.lastPeek = p
  s

# Send/receive packets
const ClickResultReadLine* = {crtReadText, crtReadPassword, crtReadFile}

proc initClickResult*(): ClickResult =
  ClickResult(t: crtNone)

proc initClickResult*(open: Request; contentType = str("")): ClickResult =
  if open != nil:
    ClickResult(t: crtOpen, open: open, contentType: contentType)
  else:
    initClickResult()

proc initClickResult*(options: sink seq[SelectOption]; selected: int):
    ClickResult =
  if options.len == 0:
    return initClickResult()
  return ClickResult(t: crtSelect, options: options, selected: selected)

proc sread*(r: var PacketReader; x: var ClickResult; ctx: JSContext):
    PacketCode =
  var t0: ClickResultType
  ?r.sread(t0)
  let t = t0
  case t
  of crtNone: x = initClickResult()
  of crtOpen:
    var open: RawRequest
    var contentType: Str
    ?r.sread(open, ctx)
    ?r.sread(contentType)
    x = initClickResult(ctx.newRequest(open), contentType)
  of crtReadArea, crtReadText, crtReadPassword, crtReadFile:
    var prompt: Str
    var value: Str
    ?r.sread(prompt)
    ?r.sread(value)
    x = ClickResult(t: t, prompt: prompt, value: value)
  of crtSelect:
    var options: seq[SelectOption]
    var selected: int
    ?r.sread(options)
    ?r.sread(selected)
    x = initClickResult(options, selected)
  ok()

proc sread(r: var PacketReader; x: var CheckRefreshResult; ctx: JSContext):
    PacketCode =
  ?r.sread(x.n)
  r.sread(x.url, ctx)

proc sread(r: var PacketReader; x: var GotoAnchorResult; ctx: JSContext):
    PacketCode =
  ?r.sread(x.x)
  ?r.sread(x.y)
  r.sread(x.focus, ctx)

proc swrite*(w: var PacketWriter; x: ClickResult) =
  w.swrite(x.t)
  case x.t
  of crtNone: discard
  of crtOpen:
    w.swrite(x.open)
    w.swrite(x.contentType)
  of crtReadArea, crtReadText, crtReadPassword, crtReadFile:
    w.swrite(x.prompt)
    w.swrite(x.value)
  of crtSelect:
    w.swrite(x.options)
    w.swrite(x.selected)

proc toJS(ctx: JSContext; x: ClickResult): JSValue =
  if x.t == crtNone:
    return JS_NULL
  let obj = ?ctx.newObject()
  ?ctx.definePropertyConvert(obj, jstT, x.t)
  case x.t
  of crtNone: discard
  of crtOpen:
    ?ctx.definePropertyConvert(obj, jstOpen, x.open)
    ?ctx.definePropertyConvert(obj, jstContentType, x.contentType)
  of crtSelect:
    ?ctx.definePropertyConvert(obj, jstSelected, x.selected)
    ?ctx.definePropertyConvert(obj, jstOptions, x.options)
  of crtReadText, crtReadPassword, crtReadArea, crtReadFile:
    ?ctx.definePropertyConvert(obj, jstPrompt, x.prompt)
    ?ctx.definePropertyConvert(obj, jstValue, x.value)
  obj.toJSValue()

proc toJS(ctx: JSContext; res: GotoAnchorResult): JSValue =
  let x = ?trace(ctx.toJS(res.x))
  let y = ?trace(ctx.toJS(res.y))
  let focus = ?trace(ctx.toJS(res.focus))
  ctx.newArrayFrom([x.toJSValue(), y.toJSValue(), focus.toJSValue()])

proc toJS(ctx: JSContext; x: CursorXY): JSValue =
  let obj = ?ctx.newObject()
  ?ctx.definePropertyCWE(obj, jstX, ctx.toJS(x.x))
  ?ctx.definePropertyCWE(obj, jstY, ctx.toJS(x.y))
  obj.toJSValue()

proc toJS(ctx: JSContext; match: BufferMatch): JSValue =
  let x = ?trace(ctx.toJS(match.x))
  let y = ?trace(ctx.toJS(match.y))
  let w = ?trace(ctx.toJS(match.w))
  ctx.newArrayFrom([x.toJSValue(), y.toJSValue(), w.toJSValue()])

proc findPromise(iface: BufferInterface; id: int): int =
  for i, it in iface.map.mypairs:
    if it.id == id:
      return i
  return -1

type IfaceResult* = enum
  irOk, irException, irEOF

proc throwMalformedPacket(iface: BufferInterface; ctx: JSContext): JSValue =
  return JS_ThrowTypeError(ctx, "malformed packet: %s",
    iface.partialReader.r.error)

proc throwMalformedPacket2(iface: BufferInterface; ctx: JSContext):
    IfaceResult =
  discard iface.throwMalformedPacket(ctx)
  irException

template orThrow(res: PacketCode; ctx: JSContext; iface: BufferInterface) =
  if res.isErr:
    return iface.throwMalformedPacket(ctx)

# Returns false on I/O error, err on JS error.
proc handleCommand*(ctx: JSContext; iface: BufferInterface): IfaceResult =
  chaAssert not iface.dead
  case iface.stream.initPartialReader(iface.partialReader)
  of prcDone:
    var packetid: int
    if iface.partialReader.r.sread(packetid).isErr:
      return iface.throwMalformedPacket2(ctx)
    let i = iface.findPromise(packetid)
    var res = irOk
    if i >= 0:
      let it = iface.map[i]
      let val = trace(if it.get == nil:
        JS_UNDEFINED
      else:
        it.get(ctx, iface, iface.partialReader.r))
      if not JS_IsException(val.vc) and it.fun != nil:
        let ret = trace(ctx.invokeCallback(it.fun, JS_UNDEFINED.vc, val.vc))
        if JS_IsException(ret):
          res = irException
      else:
        res = irException
      iface.map.del(i)
  of prcEOF:
    return irEOF
  of prcBuffer:
    discard
  irOk

proc flushWrite*(iface: BufferInterface): bool =
  case iface.packetBuffer.flush(iface.stream)
  of frDone:
    iface.loader.pollData.unregister(iface.stream.fd)
    iface.loader.pollData.register(iface.stream.fd, POLLIN)
    iface.registered = false
  of frBuffer: discard
  of frEOF: return false
  true

proc hasPromises(iface: BufferInterface): bool =
  return iface.map.len > 0

proc getFromStream[T](ctx: JSContext; iface: BufferInterface;
    r: var PacketReader): JSValue =
  var res: T
  if r.sread(res).isErr:
    return iface.throwMalformedPacket(ctx)
  return ctx.toJS(res)

proc getFromStreamWithCtx[T](ctx: JSContext; iface: BufferInterface;
    r: var PacketReader): JSValue =
  var res: T
  if r.sread(res, ctx).isErr:
    return iface.throwMalformedPacket(ctx)
  return ctx.toJS(res)

proc addPromise(ctx: JSContext; iface: BufferInterface; get: GetValueProc):
    JSValue =
  var resolve: JSCallback
  var reject: JSCallback
  let res = ?ctx.newPromiseCapability(resolve, reject)
  iface.map.add(BufferIfaceItem(
    id: iface.packetid,
    fun: move(resolve),
    get: get
  ))
  inc iface.packetid
  res.toJSValue()

proc addPromise(iface: BufferInterface; get: GetValueProc) =
  iface.map.add(BufferIfaceItem(
    id: iface.packetid,
    fun: JSCallback(nil),
    get: get
  ))
  inc iface.packetid

proc addPromise[T](ctx: JSContext; iface: BufferInterface): JSValue =
  return ctx.addPromise(iface, getFromStream[T])

proc addPromiseWithCtx[T](ctx: JSContext; iface: BufferInterface): JSValue =
  return ctx.addPromise(iface, getFromStreamWithCtx[T])

proc addEmptyPromise(ctx: JSContext; iface: BufferInterface): JSValue =
  return ctx.addPromise(iface, nil)

iterator ilines(iface: BufferInterface; slice: Slice[int]):
    lent SimpleFlexibleLine {.inline.} =
  for y in slice:
    yield iface.getLine(y)

proc findColStartByte(s: openArray[char]; endx: int): int =
  var w = 0
  var i = 0
  while i < s.len and w < endx:
    let pi = i
    let u = s.nextUTF8(i)
    w += u.width()
    if w > endx:
      return pi
  return i

proc cursorStartByte(iface: BufferInterface; y, cc: int): int =
  return iface.getLineStr(y).findColStartByte(cc)

proc findColBytes*(s: openArray[char]; endx: int; startx = 0; starti = 0):
    int =
  var w = startx
  var i = starti
  while i < s.len and w < endx:
    let u = s.nextUTF8(i)
    w += u.width()
  return i

proc atPercentOf*(iface: BufferInterface): int =
  if iface.numLines == 0:
    return 100
  return (100 * (iface.cursory + 1)) div iface.numLines

proc initPacketWriter(iface: BufferInterface; cmd: BufferCommand):
    PacketWriter =
  var w = initPacketWriter()
  w.swrite(cmd)
  w.swrite(iface.packetid)
  w

proc flush(iface: BufferInterface; w: var PacketWriter): bool =
  if iface.dead:
    return false
  case iface.packetBuffer.flush(w, iface.stream)
  of frEOF: return false
  of frBuffer:
    iface.loader.pollData.unregister(iface.stream.fd)
    iface.loader.pollData.register(iface.stream.fd, POLLIN or POLLOUT)
  of frDone: discard
  true

proc stop*(iface: BufferInterface) =
  var w = iface.initPacketWriter(bcStop)
  discard iface.flush(w)

proc flush(ctx: JSContext; iface: BufferInterface; w: var PacketWriter): bool =
  if not iface.flush(w):
    JS_ThrowTypeError(ctx, "buffer %d disconnected", cint(iface.phandle.process))
    return false
  return true

template withPacketWriter(ctx: JSContext; iface: BufferInterface;
    cmd: BufferCommand; w, body: untyped) =
  var w = iface.initPacketWriter(cmd)
  body
  if not flush(ctx, iface, w):
    return JS_EXCEPTION

template withPacketWriter(iface: BufferInterface; cmd: BufferCommand;
    w, body, fallback: untyped) =
  var w = iface.initPacketWriter(cmd)
  body
  if not iface.flush(w):
    fallback

template withPacketWriterSync(iface: BufferInterface; cmd: BufferCommand;
    w, body, fallback: untyped) =
  var w = iface.initPacketWriter(cmd)
  body
  if iface.dead or not w.flush(iface.stream):
    fallback

proc clone*(iface: BufferInterface; newurl: URL; pstreamFd: cint): Opt[void] =
  iface.withPacketWriter bcClone, w:
    w.swrite(newurl)
    w.sendFd(pstreamFd)
  do:
    return err()
  iface.addPromise(nil)
  ok()

proc getLinesFromStream(ctx: JSContext; iface: BufferInterface;
    r: var PacketReader): JSValue =
  iface.gotLines = true
  let oldBgcolor = iface.bgcolor
  let oldNumLines = iface.numLines
  r.sread(iface.lineShift).orThrow(ctx, iface)
  r.sread(iface.numLines).orThrow(ctx, iface)
  r.sread(iface.bgcolor).orThrow(ctx, iface)
  r.sread(iface.lines).orThrow(ctx, iface)
  r.sread(iface.images).orThrow(ctx, iface)
  if iface.pos.setx >= 0:
    iface.setCursorX(iface.pos.setx, iface.pos.setxrefresh, iface.pos.setxsave)
  if oldNumLines != iface.numLines:
    if iface.fromy > iface.maxfromy:
      iface.setFromY(iface.maxfromy)
    if iface.cursory >= iface.numLines:
      let n = max(iface.lastVisibleLine, 0)
      if iface.cursory != n:
        iface.setCursorY(n)
        iface.refreshStatus = true
    if bifPendingStart in iface.init.flags and
        iface.numLines >= iface.init.startpos.cursor.y:
      iface.pos = iface.init.startpos
      iface.init.flags.excl(bifPendingStart)
      iface.requestLinesFast()
      iface.sendCursorPosition()
    if iface.loadState != lsLoading:
      if bifPendingStart in iface.init.flags and
          bifPartialStart notin iface.init.flags:
        # try to scroll to the nearest position to the original
        iface.setCursorY(iface.init.startpos.cursor.y)
        iface.setCursorX(iface.init.startpos.cursor.x, true, true)
        iface.init.flags.incl(bifPartialStart)
      iface.refreshStatus = true
    if bifTailOnLoad in iface.init.flags:
      iface.setCursorY(int.high)
      iface.refreshStatus = true
      iface.init.flags.excl(bifTailOnLoad)
  let slice = iface.lineShift ..< iface.lineShift + iface.lines.len
  if slice.b >= iface.fromy and slice.a <= iface.fromy + iface.init.height or
      oldBgcolor != iface.bgcolor:
    iface.queueDraw()
  return JS_UNDEFINED

proc requestLinesFast*(iface: BufferInterface; force = false) =
  let slice = iface.lineWindow
  if not force and iface.requestedLines == slice:
    return
  iface.requestedLines = slice
  iface.withPacketWriter bcGetLines, w:
    w.swrite(slice)
  do:
    return
  iface.addPromise(getLinesFromStream)

# dump mode
type HandleReadLine = proc(opaque: JSRootRef; iface: BufferInterface;
  s: openArray[char]; formats: openArray[SimpleFormatCell]): Opt[void] {.
  nimcall, raises: [].}

# Synchronously read all lines in the buffer.
proc requestLinesSync*(ctx: JSContext; iface: BufferInterface;
    handle: HandleReadLine; opaque: JSRootRef): IfaceResult =
  if iface.dead:
    return irEOF
  iface.stream.setBlocking(true)
  while iface.hasPromises:
    # fulfill all promises
    let res = ctx.handleCommand(iface)
    if res != irOk:
      return res
  var slice = 0 .. 23
  while true:
    let packetid = iface.packetid
    iface.withPacketWriterSync bcGetLines, w:
      w.swrite(slice)
    do:
      return irEOF
    inc iface.packetid
    iface.stream.withPacketReader r:
      var packetid2: int
      if r.sread(packetid2).isErr:
        return iface.throwMalformedPacket2(ctx)
      chaAssert packetid == packetid2
      if r.sread(iface.lineShift).isErr or
          r.sread(iface.numLines).isErr or
          r.sread(iface.bgcolor).isErr or
          r.sread(iface.lines).isErr or
          r.sread(iface.images).isErr:
        return iface.throwMalformedPacket2(ctx)
    do:
      return irEOF
    for line in iface.lines:
      if handle(opaque, iface, line.str, line.formats).isErr:
        return irEOF
    if iface.numLines <= slice.b:
      break
    slice.a += 24
    slice.b += 24
  if iface.init.config.markLinks:
    # avoid coloring link markers
    iface.bgcolor = defaultColor
    if handle(opaque, iface, "", []).isErr:
      return irEOF
    let packetid = iface.packetid
    iface.withPacketWriterSync bcGetLinks, w:
      discard
    do:
      return irEOF
    inc iface.packetid
    var links: seq[Str]
    iface.stream.withPacketReaderFire r:
      var packetid2: int
      if r.sread(packetid2).isErr:
        return iface.throwMalformedPacket2(ctx)
      chaAssert packetid == packetid2
      if r.sread(links).isErr:
        return iface.throwMalformedPacket2(ctx)
    for i, link in links.mypairs:
      let s = initStrM("[", i + 1, "] ", link)
      if handle(opaque, iface, s.toOpenArray(), []).isErr:
        return irEOF
  irOk

proc updateHoverFromStream(ctx: JSContext; iface: BufferInterface;
    r: var PacketReader): JSValue =
  var res: UpdateHoverResult
  r.sread(res).orThrow(ctx, iface)
  if res.len > 0:
    chaAssert res.high <= int(HoverType.high)
    for (ht, s) in res:
      iface.hoverText[ht] = s
    iface.refreshStatus = true
  dec iface.updateHoverCount
  if iface.updateHoverCount == 0 and iface.updateHoverCallback != nil:
    iface.updateHoverPromise = JSObject(nil)
    return ctx.invokeCallback(move(iface.updateHoverCallback), JS_UNDEFINED.vc)
  return JS_UNDEFINED

jsClassPublicDef(BufferInterface):
  jsget BufferInterface, dead
  jsget BufferInterface, gotLines
  jsget BufferInterface, numLines
  jsgetset BufferInterface, loadState # private

  proc finalize(rt: JSRuntime; iface: BufferInterface) {.jsfin.} =
    iface.partialReader.r.closeFds()

  proc mark(rt: JSRuntime; iface: BufferInterface; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for it in iface.map:
      JS_MarkValue(rt, it.fun, markFunc)
    for highlight in iface.highlights:
      rt.markObj(highlight, markFunc)

  proc process*(iface: BufferInterface): int {.jsfget.} =
    return iface.phandle.process

  proc cursorx(iface: BufferInterface): int {.jsfget.} =
    return iface.pos.cursor.x

  proc cursory*(iface: BufferInterface): int {.jsfget.} =
    return iface.pos.cursor.y

  proc fromx*(iface: BufferInterface): int {.jsfget.} =
    return iface.pos.fromx

  proc fromy*(iface: BufferInterface): int {.jsfget.} =
    return iface.pos.fromy

  #TODO following procs should probably be computed on setCursorX for
  # efficiency
  # Returns the X position of the first cell occupied by the character the cursor
  # currently points to.
  proc cursorFirstX(iface: BufferInterface): int {.jsfget.} =
    let y = iface.cursory
    if not iface.lineLoaded(y):
      return 0
    let line {.cursor.} = iface.getLineStr(y)
    var w = 0
    var i = 0
    let cc = iface.cursorx
    while i < line.len:
      let u = line.nextUTF8(i)
      let tw = u.width()
      if w + tw > cc:
        return w
      w += tw
    return w

  # Returns the X position of the last cell occupied by the character the cursor
  # currently points to.
  proc cursorLastX(iface: BufferInterface): int {.jsfget.} =
    let y = iface.cursory
    if not iface.lineLoaded(y):
      return 0
    let line {.cursor.} = iface.getLineStr(y)
    var w = 0
    var i = 0
    let cc = iface.cursorx
    while i < line.len and w <= cc:
      let u = line.nextUTF8(i)
      w += u.width()
    return max(w - 1, 0)

  #TODO cache
  proc maxScreenWidth(iface: BufferInterface): int {.jsfunc.} =
    var n = 0
    for y in iface.fromy..iface.lastVisibleLine:
      n = max(iface.getLineStr(y).width(), n)
    n

  proc currentLineWidth(iface: BufferInterface; s = 0; e = int.high): int
      {.jsfunc.} =
    let y = iface.cursory
    if not iface.lineLoaded(y):
      return 0
    return iface.getLineStr(y).width(s, e)

  proc acursorx*(iface: BufferInterface): int {.jsfget.} =
    max(0, iface.cursorDispX() - iface.fromx)

  proc acursory*(iface: BufferInterface): int {.jsfget.} =
    iface.cursory - iface.fromy

  proc maxfromx(iface: BufferInterface): int =
    return max(iface.maxScreenWidth() - iface.init.width, 0)

  proc maxfromy(iface: BufferInterface): int =
    return max(iface.numLines - iface.init.height, 0)

  proc getHoverText(iface: BufferInterface; t: HoverType): lent Str {.
      jsmfget("hoverLink", htLink), jsmfget("hoverTitle", htTitle),
      jsmfget("hoverImage", htImage),
      jsmfget("hoverCachedImage", htCachedImage).} =
    iface.hoverText[t]

  proc syncHoverText(ctx: JSContext; iface: BufferInterface): JSValue
      {.jsfunc.} =
    if iface.updateHoverCount == 0:
      return JS_UNDEFINED
    if iface.updateHoverPromise == nil:
      var resolve: JSCallback
      var reject: JSCallback
      let promise = ?ctx.newPromiseCapability(resolve, reject)
      iface.updateHoverPromise = promise
      iface.updateHoverCallback = resolve
    return iface.updateHoverPromise.toJSValue()

  # Marks
  proc markPos0(iface: BufferInterface) {.jsfunc.} =
    iface.tmpJumpMark = (iface.cursorx, iface.cursory)

  proc markPos(iface: BufferInterface) {.jsfunc.} =
    let pos = iface.tmpJumpMark
    if iface.cursorx != pos.x or iface.cursory != pos.y:
      iface.jumpMark = pos

  proc findMark(iface: BufferInterface; id: Str): int =
    for i, it in iface.marks.mypairs:
      if it.id == id:
        return i
    -1

  proc setMark(iface: BufferInterface; id: Str; x, y: int): bool {.jsfunc.} =
    let i = iface.findMark(id)
    if i >= 0:
      iface.marks[i].pos = (x, y)
    else:
      iface.marks.add(Mark(id: id, pos: (x, y)))
    iface.queueDraw()
    i == -1

  proc clearMark(iface: BufferInterface; id: Str): bool {.jsfunc.} =
    let i = iface.findMark(id)
    if i >= 0:
      iface.marks.del(i)
      iface.queueDraw()
    i != -1

  proc getMarkPos(ctx: JSContext; iface: BufferInterface; id: Str): JSValue
      {.jsfunc.} =
    if id == "`" or id == "'":
      return ctx.toJS(iface.jumpMark)
    let i = iface.findMark(id)
    if i >= 0:
      return ctx.toJS(iface.marks[i].pos)
    return JS_NULL

  proc findNextMark(ctx: JSContext; iface: BufferInterface; x, y: int): JSValue
      {.jsfunc.} =
    var best: PagePos = (int.high, int.high)
    var j = -1
    for i, mark in iface.marks.mypairs:
      if mark.pos.y < y or mark.pos.y == y and mark.pos.x <= x:
        continue
      if mark.pos.y < best.y or mark.pos.y == best.y and mark.pos.x < best.x:
        best = mark.pos
        j = i
    if j != -1:
      return ctx.toJS(iface.marks[j].id)
    return JS_NULL

  proc findPrevMark(ctx: JSContext; iface: BufferInterface; x, y: int): JSValue
      {.jsfunc.} =
    var best: PagePos = (-1, -1)
    var j = -1
    for i, mark in iface.marks.mypairs:
      if mark.pos.y > y or mark.pos.y == y and mark.pos.x >= x:
        continue
      if mark.pos.y > best.y or mark.pos.y == best.y and mark.pos.x > best.x:
        best = mark.pos
        j = i
    if j >= 0:
      return ctx.toJS(iface.marks[j].id)
    return JS_NULL

  proc setFromY(iface: BufferInterface; y: int) {.jsfunc.} =
    if iface.pos.fromy != y:
      iface.pos.fromy = max(min(y, iface.maxfromy), 0)
      iface.requestLinesFast()
      iface.queueDraw()

  proc setFromX(iface: BufferInterface; x: int; refresh = true) {.jsfunc.} =
    if iface.pos.fromx != x:
      iface.pos.fromx = max(min(x, iface.maxfromx), 0)
      if iface.pos.fromx > iface.cursorx:
        iface.pos.cursor.x = min(iface.pos.fromx, iface.currentLineWidth())
        if refresh:
          iface.sendCursorPosition()
      iface.queueDraw()

  # Set the cursor to the xth column. 0-based.
  # * `refresh = false' inhibits reporting of the cursor position to the buffer.
  # * `save = false' inhibits cursor movement if it is currently outside the
  #   screen, and makes it so cursorx is not saved for restoration on cursory
  #   movement.
  proc setCursorX(iface: BufferInterface; x: int; refresh, save: bool)
      {.jsfunc.} =
    if not iface.lineLoaded(iface.cursory):
      iface.pos.setx = x
      iface.pos.setxrefresh = refresh
      iface.pos.setxsave = save
      return
    iface.pos.setx = -1
    let cw = iface.currentLineWidth()
    let x2 = x
    let x = max(min(x, cw - 1), 0)
    # we check for save here, because it is only set by restoreCursorX where
    # we do not want to move the cursor just because it is outside the window.
    if not save or iface.fromx <= x and x < iface.fromx + iface.init.width:
      iface.pos.cursor.x = x
    elif save and iface.fromx > x:
      # target x is before the screen start
      if x2 < iface.cursorx:
        # desired X position is lower than cursor X; move screen back to the
        # desired position if valid, to 0 if the desired position is less than 0,
        # otherwise the last cell of the current line.
        if x2 <= x:
          iface.setFromX(x, false)
        else:
          iface.setFromX(cw - 1, false)
      # take whatever position the jump has resulted in.
      iface.pos.cursor.x = iface.fromx
    elif x > iface.cursorx:
      # target x is greater than current x; a simple case, just shift fromx too
      # accordingly
      iface.setFromX(max(x - iface.init.width + 1, iface.fromx), false)
      iface.pos.cursor.x = x
    if save:
      iface.pos.xend = iface.cursorx
    if refresh:
      iface.sendCursorPosition()

  proc setCursorY(iface: BufferInterface; y: int; refresh = true) {.jsfunc.} =
    let y = max(min(y, iface.numLines - 1), 0)
    if y >= iface.fromy and y - iface.init.height < iface.fromy:
      discard
    elif y > iface.cursory:
      iface.setFromY(y - iface.init.height + 1)
    else:
      iface.setFromY(y)
    if iface.cursory != y:
      iface.pos.cursor.y = y
      iface.setCursorX(iface.pos.xend, false, false)
      if refresh:
        iface.sendCursorPosition()

  proc cursorBytes(iface: BufferInterface; y, cc: int): int {.jsfunc.} =
    return iface.getLineStr(y).findColBytes(cc, 0, 0)

  proc emptyCommand(ctx: JSContext; iface: BufferInterface;
      cmd: BufferCommand): JSValue {.jsmfunc("forceReshape", bcForceReshape),
      jsmfunc("hideHints", bcHideHints), jsmfunc("markURL", bcMarkURL),
      jsmfunc("onReshape", bcOnReshape),
      jsmfunc("readCanceled", bcReadCanceled).} =
    ctx.withPacketWriter iface, cmd, w:
      discard
    return addEmptyPromise(ctx, iface)

  proc cancel*(iface: BufferInterface) {.jsfunc.} =
    iface.withPacketWriter bcCancel, w:
      discard
    do:
      return
    iface.addPromise(nil)

  proc checkRefresh(ctx: JSContext; iface: BufferInterface): JSValue
      {.jsfunc.} =
    let refreshMillis = iface.init.refreshMillis
    if refreshMillis >= 0:
      iface.init.refreshMillis = -1
      return ctx.toJS((n: refreshMillis, url: move(iface.init.refreshUrl)))
    ctx.withPacketWriter iface, bcCheckRefresh, w:
      discard
    return addPromiseWithCtx[CheckRefreshResult](ctx, iface)

  proc click(ctx: JSContext; iface: BufferInterface; x, y, n: int): JSValue {.
      jsfunc.} =
    ctx.withPacketWriter iface, bcClick, w:
      w.swrite(x)
      w.swrite(y)
      w.swrite(n)
    return addPromiseWithCtx[ClickResult](ctx, iface)

  proc contextMenu(ctx: JSContext; iface: BufferInterface; cursorx, cursory: int):
      JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcContextMenu, w:
      w.swrite(cursorx)
      w.swrite(cursory)
    return addPromise[bool](ctx, iface)

  proc findNextLink(ctx: JSContext; iface: BufferInterface; x, y, n: int): JSValue
      {.jsfunc.} =
    ctx.withPacketWriter iface, bcFindNextLink, w:
      w.swrite(x)
      w.swrite(y)
      w.swrite(n)
    return addPromise[PagePos](ctx, iface)

  proc findNextMatch(ctx: JSContext; iface: BufferInterface; re: JSValueConst;
      x, y: int; wrap: bool; n: int): JSValue {.jsfunc.} =
    var bytecodeLen: cint
    let p = JS_GetRegExpBytecode(ctx, re, bytecodeLen)
    if p == nil:
      return JS_EXCEPTION
    if n == int.low:
      return JS_ThrowRangeError(ctx, "n too low")
    let bytecode = cast[REBytecode](p)
    var wrap = wrap
    let endy = y
    var y = y
    var n = n
    let forward = n > 0
    if not forward:
      n = -n
    var b = if forward:
      iface.cursorBytes(y, x + 1)
    else:
      iface.cursorStartByte(y, x)
    var first = true
    while true:
      if forward and y >= iface.numLines or not forward and y < 0:
        if not wrap:
          break
        wrap = false
        y = if forward: 0 else: iface.numLines - 1
      if not iface.lineLoaded(y):
        let regex = bytecodeToRegex(bytecode, bytecodeLen)
        ctx.withPacketWriter iface, bcFindNextMatch, w:
          w.swrite(regex)
          w.swrite(x)
          w.swrite(y)
          w.swrite(endy)
          w.swrite(wrap)
          w.swrite(if forward: n else: -n)
        return addPromise[BufferMatch](ctx, iface)
      let s {.cursor.} = iface.getLineStr(y)
      if not forward and b < 0:
        b = s.len
      let cap = if forward:
        bytecode.matchFirst(s, b)
      else:
        bytecode.matchLast(s.toOpenArray(0, b - 1))
      if cap.s >= 0:
        let x = s.width(0, cap.s)
        let w = s.toOpenArray(cap.s, cap.e - 1).width()
        dec n
        if n == 0:
          return ctx.toJS(BufferMatch(x: x, y: y, w: w))
      if y == endy and not first:
        break
      first = false
      if forward:
        b = 0
        inc y
      else:
        b = -1
        dec y
    return ctx.toJS(BufferMatch(x: -1, y: -1))

  proc findNextParagraph(ctx: JSContext; iface: BufferInterface; y, n: int):
      JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcFindNextParagraph, w:
      w.swrite(y)
      w.swrite(n)
    return addPromise[int](ctx, iface)

  #TODO findPrevLink & findRevNthLink should probably be merged into
  # findNextLink
  proc findPrevLink(ctx: JSContext; iface: BufferInterface; x, y, n: int):
      JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcFindPrevLink, w:
      w.swrite(x)
      w.swrite(y)
      w.swrite(n)
    return addPromise[PagePos](ctx, iface)

  proc findRevNthLink(ctx: JSContext; iface: BufferInterface; x, y, n: int):
      JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcFindPrevLink, w:
      w.swrite(x)
      w.swrite(y)
      w.swrite(n)
    return addPromise[PagePos](ctx, iface)

  proc requestLines(ctx: JSContext; iface: BufferInterface; force = false):
      JSValue {.jsfunc.} =
    let slice = iface.lineWindow
    if not force and iface.requestedLines == slice:
      return JS_UNDEFINED
    iface.requestedLines = slice
    ctx.withPacketWriter iface, bcGetLines, w:
      w.swrite(slice)
    return ctx.addPromise(iface, getLinesFromStream)

  proc getSelectionText(ctx: JSContext; iface: BufferInterface;
      sx, sy, ex, ey: int; t: SelectionType): JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcGetSelectionText, w:
      w.swrite(sx)
      w.swrite(sy)
      w.swrite(ex)
      w.swrite(ey)
      w.swrite(t)
    return addPromise[Str](ctx, iface)

  proc getStyleSets(ctx: JSContext; iface: BufferInterface): JSValue
      {.jsfunc.} =
    ctx.withPacketWriter iface, bcGetStyleSets, w:
      discard
    return addPromise[seq[Str]](ctx, iface)

  proc getTitle(ctx: JSContext; iface: BufferInterface): JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcGetTitle, w:
      discard
    return addPromise[Str](ctx, iface)

  proc gotoAnchor(ctx: JSContext; iface: BufferInterface; anchor: Str;
      autofocus, target: bool): JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcGotoAnchor, w:
      w.swrite(anchor.toOpenArray())
      w.swrite(autofocus)
      w.swrite(target)
    return addPromiseWithCtx[GotoAnchorResult](ctx, iface)

  proc load(ctx: JSContext; iface: BufferInterface): JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcLoad, w:
      discard
    return addPromise[LoadResult](ctx, iface)

  proc readSuccess(ctx: JSContext; iface: BufferInterface; s: Str;
      blob = WebFile(nil)): JSValue {.jsfunc.} =
    let fd = if blob != nil: dup(blob.fd) else: -1
    ctx.withPacketWriter iface, bcReadSuccess, w:
      w.swrite(s.toOpenArray())
      w.swrite(fd != -1)
      if blob != nil:
        w.sendFd(fd)
    return addPromiseWithCtx[ClickResult](ctx, iface)

  proc select(ctx: JSContext; iface: BufferInterface; selected: int32): JSValue
      {.jsfunc.} =
    ctx.withPacketWriter iface, bcSelect, w:
      w.swrite(selected)
    return addPromiseWithCtx[ClickResult](ctx, iface)

  proc setStyleSet(ctx: JSContext; iface: BufferInterface; styling: bool;
      title: Str): JSValue {.jsfunc.} =
    iface.init.config.styling = styling
    ctx.withPacketWriter iface, bcSetStyleSet, w:
      w.swrite(styling)
      w.swrite(title)
      w.swrite(iface.cursorx)
      w.swrite(iface.cursory)
    return addPromise[PagePos](ctx, iface)

  proc showHints(ctx: JSContext; iface: BufferInterface; sx, sy, ex, ey: int):
      JSValue {.jsfunc.} =
    ctx.withPacketWriter iface, bcShowHints, w:
      w.swrite(sx)
      w.swrite(sy)
      w.swrite(ex)
      w.swrite(ey)
    return addPromise[HintResult](ctx, iface)

  proc submitForm(ctx: JSContext; iface: BufferInterface; x, y: int): JSValue
      {.jsfunc.} =
    ctx.withPacketWriter iface, bcSubmitForm, w:
      w.swrite(x)
      w.swrite(y)
    return addPromiseWithCtx[ClickResult](ctx, iface)

  proc toggleImages(ctx: JSContext; iface: BufferInterface): JSValue
      {.jsfunc.} =
    iface.init.config.images = not iface.init.images
    ctx.withPacketWriter iface, bcToggleImages, w:
      w.swrite(iface.cursorx)
      w.swrite(iface.cursory)
    return addPromise[PagePos](ctx, iface)

  proc sendCursorPosition(iface: BufferInterface) {.jsfunc.} =
    iface.withPacketWriter bcUpdateHover, w:
      w.swrite(iface.cursorx)
      w.swrite(iface.cursory)
    do:
      return
    inc iface.updateHoverCount
    iface.addPromise(updateHoverFromStream)

  proc windowChange(ctx: JSContext; iface: BufferInterface; x, y: int): JSValue
      {.jsfunc.} =
    var attrs = iface.attrsp[]
    # subtract status line height
    attrs.height -= 1
    attrs.heightPx -= attrs.ppl
    ctx.withPacketWriter iface, bcWindowChange, w:
      w.swrite(attrs)
      w.swrite(x)
      w.swrite(y)
    return addPromise[PagePos](ctx, iface)

  proc matchFirst(ctx: JSContext; iface: BufferInterface; re: JSValueConst;
      y: int): JSValue {.jsfunc.} =
    if not iface.lineLoaded(y):
      return ctx.toJS((-1, -1))
    var plen: cint
    let p = JS_GetRegExpBytecode(ctx, re, plen)
    if p == nil:
      return JS_EXCEPTION
    return ctx.toJS(cast[REBytecode](p).matchFirst(iface.getLineStr(y)))

  proc queueDraw*(iface: BufferInterface) {.jsfunc.} =
    iface.redraw = true

  proc clearSearchHighlights(iface: BufferInterface) {.jsfunc.} =
    for i in countdown(iface.highlights.high, 0):
      if iface.highlights[i].t == hltSearch:
        iface.highlights.del(i)
    iface.queueDraw()

  proc addSearchHighlight(ctx: JSContext; iface: BufferInterface;
      x1, y1, x2, y2: int): JSValue {.jsfunc.} =
    let highlight = ctx.jsNew HighlightObj(
      t: hltSearch,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2
    )
    if highlight == nil:
      return JS_EXCEPTION
    iface.highlights.add(highlight)
    iface.queueDraw()
    return JS_UNDEFINED

  proc startSelection(ctx: JSContext; iface: BufferInterface; t: SelectionType;
      mouse: bool; x1, y1, x2, y2: int): Highlight {.jsnfunc.} =
    let highlight = ctx.jsNew HighlightObj(
      t: hltSelect,
      selectionType: t,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2,
      mouse: mouse
    )
    if highlight != nil:
      iface.highlights.add(highlight)
      iface.queueDraw()
    highlight

  proc removeHighlight(iface: BufferInterface; highlight: Highlight)
      {.jsfunc.} =
    let i = iface.highlights.find(highlight)
    if i >= 0:
      iface.highlights.delete(i)
    iface.queueDraw()

# Highlight (search/selection)
jsClassDef(Highlight):
  jsget Highlight, t
  jsget Highlight, selectionType
  jsget Highlight, mouse
  jsgetset Highlight, x2
  jsgetset Highlight, y2

  proc startx(hl: Highlight): int {.jsfget.} =
    if hl.y1 < hl.y2:
      hl.x1
    elif hl.y2 < hl.y1:
      hl.x2
    else:
      min(hl.x1, hl.x2)

  proc starty(hl: Highlight): int {.jsfget.} =
    return min(hl.y1, hl.y2)

  proc endx(hl: Highlight): int {.jsfget.} =
    if hl.y1 > hl.y2:
      hl.x1
    elif hl.y2 > hl.y1:
      hl.x2
    else:
      max(hl.x1, hl.x2)

  proc endy(hl: Highlight): int {.jsfget.} =
    return max(hl.y1, hl.y2)

# Image
iterator cachedImages(iface: BufferInterface): CachedImage =
  var it = iface.imageCache.head
  while it != nil:
    yield it
    it = it.next

proc findCachedImage*(iface: BufferInterface;
    imageId, width, height, offx, erry, dispw: int): CachedImage =
  for it in iface.cachedImages:
    if it.bmp.imageId == imageId and it.width == width and
        it.height == height and it.offx == offx and it.erry == erry and
        it.dispw == dispw:
      return it
  return nil

proc clearCachedImages*(iface: BufferInterface; loader: FileLoader) =
  for cachedImage in iface.cachedImages:
    if cachedImage.state == cisLoaded:
      loader.removeCachedItem(cachedImage.cacheId)
    cachedImage.state = cisCanceled
  iface.imageCache.head = nil
  iface.imageCache.tail = nil

proc addCachedImage*(iface: BufferInterface; image: CachedImage) =
  if iface.imageCache.tail == nil:
    iface.imageCache.head = image
  else:
    iface.imageCache.tail.next = image
  iface.imageCache.tail = image

# Display
proc colorNormal(iface: BufferInterface; hl: Highlight; y: int;
    limitx: Slice[int]): Slice[int] =
  let starty = hl.starty
  let endy = hl.endy
  if y in starty + 1 .. endy - 1:
    let w = iface.getLineStr(y).width()
    return min(limitx.a, w) .. min(limitx.b, w)
  if y == starty and y == endy:
    return max(hl.startx, limitx.a) .. min(hl.endx, limitx.b)
  if y == starty:
    let w = iface.getLineStr(y).width()
    return max(hl.startx, limitx.a) .. min(limitx.b, w)
  if y == endy:
    let w = iface.getLineStr(y).width()
    return min(limitx.a, w) .. min(hl.endx, limitx.b)
  0 .. 0

proc colorArea(iface: BufferInterface; hl: Highlight; y: int;
    limitx: Slice[int]): Slice[int] =
  case hl.selectionType
  of stNormal:
    return iface.colorNormal(hl, y, limitx)
  of stBlock:
    if y in hl.starty .. hl.endy:
      return max(hl.startx, limitx.a) .. min(hl.endx, limitx.b)
    return 0 .. 0
  of stLine:
    if y in hl.starty .. hl.endy:
      let w = iface.getLineStr(y).width()
      return min(limitx.a, w) .. min(limitx.b, w)
    return 0 .. 0

proc highlightMarks*(iface: BufferInterface; display: var FixedGrid;
    hlcolor: CellColor) =
  for mark in iface.marks:
    if mark.pos.x in iface.fromx ..< iface.fromx + display.width and
        mark.pos.y in iface.fromy ..< iface.fromy + display.height:
      let x = mark.pos.x - iface.fromx
      let y = mark.pos.y - iface.fromy
      let n = y * display.width + x
      if hlcolor != defaultColor:
        display[n].format.bgcolor = hlcolor
      else:
        display[n].format.incl(ffReverse)

proc setFormat(cell: var FixedCell; cf: SimpleFormatCell; bgcolor: CellColor) =
  cell.format = cf.format
  if bgcolor != defaultColor and cell.format.bgcolor == defaultColor:
    cell.format.bgcolor = bgcolor

proc setText(cell: var FixedCell; u: uint32; i, pi, uw: int;
    s: openArray[char]) =
  if u.isControlChar():
    cell.str = u.controlToVisual()
  elif u in TabPUARange:
    cell.str = ' '.repeat(uw)
  else:
    cell.str = initStr(s.toOpenArray(pi, i - 1))

proc drawLines*(iface: BufferInterface; display: var FixedGrid;
    hlcolor: CellColor) =
  let bgcolor = iface.bgcolor
  var by = 0
  let endy = min(iface.pos.fromy + display.height, iface.numLines)
  let maxw = iface.pos.fromx + display.width
  for line in iface.ilines(iface.pos.fromy ..< endy):
    var w = 0 # width of the row so far
    var i = 0 # byte in line.str
    # Skip cells till fromx.
    while w < iface.pos.fromx and i < line.str.len:
      let u = line.str.nextUTF8(i)
      w += u.width()
    let dls = by * display.width # starting position of row in display
    # Fill in the gap in case we skipped more cells than fromx mandates (i.e.
    # we encountered a double-width character.)
    var cf = line.findFormat(w)
    var nf = line.findNextFormat(w)
    var k = 0
    while k < w - iface.pos.fromx:
      display[dls + k] = FixedCell(str: str(" "))
      display[dls + k].setFormat(cf, bgcolor)
      inc k
    let startw = w # save this for later
    # Now fill in the visible part of the row.
    while i < line.str.len:
      let pw = w
      let pi = i
      let u = line.str.nextUTF8(i)
      let uw = u.width()
      w += uw
      if w > maxw:
        break
      if nf.pos != -1 and nf.pos <= pw:
        cf = nf
        nf = line.findNextFormat(pw)
      display[dls + k].setText(u, i, pi, uw, line.str)
      display[dls + k].setFormat(cf, bgcolor)
      inc k
      for i in 1 ..< uw:
        display[dls + k] = FixedCell()
        inc k
    if bgcolor != defaultColor:
      # Fill the screen if bgcolor is not default.
      let format = initFormat(bgcolor, defaultColor, {})
      for cell in display.mline(by, k):
        cell = FixedCell(str: str(" "), format: format)
    else:
      for cell in display.mline(by, k):
        cell = FixedCell()
    # Finally, override cell formatting for highlighted cells.
    let aw = display.width - (startw - iface.pos.fromx) # actual width
    let y = iface.pos.fromy + by
    for hl in iface.highlights:
      if y notin hl.starty .. hl.endy:
        continue
      let area = iface.colorArea(hl, iface.pos.fromy + by, startw .. startw + aw)
      for i in area:
        if i - startw >= display.width:
          break
        let n = dls + i - startw
        if hlcolor != defaultColor:
          display[n].format.bgcolor = hlcolor
        else:
          display[n].format.incl(ffReverse)
    inc by
  for y in by ..< display.height: # clear the rest
    for cell in display.mline(y):
      cell = FixedCell()

proc addBufferInterfaceModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(BufferInterfaceDef)
  ?ctx.registerClass(BufferInitDef)
  ?ctx.registerClass(HighlightDef)
  ok()

{.pop.}
