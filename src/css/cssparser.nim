{.push raises: [].}

import std/algorithm

import html/catom
import js/constcharp
import utils/assert
import utils/cowstr
import utils/dtoawrap
import utils/opt
import utils/twtstr

type
  CSSParser* = object
    toks*: seq[CSSToken]
    at: int # pointer into toks
    iq*: Str # input queue (may be empty if toks were provided)
    i*: int # pointer into iq

# Tokens

  CSSTokenType* = enum
    cttIdent, cttFunction, cttAtKeyword, cttHash, cttString, cttBadString,
    cttUrl, cttBadUrl, cttDelim, cttNumber, cttPercentage, cttDimension,
    cttCdo = "<!--"
    cttCdc = "-->"
    cttWhitespace
    cttBang = "!"
    cttDollar = "$"
    cttAnd = "&"
    cttLparen = "("
    cttRparen = ")"
    cttStar = "*"
    cttPlus = "+"
    cttComma = ","
    cttMinus = "-"
    cttDot = "."
    cttSlash = "/"
    cttColon = ":"
    cttSemicolon = ";"
    cttLt = "<"
    cttEquals = "="
    cttGt = ">"
    cttLbracket = "["
    cttRbracket = "]"
    cttCaret = "^"
    cttLbrace = "{"
    cttPipe = "|"
    cttRbrace = "}"
    cttTilde = "~"

  CSSTokenFlag = enum
    ctfId, ctfSign, ctfInteger

  CSSTokenUnion {.union.} = object
    i: int32 # cttNumber with ctfInteger
    f: float32 # cttNumber without ctfInteger
    u: uint32 # cttDelim (codepoint)
    ft: CSSFunctionType # cttFunction
    at: CSSAtRuleType # cttAtKeyword

  CSSDimensionType* = enum
    cdtUnknown = ""
    # AnB
    cdtN = "n"
    cdtNDash = "n-"
    # CSSUnit
    cuAuto = ""
    cuCap = "cap"
    cuCh = "ch"
    cuCm = "cm"
    cuDvb = "dvb"
    cuDvh = "dvh"
    cuDvi = "dvi"
    cuDvmax = "dvmax"
    cuDvmin = "dvmin"
    cuDvw = "dvw"
    cuEm = "em"
    cuEx = "ex"
    cuIc = "ic"
    cuIn = "in"
    cuLh = "lh"
    cuLvmax = "lvmax"
    cuLvmin = "lvmin"
    cuMm = "mm"
    cuPc = "pc"
    cuPt = "pt"
    cuPx = "px"
    cuRcap = "rcap"
    cuRch = "rch"
    cuRem = "rem"
    cuRex = "rex"
    cuRic = "ric"
    cuRlh = "rlh"
    cuSvmax = "svmax"
    cuSvmin = "svmin"
    cuVb = "vb"
    cuVh = "vh"
    cuVi = "vi"
    cuVmax = "vmax"
    cuVmin = "vmin"
    cuVw = "vw"
    # CSSAngle
    catDeg = "deg"
    catGrad = "grad"
    catRad = "rad"
    catTurn = "turn"
  CSSUnit* = range[cuAuto..cuVw]
  CSSAngleType* = range[catDeg..catTurn]

  CSSToken* = object
    t*: CSSTokenType
    flags*: set[CSSTokenFlag]
    dt*: CSSDimensionType
    tu: CSSTokenUnion
    s*: Str # for ident/string-like, and unit of number tokens

  CSSRuleType* = enum
    crtAt, crtQualified

  CSSRule* = object
    case t*: CSSRuleType
    of crtAt:
      at*: CSSAtRule
    of crtQualified:
      qualified*: CSSQualifiedRule

  CSSAtRuleType* = enum
    cartUnknown = "-cha-unknown"
    cartImport = "import"
    cartMedia = "media"
    cartLayer = "layer"

  CSSAtRule* = ref object
    name*: CSSAtRuleType
    hasBlock*: bool
    prelude*: seq[CSSToken]
    oblock*: seq[CSSToken]

  CSSQualifiedRule* = ref object
    sels*: SelectorList
    decls*: seq[CSSDeclaration]

  CSSDeclarationType* = enum
    cdtProperty, cdtVariable, cdtNestedRule

  CSSImportantFlag* = enum
    cifNormal, cifImportant

  CSSWidePropertyType* = object
    sh*: CSSShorthandType # if sh is cstNone, then use p
    p*: CSSPropertyType

  CSSDeclaration* = object
    f*: CSSImportantFlag
    hasVar*: bool
    case t*: CSSDeclarationType
    of cdtProperty:
      p*: CSSWidePropertyType
    of cdtVariable:
      v*: CAtom
    of cdtNestedRule:
      r*: CSSQualifiedRule
    value*: seq[CSSToken]

  CSSFunctionType* = enum
    cftUnknown = "-cha-unknown"
    cftCalc = "calc"
    cftChaAnsi = "-cha-ansi"
    cftCounter = "counter"
    cftHost = "host"
    cftHsl = "hsl"
    cftHsla = "hsla"
    cftIs = "is"
    cftLang = "lang"
    cftLayer = "layer"
    cftNot = "not"
    cftNthChild = "nth-child"
    cftNthLastChild = "nth-last-child"
    cftOklab = "oklab"
    cftOklch = "oklch"
    cftRgb = "rgb"
    cftRgba = "rgba"
    cftSrc = "src"
    cftUrl = "url"
    cftVar = "var"
    cftWhere = "where"
    cftLightDark = "light-dark"

  CSSSimpleBlock* = ref object
    value*: seq[CSSToken]

  CSSAnB* = tuple[A, B: int32]

# Properties

  CSSShorthandType* = enum
    cstNone = ""
    cstAll = "all"
    cstMargin = "margin"
    cstPadding = "padding"
    cstInset = "inset"
    cstBorderStyle = "border-style"
    cstBorderColor = "border-color"
    cstBorderWidth = "border-width"
    cstBackground = "background"
    cstListStyle = "list-style"
    cstFlex = "flex"
    cstFlexFlow = "flex-flow"
    cstOverflow = "overflow"
    cstVerticalAlign = "vertical-align"
    cstBorderSpacing = "border-spacing"
    cstBorderBottom = "border-bottom"
    cstBorderLeft = "border-left"
    cstBorderRight = "border-right"
    cstBorderTop = "border-top"
    cstBorder = "border"
    cstMarginInlineStart = "margin-inline-start"
    cstMarginInlineEnd = "margin-inline-end"
    cstMarginBlockStart = "margin-block-start"
    cstMarginBlockEnd = "margin-block-end"
    cstMarginInline = "margin-inline"
    cstMarginBlock = "margin-block"
    cstPaddingInlineStart = "padding-inline-start"
    cstPaddingInlineEnd = "padding-inline-end"
    cstPaddingBlockStart = "padding-block-start"
    cstPaddingBlockEnd = "padding-block-end"
    cstPaddingInline = "padding-inline"
    cstPaddingBlock = "padding-block"
    cstInsetInlineStart = "inset-inline-start"
    cstInsetInlineEnd = "inset-inline-end"
    cstInsetBlockStart = "inset-block-start"
    cstInsetBlockEnd = "inset-block-end"
    cstInsetInline = "inset-inline"
    cstInsetBlock = "inset-block"
    cstBorderInlineStartStyle = "border-inline-start-style"
    cstBorderInlineEndStyle = "border-inline-end-style"
    cstBorderBlockStartStyle = "border-block-start-style"
    cstBorderBlockEndStyle = "border-block-end-style"
    cstBorderInlineStyle = "border-inline-style"
    cstBorderBlockStyle = "border-block-style"
    cstBorderInlineStartColor = "border-inline-start-color"
    cstBorderInlineEndColor = "border-inline-end-color"
    cstBorderBlockStartColor = "border-block-start-color"
    cstBorderBlockEndColor = "border-block-end-color"
    cstBorderInlineColor = "border-inline-color"
    cstBorderBlockColor = "border-block-color"
    cstBorderInlineStartWidth = "border-inline-start-width"
    cstBorderInlineEndWidth = "border-inline-end-width"
    cstBorderBlockStartWidth = "border-block-start-width"
    cstBorderBlockEndWidth = "border-block-end-width"
    cstBorderInlineWidth = "border-inline-width"
    cstBorderBlockWidth = "border-block-width"
    cstBorderInlineStart = "border-inline-start"
    cstBorderInlineEnd = "border-inline-end"
    cstBorderBlockStart = "border-block-start"
    cstBorderBlockEnd = "border-block-end"
    cstBorderInline = "border-inline"
    cstBorderBlock = "border-block"
    cstOverflowInline = "overflow-inline"
    cstOverflowBlock = "overflow-block"
    cstInlineSize = "inline-size"
    cstBlockSize = "block-size"
    cstMinInlineSize = "min-inline-size"
    cstMinBlockSize = "min-block-size"
    cstMaxInlineSize = "max-inline-size"
    cstMaxBlockSize = "max-block-size"

  CSSPropertyType* = enum
    # primitive/enum properties: stored as byte
    # (when adding a new property, sort the individual lists, and update
    # LastBitPropType/LastWordPropType if needed.)
    cptAlignItems = "align-items"
    cptAlignSelf = "align-self"
    cptBgcolorIsCanvas = "-cha-bgcolor-is-canvas"
    cptBorderBottomStyle = "border-bottom-style"
    cptBorderCollapse = "border-collapse"
    cptBorderLeftStyle = "border-left-style"
    cptBorderRightStyle = "border-right-style"
    cptBorderTopStyle = "border-top-style"
    cptBoxSizing = "box-sizing"
    cptCaptionSide = "caption-side"
    cptClear = "clear"
    cptDisplay = "display"
    cptFlexDirection = "flex-direction"
    cptFlexWrap = "flex-wrap"
    cptFloat = "float"
    cptFontStyle = "font-style"
    cptJustifyContent = "justify-content"
    cptListStylePosition = "list-style-position"
    cptListStyleType = "list-style-type"
    cptOverflowX = "overflow-x"
    cptOverflowY = "overflow-y"
    cptPosition = "position"
    cptTextAlign = "text-align"
    cptTextDecoration = "text-decoration"
    cptTextTransform = "text-transform"
    cptVerticalAlign = "vertical-align"
    cptVisibility = "visibility"
    cptWhiteSpace = "white-space"
    cptWordBreak = "word-break"

    # half-word properties: stored as (32-bit) word
    cptBorderBottomWidth = "border-bottom-width"
    cptBorderLeftWidth = "border-left-width"
    cptBorderRightWidth = "border-right-width"
    cptBorderTopWidth = "border-top-width"
    cptChaColspan = "-cha-colspan"
    cptChaRowspan = "-cha-rowspan"
    cptFlexGrow = "flex-grow"
    cptFlexShrink = "flex-shrink"
    cptFontWeight = "font-weight"
    cptInputIntrinsicSize = "-cha-input-intrinsic-size"
    cptOpacity = "opacity"

    # word properties: stored as (64-bit) word
    cptBackgroundColor = "background-color"
    cptBorderBottomColor = "border-bottom-color"
    cptBorderLeftColor = "border-left-color"
    cptBorderRightColor = "border-right-color"
    cptBorderSpacingBlock = "-cha-border-spacing-block"
    cptBorderSpacingInline = "-cha-border-spacing-inline"
    cptBorderTopColor = "border-top-color"
    cptBottom = "bottom"
    cptColor = "color"
    cptFlexBasis = "flex-basis"
    cptFontSize = "font-size"
    cptHeight = "height"
    cptLeft = "left"
    cptMarginBottom = "margin-bottom"
    cptMarginLeft = "margin-left"
    cptMarginRight = "margin-right"
    cptMarginTop = "margin-top"
    cptMaxHeight = "max-height"
    cptMaxWidth = "max-width"
    cptMinHeight = "min-height"
    cptMinWidth = "min-width"
    cptPaddingBottom = "padding-bottom"
    cptPaddingLeft = "padding-left"
    cptPaddingRight = "padding-right"
    cptPaddingTop = "padding-top"
    cptRight = "right"
    cptTop = "top"
    cptVerticalAlignLength = "-cha-vertical-align-length"
    cptWidth = "width"
    cptZIndex = "z-index"

    # counter set properties: stored as ref object
    cptCounterReset = "counter-reset"
    cptCounterIncrement = "counter-increment"
    cptCounterSet = "counter-set"

    # misc, stored as ref object
    cptBackgroundImage = "background-image"
    cptContent = "content"
    cptQuotes = "quotes"

# Selectors

  SelectorType* = enum
    stType, stId, stAttr, stClass, stUniversal, stPseudoClass,
    stIs = "is"
    stNot = "not"
    stWhere = "where"
    stLang = "lang"
    stNthChild = "nth-child"
    stNthLastChild = "nth-last-child"
    stHost = "host"

  SelectorTypeRecursive = range[stIs..stWhere]

  SelectorTypeNthChild = range[stNthChild..stNthLastChild]

  # Note: this must match the order csstree processes pseudo-elements.
  PseudoElement* = enum
    peNone = "-cha-none"
    peBefore = "before"
    peLinkHint = "-cha-link-hint"
    peLinkMarker = "-cha-link-marker"
    peMarker = "marker"
    peBackdrop = "backdrop"
    peAfter = "after"

  PseudoClass* = enum
    pcFirstChild = "first-child"
    pcLastChild = "last-child"
    pcOnlyChild = "only-child"
    pcFirstOfType = "first-of-type"
    pcLastOfType = "last-of-type"
    pcHover = "hover"
    pcRoot = "root"
    pcChecked = "checked"
    pcFocus = "focus"
    pcLink = "link"
    pcVisited = "visited"
    pcTarget = "target"
    pcDisabled = "disabled"
    pcHost = "host"
    pcDefined = "defined"
    pcEmpty = "empty"
    pcScope = "scope"
    pcFirstNode = "-cha-first-node"
    pcLastNode = "-cha-last-node"
    pcBorderNonzero = "-cha-border-nonzero"

  CombinatorType* = enum
    ctNone, ctDescendant, ctChild, ctNextSibling, ctSubsequentSibling

  SelectorParser = object
    ctx: CSSParser
    failed: bool
    nested: bool

  RelationType* = enum
    rtExists, rtEquals, rtToken, rtBeginDash, rtStartsWith, rtEndsWith,
    rtContains

  RelationFlag* = enum
    rfNone, rfI, rfS

  SelectorRelation* = object
    t*: RelationType
    flag*: RelationFlag

  CSSNthChild* = ref object
    anb*: CSSAnB
    ofsels*: SelectorList

  HostSelector* = ref object
    specificity*: uint
    csel*: CompoundSelector

  Selector* = ref object # Simple selector
    #TODO namespaces?
    atom*: CAtom
    rel*: SelectorRelation
    pc*: PseudoClass
    case t*: SelectorType
    of stType, stId, stClass, stPseudoClass, stUniversal:
      discard
    of stAttr, stLang:
      value*: Str
    of stIs, stWhere, stNot:
      fsels*: SelectorList
    of stHost:
      host*: HostSelector
    of stNthChild, stNthLastChild: #TODO nth-of-type
      nthChild*: CSSNthChild
    next: Selector

  CompoundSelector* = object
    ct*: CombinatorType # relation to the next entry in a ComplexSelector.
    head: Selector

  ComplexSelector* = object
    specificity*: uint
    pseudo*: PseudoElement
    # simple optimization: an ancestor must have this as the first class
    ancestorClass*: CAtom
    csels: seq[CompoundSelector]

  SelectorList* = seq[ComplexSelector]

static:
  # If you add more pseudo-elements, you'll want to ensure that it doesn't
  # bloat Element's size (in dom) by another word.  Some ways to do this:
  # * peNone does not actually need a relayout flag, it can be updated
  #   directly.
  # * Element's other bitmaps still have plenty of padding to fill in
  #   too.
  # * If all else fails, it's possible to dynamically search for the
  #   pseudo-element boxes in the tree by skipping all anonymous boxes,
  #   and then you could remove the `relayout' bitmap.  It does seem
  #   painful though.
  chaAssert sizeof(PseudoElement) == 1

unionHooks(CSSTokenUnion)

# Forward declarations
proc consumeDeclarations(ctx: var CSSParser; nested: bool;
  parentSels: openArray[CSSToken]): seq[CSSDeclaration]
proc parseSelectorsConsume(toks: var seq[CSSToken]): SelectorList
proc parseSelectorList(state: var SelectorParser; forgiving: bool): SelectorList
proc parseComplexSelector(state: var SelectorParser): ComplexSelector
proc parseCompoundSelector(state: var SelectorParser;
  pseudoElement: var PseudoElement; specificityOut: var uint;
  classOut: var CAtom): Selector
proc seek*(ctx: var CSSParser)
proc add(buf: var Growbuf; slist: SelectorList)
proc add(buf: var Growbuf; decl: CSSDeclaration)

template fnum(tok: CSSToken): float32 =
  tok.tu.f

template inum(tok: CSSToken): int32 =
  tok.tu.i

template ft*(tok: CSSToken): CSSFunctionType =
  tok.tu.ft

template at(tok: CSSToken): CSSAtRuleType =
  tok.tu.at

template delim(tok: CSSToken): uint32 =
  tok.tu.u

proc num*(tok: CSSToken): float32 {.inline.} =
  if ctfInteger in tok.flags:
    float32(tok.inum)
  else:
    tok.fnum

proc toi*(tok: CSSToken): int32 {.inline.} =
  if ctfInteger in tok.flags:
    tok.inum
  else:
    int32(tok.fnum)

proc add*(buf: var Growbuf; tok: CSSToken) =
  case tok.t:
  of cttAtKeyword: buf.addM('@', tok.at)
  of cttFunction: buf.addM(tok.ft, '(')
  of cttUrl: buf.addM("url(", tok.s, ')')
  of cttHash: buf.addM('#', tok.s)
  of cttIdent: buf &= tok.s
  of cttString: buf.addM('"', tok.s, '"')
  of cttDelim: buf.addUTF8(tok.delim)
  of cttNumber:
    if ctfInteger in tok.flags:
      buf &= tok.inum
    else:
      buf.addDouble(tok.fnum)
  of cttDimension:
    if ctfInteger in tok.flags:
      buf &= tok.inum
    else:
      buf.addDouble(tok.fnum)
    if tok.dt == cdtUnknown:
      buf &= tok.s
    else:
      buf &= tok.dt.toStr()
  of cttPercentage:
    buf.addDouble(tok.fnum)
    buf &= '%'
  of cttWhitespace: buf &= " "
  of cttSemicolon: buf &= ";\n"
  of cttRbrace: buf &= "}\n"
  else: buf &= tok.t.toStr()

proc toStr*(p: CSSWidePropertyType): Str =
  if p.sh != cstNone:
    return p.sh.toStr()
  return p.p.toStr()

proc name*(decl: CSSDeclaration): Str =
  case decl.t
  of cdtProperty: return decl.p.toStr()
  of cdtVariable: return initStrM("--", decl.v.toStr())
  of cdtNestedRule:
    chaAssert false
    return str("")

proc add(buf: var Growbuf; c: CSSQualifiedRule) =
  buf &= c.sels
  buf &= " {\n"
  for decl in c.decls:
    buf &= decl
    buf &= '\n'
  buf &= "}\n"

proc add(buf: var Growbuf; decl: CSSDeclaration) =
  if decl.t == cdtNestedRule:
    buf &= decl.r
  else:
    buf &= decl.name
    buf &= ": "
    for s in decl.value:
      buf &= s
    if decl.f == cifImportant:
      buf &= " !important"
    buf &= ";"

proc toStr*(decls: seq[CSSDeclaration]): Str =
  var buf = initGrowbuf()
  for decl in decls:
    if buf.len > 0:
      buf &= ' '
    buf &= decl
  buf.toStr()

when defined(debug):
  proc `$`*(tok: CSSToken): string =
    var buf = initGrowbuf()
    buf &= tok
    $buf

  proc `$`*(decl: CSSDeclaration): string =
    var buf = initGrowbuf()
    buf &= decl
    $buf

  proc `$`*(c: CSSSimpleBlock): string =
    var buf = initGrowbuf()
    for s in c.value:
      buf &= s
    $buf

  proc `$`*(c: CSSAtRule): string =
    var buf = initGrowbufM(c.name.toStr(), ' ')
    for it in c.prelude:
      buf &= it
    buf &= "{\n"
    for it in c.oblock:
      buf &= it
    buf &= "}"
    $buf

  proc `$`*(c: CSSQualifiedRule): string =
    var buf = initGrowbuf()
    buf &= c.sels
    buf &= " {\n"
    for decl in c.decls:
      buf &= decl
      buf &= '\n'
    buf &= "}\n"
    $buf

  proc `$`*(c: CSSRule): string =
    case c.t
    of crtAt: return $c.at
    of crtQualified: return $c.qualified

const LastBitPropType* = cptWordBreak
const FirstHWordPropType* = LastBitPropType.succ
const LastHWordPropType* = cptOpacity
const FirstWordPropType* = LastHWordPropType.succ
const LastWordPropType* = cptZIndex
const FirstCounterPropType* = LastWordPropType.succ
const LastCounterPropType* = cptCounterSet

proc shorthandType*(s: openArray[char]): CSSShorthandType =
  return parseEnumNoCase[CSSShorthandType](s).get(cstNone)

proc propertyType*(s: openArray[char]): Opt[CSSPropertyType] =
  return parseEnumNoCase[CSSPropertyType](s)

proc wide*(p: CSSPropertyType): CSSWidePropertyType =
  CSSWidePropertyType(sh: cstNone, p: p)

proc anyPropertyType*(s: openArray[char]): Opt[CSSWidePropertyType] =
  let sh = shorthandType(s)
  if sh == cstNone:
    let p = ?propertyType(s)
    return ok(CSSWidePropertyType(sh: sh, p: p))
  return ok(CSSWidePropertyType(sh: sh))

proc cssNumberToken*(n: float32): CSSToken =
  let tu = CSSTokenUnion(f: n)
  return CSSToken(t: cttNumber, tu: tu)

proc cssDimensionToken*(n: float32; dt: CSSDimensionType): CSSToken =
  let tu = CSSTokenUnion(f: n)
  CSSToken(t: cttDimension, tu: tu, dt: dt)

proc cssPercentageToken*(n: float32; flags: set[CSSTokenFlag] = {}): CSSToken =
  let tu = CSSTokenUnion(f: n)
  return CSSToken(t: cttPercentage, tu: tu, flags: flags)

proc cssDelimToken(c: char): CSSToken =
  let tu = CSSTokenUnion(u: uint32(c))
  return CSSToken(t: cttDelim, tu: tu)

proc cssFunctionToken(ft: CSSFunctionType): CSSToken =
  let tu = CSSTokenUnion(ft: ft)
  return CSSToken(t: cttFunction, tu: tu)

proc cssAtKeywordToken(s: Str): CSSToken =
  let at = parseEnumNoCase[CSSAtRuleType](s).get(cartUnknown)
  let tu = CSSTokenUnion(at: at)
  return CSSToken(t: cttAtKeyword, tu: tu)

const IdentStart = AsciiAlpha + NonAscii + {'_'}
const Ident = IdentStart + AsciiDigit + {'-'}

proc consumeDelimToken(iq: openArray[char]; n: var int): CSSToken =
  let u = iq.nextUTF8(n)
  let tu = CSSTokenUnion(u: u)
  return CSSToken(t: cttDelim, tu: tu)

# next, next(1)
proc startsWithIdentSequenceDash(iq: openArray[char]; n: int): bool =
  return n < iq.len and iq[n] in IdentStart + {'-'} or
    n + 1 < iq.len and iq[n] == '\\' and iq[n + 1] notin {'\n', '\f', '\r'}

# next, next(1), next(2)
proc startsWithIdentSequence(iq: openArray[char]; n: int): bool =
  if n >= iq.len:
    return false
  case iq[n]
  of '-':
    return n + 1 < iq.len and iq[n + 1] in IdentStart + {'-'} or
      n + 2 < iq.len and iq[n + 1] == '\\' and
      iq[n + 2] notin {'\n', '\f', '\r'}
  of IdentStart:
    return true
  of '\\':
    return n + 1 < iq.len and iq[n + 1] notin {'\n', '\f', '\r'}
  else:
    return false

proc consumeEscape(iq: openArray[char]; buf: var Growbuf; n: var int) =
  if n >= iq.len:
    buf &= str("\uFFFD")
  else:
    var m = n
    let c = iq[m]
    inc m
    let hex = hexValue(c)
    if hex != -1:
      var num = uint32(hex)
      var i = 0
      while i <= 5 and m < iq.len:
        let val = hexValue(iq[m])
        if val == -1:
          break
        num *= 0x10
        num += uint32(val)
        inc m
        inc i
      if m < iq.len and iq[m] in AsciiWhitespace:
        inc m
      n = m
      if num == 0 or num > 0x10FFFF or num in 0xD800u32..0xDFFFu32:
        num = 0xFFFD
      buf &= num.toUTF8()
    else:
      n = m
      buf &= c # assume the caller doesn't care about non-ascii

proc consumeStringToken(iq: openArray[char]; ending: char; n: var int):
    CSSToken =
  var m = n
  var s = initGrowbuf()
  while m < iq.len:
    let c = iq[m]
    case c
    of '\n', '\f', '\r':
      if c == '\r' and m + 1 < iq.len and iq[m + 1] == '\n':
        inc m
      n = m
      return CSSToken(t: cttBadString)
    of '\\':
      inc m
      if m < iq.len:
        let c2 = iq[m]
        if c2 notin {'\n', '\f', '\r'}:
          iq.consumeEscape(s, m)
          continue
        if c == '\r' and c2 == '\n':
          inc m
    elif c == ending:
      inc m
      break
    else:
      s &= c
    inc m
  n = m
  CSSToken(t: cttString, s: s.toStr())

proc consumeIdentSequence(iq: openArray[char]; n: var int): Str =
  var s = initGrowbuf()
  var m = n
  while m < iq.len:
    let c = iq[m]
    if c == '\\' and m + 1 < iq.len and iq[m + 1] notin {'\n', '\f', '\r'}:
      inc m
      iq.consumeEscape(s, m)
      continue
    elif c in Ident:
      s &= c
    else:
      break
    inc m
  n = m
  s.toStr()

proc consumeNumericToken(iq: openArray[char]; n: var int): CSSToken =
  var flags: set[CSSTokenFlag] = {}
  var m = n
  var sign = 1i32
  if m < iq.len:
    let c = iq[m]
    let s = if c == '+': 1i32 elif c == '-': -1i32 else: 0i32
    if s != 0:
      flags.incl(ctfSign)
      sign = s
      inc m
  var integer = 0u32
  while m < iq.len:
    let u = uint32(iq[m]) - uint32('0')
    if u > 9:
      break
    integer = max(integer * 10 + u, integer)
    inc m
  var tu = CSSTokenUnion()
  if m < iq.len and iq[m] == '%' or
      m + 1 < iq.len and iq[m] in {'.', 'e', 'E'} and iq[m + 1] in AsciiDigit or
      m + 2 < iq.len and iq[m] in {'e', 'E'} and iq[m + 1] in {'+', '-'} and
        iq[m + 2] in AsciiDigit:
    # this works because initCSSParser takes string only
    tu.f = float32(atod(cast[cstringConst](unsafeAddr iq[0]), n))
    m = n
    if m < iq.len and iq[m] == '%':
      n = m + 1
      return cssPercentageToken(tu.f, flags)
  else:
    flags.incl(ctfInteger)
    let ii = int64(integer) * sign
    tu.i = cast[int32](clamp(ii, int64(int32.low), int64(int32.high)))
  if iq.startsWithIdentSequence(m):
    let s = iq.consumeIdentSequence(m)
    n = m
    if dt := parseEnumNoCase[CSSDimensionType](s):
      return CSSToken(t: cttDimension, tu: tu, dt: dt, flags: flags)
    return CSSToken(
      t: cttDimension,
      tu: tu,
      dt: cdtUnknown,
      s: s,
      flags: flags
    )
  n = m
  return CSSToken(t: cttNumber, tu: tu, flags: flags)

proc consumeBadURL(iq: openArray[char]; n: int): int =
  var dummy = initGrowbuf()
  var n = n
  while n < iq.len:
    let c = iq[n]
    inc n
    if c == ')':
      break
    if c == '\\' and n < iq.len and iq[n] notin {'\n', '\f', '\r'}:
      iq.consumeEscape(dummy, n)
  n

const NonPrintable = {'\0'..'\8', '\v', '\x0E'..'\x1F', '\x7F'}

proc consumeURL(iq: openArray[char]; n: var int): CSSToken =
  var res = CSSToken(t: cttUrl)
  var buf = initGrowbuf()
  var m = iq.skipBlanks(n)
  while m < iq.len:
    let c = iq[m]
    inc m
    case c
    of ')':
      break
    of '"', '\'', '(', NonPrintable:
      n = iq.consumeBadURL(m)
      return CSSToken(t: cttBadUrl)
    of AsciiWhitespace:
      m = iq.skipBlanks(m)
      if m >= iq.len:
        break
      if iq[m] == ')':
        inc m
        break
      n = iq.consumeBadURL(m)
      return CSSToken(t: cttBadUrl)
    of '\\':
      if m < iq.len and iq[m] notin {'\n', '\f', '\r'}:
        iq.consumeEscape(buf, m)
      else:
        n = iq.consumeBadURL(m)
        return CSSToken(t: cttBadUrl)
    else:
      buf &= c
  res.s = buf.toStr()
  n = m
  move(res)

proc consumeIdentLikeToken(iq: openArray[char]; n: var int): CSSToken =
  var s = iq.consumeIdentSequence(n)
  var m = n
  if s.equalsIgnoreCase("url") and m < iq.len and iq[m] == '(':
    inc m
    while m + 1 < iq.len and iq[m] in AsciiWhitespace and
        iq[m + 1] in AsciiWhitespace:
      inc m
    n = m
    if m < iq.len and iq[m] in {'"', '\''} or
        m + 1 < iq.len and iq[m] in {'"', '\''} + AsciiWhitespace and
        iq[m + 1] in {'"', '\''}:
      return cssFunctionToken(cftUrl)
    return iq.consumeURL(n)
  if m < iq.len and iq[m] == '(':
    let ft = parseEnumNoCase[CSSFunctionType](s).get(cftUnknown)
    inc n
    return cssFunctionToken(ft)
  return CSSToken(t: cttIdent, s: move(s))

proc nextToken(iq: openArray[char]; n: var int): bool =
  var m = n
  while iq.startsWith("/*", m):
    m += 2
    let i = iq.find("*/", m)
    if i < 0:
      m = iq.len
    else:
      m = i + 2
  n = m
  return m < iq.len

proc consume(iq: openArray[char]; n: var int): CSSToken =
  let c = iq[n]
  inc n
  case c
  of AsciiWhitespace:
    n = iq.skipBlanks(n)
    return CSSToken(t: cttWhitespace)
  of '"', '\'':
    return iq.consumeStringToken(c, n)
  of '#':
    if n < iq.len and iq[n] in Ident or
        n + 1 < iq.len and iq[n] == '\\' and
        iq[n + 1] notin {'\n', '\f', '\r'}:
      var flags: set[CSSTokenFlag] = {}
      if iq.startsWithIdentSequence(n):
        flags.incl(ctfId)
      return CSSToken(t: cttHash, s: iq.consumeIdentSequence(n), flags: flags)
    return cssDelimToken('#')
  of '(': return CSSToken(t: cttLparen)
  of ')': return CSSToken(t: cttRparen)
  of '{': return CSSToken(t: cttLbrace)
  of '}': return CSSToken(t: cttRbrace)
  of '+':
    # starts with a number
    if n < iq.len and iq[n] in AsciiDigit or
        n + 1 < iq.len and iq[n] == '.' and iq[n + 1] in AsciiDigit:
      dec n
      return iq.consumeNumericToken(n)
    return CSSToken(t: cttPlus)
  of ',': return CSSToken(t: cttComma)
  of '-':
    # starts with a number
    if n < iq.len and iq[n] in AsciiDigit or
        n + 1 < iq.len and iq[n] == '.' and iq[n + 1] in AsciiDigit:
      dec n
      return iq.consumeNumericToken(n)
    elif n + 1 < iq.len and iq[n] == '-' and iq[n + 1] == '>':
      n += 2
      return CSSToken(t: cttCdc)
    elif iq.startsWithIdentSequenceDash(n):
      dec n
      return iq.consumeIdentLikeToken(n)
    else:
      return CSSToken(t: cttMinus)
  of '.':
    # starts with a number
    if n < iq.len and iq[n] in AsciiDigit:
      dec n
      return iq.consumeNumericToken(n)
    return CSSToken(t: cttDot)
  of ':': return CSSToken(t: cttColon)
  of ';': return CSSToken(t: cttSemicolon)
  of '<':
    if n + 2 < iq.len and iq[n] == '!' and iq[n + 1] == '-' and
        iq[n + 2] == '-':
      n += 3
      return CSSToken(t: cttCdo)
    return CSSToken(t: cttLt)
  of '@':
    if iq.startsWithIdentSequence(n):
      let s = iq.consumeIdentSequence(n)
      return cssAtKeywordToken(s)
    return cssDelimToken('@')
  of '[': return CSSToken(t: cttLbracket)
  of '\\':
    if n < iq.len and iq[n] notin {'\n', '\f', '\r'}:
      dec n
      return iq.consumeIdentLikeToken(n)
    return cssDelimToken('\\')
  of ']': return CSSToken(t: cttRbracket)
  of AsciiDigit:
    dec n
    return iq.consumeNumericToken(n)
  of IdentStart:
    dec n
    return iq.consumeIdentLikeToken(n)
  of '/': return CSSToken(t: cttSlash)
  of '>': return CSSToken(t: cttGt)
  of '*': return CSSToken(t: cttStar)
  of '~': return CSSToken(t: cttTilde)
  of '|': return CSSToken(t: cttPipe)
  of '^': return CSSToken(t: cttCaret)
  of '$': return CSSToken(t: cttDollar)
  of '=': return CSSToken(t: cttEquals)
  of '!': return CSSToken(t: cttBang)
  of '&': return CSSToken(t: cttAnd)
  else:
    dec n
    return iq.consumeDelimToken(n)

proc tokenPair*(t: CSSTokenType): CSSTokenType =
  case t
  of cttLparen, cttFunction: return cttRparen
  of cttLbracket: return cttRbracket
  of cttLbrace: return cttRbrace
  else: return t

# iq *must* be NUL-terminated, because parseFloat32 relies on it.
proc initCSSParser*(iq: sink Str): CSSParser =
  CSSParser(iq: iq)

proc initCSSParser*(toks: openArray[CSSToken]): CSSParser =
  return CSSParser(toks: @toks)

# Destroys `toks'.
proc initCSSParserSink*(toks: var seq[CSSToken]): CSSParser =
  return CSSParser(toks: move(toks))

proc initCSSDeclaration*(name: Str): Opt[CSSDeclaration] =
  if name.startsWith("--"):
    return ok(CSSDeclaration(
      t: cdtVariable,
      v: name.toOpenArray(2, name.high).toAtom()
    ))
  let p = ?anyPropertyType(name.toOpenArray())
  ok(CSSDeclaration(t: cdtProperty, p: p))

proc peekToken*(ctx: var CSSParser): lent CSSToken =
  if ctx.at >= ctx.toks.len:
    var i = ctx.i
    chaAssert ctx.iq.toOpenArray().nextToken(i)
    ctx.toks.add(ctx.iq.toOpenArray().consume(i))
    ctx.i = i
  return ctx.toks[ctx.at]

proc consume*(ctx: var CSSParser): lent CSSToken =
  let at = ctx.at
  if at >= ctx.toks.len:
    var i = ctx.i
    chaAssert ctx.iq.toOpenArray().nextToken(i)
    ctx.toks.add(ctx.iq.toOpenArray().consume(i))
    ctx.i = i
  inc ctx.at
  return ctx.toks[at]

proc seekToken*(ctx: var CSSParser) =
  if ctx.at < ctx.toks.len:
    inc ctx.at
  else:
    discard ctx.consume()

proc has*(ctx: var CSSParser): bool =
  return ctx.at < ctx.toks.len or ctx.iq.toOpenArray().nextToken(ctx.i)

proc peekTokenType*(ctx: var CSSParser): CSSTokenType =
  ctx.peekToken().t

proc peekIdentNoCase*(ctx: var CSSParser; s: openArray[char]): bool =
  ctx.peekTokenType() == cttIdent and ctx.peekToken().s.equalsIgnoreCase(s)

proc peekFunction*(ctx: var CSSParser; ft: CSSFunctionType): bool =
  ctx.peekTokenType() == cttFunction and ctx.peekToken().ft == ft

proc consumeInt*(ctx: var CSSParser): Opt[int32] =
  let tok = ctx.peekToken()
  if tok.t != cttNumber or ctfInteger notin tok.flags:
    return err()
  ok(ctx.consume().inum)

proc skipBlanks*(ctx: var CSSParser) =
  while ctx.has() and ctx.peekTokenType() == cttWhitespace:
    ctx.seekToken()

proc skipBlanksCheckHas*(ctx: var CSSParser): Opt[void] =
  ctx.skipBlanks()
  if not ctx.has():
    return err()
  ok()

proc skipBlanksCheckDone*(ctx: var CSSParser): Opt[void] =
  ctx.skipBlanks()
  if ctx.has():
    return err()
  ok()

proc checkFunctionEnd*(ctx: var CSSParser): Opt[void] =
  if ctx.skipBlanksCheckDone().isOk:
    return ok()
  if ctx.peekTokenType() != cttRparen:
    return err()
  ctx.seekToken()
  ok()

proc addComponentValue*(ctx: var CSSParser; toks: var seq[CSSToken]) =
  var tok = ctx.consume()
  let t = tok.t
  toks.add(move(tok))
  if (let pair = t.tokenPair; pair != t):
    while ctx.has():
      let t = ctx.peekTokenType()
      ctx.addComponentValue(toks)
      if t == pair:
        break

proc addUntil*(ctx: var CSSParser; tt: CSSTokenType; toks: var seq[CSSToken]):
    Opt[CSSToken] =
  while ctx.has():
    if ctx.peekTokenType() == tt:
      return ok(ctx.consume())
    ctx.addComponentValue(toks)
  err()

proc addUntil(ctx: var CSSParser; tt: set[CSSTokenType];
    toks: var seq[CSSToken]): Opt[CSSToken] =
  while ctx.has():
    if ctx.peekTokenType() in tt:
      return ok(ctx.consume())
    ctx.addComponentValue(toks)
  err()

proc skipUntil(ctx: var CSSParser; t: CSSTokenType) =
  while ctx.has():
    let it = ctx.peekTokenType()
    ctx.seek()
    if it == t:
      break

proc skipFunction*(ctx: var CSSParser) =
  ctx.skipUntil(cttRparen)

proc seek*(ctx: var CSSParser) =
  let tok = ctx.consume()
  let pair = tok.t.tokenPair
  if pair != tok.t:
    ctx.skipUntil(pair)

proc addPreludeComponentValue(ctx: var CSSParser;
    parentSels: openArray[CSSToken]; andSeen: var bool;
    toks: var seq[CSSToken]) =
  var tok = ctx.consume()
  let t = tok.t
  if parentSels.len > 0 and t == cttAnd:
    toks.add(CSSToken(t: cttColon))
    toks.add(cssFunctionToken(cftIs))
    toks.add(parentSels)
    toks.add(CSSToken(t: cttRparen))
    andSeen = true
  else:
    toks.add(move(tok))
    if (let pair = t.tokenPair; pair != t):
      while ctx.has():
        let t = ctx.peekTokenType()
        ctx.addPreludeComponentValue(parentSels, andSeen, toks)
        if t == pair:
          break

proc addPrelude(ctx: var CSSParser; parentSels: openArray[CSSToken];
    nested, semi: bool; andSeen: var bool; toks: var seq[CSSToken]):
    Opt[void] =
  while ctx.has():
    let tt = ctx.peekTokenType()
    if tt == cttLbrace:
      ctx.seekToken()
      return ok()
    if semi and tt == cttSemicolon:
      return err()
    if tt == cttRbrace and nested:
      return err()
    ctx.addPreludeComponentValue(parentSels, andSeen, toks)
  err()

proc consumeQualifiedRule2(ctx: var CSSParser; prelude: var seq[CSSToken];
    nested, semi: bool; parentSels: openArray[CSSToken]): Opt[CSSQualifiedRule] =
  var prelude = move(prelude)
  var andSeen: bool
  ?ctx.addPrelude(parentSels, nested, semi, andSeen, prelude)
  if not andSeen and parentSels.len > 0:
    var prelude2 = @parentSels
    if parentSels[^1].t != cttWhitespace:
      prelude2.add(CSSToken(t: cttWhitespace))
    prelude2.add(prelude)
    prelude = move(prelude2)
  let r = CSSQualifiedRule()
  r.decls = ctx.consumeDeclarations(nested = true, prelude)
  r.sels = parseSelectorsConsume(prelude)
  ok(r)

proc consumeQualifiedRule(ctx: var CSSParser; nested: bool;
    parentSels: openArray[CSSToken]): Opt[CSSQualifiedRule] =
  var prelude: seq[CSSToken]
  ctx.consumeQualifiedRule2(prelude, nested, semi = false, parentSels)

proc skipDeclaration(ctx: var CSSParser) =
  while ctx.has():
    let it = ctx.peekTokenType()
    if it == cttRbrace:
      break
    ctx.seek()
    if it == cttSemicolon:
      break

proc consumeDeclaration2(ctx: var CSSParser; name: Str): Opt[CSSDeclaration] =
  let x = initCSSDeclaration(name)
  if x.isErr:
    ctx.skipDeclaration()
    return err()
  var decl = x.get
  ctx.seekToken()
  ctx.skipBlanks()
  var lastTokIdx1 = -1
  var lastTokIdx2 = -1
  var hasVar = false
  while ctx.has():
    case ctx.peekTokenType()
    of cttSemicolon:
      ctx.seekToken()
      break
    of cttWhitespace:
      discard
    of cttRbrace:
      break
    else:
      lastTokIdx1 = lastTokIdx2
      lastTokIdx2 = decl.value.len
    let olen = decl.value.len
    ctx.addComponentValue(decl.value)
    for it in decl.value.toOpenArray(olen, decl.value.high):
      if it.t == cttFunction and it.ft == cftVar:
        hasVar = true
        break
  decl.hasVar = hasVar
  if lastTokIdx1 >= 0 and lastTokIdx2 >= 0:
    let lastTok1 = decl.value[lastTokIdx1]
    let lastTok2 = decl.value[lastTokIdx2]
    if lastTok1.t == cttBang and
        lastTok2.t == cttIdent and lastTok2.s.equalsIgnoreCase("important"):
      decl.value.setLen(lastTokIdx1)
      decl.f = cifImportant
  while decl.value.len > 0 and decl.value[^1].t == cttWhitespace:
    decl.value.setLen(decl.value.len - 1)
  ok(move(decl))

#TODO for supports
proc consumeDeclaration(ctx: var CSSParser): Opt[CSSDeclaration] {.used.} =
  let tok = ctx.consume()
  ?ctx.skipBlanksCheckHas()
  if ctx.peekTokenType() != cttColon:
    ctx.skipDeclaration()
    return err()
  ctx.consumeDeclaration2(tok.s)

proc consumeAtRule(ctx: var CSSParser): CSSAtRule =
  let name = ctx.consume().at
  let rule = CSSAtRule(name: name)
  if found := ctx.addUntil({cttSemicolon, cttLbrace}, rule.prelude):
    if found.t == cttLbrace:
      rule.hasBlock = true
      while ctx.has():
        let t = ctx.peekTokenType()
        if t == cttRbrace:
          ctx.seek()
          break
        ctx.addComponentValue(rule.oblock)
  rule

proc consumeDeclarations(ctx: var CSSParser; nested: bool;
    parentSels: openArray[CSSToken]): seq[CSSDeclaration] =
  var decls: seq[CSSDeclaration] = @[]
  var valid = not nested
  while ctx.has():
    case ctx.peekTokenType()
    of cttWhitespace, cttSemicolon:
      ctx.seekToken()
    of cttAtKeyword:
      discard ctx.consumeAtRule()
    of cttRbrace:
      ctx.seekToken()
      if nested:
        valid = true
        break
    of cttIdent:
      var tok = ctx.consume()
      var blank = false
      if ctx.has() and ctx.peekTokenType() == cttWhitespace:
        blank = true
        ctx.seekToken()
      if ctx.has() and ctx.peekTokenType() == cttColon:
        if decl := ctx.consumeDeclaration2(tok.s):
          decls.add(move(decl))
      elif nested:
        var prelude: seq[CSSToken] = @[move(tok)]
        if blank:
          prelude.add(CSSToken(t: cttWhitespace))
        if rule := ctx.consumeQualifiedRule2(prelude, nested = true,
            semi = true, parentSels):
          decls.add(CSSDeclaration(t: cdtNestedRule, r: rule))
      else:
        # Note: I don't think the branch on nested matches the spec, but
        # this is what others seem to implement.
        ctx.skipDeclaration()
    else:
      if rule := ctx.consumeQualifiedRule(nested = true, parentSels):
        decls.add(CSSDeclaration(t: cdtNestedRule, r: rule))
  if not valid:
    decls.setLen(0)
  decls

proc consumeRule(ctx: var CSSParser; topLevel: bool): Opt[CSSRule] =
  ?ctx.skipBlanksCheckHas()
  let t = ctx.peekTokenType()
  if t == cttAtKeyword:
    let at = ctx.consumeAtRule()
    if at != nil:
      return ok(CSSRule(t: crtAt, at: at))
  elif topLevel and t in {cttCdo, cttCdc}:
    ctx.seekToken()
    return err()
  let qualified = ?ctx.consumeQualifiedRule(nested = false, [])
  ok(CSSRule(t: crtQualified, qualified: qualified))

iterator parseListOfRules*(ctx: var CSSParser; topLevel: bool):
    CSSRule {.inline.} =
  while ctx.has():
    if rule := ctx.consumeRule(topLevel):
      yield rule

proc parseDeclarations*(iq: sink Str): seq[CSSDeclaration] =
  var ctx = initCSSParser(iq)
  return ctx.consumeDeclarations(nested = false, [])

proc parseComponentValues*(iq: sink CSSOMString): seq[CSSToken] =
  var ctx = initCSSParser(iq)
  var toks: seq[CSSToken] = @[]
  while ctx.has():
    toks.add(ctx.consume())
  toks

proc consumeImports*(ctx: var CSSParser): seq[CSSAtRule] =
  var rules: seq[CSSAtRule] = @[]
  while ctx.has():
    case ctx.peekTokenType()
    of cttWhitespace:
      ctx.seekToken()
    of cttAtKeyword:
      let rule = ctx.consumeAtRule()
      if rule.name != cartImport or rule.oblock.len > 0:
        break
      rules.add(rule)
    else:
      break
  rules

type AnBIdent = enum
  abiOdd = "odd"
  abiEven = "even"
  abiN = "n"
  abiDashN = "-n"
  abiNDash = "n-"
  abiDashNDash = "-n-"

proc isInteger(tok: CSSToken): bool =
  tok.t == cttNumber and ctfInteger in tok.flags

proc isUnsignedInteger(tok: CSSToken): bool =
  tok.isInteger() and ctfSign notin tok.flags

proc parseAnB(ctx: var CSSParser): Opt[CSSAnB] =
  ?ctx.skipBlanksCheckHas()
  var tok = ctx.peekToken()
  let isPlus = tok.t == cttPlus
  let noPlus = if not isPlus: Opt[void].ok() else: Opt[void].err()
  if isPlus:
    ctx.seekToken()
    tok = ctx.peekToken()
  case tok.t
  of cttIdent:
    ctx.seekToken()
    if x := parseEnumNoCase[AnBIdent](tok.s):
      case x
      of abiOdd:
        ?noPlus
        return ok((2i32, 1i32))
      of abiEven:
        ?noPlus
        return ok((2i32, 0i32))
      of abiN:
        if ctx.skipBlanksCheckDone().isOk:
          return ok((1i32, 0i32))
        let tok2 = ctx.peekToken()
        if tok2.t in {cttPlus, cttMinus}:
          ctx.seekToken()
          let sign = if tok2.t == cttPlus: 1i32 else: -1i32
          ?ctx.skipBlanksCheckHas()
          let tok3 = ctx.peekToken()
          if not tok3.isUnsignedInteger():
            return ok((1i32, 0i32))
          ctx.seekToken()
          return ok((1i32, sign * tok3.inum))
        elif tok2.isInteger():
          if ctfInteger notin tok2.flags:
            return ok((1i32, 0i32))
          ctx.seekToken()
          return ok((1i32, tok2.inum))
        else:
          return ok((1i32, 0i32))
      of abiDashN:
        ?noPlus
        if ctx.skipBlanksCheckDone().isOk:
          return ok((-1i32, 0i32))
        let tok2 = ctx.peekToken()
        if tok2.t in {cttPlus, cttMinus}:
          ctx.seekToken()
          let sign = if tok2.t == cttPlus: 1i32 else: -1i32
          ?ctx.skipBlanksCheckHas()
          let tok3 = ctx.peekToken()
          if not tok3.isUnsignedInteger():
            return ok((-1i32, 0i32))
          ctx.seekToken()
          return ok((-1i32, sign * tok3.inum))
        elif tok2.isInteger():
          ctx.seekToken()
          return ok((-1i32, tok2.inum))
        else:
          return ok((-1i32, 0i32))
      of abiNDash:
        ?ctx.skipBlanksCheckHas()
        let tok2 = ctx.peekToken()
        if not tok2.isUnsignedInteger():
          return err()
        ctx.seekToken()
        return ok((1i32, -tok2.inum))
      of abiDashNDash:
        ?noPlus
        ?ctx.skipBlanksCheckHas()
        let tok2 = ctx.peekToken()
        if not tok2.isUnsignedInteger():
          return err()
        ctx.seekToken()
        return ok((-1i32, -tok2.inum))
    elif tok.s.startsWithIgnoreCase("n-"):
      let n = ?parseInt32(tok.s.toOpenArray(2, tok.s.high))
      return ok((1i32, n))
    elif tok.s.startsWithIgnoreCase("-n-"):
      ?noPlus
      let n = ?parseInt32(tok.s.toOpenArray(2, tok.s.high))
      return ok((-1i32, -n))
    else:
      return err()
  of cttNumber:
    if ctfInteger notin tok.flags:
      return err()
    ctx.seekToken()
    ?noPlus
    # <integer>
    return ok((0i32, tok.inum))
  of cttDimension:
    if ctfInteger notin tok.flags:
      return err()
    ctx.seekToken()
    ?noPlus
    case tok.dt
    of cdtN:
      # <n-dimension>
      if ctx.skipBlanksCheckDone().isOk:
        return ok((tok.inum, 0i32))
      let tok2 = ctx.peekToken()
      if tok2.t in {cttPlus, cttMinus}:
        ctx.seekToken()
        let sign = if tok2.t == cttPlus: 1i32 else: -1i32
        ?ctx.skipBlanksCheckHas()
        let tok3 = ctx.peekToken()
        if not tok3.isUnsignedInteger():
          return ok((tok.inum, 0i32))
        ctx.seekToken()
        return ok((tok.inum, sign * tok3.inum))
      elif tok2.isInteger():
        ctx.seekToken()
        return ok((tok.inum, tok2.inum))
      else:
        return ok((tok.inum, 0i32))
    of cdtNDash:
      # <ndash-dimension>
      ?ctx.skipBlanksCheckHas()
      let tok2 = ctx.peekToken()
      if not tok2.isUnsignedInteger():
        return err()
      ctx.seekToken()
      return ok((tok.inum, -tok2.inum))
    of cdtUnknown:
      if tok.s.startsWithIgnoreCase("n-"):
        # <ndashdigit-dimension>
        let n = ?parseInt32(tok.s.toOpenArray(2, tok.s.high))
        return ok((tok.inum, n))
      return err()
    else:
      return err()
  else:
    return err()

iterator items*(csel: CompoundSelector): Selector {.inline.} =
  var it = csel.head
  while it != nil:
    yield it
    it = it.next

iterator ritems*(cxsel: ComplexSelector): lent CompoundSelector {.inline.} =
  for csel in cxsel.csels.ritems:
    yield csel

proc `[]`*(cxsel: ComplexSelector; i: int): lent CompoundSelector {.inline.} =
  return cxsel.csels[i]

proc `[]`*(cxsel: ComplexSelector; i: BackwardsIndex): lent CompoundSelector
    {.inline.} =
  return cxsel[cxsel.csels.len - int(i)]

proc `[]`*(cxsel: var ComplexSelector; i: BackwardsIndex): var CompoundSelector
    {.inline.} =
  return cxsel.csels[i]

proc len*(cxsel: ComplexSelector): int {.inline.} =
  return cxsel.csels.len

iterator items*(cxsel: ComplexSelector): lent CompoundSelector {.inline.} =
  for it in cxsel.csels:
    yield it

proc add(buf: var Growbuf; nthChild: CSSNthChild) =
  buf.addM(nthChild.anb.A, 'n', nthChild.anb.B)
  if nthChild.ofsels.len != 0:
    buf &= " of "
    buf &= nthChild.ofsels

proc add(buf: var Growbuf; sel: Selector) =
  case sel.t
  of stType: buf &= sel.atom
  of stId: buf.addM("#", sel.atom.toStr())
  of stAttr:
    let rel = case sel.rel.t
    of rtExists: cstring""
    of rtEquals: "="
    of rtToken: "~="
    of rtBeginDash: "|="
    of rtStartsWith: "^="
    of rtEndsWith: "$="
    of rtContains: "*="
    let flag = case sel.rel.flag
    of rfNone: cstring""
    of rfI: " i"
    of rfS: " s"
    buf.addM('[', sel.atom.toStr(), rel, sel.value, flag, ']')
  of stClass: buf.addM('.', sel.atom.toStr())
  of stUniversal: buf &= '*'
  of stPseudoClass: buf.addM(':', sel.pc)
  of stIs, stNot, stWhere, stHost:
    buf.addM(':', sel.t, '(')
    buf &= sel.fsels
    buf &= ')'
  of stLang: buf.addM(":lang(", sel.value, ')')
  of stNthChild, stNthLastChild:
    buf.addM(':', sel.t, '(')
    buf &= sel.nthChild
    buf &= ')'

proc add(buf: var Growbuf; sels: CompoundSelector) =
  for sel in sels:
    buf &= sel

proc add(buf: var Growbuf; cxsel: ComplexSelector) =
  for sels in cxsel:
    buf &= sels
    case sels.ct
    of ctDescendant: buf &= ' '
    of ctChild: buf &= " > "
    of ctNextSibling: buf &= " + "
    of ctSubsequentSibling: buf &= " ~ "
    of ctNone: discard
  if cxsel.pseudo != peNone:
    buf.addM("::", cxsel.pseudo)

proc add(buf: var Growbuf; slist: SelectorList) =
  var s = false
  for cxsel in slist:
    if s:
      buf &= ", "
    buf &= cxsel
    s = true

proc getSpecificity(sel: Selector): uint =
  case sel.t
  of stId: return 1000000
  of stClass, stAttr, stPseudoClass, stLang: return 1000
  of stType: return 1
  of stUniversal, stWhere: return 0
  of stIs, stNot:
    var best = 0u
    for child in sel.fsels:
      let s = child.specificity
      if s > best:
        best = s
    return best
  of stHost:
    return sel.host.specificity
  of stNthChild, stNthLastChild:
    var best = 0u
    if sel.nthChild.ofsels.len != 0:
      for child in sel.nthChild.ofsels:
        let s = child.specificity
        if s > best:
          best = s
    return 1000 + best

proc consume(state: var SelectorParser): CSSToken =
  state.ctx.consume()

proc has(state: var SelectorParser): bool =
  return not state.failed and state.ctx.has()

proc peekToken(state: var SelectorParser): lent CSSToken =
  return state.ctx.peekToken()

proc peekTokenType(state: var SelectorParser): CSSTokenType =
  return state.ctx.peekTokenType()

proc seekToken(state: var SelectorParser) =
  state.ctx.seekToken()

template fail() =
  state.failed = true
  return

proc skipUntil(state: var SelectorParser; t: CSSTokenType) =
  state.ctx.skipUntil(t)

proc skipFunction(state: var SelectorParser) =
  state.ctx.skipFunction()

proc skipBlanks(state: var SelectorParser) =
  state.ctx.skipBlanks()

# Functions that may contain other selectors, functions, etc.
proc parseRecursiveSelectorFunction(state: var SelectorParser;
    t: SelectorTypeRecursive; forgiving: bool): Selector =
  let onested = state.nested
  state.nested = true
  let fun = Selector(
    t: t,
    fsels: state.parseSelectorList(forgiving)
  )
  state.skipFunction()
  state.nested = onested
  if fun.fsels.len == 0: fail
  return fun

proc parseHost(state: var SelectorParser): Selector =
  let onested = state.nested
  state.nested = true
  var pseudo = peNone
  var specificity: uint
  var classOut: CAtom
  let head = state.parseCompoundSelector(pseudo, specificity, classOut)
  state.skipFunction()
  state.nested = onested
  if head == nil or pseudo != peNone: fail
  let host = HostSelector(
    csel: CompoundSelector(head: head),
    specificity: specificity + 1000
  )
  Selector(t: stHost, host: host)

proc parseNthChild(state: var SelectorParser; t: SelectorTypeNthChild):
    Selector =
  let x = state.ctx.parseAnB()
  if x.isErr:
    state.skipFunction()
    fail
  let anb = x.get
  state.skipBlanks()
  if not state.has() or state.peekTokenType() == cttRparen:
    state.skipFunction()
    return Selector(t: t, nthChild: CSSNthChild(anb: anb))
  let lasttok = state.consume()
  if lasttok.t != cttIdent or not lasttok.s.equalsIgnoreCase("of"):
    state.skipFunction()
    fail
  state.skipBlanks()
  if not state.has() or state.peekTokenType() == cttRparen:
    state.skipFunction()
    fail
  let onested = state.nested
  state.nested = true
  let sel = Selector(
    t: t,
    nthChild: CSSNthChild(
      anb: anb,
      ofsels: state.parseSelectorList(forgiving = false)
    )
  )
  state.skipFunction()
  state.nested = onested
  if sel.nthChild.ofsels.len == 0: fail
  return sel

proc parseLang(state: var SelectorParser): Selector =
  state.skipBlanks()
  if not state.has(): fail
  let tok = state.consume()
  let b = tok.t != cttIdent or not state.has() or
    state.peekTokenType() != cttRparen
  state.skipFunction()
  if b: fail
  return Selector(t: stLang, value: tok.s)

proc parseSelectorFunction(state: var SelectorParser; ft: CSSFunctionType):
    Selector =
  return case ft
  of cftNot:
    state.parseRecursiveSelectorFunction(stNot, forgiving = false)
  of cftIs:
    state.parseRecursiveSelectorFunction(stIs, forgiving = true)
  of cftWhere:
    state.parseRecursiveSelectorFunction(stWhere, forgiving = true)
  of cftHost:
    state.parseHost()
  of cftNthChild:
    state.parseNthChild(stNthChild)
  of cftNthLastChild:
    state.parseNthChild(stNthLastChild)
  of cftLang:
    state.parseLang()
  else: fail

proc parsePseudoSelector(state: var SelectorParser;
    pseudoElement: var PseudoElement): Selector =
  result = nil
  if not state.has(): fail
  let tok = state.consume()
  pseudoElement = peNone
  case tok.t
  of cttIdent:
    if tok.s.equalsIgnoreCase("before"):
      pseudoElement = peBefore
      # fall through
    elif tok.s.equalsIgnoreCase("after"):
      pseudoElement = peAfter
      # fall through
    elif pc := parseEnumNoCase[PseudoClass](tok.s):
      return Selector(t: stPseudoClass, pc: pc)
    else:
      fail
  of cttColon:
    if not state.has(): fail
    let tok = state.consume()
    if tok.t != cttIdent: fail
    pseudoElement = parseEnumNoCase[PseudoElement](tok.s).get(peNone)
    if pseudoElement == peNone:
      fail
    # fall through
  of cttFunction:
    return state.parseSelectorFunction(tok.ft)
  else: fail
  state.skipBlanks()
  if state.nested or state.has() and state.peekTokenType() != cttComma: fail

const CaseInsensitiveAttr = [
  satAccept, satAcceptCharset, satAlign, satAlink, satAxis, satBgcolor,
  satCharset, satChecked, satClear, satCodetype, satColor, satCompact,
  satDeclare, satDefer, satDir, satDirection, satDisabled, satEnctype, satFace,
  satFrame, satHreflang, satHttpEquiv, satLang, satLanguage, satLink, satMedia,
  satMethod, satMultiple, satNohref, satNoresize, satNoshade, satNowrap,
  satReadonly, satRel, satRev, satRules, satScope, satScrolling, satSelected,
  satShape, satTarget, satText, satType, satValign, satValuetype, satVlink
]

proc parseAttributeSelector(state: var SelectorParser): Selector =
  state.skipBlanks()
  if not state.has() or state.peekTokenType() == cttRbracket:
    state.skipUntil(cttRbracket)
    fail
  let attrToken = state.consume()
  if attrToken.t != cttIdent:
    state.skipUntil(cttRbracket)
    fail
  let attr = attrToken.s.toAtomLower()
  state.skipBlanks()
  if not state.has(): fail
  let delim = state.consume()
  if delim.t == cttRbracket:
    return Selector(
      t: stAttr,
      atom: attr,
      rel: SelectorRelation(t: rtExists)
    )
  let rel = case delim.t
  of cttTilde: rtToken
  of cttPipe: rtBeginDash
  of cttCaret: rtStartsWith
  of cttDollar: rtEndsWith
  of cttStar: rtContains
  of cttEquals: rtEquals
  else:
    state.skipUntil(cttRbracket)
    fail
  if rel != rtEquals:
    if not state.has(): fail
    let delim = state.consume()
    if delim.t != cttEquals:
      if delim.t != cttRbracket:
        state.skipUntil(cttRbracket)
      fail
  state.skipBlanks()
  if not state.has(): fail
  let value = state.consume()
  if value.t notin {cttIdent, cttString}:
    if value.t != cttRbracket:
      state.skipUntil(cttRbracket)
    fail
  state.skipBlanks()
  var flag = if attr.toStaticAtom() in CaseInsensitiveAttr: rfNone else: rfS
  if state.has() and state.peekTokenType() != cttRbracket:
    let delim = state.consume()
    if delim.t != cttIdent:
      state.skipUntil(cttRbracket)
      fail
    if delim.s.equalsIgnoreCase("i"):
      flag = rfI
    elif delim.s.equalsIgnoreCase("s"):
      flag = rfS
  if not state.has() or state.consume().t != cttRbracket:
    state.skipUntil(cttRbracket)
    fail
  return Selector(
    t: stAttr,
    atom: attr,
    value: value.s,
    rel: SelectorRelation(t: rel, flag: flag)
  )

proc parseClassSelector(state: var SelectorParser): Selector =
  if not state.has(): fail
  let tok = state.consume()
  if tok.t != cttIdent: fail
  Selector(t: stClass, atom: tok.s.toAtom())

# returns head
proc parseCompoundSelector(state: var SelectorParser;
    pseudoElement: var PseudoElement; specificityOut: var uint;
    classOut: var CAtom): Selector =
  var head: Selector = nil
  var tail: Selector = nil
  var specificity = 0u
  while state.has():
    let tok = state.peekToken()
    var sel: Selector
    case tok.t
    of cttIdent:
      state.seekToken()
      sel = Selector(t: stType, atom: tok.s.toAtomLower())
    of cttColon:
      state.seekToken()
      sel = state.parsePseudoSelector(pseudoElement)
    of cttHash:
      state.seekToken()
      if ctfId notin tok.flags:
        fail
      sel = Selector(t: stId, atom: tok.s.toAtom())
    of cttDot:
      state.seekToken()
      sel = state.parseClassSelector()
      if sel != nil:
        classOut = sel.atom
    of cttStar:
      state.seekToken()
      sel = Selector(t: stUniversal)
    of cttLbracket:
      state.seekToken()
      sel = state.parseAttributeSelector()
    of cttRparen:
      if not state.nested: fail
      break
    of cttComma, cttPlus, cttGt, cttTilde, cttWhitespace:
      break
    else: fail
    if sel != nil:
      if head == nil:
        head = sel
      else:
        tail.next = sel
      tail = sel
      specificity += sel.getSpecificity()
  specificityOut = specificity
  head

proc parseComplexSelector(state: var SelectorParser): ComplexSelector =
  var pseudo = peNone
  result = ComplexSelector()
  var prevClass = CAtomNull
  while true:
    state.skipBlanks()
    var specificity: uint
    var class = CAtomNull
    let head = state.parseCompoundSelector(pseudo, specificity, class)
    if state.failed:
      break
    if head == nil and pseudo == peNone: fail
    result.specificity += specificity
    result.csels.add(CompoundSelector(head: head))
    if not state.has() or state.nested and state.peekTokenType() == cttRparen:
      break # finish
    let tok = state.consume()
    var ct = ctNone
    case tok.t
    of cttGt: ct = ctChild
    of cttPlus: ct = ctNextSibling
    of cttTilde: ct = ctSubsequentSibling
    of cttWhitespace:
      if not state.has() or state.peekTokenType() == cttComma or
          state.nested and state.peekTokenType() == cttRparen:
        break # skip trailing whitespace
      elif state.peekTokenType() in {cttGt, cttPlus, cttTilde}:
        case state.consume().t
        of cttGt: ct = ctChild
        of cttPlus: ct = ctNextSibling
        else: ct = ctSubsequentSibling # cttTilde
      else:
        ct = ctDescendant
    of cttComma:
      break # finish
    else: fail
    # save a necessary ancestor class, in the hope that we can use it to
    # skip some backwards tree traversals.
    # a) limit the scope of the query, so that different descendants in the
    #    same tree are caught
    # b) stick to descendant combinators as they are very slow, but also
    #    cache child when we only have that
    if ct == ctDescendant:
      if class != CAtomNull:
        prevClass = move(class)
    elif ct == ctChild:
      if prevClass == CAtomNull:
        prevClass = move(class)
    result[^1].ct = ct
  if result.len == 0 or result[^1].ct != ctNone:
    fail
  result.pseudo = pseudo
  result.ancestorClass = prevClass
  if pseudo != peNone: # pseudo-elements have a specificity of 1
    inc result.specificity

proc parseSelectorList(state: var SelectorParser; forgiving: bool):
    SelectorList =
  var res: SelectorList = @[]
  while true:
    if not state.has() or state.nested and state.peekTokenType() == cttRparen:
      break
    let csel = state.parseComplexSelector()
    if state.failed:
      if not forgiving:
        return @[]
      # forgiving is always nested
      chaAssert state.nested
      state.failed = false
      while state.has():
        case state.peekTokenType()
        of cttComma:
          state.seekToken()
          break
        of cttRparen: break
        else: state.ctx.seek()
    else:
      res.add(csel)
  res.sort(proc(a, b: ComplexSelector): int =
    cmp(a.specificity, b.specificity), Descending)
  move(res)

proc parseSelectorsConsume(toks: var seq[CSSToken]): SelectorList =
  var state = SelectorParser(ctx: initCSSParserSink(toks))
  state.parseSelectorList(forgiving = false)

proc parseSelectors*(iq: sink Str): SelectorList =
  var state = SelectorParser(ctx: initCSSParser(iq))
  state.parseSelectorList(forgiving = false)

{.pop.} # raises: []
