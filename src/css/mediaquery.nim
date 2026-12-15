{.push raises: [].}

import std/math

import config/conftypes
import css/cssparser
import css/cssvalues
import html/catom
import utils/cowstr
import utils/dtoawrap
import utils/opt
import utils/twtstr

type
  MediaQueryParser = object
    ctx: CSSParser
    attrs: ptr WindowAttributes

  MediaType = enum
    mtAll = "all"
    mtPrint = "print"
    mtScreen = "screen"
    mtSpeech = "speech"
    mtTty = "tty"

  MediaConditionType = enum
    mctNot, mctAnd, mctOr, mctFeature, mctMedia

  MediaFeatureType = enum
    mftColor = "color"
    mftColorIndex = "color-index"
    mftMonochrome = "monochrome"
    mftGrid = "grid"
    mftHover = "hover"
    mftPrefersColorScheme = "prefers-color-scheme"
    mftWidth = "width"
    mftHeight = "height"
    mftScripting = "scripting"
    mftContentType = "-cha-content-type"

  LengthRange = object
    s: Slice[float32]
    aeq: bool
    beq: bool

  MediaScripting = enum
    msNone = "none"
    msInitialOnly = "initial-only"
    msEnabled = "enabled"

  MediaFeature = object
    case t: MediaFeatureType
    of mftColor, mftColorIndex, mftMonochrome:
      range: Slice[int32]
    of mftGrid, mftHover, mftPrefersColorScheme:
      b: bool
    of mftScripting:
      ms: MediaScripting
    of mftWidth, mftHeight:
      lengthrange: LengthRange
    of mftContentType:
      a: CAtom

  MediaQuery* = ref object
    case t: MediaConditionType
    of mctMedia:
      media: MediaType
    of mctFeature:
      feature: MediaFeature
    of mctNot:
      n: MediaQuery
    of mctOr, mctAnd:
      left: MediaQuery
      right: MediaQuery

  MediaQueryComparison = enum
    mqcLt, mqcLe, mqcEq, mqcGe, mqcGt

# Forward declarations
proc parseMediaCondition(parser: var MediaQueryParser; non = false;
  noor = false; nested = false): Opt[MediaQuery]

# Serializer.
# As usual, the spec is incomplete, so it's hard to say if it's
# compliant.  What can you do :/
proc add(buf: var Growbuf; mf: MediaFeature) =
  case mf.t
  of mftColor, mftColorIndex, mftMonochrome:
    buf.addM(mf.range.a, " <= ", mf.t.toStr(), " <= ", mf.range.b)
  of mftGrid:
    buf.addM("grid: ", int32(mf.b))
  of mftHover:
    buf.addM("hover: ", if mf.b: cstring"hover" else: cstring"none")
  of mftPrefersColorScheme:
    buf.addM("prefers-color-scheme: ",
      if mf.b: cstring"dark" else: cstring"light")
  of mftWidth, mftHeight:
    buf.addDouble(mf.lengthrange.s.a)
    buf &= " <"
    if mf.lengthrange.aeq:
      buf &= '='
    buf.addM(' ', mf.t.toStr(), " <")
    if mf.lengthrange.beq:
      buf &= '='
    buf &= ' '
    buf.addDouble(mf.lengthrange.s.b)
  of mftScripting:
    buf.addM("scripting: ", mf.ms.toStr())
  of mftContentType:
    buf.addM(mf.t.toStr(), ": '", mf.a.toStr().cssEscape(), '\'')

proc add(buf: var Growbuf; mq: MediaQuery) =
  case mq.t
  of mctMedia: buf &= mq.media.toStr()
  of mctFeature: buf &= mq.feature
  of mctNot:
    buf &= "not ("
    buf &= mq.n
    buf &= ")"
  of mctOr, mctAnd:
    buf &= "("
    buf &= mq.left
    buf.addM(") ", (if mq.t == mctOr: str("or") else: str("and")), " (")
    buf &= mq.right
    buf &= ")"

proc toStr*(mqlist: seq[MediaQuery]): Str =
  var buf = initGrowbuf()
  for it in mqlist:
    if buf.len > 0:
      buf &= ", "
    buf &= it
  buf.toStr()

const RangeFeatures = {
  mftColor, mftColorIndex, mftMonochrome, mftWidth, mftHeight
}

proc has(parser: var MediaQueryParser): bool =
  return parser.ctx.has()

proc consume(parser: var MediaQueryParser): CSSToken =
  return parser.ctx.consume()

proc peekTokenType(parser: var MediaQueryParser): CSSTokenType =
  return parser.ctx.peekTokenType()

proc seek(parser: var MediaQueryParser) =
  parser.ctx.seek()

proc skipBlanks(parser: var MediaQueryParser) =
  parser.ctx.skipBlanks()

proc getBoolFeature(feature: MediaFeatureType): Opt[MediaQuery] =
  case feature
  of mftGrid, mftHover, mftPrefersColorScheme:
    return ok(MediaQuery(
      t: mctFeature,
      feature: MediaFeature(t: feature, b: true)
    ))
  of mftColor, mftColorIndex, mftMonochrome:
    return ok(MediaQuery(
      t: mctFeature,
      feature: MediaFeature(t: feature, range: 1i32 .. int32.high)
    ))
  else:
    return err()

proc skipBlanksCheckHas(parser: var MediaQueryParser): Opt[void] =
  parser.skipBlanks()
  if parser.has():
    return ok()
  return err()

proc consumeIdent(parser: var MediaQueryParser): Opt[CSSToken] =
  if parser.peekTokenType() != cttIdent:
    return err()
  return ok(parser.consume())

proc consumeString(parser: var MediaQueryParser): Opt[CSSToken] =
  if parser.peekTokenType() != cttString:
    return err()
  return ok(parser.consume())

proc consumeInt(parser: var MediaQueryParser): Opt[int32] =
  parser.ctx.consumeInt()

proc parseMqInt(parser: var MediaQueryParser; ifalse, itrue: int32): Opt[bool] =
  let i = ?parser.consumeInt()
  if i == ifalse:
    return ok(false)
  elif i == itrue:
    return ok(true)
  return err()

proc parseBool(parser: var MediaQueryParser; sfalse, strue: string): Opt[bool] =
  let tok = ?parser.consumeIdent()
  if tok.s.equalsIgnoreCase(strue):
    return ok(true)
  elif tok.s.equalsIgnoreCase(sfalse):
    return ok(false)
  else:
    return err()

proc parseComparison(parser: var MediaQueryParser): Opt[MediaQueryComparison] =
  let tok = parser.consume()
  case tok.t
  of cttLt:
    if parser.skipBlanksCheckHas().isOk:
      if parser.peekTokenType() == cttEquals:
        discard parser.consume()
        return ok(mqcLe)
    return ok(mqcLt)
  of cttGt:
    if parser.skipBlanksCheckHas().isOk:
      if parser.peekTokenType() == cttEquals:
        discard parser.consume()
        return ok(mqcGe)
    return ok(mqcGt)
  of cttEquals: return ok(mqcEq)
  else: return err()

proc parseIntRange(parser: var MediaQueryParser; ismin, ismax: bool;
    prelude: seq[CSSToken]; cmp1: MediaQueryComparison): Opt[Slice[int32]] =
  if ismin:
    let a = ?parser.consumeInt()
    return ok(a .. int32.high)
  if ismax:
    let b = ?parser.consumeInt()
    return ok(0i32 .. b)
  var val1 = -1'i32
  var val2 = -1'i32
  if prelude.len > 0:
    var ctx = initCSSParser(prelude)
    val1 = ?ctx.consumeInt()
  var cmp2 = cmp1
  if parser.skipBlanksCheckHas().isOk and parser.peekTokenType() != cttRparen:
    cmp2 = ?parser.parseComparison()
    if prelude.len > 0 and (cmp2 == mqcEq or (cmp1 > mqcEq) == (cmp2 < mqcEq)):
      return err() # two equals signs or mismatching relational signs
    val2 = ?parser.consumeInt()
  case cmp2
  of mqcEq: val2 = val1
  of mqcGt, mqcGe: swap(val1, val2)
  of mqcLt, mqcLe: discard
  if val1 < 0:
    val1 = 0
  if val2 < 0:
    val2 = int32.high
  if cmp1 in {mqcGt, mqcLt} and val1 < int32.high:
    inc val1
  if cmp2 in {mqcGt, mqcLt} and val2 > int32.low:
    dec val2
  ok(val1 .. val2)

proc parseLength0(ctx: var CSSParser; attrs: WindowAttributes): Opt[float32] =
  let len = ?ctx.parseLength(attrs, hasAuto = false,
    allowNegative = true)
  if len.auto or len.perc != 0:
    return err()
  return ok(len.npx)

proc parseLength(parser: var MediaQueryParser): Opt[float32] =
  parser.ctx.parseLength0(parser.attrs[])

proc parseLengthRange(parser: var MediaQueryParser; ismin, ismax: bool;
    prelude: seq[CSSToken]; cmp1: MediaQueryComparison): Opt[LengthRange] =
  if ismin:
    let a = ?parser.parseLength()
    return ok(LengthRange(s: a .. float32(Inf), aeq: true, beq: false))
  if ismax:
    let b = ?parser.parseLength()
    return ok(LengthRange(s: 0f32 .. b, aeq: false, beq: true))
  var val1 = float32(NaN)
  var val2 = float32(NaN)
  if prelude.len > 0:
    var ctx = initCSSParser(prelude)
    val1 = ?ctx.parseLength0(parser.attrs[])
  var cmp2 = cmp1
  if parser.skipBlanksCheckHas().isOk and parser.peekTokenType() != cttRparen:
    cmp2 = ?parser.parseComparison()
    if prelude.len > 0 and (cmp2 == mqcEq or (cmp1 > mqcEq) == (cmp2 < mqcEq)):
      return err() # two equals signs or mismatching relational signs
    val2 = ?parser.parseLength()
  case cmp2
  of mqcEq: val2 = val1
  of mqcGt, mqcGe: swap(val1, val2)
  of mqcLt, mqcLe: discard
  if isNaN(val1):
    val1 = 0'f32
  if isNaN(val2):
    val2 = float32(Inf)
  ok(LengthRange(
    s: val1 .. val2,
    aeq: cmp1 notin {mqcGt, mqcLt},
    beq: cmp2 notin {mqcGt, mqcLt},
  ))

proc parseFeature0(parser: var MediaQueryParser; t: MediaFeatureType;
    ismin, ismax: bool; prelude: seq[CSSToken]; cmp: MediaQueryComparison):
    Opt[MediaFeature] =
  let feature = case t
  of mftGrid:
    let b = ?parser.parseMqInt(0, 1)
    MediaFeature(t: t, b: b)
  of mftHover:
    let b = ?parser.parseBool("none", "hover")
    MediaFeature(t: t, b: b)
  of mftPrefersColorScheme:
    let b = ?parser.parseBool("light", "dark")
    MediaFeature(t: t, b: b)
  of mftColor, mftColorIndex, mftMonochrome:
    let range = ?parser.parseIntRange(ismin, ismax, prelude, cmp)
    MediaFeature(t: t, range: range)
  of mftWidth, mftHeight:
    let range = ?parser.parseLengthRange(ismin, ismax, prelude, cmp)
    MediaFeature(t: t, lengthrange: range)
  of mftScripting:
    if ismin or ismax:
      return err()
    let tok = ?parser.consumeIdent()
    let ms = ?parseEnumNoCase[MediaScripting](tok.s)
    MediaFeature(t: t, ms: ms)
  of mftContentType:
    let tok = ?parser.consumeString()
    MediaFeature(t: t, a: tok.s.toAtom())
  return ok(feature)

proc parseFeature(parser: var MediaQueryParser; t: MediaFeatureType;
    ismin, ismax: bool; prelude: seq[CSSToken]; cmp: MediaQueryComparison):
    Opt[MediaQuery] =
  if not parser.has():
    return err()
  let nt = parser.peekTokenType()
  if nt == cttRparen and prelude.len == 0:
    let res = ?getBoolFeature(t)
    parser.seek()
    return ok(res)
  if t notin RangeFeatures and (nt != cttColon or ismin or ismax):
    return err()
  if nt == cttColon:
    # for range parsing; e.g. we might have gotten a delim or similar
    discard parser.consume()
  ?parser.skipBlanksCheckHas()
  let feature = ?parser.parseFeature0(t, ismin, ismax, prelude, cmp)
  ?parser.skipBlanksCheckHas()
  if parser.consume().t != cttRparen:
    # die if there's still something left to parse
    return err()
  return ok(MediaQuery(t: mctFeature, feature: feature))

proc parseMediaInParens(parser: var MediaQueryParser): Opt[MediaQuery] =
  if parser.consume().t != cttLparen:
    return err()
  ?parser.skipBlanksCheckHas()
  var prelude: seq[CSSToken] = @[]
  var cmp = mqcEq
  if parser.peekTokenType() in {cttDimension, cttNumber}:
    prelude.add(parser.consume())
    ?parser.skipBlanksCheckHas()
    cmp = ?parser.parseComparison()
    ?parser.skipBlanksCheckHas()
  let tok = ?parser.consumeIdent()
  parser.skipBlanks()
  if tok.s.equalsIgnoreCase("not"):
    return parser.parseMediaCondition(non = true, nested = true)
  let ismin = tok.s.startsWithIgnoreCase("min-")
  let ismax = tok.s.startsWithIgnoreCase("max-")
  let tx = if ismin or ismax:
    parseEnumNoCase[MediaFeatureType](tok.s.toOpenArray(4, tok.s.high))
  else:
    parseEnumNoCase[MediaFeatureType](tok.s)
  let t = ?tx
  if prelude.len > 0 and (ismin or ismax or t notin RangeFeatures):
    return err()
  parser.parseFeature(t, ismin, ismax, prelude, cmp)

proc parseMediaOr(parser: var MediaQueryParser; left: MediaQuery):
    Opt[MediaQuery] =
  let right = ?parser.parseMediaCondition(nested = true)
  return ok(MediaQuery(t: mctOr, left: left, right: right))

proc parseMediaAnd(parser: var MediaQueryParser; left: MediaQuery;
    noor = false): Opt[MediaQuery] =
  let right = ?parser.parseMediaCondition(noor = noor, nested = true)
  return ok(MediaQuery(t: mctAnd, left: left, right: right))

proc negateIf(mq: MediaQuery; non: bool): MediaQuery =
  if non:
    return MediaQuery(t: mctNot, n: mq)
  return mq

proc parseMediaCondition(parser: var MediaQueryParser; non = false;
    noor = false; nested = false): Opt[MediaQuery] =
  var non = non
  if not non:
    if parser.ctx.peekIdentNoCase("not"):
      discard parser.consume()
      non = true
  ?parser.skipBlanksCheckHas()
  let res = (?parser.parseMediaInParens()).negateIf(non)
  if parser.skipBlanksCheckHas().isErr:
    return ok(res)
  let tok = ?parser.consumeIdent()
  parser.skipBlanks()
  if tok.s.equalsIgnoreCase("and"):
    return parser.parseMediaAnd(res, noor)
  elif tok.s.equalsIgnoreCase("or"):
    if noor:
      return err()
    return parser.parseMediaOr(res)
  err()

proc parseMediaQuery(parser: var MediaQueryParser): Opt[MediaQuery] =
  ?parser.skipBlanksCheckHas()
  let tokx = parser.consumeIdent()
  if tokx.isErr:
    return parser.parseMediaCondition()
  let tok = tokx.get
  if (let non = tok.s.equalsIgnoreCase("not");
        non or tok.s.equalsIgnoreCase("only")):
    ?parser.skipBlanksCheckHas()
    if tok := parser.consumeIdent():
      if media := parseEnumNoCase[MediaType](tok.s):
        let res = MediaQuery(t: mctMedia, media: media).negateIf(non)
        if parser.skipBlanksCheckHas().isErr:
          return ok(res)
        let tok = ?parser.consumeIdent()
        if tok.s.equalsIgnoreCase("and"):
          ?parser.skipBlanksCheckHas()
          return parser.parseMediaAnd(res)
      return err()
    return parser.parseMediaCondition(non)
  elif media := parseEnumNoCase[MediaType](tok.s):
    let res = MediaQuery(t: mctMedia, media: media)
    if parser.skipBlanksCheckHas().isErr:
      return ok(res)
    let tok = ?parser.consumeIdent()
    if tok.s.equalsIgnoreCase("and"):
      return parser.parseMediaAnd(res, noor = true)
  return err()

proc parseMediaQueryList*(ctx: var CSSParser; attrs: ptr WindowAttributes):
    seq[MediaQuery] =
  var res: seq[MediaQuery] = @[]
  while ctx.has():
    var s: seq[CSSToken] = @[]
    discard ctx.addUntil(cttComma, s)
    var parser = MediaQueryParser(ctx: initCSSParserSink(s), attrs: attrs)
    if query := parser.parseMediaQuery():
      res.add(query)
    else:
      # sadly, the standard doesn't let us skip this :/
      #TODO but it seems Blink does something else nevertheless o_0
      let all = MediaQuery(t: mctMedia, media: mtAll)
      res.add(MediaQuery(t: mctNot, n: all))
  move(res)

type
  MediaApplyContext = object
    scripting: ScriptingMode
    headless: HeadlessMode
    contentType: CAtom
    attrsp: ptr WindowAttributes

proc appliesLR(feature: MediaFeature; n: float32): bool =
  let a = feature.lengthrange.s.a
  let b = feature.lengthrange.s.b
  return (feature.lengthrange.aeq and a == n or a < n) and
    (feature.lengthrange.beq and b == n or n < b)

proc applies(ctx: MediaApplyContext; feature: MediaFeature): bool =
  case feature.t
  of mftColor:
    let bitDepth = if ctx.attrsp.colorMode != cmMonochrome: 8 else: 0
    return bitDepth in feature.range
  of mftColorIndex:
    let mapSize = case ctx.attrsp.colorMode
    of cmANSI: 16
    of cmEightBit: 256
    of cmMonochrome, cmTrueColor: 0
    return mapSize in feature.range
  of mftMonochrome:
    let bitDepth = if ctx.attrsp.colorMode == cmMonochrome: 1 else: 0
    return bitDepth in feature.range
  of mftGrid:
    return feature.b
  of mftHover:
    return feature.b
  of mftPrefersColorScheme:
    return feature.b == ctx.attrsp.prefersDark
  of mftWidth:
    return feature.appliesLR(float32(ctx.attrsp.widthPx))
  of mftHeight:
    return feature.appliesLR(float32(ctx.attrsp.heightPx))
  of mftScripting:
    case feature.ms
    of msNone: return ctx.scripting == smFalse
    of msInitialOnly:
      return ctx.scripting != smFalse and ctx.headless == hmDump
    of msEnabled:
      return ctx.scripting != smFalse and ctx.headless != hmDump
  of mftContentType:
    return ctx.contentType.equalsIgnoreCase(feature.a)

proc applies(ctx: MediaApplyContext; mq: MediaQuery): bool =
  case mq.t
  of mctMedia: return mq.media in {mtAll, mtScreen, mtTty}
  of mctNot: return not ctx.applies(mq.n)
  of mctAnd: return ctx.applies(mq.left) and ctx.applies(mq.right)
  of mctOr: return ctx.applies(mq.left) or ctx.applies(mq.right)
  of mctFeature: return ctx.applies(mq.feature)

proc applies(ctx: MediaApplyContext; mqlist: seq[MediaQuery]): bool =
  for mq in mqlist:
    if ctx.applies(mq):
      return true
  return false

proc applies*(mqlist: seq[MediaQuery]; attrsp: ptr WindowAttributes;
    scripting: ScriptingMode; headless: HeadlessMode; contentType: CAtom):
    bool =
  let ctx = MediaApplyContext(
    attrsp: attrsp,
    scripting: scripting,
    headless: headless,
    contentType: contentType
  )
  return ctx.applies(mqlist)

{.pop.} # raises: []
