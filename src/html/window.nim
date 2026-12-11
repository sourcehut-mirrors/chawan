{.push raises: [].}

import config/conftypes
import config/history
import config/mimetypes
import css/cssparser
import css/cssvalues
import css/mediaquery
import html/catom
import html/domcanvas
import html/domexception
import html/event
import io/chafile
import io/console
import io/dynstream
import io/timeout
import js/constcharp
import js/fromjs
import js/jsbind
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/chaos
import utils/cowstr
import utils/opt
import utils/tabutil
import utils/twtstr

type
  ParserMetadata* = enum
    pmParserInserted, pmNotParserInserted

  ScriptType* = enum
    stClassic, stModule, stImportMap

  ScriptResultType* = enum
    srtNull, srtScript, srtImportMapParse, srtFetching

type
  EnvironmentSettings* = ref object
    ctx*: JSContext
    attrsp*: ptr WindowAttributes
    # In app mode, attrsp == scriptAttrsp.
    # In lite mode, scriptAttrsp == addr dummyAttrs.
    scriptAttrsp*: ptr WindowAttributes
    moduleMap*: ModuleMap
    origin*: Origin
    scripting*: ScriptingMode
    headless*: HeadlessMode
    images*: bool
    styling*: bool
    autofocus*: bool
    contentType*: CAtom

  Script* = ref object
    settings: EnvironmentSettings
    baseURL*: URL
    options*: ScriptOptions
    mutedErrors*: bool
    #TODO parse error/error to rethrow
    record*: JSValueTraced

  ScriptOptions* = object
    nonce*: Str
    integrity*: Str
    parserMetadata*: ParserMetadata
    credentialsMode*: CredentialsMode
    referrerPolicy*: Opt[ReferrerPolicy]
    renderBlocking*: bool

  ScriptResult* = ref object
    case t*: ScriptResultType
    of srtNull, srtFetching:
      discard
    of srtScript:
      script*: Script
    of srtImportMapParse:
      discard #TODO

  ModuleType* = enum
    mtJavascript = "javascript"
    mtJson = "json"
    mtCss = "css"

  ModuleMapEntry = object
    key: tuple[url: CAtom; moduleType: ModuleType]
    value*: ScriptResult

  ModuleMap* = seq[ModuleMapEntry]

  JSFetchOpaque {.final.} = ref object of RootObj
    ctx: JSContextTraced
    resolve: JSCallback
    reject: JSCallback

  PerformanceObj = object of EventTargetObj
    timeOrigin: float64
    scripting: ScriptingMode
    id: uint64

  Performance = JSRef[PerformanceObj]

  PerformanceEntryObj = object of JSRootObj
    id: uint64
    name: DOMString
    startTime: float64
    duration: float64
    navigationId: uint64

  PerformanceEntry = JSRef[PerformanceEntryObj]

  PerformanceMarkObj = object of PerformanceEntryObj
    detail: JSValueTraced

  PerformanceMark = JSRef[PerformanceMarkObj]

  Window* = JSRef[WindowObj]

  WindowObj* = object of EventTargetObj
    bc* {.cursor.}: RootRef # backref to BufferContext
    console*: Console
    event: Event
    settings*: EnvironmentSettings
    loader*: FileLoader
    jsctx*: JSContext
    internalDocument*: EventTarget
    timeouts*: TimeoutState
    importMapsAllowed*: bool
    dangerAlwaysSameOrigin: bool # for client, insecure if Window sets true
    remoteSheetNum*: uint32
    loadedSheetNum*: uint32
    remoteImageNum*: uint32
    loadedImageNum*: uint32
    imageURLCache*: StrMap
    svgCache*: StrMap
    corsCache*: StrMap
    # ID of the next image
    imageId*: int
    # list of streams that must be closed for canvas rendering on load
    pendingCanvasCtls*: seq[CanvasRenderingContext2D]
    imageTypes*: MimeTypesImages
    userAgent*: Str
    referrer*: Str
    internalPerformance: Performance # may be nil
    timeOrigin: float64
    urandom*: PosixStream
    history*: History # may be nil

# Forward declarations
proc setLocation(ctx: JSContext; window: Window; s: Str): JSValue
proc outerWidth(window: Window): int
proc outerHeight(window: Window): int
proc navigate*(window: Window; url: URL)
proc getClassID(t: typedesc[PerformanceMark]): JSClassID

# Forward declaration hacks
proc getDocumentURL(document: EventTarget): URL {.importc: "cha_$1".}
proc getDocumentCustomElements(ctx: JSContext; document: EventTarget): JSValue
  {.importc: "cha_$1".}
proc parseURL0Document(document: EventTarget; s: Str): URL {.
    importc: "cha_$1".}
proc navigate(bc: RootRef; url: URL) {.importc: "cha_$1".}
proc sheetLoaded(bc: RootRef) {.importc: "cha_$1".}
proc imageLoaded(bc: RootRef) {.importc: "cha_$1".}
proc getComputedStyleImpl(ctx: JSContext; window: Window;
  jsElement, pseudoElt: JSValueConst): JSValue {.importc: "cha_$1".}

# ModuleMap etc.
proc clear*(moduleMap: var ModuleMap; rt: JSRuntime) =
  moduleMap.setLen(0)

proc find(moduleMap: ModuleMap; url: URL; moduleType: ModuleType): int =
  let surl = url.toStr().toAtom()
  for i, entry in moduleMap.mypairs:
    if entry.key.moduleType == moduleType and entry.key.url == surl:
      return i
  return -1

proc clone(script: Script): Script =
  return Script(
    baseURL: script.baseURL,
    options: script.options,
    mutedErrors: script.mutedErrors,
    #TODO parse error/error to rethrow
    record: script.record
  )

proc clone*(value: ScriptResult): ScriptResult =
  case value.t
  of srtScript:
    return ScriptResult(t: srtScript, script: value.script.clone())
  of srtNull, srtFetching:
    return value
  of srtImportMapParse:
    return ScriptResult(t: srtImportMapParse)

proc mark*(rt: JSRuntime; value: ScriptResult; markFunc: JS_MarkFunc) =
  if value.t == srtScript:
    JS_MarkValue(rt, value.script.record, markFunc)
    rt.markObj(value.script.baseURL, markFunc)

proc mark*(rt: JSRuntime; moduleMap: ModuleMap; markFunc: JS_MarkFunc) =
  for it in moduleMap:
    rt.mark(it.value, markFunc)

proc get*(moduleMap: ModuleMap; url: URL; moduleType: ModuleType):
    ScriptResult =
  let i = moduleMap.find(url, moduleType)
  if i < 0:
    return nil
  return moduleMap[i].value.clone()

proc put*(moduleMap: var ModuleMap; url: URL; moduleType: ModuleType;
    value: ScriptResult) =
  let i = moduleMap.find(url, moduleType)
  if i >= 0:
    moduleMap[i].value = value
  else:
    moduleMap.add(ModuleMapEntry(
      key: (url.toStr().toAtom(), moduleType),
      value: value
    ))

proc moduleTypeToRequestDest*(moduleType: ModuleType;
    default: RequestDestination): RequestDestination =
  if moduleType == mtJson:
    return rdJson
  if moduleType == mtCss:
    return rdStyle
  return default

proc newClassicScript*(ctx: JSContext; source: Str; baseURL: URL;
    options: ScriptOptions; settings: EnvironmentSettings;
    mutedErrors = false): ScriptResult =
  let s = baseURL.toStr()
  let record = ctx.compileScript(source, s.toCString())
  ScriptResult(
    t: srtScript,
    script: Script(
      settings: settings,
      record: trace(record),
      baseURL: baseURL,
      options: options,
      mutedErrors: mutedErrors
    )
  )

proc newJSModuleScript*(ctx: JSContext; source: Str; baseURL: URL;
    options: ScriptOptions; settings: EnvironmentSettings): ScriptResult =
  let s = baseURL.toStr()
  let record = ctx.compileModule(source, s.toCString())
  ScriptResult(
    t: srtScript,
    script: Script(
      settings: settings,
      record: trace(record),
      baseURL: baseURL,
      options: options
    )
  )

jsClassRaw(NavigatorDef, "Navigator"):
  type Navigator = distinct Window

  proc finalizeNavigator(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markNavigator(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  # NavigatorID
  proc appCodeName(navigator: Navigator): Str {.jsfget.} = str("Mozilla")
  proc appName(navigator: Navigator): Str {.jsfget.} = str("Netscape")
  proc appVersion(navigator: Navigator): Str {.jsfget.} = str("5.0 (X11)")
  proc platform(navigator: Navigator): Str {.jsfget, jsfget: "oscpu".} =
    str("Linux x86_64")
  proc product(navigator: Navigator): Str {.jsfget.} = str("Gecko")
  proc productSub(navigator: Navigator): Str {.jsfget.} = str("20100101")
  proc userAgent(navigator: Navigator): lent Str {.jsfget.} =
    return Window(navigator).userAgent
  proc vendor(navigator: Navigator): Str {.jsfget, jsfget: "vendorSub".} =
    str("")
  proc taintEnabled(navigator: Navigator): bool {.jsfunc.} = false

  # NavigatorLanguage
  proc language(navigator: Navigator): Str {.jsfget.} = str("en-US")
  proc languages(navigator: Navigator): seq[Str] {.jsfget.} =
    @[str("en-US"), str("en")] #TODO frozen array?

  # NavigatorOnline
  proc onLine(navigator: Navigator): bool {.jsfget.} =
    true # at the very least, the terminal is on-line :)

  #TODO NavigatorContentUtils

  # NavigatorCookies
  proc cookieEnabled(navigator: Navigator): bool {.jsfget.} =
    #TODO check window for cookie?  it's exposed anyway so we wouldn't
    # lose much
    true

  # NavigatorPlugins
  proc pdfViewerEnabled(navigator: Navigator): bool {.jsfget,
      jsfunc: "javaEnabled".} =
    false

# PluginArray
jsClassRaw(PluginArrayDef, "PluginArray"):
  type PluginArray = distinct Window

  proc finalizePluginArray(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markPluginArray(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc namedItem(pluginArray: PluginArray): Str {.jsfunc.} = str("")
  proc item(pluginArray: PluginArray): JSValue {.jsfunc.} = JS_NULL
  proc length(pluginArray: PluginArray): uint32 {.jsfget.} = 0
  proc getter(pluginArray: PluginArray; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    return JS_UNINITIALIZED

# MimeTypeArray
jsClassRaw(MimeTypeArrayDef, "MimeTypeArray"):
  type MimeTypeArray = distinct Window

  proc finalizeMimeTypeArray(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markMimeTypeArray(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc namedItem(mimeTypeArray: MimeTypeArray): Str {.jsfunc.} = str("")
  proc item(mimeTypeArray: MimeTypeArray): JSValue {.jsfunc.} = JS_NULL
  proc length(mimeTypeArray: MimeTypeArray): uint32 {.jsfget.} = 0
  proc getter(mimeTypeArray: MimeTypeArray; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    return JS_UNINITIALIZED

# Notification
# we intentionally don't support notifications, but some websites use it
# for "browser verification"
type PermissionEnv {.final.} = ref object of JSTaskEnv
  resolve: JSCallback
  callback: JSCallback
  name: DOMString

proc resolveToDenied(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let denied = ?trace(JS_NewString(ctx, "denied"))
  let env = PermissionEnv(env)
  if env.callback != nil:
    discard ?trace(ctx.call(move(env.callback), JS_UNDEFINED.vc, denied.vc))
    #TODO "report" (fire error event)
  discard ?trace(ctx.call(move(env.resolve), JS_UNDEFINED.vc, denied.vc))
  ok()

jsClassRaw(NotificationDef, "Notification"):
  proc newNotification(ctx: JSContext; ctor: JSValueConst): JSValue
      {.jsctor2.} =
    return JS_CreateFromConstructor(ctx, ctor, classDef.id)

  proc requestPermission(ctx: JSContext; callback = JSCallback(nil)): JSValue
      {.jsstfunc.} =
    var resolve: JSCallback
    var reject: JSCallback
    let res = ?ctx.newPromiseCapability(resolve, reject)
    ?ctx.queueTask(jtsDOMManipulation, resolveToDenied, PermissionEnv(
      resolve: resolve,
      callback: callback
    ))
    return res.toJSValue()

# PermissionStatus
type
  PermissionState = enum
    psDenied = "denied"
    psGranted = "granted"
    psPrompt = "prompt"

  PermissionStatusObj = object of EventTargetObj
    state: PermissionState
    name: Str
    #TODO onchange

  PermissionStatus = JSRef[PermissionStatusObj]

jsClassDef(PermissionStatus):
  jsextends EventTargetDef

  jsget PermissionStatus, state
  jsget PermissionStatus, name

# Permissions
proc denyPermissionJob(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = PermissionEnv(env)
  let obj = ?trace(ctx.toJSNew(jsNew PermissionStatusObj(
    name: move(env.name).asStr,
    state: psDenied
  )))
  #TODO call?
  discard ?trace(ctx.call(move(env.resolve), JS_UNDEFINED.vc, obj.vc))
  ok()

jsClassRaw(PermissionsDef, "Permissions"):
  proc finalizePermissions(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markPermissions(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc query(ctx: JSContext; this, desc: JSValueConst): JSValue {.jsfunc.} =
    let jsName = ?ctx.getProperty(desc, jstName)
    var name: DOMString
    ?ctx.fromJSFree(jsName.toJSValue(), name)
    var resolve: JSCallback
    var reject: JSCallback
    let res = ?ctx.newPromiseCapability(resolve, reject)
    ?ctx.queueTask(jtsPermission, denyPermissionJob, PermissionEnv(
      resolve: resolve,
      name: name
    ))
    res.toJSValue()

# Screen
jsClassRaw(ScreenDef, "Screen"):
  type Screen = distinct Window

  proc finalizeScreen(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markScreen(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  # These are fingerprinting vectors; only app mode gets the real values.
  proc availWidth(screen: Screen): int {.jsfget.} =
    return Window(screen).outerWidth

  proc availHeight(screen: Screen): int {.jsfget.} =
    return Window(screen).outerHeight

  proc width(screen: Screen): int {.jsfget.} =
    return screen.availWidth

  proc height(screen: Screen): int {.jsfget.} =
    return screen.availHeight

  proc colorDepth(screen: Screen): int32 {.jsfget.} =
    case Window(screen).settings.scriptAttrsp.colorMode
    of cmMonochrome: return 1
    of cmANSI: return 4
    of cmEightBit: return 8
    of cmTrueColor: return 24

  proc pixelDepth(screen: Screen): int32 {.jsfget.} =
    screen.colorDepth

# History
jsClassRaw(HistoryDef, "History"):
  type WindowHistory = distinct Window

  proc finalizeHistory(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markHistory(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc length(history: WindowHistory): uint32 {.jsfget.} = 1
  proc state(history: WindowHistory): JSValue {.jsfget.} = JS_NULL
  proc go(history: WindowHistory) {.jsfunc.} = discard
  proc back(history: WindowHistory) {.jsfunc.} = discard
  proc forward(history: WindowHistory) {.jsfunc.} = discard

  proc pushState(ctx: JSContext; history: WindowHistory; data: JSValueConst;
      unused: DOMString; url = JS_NULL.vc): JSValue {.jsfunc,
      jsfunc: "replaceState".} =
    #TODO figure out some way to emulate the navigation API that isn't as
    # horribly user-hostile as others implement it
    var s: Str
    if not JS_IsNull(url):
      ?ctx.fromJS(url, s)
    let window = Window(history)
    if window != nil and window.internalDocument != nil:
      let url2 = parseURL0Document(window.internalDocument, s)
      if url2 != nil and url2.toStr() !=
          getDocumentURL(window.internalDocument).toStr():
        return ctx.setLocation(window, s)
    return JS_UNDEFINED

# Crypto
jsClassRaw(CryptoDef, "Crypto"):
  type Crypto = distinct Window

  proc finalizeCrypto(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markCrypto(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc getRandomValues(ctx: JSContext; crypto: Crypto;
      view: JSArrayBufferView): JSValue {.jsfunc.} =
    let window = Window(crypto)
    var uv = ctx.getUnsafeView(view)
    if uv.t == JS_TYPED_ARRAY_UINT8C or uv.t > JS_TYPED_ARRAY_BIG_UINT64:
      return JS_ThrowDOMException(ctx, "TypeMismatchError",
        "Wrong typed array type")
    if uv.abuf.len > 65536:
      return JS_ThrowDOMException(ctx, "QuotaExceededError", "Too large array")
    chaAssert window.urandom.readLoop(uv.toOpenArray()).isOk
    return JS_DupValue(ctx, view.value)

  proc randomUUID(crypto: Crypto): DOMString {.jsfunc.} =
    let window = Window(crypto)
    var bytes: array[16, uint8]
    chaAssert window.urandom.readLoop(bytes).isOk
    bytes[6] = (bytes[6] and not 0xF0'u8) or 0x40'u8
    bytes[8] = (bytes[8] and not 0xC0'u8) or 0x80'u8
    var buf = initGrowbufOfCap(36)
    for i, u in bytes:
      buf.addHexLower(u)
      if i == 3 or i == 5 or i == 7 or i == 9:
        buf &= '-'
    DOMString(buf.toStr())

# Location
type Location = distinct Window

template window(location: Location): Window =
  Window(location)

template document(location: Location): EventTarget =
  #TODO return nil if browsing context is null
  location.window.internalDocument

proc url(location: Location): URL =
  let document = location.document
  if document != nil:
    return getDocumentURL(document)
  return parseURL0("about:blank")

#TODO CORS (SecurityError)
jsClassRaw(LocationDef, "Location"):
  proc finalizeLocation(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObject(rt, this)

  proc markLocation(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc toStr(location: Location): Str {.jsuffunc: "toString",
      jsuffget: "href".} =
    return location.url.toStr()

  proc setHref(ctx: JSContext; location: Location; s: Str): JSValue {.
      jsfset: "href", jsuffunc: "assign", jsuffunc: "replace".} =
    let window = location.window
    return ctx.setLocation(window, s)

  proc reload(location: Location) {.jsuffunc.} =
    if location.document != nil:
      location.window.navigate(location.url)

  proc origin(location: Location): Str {.jsuffget.} =
    return location.url.jsOrigin

  proc protocol(ctx: JSContext; location: Location): JSValue {.jsuffget.} =
    return ctx.protocol(location.url)

  proc setProtocol(ctx: JSContext; location: Location; s: Str): JSValue
      {.jsfset: "protocol".} =
    let window = location.window
    if window == nil:
      return JS_UNDEFINED
    let copyURL = newURL(location.url)
    copyURL.setProtocol(s)
    if copyURL.schemeType notin {stHttp, stHttps}:
      return JS_ThrowDOMException(ctx, "SyntaxError", "invalid URL")
    window.navigate(copyURL)
    return JS_UNDEFINED

  proc host(location: Location): Str {.jsuffget.} =
    return location.url.host

  proc setHost(location: Location; s: Str) {.jsfset: "host".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setHost(s)
    location.window.navigate(copyURL)

  proc hostname(location: Location): lent Str {.jsuffget.} =
    location.url.hostname

  proc setHostname(location: Location; s: Str) {.jsfset: "hostname".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setHostname(s)
    location.window.navigate(copyURL)

  proc port(location: Location): Str {.jsuffget.} =
    return location.url.port

  proc setPort(location: Location; s: Str) {.jsfset: "port".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setPort(s)
    location.window.navigate(copyURL)

  proc pathname(location: Location): lent Str {.jsuffget.} =
    location.url.pathname

  proc setPathname(location: Location; s: Str) {.jsfset: "pathname".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setPathname(s)
    location.window.navigate(copyURL)

  proc search(location: Location): lent Str {.jsuffget.} =
    location.url.search

  proc setSearch(location: Location; s: Str) {.jsfset: "search".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setSearch(s)
    location.window.navigate(copyURL)

  proc hash(location: Location): lent Str {.jsuffget.} =
    location.url.hash

  proc setHash(location: Location; s: Str) {.jsfset: "hash".} =
    let document = location.document
    if document == nil:
      return
    let copyURL = newURL(location.url)
    copyURL.setHash(s)
    location.window.navigate(copyURL)

# MediaQueryList
type
  MediaQueryListObj = object of EventTargetObj
    media: Str
    matches: bool
    #TODO onchange
    # also there should be a list of these on window that gets dispatched
    # to on window change

  MediaQueryList = JSRef[MediaQueryListObj]

jsClassDef(MediaQueryList):
  jsextends EventTargetDef

  jsget MediaQueryList, media
  jsget MediaQueryList, matches

  proc addListener(ctx: JSContext; this: MediaQueryList;
      callback: JSObjectNil): Opt[void] {.jsfunc.} =
    ctx.addEventListener(this.asEventTarget, satChange.view(), callback)

  proc removeListener(ctx: JSContext; this: MediaQueryList;
      callback: JSObjectNil): Opt[void] {.jsfunc.} =
    ctx.removeEventListener(this.asEventTarget, satChange.view(), callback,
      JS_FALSE.vc)

# CSS
jsNamespaceDef(CSS):
  proc supports(ctx: JSContext; arg1: CSSOMString;
      argv: varargs[JSValueConst]): JSValue {.jsstfunc.} =
    if argv.len > 0:
      var value: CSSOMString
      ?ctx.fromJS(argv[0], value)
      if decl := initCSSDeclaration(arg1):
        case decl.t
        of cdtProperty:
          var cp = initCSSParser(value)
          var dummy: seq[CSSComputedEntry] = @[]
          let res = cp.parseComputedValues0(decl.p, dummyAttrs, dummy)
          return ctx.toJS(res.isOk)
        of cdtVariable:
          let toks = parseComponentValues(value)
          return ctx.toJS(parseDeclWithVar1(toks).len == 0)
        of cdtNestedRule: discard
      return JS_FALSE
    else:
      #TODO supports(arg1)
      return JS_FALSE

  proc cssIdentEscape(s: CSSOMString): Str {.jsstfunc: "escape".} =
    var buf = initGrowbufOfCap(s.len)
    for i, c in s:
      case c
      of '\0': buf &= "\uFFFD"
      of Controls - {'\0'}:
        buf &= '\\'
        if uint8(c) > 0xF:
          buf &= HexCharsLower[uint8(c) shr 4]
        buf &= HexCharsLower[uint8(c) and 0xF]
        buf &= ' '
      of AsciiDigit:
        if i == 0 or i == 1 and buf[0] == '-':
          buf &= '\\'
          buf &= HexCharsLower[uint8(c) shr 4]
          buf &= HexCharsLower[uint8(c) and 0xF]
          buf &= ' '
        else:
          buf &= c
      of '-':
        if buf.len == 1:
          buf &= "\\-"
        else:
          buf &= c
      of NonAscii, '_', AsciiAlpha:
        buf &= c
      else:
        buf &= "\\"
        buf &= c
    buf.toStr()

# Performance
proc getTime*(scripting: ScriptingMode): float64 =
  if scripting == smApp:
    # 0.1ms precision
    return getUnixMillisFloat()
  # 1ms precision
  return float64(getUnixMillis())

proc getEntryId(this: Performance): uint64 =
  let id = this.id
  inc this.id
  id

jsClassDef(Performance):
  jsextends EventTargetDef

  jsget Performance, timeOrigin

  proc now(this: Performance): float64 {.jsfunc.} =
    return getTime(this.scripting) - this.timeOrigin

  proc getEntries(ctx: JSContext; this: Performance): JSValue {.jsfunc.} =
    return JS_NewArray(ctx)

  proc getEntriesByType(ctx: JSContext; this: Performance;
      t: DOMString): JSValue {.jsfunc.} =
    return JS_NewArray(ctx)

  proc getEntriesByName(ctx: JSContext; this: Performance;
      name: DOMString; t = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    return JS_NewArray(ctx)

  proc mark(ctx: JSContext; this: Performance; name: DOMString;
      init = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    var startTime: float64
    if ?ctx.fromJSGetProp(init, "startTime", startTime):
      if startTime < 0:
        return JS_ThrowTypeError(ctx, "startTime must not be negative")
    else:
      startTime = this.now()
    var detail = trace(JS_NULL)
    discard ?ctx.fromJSGetProp(init, "detail", detail)
    let record = ?ctx.serialize(detail.vc)
    let detail2 = ?trace(ctx.deserialize(record))
    #TODO construct with this's current realm
    let mark = jsNew PerformanceMarkObj(
      id: this.getEntryId(),
      name: name,
      startTime: startTime,
      detail: detail2
    )
    ctx.toJSNew(mark)

# PerformanceEntry
jsClassDef(PerformanceEntry):
  jsget PerformanceEntry, id
  jsget PerformanceEntry, name
  jsget PerformanceEntry, startTime
  jsget PerformanceEntry, duration
  jsget PerformanceEntry, navigationId

  proc entryType(this: PerformanceEntry): Str {.jsfget.} =
    if this of PerformanceMark:
      return str("mark")
    return str("")

# PerformanceMark
jsClassDef(PerformanceMark):
  jsextends PerformanceEntryDef

  jsget PerformanceMark, detail

  #TODO constructor

# Window/Global
# For now, these are the same; on an API level however, getGlobal is
# guaranteed to be non-null, while getWindow may return null in the
# future.  (This is in preparation for Worker support.)
proc getGlobal*(ctx: JSContext): Window =
  cast[Window](ctx.getOpaque().globalObj)

proc getWindow*(ctx: JSContext): Window =
  cast[Window](ctx.getOpaque().globalObj)

proc getOrigin(ctx: JSContext): Origin {.exportc: "cha_$1".} =
  ctx.getGlobal().settings.origin

proc setEvent(ctx: JSContext; event: Event): Event {.exportc: "cha_$1".} =
  let window = ctx.getWindow()
  if window != nil:
    let res = move(window.event)
    window.event = event
    return res
  Event(nil)

const WindowEvents* = [satError, satLoad, satFocus, satBlur, satMessage]

proc isSameOrigin*(window: Window; origin: Origin): bool =
  if window.dangerAlwaysSameOrigin: # for client
    return true
  return window.settings.origin.isSameOrigin(origin)

proc checkCORSResponse(input: Request; response: Response;
    requestOrigin: ByteString): bool =
  if response.status notin 200'u16..299'u16:
    return false
  let origin = response.headers.getAll(byteStr("Access-Control-Allow-Origin"))
  if origin.len == 0:
    return false
  if origin == "*" and input.credentials != cmInclude:
    return true
  if origin != requestOrigin:
    return false
  input.credentials != cmInclude or
    response.headers.getAll(byteStr("Access-Control-Allow-Credentials")) ==
      "true"

proc checkCORSRequest*(window: Window; input: Request): bool =
  if input.url.schemeType == stData:
    return true
  if window.isSameOrigin(input.url.origin):
    return true
  #TODO redirect-taint
  let requestOrigin = window.settings.origin.toStr().asByteString
  if input.url.scheme != Str(requestOrigin).until(':'):
    return false
  if window.corsCache.getOrDefault(input.url.toStr()) != nil:
    return false
  input.headers[byteStr("Origin")] = requestOrigin
  let headers = newHeaders(hgRequest, @{byteStr("Origin"): requestOrigin})
  if headers == nil:
    return false
  let request = newRequest(input.url, hmOptions, headers)
  if request == nil:
    return false
  let response = window.loader.doRequest(request)
  if response == nil:
    return false
  window.loader.close(response)
  if not checkCORSResponse(input, response, requestOrigin):
    window.corsCache.put(StrMapItem(s: input.url.toStr()))
    return false
  true

proc fetch*(window: Window; input: Request; finish: FetchFinish;
    opaque: RootRef) =
  if window.checkCORSRequest(input):
    window.loader.fetch(input, finish, opaque)

proc corsFetch*(window: Window; input: Request; finish: FetchFinish;
    opaque: RootRef) =
  if not window.settings.images and input.url.scheme.startsWith("img-codec+"):
    finish(opaque, Response(nil))
    return
  window.loader.fetch(input, finish, opaque)

proc navigate*(window: Window; url: URL) =
  if window.bc != nil:
    navigate(window.bc, url)

proc logException*(window: Window; url: URL) =
  window.console.error(str("Exception in document"), url.toStr(),
    window.jsctx.getExceptionMsg())

proc sheetLoaded*(window: Window) =
  inc window.loadedSheetNum
  if window.bc != nil:
    sheetLoaded(window.bc)

proc imageLoaded*(window: Window) =
  inc window.loadedImageNum
  if window.bc != nil:
    imageLoaded(window.bc)

proc getImageId*(window: Window): int =
  let id = window.imageId
  inc window.imageId
  id

proc fireEvent*(ctx: JSContext; event: Event; target: EventTarget) =
  discard ctx.dispatch(target, event)

proc fireEvent*(window: Window; event: Event; target: EventTarget) =
  window.jsctx.fireEvent(event, target)

proc fireEvent*(window: Window; name: StaticAtom; target: EventTarget;
    bubbles, cancelable: bool) =
  let event = newTrustedEvent(name, target, bubbles, cancelable)
  window.fireEvent(event, target)

#TODO CORS: get prototype proxy
proc setLocation(ctx: JSContext; window: Window; s: Str): JSValue =
  let url = parseURL0Document(window.internalDocument, s)
  if url == nil:
    return JS_ThrowDOMException(ctx, "SyntaxError", "invalid URL")
  window.navigate(url)
  return JS_UNDEFINED

proc throwNetworkError(ctx: JSContext): JSValue =
  return JS_ThrowTypeError(ctx,
    "NetworkError when attempting to fetch resource")

proc jsFinish(opaque: RootRef; response: Response) =
  let opaque = JSFetchOpaque(opaque)
  let ctxt = move(opaque.ctx)
  let ctx = ctxt.p
  let resolve = move(opaque.resolve)
  let reject = move(opaque.reject)
  if response != nil:
    let val = trace(ctx.toJS(response))
    if not JS_IsException(val.vc):
      #TODO invoke?
      let res = trace(ctx.call(resolve, JS_UNDEFINED.vc, val.vc))
      if JS_IsException(res):
        ctx.logException()
  else:
    discard ctx.throwNetworkError()
    discard ctx.enqueueRejection(reject)
  JS_GetRuntime(ctx).runMicrotasks()

proc microtaskJob(ctx: JSContext; argc: cint; argv: JSValueConstArray):
    JSValue {.cdecl.} =
  JS_Call(ctx, argv[0], JS_UNDEFINED.vc, 0, nil)

type PostMessageEnv {.final.} = ref object of JSTaskEnv
  data: JSValueTraced

proc postMessageJob(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = PostMessageEnv(env)
  let event = newMessageEvent(satMessage.view(),
    MessageEventInit(data: move(env.data)))
  if event != nil:
    let window = ctx.getWindow()
    window.fireEvent(event.asEvent, window.asEventTarget)
  ok()

proc animationFrameHandler(ctx: JSContext; this: JSValueConst; argc: cint;
    argv: JSValueConstArray): JSValue {.cdecl.} =
  let arg0 = ctx.toJSConst(getUnixMillis())
  JS_Call(ctx, argv[0], this, 1, cast[JSValueConstArray](unsafeAddr arg0))

proc appliesSheet*(mqlist: seq[MediaQuery]; settings: EnvironmentSettings):
    bool =
  mqlist.applies(settings.attrsp, settings.scripting, settings.headless,
    settings.contentType)

jsClassDef(Window):
  jsextends EventTargetDef

  jsufget Window, internalDocument, "document"

  proc addWindowEvents*(ctx: JSContext): Opt[void] =
    let ctxOpaque = ctx.getOpaque()
    if ctxOpaque == nil:
      return ok()
    ctx.addEventGetSetObj(ctxOpaque.global, classDef.id, WindowEvents)

  proc finalize(rt: JSRuntime; window: Window) {.jsfin.} =
    window.urandom.sclose()
    if window.history != nil:
      window.history.clear()
    window.settings.moduleMap.clear(rt)
    for data in window.loader.data:
      window.loader.unset(data)

  proc mark(rt: JSRuntime; window: Window; markFunc: JS_MarkFunc) {.jsmark.} =
    rt.mark(window.settings.moduleMap, markFunc)
    for it in window.pendingCanvasCtls:
      rt.markObj(it, markFunc)
    rt.mark(window.timeouts, markFunc)

  proc fetch(ctx: JSContext; window: Window; input: JSValueConst;
      init = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    let input = ?newRequest(ctx, input, init)
    if not window.checkCORSRequest(input):
      discard ctx.throwNetworkError()
      let res = ?ctx.newRejectedPromise()
      return res.toJSValue()
    var resolve: JSCallback
    var reject: JSCallback
    let res = ?ctx.newPromiseCapability(resolve, reject)
    let opaque = JSFetchOpaque(
      ctx: ctx.dup(),
      resolve: resolve,
      reject: reject
    )
    window.loader.fetch(input, jsFinish, opaque)
    res.toJSValue()

  proc scrollTo(window: Window) {.jsfunc.} =
    discard #TODO maybe in app mode?

  proc setTimeout(ctx: JSContext; window: Window; t: TimeoutType;
      handler: JSValueConst; timeout = 0i32; args: varargs[JSValueConst]):
      int32 {.jsmfunc("setTimeout", ttTimeout),
        jsmfunc("setInterval", ttInterval).} =
    window.timeouts.setTimeout(ctx, t, handler, timeout, args)

  proc clearTimeout(window: Window; id: int32) {.jsfunc.} =
    window.timeouts.clearTimeout(id)

  proc clearInterval(window: Window; id: int32) {.jsfunc.} =
    window.clearTimeout(id)

  proc screenX(window: Window): int {.jsrfget.} = 0
  proc screenY(window: Window): int {.jsrfget.} = 0
  proc screenLeft(window: Window): int {.jsrfget.} = 0
  proc screenTop(window: Window): int {.jsrfget.} = 0

  proc outerWidth(window: Window): int {.jsrfget.} =
    return window.settings.scriptAttrsp.widthPx

  proc outerHeight(window: Window): int {.jsrfget.} =
    return window.settings.scriptAttrsp.heightPx

  proc innerWidth(window: Window): int {.jsrfget.} =
    return window.outerWidth

  proc innerHeight(window: Window): int {.jsrfget.} =
    return window.innerWidth

  proc devicePixelRatio(window: Window): float64 {.jsrfget.} = 1

  proc getWindow(window: Window): Window {.jsuffget: "window",
      jsrfget: "frames", jsrfget: "self".} =
    return window

  proc getTop(window: Window): Window {.jsuffget: "top".} =
    return window #TODO frames?

  proc getParent(window: Window): Window {.jsrfget: "parent".} =
    return window #TODO frames?

  proc origin(window: Window): Str {.jsrfget.} =
    return Location(window).origin

  # See twtstr for the actual implementations.
  proc atob(ctx: JSContext; window: Window; data: DOMString): JSValue {.jsfunc.} =
    var s: Str
    if (let r = s.atob(data.toOpenArray()); r.isErr):
      return JS_ThrowDOMException(ctx, "InvalidCharacterError", r.error)
    return JS_NewNarrowStringLen(ctx, s.toCStringConst(), csize_t(s.len))

  proc btoa(ctx: JSContext; window: Window; data: JSValueConst): JSValue
      {.jsfunc.} =
    let data = ?trace(JS_ToString(ctx, data))
    var s: ByteString
    if ctx.fromJS(data.vc, s).isErr:
      return JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "invalid character in string")
    var buf = initGrowbuf()
    buf.addBtoa(s.toOpenArray())
    ctx.toJS(buf)

  proc alert(window: Window; s: DOMString) {.jsfunc.} =
    window.console.error(s.asStr)

  proc getEvent(ctx: JSContext; window: Window): JSValue {.jsrfget: "event".} =
    if window.event == nil:
      return JS_UNDEFINED
    return ctx.toJS(window.event)

  proc postMessage(ctx: JSContext; window: Window; value: JSValueConst):
      Opt[void] {.jsfunc.} =
    let s = ?ctx.serialize(value)
    let ctx = window.jsctx # target realm
    let data = ?trace(ctx.deserialize(s))
    ctx.queueTask(jtsPostMessage, postMessageJob, PostMessageEnv(data: data))

  proc requestAnimationFrame(ctx: JSContext; window: Window;
      callback: JSCallback): JSValue {.jsfunc.} =
    let handler = ?ctx.newCFunction(animationFrameHandler,
      "animation frame handler", 1)
    #TODO hack, do this properly
    let res = window.timeouts.setTimeout(ctx, ttTimeout, handler.value, 0,
      callback.value)
    ctx.toJS(res)

  proc getComputedStyle(ctx: JSContext; window: Window; element: JSValueConst;
      pseudoElt = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    getComputedStyleImpl(ctx, window, element, pseudoElt)

  proc queueMicrotask(ctx: JSContext; window: Window; fun: JSCallback):
      JSValue {.jsfunc.} =
    ?ctx.enqueueJob(microtaskJob, fun.value)
    return JS_UNDEFINED

  proc matchMedia(window: Window; s: CSSOMString): MediaQueryList {.jsnfunc.} =
    var ctx = initCSSParser(s)
    let mqlist = ctx.parseMediaQueryList(window.settings.scriptAttrsp)
    let matches = mqlist.applies(window.settings.scriptAttrsp,
      window.settings.scripting, window.settings.headless,
      window.settings.contentType)
    jsNew MediaQueryListObj(
      matches: matches,
      media: mqlist.toStr()
    )

  proc getPerformance(ctx: JSContext; window: Window): JSValue {.
      jsrfget: "performance".} =
    if window.internalPerformance == nil:
      window.internalPerformance = jsNew PerformanceObj(
        timeOrigin: window.timeOrigin,
        scripting: window.settings.scripting
      )
    ctx.toJSNew(window.internalPerformance)

  proc customElements(ctx: JSContext; window: Window): JSValue {.jsfget.} =
    ctx.getDocumentCustomElements(window.internalDocument)

  proc open(ctx: JSContext; window: Window; s: Str): JSValue {.jsuffunc.} =
    ctx.open(window, s)

proc windowAutoInitGetter(ctx: JSContext; this: JSValueConst; argc: cint;
    argv: JSValueConstArray; magic: cint; func_data: JSValueArray): JSValue
    {.cdecl.} =
  # data[0] is object, data[1] is parent's class id
  var parent0: int32
  discard JS_ToInt32(ctx, parent0, func_data[1].vc)
  let parent = JSClassID(uint32(parent0))
  if JS_GetClassID(this) != parent:
    return JS_ThrowTypeErrorInvalidClass(ctx, parent)
  if JS_IsUndefined(func_data[0].vc):
    let classid = JSClassID(uint32(magic))
    let obj = ?ctx.newObjectClass(classid)
    let rt = JS_GetRuntime(ctx)
    let rtOpaque = rt.getOpaque()
    let ctxOpaque = ctx.getOpaque()
    JS_SetOpaque(obj.value, JS_DupForeignObject(rt, ctxOpaque.globalObj))
    if int(classid) < rtOpaque.classes.len:
      ?ctx.setPropertyFunctionList(obj,
        rtOpaque.classes[int(classid)].unforgeable)
    if classid == LocationDef.id:
      ?ctx.defineProperty(obj, "valueOf",
        ctxOpaque.funRefs[jsfObjectPrototypeValueOf].toJSValue())
      ?ctx.defineProperty(obj, "toPrimitive", JS_UNDEFINED)
      #TODO [[DefaultProperties]], exotic
    func_data[0] = obj.toJSValue()
  return JS_DupValue(ctx, func_data[0].vc)

proc windowAutoInitSetter(ctx: JSContext; this, val: JSValueConst;
    magic: cint): JSValue {.cdecl.} =
  let name = JSStrRef(magic)
  if JS_DefinePropertyValue(ctx, this, ctx.getAtom(name),
      JS_DupValue(ctx, val), JS_PROP_C_W_E) < 0:
    return JS_EXCEPTION
  return JS_UNDEFINED

type AutoInitGetSetType = enum
  gstProto, gstReplaceable, gstUnforgeable

proc windowSetLocation(ctx: JSContext; this, val: JSValueConst): JSValue
    {.cdecl.} =
  var window0: pointer
  var s: Str
  ?ctx.fromJSThis(this, event.windowClassID, window0)
  ?ctx.fromJS(val, s)
  let window = cast[Window](window0)
  if window.internalDocument == nil: #TODO
    return JS_ThrowTypeError(ctx, "document is null")
  return ctx.setLocation(window, s)

proc registerAutoInitGetSet(ctx: JSContext; namespace: JSObject;
    parentClass: JSClassID; def: var ChaClassDef; name: JSStrRef;
    t: AutoInitGetSetType): Opt[void] =
  # Register a lazily initialized singleton-like class.
  ?ctx.registerClass(def)
  let getter = ?ctx.newGetterFunctionData(windowAutoInitGetter, cstring($name),
    cast[cint](def.id), JS_UNDEFINED.vc,
    JS_NewInt32(ctx, int32(parentClass)).vc)
  var setter = JS_UNDEFINED
  var flags = cint(JS_PROP_CONFIGURABLE or JS_PROP_ENUMERABLE)
  var f: JSCFunctionType
  case t
  of gstProto: discard
  of gstUnforgeable:
    flags = JS_PROP_ENUMERABLE
    f.setter = windowSetLocation
    setter = JS_NewCFunction2(ctx, f.generic, ($name).toCStringConst, 1,
      JS_CFUNC_setter, 0)
  of gstReplaceable:
    f.setter_magic = windowAutoInitSetter
    setter = JS_NewCFunction2(ctx, f.generic, ($name).toCStringConst, 1,
      JS_CFUNC_setter_magic, cint(name))
  if JS_IsException(setter.vc):
    return err()
  if JS_DefinePropertyGetSet(ctx, namespace.value, ctx.getAtom(name),
      getter.toJSValue(), setter, flags) < 0:
    return err()
  ok()

proc newWindow*(ctx: JSContext; scripting: ScriptingMode;
    images, styling, autofocus: bool; headless: HeadlessMode;
    attrsp: ptr WindowAttributes; loader: FileLoader; url: URL;
    urandom: sink PosixStream; imageTypes: MimeTypesImages;
    userAgent, referrer, contentType: Str; history: sink History): Window =
  let console = newConsole(chaStderr)
  jsNew WindowObj(
    jsctx: ctx,
    console: console,
    loader: loader,
    settings: EnvironmentSettings(
      attrsp: attrsp,
      styling: styling,
      scripting: scripting,
      origin: url.origin,
      images: images,
      autofocus: autofocus,
      headless: headless,
      contentType: contentType.toAtom(),
    ),
    imageTypes: imageTypes,
    userAgent: userAgent,
    referrer: referrer,
    urandom: urandom,
    importMapsAllowed: true,
    timeOrigin: getTime(scripting),
    history: history
  )

proc registerWindow*(ctx: JSContext; proto: JSValueConst): JSCode =
  # separate from navigator because this gets called first
  ?ctx.registerGlobalClass(WindowDef, proto)
  event.windowClassID = WindowDef.id
  fjOk

proc addNavigatorModule*(ctx: JSContext; url: URL): Opt[void] =
  ?ctx.registerClass(NotificationDef)
  ?ctx.registerClass(PermissionStatusDef)
  ?ctx.registerClass(MediaQueryListDef)
  ?ctx.registerClass(PerformanceDef)
  ?ctx.registerClass(PerformanceEntryDef)
  ?ctx.registerClass(PerformanceMarkDef)
  let ctxOpaque = ctx.getOpaque()
  if ctxOpaque == nil:
    return ok()
  ?ctx.registerNamespaceFree(CSSDef)
  let globalId = JS_GetClassID(ctxOpaque.global.value)
  ?ctx.registerAutoInitGetSet(ctxOpaque.global, globalId, NavigatorDef,
    jstNavigator, gstReplaceable)
  ?ctx.registerAutoInitGetSet(ctxOpaque.global, globalId, ScreenDef,
    jstScreen, gstReplaceable)
  ?ctx.registerAutoInitGetSet(ctxOpaque.global, globalId, HistoryDef,
    jstHistory, gstReplaceable)
  ?ctx.registerAutoInitGetSet(ctxOpaque.global, globalId, CryptoDef,
    jstCrypto, gstReplaceable)
  if url.schemeType == stData or
      url.schemeType == stHttp and url.hostname != "localhost":
    #TODO is secure context (except data)
    ?ctx.deleteProperty(ctx.getClassProto(CryptoDef.id), jstRandomUUID)
  ?ctx.registerAutoInitGetSet(ctxOpaque.global, globalId, LocationDef,
    jstLocation, gstUnforgeable)
  let navigator = ctx.getClassProto(NavigatorDef.id)
  let navigatorId = NavigatorDef.id
  ?ctx.registerAutoInitGetSet(navigator, navigatorId, PluginArrayDef,
    jstPlugins, gstProto)
  ?ctx.registerAutoInitGetSet(navigator, navigatorId, MimeTypeArrayDef,
    jstMimeTypes, gstProto)
  ctx.registerAutoInitGetSet(navigator, navigatorId, PermissionsDef,
    jstPermissions, gstProto)

{.pop.} # raises: []
