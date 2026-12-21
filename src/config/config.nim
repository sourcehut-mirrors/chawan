{.push raises: [].}

import std/algorithm
import std/macros
import std/math

import config/chapath
import config/conftypes
import css/cell
import css/color
import css/cssparser
import css/cssvalues
import encoding/charset
import io/chafile
import io/dynstream
import js/constcharp
import js/dtoa
import js/fromjs
import js/jsbind
import js/jsnull
import js/jsopaque
import js/jspropenumlist
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/headers
import server/url
import utils/assert
import utils/chaos
import utils/cowstr
import utils/dtoawrap
import utils/lrewrap
import utils/opt
import utils/tabutil
import utils/twtstr

type
  RegexCase* = enum
    rcAuto = "auto" # smart case
    rcStrict = "" # case-sensitive
    rcIgnore = "ignore" # case-insensitive

  Action = object
    k: Str
    val: JSValueTraced

  ActionMapObj = object
    defaultAction*: JSValueTraced
    tab: seq[Action]
    keyIdx: int
    keyLast*: int

  ActionMap* = JSRef[ActionMapObj]

  ActionMapNil* = JSNullRef[ActionMapObj]

  FormRequestType* = enum
    frtHttp = "http"
    frtFtp = "ftp"
    frtData = "data"
    frtMailto = "mailto"

  SiteconfMatch* = enum
    smUrl, smHost

  BoolAuto* = enum
    baAuto = "auto"
    baFalse = "false"
    baTrue = "true"

  # ColorMode or -1 for auto
  ColorModeAuto = distinct uint8

  # ImageMode or -1 for auto
  ImageModeAuto = distinct uint8

  # ScriptingMode or -1 for auto
  ScriptingModeAuto* = distinct uint8

  # CookieMode or -1 for auto
  CookieModeAuto* = distinct uint8

  # cast[int32] of FormatMode or -1 for auto
  FormatModeAuto = distinct uint32

  ConfigOptionBit {.union.} = object
    u*: uint8
    bool*: bool
    boolAuto*: BoolAuto # bool or "auto"
    charset*: Charset
    colorModeAuto*: ColorModeAuto
    cookieMode*: CookieMode
    formatMode: FormatMode
    headlessMode*: HeadlessMode
    imageModeAuto*: ImageModeAuto
    metaRefresh*: MetaRefresh
    regexCase: RegexCase
    scriptingMode*: ScriptingMode

  ConfigOptionHWord {.union.} = object
    int32: int32
    formatModeAuto: FormatModeAuto

  # RGBColor or -1 for auto
  RGBColorAuto = distinct uint64

  ConfigOptionWord {.union.} = object
    cssColor: CSSColor
    rgbColorAuto: RGBColorAuto

  ConfigOptionType = enum
    # bit (1 byte)
    cotBool = "bool"
    cotBoolAuto = "boolAuto"
    cotCharset = "charset"
    cotColorModeAuto = "colorModeAuto"
    cotCookieMode = "cookieMode"
    cotFormatMode = "formatMode"
    cotHeadlessMode = "headlessMode"
    cotImageModeAuto = "imageModeAuto"
    cotMetaRefresh = "metaRefresh"
    cotRegexCase = "regexCase"
    cotScriptingMode = "scriptingMode"
    # hword (4 bytes)
    cotInt32 = "int32"
    cotInt32Auto = "int32" # non-zero int32; parses "auto" as 0
    cotFormatModeAuto = "formatModeAuto"
    # word (8 bytes)
    cotCSSColor = "cssColor"
    cotRGBColorAuto = "rgbColorAuto"
    # string
    cotString
    cotStylesheet
    cotPath
    cotCodepointSet
    # seq[Charset]
    cotCharsetSeq
    # seq[ChaPath]
    cotPathSeq
    # Headers
    cotHeaders
    # URL
    cotURL
    # regex
    cotRegex
    # JS function
    cotFunction

  ConfigSection* = enum
    csNone = "none" # starting section
    csBuffer = "buffer"
    csDisplay = "display"
    csEncoding = "encoding"
    csExternal = "external"
    csInput = "input"
    csNetwork = "network"
    csSearch = "search"
    csStart = "start"
    csStatus = "status"
    # command sections
    csCmd = "cmd"
    csPage = "page"
    csSelect = "select"
    csLine = "line"
    # array sections
    csSiteconf = "siteconf"
    csOmnirule = "omnirule"

  # Note: when adding a new option, the compiler will scream about a bunch
  # of places.  Just fill the gaps until it's satisfied, then everything
  # should be OK.
  ConfigOption* = enum
    # 1 byte
    coAllowHttpFromFile = "allowHttpFromFile"
    coAltScreen = "altScreen"
    coAskDownloadDir = "askDownloadDir"
    coAutofocus = "autofocus"
    coBracketedPaste = "bracketedPaste"
    coColorMode = "colorMode"
    coConsoleBuffer = "consoleBuffer"
    coCookie = "cookie"
    coDisplayCharset = "displayCharset"
    coDoubleWidthAmbiguous = "doubleWidthAmbiguous"
    coExperimentalFastTmuxScroll = "experimentalFastTmuxScroll"
    coForceColumns = "forceColumns"
    coForceLines = "forceLines"
    coForcePixelsPerColumn = "forcePixelsPerColumn"
    coForcePixelsPerLine = "forcePixelsPerLine"
    coFormatModeStatus = "status.formatMode"
    coHeadless = "headless"
    coHighlightMarks = "highlightMarks"
    coHistory = "history"
    coIgnoreCase = "ignoreCase"
    coImageMode = "imageMode"
    coImages = "images"
    coMarkLinks = "markLinks"
    coMetaRefresh = "metaRefresh"
    coNoFormatMode = "noFormatMode"
    coOsc52Copy = "osc52Copy"
    coOsc52Primary = "osc52Primary"
    coRefererFrom = "refererFrom"
    coScripting = "scripting"
    coSetTitle = "setTitle"
    coShowCursorPosition = "showCursorPosition"
    coShowDownloadPanel = "showDownloadPanel"
    coShowHoverLink = "showHoverLink"
    coStyling = "styling"
    coUseMouse = "useMouse"
    coViNumericPrefix = "viNumericPrefix"
    coVisited = "visited"
    coWrap = "wrap"

    # 4 bytes
    coColumns = "columns"
    coFormatModeDisplay = "display.formatMode"
    coHistorySize = "historySize"
    coLines = "lines"
    coMaxNetConnections = "maxNetConnections"
    coMaxRedirect = "maxRedirect"
    coMinimumContrast = "minimumContrast"
    coPixelsPerColumn = "pixelsPerColumn"
    coPixelsPerLine = "pixelsPerLine"
    coSideWheelScroll = "sideWheelScroll"
    coSixelColors = "sixelColors"
    coWheelScroll = "wheelScroll"

    # 8 bytes
    coDefaultBackgroundColor = "defaultBackgroundColor"
    coDefaultForegroundColor = "defaultForegroundColor"
    coHighlightColor = "highlightColor"

    # Str
    coAutoBrowsecap = "autoBrowsecap"
    coAutoMailcap = "autoMailcap"
    coBookmark = "bookmark"
    coCookieFile = "cookieFile"
    coCopyCmd = "copyCmd"
    coDownloadDir = "downloadDir"
    coEditor = "editor"
    coHistoryFile = "historyFile"
    coLinkHintChars = "linkHintChars"
    coMenuFile = "menuFile"
    coPasteCmd = "pasteCmd"
    coPrependScheme = "prependScheme"
    coStartupScript = "startupScript"
    coTmpdir = "tmpdir"
    coUserStyle = "userStyle"
    coVisualHome = "visualHome"

    # seq[Str]
    coCgiDir = "cgiDir"
    coInclude = "include"
    coMailcap = "mailcap"
    coMimeTypes = "mimeTypes"
    coUrimethodmap = "urimethodmap"

    # Note: if you add another of these, don't forget to add an
    # array in Config too

    # seq[Charset]
    coDocumentCharset = "documentCharset"

    # Headers
    coDefaultHeaders = "defaultHeaders"

    # URL
    coProxy = "proxy"

    # siteconf-only, not available in config
    coAddEntry = "-cha-addEntry" # pseudo-rule for new entries
    coAuthorStyleTitle = "authorStyleTitle"
    coFilterCmd = "filterCmd"
    coHost = "host"
    coInsecureSslNoVerify = "insecureSslNoVerify"
    coMatch = "match"
    coRewriteUrl = "rewriteUrl"
    coShareCookieJar = "shareCookieJar"
    coSubstituteUrl = "substituteUrl"
    coUrl = "url"

  ConfigOptionClass* = enum
    cocBit, cocHWord, cocWord, cocStr, cocStrSeq, cocCharsetSeq, cocHeaders,
    cocURL, cocRegex, cocFunction, cocCmdInit, cocClear

  ConfigHeadersInit* = ref object
    clear*: bool
    s*: seq[HTTPHeader]

  CommandPair = tuple[k: Str; fun: JSCallback]

  ConfigEntry* = object
    section*: ConfigSection
    opt*: ConfigOption
    case t*: ConfigOptionClass
    of cocBit:
      bit*: ConfigOptionBit
    of cocHWord:
      hword*: ConfigOptionHWord
    of cocWord:
      word*: ConfigOptionWord
    of cocStr:
      str*: Str
    of cocStrSeq:
      strSeq*: seq[Str]
    of cocCharsetSeq:
      charsetSeq*: seq[Charset]
    of cocHeaders:
      headers*: ConfigHeadersInit
    of cocURL:
      url*: URL
    of cocRegex:
      regex*: Regex
    of cocFunction:
      fun*: JSCallback
    of cocCmdInit:
      cmdInit*: seq[CommandPair]
    of cocClear:
      discard

  ConfigRule {.final.} = ref object of StrMapItem
    matchType*: SiteconfMatch # only used for siteconf
    regex*: Regex # url for siteconf, match for omnirule
    fun*: JSCallback # substituteUrl for siteconf, rewriteUrl for omnirule
    entries*: seq[ConfigEntry] # only used for siteconf
    prev: ConfigRule
    next: ConfigRule

  ConfigList = object
    head: ConfigRule
    tail: ConfigRule
    map: StrMap

const OptionMap = [
  coAllowHttpFromFile: (t: cotBool, section: csNetwork),
  coAltScreen: (cotBoolAuto, csDisplay),
  coAskDownloadDir: (cotBool, csExternal),
  coAutofocus: (cotBool, csBuffer),
  coBracketedPaste: (cotBoolAuto, csInput),
  coColorMode: (cotColorModeAuto, csDisplay),
  coConsoleBuffer: (cotBool, csStart),
  coCookie: (cotCookieMode, csBuffer),
  coDisplayCharset: (cotCharset, csEncoding),
  coDoubleWidthAmbiguous: (cotBool, csDisplay),
  coExperimentalFastTmuxScroll: (cotBool, csDisplay),
  coForceColumns: (cotBool, csDisplay),
  coForceLines: (cotBool, csDisplay),
  coForcePixelsPerColumn: (cotBool, csDisplay),
  coForcePixelsPerLine: (cotBool, csDisplay),
  coFormatModeStatus: (cotFormatMode, csStatus),
  coHeadless: (cotHeadlessMode, csStart),
  coHighlightMarks: (cotBool, csDisplay),
  coHistory: (cotBool, csBuffer),
  coIgnoreCase: (cotRegexCase, csSearch),
  coImageMode: (cotImageModeAuto, csDisplay),
  coImages: (cotBool, csBuffer),
  coMarkLinks: (cotBool, csBuffer),
  coMetaRefresh: (cotMetaRefresh, csBuffer),
  coNoFormatMode: (cotFormatMode, csDisplay),
  coOsc52Copy: (cotBoolAuto, csInput),
  coOsc52Primary: (cotBoolAuto, csInput),
  coRefererFrom: (cotBool, csBuffer),
  coScripting: (cotScriptingMode, csBuffer),
  coSetTitle: (cotBoolAuto, csDisplay),
  coShowCursorPosition: (cotBool, csStatus),
  coShowDownloadPanel: (cotBool, csExternal),
  coShowHoverLink: (cotBool, csStatus),
  coStyling: (cotBool, csBuffer),
  coUseMouse: (cotBoolAuto, csInput),
  coViNumericPrefix: (cotBool, csInput),
  coVisited: (cotBool, csBuffer),
  coWrap: (cotBool, csSearch),

  coColumns: (cotInt32, csDisplay),
  coFormatModeDisplay: (cotFormatModeAuto, csDisplay),
  coHistorySize: (cotInt32, csExternal),
  coLines: (cotInt32, csDisplay),
  coMaxNetConnections: (cotInt32, csNetwork),
  coMaxRedirect: (cotInt32, csNetwork),
  coMinimumContrast: (cotInt32, csDisplay),
  coPixelsPerColumn: (cotInt32, csDisplay),
  coPixelsPerLine: (cotInt32, csDisplay),
  coSideWheelScroll: (cotInt32, csInput),
  coSixelColors: (cotInt32Auto, csDisplay),
  coWheelScroll: (cotInt32, csInput),

  coDefaultBackgroundColor: (cotRGBColorAuto, csDisplay),
  coDefaultForegroundColor: (cotRGBColorAuto, csDisplay),
  coHighlightColor: (cotCSSColor, csDisplay),

  coAutoBrowsecap: (cotPath, csExternal),
  coAutoMailcap: (cotPath, csExternal),
  coBookmark: (cotPath, csExternal),
  coCookieFile: (cotPath, csExternal),
  coCopyCmd: (cotString, csExternal),
  coDownloadDir: (cotPath, csExternal),
  coEditor: (cotPath, csExternal),
  coHistoryFile: (cotPath, csExternal),
  coLinkHintChars: (cotCodepointSet, csInput),
  coMenuFile: (cotPath, csExternal),
  coPasteCmd: (cotString, csExternal),
  coPrependScheme: (cotString, csNetwork),
  coStartupScript: (cotString, csStart),
  coTmpdir: (cotPath, csExternal),
  coUserStyle: (cotStylesheet, csBuffer),
  coVisualHome: (cotString, csStart),

  coCgiDir: (cotPathSeq, csExternal),
  coInclude: (cotPathSeq, csNone),
  coMailcap: (cotPathSeq, csExternal),
  coMimeTypes: (cotPathSeq, csExternal),
  coUrimethodmap: (cotPathSeq, csExternal),

  coDocumentCharset: (cotCharsetSeq, csEncoding),

  coDefaultHeaders: (cotHeaders, csNetwork),

  coProxy: (cotURL, csNetwork),

  coAddEntry: (cotString, csSiteconf),
  coAuthorStyleTitle: (cotString, csSiteconf),
  coFilterCmd: (cotString, csSiteconf),
  coHost: (cotRegex, csSiteconf),
  coInsecureSslNoVerify: (cotBool, csSiteconf),
  coMatch: (cotRegex, csOmnirule),
  coRewriteUrl: (cotFunction, csSiteconf),
  coShareCookieJar: (cotString, csSiteconf),
  coSubstituteUrl: (cotFunction, csOmnirule),
  coUrl: (cotRegex, csSiteconf),
]

const FirstBitOpt = ConfigOption.low
const LastBitOpt = coWrap
const FirstHWordOpt = LastBitOpt.succ
const LastHWordOpt = coWheelScroll
const FirstWordOpt = LastHWordOpt.succ
const LastWordOpt = coHighlightColor
const FirstStrOpt = LastWordOpt.succ
const LastStrOpt = coVisualHome
const FirstStrSeqOpt = LastStrOpt.succ
const LastStrSeqOpt = coUrimethodmap

const SiteconfOptions = {
  coCookie, coScripting, coRefererFrom, coImages, coStyling,
  coInsecureSslNoVerify, coAutofocus, coMetaRefresh, coHistory, coVisited,
  coMarkLinks, coShareCookieJar, coUserStyle, coFilterCmd, coDocumentCharset,
  coProxy, coDefaultHeaders, coAskDownloadDir, coAuthorStyleTitle
}

type
  Config* = JSRef[ConfigObj]

  ConfigObj = object
    bits*: array[FirstBitOpt..LastBitOpt, ConfigOptionBit]
    hwords*: array[FirstHWordOpt..LastHWordOpt, ConfigOptionHWord]
    words*: array[FirstWordOpt..LastWordOpt, ConfigOptionWord]
    strs*: array[FirstStrOpt..LastStrOpt, Str]
    strSeqs*: array[FirstStrSeqOpt..LastStrSeqOpt, seq[Str]]
    # we only have one of these types, so no arrays
    documentCharset*: seq[Charset]
    defaultHeaders*: Headers
    proxy*: URL
    dir*: Str
    dataDir*: Str
    #TODO getset
    lists*: array[csSiteconf..csOmnirule, ConfigList]
    cmdInit: seq[CommandPair] # initial k/v map
    actionMap*: array[csPage..csLine, ActionMap]

  TomlState = enum
    tsTable = "table"
    tsArray = "array"
    tsMultiStringSimple = "single-quoted multi-line string"
    tsMultiStringDouble = "double-quoted multi-line string"

  TomlType = enum
    ttString = "string"
    ttMultiString = "multi-string"
    ttInteger = "integer"
    ttFloat = "float"
    ttSymbol = "symbol"
    ttTable = "table"
    ttArray = "array"

  BeforeKey = object
    keyLen: int
    section: ConfigSection
    opt: ConfigOption
    addEntrySeen: bool

  ConfigParser = object
    ctx: JSContext
    config: Config
    dir: Str # CWD for -o, config.dir otherwise
    filename: Str
    key: Growbuf # user-specified key
    buf: Growbuf # last consumed string
    warnings: seq[Str]
    states: seq[TomlState]
    arr: seq[Str]
    entries: seq[ConfigEntry]
    beforeTable: seq[BeforeKey]
    # these sections have user-defined keys, so we prevent dupes like this
    keysSeen: array[csCmd..csOmnirule, StrMap]
    tableArrayCount: array[csSiteconf..csOmnirule, uint32]
    error: Str
    line: int
    entryStart: int # line where siteconf started
    beforeKey: BeforeKey
    ival: int32
    tt: TomlType
    laxnames: bool
    commaSeen: bool
    section: ConfigSection
    opt: ConfigOption
    sectionsSeen: set[ConfigSection]
    optionsSeen: set[ConfigOption]
    # cleared on every new siteconf/omnirule
    ruleOptionsSeen: set[ConfigOption]

unionHooks(ConfigOptionBit)
unionHooks(ConfigOptionHWord)
unionHooks(ConfigOptionWord)

# Forward declarations
proc consumeValue(cp: var ConfigParser; line: Str; n: var int): Opt[void]
proc parseConfigValue(cp: var ConfigParser): Opt[void]
proc parseKeyComb*(key: openArray[char]; warnings: var seq[Str]): Str
proc parseConfig*(config: Config; dir, buf: Str; warnings: var seq[Str];
  ctx: JSContext; name: Str; laxnames = false): Err[Str]
proc getClassID(t: typedesc[Config]): JSClassID
proc getClassID*(t: typedesc[ActionMap]): JSClassID

static:
  chaAssert sizeof(ConfigOptionBit) == 1
  chaAssert sizeof(ConfigOptionHWord) == 4
  chaAssert sizeof(ConfigOptionWord) == 8

proc parseOption(s: openArray[char]): Opt[ConfigOption] =
  return strictParseEnum[ConfigOption](s)

proc optionType(o: ConfigOption): ConfigOptionType =
  return OptionMap[o].t

proc section(o: ConfigOption): ConfigSection =
  return OptionMap[o].section

macro `{}`*(config: Config; s: static string): untyped =
  let t = parseOption(s).get
  let om = OptionMap[t]
  let ot = om.t
  if om.section == csSiteconf:
    error("value only available in siteconf")
  let vs = ident($ot)
  case ot
  of cotBool..cotScriptingMode:
    return quote do:
      `config`[].bits[ConfigOption(`t`)].`vs`
  of cotInt32..cotFormatModeAuto:
    return quote do:
      `config`[].hwords[ConfigOption(`t`)].`vs`
  of cotCSSColor..cotRGBColorAuto:
    return quote do:
      `config`[].words[ConfigOption(`t`)].`vs`
  of cotString..cotCodepointSet:
    return quote do:
      `config`[].strs[ConfigOption(`t`)]
  of cotCharsetSeq:
    return quote do:
      `config`[].documentCharset
  of cotPathSeq:
    return quote do:
      `config`[].strSeqs[ConfigOption(`t`)]
  of cotHeaders:
    return quote do:
      `config`[].defaultHeaders
  of cotURL:
    return quote do:
      `config`[].proxy
  of cotRegex, cotFunction: # only used in omnirule/siteconf
    error("no such config value")

template siteconf*(config: Config): ConfigList =
  config.lists[csSiteconf]

template omnirule*(config: Config): ConfigList =
  config.lists[csOmnirule]

proc get*(ba: BoolAuto; b: bool): bool =
  case ba
  of baAuto: return b
  of baTrue: return true
  of baFalse: return false

template isSome*(ba: BoolAuto): bool =
  ba != baAuto

template isNone*(ba: BoolAuto): bool =
  ba == baAuto

template get*(ba: BoolAuto): bool =
  ba == baTrue

template defineAuto(typ, other: untyped) =
  template isSome*(v: typ): bool =
    uint8(v) > 0

  template isNone*(v: typ): bool =
    uint8(v) == 0

  template get*(v: typ): other =
    other(uint8(v) - 1)

  proc get*(v: typ; o: other): other =
    if v.isSome:
      v.get
    else:
      o

  proc toJS*(ctx: JSContext; v: typ): JSValue =
    if v.isSome:
      return ctx.toJS(v.get)
    return JS_NULL

  proc fromJS*(ctx: JSContext; val: JSValueConst; res: var typ): JSCode =
    if JS_IsNull(val):
      res = typ(0)
    else:
      var res2: other
      ?ctx.fromJS(val, res2)
      res = typ(uint(res2) + 1)
    fjOk

template isSome*(v: FormatModeAuto): bool =
  uint32(v) > 0

template get*(v: FormatModeAuto): FormatMode =
  cast[set[FormatFlag]](uint32(v) - 1)

proc toJS(ctx: JSContext; v: FormatModeAuto): JSValue =
  if v.isSome:
    return ctx.toJS(v.get)
  return JS_NULL

proc fromJS(ctx: JSContext; val: JSValueConst; res: var FormatModeAuto):
    JSCode =
  if JS_IsNull(val):
    res = FormatModeAuto(0)
  else:
    var res2: FormatMode
    ?ctx.fromJS(val, res2)
    res = FormatModeAuto(cast[uint32](res2) + 1)
  fjOk

proc toJS(ctx: JSContext; rgb: RGBColor): JSValue =
  var res = initGrowbuf("#")
  res.addHex(rgb.r)
  res.addHex(rgb.g)
  res.addHex(rgb.b)
  return toJS(ctx, res)

proc fromJS(ctx: JSContext; val: JSValueConst; res: var RGBColor):
    JSCode =
  var s: Str
  ?ctx.fromJS(val, s)
  let x = parseLegacyColor(s)
  if x.isErr:
    JS_ThrowTypeError(ctx, x.error)
    return fjErr
  res = x.get
  fjOk

proc toJS(ctx: JSContext; rgba: ARGBColor): JSValue =
  var res = initGrowbuf("#")
  res.addHex(rgba.r)
  res.addHex(rgba.g)
  res.addHex(rgba.b)
  res.addHex(rgba.a)
  return toJS(ctx, res)

proc toJS(ctx: JSContext; c: CSSColor): JSValue =
  if c.t in {cctArgb, cctOklab}:
    return ctx.toJS(c.argb())
  return ctx.toJS(c.toStr())

proc fromJS(ctx: JSContext; val: JSValueConst; res: var ARGBColor): JSCode =
  if JS_IsNumber(val):
    # as hex
    return ctx.fromJS(val, uint32(res))
  # parse
  var s: DOMString
  ?ctx.fromJS(val, s)
  if x := parseARGBColor(s.toOpenArray()):
    res = x
    return fjOk
  JS_ThrowTypeError(ctx, "unrecognized color")
  fjErr

proc fromJS(ctx: JSContext; val: JSValueConst; res: var CSSColor): JSCode =
  var argb: ARGBColor
  if ctx.fromJS(val, argb).isOk:
    res = cssColor(argb)
    return fjOk
  var s: DOMString
  ?ctx.fromJS(val, s)
  var p = initCSSParser(s.asStr)
  let c = p.parseColor(dummyAttrs)
  if c.isErr or p.has():
    JS_ThrowTypeError(ctx, "invalid color %s", s.asStr.toCStringConst())
    return fjErr
  res = c.get
  fjOk

template isSome*(v: RGBColorAuto): bool =
  int64(v) > 0

template isNone*(v: RGBColorAuto): bool =
  int64(v) == 0

template get*(v: RGBColorAuto): RGBColor =
  cast[RGBColor](int64(v))

proc toJS(ctx: JSContext; v: RGBColorAuto): JSValue =
  if v.isSome:
    return ctx.toJS(v.get)
  return JS_NULL

proc fromJS(ctx: JSContext; val: JSValueConst; res: var RGBColorAuto): JSCode =
  if JS_IsNull(val):
    res = RGBColorAuto(0)
  else:
    var res2: RGBColor
    ?ctx.fromJS(val, res2)
    res = RGBColorAuto(uint64(res2) + 1)
  fjOk

proc toJS*(ctx: JSContext; charset: Charset): JSValue =
  if charset == csUnknown:
    return JS_NULL
  tojs.toJS(ctx, charset)

proc fromJS*(ctx: JSContext; val: JSValueConst; charset: var Charset): JSCode =
  if JS_IsNull(val):
    charset = csUnknown
  else:
    var s: Str
    ?ctx.fromJS(val, s)
    charset = getCharset(s)
    if charset == csUnknown:
      JS_ThrowTypeError(ctx, "unknown charset: %s", s.toCStringConst())
      return fjErr
  fjOk

proc evalCmdDecl(ctx: JSContext; s: Str): JSValue =
  if s.len == 0:
    return JS_UNDEFINED
  if AllChars - AsciiAlphaNumeric - {'_', '$', '.'} notin s and
      not s.startsWith("cmd."):
    return ctx.compileScript(initStrM("cmd.", s), "<command>")
  return ctx.compileScript(s, "<command>")

proc forwardAction(ctx: JSContext; this: JSValueConst; argc: cint;
    argv: JSValueConstArray; magic: cint; funcData: JSValueArray): JSValue
    {.cdecl.} =
  if not JS_IsFunction(ctx, funcData[0].vc):
    let res = ?ctx.evalFunction(JS_DupValue(ctx, funcData[0].vc))
    if not JS_IsFunction(ctx, res):
      return JS_UNDEFINED
    JS_FreeValue(ctx, funcData[0])
    funcData[0] = res.toJSValue()
  return JS_Call(ctx, funcData[0].vc, this, argc, argv)

proc toForwardAction(ctx: JSContext; val: JSValueConst): JSValue =
  if JS_IsFunction(ctx, val):
    return JS_DupValue(ctx, val)
  # bytecode function
  return JS_NewCFunctionData(ctx, forwardAction, 0, 0, 1,
    val.toJSValueConstArray())

iterator items*(list: ConfigList): ConfigRule =
  var it = list.head
  while it != nil:
    yield it
    it = it.next

proc put(list: var ConfigList; rule: ConfigRule) =
  # Removes old rules (if any).
  let oldRule = ConfigRule(list.map.getOrDefault(rule.s))
  if oldRule != nil:
    let prev = move(oldRule.prev)
    let next = move(oldRule.next)
    if prev != nil:
      prev.next = next
    else:
      list.head = next
    if next != nil:
      next.prev = prev
    else:
      list.tail = prev
  list.map.put(rule)
  if list.tail == nil:
    list.head = rule
  else:
    list.tail.next = rule
    rule.prev = list.tail
  list.tail = rule

proc clear(list: var ConfigList; rt: JSRuntime) =
  var it = move(list.head)
  while it != nil:
    it.prev = nil
    it = move(it.next)
  list.tail = nil

proc toJS*(ctx: JSContext; b: BoolAuto): JSValue =
  case b
  of baAuto: return JS_NULL
  of baFalse: return JS_FALSE
  of baTrue: return JS_TRUE

proc toJS*(ctx: JSContext; cookie: CookieMode): JSValue =
  case cookie
  of cmReadOnly: return JS_TRUE
  of cmNone: return JS_FALSE
  of cmSave: return JS_NewString(ctx, "save")

proc toJS*(ctx: JSContext; headless: HeadlessMode): JSValue =
  case headless
  of hmTrue: return JS_TRUE
  of hmFalse: return JS_FALSE
  of hmDump: return JS_NewString(ctx, "dump")

proc toJS*(ctx: JSContext; val: ScriptingMode): JSValue =
  case val
  of smTrue: return JS_TRUE
  of smFalse: return JS_FALSE
  of smApp: return JS_NewString(ctx, "app")

defineAuto(ColorModeAuto, ColorMode)
defineAuto(ImageModeAuto, ImageMode)
defineAuto(ScriptingModeAuto, ScriptingMode)
defineAuto(CookieModeAuto, CookieMode)

proc addAction*(map: ActionMap; key: sink Str; val: JSValue) =
  if key.len <= 0:
    return
  let c = key[0]
  var i = map.tab.lowerBound(c, proc(x: Action; c: char): int =
    cmp(x.k[0], c)
  )
  while i < map.tab.len and cmp(map.tab[i].k, key) < 0:
    if key.startsWith(map.tab[i].k):
      map.tab.delete(i)
    else:
      inc i
  map.tab.insert(Action(k: move(key), val: trace(val)), i)

proc newActionMap(ctx: JSContext; s: openArray[char]; defaultAction: Str):
    ActionMap =
  let map = ctx.jsNew ActionMapObj(defaultAction: trace(JS_UNDEFINED))
  if map == nil:
    return ActionMap(nil)
  if defaultAction != "":
    map.defaultAction = trace(ctx.evalCmdDecl(defaultAction))
    if JS_IsException(map.defaultAction):
      return ActionMap(nil)
  var dummy: seq[Str]
  for it in s.split('\n'):
    var i = 0
    while true:
      let j = it.find(' ', i)
      if j == -1:
        if i == 0:
          break
        let key = parseKeyComb(it.toOpenArray(0, i - 2), dummy)
        let val = ctx.evalCmdDecl(it.substr(i))
        if JS_IsException(val.vc):
          return ActionMap(nil)
        map.addAction(key, val)
        break
      i = j + 1
  map

proc newActionMap*(ctx: JSContext; map: ActionMap): ActionMap =
  ctx.jsNew map[]

# Helper function for evalAction in case it wants to replace the value we
# are reading.
proc mgetValue*(map: ActionMap): var JSValueTraced =
  map.tab[map.keyIdx].val

proc advance*(map: ActionMap; k: openArray[char]): bool =
  var i = map.keyIdx
  var j = map.keyLast
  if i == 0 and j == 0 and k.len > 0:
    # optimization: bisearch for the first char
    let c = k[0]
    i = map.tab.binarySearch(c, proc(x: Action; c: char): int = cmp(x.k[0], c))
    if i < 0:
      return false
    # go back to first relevant key
    while i >= 0 and map.tab[i].k[0] == c:
      dec i
    inc i
  while i < map.tab.len:
    block current:
      let ik = map.tab[i].k
      while j < ik.len:
        if j >= k.len:
          map.keyIdx = i
          map.keyLast = j
          return false
        if k[j] != ik[j]:
          j = 0
          break current
        inc j
      map.keyIdx = i
      map.keyLast = 0
      return true
    inc i
  map.keyIdx = 0
  map.keyLast = 0
  return false

proc feedNext*(ctx: JSContext; map: ActionMap; b: bool; k: openArray[char]) =
  if b:
    inc map.keyIdx
    discard map.advance(k)
  else:
    map.keyIdx = 0

type
  CustomKey = enum
    ckSpc = "Spc"
    ckTab = "Tab"
    ckEsc = "Esc"
    ckRet = "Ret"
    ckLf = "Lf"
    ckLeft = "Left"
    ckUp = "Up"
    ckDown = "Down"
    ckRight = "Right"
    ckPageUp = "Pageup"
    ckPageDown = "Pagedown"
    ckHome = "Home"
    ckEnd = "End"
    ckDelete = "Delete"
    ckF1 = "F1"
    ckF2 = "F2"
    ckF3 = "F3"
    ckF4 = "F4"
    ckF5 = "F5"
    ckF6 = "F6"
    ckF7 = "F7"
    ckF8 = "F8"
    ckF9 = "F9"
    ckF10 = "F10"
    ckF11 = "F11"
    ckF12 = "F12"
    ckF13 = "F13"
    ckF14 = "F14"
    ckF15 = "F15"
    ckF16 = "F16"
    ckF17 = "F17"
    ckF18 = "F18"
    ckF19 = "F19"
    ckF20 = "F20"

  KeyModifier = enum
    kmShift, kmControl, kmMeta

proc toXTermMod(mods: set[KeyModifier]): uint8 =
  return if mods == {kmShift}: 2
  elif mods == {kmControl}: 5
  elif mods == {kmShift, kmControl}: 6
  elif mods == {kmMeta}: 9
  elif mods == {kmMeta, kmShift}: 10
  elif mods == {kmMeta, kmControl}: 13
  elif mods == {kmMeta, kmControl, kmShift}: 14
  else: 0

proc parseKeyComb*(key: openArray[char]; warnings: var seq[Str]): Str =
  var realk = initGrowbuf()
  var i = 0
  var mods: set[KeyModifier] = {}
  if i < key.len and key[i] == ' ':
    realk &= ' '
    inc i
  var start = true
  while i < key.len:
    let c = key[i]
    if c == ' ':
      start = true
      inc i
      continue
    if i + 1 < key.len and key[i + 1] == '-':
      case c
      of 'C': mods.incl(kmControl)
      of 'M': mods.incl(kmMeta)
      of 'S': mods.incl(kmShift)
      else: warnings.add(initStrM("invalid modifier ", c, '-'))
      i += 2
      continue
    if start and c in AsciiUpperAlpha and
        i + 1 < key.len and key[i + 1] != ' ':
      var j = i + 2
      while j < key.len and key[j] != ' ':
        inc j
      if key := parseEnumNoCase[CustomKey](key.toOpenArray(i, j - 1)):
        case key
        of ckSpc:
          if kmMeta in mods:
            realk &= '\e'
          if kmControl in mods:
            realk &= '\0'
          else:
            realk &= ' '
        of ckTab:
          if kmMeta in mods:
            realk &= '\e'
          if kmShift in mods:
            realk &= "\e[Z"
          else:
            realk &= '\t'
        of ckEsc:
          if kmMeta in mods:
            realk &= '\e'
          realk &= '\e'
        of ckRet:
          if kmMeta in mods:
            realk &= '\e'
          realk &= '\r'
        of ckLf:
          if kmMeta in mods:
            realk &= '\e'
          realk &= '\n'
        of ckF1, ckF2, ckF3, ckF4:
          let n = mods.toXTermMod()
          let c = char(uint8(key) - uint8(ckF1) + uint8('P'))
          if n == 0:
            realk.addM("\eO", c)
          else:
            realk.addM("\e[1;", n, c)
        of ckDelete:
          realk &= "\e[3"
          let n = mods.toXTermMod()
          if n > 0:
            realk.addM(';', n, '~')
        else:
          realk &= "\e["
          # see ctlseqs(ms) (from XTerm)
          case key
          of ckPageDown: realk &= '6'
          of ckPageUp: realk &= '5'
          of ckF5: realk &= "15"
          of ckF6: realk &= "17"
          of ckF7: realk &= "18"
          of ckF8: realk &= "19"
          of ckF9: realk &= "20"
          of ckF10: realk &= "21"
          of ckF11: realk &= "23"
          of ckF12: realk &= "24"
          of ckF13: realk &= "25"
          of ckF14: realk &= "26"
          of ckF15: realk &= "28"
          of ckF16: realk &= "29"
          of ckF17: realk &= "31"
          of ckF18: realk &= "32"
          of ckF19: realk &= "33"
          of ckF20: realk &= "34"
          else: discard
          let n = mods.toXTermMod()
          if n > 0:
            realk.addM("1;", n)
          case key
          of ckPageUp, ckPageDown: realk &= '~'
          of ckLeft: realk &= 'D'
          of ckDown: realk &= 'B'
          of ckUp: realk &= 'A'
          of ckRight: realk &= 'C'
          of ckHome: realk &= 'H'
          of ckEnd: realk &= 'F'
          else: discard
      else:
        var buf = initGrowbuf("unknown key ")
        for i in i ..< j:
          let c = key[i]
          realk &= c
          buf &= c
        warnings.add(buf.toStr())
      start = true
      i = j + 1
      mods = {}
      continue
    if kmMeta in mods:
      realk &= '\e'
    if kmControl in mods:
      realk &= (if c == '?': '\x7F' else: char(uint8(c) and 0x1F))
    elif kmShift in mods:
      realk &= c.toUpperAscii()
    else:
      realk &= c
    mods = {}
    start = false
    inc i
  if key.len > 1 and key[^1] == ' ':
    realk &= ' '
  if key.len > 0 and (key[0] == ' ' or key[^1] == ' '):
    var buf = initGrowbuf()
    var first = 0
    var last = key.high
    if key[0] == ' ':
      buf &= "SPC"
      if key.len > 1:
        buf &= ' '
      first = 1
    if key.len > 1 and key[^1] == ' ':
      dec last
    buf &= key.toOpenArray(first, last)
    if key.len > 1 and key[^1] == ' ':
      if buf.len <= 0 or buf[^1] != ' ':
        buf &= ' '
      buf &= "SPC"
    warnings.add(initStrM("deprecated key syntax; use '", buf, "' instead"))
  realk.toStr()

proc find(a: ActionMap; s: openArray[char]): int =
  var dummy: seq[Str]
  let rk = parseKeyComb(s, dummy)
  a.tab.binarySearch(rk, proc(x: Action; k: Str): int = cmp(x.k, k))

proc isCompatibleIdent(s: Growbuf): bool =
  if s.len <= 0 or s[0] notin AsciiAlpha + {'_', '$'}:
    return false
  for i in 1 ..< s.len:
    if s[i] notin AsciiAlphaNumeric + {'_', '$'}:
      return false
  return true

const ValidBare = AsciiAlphaNumeric + {'-', '_'}

proc setError(cp: var ConfigParser; msg: Str) =
  #TODO add line etc later?
  cp.error = initStrM(cp.filename, "(", cp.line, "): ", msg)

template err(cp: var ConfigParser; msg: Str): untyped =
  cp.setError(msg)
  err()

template err(cp: var ConfigParser; msg: static string): untyped =
  cp.setError(str(msg))
  err()

proc warn(cp: var ConfigParser; msg: Str) =
  cp.warnings.add(initStrM(cp.filename, '(', cp.line, "): ", msg))

proc expect(cp: var ConfigParser; c: char; line: Str; n: var int): Opt[void] =
  let m = n
  if m >= line.len:
    return cp.err(initStrM("expected `", c, "', got end of line"))
  let nc = line[m]
  if nc != c:
    return cp.err(initStrM("expected `", c, "', got `", nc, "'"))
  inc n
  ok()

proc expectEOL(cp: var ConfigParser; line: Str; n: int): Opt[void] =
  if n < line.len and line[n] != '#':
    return cp.err(initStrM("unexpected character `", line[n], '\''))
  ok()

proc skipTomlBlanks(line: Str; n: int): int =
  var n = n
  while n < line.len:
    if line[n] notin {' ', '\t'}:
      break
    inc n
  n

proc consumeEscape(cp: var ConfigParser; line: Str; c: char; n: int): Opt[n] =
  var n = n
  case c
  of 'b': cp.buf &= '\b'
  of 't': cp.buf &= '\t'
  of 'n': cp.buf &= '\n'
  of 'f': cp.buf &= '\f'
  of 'r': cp.buf &= '\r'
  of '"': cp.buf &= '"'
  of '\\': cp.buf &= '\\'
  of 'u', 'U':
    var last = n + 4
    if c == 'U':
      last = n + 8
    let c = line[n]
    inc n
    var num = 0'u32
    let val = hexValue(c)
    if val == -1:
      return cp.err(initStrM("invalid escaped codepoint: ", c))
    num = uint32(val)
    while n < last:
      let val = hexValue(line[n])
      if val == -1:
        break
      num *= 0x10
      num += uint32(val)
      inc n
    if n != last:
      return cp.err("invalid escaped length")
    if num > 0x10FFFF or num in 0xD800'u32..0xDFFF'u32:
      return cp.err(initStrM("invalid escaped codepoint: ", num))
    cp.buf.addUTF8(num)
  of '$': cp.buf &= "\\$" # special case for substitution in paths
  else: return cp.err(initStrM("invalid escape sequence \\", c))
  ok(n)

# Consume a string and store it in cp.buf.
# If `camel' is true, the buffer is converted to camel-case from
# kebab-case.
proc consumeKeyString(cp: var ConfigParser; camel: bool; line: Str;
    first: char; n: int): Opt[int] =
  var n = n
  var escape = false
  var upper = false
  while n < line.len:
    var c = line[n]
    inc n
    if escape:
      n = ?cp.consumeEscape(line, c, n)
      escape = false
    elif c == first:
      break
    elif first == '"' and c == '\\':
      escape = true
    elif c == '-' and camel:
      upper = true
    else:
      if upper:
        c = c.toUpperAscii()
        upper = false
      cp.buf &= c
  if escape:
    return cp.err("invalid escape sequence \\ LF")
  ok(n)

# Consume a bare token, and store it (optionally camel-cased) in cp.buf.
proc consumeBare(cp: var ConfigParser; camel, lax: bool; line: Str; n: int):
    Opt[int] =
  var n = line.skipTomlBlanks(n)
  var upper = false
  let start = n
  while n < line.len:
    var c = line[n]
    if c == '-' and camel:
      upper = true
    elif c in ValidBare:
      if upper:
        c = c.toUpperAscii()
        upper = false
      cp.buf &= c
    elif lax and n > start:
      # parse unquoted options as strings too
      cp.buf &= c
    else:
      break
    inc n
  ok(n)

proc consumeKey(cp: var ConfigParser; camel: bool; line: Str; n: int):
    Opt[int] =
  var n = line.skipTomlBlanks(n)
  if n >= line.len:
    return cp.err("key expected")
  cp.buf.setLen(0)
  let c = line[n]
  if c in {'"', '\''}:
    n = ?cp.consumeKeyString(camel, line, c, n + 1)
  else:
    n = ?cp.consumeBare(camel, lax = false, line, n)
  ok(line.skipTomlBlanks(n))

proc consumeString(cp: var ConfigParser; line: Str; first: char; n: int):
    Opt[int] =
  var n = n
  var escape = false
  var multiline = false
  var start = true
  if cp.states.len > 0 and
      cp.states[^1] in {tsMultiStringSimple, tsMultiStringDouble}:
    multiline = true
    start = false
  elif line.startsWith("\"\"", n):
    cp.states.add(tsMultiStringDouble)
    multiline = true
    n += 2
  elif line.startsWith("''", n):
    cp.states.add(tsMultiStringSimple)
    multiline = true
    n += 2
  if start:
    cp.buf.setLen(0)
  while n < line.len:
    var c = line[n]
    inc n
    if escape:
      n = ?cp.consumeEscape(line, c, n)
      escape = false
    elif c == first:
      if not multiline:
        return ok(n)
      if n + 1 < line.len and line[n] == first and line[n + 1] == first:
        n += 2
        chaAssert cp.states.pop() in {tsMultiStringSimple, tsMultiStringDouble}
        return ok(n)
      cp.buf &= c
    elif first == '"' and c == '\\':
      escape = true
    else:
      cp.buf &= c
  if escape:
    return cp.err("invalid escape sequence \\ LF")
  if not multiline:
    return cp.err("unexpected end of line")
  if not start:
    cp.buf &= '\n'
  ok(n)

proc parseOption(cp: var ConfigParser): Opt[ConfigOption] =
  let section = cp.section
  var x = parseOption(cp.buf.toOpenArray())
  if x.isErr:
    # retry ambiguous names
    let full = if section != csNone:
      initStrM(section, '.', cp.buf)
    else:
      initStr(cp.buf.toOpenArray())
    x = parseOption(full.toOpenArray())
    if x.isErr:
      cp.warn(initStrM("unknown option ", camelToKebabCase(full)))
      return ok(coAddEntry) # dummy value
  let opt = x.get
  if opt.section != section and
      not (section == csSiteconf and opt in SiteconfOptions) and
      not (section == csNone and cp.laxnames):
    let kebab = camelToKebabCase(move(cp.buf).toStr())
    cp.warn(initStrM("unknown option ", section, '.', kebab, ", maybe try ",
      opt.section, '.', kebab, '?'))
    return ok(coAddEntry) # dummy value
  if section in {csSiteconf, csOmnirule}:
    if opt in cp.ruleOptionsSeen:
      let kebab = camelToKebabCase(move(cp.buf).toStr())
      return cp.err(initStrM("re-definition of option ", kebab))
    cp.ruleOptionsSeen.incl(opt)
  else:
    if opt in cp.optionsSeen:
      let kebab = camelToKebabCase(move(cp.buf).toStr())
      return cp.err(initStrM("re-definition of option ", section, '.', kebab))
    cp.optionsSeen.incl(opt)
  x

proc addRuleEntry(cp: var ConfigParser) =
  cp.entries.add(ConfigEntry(
    section: cp.section,
    opt: coAddEntry,
    t: cocStr,
    str: move(cp.buf).toStr()
  ))
  cp.entryStart = cp.line
  cp.ruleOptionsSeen.incl(coAddEntry)

proc checkRuleRegex(cp: var ConfigParser): Opt[void] =
  if coAddEntry in cp.ruleOptionsSeen:
    let intersection = {coUrl, coHost, coMatch} * cp.ruleOptionsSeen
    if intersection == {}:
      cp.line = cp.entryStart
      return cp.err(initStrM("missing match regex for ", cp.section))
    if intersection notin [{coUrl}, {coHost}, {coMatch}]:
      cp.line = cp.entryStart
      return cp.err(initStrM("too many match regexes for ", cp.section))
  ok()

proc parseKey(cp: var ConfigParser; single, tableArray: bool; line: Str;
    n: int): Opt[int] =
  var n = n
  var section = cp.section
  if section == csNone:
    n = ?cp.consumeKey(camel = false, line, n)
    section = strictParseEnum[ConfigSection](cp.buf.toOpenArray()).get(csNone)
    if section == csNone:
      if cp.buf == "include":
        cp.opt = coInclude
      elif cp.laxnames: # allow sectionless options from CLI
        cp.buf = initGrowbufSink(kebabToCamelCase(move(cp.buf).toStr()))
        cp.opt = ?cp.parseOption()
        section = cp.opt.section
      else:
        return cp.err(initStrM("unknown section ", cp.buf))
    cp.section = section
    if single or n >= line.len or line[n] != '.':
      if section in cp.sectionsSeen:
        cp.warn(initStrM("re-definition of section ", section))
      return ok(n)
    if not tableArray and section notin {csSiteconf, csOmnirule}:
      # Duplicate sections are invalid TOML for siteconf/omnirule too,
      # but the old parser accepted them.
      cp.sectionsSeen.incl(section)
    inc n
  case section
  of csSiteconf, csOmnirule:
    if coAddEntry notin cp.ruleOptionsSeen:
      n = ?cp.consumeKey(camel = false, line, n)
      let item = StrMapItem(s: initStr(cp.buf.toOpenArray()))
      if cp.keysSeen[section].hasKeyOrPut(item):
        return cp.err(initStrM("duplicate key ", section, '.', cp.buf))
      cp.addRuleEntry()
      if single or n >= line.len or line[n] != '.':
        return ok(n)
      inc n
  of csCmd:
    n = ?cp.consumeKey(camel = false, line, n)
    if not cp.buf.isCompatibleIdent():
      return cp.err(initStrM("invalid command name: ", cp.buf))
    if cp.key.len > 0:
      cp.key &= '.'
    cp.key &= cp.buf
    while n < line.len and line[n] == '.':
      inc n
      n = ?cp.consumeKey(camel = false, line, n)
      if not cp.buf.isCompatibleIdent():
        return cp.err(initStrM("invalid command name: ", cp.buf))
      cp.key.addM('.', cp.buf)
    let item = StrMapItem(s: initStr(cp.key.toOpenArray()))
    if cp.keysSeen[section].hasKeyOrPut(item):
      return cp.err("duplicate command")
    return ok(n)
  of csPage, csSelect, csLine:
    if cp.key.len > 0:
      return cp.err(initStrM("unexpected nested key for section ", section))
    n = ?cp.consumeKey(camel = false, line, n)
    var warnings: seq[Str]
    cp.key = initGrowbufSink(parseKeyComb(cp.buf.toOpenArray(), warnings))
    for warning in warnings:
      cp.warn(warning)
    let item = StrMapItem(s: initStr(cp.key.toOpenArray()))
    if cp.keysSeen[section].hasKeyOrPut(item):
      return cp.err("duplicate keybinding")
    return ok(n)
  else: discard
  if cp.opt == coAddEntry:
    n = ?cp.consumeKey(camel = true, line, n)
    cp.opt = ?cp.parseOption()
    if single or n >= line.len or line[n] != '.':
      return ok(n)
    inc n
  if cp.opt.optionType == cotHeaders:
    n = ?cp.consumeKey(camel = false, line, n)
    cp.key = move(cp.buf)
  ok(n)

proc parseConfigSection(cp: var ConfigParser; line: Str; n: int): Opt[void] =
  var n = n
  if n >= line.len:
    return cp.err("unexpected end of line")
  let c = line[n]
  let tableArray = c == '['
  if tableArray:
    inc n
  ?cp.checkRuleRegex()
  cp.buf.setLen(0)
  cp.key.setLen(0)
  cp.ruleOptionsSeen = {}
  cp.section = csNone
  cp.opt = coAddEntry
  n = ?cp.parseKey(single = false, tableArray, line, n)
  let section = cp.section
  if tableArray:
    if section notin {csSiteconf, csOmnirule}:
      return cp.err(initStrM("unexpected table array ", section,
        ", maybe try [", section, ']'))
    if coAddEntry in cp.ruleOptionsSeen:
      return cp.err(initStrM("unexpected name, maybe try [[", section, "]]"))
    cp.buf = initGrowbufM(cp.tableArrayCount[section])
    inc cp.tableArrayCount[section]
    cp.addRuleEntry()
  ?cp.expect(']', line, n)
  if tableArray:
    ?cp.expect(']', line, n)
  n = line.skipTomlBlanks(n)
  cp.expectEOL(line, n)

proc typeCheck(cp: var ConfigParser; t: TomlType): Opt[void] =
  let vt = cp.tt
  if vt != t:
    return cp.err(initStrM("invalid type (got ", vt, ", expected ", t, ')'))
  ok()

proc typeCheck(cp: var ConfigParser; t: set[TomlType]): Opt[void] =
  let vt = cp.tt
  if vt notin t:
    return cp.err(initStrM("invalid type (got ", vt, ", expected ", t.toStr(),
      ')'))
  ok()

proc parseCharset(cp: var ConfigParser; x: var Charset): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol})
  let s = move(cp.buf).toStr()
  let charset = getCharset(s)
  if charset == csUnknown and s != "auto":
    # auto represented as unknown
    var buf = initGrowbufM("unknown charset '", s,
      "', expected one of [\"auto\", ")
    for e in csUnknown.succ..Charset.high:
      buf.addM('"', e, "\", ")
    buf.setLen(buf.high)
    buf[^1] = ']'
    return cp.err(buf.toStr())
  x = charset
  ok()

proc parseBool(cp: var ConfigParser; x: var bool): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol})
  if cp.buf == "true":
    x = true
  elif cp.buf == "false":
    x = false
  else:
    return cp.err("true or false expected")
  ok()

proc parseBoolAuto(cp: var ConfigParser; x: var BoolAuto): Opt[void] =
  if cp.tt in {ttString, ttSymbol} and cp.buf == "auto":
    x = baAuto
  else:
    var b: bool
    ?cp.parseBool(b)
    x = BoolAuto(uint8(b) + 1)
  ok()

proc parseEnum[T: enum](cp: var ConfigParser; x: var T): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol})
  let e = strictParseEnum[T](cp.buf.toOpenArray())
  if e.isErr:
    var buf = initGrowbufM("invalid value '", cp.buf,
      "', expected one of [\"auto\", ")
    for e in T:
      buf.addM('"', e.toStr(), "\", ")
    buf.setLen(buf.high)
    buf[^1] = ']'
    return cp.err(buf.toStr())
  x = e.get
  ok()

proc parseColorModeAuto(cp: var ConfigParser; x: var ColorModeAuto): Opt[void] =
  if cp.tt in {ttString, ttSymbol} and cp.buf == "auto":
    x = ColorModeAuto(0)
  else:
    var y: ColorMode
    ?cp.parseEnum(y)
    x = ColorModeAuto(uint8(y) + 1)
  ok()

proc parseImageModeAuto(cp: var ConfigParser; x: var ImageModeAuto): Opt[void] =
  if cp.tt in {ttString, ttSymbol} and cp.buf == "auto":
    x = ImageModeAuto(0)
  else:
    var y: ImageMode
    ?cp.parseEnum(y)
    x = ImageModeAuto(uint8(y) + 1)
  ok()

proc parseRegexCase(cp: var ConfigParser; x: var RegexCase): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol})
  if cp.buf == "true":
    x = rcIgnore
  elif cp.buf == "false":
    x = rcStrict
  elif cp.buf == "auto":
    x = rcAuto
  else:
    return cp.err(initStrM("invalid value '", cp.buf, "'"))
  ok()

proc parseSet[T: enum](cp: var ConfigParser; x: var set[T]): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol, ttArray})
  if cp.tt in {ttString, ttSymbol}:
    var e: T
    ?cp.parseEnum(e)
    x = {e}
    return ok()
  cp.tt = ttSymbol
  var tmp: set[T] = {}
  for s in cp.arr.mitems:
    cp.buf = initGrowbufSink(move(s))
    var e: T
    ?cp.parseEnum(e)
    tmp.incl(e)
  x = tmp
  ok()

proc parseInt32(cp: var ConfigParser; x: var int32): Opt[void] =
  ?cp.typeCheck(ttInteger)
  x = cp.ival
  ok()

proc parseInt32Auto(cp: var ConfigParser; x: var int32): Opt[void] =
  if cp.tt in {ttString, ttSymbol} and cp.buf == "auto":
    x = 0'i32
  else:
    ?cp.typeCheck(ttInteger)
    if cp.ival <= 0:
      return cp.err("positive value expected")
    x = cp.ival
  ok()

proc parseFormatModeAuto(cp: var ConfigParser; x: var FormatModeAuto):
    Opt[void] =
  if cp.tt in {ttString, ttSymbol} and cp.buf == "auto":
    x = FormatModeAuto(0'u32)
  else:
    var y: FormatMode
    ?cp.parseSet(y)
    x = FormatModeAuto(cast[uint32](y) + 1)
  ok()

proc parseCSSColor(cp: var ConfigParser; x: var CSSColor): Opt[void] =
  ?cp.typeCheck(ttString)
  let s = move(cp.buf).toStr()
  var ctx = initCSSParser(s)
  let c = ctx.parseColor(dummyAttrs)
  if c.isErr or ctx.has() or c.get.t == cctCurrent:
    return cp.err(initStrM("invalid color '", s, "'"))
  x = c.get
  ok()

proc parseRGBColorAuto(cp: var ConfigParser; x: var RGBColorAuto): Opt[void] =
  ?cp.typeCheck(ttString)
  if cp.buf == "auto":
    x = RGBColorAuto(0)
  else:
    let s = move(cp.buf).toStr()
    let c = parseLegacyColor(s)
    if c.isErr:
      return cp.err(initStrM("invalid color '", s, "'"))
    x = RGBColorAuto(uint64(c.get) + 1)
  ok()

proc parseString(cp: var ConfigParser; x: var Str): Opt[void] =
  ?cp.typeCheck(ttString)
  x = move(cp.buf).toStr()
  ok()

proc parseStylesheet(cp: var ConfigParser; x: var Str): Opt[void] =
  ?cp.typeCheck(ttString)
  let s = move(cp.buf).toStr()
  var y = initGrowbuf()
  var parser = initCSSParser(s)
  var j = 0
  for it in parser.consumeImports():
    var parser2 = initCSSParserSink(it.prelude)
    if parser2.skipBlanksCheckHas().isErr:
      break
    let tok = parser2.consume()
    if parser2.skipBlanksCheckDone().isErr:
      break
    if tok.t != cttString:
      return cp.err("wrong CSS import (unexpected token)")
    let path = ChaPath(tok.s).unquote(cp.config.dir)
    if path.isErr:
      return cp.err(initStrM("wrong CSS import (", tok.s,
        " is not a valid path)"))
    let ps = newPosixStream(path.get.toCString())
    if ps == nil:
      return cp.err(initStrM("wrong CSS import (file ", tok.s, " not found)"))
    y &= ps.readAll()
    j = parser.i
  y &= s.substr(j)
  x = y.toStr()
  ok()

proc parsePath(cp: var ConfigParser; x: var Str): Opt[void] =
  ?cp.typeCheck(ttString)
  var y = ChaPath(move(cp.buf).toStr()).unquote(cp.config.dir)
  if y.isErr:
    return cp.err(y.error)
  x = move(y.get)
  ok()

proc parseCodepointSet(cp: var ConfigParser; x: var Str): Opt[void] =
  ?cp.typeCheck(ttString)
  var seen = newSeqOfCap[uint32](32)
  var bad = -1'i64
  var sorted = true
  let s = move(cp.buf).toStr()
  for u in s.points:
    if seen.len > 0:
      let prev = seen[^1]
      sorted = sorted and prev < u
      if prev == u:
        bad = int64(u)
        break
    seen.add(u)
    if seen.len > int(cint.high):
      return cp.err("too many values")
  if not sorted:
    seen.sort()
    for i in 1 ..< seen.len:
      if seen[i] == seen[i - 1]:
        bad = int64(seen[i])
        break
  if bad >= 0:
    return cp.err(initStrM("duplicate codepoint '", uint32(bad).toUTF8(), "'"))
  x = s
  ok()

proc parseCharsetSeq(cp: var ConfigParser; x: var seq[Charset]): Opt[void] =
  ?cp.typeCheck({ttString, ttSymbol, ttArray})
  if cp.tt in {ttString, ttSymbol}:
    var charset: Charset
    ?cp.parseCharset(charset)
    x = @[charset]
  else:
    x = @[]
    cp.tt = ttSymbol
    for it in cp.arr.mitems:
      cp.buf = initGrowbufSink(move(it))
      var charset: Charset
      ?cp.parseCharset(charset)
      x.add(charset)
  ok()

proc parsePathSeq(cp: var ConfigParser; x: var seq[Str]): Opt[void] =
  ?cp.typeCheck({ttString, ttArray})
  if cp.tt == ttString:
    var s: Str
    ?cp.parsePath(s)
    x = @[move(s)]
  else:
    x = @[]
    for it in cp.arr:
      var y = ChaPath(it).unquote(cp.config.dir)
      if y.isErr:
        return cp.err(y.error)
      x.add(y.get)
  ok()

proc parseHeaders(cp: var ConfigParser; x: var ConfigHeadersInit): Opt[void] =
  if x == nil:
    x = ConfigHeadersInit()
  if cp.tt == ttTable:
    x.clear = true
  else:
    ?cp.typeCheck(ttString)
    x.s.add((initStr(cp.key.toOpenArray()).asByteString,
      move(cp.buf).toStr().asByteString))
  ok()

proc parseURL(cp: var ConfigParser; x: var URL): Opt[void] =
  ?cp.typeCheck(ttString)
  if cp.buf == "":
    x = URL(nil)
  else:
    x = parseURL0(cp.buf.toOpenArray())
    if x == nil:
      return cp.err(initStrM("invalid URL ", cp.buf))
  ok()

proc parseRegex(cp: var ConfigParser; x: var Regex): Opt[void] =
  ?cp.typeCheck(ttString)
  var y = compileMatchRegex(move(cp.buf).toStr())
  if y.isErr:
    return cp.err(initStrM("invalid regex (", y.error, ')'))
  x = move(y.get)
  ok()

proc parseFunction(cp: var ConfigParser; x: var JSCallback): Opt[void] =
  ?cp.typeCheck(ttString)
  let fun = cp.ctx.eval(move(cp.buf).toStr(), "<config>", JS_EVAL_TYPE_GLOBAL)
  if JS_IsException(fun.vc):
    return cp.err(cp.ctx.getExceptionMsg())
  if cp.ctx.fromJSFree(fun, x).isErr:
    return cp.err("not a function")
  ok()

proc saveKeyState(cp: var ConfigParser) =
  # state to be restored after the current option is flushed
  cp.beforeKey = BeforeKey(
    keyLen: cp.key.len,
    section: cp.section,
    opt: cp.opt,
    addEntrySeen: coAddEntry in cp.ruleOptionsSeen
  )

proc restoreKeyState(cp: var ConfigParser; beforeKey: BeforeKey): Opt[void] =
  cp.section = beforeKey.section
  cp.opt = beforeKey.opt
  if not beforeKey.addEntrySeen:
    ?cp.checkRuleRegex()
    cp.ruleOptionsSeen.excl(coAddEntry)
  cp.key.setLen(beforeKey.keyLen)
  ok()

proc parseKVPair(cp: var ConfigParser; single: bool; line: Str; n: var int):
    Opt[void] =
  let nstates = cp.states.len
  cp.saveKeyState()
  n = ?cp.parseKey(single, tableArray = false, line, n)
  ?cp.expect('=', line, n)
  n = line.skipTomlBlanks(n)
  ?cp.consumeValue(line, n)
  n = line.skipTomlBlanks(n)
  # if nesting increased (e.g. array), we defer flushing the option until
  # the line that decreases it.
  if nstates != cp.states.len:
    return ok()
  cp.parseConfigValue()

proc consumeArray(cp: var ConfigParser; line: Str; n: var int): Opt[void] =
  let nstates = cp.states.len
  while true:
    n = line.skipTomlBlanks(n)
    if n >= line.len:
      break
    let c = line[n]
    if c == ']':
      inc n
      cp.states.setLen(cp.states.high)
      cp.tt = ttArray
      break
    if c == '#':
      break
    if not cp.commaSeen:
      ?cp.expect(',', line, n)
      n = line.skipTomlBlanks(n)
      cp.commaSeen = true
    if n >= line.len or line[n] == '#':
      break
    ?cp.consumeValue(line, n)
    cp.commaSeen = false
    if nstates != cp.states.len:
      return cp.err("unexpected nested array")
    ?cp.typeCheck({ttString, ttSymbol})
    cp.arr.add(move(cp.buf).toStr())
  ok()

proc consumeTable(cp: var ConfigParser; line: Str; n: var int): Opt[void] =
  let nstates = cp.states.len
  while true:
    n = line.skipTomlBlanks(n)
    if n >= line.len:
      break
    let c = line[n]
    if c == '}':
      inc n
      cp.states.setLen(cp.states.high)
      cp.tt = ttTable
      ?cp.restoreKeyState(cp.beforeTable.pop())
      cp.saveKeyState()
      cp.commaSeen = false
      break
    if c == '#':
      break
    if not cp.commaSeen:
      ?cp.expect(',', line, n)
      n = line.skipTomlBlanks(n)
      cp.commaSeen = true
    if n >= line.len or line[n] == '#':
      break
    ?cp.parseKVPair(single = true, line, n)
    if nstates == cp.states.len:
      cp.commaSeen = false
  ok()

proc consumeValue(cp: var ConfigParser; line: Str; n: var int): Opt[void] =
  if n >= line.len:
    return cp.err("value expected")
  let c = line[n]
  case c
  of '[':
    cp.commaSeen = true
    inc n
    cp.states.add(tsArray)
    cp.arr.setLen(0)
    return cp.consumeArray(line, n)
  of '{':
    cp.commaSeen = true
    inc n
    cp.states.add(tsTable)
    cp.beforeTable.add(cp.beforeKey)
    if cp.opt == coAddEntry and coAddEntry notin cp.ruleOptionsSeen and
        cp.section in {csSiteconf, csOmnirule}:
      # Note: the old parser could clear all objects, but this seems like
      # a fairly useless feature.
      cp.entries.add(ConfigEntry(section: cp.section, t: cocClear))
    return cp.consumeTable(line, n)
  of '+', '-', AsciiDigit:
    cp.tt = ttInteger
    let val = atod(line.toCStringConst(), n, 0, JS_ATOD_INT_ONLY or
      JS_ATOD_ACCEPT_UNDERSCORES)
    if classify(val) in {fcInf, fcNegInf, fcNan}:
      return cp.err("invalid number")
    let ival = int64(val)
    if ival notin int64(int32.low)..int64(int32.high):
      return cp.err("number out of bounds")
    cp.ival = int32(ival)
  of AsciiAlpha:
    cp.buf.setLen(0)
    n = ?cp.consumeBare(camel = false, cp.laxnames, line, n)
    if cp.laxnames:
      # in option parsing mode, we treat all symbols as strings
      cp.tt = ttString
    else:
      cp.tt = ttSymbol
  of '"', '\'':
    cp.tt = ttString
    n = ?cp.consumeString(line, c, n + 1)
  else:
    return cp.err(initStrM("unexpected character in value: `", c, '\''))
  ok()

proc addBit(cp: var ConfigParser): var ConfigOptionBit =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocBit))
  cp.entries[^1].bit

proc addHWord(cp: var ConfigParser): var ConfigOptionHWord =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocHWord))
  cp.entries[^1].hword

proc addWord(cp: var ConfigParser): var ConfigOptionWord =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocWord))
  cp.entries[^1].word

proc addStr(cp: var ConfigParser): var Str =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocStr))
  cp.entries[^1].str

proc addCharsetSeq(cp: var ConfigParser): var seq[Charset] =
  cp.entries.add(ConfigEntry(
    section: cp.section,
    opt: cp.opt,
    t: cocCharsetSeq
  ))
  cp.entries[^1].charsetSeq

proc addStrSeq(cp: var ConfigParser): var seq[Str] =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocStrSeq))
  cp.entries[^1].strSeq

proc addHeaders(cp: var ConfigParser): var ConfigHeadersInit =
  if cp.entries.len == 0 or cp.entries[^1].opt != cp.opt:
    cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocHeaders))
  cp.entries[^1].headers

proc addURL(cp: var ConfigParser): var URL =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocURL))
  cp.entries[^1].url

proc addRegex(cp: var ConfigParser): var Regex =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocRegex))
  cp.entries[^1].regex

proc addFunction(cp: var ConfigParser): var JSCallback =
  cp.entries.add(ConfigEntry(section: cp.section, opt: cp.opt, t: cocFunction))
  cp.entries[^1].fun

proc addCmdInit(cp: var ConfigParser): var seq[CommandPair] =
  if cp.entries.len == 0 or cp.entries[^1].t != cocCmdInit:
    cp.entries.add(ConfigEntry(
      section: cp.section,
      opt: cp.opt,
      t: cocCmdInit
    ))
  cp.entries[^1].cmdInit

proc parseConfigValue1(cp: var ConfigParser): Opt[void] =
  let ot = optionType(cp.opt)
  return case ot
  of cotBool: cp.parseBool(cp.addBit().bool)
  of cotBoolAuto: cp.parseBoolAuto(cp.addBit().boolAuto)
  of cotCharset: cp.parseCharset(cp.addBit().charset)
  of cotColorModeAuto: cp.parseColorModeAuto(cp.addBit().colorModeAuto)
  of cotCookieMode: cp.parseEnum(cp.addBit().cookieMode)
  of cotFormatMode: cp.parseSet(cp.addBit().formatMode)
  of cotHeadlessMode: cp.parseEnum(cp.addBit().headlessMode)
  of cotImageModeAuto: cp.parseImageModeAuto(cp.addBit().imageModeAuto)
  of cotMetaRefresh: cp.parseEnum(cp.addBit().metaRefresh)
  of cotRegexCase: cp.parseRegexCase(cp.addBit().regexCase)
  of cotScriptingMode: cp.parseEnum(cp.addBit().scriptingMode)
  of cotInt32: cp.parseInt32(cp.addHWord().int32)
  of cotInt32Auto: cp.parseInt32Auto(cp.addHWord().int32)
  of cotFormatModeAuto: cp.parseFormatModeAuto(cp.addHWord().formatModeAuto)
  of cotCSSColor: cp.parseCSSColor(cp.addWord().cssColor)
  of cotRGBColorAuto: cp.parseRGBColorAuto(cp.addWord().rgbColorAuto)
  of cotString: cp.parseString(cp.addStr())
  of cotStylesheet: cp.parseStylesheet(cp.addStr())
  of cotPath: cp.parsePath(cp.addStr())
  of cotCodepointSet: cp.parseCodepointSet(cp.addStr())
  of cotCharsetSeq: cp.parseCharsetSeq(cp.addCharsetSeq())
  of cotPathSeq: cp.parsePathSeq(cp.addStrSeq())
  of cotHeaders: cp.parseHeaders(cp.addHeaders())
  of cotURL: cp.parseURL(cp.addURL())
  of cotRegex: cp.parseRegex(cp.addRegex())
  of cotFunction: cp.parseFunction(cp.addFunction())

proc parseConfigValue(cp: var ConfigParser): Opt[void] =
  let section = cp.section
  case section
  of csCmd:
    ?cp.typeCheck(ttString)
    let dotIdx = cp.key.find('.')
    if dotIdx == -1:
      cp.warn(initStrM("please move cmd.", cp.key,
        " to your own namespace (e.g. [cmd.me]) to avoid name clashes"))
    elif cp.key.toOpenArray().startsWith("pager.") or
        cp.key.toOpenArray().startsWith("buffer."):
      cp.warn(initStrM("the namespace ",
        initStr(cp.key.toOpenArray()).until('.'), " is deprecated"))
    elif AsciiUpperAlpha in cp.key.toOpenArray(0, dotIdx):
      cp.warn(str("the first component of namespaces must be lower-case"))
    let ctx = cp.ctx
    let s = move(cp.buf).toStr()
    let fun = if s.len > 0:
      let fileName = initStrM('<', cp.key, '>')
      let val = ctx.eval(s, fileName.toCString(), JS_EVAL_TYPE_GLOBAL)
      if JS_IsException(val.vc):
        return cp.err(ctx.getExceptionMsg())
      var x: JSCallback
      if ctx.fromJSFree(val, x).isErr:
        return cp.err("not a function")
      move(x)
    else:
      JSCallback(nil)
    cp.addCmdInit().add((initStr(cp.key.toOpenArray()), fun))
  of csPage, csSelect, csLine:
    ?cp.typeCheck(ttString)
    let ctx = cp.ctx
    let val = ctx.evalCmdDecl(move(cp.buf).toStr())
    if JS_IsException(val.vc):
      return cp.err(ctx.getExceptionMsg())
    #TODO this won't fly for dynamic reloading
    let map = cp.config.actionMap[section]
    map.addAction(initStr(cp.key.toOpenArray()), val)
  elif cp.opt != coAddEntry: # add entry here means "not found"
    ?cp.parseConfigValue1()
  # reset to state before this key
  cp.restoreKeyState(cp.beforeKey)

proc applyEntry(ctx: JSContext; config: Config; entry: var ConfigEntry) =
  let section = entry.section
  let opt = entry.opt
  if section in {csSiteconf, csOmnirule}:
    if entry.t == cocStr and opt == coAddEntry:
      let rule = ConfigRule(s: move(entry.str))
      config.lists[section].put(rule)
    else:
      let rule = config.lists[section].tail
      case entry.t
      of cocRegex:
        if opt == coHost: # smUrl is the default
          rule.matchType = smHost
        rule.regex.bytecode = move(entry.regex.bytecode)
      of cocFunction:
        rule.fun = move(entry.fun)
      of cocClear: config.lists[section].clear(JS_GetRuntime(ctx))
      else:
        chaAssert opt in SiteconfOptions
        rule.entries.add(entry)
  elif section == csCmd:
    chaAssert entry.t == cocCmdInit
    if config.cmdInit.len == 0:
      config.cmdInit = move(entry.cmdInit)
    else:
      config.cmdInit.add(entry.cmdInit)
  else:
    case entry.t
    of cocBit: config.bits[opt] = entry.bit
    of cocHWord: config.hwords[opt] = entry.hword
    of cocWord: config.words[opt] = entry.word
    of cocStr: config.strs[opt] = move(entry.str)
    of cocStrSeq: config.strSeqs[opt] = move(entry.strSeq)
    of cocCharsetSeq: config.documentCharset = move(entry.charsetSeq)
    of cocHeaders:
      let init = entry.headers
      if init.clear:
        config.defaultHeaders = ctx.newHeaders(hgRequest, init.s)
      else:
        for it in init.s:
          config.defaultHeaders[it.name] = it.value
    of cocURL: config.proxy = move(entry.url)
    of cocClear, cocRegex, cocFunction, cocCmdInit: chaAssert false

proc applyEntries(ctx: JSContext; config: Config;
    entries: var seq[ConfigEntry]) =
  for entry in entries.mitems:
    ctx.applyEntry(config, entry)

proc parseConfigRegular(cp: var ConfigParser; line: Str): Opt[void] =
  var n = line.skipTomlBlanks(0)
  if n >= line.len:
    return ok()
  case (let c = line[n]; c)
  of '#': return ok()
  of '[':
    inc n
    return cp.parseConfigSection(line, n)
  of '"', '\'', ValidBare:
    ?cp.parseKVPair(single = false, line, n)
    return cp.expectEOL(line, n)
  else:
    return cp.err(initStrM("unexpected character `", c, "'"))

proc parseConfigLine(cp: var ConfigParser; line: Str): Opt[void] =
  if cp.states.len == 0:
    return cp.parseConfigRegular(line)
  var n = 0
  while cp.states.len > 0 and n < line.len and line[n] != '#':
    let nstates = cp.states.len
    case cp.states[^1]
    of tsTable: ?cp.consumeTable(line, n)
    of tsArray: ?cp.consumeArray(line, n)
    of tsMultiStringSimple: n = ?cp.consumeString(line, '\'', n)
    of tsMultiStringDouble: n = ?cp.consumeString(line, '"', n)
    if nstates > cp.states.len:
      ?cp.parseConfigValue()
    n = line.skipTomlBlanks(n)
  cp.expectEOL(line, n)

proc initConfigParser(config: Config; dir: Str; ctx: JSContext; name: Str;
    laxnames: bool): ConfigParser =
  ConfigParser(
    config: config,
    dir: dir,
    ctx: ctx,
    filename: dir / name,
    line: 1,
    laxnames: laxnames,
    sectionsSeen: {},
    opt: coAddEntry
  )

proc parseConfigEOF(cp: var ConfigParser): Opt[void] =
  if cp.states.len > 0:
    return cp.err(initStrM("unclosed ", cp.states[^1].toStr()))
  cp.checkRuleRegex()

proc parseFile(cp: var ConfigParser; file: AChaFile): Opt[void] =
  var line: Growbuf
  while ?file.readLine(line):
    ?cp.parseConfigLine(move(line).toStr())
    inc cp.line
  cp.parseConfigEOF()

proc cleanup(cp: var ConfigParser) =
  if cp.error == "":
    cp.error = str("failed to read config")

proc parseConfig*(config: Config; dir: Str; file: AChaFile;
    warnings: var seq[Str]; ctx: JSContext; name: Str; laxnames = false):
    Err[Str] =
  var cp = initConfigParser(config, dir, ctx, name, laxnames)
  if cp.parseFile(file).isErr:
    cp.cleanup()
    return err(move(cp.error))
  ctx.applyEntries(config, cp.entries)
  #TODO warn about recursive includes
  # or just remove include
  var includes = move(config{"include"})
  for s in includes:
    var x = chafile.afopen(s, "r")
    if x.isErr:
      return err(initStrM("include file not found: ", s))
    let f = move(x.get)
    ?config.parseConfig(dir, f, warnings, ctx, s.afterLast('/'))
  warnings.add(cp.warnings)
  ok()

proc parseConfig*(config: Config; dir, buf: Str; warnings: var seq[Str];
    ctx: JSContext; name: Str; laxnames = false): Err[Str] =
  var cp = initConfigParser(config, dir, ctx, name, laxnames)
  for line in buf.split('\n'):
    if cp.parseConfigLine(line).isErr:
      return err(move(cp.error))
    inc cp.line
  if cp.parseConfigEOF().isErr:
    return err(move(cp.error))
  ctx.applyEntries(config, cp.entries)
  warnings.add(cp.warnings)
  ok()

proc openConfig*(dir, dataDir: var Str; override: Str; warnings: var seq[Str]):
    Opt[AChaFile] =
  if override.len > 0:
    if override[0] == '/':
      dir = parentDir(override)
      dataDir = dir
      return chafile.afopen(override, "r")
    let path = chaos.getcwd() / override
    dir = parentDir(path)
    dataDir = dir
    return chafile.afopen(path, "r")
  dir = getEnvEmpty("CHA_DIR")
  if dir != "":
    # mainly just to behave sanely in nested invocations
    dataDir = getEnvEmpty("CHA_DATA_DIR", dir)
    return chafile.afopen(dir / str("config.toml"), "r")
  dir = getEnvEmpty("XDG_CONFIG_HOME")
  var xdg: Str
  if dir != "":
    dir = dir / str("chawan")
    xdg = dir
  else:
    xdg = str("~/.config/chawan")
    dir = expandPath(xdg)
  let hasXdg = dirExists(dir)
  if hasXdg and
      (let fs = chafile.afopen(dir / str("config.toml"), "r"); fs.isOk):
    let s = getEnvEmpty("XDG_DATA_HOME")
    if s != "":
      dataDir = s / str("chawan")
    else:
      dataDir = expandPath(str("~/.local/share/chawan"))
    if dirExists(expandPath(str("~/.chawan"))):
      warnings.add(initStrM("found both ~/.chawan and ", xdg, ", but only ",
        xdg, " will be used"))
    return fs
  dir = expandPath(str("~/.chawan"))
  dataDir = dir
  let fs = chafile.afopen(dir / str("config.toml"), "r")
  if fs.isOk and hasXdg:
    warnings.add(initStrM("found both ~/.chawan and ", xdg,
      ", but only ~/.chawan will be used"))
  fs

const PageCommands = """
y u copyCursorLink
y I copyCursorImage
h cursorLeft
j cursorDown
k cursorUp
l cursorRight
Left cursorLeft
Down cursorDown
Up cursorUp
Right cursorRight
C-n cursorDown
C-p cursorUp
0 cursorLineBegin
Home cursorLineBegin
^ cursorLineTextStart
$ cursorLineEnd
End cursorLineEnd
b cursorViWordBegin
e cursorViWordEnd
w cursorNextViWord
B cursorBigWordBegin
E cursorBigWordEnd
W cursorNextBigWord
[ cursorPrevLink
] cursorNextLink
{ cursorPrevParagraph
} cursorNextParagraph
H cursorTop
M cursorMiddle
L cursorBottom
g 0 cursorLeftEdge
g c cursorMiddleColumn
g $ cursorRightEdge
C-d halfPageDown
C-u halfPageUp
C-f pageDown
C-b pageUp
PageDown pageDown
PageUp pageUp
z H pageLeft
z L pageRight
< pageLeft
> pageRight
C-e scrollDown
C-y scrollUp
J scrollDown
K scrollUp
s e editScreen
s E editSource
s RET saveLink
s LF saveLink
s s saveScreen
s S saveSource
s b openBufferMenu
s c openStyleMenu
m mark
` gotoMark
' gotoMarkY
z h scrollLeft
z l scrollRight
- scrollLeft
+ scrollRight
RET click
LF click
c rightClick
C toggleMenu
I viewImage
s I saveImage
M-i toggleImages
M-j toggleScripting
M-k toggleCookie
: markURL
r redraw
R reshape
C-c cancel
g g gotoLineOrStart
G gotoLineOrEnd
| gotoColumnOrBegin
z . centerLineBegin
z RET raisePageBegin
z LF raisePageBegin
z - lowerPageBegin
z z centerLine
z t raisePage
z b lowerPage
z + nextPageBegin
z ^ previousPageBegin
y copySelection
v cursorToggleSelection
V cursorToggleSelectionLine
C-v cursorToggleSelectionBlock
q quit
C-z suspend
C-l load
M-l loadCursor
C-k webSearch
M-a addBookmark
M-b openBookmarks
C-h openHistory
M-u dupeBuffer
U reloadBuffer
C-g lineInfo
\ toggleSource
D discardBuffer
d , discardBufferPrev
d . discardBufferNext
M-d discardTree
, prevBuffer
. nextBuffer
M-c enterCommand
/ isearchForward
? isearchBackward
n searchNext
N searchPrev
u peekCursor
s u showFullAlert
C-w toggleWrap
M-y copyURL
M-p gotoClipboardURL
f toggleLinkHints
C-a cursorSearchWordForward
* cursorSearchWordForward
# cursorSearchWordBackward
"""

const LineCommands = """
RET line.submit
LF line.submit
C-h line.backspace
C-? line.backspace
C-d line.delete
Delete line.delete
C-c line.copyOrCancel
M-w line.copySelection
C-g line.cancel
M-b line.prevWord
M-f line.nextWord
C-b line.backward
C-f line.forward
C-u line.clear
C-x C-? line.clear
C-x C-e line.openEditor
C-_ line.clear
M-k line.clear
C-k line.kill
C-w line.clearWord
M-C-h line.clearWord
M-C-? line.clearWord
M-d line.killWord
C-Delete line.killWord
C-a line.begin
Home line.begin
C-e line.end
End line.end
C-v line.escape
C-p line.prevHist
C-n line.nextHist
M-c toggleCommandMode
Down line.nextHist
Up line.prevHist
Right line.forward
Left line.backward
C-Left line.prevWord
C-Right line.nextWord
C-@ line.toggleSelection
"""

const SelectCommands = """
RET select.click
LF select.click
Right select.click
l select.click
C-h select.cancel
C-? select.cancel
C-c select.cancel
C-g select.cancel
c select.cancel
C select.cancel
Left select.cancel
h select.cancel
C-d select.halfPageDown
C-u select.halfPageUp
C-f select.pageDown
C-b select.pageUp
Up select.cursorUp
k select.cursorUp
C-p select.cursorUp
[ select.cursorUp
Down select.cursorDown
j select.cursorDown
C-n select.cursorDown
] select.cursorDown
C-y select.scrollUp
K select.scrollUp
C-e select.scrollDown
J select.scrollDown
G select.gotoLineOrEnd
g g select.gotoLineOrStart
H select.cursorTop
M select.cursorMiddle
L select.cursorBottom
/ select.searchForward
? select.searchBackward
n select.searchNext
N select.searchPrev
M-c enterCommand
C-l load
C-k webSearch
"""

# boolean options that initialize to true
const ConfigInitTrue = [
  coConsoleBuffer, coWrap, coShowDownloadPanel, coViNumericPrefix,
  coHighlightMarks, coShowCursorPosition, coShowHoverLink, coStyling,
  coHistory, coAskDownloadDir
]

const ConfigInitInt32 = {
  coHistorySize: 100'i32,
  coMaxRedirect: 10'i32,
  coMaxNetConnections: 12'i32,
  coWheelScroll: 5'i32,
  coSideWheelScroll: 5'i32,
  coMinimumContrast: 100'i32,
  coColumns: 80'i32,
  coLines: 24'i32,
  coPixelsPerColumn: 9'i32,
  coPixelsPerLine: 18'i32
}

const ConfigInitStr = {
  coVisualHome: str("about:chawan"),
  coEditor: str("${VISUAL:-${EDITOR:-vi}}"),
  coCopyCmd: str("xsel -bi"),
  coPasteCmd: str("xsel -bo"),
  coPrependScheme: str("https://"),
  coLinkHintChars: str("abcdefghijklmnoprstuvxyz"),
}

const ConfigInitPath = {
  coAutoBrowsecap: str("browsecap"),
  coAutoMailcap: str("mailcap"),
  coBookmark: str("$CHA_DATA_DIR/bookmark.md"),
  coHistoryFile: str("$CHA_DATA_DIR/history.uri"),
  coTmpdir: str("${TMPDIR:-/tmp}/cha-tmp-$LOGNAME"),
  coCookieFile: str("$CHA_DATA_DIR/cookies.txt"),
  coDownloadDir: str("${TMPDIR:-/tmp}/"),
  coMenuFile: str("$CHA_DIR/menu.js")
}

const ConfigInitPathSeq = {
  coMailcap: @[
    str("~/.mailcap"), str("/etc/mailcap"), str("/usr/etc/mailcap"),
    str("/usr/local/etc/mailcap")
  ],
  coMimeTypes: @[
    str("~/.mime.types"), str("/etc/mime.types"), str("/usr/etc/mime.types"),
    str("/usr/local/etc/mime.types")
  ],
  coUrimethodmap: @[
    str("urimethodmap"), str("~/.urimethodmap"), str("/etc/urimethodmap")
  ],
  coCgiDir: @[str("cgi-bin"), str("$CHA_LIBEXEC_DIR/cgi-bin")],
}

const ConfigInitOmnirule = [
  (str("ddg"), str("^ddg:"),
    str("https://lite.duckduckgo.com/lite/?kp=-1&kd=-1&q=")),
  (str("br"), str("^br:"), str("https://search.brave.com/search?q=")),
  (str("wk"), str("^wk:"),
    str("https://en.wikipedia.org/wiki/Special:Search?search=")),
  (str("wd"), str("^wd:"),
    str("https://en.wiktionary.org/w/index.php?title=Special:Search&search=")),
  (str("ms"), str("^ms:"),
    str("https://old-search.marginalia.nu/search?query=")),
]

proc omniRewriteCallback(ctx: JSContext; this: JSValueConst; argc: cint;
    argv: JSValueConstArray; magic: cint): JSValue {.cdecl.} =
  var s: Str
  ?ctx.fromJS(argv[0], s)
  ctx.toJS(initStrM(ConfigInitOmnirule[magic][2], s.after(':')))

var configSectionCID {.global.}: JSClassID

proc getConfigOption(ctx: JSContext; this: JSValueConst; magic: cint): JSValue
    {.cdecl.} =
  let config = cast[ptr ConfigObj](JS_GetOpaque2(ctx, this, configSectionCID))
  if config == nil:
    return JS_EXCEPTION
  let opt = cast[ConfigOption](magic)
  case opt.optionType
  of cotBool: return ctx.toJS(config.bits[opt].bool)
  of cotBoolAuto: return ctx.toJS(config.bits[opt].boolAuto)
  of cotCharset: return ctx.toJS(config.bits[opt].charset)
  of cotColorModeAuto: return ctx.toJS(config.bits[opt].colorModeAuto)
  of cotCookieMode: return ctx.toJS(config.bits[opt].cookieMode)
  of cotFormatMode: return ctx.toJS(config.bits[opt].formatMode)
  of cotHeadlessMode: return ctx.toJS(config.bits[opt].headlessMode)
  of cotImageModeAuto: return ctx.toJS(config.bits[opt].imageModeAuto)
  of cotMetaRefresh: return ctx.toJS(config.bits[opt].metaRefresh)
  of cotRegexCase: return ctx.toJS(config.bits[opt].regexCase)
  of cotScriptingMode: return ctx.toJS(config.bits[opt].scriptingMode)
  of cotInt32: return ctx.toJS(config.hwords[opt].int32)
  of cotInt32Auto:
    let i = config.hwords[opt].int32
    if i <= 0:
      return JS_NULL
    return ctx.toJS(i)
  of cotFormatModeAuto: return ctx.toJS(config.hwords[opt].formatModeAuto)
  of cotCSSColor: return ctx.toJS(config.words[opt].cssColor)
  of cotRGBColorAuto: return ctx.toJS(config.words[opt].rgbColorAuto)
  of cotString, cotStylesheet, cotPath, cotCodepointSet:
    return ctx.toJS(config.strs[opt])
  of cotCharsetSeq: return ctx.toJS(config.documentCharset)
  of cotPathSeq: return ctx.toJS(config.strSeqs[opt])
  of cotHeaders: return ctx.toJS(config.defaultHeaders)
  of cotURL: return ctx.toJS(config.proxy)
  of cotRegex, cotFunction: return JS_NULL

proc setConfigOption(ctx: JSContext; this, val: JSValueConst; magic: cint):
    JSValue {.cdecl.} =
  let config = cast[ptr ConfigObj](JS_GetOpaque2(ctx, this, configSectionCID))
  if config == nil:
    return JS_EXCEPTION
  let opt = cast[ConfigOption](magic)
  let res = case opt.optionType
  of cotBool: ctx.fromJS(val, config.bits[opt].bool)
  of cotBoolAuto: ctx.fromJS(val, config.bits[opt].boolAuto)
  of cotCharset: ctx.fromJS(val, config.bits[opt].charset)
  of cotColorModeAuto: ctx.fromJS(val, config.bits[opt].colorModeAuto)
  of cotCookieMode: ctx.fromJS(val, config.bits[opt].cookieMode)
  of cotFormatMode: ctx.fromJS(val, config.bits[opt].formatMode)
  of cotHeadlessMode: ctx.fromJS(val, config.bits[opt].headlessMode)
  of cotImageModeAuto: ctx.fromJS(val, config.bits[opt].imageModeAuto)
  of cotMetaRefresh: ctx.fromJS(val, config.bits[opt].metaRefresh)
  of cotRegexCase: ctx.fromJS(val, config.bits[opt].regexCase)
  of cotScriptingMode: ctx.fromJS(val, config.bits[opt].scriptingMode)
  of cotInt32: ctx.fromJS(val, config.hwords[opt].int32)
  of cotInt32Auto:
    if JS_IsNull(val):
      config.hwords[opt].int32 = 0
      fjOk
    else:
      ctx.fromJS(val, config.hwords[opt].int32)
  of cotFormatModeAuto: ctx.fromJS(val, config.hwords[opt].formatModeAuto)
  of cotCSSColor: ctx.fromJS(val, config.words[opt].cssColor)
  of cotRGBColorAuto: ctx.fromJS(val, config.words[opt].rgbColorAuto)
  of cotString, cotStylesheet, cotPath, cotCodepointSet:
    ctx.fromJS(val, config.strs[opt])
  of cotCharsetSeq: ctx.fromJS(val, config.documentCharset)
  of cotPathSeq: ctx.fromJS(val, config.strSeqs[opt])
  of cotHeaders: ctx.fromJS(val, config.defaultHeaders)
  of cotURL: ctx.fromJS(val, config.proxy)
  of cotRegex, cotFunction: fjOk
  if res == fjErr:
    return JS_EXCEPTION
  return JS_DupValue(ctx, val)

proc addConfigSections(ctx: JSContext; config: Config): Opt[void] =
  discard JS_NewClassID(configSectionCID)
  var objs: array[csBuffer..csStatus, JSObject]
  for obj in objs.mitems:
    obj = ?ctx.newObjectClass(configSectionCID)
    JS_SetOpaque(obj.value, addr config[])
  for opt in ConfigOption.low..coAddEntry.pred:
    let desc = OptionMap[opt]
    if desc.section == csNone:
      continue
    let obj = objs[desc.section]
    let s = $opt
    let start = s.find('.') + 1
    let name = cast[cstring](unsafeAddr s[start])
    ?ctx.definePropertyGetSetCE(obj, name, getConfigOption, setConfigOption,
      cint(opt))
  let configObj = ?tryTraceObj(ctx.toJS(config))
  for section in csBuffer..csStatus:
    let s = $section
    let obj = move(objs[section])
    ?ctx.defineProperty(configObj, cstring(s), obj.toJSValue())
  ok()

proc newConfig*(ctx: JSContext; dir, dataDir: Str): Config =
  let page = newActionMap(ctx, PageCommands, str(""))
  let line = newActionMap(ctx, LineCommands, str("writeInputBuffer"))
  let select = newActionMap(ctx, SelectCommands, str(""))
  let defaultHeaders = ctx.newHeaders(hgRequest, @{
    byteStr("User-Agent"): byteStr("chawan"),
    byteStr("Accept"): byteStr("text/html, text/*;q=0.5, */*;q=0.4"),
    byteStr("Accept-Encoding"): byteStr("gzip, deflate, br"),
    byteStr("Accept-Language"): byteStr("en;q=1.0"),
    byteStr("Pragma"): byteStr("no-cache"),
    byteStr("Cache-Control"): byteStr("no-cache")
  })
  if page == nil or line == nil or select == nil or defaultHeaders == nil:
    return Config(nil)
  let config = ctx.jsNew ConfigObj(
    dir: dir,
    dataDir: dataDir,
    actionMap: [csPage: page, csSelect: select, csLine: line],
    documentCharset: @[csUtf8, csShiftJIS, csEucJP, csIso8859_2],
    defaultHeaders: defaultHeaders
  )
  for it in ConfigInitTrue:
    config.bits[it].bool = true
  config.bits[coFormatModeStatus].formatMode = {ffReverse}
  config.bits[coNoFormatMode].formatMode = {ffOverline}
  config.words[coHighlightColor].cssColor = ANSIColor(6).cssColor() # cyan
  for it in ConfigInitInt32:
    config.hwords[it[0]].int32 = it[1]
  for it in ConfigInitStr:
    config.strs[it[0]] = it[1]
  for it in ConfigInitPath:
    config.strs[it[0]] = ChaPath(it[1]).unquote(dir).get
  for it in ConfigInitPathSeq:
    for path in it[1]:
      config.strSeqs[it[0]].add(ChaPath(path).unquote(dir).get)
  config.siteconf.put(ConfigRule(
    s: str("downloads"),
    regex: compileMatchRegex(str("about:downloads")).get,
    entries: @[ConfigEntry(
      section: csSiteconf,
      opt: coMetaRefresh,
      t: cocBit,
      bit: ConfigOptionBit(metaRefresh: mrAlways)
    )]
  ))
  for i, it in ConfigInitOmnirule.mypairs:
    var ft: JSCFunctionType
    ft.generic_magic = omniRewriteCallback
    let fun = JS_NewCFunction2(ctx, ft.generic,
      cstringConst("omnirule callback"), 1, JS_CFUNC_generic_magic, cint(i))
    if JS_IsException(fun.vc):
      return Config(nil)
    config.omnirule.put(ConfigRule(
      s: it[0],
      regex: compileMatchRegex(it[1]).get,
      fun: traceCallback(fun)
    ))
  if ctx.addConfigSections(config).isErr:
    return Config(nil)
  config

jsClassDef(Config):
  jsget Config, dir
  jsget Config, dataDir

  proc mark(rt: JSRuntime; config: Config; markFunc: JS_MarkFunc) {.jsmark.} =
    for list in config.lists.myitems:
      for it in list:
        JS_MarkValue(rt, it.fun, markFunc)
        for entry in it.entries:
          if entry.t == cocURL:
            rt.markObj(entry.url, markFunc)
    for map in config.actionMap.myitems:
      rt.markObj(map, markFunc)

  proc finalize(rt: JSRuntime; config: Config) {.jsfin.} =
    for list in config.lists.mitems:
      list.clear(rt)

  proc getActionMap(config: Config; cs: ConfigSection): lent ActionMap {.
      jsmfget("page", csPage), jsmfget("line", csLine),
      jsmfget("select", csSelect).} =
    config.actionMap[cs]

  proc addOmniRule(ctx: JSContext; config: Config; name: Str; re: JSValueConst;
      fun: JSCallback): JSValue {.jsfunc.} =
    var len: cint
    let p = JS_GetRegExpBytecode(ctx, re, len)
    if p == nil:
      return JS_EXCEPTION
    config.omnirule.put(ConfigRule(
      s: name,
      regex: bytecodeToRegex(cast[REBytecode](p), len),
      fun: fun
    ))
    return JS_UNDEFINED

  # called at pager init
  proc initCommands(ctx: JSContext; config: Config): Opt[void] {.jsfunc.} =
    let prop = JS_GetPropertyStr(ctx, ctx.getOpaque().global.value,
      cstringConst("cmd"))
    if JS_IsException(prop.vc):
      return err()
    var obj: JSObject
    ?ctx.fromJSFree(prop, obj)
    for (k, cmd) in config.cmdInit.mritems:
      var objIt = obj
      let name = k.afterLast('.')
      if name.len < k.len:
        for ss in k.substr(0, k.high - name.len - 1).split('.'):
          var prop = JS_GetPropertyStr(ctx, objIt.value, ss.toCStringConst())
          if JS_IsUndefined(prop.vc):
            prop = JS_NewObject(ctx)
            ?ctx.definePropertyE(objIt, ss.toCString(), JS_DupValue(ctx, prop.vc))
          if JS_IsException(prop.vc):
            return err()
          ?ctx.fromJSFree(prop, objIt)
      if cmd == nil:
        continue
      ?ctx.definePropertyE(objIt, name.toCString(), move(cmd).toJSValue())
    config.cmdInit = @[]
    ok()

jsClassPublicDef(ActionMap):
  jsget ActionMap, keyLast

  proc mark(rt: JSRuntime; map: ActionMap; markFunc: JS_MarkFunc) {.jsmark.} =
    for it in map.tab:
      JS_MarkValue(rt, it.val, markFunc)

  proc setter(ctx: JSContext; a: ActionMap; k: DOMString; val: JSValueConst):
      Opt[void] {.jssetprop.} =
    var dummy: seq[Str]
    let rk = parseKeyComb(k.toOpenArray(), dummy)
    if rk == "":
      return ok()
    if JS_IsFunction(ctx, val):
      a.addAction(rk, JS_DupValue(ctx, val))
    else:
      var s: Str
      ?ctx.fromJS(val, s)
      let val = ?trace(ctx.evalCmdDecl(s))
      a.addAction(rk, val.toJSValue())
    ok()

  proc getter(ctx: JSContext; a: ActionMap; s: DOMString): JSValue
      {.jsgetownprop.} =
    let i = a.find(s.toOpenArray())
    if i < 0:
      return JS_UNINITIALIZED
    ctx.toForwardAction(a.tab[i].val.vc)

  proc delete(a: ActionMap; k: DOMString): bool {.jsdelprop.} =
    let i = a.find(k.toOpenArray())
    if i >= 0:
      a.tab.delete(i)
    return i != -1

  proc names(ctx: JSContext; a: ActionMap): JSPropertyEnumList
      {.jspropnames.} =
    let L = uint32(a.tab.len)
    var list = newJSPropertyEnumList(ctx, L)
    for it in a.tab:
      list.add(it.k)
    return list

proc addConfigModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(ActionMapDef)
  ?ctx.registerClass(ConfigDef)
  ok()

{.pop.} # raises: []
