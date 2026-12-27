{.push raises: [].}

import std/posix

import config/chapath
import config/config
import config/conftypes
import config/cookie
import config/history
import config/mailcap
import config/mimetypes
import css/cell
import css/color
import css/render
import encoding/charset
import encoding/decoder
import io/chafile
import io/console
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import io/timeout
import js/constcharp
import js/cutils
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
import local/bufferiface
import local/lineedit
import local/select
import local/term
import server/connectionerror
import server/forkserver
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/chaos
import utils/cowstr
import utils/lrewrap
import utils/luwrap
import utils/opt
import utils/strwidth
import utils/tabutil
import utils/twtstr

type
  LineMode* = enum
    lmScript = "script"
    lmLocation = "location"
    lmUsername = "username"
    lmPassword = "password"
    lmCommand = "command"
    lmBuffer = "buffer"
    lmSearch = "search"
    lmGotoLine = "gotoLine"
    lmDownload = "download"
    lmAlert = "alert"
    lmMailcap = "mailcap"

  PagerAlertState = enum
    pasNormal = "normal"
    pasAlertOn = "alertOn"
    pasLoadInfo = "loadInfo"

  SurfaceType = enum
    stDisplay, stStatus

  Surface = object
    redraw: bool
    grid: FixedGrid

  UpdateStatusState = enum
    ussNone, ussUpdate, ussSkip

  # stream is written to ostream before cmd is started
  MailcapWriteItem {.final.} = ref object of MapData
    cmd: Str
    path: Str
    ostream: PosixStream

  CommandItem {.final.} = ref object of IntMapItem
    cmd: Str

  PagerObj = object of JSRootObj
    mailcapLoaded: bool
    hasload: bool # has a page been successfully loaded since startup?
    dumpConsoleFile: bool
    feedNext: bool
    paste: bool # set in fulfillAsk
    mousePaste: bool
    consoleLFSeen: bool
    updateStatus: UpdateStatusState
    alertState: PagerAlertState
    # current number prefix (when vi-numeric-prefix is true)
    precnum: int32
    consoleCacheId: int
    consoleFile: Str
    alerts: seq[Str]
    eval: JSValueTraced
    askCursor: int
    askPrompt: Str
    config: Config
    console: Console
    cookieJars: CookieJarMap
    surfaces: array[SurfaceType, Surface]
    consoleInit: BufferInit
    exitCode: int
    forkserver: ForkServer
    inputBuffer: Growbuf # currently uninterpreted characters
    lastAlert: Str # last alert seen by the user
    lineHist: array[LineMode, History]
    lineEdit*: LineEdit
    loader: FileLoader
    loaderPid: int
    luctx: LUContext
    menu: Select
    menuTail: Select
    numload: int # number of pages currently being loaded
    term*: Terminal
    timeouts: ptr TimeoutState
    tmpfSeq: uint
    attrs: WindowAttributes
    pidMap: IntMap # pid -> command
    handleInput: JSCallback
    showConsole: JSCallback
    askPromise: JSCallback
    autoMailcap: Mailcap
    mailcap: Mailcap
    mimeTypes: MimeTypes
    bufferInit: BufferInit # visible BufferInit (may != iface.init)
    bufferIface: BufferInterface # visible BufferInterface

  Pager* = JSRef[PagerObj]

# Forward declarations
proc addConsole2(pager: Pager; interactive: bool)
proc alert(pager: Pager; msg: sink Str)
proc redraw(pager: Pager)
proc windowChange(pager: Pager; ctx: JSContext): Opt[void]
proc bufWidth(pager: Pager): int
proc bufHeight(pager: Pager): int
proc jsQuit(ctx: JSContext; pager: Pager; code = 0): JSValue
proc queueStatusUpdate(pager: Pager)
proc getCacheFile(pager: Pager; cacheId: int; pid = -1): Str
proc getTempFile(pager: Pager; ext = str("")): Str
proc connected2(ctx: JSContext; pager: Pager; init: BufferInit): JSValue
proc findMailcapPrevNext(pager: Pager; init: BufferInit; i: int):
  tuple[prev, next: int]
proc copyLoadInfo(pager: Pager; init: BufferInit)
proc unregisterBufferIface(pager: Pager; iface: BufferInterface)
proc showConsole(pager: Pager; ctx: JSContext)
proc handleStderr(pager: Pager)
proc getClassID(t: typedesc[Pager]): JSClassID
proc unregisterBufferInit(pager: Pager; init: BufferInit)

proc surfaceSize(pager: Pager; t: SurfaceType): tuple[w, h: int] =
  case t
  of stDisplay: return (pager.bufWidth, pager.bufHeight)
  of stStatus: return (pager.attrs.width, 1)

proc clear(pager: Pager; t: SurfaceType) =
  let (w, h) = pager.surfaceSize(t)
  pager.surfaces[t] = Surface(
    grid: newFixedGrid(w, h),
    redraw: true
  )

template status(pager: Pager): Surface =
  pager.surfaces[stStatus]

template display(pager: Pager): Surface =
  pager.surfaces[stDisplay]

proc getHist(pager: Pager; mode: LineMode): History =
  if pager.lineHist[mode] == nil:
    pager.lineHist[mode] = newHistory(100)
  return pager.lineHist[mode]

# Call refreshStatusMsg if no alert is being displayed on the screen.
# Alerts take precedence over load info, but load info is preserved when no
# pending alerts exist.
# private
proc showAlerts(pager: Pager) =
  if (pager.alertState == pasNormal or
      pager.alertState == pasLoadInfo and pager.alerts.len > 0) and
      pager.inputBuffer == "" and pager.precnum <= 0:
    pager.queueStatusUpdate()

type CookieStreamOpaque {.final.} = ref object of RootObj
  pager: Pager
  buffer: Growbuf

proc onReadCookieStream(response: Response; opaque: RootRef) =
  const BufferSize = 4096
  let opaque = CookieStreamOpaque(opaque)
  let pager = opaque.pager
  let realm = pager.realm
  while true:
    let olen = opaque.buffer.len
    opaque.buffer.setLenUninit(olen + BufferSize)
    let n = response.stream.read(
      opaque.buffer.toOpenArray(olen, opaque.buffer.high))
    if n <= 0:
      opaque.buffer.setLen(olen)
      break
    opaque.buffer.setLen(olen + n)
  var lastlf = opaque.buffer.toOpenArray().rfind('\n')
  var i = 0
  # Syntax: {jarId} RS {url} RS {persist?} RS {header} [ CR {header} ... ] LF
  # (where RS is ASCII record separator)
  # Persist is ASCII digit 0 if persist, 1 if not.
  while i < lastlf:
    let jarId = opaque.buffer.until(RS, i)
    i += jarId.len + 1
    let urls = opaque.buffer.until(RS, i)
    i += urls.len + 1
    let persists = opaque.buffer.until(RS, i)
    i += persists.len + 1
    var headers: seq[ByteString] = @[]
    while i < opaque.buffer.len:
      let j = opaque.buffer.toOpenArray().findOrLen({'\n', '\r'}, i)
      headers.add(opaque.buffer.substr(i, j - 1).asByteString)
      i = j + 1
    let cookieJar = pager.cookieJars.getOrDefault(jarId.toOpenArray())
    let url = parseURL0(urls, realm)
    let persist = persists != "0"
    if cookieJar == nil or url == nil or persist and persists != "1":
      pager.alert(str("Error: received wrong set-cookie notification"))
      continue
    cookieJar.setCookie(headers, url, persist, http = true)
  if i > 0:
    opaque.buffer.delete(0 ..< i)

proc onFinishCookieStream(response: Response; opaque: RootRef; success: bool) =
  let pager = CookieStreamOpaque(opaque).pager
  pager.alert(str("Error: cookie stream broken"))

proc initCookieStream(opaque: RootRef; response: Response) =
  let pager = CookieStreamOpaque(opaque).pager
  if response == nil:
    pager.alert(str("failed to open cookie stream"))
    return
  # ugly hack, so that the cookie stream does not keep headless
  # instances running
  dec pager.loader.mapFds
  response.onRead = onReadCookieStream
  response.onFinish = onFinishCookieStream
  pager.loader.resume(response, opaque)

proc loadMailcap(pager: Pager; mailcap: var Mailcap; path: Str) =
  let res = mailcap.parseMailcap(path)
  if res.isErr:
    pager.alert(res.error)

# executed after prompting user
const DefaultMailcap = """
image/png;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
image/jpeg;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
image/bmp;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
image/gif;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
image/webp;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
image/svg+xml;	exec "$CHA_LIBEXEC_DIR"/img2html '%t' '%u'; htmloutput; needsimage
"""

# executed automatically
const DefaultAutoMailcap = """
text/gopher;	exec "$CHA_LIBEXEC_DIR"/gopher2html -u '%u'; htmloutput
text/gemini;	exec "$CHA_LIBEXEC_DIR"/gmi2html; htmloutput
text/markdown;	exec "$CHA_LIBEXEC_DIR"/md2html; htmloutput
text/x-ansi;	exec "$CHA_LIBEXEC_DIR"/ansi2html -st '%{title}'; htmloutput; needsstyle
text/x-dirlist;	exec "$CHA_LIBEXEC_DIR"/dirlist2html -t '%{title}'; htmloutput
text/uri-list;	exec "$CHA_LIBEXEC_DIR"/uri2html '%{title}'; htmloutput
application/xhtml+xml; exec cat; htmloutput
"""

proc loadAutoMailcap(pager: Pager) =
  # Backwards-compatibility: the default path used to be auto.mailcap, so
  # it is possible that
  # a) there is no ~/.chawan/mailcap, but there is ~/.chawan/auto.mailcap
  # b) there *is* a ~/.chawan/mailcap, but it is already assigned as the
  # non-auto mailcap
  # Here we make sure that both cases work as before.
  let config = pager.config
  if config{"autoMailcap"} == config.dir / str("mailcap"):
    if config{"autoMailcap"} in config{"mailcap"}: # case b
      pager.config.strs[coAutoMailcap] = config.dir / str("auto.mailcap")
    elif not fileExists(config{"autoMailcap"}):
      var autoMailcapPath = config.dir / str("auto.mailcap")
      if fileExists(autoMailcapPath): # case a
        pager.config.strs[coAutoMailcap] = move(autoMailcapPath)
  pager.loadMailcap(pager.autoMailcap, config{"autoMailcap"})
  pager.autoMailcap.parseBuiltin(DefaultAutoMailcap)

proc newPager*(config: Config; forkserver: ForkServer; ctx: JSContext;
    alerts: sink seq[Str]; eval: sink JSValueTraced; loader: FileLoader;
    loaderPid: int; console: Console; timeouts: ptr TimeoutState): Pager =
  let pager = ctx.jsNew PagerObj(
    config: config,
    forkserver: forkserver,
    term: newTerminal(newPosixStream(STDOUT_FILENO), config, loader),
    alerts: alerts,
    luctx: LUContext(),
    exitCode: -1,
    loader: loader,
    loaderPid: loaderPid,
    cookieJars: newCookieJarMap(),
    consoleCacheId: -1,
    console: console,
    timeouts: timeouts,
    consoleLFSeen: true,
    eval: eval,
  )
  if pager == nil:
    return Pager(nil)
  let proto = ctx.getClassProto(getClassID(Pager))
  let handleInput = JS_GetPropertyStr(ctx, proto.value,
    cstringConst("handleInput"))
  let showConsole = JS_GetPropertyStr(ctx, proto.value,
    cstringConst("showConsole"))
  if JS_IsException(handleInput.vc) or JS_IsException(showConsole.vc):
    return Pager(nil)
  if not JS_IsFunction(ctx, handleInput.vc) or
      not JS_IsFunction(ctx, showConsole.vc):
    pager.alert(str("handleInput/showConsole is not a function"))
    return Pager(nil)
  pager.handleInput = traceCallback(handleInput)
  pager.showConsole = traceCallback(showConsole)
  let request = ctx.newRequest(str("x-cha-cookie:stream"), internal = true)
  let cookieStreamOpaque = CookieStreamOpaque(pager: pager)
  pager.loader.fetch(request, initCookieStream, cookieStreamOpaque)
  block history:
    let hist = newHistory(pager.config{"historySize"}, getUnixSeconds())
    if f := chafile.afopen(pager.config{"historyFile"}, "r"):
      if hist.parse(f).isErr:
        hist.transient = true
        pager.alert(str("failed to read history"))
    pager.lineHist[lmLocation] = hist
  block cookie:
    if file := chafile.afopen(pager.config{"cookieFile"}, "r"):
      if pager.cookieJars.parse(file, pager.alerts).isErr:
        pager.cookieJars.transient = true
        pager.alert(str("failed to read cookies"))
  pager.loadAutoMailcap()
  for p in config{"mimeTypes"}:
    if f := chafile.afopen(p, "r"):
      let res = pager.mimeTypes.parseMimeTypes(f)
      if res.isErr:
        pager.alert(initStrM(str("error reading file "), p))
  return pager

proc makeDataDir(pager: Pager) =
  # Try to ensure that we have a data directory.
  if mkdir(pager.config.dataDir.toCString(), 0o700) < 0 and errno == ENOENT:
    # try creating parent dirs
    var s = initGrowbuf(pager.config.dataDir)
    var i = 1
    while (i = s.toOpenArray().find('/', i); i > 0):
      s[i] = '\0'
      if mkdir(cast[cstring](s.p), 0o755) < 0 and errno != EEXIST:
        return # something went very wrong; bail
      s[i] = '/'
      inc i
    # maybe it works now?
    discard mkdir(pager.config.dataDir.toCString(), 0o700)

proc cleanup(pager: Pager) =
  discard pager.term.quit() # maybe stdout is closed, but we don't mind here
  let hist = pager.lineHist[lmLocation]
  var needDataDir = true
  if not hist.transient:
    let hasConfigDir = dirExists(pager.config.dir)
    if hasConfigDir:
      needDataDir = false
      pager.makeDataDir()
    if hist.write(pager.config{"historyFile"}).isErr:
      if hasConfigDir:
        # History is enabled by default, so do not print the error
        # message if no config dir exists.
        pager.alert(str("failed to save history"))
  if pager.cookieJars.needsWrite():
    if needDataDir:
      pager.makeDataDir()
    if pager.cookieJars.write(pager.config{"cookieFile"}).isErr:
      pager.alert(str("failed to save cookies"))
  for msg in pager.alerts:
    discard chaStderr.write(initStrM("cha: ", msg, "\n").toOpenArray())
  pager.timeouts = nil
  # break up cycles
  for it in pager.loader.data:
    # note: we do not mark connection handle environments, so depending on
    # the Window finalizer to do this for us would be unsound
    if it != nil:
      if pager.config{"headless"} != hmFalse and it of BufferInterfaceData:
        BufferInterfaceData(it).iface.stop()
      else:
        pager.loader.pollData.unregister(it.stream.fd)
      pager.loader.unset(it)
  if pager.config{"headless"} != hmFalse:
    # try to wait for stopped buffer for debugging (but don't waste too
    # much time on it)
    pager.loader.pollData.poll(20)
  pager.handleStderr()
  if pager.console != nil and pager.dumpConsoleFile:
    if file := chafile.afopen(pager.consoleFile, "r+"):
      var buffer {.noinit.}: array[1024, uint8]
      while (let n = file.read(buffer); n != 0):
        if chaStderr.write(buffer.toOpenArray(0, n - 1)).isErr:
          break

proc runJSJobs(pager: Pager; ctx: JSContext): Opt[void] =
  let rt = JS_GetRuntime(ctx)
  while (let task = rt.popTask(); task != nil):
    if task.cb(task.ctx, task.env).isErr:
      #TODO not convinced that this is actually needed
      pager.console.error(initStrM("Exception in task from source ",
        task.source, ": ", task.ctx.getExceptionMsg()))
    rt.runMicrotasks()
  ctx.logPromises(pager.console.err)
  if pager.exitCode != -1:
    return err()
  ok()

proc evalAction(pager: Pager; ctx: JSContext; arg0: int32;
    oval: var JSValueTraced): JSValue =
  let rt = JS_GetRuntime(ctx)
  var val = oval
  if not JS_IsFunction(ctx, val): # yes, this looks weird, but it's correct
    pager.term.catchSigint()
    let inScript = rt.getOpaque().inScript
    val = ctx.evalFunction(val.toJSValue())
    rt.cleanUpCallback(inScript)
    pager.term.respectSigint()
    if JS_IsFunction(ctx, val):
      # optimization: skip this eval on the next call.
      oval = val
  # If an action evaluates to a function that function is evaluated too.
  if JS_IsFunction(ctx, val):
    let fun = traceCallback(val.toJSValue())
    pager.term.catchSigint()
    val = if arg0 != 0:
      trace(ctx.invokeCallback(fun, JS_UNDEFINED.vc, ctx.toJSConst(arg0)))
    else: # no precnum
      trace(ctx.invokeCallback(fun, JS_UNDEFINED.vc))
    pager.term.respectSigint()
  val.toJSValue()

proc toJS(ctx: JSContext; input: MouseInput): JSValue =
  #TODO might want to make this an opaque type
  let obj = ?ctx.newObject()
  let t = input.t
  let button = input.button
  let mods = cast[int32](input.mods)
  let (x, y) = input.pos
  if ctx.definePropertyConvert(obj, jstT, t).isErr or
      ctx.definePropertyConvert(obj, jstButton, button).isErr or
      ctx.definePropertyConvert(obj, jstMods, mods).isErr or
      ctx.definePropertyConvert(obj, jstX, x).isErr or
      ctx.definePropertyConvert(obj, jstY, y).isErr:
    return JS_EXCEPTION
  obj.toJSValue()

proc handleKeyEnd(pager: Pager; ctx: JSContext; e: InputEvent): JSCode =
  let arg0 = trace(ctx.toJS(e.t))
  if JS_IsException(arg0.vc):
    pager.console.writeException(ctx)
    return fjOk
  let arg1 = trace(if e.t == ietMouse: ctx.toJS(e.m) else: JS_UNDEFINED)
  if JS_IsException(arg0.vc):
    pager.console.writeException(ctx)
    return fjOk
  pager.term.catchSigint()
  let this = trace(ctx.toJS(pager))
  let res = trace(ctx.invokeCallback(pager.handleInput, this.vc, arg0.vc,
    arg1.vc))
  pager.term.respectSigint()
  if JS_IsException(res):
    if pager.exitCode != -1: # quit() called
      return fjErr
    # user code, so catch & log exceptions here
    pager.console.writeException(ctx)
  fjOk

proc handleUserInput(pager: Pager; ctx: JSContext): JSValue =
  if pager.term.fillInputBuffer().isErr:
    return ctx.jsQuit(pager, 1)
  let pasteHack = pager.mousePaste and not pager.term.hasBracketedPaste()
  while e := pager.term.readEvent():
    case e.t
    of ietKey: pager.inputBuffer &= e.c
    of ietWindowChange: ?pager.windowChange(ctx)
    of ietRedraw: pager.redraw()
    of ietKeyEnd, ietPaste, ietMouse:
      if e.t == ietKeyEnd and pasteHack:
        continue
      ?pager.handleKeyEnd(ctx, e)
  if pasteHack and pager.inputBuffer.len > 0:
    # hack: when we have no bracketed paste, we pretend that all keys sent
    # together on middle click are a single event.
    ?pager.handleKeyEnd(ctx, InputEvent(t: ietPaste))
  return JS_UNDEFINED

proc runInit(pager: Pager; ctx: JSContext; proto: JSObject;
    pages: openArray[JSValue]; contentType: Str; charset: Charset;
    history, pipe: bool): Opt[void] =
  let pager = ?ctx.toJSObj(pager)
  let pages = ?trace(ctx.newArrayFrom(pages))
  let contentType = ?trace(ctx.toJS(contentType))
  let charset = ?trace(ctx.toJS(charset))
  let rt = JS_GetRuntime(ctx)
  let inScript = rt.getOpaque().inScript
  discard ?trace(ctx.invoke(pager, ctx.getAtom(jstMain), pages.vc,
    contentType.vc, charset.vc, ctx.toJSConst(history), ctx.toJSConst(pipe)))
  rt.cleanUpScript(inScript)
  ok()

# Note: this function does not work correctly if start < x of last written char
proc writeStatusMessage(status: var Surface; str: openArray[char];
    format = Format(); start = 0; maxwidth = -1): int =
  var maxwidth = maxwidth
  if maxwidth == -1:
    maxwidth = status.grid.width
  var x = start
  let e = min(start + maxwidth, status.grid.width)
  if x >= e:
    return x
  status.redraw = true
  for u in str.points:
    var u = u
    var w = u.width()
    if u == uint32('\t'):
      w = ((x + 8) and not 7) - x
    if x + w > e: # clip if we overflow (but not on exact fit)
      break
    if u.isControlChar():
      if u == uint32('\t'):
        while w > 0:
          status.grid[x].str = str(" ")
          status.grid[x].format = format
          inc x
          dec w
        continue
      status.grid[x].str = u.controlToVisual()
    else:
      status.grid[x].str = u.toUTF8()
    status.grid[x].format = format
    let nx = x + w
    inc x
    while x < nx: # clear unset cells
      status.grid[x] = FixedCell()
      inc x
  let res = x
  while x < e:
    status.grid[x] = FixedCell()
    inc x
  res

# Note: should only be called directly after user interaction.
proc refreshStatusMsg(pager: Pager) =
  let init = pager.bufferInit
  if init == nil or pager.askPromise != nil or pager.lineEdit != nil:
    return
  if pager.precnum > 0:
    discard pager.status.writeStatusMessage(
      initStrM(pager.precnum, pager.inputBuffer).toOpenArray())
  elif pager.inputBuffer != "":
    discard pager.status.writeStatusMessage(pager.inputBuffer.toOpenArray())
  elif pager.alerts.len > 0:
    pager.alertState = pasAlertOn
    discard pager.status.writeStatusMessage(pager.alerts[0].toOpenArray())
    # save to alert history
    if pager.lastAlert != "":
      let hist = pager.getHist(lmAlert)
      hist.addInput(move(pager.lastAlert))
    pager.lastAlert = move(pager.alerts[0])
    pager.alerts.delete(0)
  else:
    let fgcolor = if bifCrashed in init.flags:
      ANSIColor(1).cellColor()
    else:
      defaultColor
    let config = pager.config
    var format = initFormat(defaultColor, fgcolor, config{"status.formatMode"})
    pager.alertState = pasNormal
    var msg = initGrowbuf()
    let iface = pager.bufferIface
    if config{"showCursorPosition"} and iface != nil and iface.numLines > 0:
      msg.addM(iface.cursory + 1, '/', iface.numLines, " (",
        iface.atPercentOf(), "%)")
    else:
      msg &= "Viewing"
    if bifCrashed in init.flags:
      msg &= " CRASHED!"
    msg.addM(" <", init.title)
    let hover = if config{"showHoverLink"} and iface != nil:
      iface.getHoverText()
    else:
      str("")
    let sl = hover.width()
    var l = 0
    var i = 0
    var maxw = pager.status.grid.width - 1
    if sl > 0:
      maxw -= 2 # -2 for '>' and one blank
    while i < msg.len:
      let pi = i
      let u = msg.toOpenArray().nextUTF8(i)
      l += u.width()
      if l + sl > maxw:
        i = pi
        break
    msg.setLen(i)
    if i > 0 and l < maxw:
      msg &= '>'
      if sl > 0 and l < maxw:
        msg &= ' '
    msg &= hover
    if iface == nil or iface.numLines == 0:
      msg &= "\tNo Line"
    discard pager.status.writeStatusMessage(msg.toOpenArray(), format)

proc drawBufferAdvance(s: openArray[char]; bgcolor: CellColor; oi, ox: var int;
    ex: int): Str =
  var ls = initGrowbufOfCap(s.len)
  var i = oi
  var x = ox
  while x < ex and i < s.len:
    let pi = i
    let u = s.nextUTF8(i)
    let uw = u.width()
    x += uw
    if u in TabPUARange:
      # PUA tabs can be expanded to hard tabs if
      # * they are correctly aligned
      # * they don't have a bgcolor (terminals will fail to output bgcolor with
      #   tabs)
      if bgcolor == defaultColor and (x and 7) == 0:
        ls &= '\t'
      else:
        ls.setLenFill(ls.len + uw, ' ')
    else:
      ls &= s.toOpenArray(pi, i - 1)
  oi = i
  ox = x
  ls.toStr()

proc drawBufferLine(opaque: JSRootRef; iface: BufferInterface;
    s: openArray[char]; formats: openArray[SimpleFormatCell]): Opt[void] =
  let pager = Pager(opaque)
  let term = pager.term
  var x = 0
  var i = 0
  let bgcolor = iface.bgcolor
  let bgformat = term.reduceFormat(initFormat(bgcolor, defaultColor, {}))
  if bgcolor != defaultColor and (formats.len == 0 or formats[0].pos > 0):
    ?term.processFormat(bgformat)
  for f in formats:
    var ff = f.format
    if ff.bgcolor == defaultColor:
      ff.bgcolor = iface.bgcolor
    let termBgcolor = term.getCurrentBgcolor()
    let ls = s.drawBufferAdvance(termBgcolor, i, x, f.pos)
    ?term.processOutputString(ls.toOpenArray(), trackCursor = false)
    if i < s.len:
      ?term.processFormat(term.reduceFormat(ff))
  if i < s.len:
    let termBgcolor = term.getCurrentBgcolor()
    let ls = s.drawBufferAdvance(termBgcolor, i, x, int.high)
    ?term.processOutputString(ls.toOpenArray(), trackCursor = false)
  if bgcolor != defaultColor and x < iface.init.width:
    ?term.processFormat(bgformat)
    let spaces = ' '.repeat(iface.init.width - x)
    ?term.processOutputString(spaces.toOpenArray(), trackCursor = false)
  ?term.processFormat(Format())
  term.cursorNextLine()

type CachedImageEnv {.final.} = ref object of RootObj
  pager: Pager
  cachedImage: CachedImage
  iface: BufferInterface
  cacheId: int

proc loadCachedImage3(opaque: RootRef; response: Response) =
  let env = CachedImageEnv(opaque)
  let pager = env.pager
  let cachedImage = env.cachedImage
  let loader = pager.loader
  # remove previous step
  loader.removeCachedItem(env.cacheId)
  if response == nil:
    return
  loader.close(response)
  let cacheId = response.outputId
  if cachedImage.state == cisCanceled:
    loader.removeCachedItem(cacheId)
    return
  let ps = loader.openCachedItem(cacheId)
  if ps == nil:
    loader.removeCachedItem(cacheId)
    return
  let mem = ps.mmap()
  ps.sclose()
  if mem == nil:
    loader.removeCachedItem(env.cacheId)
    return
  env.iface.queueDraw()
  cachedImage.data = mem
  cachedImage.state = cisLoaded
  cachedImage.cacheId = cacheId
  cachedImage.transparent =
    response.headers.getFirst(byteStr("Cha-Image-Sixel-Transparent")) == "1"
  let plens = response.headers.getFirst(byteStr("Cha-Image-Sixel-Prelude-Len"))
  cachedImage.preludeLen = parseIntP(plens.toOpenArray()).get(0)

proc loadCachedImage2(env: CachedImageEnv; response: Response) =
  let pager = env.pager
  let cachedImage = env.cachedImage
  if response == nil:
    return
  let cacheId = response.outputId
  env.cacheId = cacheId
  let loader = pager.loader
  if cachedImage.state == cisCanceled:
    loader.removeCachedItem(cacheId)
    return
  let realm = pager.realm
  let headers = realm.newHeaders(hgRequest, @{
    byteStr("Cha-Image-Dimensions"):
      initDimsHeader(cachedImage.width, cachedImage.height)
  })
  var url: URL
  case pager.term.imageMode
  of imSixel:
    url = parseURL0("img-codec+x-sixel:encode", realm)
    headers.add(byteStr("Cha-Image-Sixel-Halfdump"), byteStr("1"))
    headers.add(byteStr("Cha-Image-Sixel-Palette"),
      uint32(pager.term.sixelRegisterNum).toStr().asByteString)
    headers.add(byteStr("Cha-Image-Offset"),
      initDimsHeader(cachedImage.offx, cachedImage.erry))
    headers.add(byteStr("Cha-Image-Crop-Width"),
      cachedImage.dispw.toStr().asByteString)
  of imKitty:
    url = parseURL0("img-codec+png:encode", realm)
  of imNone:
    chaAssert false
  let request = realm.newRequest(
    url,
    httpMethod = hmPost,
    headers = headers,
    body = RequestBody(t: rbtCache, cacheId: cacheId),
    tocache = true,
    internal = true
  )
  loader.fetch(request, loadCachedImage3, env)
  loader.close(response)

proc loadCachedImageResize(opaque: RootRef; response: Response) =
  let env = CachedImageEnv(opaque)
  # we must remove the previous cached item, but only after resize is done
  env.pager.loader.removeCachedItem(env.cacheId)
  env.loadCachedImage2(response)

proc loadCachedImage0(opaque: RootRef; response: Response) =
  let env = CachedImageEnv(opaque)
  let pager = env.pager
  let cachedImage = env.cachedImage
  let bmp = cachedImage.bmp
  # remove previous step
  pager.loader.removeCachedItem(bmp.cacheId)
  if response == nil:
    return
  let cacheId = response.outputId # set by loader in tocache
  if cachedImage.state == cisCanceled: # container is no longer visible
    pager.loader.removeCachedItem(cacheId)
    return
  if cachedImage.width == bmp.width and cachedImage.height == bmp.height:
    # skip resize
    env.loadCachedImage2(response)
    return
  # resize
  # use a temp file, so that img-resize can mmap its output
  let realm = pager.realm
  let headers = realm.newHeaders(hgRequest, @{
    byteStr("Cha-Image-Dimensions"): initDimsHeader(bmp.width, bmp.height),
    byteStr("Cha-Image-Target-Dimensions"):
      initDimsHeader(cachedImage.width, cachedImage.height)
  })
  let request = realm.newRequest(
    str("cgi-bin:resize"),
    httpMethod = hmPost,
    headers = headers,
    body = RequestBody(t: rbtCache, cacheId: cacheId),
    tocache = true
  )
  env.cacheId = cacheId
  pager.loader.fetch(request, loadCachedImageResize, env)
  pager.loader.close(response)

proc loadCachedImage(pager: Pager; iface: BufferInterface; bmp: NetworkBitmap;
    width, height, offx, erry, dispw: int) =
  if bifCrashed in iface.init.flags:
    return # shareCachedItem will fail, so suppress its error message
  let cachedImage = CachedImage(
    bmp: bmp,
    width: width,
    height: height,
    offx: offx,
    erry: erry,
    dispw: dispw
  )
  if not pager.loader.shareCachedItem(bmp.cacheId, pager.loader.clientPid,
      iface.process):
    pager.alert(str("Error: received incorrect cache ID from buffer"))
    return
  let request = pager.realm.newRequest(
    initStrM("img-codec+", bmp.contentType.after('/'), ":decode"),
    httpMethod = hmPost,
    body = RequestBody(t: rbtCache, cacheId: bmp.cacheId),
    tocache = true,
    internal = true
  )
  let opaque = CachedImageEnv(
    pager: pager,
    cachedImage: cachedImage,
    iface: iface
  )
  pager.loader.fetch(request, loadCachedImage0, opaque)
  iface.addCachedImage(cachedImage)

proc initImages(pager: Pager; iface: BufferInterface) =
  let term = pager.term
  let bufWidth = pager.bufWidth
  let bufHeight = pager.bufHeight
  let maxwpx = bufWidth * pager.attrs.ppc
  let maxhpx = bufHeight * pager.attrs.ppl
  let imageMode = term.imageMode
  let pid = iface.process
  for image in iface.images:
    let dims = term.positionImage(image.x, image.y, image.x - iface.fromx,
      image.y - iface.fromy, image.offx, image.offy, image.width,
      image.height, maxwpx, maxhpx)
    if not dims.onScreen:
      continue
    let imageId = image.bmp.imageId
    let canvasImage = term.takeImage(pid, imageId, bufHeight, dims)
    if canvasImage != nil:
      term.addImage(canvasImage)
      continue
    let cachedOffx = if imageMode == imSixel: dims.offx else: 0
    let cachedErry = if imageMode == imSixel: dims.erry else: 0
    let cachedDispw = if imageMode == imSixel: dims.dispw else: 0
    let width = image.width
    let height = image.height
    let cached = iface.findCachedImage(imageId, width, height, cachedOffx,
      cachedErry, cachedDispw)
    if cached == nil:
      pager.loadCachedImage(iface, image.bmp, width, height, cachedOffx,
        cachedErry, cachedDispw)
      continue
    if cached.state == cisLoaded:
      let canvasImage = newCanvasImage(cached.data, pid, cached.preludeLen,
        image.bmp, dims, cached.transparent)
      term.addImage(canvasImage)
  # updateImages yields all scrolled Sixel images damaged by checkImageDamage
  # with a new Y error.  For these, we have to reload the cached image.
  for canvasImage in term.updateImages(bufWidth, bufHeight):
    let cachedOffx = if imageMode == imSixel: canvasImage.dims.offx else: 0
    let cachedErry = if imageMode == imSixel: canvasImage.dims.erry else: 0
    let cachedDispw = if imageMode == imSixel: canvasImage.dims.dispw else: 0
    let width = canvasImage.dims.width
    let height = canvasImage.dims.height
    let cached = iface.findCachedImage(canvasImage.bmp.imageId,
      width, height, cachedOffx, cachedErry, cachedDispw)
    if cached == nil:
      pager.loadCachedImage(iface, canvasImage.bmp, width, height,
        cachedOffx, cachedErry, cachedDispw)
      canvasImage.damaged = false
    elif cached.state != cisLoaded:
      canvasImage.damaged = false
    else:
      canvasImage.updateImage(cached.data, cached.preludeLen)

proc getAbsoluteCursorXY(pager: Pager; iface: BufferInterface): PagePos =
  var cursorx = 0
  var cursory = 0
  if pager.askPromise != nil:
    return (pager.askCursor, pager.attrs.height - 1)
  elif pager.lineEdit != nil:
    return (pager.lineEdit.getCursorX(), pager.attrs.height - 1)
  elif (let menu = pager.menu; menu != nil):
    return (menu.getCursorX(), menu.getCursorY())
  elif iface != nil:
    if pager.alertState == pasNormal:
      #TODO this really doesn't belong in draw...
      iface.clearHover()
    cursorx = iface.acursorx
    cursory = iface.acursory
  return (cursorx, cursory)

proc highlightColor(pager: Pager): CellColor =
  if pager.attrs.colorMode != cmMonochrome:
    return pager.config{"highlightColor"}.cellColor()
  return defaultColor

proc needsRedraw(pager: Pager; iface: BufferInterface): bool =
  return pager.display.redraw or pager.status.redraw or
    pager.menu != nil and pager.menu.redraw or
    pager.lineEdit != nil and pager.lineEdit.redraw or
    iface != nil and iface.redraw

proc draw(pager: Pager): Opt[void] =
  # Returns err() if the terminal signaled EOF.
  let term = pager.term
  let iface = pager.bufferIface
  let redraw = pager.needsRedraw(iface)
  if redraw:
    # Note: lack of redraw does not necessarily mean that we send nothing to
    # the terminal, but that we at most only send a few cursor movement
    # controls.
    term.initFrame()
  var imageRedraw = false
  var hasMenu = false
  let bufHeight = pager.bufHeight
  let hlcolor = pager.highlightColor
  if iface != nil:
    if iface.redraw:
      iface.drawLines(pager.display.grid, hlcolor)
      if pager.config{"highlightMarks"}:
        iface.highlightMarks(pager.display.grid, hlcolor)
      iface.redraw = false
      pager.display.redraw = true
      imageRedraw = true
      let diff = pager.term.updateScroll(iface.process, iface.fromx, iface.fromy)
      if diff != 0 and abs(diff) <= (bufHeight + 1) div 2:
        if diff > 0:
          pager.term.scrollDown(diff, bufHeight)
        else:
          pager.term.scrollUp(-diff, bufHeight)
  else:
    if pager.display.redraw:
      pager.clear(stDisplay)
    pager.term.unsetScroll()
  var select = pager.menuTail
  while select != nil:
    if select.redraw or pager.display.redraw:
      select.drawSelect(pager.display.grid)
      select.redraw = false
      pager.display.redraw = true
      imageRedraw = false
      hasMenu = true
    select = Select(select.prev)
  if pager.display.redraw:
    pager.term.writeGrid(pager.display.grid)
    pager.display.redraw = false
  if pager.status.redraw:
    pager.term.writeGrid(pager.status.grid, 0, pager.attrs.height - 1)
    pager.status.redraw = false
  elif pager.lineEdit != nil and pager.lineEdit.redraw:
    pager.lineEdit.generateOutput(hlcolor, pager.status.grid)
    pager.term.writeGrid(pager.status.grid, 0, pager.attrs.height - 1)
    pager.lineEdit.redraw = false
  if pager.term.imageMode != imNone:
    if imageRedraw:
      # init images only after term canvas has been finalized
      pager.initImages(iface)
    elif hasMenu and pager.term.imageMode == imKitty:
      # Kitty can't really deal with text layered both on top of *and*
      # under images.
      #
      # Well, it can, but only in a peculiar way: background color is
      # part of the text layer, so with our image model we'd have to
      # a) specify bgcolor for the menu and b) use sub-optimal in-cell
      # positioning.  (You'll understand why if you try to implement it.)
      #
      # Ugh. :(
      pager.term.clearImages(bufHeight)
  let (cursorx, cursory) = pager.getAbsoluteCursorXY(iface)
  let mouse = not pager.mousePaste
  let bgcolor = if iface != nil: iface.bgcolor else: defaultColor
  pager.term.draw(redraw, mouse, cursorx, cursory, bufHeight, bgcolor)

proc writeAskPrompt(pager: Pager) =
  pager.askCursor =
    pager.status.writeStatusMessage(pager.askPrompt.toOpenArray())

proc initBuffer(pager: Pager; bufferConfig: BufferConfig;
    loaderConfig: LoaderClientConfig; request: Request; url: URL;
    contentType, filterCmd: sink Str; metaRefresh: MetaRefresh;
    historyOrigin: sink Str = str(""); title: sink Str = str("");
    redirectDepth = 0; flags: set[BufferInitFlag] = {};
    charsetStack: seq[Charset] = @[]): BufferInit =
  let res = pager.loader.startRequest(request, loaderConfig)
  if res.isErr:
    pager.alert(initStrM("failed to start request for ", request.url.toStr(),
      " (", res.error, ")"))
    return BufferInit(nil)
  let stream = res.get
  pager.loader.pollData.register(stream.fd, POLLIN)
  let init = pager.realm.newBufferInit(bufferConfig, loaderConfig, url,
    request, pager.attrs, title, redirectDepth, flags, contentType, filterCmd,
    charsetStack, historyOrigin, metaRefresh)
  init.stream = stream
  let data = BufferInitData(init: init, stream: stream)
  pager.loader.put(data)
  return init

proc addInterface(pager: Pager; init: BufferInit; stream: PosixStream;
    phandle: ProcessHandle): BufferInterface =
  stream.setBlocking(false)
  let iface = pager.realm.newBufferInterface(stream, pager.loader, phandle,
    addr pager.attrs, init)
  if iface != nil:
    let data = BufferInterfaceData(stream: iface.stream, iface: iface)
    pager.loader.register(data, POLLIN)
  return iface

proc alertExitCode(pager: Pager; cmd: Str; ret: cint) =
  pager.alert(initStrM("Command ", cmd, " exited with code ", ret))

template myExec(cmd: cstring) =
  discard execl("/bin/sh", "sh", "-c", cmd, nil)
  exitnow(127)

proc defaultEnv(pager: Pager): seq[EnvVar] =
  let init = pager.bufferInit
  if init != nil:
    return @[
      (str("CHA_URL"), init.url.toStr()),
      (str("CHA_CHARSET"), init.charset.toStr())
    ]
  return @[]

proc setEnvVars0(pager: Pager; env: openArray[EnvVar]): Opt[void] =
  for it in env:
    ?setEnv(it.name, it.value)
  ok()

proc setEnvVars(pager: Pager; env: openArray[EnvVar]) =
  if pager.setEnvVars0(env).isErr:
    pager.alert(str("Warning: failed to set some environment variables"))

# Run process (and suspend the terminal controller).
# For the most part, this emulates system(3).
proc runCommand(pager: Pager; cmd: Str; suspend, wait: bool;
    env: openArray[EnvVar]): Opt[cint] {.noinit.} =
  if suspend:
    ?pager.term.quit()
    pager.term.blockSigint()
  case (let pid = fork(); pid)
  of -1:
    pager.alert(str("Failed to run process"))
    if suspend:
      ?pager.term.restart()
    return ok(1)
  of 0:
    if pager.setEnvVars0(env).isErr:
      quit(1)
    if not suspend:
      closeStdin()
      closeStdout()
      closeStderr()
    else:
      if pager.term.istream != nil:
        pager.term.istream.moveFd(STDIN_FILENO)
    myExec(cmd.toCString())
  else:
    var wstatus: cint
    if suspend:
      while waitpid(pid, wstatus, 0) == -1:
        if errno != EINTR:
          ?pager.term.restart()
    else:
      pager.pidMap.put(CommandItem(n: int(pid), cmd: cmd))
    if not suspend:
      return ok(0)
    if wait:
      ?pager.term.anyKey()
    pager.term.unblockSigint()
    ?pager.term.restart()
    pager.redraw()
    var code = cint(0)
    if WIFEXITED(wstatus):
      code = WEXITSTATUS(wstatus)
    elif WIFSIGNALED(wstatus):
      code = 128 + WTERMSIG(wstatus)
    return ok(code)

proc windowChange(pager: Pager; ctx: JSContext): Opt[void] =
  # maybe we didn't change dimensions, just color mode
  let dimChange = pager.attrs.width != pager.term.attrs.width or
    pager.attrs.height != pager.term.attrs.height or
    pager.attrs.ppc != pager.term.attrs.ppc or
    pager.attrs.ppl != pager.term.attrs.ppl
  pager.attrs = pager.term.attrs
  if dimChange:
    pager.term.unsetScroll()
    if pager.lineEdit != nil:
      pager.lineEdit.windowChange(pager.attrs)
    for st in SurfaceType:
      pager.clear(st)
    if pager.menu != nil:
      pager.menu.windowChange(pager.bufWidth, pager.bufHeight)
    if pager.askPromise != nil:
      pager.writeAskPrompt()
    pager.queueStatusUpdate()
  let arg0 = ?trace(ctx.toJS(ietWindowChange))
  let this = trace(ctx.toJS(pager))
  discard ?trace(ctx.invokeCallback(pager.handleInput, this.vc, arg0.vc))
  ok()

# Apply siteconf settings to a request.
# Note that this may modify the URL passed.
proc applySiteconf(pager: Pager; ctx: JSContext; url: URL;
    charsetOverride: Charset; loaderConfig: var LoaderClientConfig;
    ourl: var URL; cookieJarId, filterCmd: var Str;
    flags: var set[BufferInitFlag]; metaRefresh: var MetaRefresh):
    BufferConfig =
  result = BufferConfig(
    userStyle: @[pager.config{"userStyle"}],
    scripting: pager.config{"scripting"},
    charsets: pager.config{"documentCharset"},
    images: pager.config{"images"},
    styling: pager.config{"styling"},
    autofocus: pager.config{"autofocus"},
    headless: pager.config{"headless"},
    charsetOverride: charsetOverride,
    markLinks: pager.config{"markLinks"}
  )
  metaRefresh = pager.config{"metaRefresh"}
  flags.toggleIf(bifHistory, pager.config{"history"})
  flags.toggleIf(bifVisited, pager.config{"visited"})
  flags.toggleIf(bifAskDownloadDir, pager.config{"askDownloadDir"})
  flags.toggleIf(bifRefererFrom, pager.config{"refererFrom"})
  let proxy = pager.config{"proxy"}
  loaderConfig = LoaderClientConfig(
    originURL: url.toStr(),
    defaultHeaders: pager.config{"defaultHeaders"}.toList(),
    cookiejar: nil,
    proxy: if proxy != nil: proxy.toStr() else: str(""),
    allowSchemes: {stData, stCache, stStream},
    cookieMode: pager.config{"cookie"},
    insecureSslNoVerify: false
  )
  let host = url.host
  let surl = url.toStr()
  cookieJarId = host
  for sc in pager.config.siteconf:
    let matches = (case sc.matchType
    of smUrl: sc.regex.match(surl.toOpenArray())
    of smHost: sc.regex.match(host.toOpenArray()))
    if not matches:
      continue
    if sc.fun != nil:
      var tmpUrl = newURL(url)
      let arg0 = trace(ctx.toJS(tmpUrl))
      if JS_IsException(arg0.vc):
        pager.alert(initStrM("Error rewriting URL: ", ctx.getExceptionMsg()))
      else:
        let ret = trace(ctx.invokeCallback(sc.fun, JS_UNDEFINED.vc, arg0.vc))
        if not JS_IsException(ret.vc):
          # Warning: we must only print exceptions if the *call* returned one.
          # Conversion may simply error out because the function didn't return a
          # new URL, and that's fine.
          var nu: URL
          if ctx.fromJS(ret.vc, nu).isOk:
            tmpUrl = nu
        else:
          let msg = ctx.getExceptionMsg()
          pager.alert(initStrM("Error rewriting URL: ", msg))
          pager.console.write(msg)
          pager.console.flush()
      if tmpUrl.toStr() != surl:
        ourl = tmpUrl
        return
    for e in sc.entries:
      # we dispatch on class first to skip the object variant check
      case e.t
      of cocBit:
        let bit = e.bit
        case e.opt
        of coCookie: loaderConfig.cookieMode = bit.cookieMode
        of coScripting: result.scripting = bit.scriptingMode
        of coRefererFrom: flags.toggleIf(bifRefererFrom, bit.bool)
        of coImages: result.images = bit.bool
        of coStyling: result.styling = bit.bool
        of coInsecureSslNoVerify: loaderConfig.insecureSslNoVerify = bit.bool
        of coAutofocus: result.autofocus = bit.bool
        of coMetaRefresh: metaRefresh = bit.metaRefresh
        of coHistory: flags.toggleIf(bifHistory, bit.bool)
        of coVisited: flags.toggleIf(bifVisited, bit.bool)
        of coMarkLinks: result.markLinks = bit.bool
        of coAskDownloadDir: flags.toggleIf(bifAskDownloadDir, bit.bool)
        else: chaAssert false
      of cocStr:
        case e.opt
        of coShareCookieJar: cookieJarId = e.str
        of coUserStyle: result.userStyle.add(e.str)
        of coAuthorStyleTitle: result.authorStyleTitle = e.str
        of coFilterCmd: filterCmd = e.str
        else: chaAssert false
      of cocCharsetSeq:
        chaAssert e.opt == coDocumentCharset
        result.charsets = e.charsetSeq
      of cocURL:
        chaAssert e.opt == coProxy
        loaderConfig.proxy = e.url.toStr()
      of cocHeaders:
        chaAssert e.opt == coDefaultHeaders
        let init = e.headers
        if init.clear:
          loaderConfig.defaultHeaders = init.s
          loaderConfig.defaultHeaders.sort()
        else:
          var headers = move(loaderConfig.defaultHeaders)
          headers.add(init.s)
          headers.sort()
          for it in headers.mitems:
            if loaderConfig.defaultHeaders.len <= 0 or
                it.name != loaderConfig.defaultHeaders[^1].name:
              loaderConfig.defaultHeaders.add(move(it))
            else:
              loaderConfig.defaultHeaders[^1] = move(it)
      else: chaAssert false
  if result.images:
    result.imageTypes = pager.mimeTypes.image
  result.userAgent =
    loaderConfig.defaultHeaders.getFirst(byteStr("User-Agent")).toStr()

proc applyCookieJar(pager: Pager; loaderConfig: var LoaderClientConfig;
    cookieJarId: sink Str) =
  if loaderConfig.cookieMode != cmNone:
    var cookieJar = pager.cookieJars.getOrDefault(cookieJarId.toOpenArray())
    if cookieJar == nil:
      cookieJar = pager.cookieJars.addNew(cookieJarId)
    loaderConfig.cookieJar = cookieJar

proc gotoURL0(pager: Pager; request: Request; flags: set[BufferInitFlag];
    bufferConfig: BufferConfig; loaderConfig: LoaderClientConfig;
    title, contentType, historyOrigin: sink Str; redirectDepth: int; url: URL;
    filterCmd: sink Str; metaRefresh: MetaRefresh): BufferInit =
  let url = if url != nil: url else: request.url
  let init = pager.initBuffer(bufferConfig, loaderConfig, request, url,
    contentType, filterCmd, metaRefresh, historyOrigin, title, redirectDepth,
    flags)
  if init == nil:
    return init
  inc pager.numload
  return init

proc createPipe(pager: Pager): (PosixStream, PosixStream) =
  var pipefds {.noinit.}: array[2, cint]
  if pipe(pipefds) == -1:
    pager.alert(str("Failed to create pipe"))
    return (nil, nil)
  return (newPosixStream(pipefds[0]), newPosixStream(pipefds[1]))

proc addConsoleFile(pager: Pager): Opt[ChaFile] =
  let url = parseURL0("stream:console", pager.realm)
  let ps = pager.loader.addPipe(url.pathname)
  if ps == nil:
    return err()
  ps.setCloseOnExec()
  let file = ?ps.fdopen("w")
  let response = pager.loader.doRequest(pager.realm.newRequest(url))
  if response.stream == nil:
    discard file.close()
    return err()
  let cacheId = pager.loader.addCacheFile(response.outputId)
  if cacheId == -1:
    discard file.close()
    return err()
  pager.loader.close(response)
  pager.consoleCacheId = cacheId
  pager.consoleFile = pager.getCacheFile(cacheId)
  ok(file)

proc addConsole0(pager: Pager; close: bool): bool =
  let oldCacheId = pager.consoleCacheId
  if f := pager.addConsoleFile():
    if oldCacheId != -1:
      pager.loader.removeCachedItem(oldCacheId)
    pager.console.setStream(f, close)
    return true
  return false

proc addConsole2(pager: Pager; interactive: bool) =
  if interactive and pager.config{"consoleBuffer"}:
    if pager.addConsole0(close = false):
      pager.console.log(
        str("Type (M-c) console.hide() to return to buffer mode."))
      pager.console.flush()
      return
    pager.alert(str("Failed to open temp file for console"))

# Execute cmd, with ps moved onto stdin, os onto stdout, and the browser
# console onto stderr.
# ps remains open, but os is consumed.
proc execPipe(pager: Pager; cmd: Str; ps, os: PosixStream): cint
    {.noinit.} =
  let westream = pager.forkserver.westream
  let pid = fork()
  if pid == 0:
    ps.moveFd(STDIN_FILENO)
    os.moveFd(STDOUT_FILENO)
    westream.moveFd(STDERR_FILENO)
    myExec(cmd.toCString())
  else:
    if pid == -1:
      pager.alert(str("Failed to fork process"))
    os.sclose()
    return cint(pid)

proc execPipeWait(pager: Pager; cmd: Str; ps, os: PosixStream): cint =
  let pid = pager.execPipe(cmd, ps, os)
  if pid == -1:
    return 1
  var wstatus = cint(0)
  while waitpid(Pid(pid), wstatus, 0) == -1:
    if errno != EINTR:
      break
  if WIFSIGNALED(wstatus):
    return 128 + WTERMSIG(wstatus)
  return WEXITSTATUS(wstatus)

proc execPipeSink(pager: Pager; cmd: Str; istream: PosixStream): PosixStream =
  let (pins, pouts) = pager.createPipe()
  if pins == nil:
    istream.sclose()
    return nil
  pins.setCloseOnExec()
  let pid = pager.execPipe(cmd, istream, pouts)
  istream.sclose()
  if pid == -1:
    return nil
  return pins

# ps and os are both consumed.
# If not the empty string, path will be removed once cmd exits.
proc execCmdUnlink(pager: Pager; cmd, path: Str): int {.noinit.} =
  let westream = pager.forkserver.westream
  let pid = fork()
  if pid == 0:
    closeStdin()
    closeStdout()
    westream.moveFd(STDERR_FILENO)
    let pid2 = fork()
    if pid2 == 0:
      myExec(cmd.toCString())
    else:
      var code = cint(1)
      if pid2 != -1:
        var wstatus: cint
        while waitpid(pid2, wstatus, 0) == -1:
          if errno != EINTR:
            break
        if WIFEXITED(wstatus):
          code = WEXITSTATUS(wstatus)
        elif WIFSIGNALED(wstatus):
          code = 128 + WTERMSIG(wstatus)
        else:
          code = 0
      discard unlink(path.toCString())
      quit(code)
  else:
    if pid == -1:
      pager.alert(str("Failed to fork process"))
    pager.pidMap.put(CommandItem(n: int(pid), cmd: cmd))
    return pid

# Pipe output of an x-ansioutput mailcap command to the text/x-ansi handler.
proc ansiDecode(pager: Pager; url: URL; ishtml: bool; istream: PosixStream):
    PosixStream =
  let entry = pager.autoMailcap.findMailcapEntry(str("text/x-ansi"),
    str("text/x-ansi"), url)
  if entry == nil:
    istream.sclose()
    pager.alert(str("No text/x-ansi entry found"))
    return nil
  var canpipe = true
  let cmd = unquoteCommand(entry.cmd, str("text/x-ansi"), str(""), url,
    canpipe)
  if not canpipe:
    istream.sclose()
    pager.alert(
      str("Error: could not pipe to text/x-ansi, decoding as text/plain"))
    return nil
  return pager.execPipeSink(cmd, istream)

# Pipe input into the mailcap command, and discard its output.
# If needsterminal, leave stderr and stdout open and wait for the process.
# Consumes stream.
proc runMailcapWritePipe(pager: Pager; stream: PosixStream;
    needsterminal: bool; cmd: Str): Opt[void] =
  if needsterminal:
    ?pager.term.quit()
    pager.term.blockSigint()
  let pid = fork()
  if pid == -1:
    stream.sclose()
    pager.alert(str("Error: failed to fork mailcap write process"))
  elif pid == 0:
    # child process
    stream.moveFd(STDIN_FILENO)
    if not needsterminal:
      closeStdout()
      closeStderr()
    myExec(cmd.toCString())
  else:
    # parent
    stream.sclose()
    if needsterminal:
      var x: cint
      while waitpid(pid, x, 0) == -1:
        if errno != EINTR:
          break
      pager.term.unblockSigint()
      ?pager.term.restart()
  ok()

proc writeToFile(istream: PosixStream; outpath: Str): bool =
  discard unlink(outpath.toCString())
  let ps = newPosixStream(outpath, O_WRONLY or O_CREAT or O_EXCL, 0o600)
  if ps == nil:
    istream.sclose()
    return false
  var buffer {.noinit.}: array[4096, uint8]
  var n = 0
  while (n = istream.read(buffer); n > 0):
    if ps.writeLoop(buffer.toOpenArray(0, n - 1)).isErr:
      n = -1
      break
  ps.sclose()
  istream.sclose()
  n == 0

# Save input in a file, run the command, and redirect its output to a
# new buffer.
# needsterminal is ignored.
proc runMailcapReadFile(pager: Pager; stream: PosixStream; cmd, outpath: Str;
    pouts: PosixStream): cint {.noinit.} =
  let westream = pager.forkserver.westream
  case (let pid = fork(); pid)
  of -1:
    pager.alert(str("Error: failed to fork mailcap read process"))
    pouts.sclose()
    return cint(pid)
  of 0:
    # child process
    westream.moveFd(STDIN_FILENO)
    pager.term.istream.sclose()
    pager.term.ostream.sclose()
    if not stream.writeToFile(outpath):
      quit(1)
    let ps = newPosixStream("/dev/null")
    let ret = pager.execPipeWait(cmd, ps, pouts)
    discard unlink(outpath.toCString())
    quit(int(ret))
  else: # parent
    pouts.sclose()
    return cint(pid)

# Save input in a file, run the command, and discard its output.
# If needsterminal, leave stderr and stdout open and wait for the process.
# Consumes stream.
proc runMailcapWriteFile(pager: Pager; stream: PosixStream;
    needsterminal: bool; cmd, outpath: Str): Opt[void] =
  discard mkdir(pager.config{"tmpdir"}.toCString(), 0o700)
  if needsterminal:
    ?pager.term.quit()
    let os = newPosixStream(dup(pager.term.ostream.fd))
    if not stream.writeToFile(outpath) or os.fd == -1:
      if os.fd != -1:
        os.sclose()
      ?pager.term.restart()
      pager.alert(str("Error: failed to write file for mailcap process"))
    else:
      pager.term.blockSigint()
      let ret = pager.execPipeWait(cmd, pager.term.istream, os)
      discard unlink(outpath.toCString())
      pager.term.unblockSigint()
      ?pager.term.restart()
      if ret != 0:
        pager.alertExitCode(cmd, ret)
  else:
    # don't block
    discard unlink(outpath.toCString())
    let ostream = newPosixStream(outpath, O_WRONLY or O_CREAT or O_EXCL, 0o600)
    if ostream != nil:
      let item = MailcapWriteItem(
        stream: stream,
        ostream: ostream,
        cmd: cmd,
        path: outpath
      )
      stream.setBlocking(false)
      pager.loader.register(item, POLLIN)
    else:
      pager.alert(str("Failed to create temp file"))
      stream.sclose()
  ok()

proc runBrowsecapWrite(pager: Pager; needsterminal: bool; cmd: Str):
    Opt[void] =
  let code = ?pager.runCommand(cmd, needsterminal, wait = false, [])
  if code != 0:
    pager.alertExitCode(cmd, code)
  ok()

# Search for a mailcap entry, and if found, execute the specified command
# and pipeline the input and output appropriately.
# There are four possible outcomes:
# * pipe stdin, discard stdout
# * pipe stdin, read stdout
# * write to file, run, discard stdout
# * write to file, run, read stdout
# If needsterminal is specified, and stdout is not being read, then the
# pager is suspended until the command exits.
#TODO add support for edit/compose
proc runMailcap(pager: Pager; init: BufferInit; entry: MailcapEntry):
    Opt[void] =
  let url = init.url
  let stream = init.ostream
  let ext = url.pathname.afterLast('.')
  var outpath = pager.getTempFile(ext)
  let nametemplate = entry.find(nfNametemplate)
  if nametemplate != nil:
    outpath = unquoteCommand(nametemplate.value, init.contentType, outpath,
      url)
  var canpipe = true
  let cmd = unquoteCommand(entry.cmd, init.contentType, outpath, url, canpipe)
  let ishtml = mfHtmloutput in entry.flags
  let needsterminal = mfNeedsterminal in entry.flags
  block needsConnect:
    if entry.flags * {mfCopiousoutput, mfHtmloutput, mfAnsioutput,
        mfSaveoutput} == {}:
      # No output. Resume here, so that blocking needsterminal filters work.
      pager.loader.resume(init.istreamOutputId)
      let res = if canpipe:
        pager.runMailcapWritePipe(stream, needsterminal, cmd)
      else:
        pager.runMailcapWriteFile(stream, needsterminal, cmd, outpath)
      if res.isErr:
        init.flags.incl(bifMailcapCancel)
        return err()
      # stream is already closed
      break needsConnect # never connect here, since there's no output
    var (pins, pouts) = pager.createPipe()
    if pins == nil:
      stream.sclose() # connect: false implies that we consumed the stream
      break needsConnect
    pins.setCloseOnExec()
    let pid = if canpipe:
      # Pipe input into the mailcap command, then read its output into a buffer.
      # needsterminal is ignored.
      pager.execPipe(cmd, stream, pouts)
    else:
      pager.runMailcapReadFile(stream, cmd, outpath, pouts)
    stream.sclose()
    if pid == -1:
      break needsConnect
    let isansi = mfAnsioutput in entry.flags
    if not ishtml and isansi:
      let pins2 = pager.ansiDecode(url, ishtml, pins)
      if pins2 == nil:
        break needsConnect
      pins = pins2
      # kind of a hack; we aren't modifying contentType here because
      # that would break reload.
      init.shortContentType = str("text/x-ansi")
    let realm = pager.realm
    let url = parseURL0(initStrM("stream:", pid), realm)
    pager.loader.passFd(url.pathname, pins.fd)
    let response = pager.loader.doRequest(realm.newRequest(url))
    if mfNeedsstyle in entry.flags or isansi:
      # ansi always needs styles
      init.config.styling = true
    if mfNeedsimage in entry.flags:
      init.config.images = true
    if mfSaveoutput in entry.flags:
      init.flags.incl(bifSave)
    if ishtml or isansi:
      init.flags.incl(bifHTML)
    else:
      init.flags.excl(bifHTML)
    init.flags.incl(bifRedirected)
    init.ostream = response.stream
    init.ostreamOutputId = response.outputId
    return ok()
  init.flags.incl(bifMailcapCancel)
  ok()

proc runBrowsecap(pager: Pager; init: BufferInit; entry: MailcapEntry):
    Opt[void] =
  let url = init.url
  let stream = init.ostream
  let typeBuf = initStrM(url.scheme, "/",
    init.request.httpMethod.toStr().toLowerAscii())
  var dummy: bool
  let cmd = unquoteCommand(entry.cmd, typeBuf, url.pathname, url, dummy,
    uriparams = true)
  let ishtml = mfHtmloutput in entry.flags
  let needsterminal = mfNeedsterminal in entry.flags
  block needsConnect:
    if entry.flags * {mfCopiousoutput, mfHtmloutput, mfAnsioutput,
        mfSaveoutput} == {}:
      # No output.
      stream.sclose()
      let res = pager.runBrowsecapWrite(needsterminal, cmd)
      if res.isErr:
        init.flags.incl(bifMailcapCancel)
        return err()
      # stream is already closed
      break needsConnect # never connect here, since there's no output
    var (pins, pouts) = pager.createPipe()
    if pins == nil:
      stream.sclose() # connect: false implies that we consumed the stream
      break needsConnect
    pins.setCloseOnExec()
    # Pipe input into the mailcap command, then read its output into a buffer.
    # needsterminal is ignored.
    let pid = pager.execPipe(cmd, stream, pouts)
    stream.sclose()
    if pid == -1:
      break needsConnect
    let isansi = mfAnsioutput in entry.flags
    if not ishtml and isansi:
      let pins2 = pager.ansiDecode(url, ishtml, pins)
      if pins2 == nil:
        break needsConnect
      pins = pins2
      # kind of a hack; we aren't modifying contentType here because
      # that would break reload.
      init.shortContentType = str("text/x-ansi")
    let realm = pager.realm
    let url = parseURL0(initStrM("stream:", pid), realm)
    pager.loader.passFd(url.pathname, pins.fd)
    let response = pager.loader.doRequest(realm.newRequest(url))
    if mfNeedsstyle in entry.flags or isansi:
      # ansi always needs styles
      init.config.styling = true
    if mfNeedsimage in entry.flags:
      init.config.images = true
    if mfSaveoutput in entry.flags:
      init.flags.incl(bifSave)
    if ishtml or isansi:
      init.flags.incl(bifHTML)
    else:
      init.flags.excl(bifHTML)
    init.flags.incl(bifRedirected)
    init.ostream = response.stream
    init.ostreamOutputId = response.outputId
    return ok()
  init.flags.incl(bifMailcapCancel)
  ok()

proc fail(pager: Pager; ctx: JSContext; init: BufferInit; errorMessage: Str):
    JSValue =
  dec pager.numload
  let msg = ?trace(ctx.toJS(errorMessage))
  return ctx.connected(init, bcrFail, msg.vc)

proc saveEntry(pager: Pager; contentType: Str; entry: MailcapEntry) =
  let path = pager.config{"autoMailcap"}
  if pager.autoMailcap.saveEntry(path, contentType, entry).isErr:
    pager.alert(initStrM("Could not write to ", path))

proc initMailcap(pager: Pager; ctx: JSContext; init: BufferInit): JSValue =
  # contentType must have been set by applyResponse.
  if init.shortContentType.startsWith("text/"):
    # prepare content type for %{charset}
    init.contentType.setContentTypeAttr(str("charset"), init.charset.toStr())
  let entry = if bifForceType in init.flags:
    pager.autoMailcap.findMailcapEntry(init.shortContentType, init.contentType,
      init.url)
  else:
    pager.autoMailcap.findMailcapEntryMut(init.shortContentType,
      init.contentType, init.url)
  if init.shortContentType == "text/html":
    init.flags.incl(bifHTML)
    return ctx.connected2(pager, init)
  if init.shortContentType == "text/plain" or bifSave in init.flags:
    return ctx.connected2(pager, init)
  if entry != nil:
    if pager.runMailcap(init, entry).isErr:
      return ctx.jsQuit(pager, 1)
    return ctx.connected2(pager, init)
  elif pager.config{"headless"} != hmFalse:
    return ctx.connected2(pager, init)
  else:
    let (_, i) = pager.findMailcapPrevNext(init, -1)
    if i < 0 and init.shortContentType.isTextType():
      return ctx.connected2(pager, init)
    return ctx.connected(init, bcrMailcap, ctx.toJSConst(i))

proc handleRead(pager: Pager; ctx: JSContext; data: BufferInitData): JSValue =
  let init = data.init
  case init.connectionState
  of cdsBeforeResult:
    var res = int(ceLoaderGone)
    var msg: Str
    init.stream.withPacketReaderFire r:
      #TODO throw on malformed packets
      r.assert(r.sread(res))
      if res == 0: # continue
        r.assert(r.sread(init.istreamOutputId))
        init.connectionState = cdsBeforeStatus
        let host = init.url.host
        if host != "":
          init.loadInfo = initStrM("Connected to ", host, ".  Downloading...")
          pager.copyLoadInfo(init)
        r.assert(r.sread(init.loaderConfig.originIp))
      else:
        r.assert(r.sread(msg))
    if res != 0: # done
      if res == int(ceMailcap):
        pager.unregisterBufferInit(init)
        var state = MailcapParser(lenient: true)
        let entry = MailcapEntry()
        var t: Str
        let res = state.parseEntry(msg.toOpenArray(), entry, t)
        if res.isOk:
          if mfUri in entry.flags:
            let url = init.url
            var dummy: bool
            let cmd = unquoteCommand(entry.cmd, init.contentType, url.pathname,
              url, dummy, shellQuote = false, uriparams = true)
            let url2 = parseURL0(cmd, ctx)
            if url2 != nil:
              let redirect = ctx.newRequest(url2, init.request.httpMethod,
                body = init.request.body)
              let arg0 = ?trace(ctx.toJS(redirect))
              return ctx.connected(init, bcrRedirect, arg0.vc, force = true)
            else:
              state.error = str("received invalid URL from x-uri")
          else:
            init.ostream = newPosixStream("/dev/null")
            if init.ostream != nil:
              if pager.runBrowsecap(init, entry).isErr:
                return ctx.jsQuit(pager, 1)
              let response = ctx.newResponse(init.request, nil, -1)
              init.applyResponse(response, pager.mimeTypes)
              return ctx.connected2(pager, init)
            else:
              state.error = str("out of file descriptors")
        msg = initStrM("internal error: ", state.error)
      if msg == "":
        msg = getLoaderErrorMessage(res)
      return pager.fail(ctx, init, msg)
  of cdsBeforeStatus:
    pager.loader.unregister(data)
    let stream = move(init.stream)
    let response = ctx.newResponse(init.request, stream, init.istreamOutputId)
    stream.withPacketReaderFire r:
      r.assert(r.sread(response.status))
      r.assert(r.sreadList(response.headers))
    init.applyResponse(response, pager.mimeTypes)
    let redirect = response.getRedirect(init.request)
    let arg0 = ?trace(if redirect != nil:
      ctx.toJS(redirect)
    else:
      JS_UNDEFINED)
    let cres = if redirect != nil:
      bcrRedirect
    elif response.status == 401:
      bcrUnauthorized
    else:
      # This forces client to ask for confirmation before quitting.
      pager.hasload = true
      if bifHistory in init.flags:
        if bifVisited in init.flags:
          let origin = if init.historyOrigin != "":
            init.historyOrigin
          else:
            init.url.authOrigin.s
          pager.lineHist[lmLocation].addURL(init.url.toStr(), origin)
        else:
          pager.lineHist[lmLocation].addRaw(init.url.toStr())
      init.istreamOutputId = response.outputId
      init.ostream = stream
      if init.filterCmd != "":
        pager.setEnvVars(pager.defaultEnv())
        init.ostream = pager.execPipeSink(init.filterCmd, init.ostream)
        if init.ostream == nil:
          return pager.fail(ctx, init, str("failed to filter buffer"))
      return pager.initMailcap(ctx, init)
    stream.sclose()
    return ctx.connected(init, cres, arg0.vc)
  return JS_UNDEFINED

proc handleReadMailcap(pager: Pager; item: MailcapWriteItem) =
  var fail = false
  var buffer {.noinit.}: array[4096, char]
  while true:
    let n = item.stream.read(buffer)
    if n < 0:
      let e = errno
      if e != EAGAIN and e != EWOULDBLOCK and e != EINTR:
        fail = true
      break
    if n == 0:
      pager.loader.unregister(item)
      item.stream.sclose()
      item.ostream.sclose()
      discard pager.execCmdUnlink(item.cmd, item.path)
      break
    if item.ostream.writeLoop(buffer.toOpenArray(0, n - 1)).isErr:
      fail = true
      break
  if fail:
    pager.loader.unregister(item)
    item.stream.sclose()
    item.ostream.sclose()
    discard unlink(item.path.toCString())
    pager.alert(initStrM("Failed to write temp file for command ", item.cmd))

proc ifaceDead(pager: Pager; ctx: JSContext; iface: BufferInterface) =
  let isConsole = iface.init == pager.consoleInit
  if isConsole:
    pager.dumpConsoleFile = true
  iface.init.flags.incl(bifCrashed)
  pager.unregisterBufferIface(iface)
  pager.console.error(str("Error in buffer"), iface.init.url.toStr())
  pager.console.flush()
  if not isConsole:
    pager.showConsole(ctx)
  dec pager.numload

proc handleRead(pager: Pager; ctx: JSContext; fd: cint): JSValue =
  if pager.term.istream != nil and fd == pager.term.istream.fd:
    return pager.handleUserInput(ctx)
  elif fd == pager.forkserver.estream.fd:
    pager.handleStderr()
  elif fd in pager.loader.unregistered:
    discard # ignore (see handleError)
  elif (let data = pager.loader.get(fd); data != nil):
    if data of BufferInitData:
      return pager.handleRead(ctx, BufferInitData(data))
    elif data of BufferInterfaceData:
      let iface = BufferInterfaceData(data).iface
      case ctx.handleCommand(iface)
      of irOk:
        if pager.bufferIface == iface and iface.refreshStatus:
          pager.showAlerts()
        iface.refreshStatus = false
      of irException:
        pager.console.writeException(ctx)
        pager.ifaceDead(ctx, iface)
      of irEOF: pager.ifaceDead(ctx, iface)
    elif data of MailcapWriteItem:
      pager.handleReadMailcap(MailcapWriteItem(data))
    else:
      pager.loader.onRead(fd)
  else:
    chaAssert false
  return JS_UNDEFINED

proc handleWrite(pager: Pager; fd: cint): bool =
  if pager.term.ostream != nil and pager.term.ostream.fd == fd:
    let res = pager.term.flush()
    if res.isErr:
      return false
    if res.get:
      pager.loader.pollData.unregister(pager.term.ostream.fd)
      pager.term.registeredFlag = false
  elif fd in pager.loader.unregistered:
    discard # ignore (see handleError)
  else:
    let iface = BufferInterfaceData(pager.loader.get(fd)).iface
    # if flushWrite errors out, then poll will notify us anyway
    discard iface.flushWrite()
  true

proc handleError(pager: Pager; ctx: JSContext; fd: cint): Opt[bool] =
  if pager.term.istream != nil and fd == pager.term.istream.fd:
    pager.alert(str("error in tty"))
    return ok(false)
  elif fd == pager.forkserver.estream.fd:
    pager.alert(str("fork server crashed"))
    return ok(false)
  elif fd in pager.loader.unregistered:
    # this fd is already unregistered in this cycle.
    # it is possible that another handle has taken the same fd number, in
    # that case we must suppress the error in this cycle and wait for the
    # next one.
    discard
  elif (let data = pager.loader.get(fd); data != nil):
    if data of BufferInitData:
      let init = BufferInitData(data).init
      discard ?trace(pager.fail(ctx, init, str("loader died while loading")))
    elif data of BufferInterfaceData:
      let iface = BufferInterfaceData(data).iface
      pager.ifaceDead(ctx, iface)
    elif data of MailcapWriteItem:
      pager.handleReadMailcap(MailcapWriteItem(data))
    else:
      discard pager.loader.onError(fd) #TODO handle connection error?
  else:
    pager.showConsole(ctx)
  ok(true)

var signalPipeFd {.global.} = cint(-1)

proc handleSignalWrite(sig: cint) {.cdecl.} =
  let n = if sig == SIGCHLD: 1'u8 else: 0'u8
  discard write(signalPipeFd, unsafeAddr n, 1)

proc handleSighup(sig: cint) {.cdecl.} =
  if acceptSigint:
    sigintCaught = true
  let n = 2'u8
  discard write(signalPipeFd, unsafeAddr n, 1)
  # We have blocked SIGHUP from killing us, but it may well be that we
  # got into this situation because we froze and the user yanked the
  # terminal together with us.
  # To ensure halfway sensible operation in this case, we queue
  # a SIGALRM which will murder the process after 10 seconds.
  # This should give more than enough time for us to quit correctly
  # (or not, but what can you do).
  discard alarm(10)

proc setupSignals(pager: Pager): PosixStream =
  let (reader, writer) = pager.createPipe()
  if reader == nil:
    return nil
  writer.setCloseOnExec()
  writer.setBlocking(false)
  signalPipeFd = writer.fd
  discard chaos.signal(SIGINT, handleSighup)
  discard chaos.signal(SIGCHLD, handleSignalWrite)
  discard chaos.signal(chaos.SIGWINCH, handleSignalWrite)
  reader.setCloseOnExec()
  reader.setBlocking(false)
  return reader

proc hasSelectFds(pager: Pager): bool =
  return not pager.timeouts[].empty or pager.numload > 0 or
    pager.loader.hasFds()

proc handleSigchld(pager: Pager): Opt[void] =
  var wstatus: cint
  var pid: int
  while (pid = int(waitpid(Pid(-1), wstatus, WNOHANG)); pid == -1):
    if errno != EINTR:
      return err() # ECHILD, stop looking
  let item = CommandItem(pager.pidMap.pop(pid))
  if item != nil:
    if WIFEXITED(wstatus):
      let n = WEXITSTATUS(wstatus)
      if n != 0:
        pager.alert(initStrM("Command ", item.cmd, " exited with code ", n))
    elif WIFSIGNALED(wstatus):
      let sig = WTERMSIG(wstatus)
      # following were likely sent by the user, so don't bother alerting
      if sig != SIGINT and sig != SIGTERM and sig != SIGKILL:
        pager.alert(initStrM("Command ", item.cmd, " crashed"))
  ok()

proc inputLoop(pager: Pager; ctx: JSContext): Opt[void] =
  pager.loader.pollData.register(pager.term.istream.fd, POLLIN)
  let signals = pager.setupSignals()
  if signals == nil:
    return err()
  pager.loader.pollData.register(signals.fd, POLLIN)
  while true:
    let timeout = pager.timeouts[].sortAndGetTimeout()
    pager.loader.pollData.poll(timeout)
    pager.loader.blockRegister()
    for event in pager.loader.pollData.events:
      let efd = event.fd
      if (event.revents and POLLIN) != 0:
        if event.fd == signals.fd:
          var sigwinch = false
          var sigchld = 0u
          var buffer {.noinit.}: array[256, uint8]
          while (let n = signals.read(buffer); n > 0):
            for c in buffer.toOpenArray(0, n - 1):
              if c == 1: # SIGCHLD
                inc sigchld
              elif c == 2: # SIGHUP
                pager.exitCode = 0
                return err()
              else: # 0, SIGWINCH
                sigwinch = true
          for u in 0 ..< sigchld:
            if pager.handleSigchld().isErr:
              break
          if sigwinch:
            if pager.term.queryWindowSize().isErr:
              return ok()
            ?pager.windowChange(ctx)
        else:
          discard ?trace(pager.handleRead(ctx, efd))
      if (event.revents and POLLOUT) != 0:
        if not pager.handleWrite(efd):
          return ok()
      if (event.revents and POLLERR) != 0 or (event.revents and POLLHUP) != 0:
        if not ?pager.handleError(ctx, efd):
          return ok()
    pager.term.catchSigint()
    if pager.timeouts[].run(ctx, pager.console):
      if pager.consoleInit != nil:
        pager.consoleInit.flags.incl(bifTailOnLoad)
    pager.term.respectSigint()
    pager.loader.unblockRegister()
    pager.loader.unregistered.setLen(0)
    ?pager.runJSJobs(ctx)
    if pager.bufferInit == nil and pager.lineEdit == nil:
      # No buffer to display.
      # Perhaps we failed to load every single URL the user passed us...
      if pager.hasload:
        # ...or at least one connection has succeeded, but we have nothing
        # to display.  Normally, this means that the input stream has been
        # redirected to a file or to an external program, so we can't just
        # exit without potentially interrupting that stream.
        #TODO: a better UI would be querying the number of ongoing streams in
        # loader, and then asking for confirmation if there is at least one.
        discard pager.term.anyKey("Hit any key to quit Chawan:", bottom = true)
      return ok()
    case pager.updateStatus
    of ussNone, ussSkip: discard
    of ussUpdate: pager.refreshStatusMsg()
    pager.updateStatus = ussNone
    if pager.draw().isErr:
      return ok()
  ok()

proc headlessLoop(pager: Pager; ctx: JSContext): Opt[void] =
  while pager.hasSelectFds():
    let timeout = pager.timeouts[].sortAndGetTimeout()
    pager.loader.pollData.poll(timeout)
    pager.loader.blockRegister()
    for event in pager.loader.pollData.events:
      let efd = event.fd
      if (event.revents and POLLIN) != 0:
        discard ?trace(pager.handleRead(ctx, efd))
      if (event.revents and POLLOUT) != 0:
        if not pager.handleWrite(efd):
          return ok()
      if (event.revents and POLLERR) != 0 or (event.revents and POLLHUP) != 0:
        if not ?pager.handleError(ctx, efd):
          return ok()
    pager.loader.unblockRegister()
    pager.loader.unregistered.setLen(0)
    discard pager.timeouts[].run(ctx, pager.console)
    ?pager.runJSJobs(ctx)
  ok()

proc run*(pager: Pager; ctx: JSContext; pages: openArray[JSValue];
    contentType: Str; charset: Charset; history: bool): int =
  var istream: PosixStream = nil
  let ps = newPosixStream(STDIN_FILENO)
  if pager.config{"headless"} == hmFalse:
    let os = newPosixStream(STDOUT_FILENO)
    if ps.isatty():
      istream = ps
    if os.isatty():
      if istream == nil:
        istream = newPosixStream("/dev/tty", O_RDONLY, 0)
    else:
      istream = nil
    if istream == nil:
      pager.config.bits[coHeadless].headlessMode = hmDump
  pager.loader.pollData.register(pager.forkserver.estream.fd, POLLIN)
  let sr = pager.term.start(istream)
  if sr.isErr:
    return
  pager.attrs = pager.term.attrs
  for st in SurfaceType:
    pager.clear(st)
  pager.addConsole2(istream != nil)
  let pipe = not ps.isatty()
  if pipe:
    pager.loader.passFd(str("-"), ps.fd)
  let headless = pager.config{"headless"} != hmFalse
  # we don't want history for dump/headless mode
  let history = headless and history
  let proto = ctx.getClassProto(getClassID(Pager))
  let res = pager.runInit(ctx, proto, pages, contentType, charset, history,
    pipe)
  if res.isOk:
    pager.showAlerts()
    let res = if not headless:
      pager.inputLoop(ctx)
    else:
      pager.headlessLoop(ctx)
    if res.isOk:
      if not res.isErr and headless:
        let fun = JS_GetPropertyStr(ctx, proto.value,
          cstringConst("drawBuffers"))
        if JS_IsException(fun.vc):
          pager.console.writeException(ctx)
        elif not JS_IsFunction(ctx, fun.vc):
          pager.alert(str("Pager#drawBuffers is not a function"))
        else:
          let cb = traceCallback(fun)
          let this = trace(ctx.toJS(pager))
          let res = trace(ctx.invokeCallback(cb, this.vc))
          if JS_IsException(res.vc):
            pager.console.writeException(ctx)
    elif pager.exitCode == -1:
      pager.console.writeException(ctx)
      pager.exitCode = 1
  elif pager.exitCode == -1:
    pager.console.writeException(ctx)
    pager.exitCode = 1
  pager.cleanup()
  max(pager.exitCode, 0)

proc externIntoImpl(pager: Pager; cmd: cstring; ins: openArray[char]): bool =
  pager.setEnvVars(pager.defaultEnv())
  let file = chafile.popen(cmd, "w")
  if file == nil:
    return false
  # It is OK if a process refuses to read all input.
  discard file.write(ins)
  let rv = file.pclose()
  if rv == -1:
    return false
  return rv == 0

jsClassDef(Pager):
  jsget Pager, paste # private
  jsget Pager, consoleCacheId # private
  jsget Pager, lastAlert # private
  jsget Pager, lineEdit # private
  jsget Pager, loaderPid # public
  jsget Pager, menu # public
  jsget Pager, bufferInit # private
  jsget Pager, bufferIface # private

  jsgetset Pager, feedNext # private
  jsgetset Pager, alertState # private
  jsgetset Pager, consoleInit # private
  jsgetset Pager, numload # private

  proc mark(rt: JSRuntime; pager: Pager; markFunc: JS_MarkFunc) {.jsmark.} =
    if pager.term != nil:
      rt.markObj(pager.term.config, markFunc)

  # private
  proc bufWidth(pager: Pager): int {.jsfget.} =
    return pager.attrs.width

  # private
  proc bufHeight(pager: Pager): int {.jsfget.} =
    return pager.attrs.height - 1

  # private
  proc statusWidth(pager: Pager): int {.jsfget.} =
    return pager.status.grid.width

  # private
  proc updateTitle(pager: Pager; init: BufferInit) {.jsfunc.} =
    pager.term.queueTitle(init.title)

  # private
  proc clearCachedImages(pager: Pager; iface: BufferInterface) {.jsfunc.} =
    if pager.term.imageMode != imNone:
      iface.clearCachedImages(pager.loader)

  # private
  proc setBufferInit(ctx: JSContext; pager: Pager; init: BufferInitNil)
      {.jsfset: "bufferInit".} =
    pager.bufferInit = init.get

  # private
  proc setBufferIface(ctx: JSContext; pager: Pager; iface: BufferInterface) {.
      jsfset: "bufferIface".} =
    pager.bufferIface = iface

  # private
  proc setLineEdit0(ctx: JSContext; pager: Pager; mode: LineMode;
      prompt: Str; obj = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    var current = str("")
    var hide = false
    var update = JSCallback(nil)
    discard ?ctx.fromJSGetProp(obj, "current", current)
    discard ?ctx.fromJSGetProp(obj, "hide", hide)
    discard ?ctx.fromJSGetProp(obj, "update", update)
    var resolve: JSCallback
    var reject: JSCallback
    let res = ?ctx.newPromiseCapability(resolve, reject)
    let hist = pager.getHist(mode)
    let lineEdit = readLine(ctx, prompt, current, pager.attrs.width, hide,
      hist, pager.luctx, update, resolve)
    if lineEdit == nil:
      return JS_EXCEPTION # OOM
    pager.lineEdit = lineEdit
    res.toJSValue()

  # private
  proc unsetLineEdit(pager: Pager) {.jsfunc.} =
    pager.lineEdit = LineEdit(nil)

  # private
  proc writeInputBuffer(ctx: JSContext; pager: Pager): JSValue {.jsfunc.} =
    if pager.lineEdit != nil:
      return ctx.write(pager.lineEdit, move(pager.inputBuffer).toStr())
    return JS_UNDEFINED

  # private
  proc evalInputAction(ctx: JSContext; pager: Pager; map: ActionMap;
      arg0: int32): JSValue {.jsfunc.} =
    if not map.advance(pager.inputBuffer.toOpenArray()):
      if map.keyLast != 0:
        return JS_UNDEFINED
      let res = if not JS_IsUndefined(map.defaultAction):
        pager.evalAction(ctx, arg0, map.defaultAction)
      else:
        JS_UNDEFINED
      pager.inputBuffer.setLen(0)
      pager.precnum = 0
      return res
    # note: this may replace val inside the ActionMap
    let res = pager.evalAction(ctx, arg0, map.mgetValue())
    ctx.feedNext(map, pager.feedNext, pager.inputBuffer.toOpenArray())
    pager.feedNext = false
    if map.keyLast == 0:
      pager.inputBuffer.setLen(0)
      pager.precnum = 0
    return res

  # private
  proc queueStatusUpdate(pager: Pager) {.jsfunc.} =
    if pager.updateStatus == ussNone:
      pager.updateStatus = ussUpdate

  # private
  # called from JS command()
  proc evalCommand(ctx: JSContext; pager: Pager; s: DOMString): JSValue
      {.jsfunc.} =
    if pager.consoleInit != nil:
      pager.consoleInit.flags.incl(bifTailOnLoad)
    pager.term.catchSigint()
    let res = ctx.eval(s.asStr, "<command>",
      JS_EVAL_TYPE_GLOBAL or JS_EVAL_FLAG_BACKTRACE_BARRIER)
    pager.term.respectSigint()
    res

  # private
  proc jsQuit(ctx: JSContext; pager: Pager; code = 0): JSValue {.
      jsfunc: "quit".} =
    pager.exitCode = int(code)
    JS_ThrowInternalError(ctx, "interrupted")
    let ex = JS_GetException(ctx)
    if JS_IsObject(ex.vc):
      # do not log in promise rejection tracker
      JS_GetRuntime(ctx).getOpaque().filterReason = ctx.dupTraceObj(ex.vc)
    # JS_GetException unset current_exception so rethrow it
    discard JS_Throw(ctx, ex)
    JS_SetUncatchableException(ctx, JS_BOOL(1))
    return JS_EXCEPTION

  # private
  proc osc52Primary(pager: Pager): bool {.jsfget.} =
    pager.term.osc52Primary

  # The maximum number we are willing to accept.
  # This should be fine for 32-bit signed ints (which precnum currently is).
  const MaxPrecNum = 100000000

  # private
  proc updateNumericPrefix(pager: Pager): int32 {.jsfunc.} =
    var res = 0'i32
    if pager.config{"viNumericPrefix"} and pager.precnum >= 0:
      let c = pager.inputBuffer[0]
      if pager.precnum != 0 and c == '0' or c in '1'..'9':
        if pager.precnum < MaxPrecNum: # better ignore than eval...
          pager.precnum *= 10
          pager.precnum += int32(c) - int32('0')
        pager.inputBuffer.setLen(0)
        return -1
      res = pager.precnum
      pager.precnum = -1
    res

  # private
  proc runStartupScript(ctx: JSContext; pager: Pager): JSValue {.jsfunc.} =
    if not JS_IsUninitialized(pager.eval.vc):
      let fun = move(pager.eval)
      pager.eval = trace(JS_UNINITIALIZED)
      return ctx.evalFunction(fun.toJSValue()).toJSValue()
    return JS_UNDEFINED

  # private
  proc runStartupScript2(ctx: JSContext; pager: Pager): JSValue {.jsfunc.} =
    if pager.config{"startupScript"} == "":
      return JS_UNDEFINED
    return ctx.eval(pager.config{"startupScript"}, "<startup-script>",
      JS_EVAL_TYPE_MODULE or JS_EVAL_FLAG_BACKTRACE_BARRIER)

  # private
  proc drawBuffer(ctx: JSContext; pager: Pager; iface: BufferInterface):
      Opt[bool] {.jsfunc.} =
    let res = ctx.requestLinesSync(iface, drawBufferLine, pager.asRootRef)
    if pager.term.flush().isErr:
      return ok(false)
    case res
    of irEOF: return ok(false)
    of irOk: return ok(true)
    of irException: return err()

  # public
  proc redraw(pager: Pager) {.jsfunc.} =
    pager.term.clearCanvas()
    for surface in pager.surfaces.mitems:
      surface.redraw = true
    if pager.bufferIface != nil:
      pager.bufferIface.queueDraw()
    if pager.menu != nil:
      pager.menu.redraw = true
    if pager.lineEdit != nil:
      pager.lineEdit.redraw = true

  # private
  proc getTempFile(pager: Pager; ext = str("")): Str {.jsfunc.} =
    var buf = initGrowbufM("chaptmp", pager.loader.clientPid, '-',
      pager.tmpfSeq)
    if ext != "":
      buf.addM('.', ext)
    inc pager.tmpfSeq
    pager.config{"tmpdir"} / buf.toStr()

  # public
  proc askChar(ctx: JSContext; pager: Pager; prompt: sink Str): JSValue
      {.jsfunc.} =
    var resolve: JSCallback
    var reject: JSCallback
    let res = ?ctx.newPromiseCapability(resolve, reject)
    pager.askPrompt = prompt
    pager.writeAskPrompt()
    pager.askPromise = move(resolve)
    res.toJSValue()

  proc fitAskPrompt(pager: Pager; prompt: Str): Str {.jsfunc.} =
    var prompt = initGrowbuf(prompt)
    let choice = " (y/n)"
    let maxw = pager.status.grid.width - choice.width()
    var w = 0
    var i = 0
    while i < prompt.len:
      let pi = i
      w += prompt.toOpenArray().nextUTF8(i).width()
      if w > maxw:
        i = pi
        break
    prompt.setLen(i)
    prompt &= choice
    prompt.toStr()

  # private
  proc fulfillAsk(ctx: JSContext; pager: Pager; paste: bool): JSValue
      {.jsfunc.} =
    if pager.askPromise != nil:
      let inputBuffer = move(pager.inputBuffer)
      let text = ?trace(ctx.toJS(inputBuffer))
      pager.askPrompt = str("")
      pager.paste = paste
      if pager.lineEdit != nil:
        pager.lineEdit.redraw = true
      discard ?trace(ctx.invokeCallback(move(pager.askPromise),
        JS_UNDEFINED.vc, text.vc))
      return JS_TRUE
    return JS_FALSE

  # private
  proc toggleMousePaste(pager: Pager; b: bool) {.
      jsmfunc("startMousePaste", true),
      jsmfunc("stopMousePaste", false).} =
    pager.mousePaste = b

  # private
  proc copyLoadInfo(pager: Pager; init: BufferInit) {.jsfunc.} =
    if pager.bufferInit == init and init.loadInfo != "" and
        pager.alertState != pasAlertOn and pager.lineEdit == nil and
        pager.askPromise == nil:
      discard pager.status.writeStatusMessage(init.loadInfo.toOpenArray())
      pager.alertState = pasLoadInfo
      pager.updateStatus = ussSkip

  # private
  proc initBufferFrom(pager: Pager; init: BufferInit;
      contentType, filterCmd: sink Str): BufferInit {.jsfunc.} =
    return pager.initBuffer(
      init.config,
      init.loaderConfig,
      pager.realm.newRequest(initStrM("cache:", init.cacheId)),
      init.url,
      contentType,
      filterCmd,
      init.metaRefresh,
      charsetStack = init.charsetStack
    )

  # private
  proc clone(pager: Pager; iface: BufferInterface; init: BufferInit; url: URL):
      BufferInterface {.jsfunc.} =
    var sv {.noinit.}: array[2, cint]
    if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, sv) != 0:
      return BufferInterface(nil)
    let res = iface.clone(url, sv[1])
    if res.isErr:
      return BufferInterface(nil)
    let fd = sv[0]
    let stream = newPosixStream(fd)
    # add a reference to parent's cached source; it will be removed when the
    # buffer is deleted
    discard pager.loader.shareCachedItem(init.cacheId, pager.loader.clientPid)
    let iface2 = pager.addInterface(init, stream, iface.phandle)
    if iface2 != nil:
      # I need numLines so that setCursorY works immediately
      iface2.numLines = iface.numLines
      iface2.requestLinesFast(force = true)
    return iface2

  # public
  proc alert(pager: Pager; msg: sink Str) {.jsfunc.} =
    if msg != "":
      pager.alerts.add(msg)
      pager.updateStatus = ussUpdate

  # public
  proc peekCursor(pager: Pager) {.jsfunc.} =
    if pager.bufferIface != nil:
      pager.alert(pager.bufferIface.getPeekCursorStr())

  # private
  proc unregisterBufferIface(pager: Pager; iface: BufferInterface) {.jsfunc.} =
    if iface.dead:
      return # already unregistered
    pager.loader.removeCachedItem(iface.init.cacheId)
    if bifCrashed notin iface.init.flags:
      dec iface.phandle.refc
      if iface.phandle.refc == 0:
        pager.loader.removeClient(iface.process)
    let stream = iface.stream
    let fd = stream.fd
    pager.loader.unregister(fd)
    pager.loader.unset(fd)
    stream.sclose()
    iface.dead = true

  # private
  proc unregisterBufferInit(pager: Pager; init: BufferInit) {.jsfunc.} =
    if init.stream != nil:
      # connecting to URL
      pager.loader.unregister(init.stream.fd)
      pager.loader.unset(init.stream.fd)
      let stream = move(init.stream)
      stream.sclose()

  # private
  proc getCacheFile(pager: Pager; cacheId: int; pid = -1): Str {.jsfunc.} =
    let pid = if pid == -1: pager.loader.clientPid else: pid
    return pager.loader.getCacheFile(cacheId, pid)

  # private
  proc getEditorCommand(pager: Pager; file: Str; line = 1): Str {.jsfunc.} =
    var editor = pager.config{"editor"}
    if uqEditor := ChaPath(editor).unquote(str("")):
      if uqEditor in [str("vi"), str("nvi"), str("vim"), str("nvim")]:
        editor = initStrM(uqEditor, " +%d")
    var canpipe = true
    var s = unquoteCommand(editor, str(""), file, URL(nil), canpipe, line)
    if s.len > 0 and canpipe:
      # %s not in command; add file name ourselves
      if s[^1] != ' ':
        s &= " "
      s &= quoteFile(file, qsNormal)
    move(s)

  # private
  proc omniRewrite(ctx: JSContext; pager: Pager; arg0: JSValueConst): JSValue
      {.jsfunc.} =
    var s: Str
    ?ctx.fromJS(arg0, s)
    for rule in pager.config.omnirule:
      if rule.regex.match(s.toOpenArray()):
        pager.lineHist[lmLocation].addInput(s)
        return ctx.invokeCallback(rule.fun, JS_UNDEFINED.vc, arg0)
    return JS_DupValue(ctx, arg0)

  # private
  proc getHistoryURL(ctx: JSContext; pager: Pager): URL {.jsfunc.} =
    let tmpf = pager.getTempFile()
    discard unlink(tmpf.toCString())
    let ps = newPosixStream(tmpf, O_WRONLY or O_CREAT or O_EXCL, 0o600)
    if ps == nil:
      return URL(nil)
    ps.setCloseOnExec()
    let hist = pager.lineHist[lmLocation]
    if hist.write(ps, sync = false, reverse = true).isErr:
      pager.alert(str("failed to write history"))
    return parseURL0(initStrM("file:", tmpf), ctx)

  # private
  proc showConsole(pager: Pager; ctx: JSContext) =
    let this = trace(ctx.toJS(pager))
    let res = trace(ctx.invokeCallback(pager[].showConsole, this.vc))
    if JS_IsException(res):
      pager.console.writeException(ctx)

  # private
  proc addConsole(pager: Pager): bool {.jsfunc.} =
    pager.addConsole0(close = true)

  # private
  proc saveTo(pager: Pager; init: BufferInit; path: sink CStringNZ): bool
      {.jsfunc.} =
    if pager.loader.redirectToFile(init.istreamOutputId, path.toStr(),
        init.url):
      pager.loader.resume(init.istreamOutputId)
      init.closeMailcap()
      return true
    return false

  # Go to specific URL (for JS)
  type GotoURLDict = object of JSDict
    contentType {.jsdefault.}: DOMStringEmpty
    save {.jsdefault.}: bool
    history {.jsdefault: true.}: bool
    scripting {.jsdefault.}: ScriptingModeAuto
    cookie {.jsdefault.}: CookieModeAuto
    charset {.jsdefault.}: Charset
    url {.jsdefault.}: URLNil
    referrer {.jsdefault.}: BufferInitNil
    redirectDepth {.jsdefault.}: int
    title {.jsdefault.}: Str

  # public
  proc gotoURLImpl(ctx: JSContext; pager: Pager; v: JSValueConst;
      t = GotoURLDict(history: true)): Opt[BufferInit] {.jsfunc.} =
    var request: Request
    if ctx.fromJS(v, request).isErr:
      var url: URL
      if ctx.fromJS(v, url).isErr:
        var s: Str
        ?ctx.fromJS(v, s)
        url = ?ctx.newURL(s)
      request = pager.realm.newRequest(url)
    var loaderConfig: LoaderClientConfig
    var bufferConfig: BufferConfig
    var filterCmd: Str
    var flags: set[BufferInitFlag]
    var metaRefresh: MetaRefresh
    var cookieJarId: Str
    for i in 0 ..< pager.config{"maxRedirect"}:
      var ourl: URL
      bufferConfig = pager.applySiteconf(ctx, request.url, t.charset,
        loaderConfig, ourl, cookieJarId, filterCmd, flags, metaRefresh)
      if ourl == nil:
        break
      request.url = ourl
    bufferConfig.scripting = t.scripting.get(bufferConfig.scripting)
    if t.save:
      flags.incl(bifSave)
    if not t.history:
      flags.excl(bifHistory)
    if pager.config{"allowHttpFromFile"} and
        request.url.schemeType in {stFile, stStream}:
      loaderConfig.allowSchemes = loaderConfig.allowSchemes + {stHttp, stHttps}
    if bufferConfig.scripting != smFalse:
      loaderConfig.allowSchemes.incl(stXChaCookie)
    if t.referrer != nil and
        (bifRefererFrom in BufferInit(t.referrer).flags or
        request.httpMethod in {hmPost, hmPut, hmPatch, hmDelete}):
      let referrerHeader = BufferInit(t.referrer).url.getReferrer(request.url,
        BufferInit(t.referrer).loaderConfig.referrerPolicy)
      request.setReferrer(referrerHeader.asByteString)
      bufferConfig.referrer = referrerHeader
    else:
      request.unsetReferrer()
    let historyOrigin = if t.referrer != nil and bifVisited in flags:
      let origin = BufferInit(t.referrer).url.authOrigin
      # We don't use the serialization because that would collapse all
      # opaque origins into "null", but we consider requests from the same
      # URL the same origin.
      #TODO ideally we'd have a centralized proc for this policy
      origin.s
    else:
      str("")
    loaderConfig.cookieMode = t.cookie.get(loaderConfig.cookieMode)
    pager.applyCookieJar(loaderConfig, cookieJarId)
    if request.url.username != "":
      pager.loader.addAuth(request.url)
    request.url.username = str("")
    request.url.password = str("")
    ok(pager.gotoURL0(request, flags, bufferConfig, loaderConfig, t.title,
      Str(t.contentType), historyOrigin, t.redirectDepth, t.url.get, filterCmd,
      metaRefresh))

  type ExternDict = object of JSDict
    env {.jsdefault: trace(JS_UNDEFINED).}: JSValueTraced
    suspend {.jsdefault: true.}: bool
    wait {.jsdefault: false.}: bool

  proc readEnvSeq(ctx: JSContext; pager: Pager; val: JSValueTraced;
      s: var seq[EnvVar]): JSCode =
    if JS_IsUndefined(val):
      s = pager.defaultEnv()
      return fjOk
    var record: JSKeyValuePair[Str, Str]
    ?ctx.fromJS(val, record)
    s = move(record.s)
    fjOk

  #TODO we should have versions with retval as int?
  # or perhaps just an extern2 that can use JS readablestreams and returns
  # retval, then deprecate the rest.
  # public
  proc extern(ctx: JSContext; pager: Pager; cmd: sink CStringNZ;
      t = ExternDict(env: trace(JS_UNDEFINED), suspend: true)): JSValue
      {.jsfunc.} =
    var env = newSeq[EnvVar]()
    if ctx.readEnvSeq(pager, t.env, env) == fjErr:
      return JS_EXCEPTION
    let res = pager.runCommand(cmd.toStr(), t.suspend, t.wait, env)
    if res.isErr:
      return ctx.jsQuit(pager, 1)
    return ctx.toJS(res.get == 0)

  # public
  proc externCapture(ctx: JSContext; pager: Pager; cmd: CStringNZ): JSValue
      {.jsfunc.} =
    pager.setEnvVars(pager.defaultEnv())
    let file = chafile.popen(cmd.p, "r")
    if file != nil:
      var outs: Str
      let res = file.readAll(outs).isOk
      let rv = file.pclose()
      if res and rv == 0:
        return ctx.toJS(outs)
    return JS_NULL

  # public
  proc externInto(pager: Pager; cmd: CStringNZ; ins: DOMString): bool
      {.jsfunc.} =
    pager.externIntoImpl(cmd.p, ins.toOpenArray())

  # private
  proc suspend(ctx: JSContext; pager: Pager): JSValue {.jsfunc.} =
    if pager.term.quit().isErr:
      return ctx.jsQuit(pager, 1)
    discard kill(-pager.forkserver.pid, cint(SIGTSTP))
    discard kill(0, cint(SIGTSTP))
    discard kill(-pager.forkserver.pid, cint(SIGCONT))
    if pager.term.restart().isErr:
      return ctx.jsQuit(pager, 1)
    return JS_UNDEFINED

  # public
  proc clipboardWrite(ctx: JSContext; pager: Pager; s: DOMString;
      clipboard = true): JSValue {.jsfunc.} =
    if res := pager.term.sendOSC52(s.toOpenArray(), clipboard):
      if res:
        return JS_TRUE
      if not clipboard:
        return JS_FALSE
      let success = pager.externIntoImpl(pager.config{"copyCmd"}.toCString(),
        s.toOpenArray())
      return ctx.toJS(success)
    return ctx.jsQuit(pager, 1)

  # private
  proc addHist(pager: Pager; mode: LineMode; s: sink Str) {.jsfunc.} =
    pager.getHist(mode).addRaw(s)

  # private
  proc applyMailcap(ctx: JSContext; pager: Pager; init: BufferInit;
      val: JSValueConst): JSValue {.jsfunc.} =
    if JS_IsNumber(val):
      var i: int
      ?ctx.fromJS(val, i)
      let list = pager.mailcap.getList(init.shortContentType)
      if i < 0 or i >= list.entries.len:
        return JS_ThrowRangeError(ctx, "invalid mailcap entry")
      if pager.runMailcap(init, list.entries[i]).isErr:
        return ctx.jsQuit(pager, 1)
    else:
      var s: Str
      ?ctx.fromJS(val, s)
      let entry = MailcapEntry()
      var state = MailcapParser()
      var dummy: Str
      let res = state.parseEntry(s.toOpenArray(), entry, dummy)
      if res.isOk:
        if pager.runMailcap(init, entry).isErr:
          return ctx.jsQuit(pager, 1)
      else:
        return JS_ThrowTypeError(ctx, "%s", state.error.toCString())
    return JS_UNDEFINED

  # private
  proc connected2(ctx: JSContext; pager: Pager; init: BufferInit): JSValue
      {.jsfunc.} =
    let loader = pager.loader
    var arg0 = trace(JS_UNDEFINED)
    let cres = if bifSave in init.flags:
      dec pager.numload
      if init.ostreamOutputId != -1:
        # resume the ostream
        loader.resume(init.ostreamOutputId)
      arg0 = trace(ctx.toJS(init))
      bcrSave
    elif bifMailcapCancel in init.flags:
      dec pager.numload
      bcrCancel
    else:
      # buffer now actually exists; create a process for it
      var attrs = pager.attrs
      # subtract status line height
      attrs.height -= 1
      attrs.heightPx -= attrs.ppl
      var url = init.url
      if url.username != "" or url.password != "":
        url = newURL(url)
        url.username = str("")
        url.password = str("")
      let (pid, stream) = pager.forkserver.forkBuffer(
        init.config,
        url,
        attrs,
        bifHTML in init.flags,
        init.charsetStack,
        init.shortContentType,
        if bifVisited in init.flags: pager.lineHist[lmLocation] else: nil
      )
      let ostream = init.ostream
      if pid == -1:
        ostream.sclose()
        return pager.fail(ctx, init,
          str("error forking new process for buffer"))
      let istreamOutputId = init.istreamOutputId
      let redirected = bifRedirected in init.flags
      let cstream = loader.addClient(pid, init.loaderConfig)
      if cstream == nil:
        stream.sclose()
        ostream.sclose()
        return pager.fail(ctx, init, str("failed to create new loader client"))
      if init.cacheId == -1 and istreamOutputId != -1:
        init.cacheId = loader.addCacheFile(istreamOutputId)
      if init.request.url.schemeType == stCache:
        # loading from cache; now both the buffer and us hold a new reference
        # to the cached item, but it's only shared with the buffer. add a
        # pager ref too.
        discard loader.shareCachedItem(init.cacheId, loader.clientPid)
      var outCacheId = init.cacheId
      if not redirected:
        discard loader.shareCachedItem(init.cacheId, pid)
        if istreamOutputId != -1:
          loader.resume(istreamOutputId)
      else:
        outCacheId = loader.addCacheFile(init.ostreamOutputId)
        discard loader.shareCachedItem(outCacheId, pid)
        loader.removeCachedItem(outCacheId)
        if istreamOutputId != -1:
          loader.resume([istreamOutputId, init.ostreamOutputId])
        else:
          loader.resume(init.ostreamOutputId)
      stream.withPacketWriterFire w: # if EOF, poll will notify us later
        w.swrite(outCacheId)
        w.sendFd(cstream.fd)
        # pass down ostream
        w.sendFd(ostream.fd)
      let iface = pager.addInterface(init, stream, newProcessHandle(pid))
      if iface == nil:
        return JS_EXCEPTION # OOM
      arg0 = trace(ctx.toJS(iface))
      bcrConnected
    ctx.connected(init, cres, arg0.vc)

  # private
  proc saveMailcapEntry(ctx: JSContext; pager: Pager; init: BufferInit;
      i: int): Opt[void] {.jsfunc.} =
    let list = pager.mailcap.getList(init.shortContentType)
    if i < 0 or i >= list.entries.len:
      JS_ThrowRangeError(ctx, "invalid mailcap entry")
      return err()
    pager.saveEntry(init.shortContentType, list.entries[i])
    ok()

  # private
  proc addMailcapEntry(pager: Pager; init: BufferInit; cmd: Str;
      flag: MailcapFlag) {.jsfunc.} =
    pager.saveEntry(init.shortContentType, MailcapEntry(
      cmd: cmd, flags: {flag}
    ))

  # private
  proc findMailcapPrevNext(pager: Pager; init: BufferInit; i: int):
      tuple[prev, next: int] {.jsfunc.} =
    if not pager.mailcapLoaded:
      for p in pager.config{"mailcap"}:
        pager.loadMailcap(pager.mailcap, p)
      pager.mailcap.parseBuiltin(DefaultMailcap)
      pager.mailcapLoaded = true
    let prev = pager.mailcap.findPrevMailcapEntry(init.shortContentType,
      init.contentType, init.url, i)
    var next = i
    discard pager.mailcap.findMailcapEntry(init.shortContentType,
      init.contentType, init.url, next)
    return (prev, next)

  # private
  proc askMailcap(ctx: JSContext; pager: Pager; init: BufferInit;
      i, sx, prev, next: int): JSValue {.jsfunc.} =
    var sx = sx
    let list = pager.mailcap.getList(init.shortContentType)
    var buf = initGrowbufM("Open ", init.shortContentType,
      " as (shift=always): (t)ext, (s)ave")
    if i != -1:
      buf.addM(", (r)un \"", list.entries[i].cmd.strip(), '"')
    buf &= ", (e)dit entry, (C-c)ancel"
    if prev != -1:
      buf &= ", (p)rev"
    if next != -1:
      buf &= ", (n)ext"
    let msg = buf.toStr().toValidUTF8()
    var mw = msg.toOpenArray().width()
    var j = 0
    var x = 0
    while j < msg.len:
      let pj = j
      let px = x
      x += msg.nextUTF8(j).width()
      if mw - px <= pager.attrs.width or x > sx:
        j = pj
        sx = px
        break
    return ctx.askChar(pager, msg.substr(j))

  # private
  proc pushMenu(ctx: JSContext; pager: Pager; menu: Select): Opt[void]
      {.jsfunc.} =
    menu.next = SelectNil(pager.menu)
    if pager.menu != nil:
      pager.menu.prev = SelectNil(menu)
    else:
      pager.menuTail = menu
    pager.menu = menu
    pager.menu.redraw = true
    if pager.bufferIface != nil:
      pager.bufferIface.redraw = true
    pager.display.redraw = true
    ok()

  # private
  proc popMenu(pager: Pager) {.jsfunc.} =
    if pager.menu != nil:
      let next = Select(move(pager.menu.next))
      if next != nil:
        next.prev = SelectNil(nil)
        next.redraw = true
      else:
        pager.menuTail = Select(nil)
      pager.menu = next
      if pager.bufferIface != nil:
        pager.bufferIface.redraw = true
      pager.display.redraw = true

  # private
  proc handleStderr(pager: Pager) {.jsfunc.} =
    var buffer {.noinit.}: array[512, char]
    let estream = pager.forkserver.estream
    while (let n = estream.read(buffer); n > 0):
      var i = 0
      while i < n:
        if pager.consoleLFSeen:
          pager.console.write("STDERR: ")
        let j = buffer.toOpenArray(0, n - 1).find('\n', i)
        if j < 0:
          pager.consoleLFSeen = false
          pager.console.write(buffer.toOpenArray(i, n - 1))
          break
        pager.console.write(buffer.toOpenArray(i, j))
        pager.consoleLFSeen = true
        i = j + 1
    pager.console.flush()

proc addPagerModule*(ctx: JSContext): JSCode =
  ctx.registerClass(PagerDef)

{.pop.} # raises: []
