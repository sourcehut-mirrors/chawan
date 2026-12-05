{.push raises: [].}

import std/algorithm
import std/macros
import std/math

import config/conftypes
import css/color
import css/cssparser
import css/lunit
import html/catom
import utils/assert
import utils/chahash
import utils/cowstr
import utils/dtoawrap
import utils/opt
import utils/tabutil
import utils/twtstr

type
  CSSValueType = enum
    cvtAlignItems = "alignItems"
    cvtAlignSelf = "alignSelf"
    cvtBgcolorIsCanvas = "bgcolorIsCanvas"
    cvtBorderCollapse = "borderCollapse"
    cvtBorderStyle = "borderStyle"
    cvtBoxSizing = "boxSizing"
    cvtCaptionSide = "captionSide"
    cvtClear = "clear"
    cvtColor = "color"
    cvtContent = "content"
    cvtCounterSet = "counterSet"
    cvtDisplay = "display"
    cvtFlexDirection = "flexDirection"
    cvtFlexWrap = "flexWrap"
    cvtFloat = "float"
    cvtFontStyle = "fontStyle"
    cvtImage = "image"
    cvtInteger = "integer"
    cvtJustifyContent = "justifyContent"
    cvtLength = "length"
    cvtLineWidth = "lineWidth"
    cvtListStylePosition = "listStylePosition"
    cvtListStyleType = "listStyleType"
    cvtNumber = "number"
    cvtOverflow = "overflow"
    cvtPosition = "position"
    cvtQuotes = "quotes"
    cvtTextAlign = "textAlign"
    cvtTextDecoration = "textDecoration"
    cvtTextTransform = "textTransform"
    cvtVerticalAlign = "verticalAlign"
    cvtVisibility = "visibility"
    cvtWhiteSpace = "whiteSpace"
    cvtWordBreak = "wordBreak"
    cvtZIndex = "zIndex"

  CSSGlobalType* = enum
    cgtInitial = "initial"
    cgtInherit = "inherit"
    cgtRevert = "revert"
    cgtUnset = "unset"

  CSSDisplay* = enum
    DisplayInline = "inline"
    DisplayNone = "none"
    DisplayBlock = "block"
    DisplayListItem = "list-item"
    DisplayInlineBlock = "inline-block"
    DisplayTable = "table"
    DisplayInlineTable = "inline-table"
    DisplayTableRowGroup = "table-row-group"
    DisplayTableHeaderGroup = "table-header-group"
    DisplayTableFooterGroup = "table-footer-group"
    DisplayTableColumnGroup = "table-column-group"
    DisplayTableRow = "table-row"
    DisplayTableColumn = "table-column"
    DisplayTableCell = "table-cell"
    DisplayTableCaption = "table-caption"
    DisplayFlowRoot = "flow-root"
    DisplayFlex = "flex"
    DisplayInlineFlex = "inline-flex"
    DisplayGrid = "grid"
    DisplayInlineGrid = "inline-grid"
    # multi-word displays (must come after inline-grid)
    DisplayInlineListItem = "inline list-item"
    DisplayFlowRootListItem = "flow-root list-item"
    DisplayInlineBlockListItem = "inline flow-root list-item"
    # internal, for layout
    DisplayTableWrapper = ""
    DisplayMarker = ""
    DisplayImageBlock = ""
    DisplayImageInline = ""

  CSSWhiteSpace* = enum
    WhiteSpaceNormal = "normal"
    WhiteSpaceNowrap = "nowrap"
    WhiteSpacePre = "pre"
    WhiteSpacePreLine = "pre-line"
    WhiteSpacePreWrap = "pre-wrap"

  CSSFontStyle* = enum
    FontStyleNormal = "normal"
    FontStyleItalic = "italic"
    FontStyleOblique = "oblique"

  CSSPosition* = enum
    PositionStatic = "static"
    PositionRelative = "relative"
    PositionAbsolute = "absolute"
    PositionFixed = "fixed"
    PositionSticky = "sticky"

  CSSTextDecoration* = enum
    TextDecorationNone = "none"
    TextDecorationUnderline = "underline"
    TextDecorationOverline = "overline"
    TextDecorationLineThrough = "line-through"
    TextDecorationBlink = "blink"
    TextDecorationReverse = "-cha-reverse"

  CSSWordBreak* = enum
    WordBreakNormal = "normal"
    WordBreakBreakAll = "break-all"
    WordBreakKeepAll = "keep-all"

  CSSListStyleType* = enum
    ListStyleTypeDisc = "disc"
    ListStyleTypeNone = "none"
    ListStyleTypeCircle = "circle"
    ListStyleTypeSquare = "square"
    ListStyleTypeDecimal = "decimal"
    ListStyleTypeDisclosureClosed = "disclosure-closed"
    ListStyleTypeDisclosureOpen = "disclosure-open"
    ListStyleTypeCjkEarthlyBranch = "cjk-earthly-branch"
    ListStyleTypeCjkHeavenlyStem = "cjk-heavenly-stem"
    ListStyleTypeLowerRoman = "lower-roman"
    ListStyleTypeUpperRoman = "upper-roman"
    ListStyleTypeLowerAlpha = "lower-alpha"
    ListStyleTypeUpperAlpha = "upper-alpha"
    ListStyleTypeLowerGreek = "lower-greek"
    ListStyleTypeHiragana = "hiragana"
    ListStyleTypeHiraganaIroha = "hiragana-iroha"
    ListStyleTypeKatakana = "katakana"
    ListStyleTypeKatakanaIroha = "katakana-iroha"
    ListStyleTypeJapaneseInformal = "japanese-informal"
    ListStyleTypeJapaneseFormal = "japanese-formal"
    ListStyleTypeHint = "-cha-hint"

  CSSVerticalAlign* = enum
    VerticalAlignBaseline = "baseline"
    VerticalAlignSub = "sub"
    VerticalAlignSuper = "super"
    VerticalAlignTextTop = "text-top"
    VerticalAlignTextBottom = "text-bottom"
    VerticalAlignMiddle = "middle"
    VerticalAlignTop = "top"
    VerticalAlignBottom = "bottom"
    VerticalAlignLength = "-cha-length"

  CSSTextAlign* = enum
    TextAlignStart = "start"
    TextAlignEnd = "end"
    TextAlignLeft = "left"
    TextAlignRight = "right"
    TextAlignCenter = "center"
    TextAlignJustify = "justify"
    TextAlignChaCenter = "-cha-center"
    TextAlignChaLeft = "-cha-left"
    TextAlignChaRight = "-cha-right"

  CSSListStylePosition* = enum
    ListStylePositionOutside = "outside"
    ListStylePositionInside = "inside"

  CSSCaptionSide* = enum
    CaptionSideTop = "top"
    CaptionSideBottom = "bottom"
    CaptionSideBlockStart = "block-start"
    CaptionSideBlockEnd = "block-end"

  CSSBorderCollapse* = enum
    BorderCollapseSeparate = "separate"
    BorderCollapseCollapse = "collapse"

  CSSContentType* = enum
    ContentString = "-cha-string"
    ContentCounter = "-cha-counter"
    ContentOpenQuote = "open-quote"
    ContentCloseQuote = "close-quote"
    ContentNoOpenQuote = "no-open-quote"
    ContentNoCloseQuote = "no-close-quote"

  CSSFloat* = enum
    FloatNone = "none"
    FloatLeft = "left"
    FloatRight = "right"

  CSSVisibility* = enum
    VisibilityVisible = "visible"
    VisibilityHidden = "hidden"
    VisibilityCollapse = "collapse"

  CSSBoxSizing* = enum
    BoxSizingContentBox = "content-box"
    BoxSizingBorderBox = "border-box"

  CSSClear* = enum
    ClearNone = "none"
    ClearLeft = "left"
    ClearRight = "right"
    ClearBoth = "both"
    ClearInlineStart = "inline-start"
    ClearInlineEnd = "inline-end"

  CSSTextTransform* = enum
    TextTransformNone = "none"
    TextTransformCapitalize = "capitalize"
    TextTransformUppercase = "uppercase"
    TextTransformLowercase = "lowercase"
    TextTransformFullWidth = "full-width"
    TextTransformFullSizeKana = "full-size-kana"
    TextTransformChaHalfWidth = "-cha-half-width"

  CSSFlexDirection* = enum
    FlexDirectionRow = "row"
    FlexDirectionRowReverse = "row-reverse"
    FlexDirectionColumn = "column"
    FlexDirectionColumnReverse = "column-reverse"

  CSSFlexWrap* = enum
    FlexWrapNowrap = "nowrap"
    FlexWrapWrap = "wrap"
    FlexWrapWrapReverse = "wrap-reverse"

  CSSOverflow* = enum
    OverflowVisible = "visible"
    OverflowHidden = "hidden"
    OverflowClip = "clip"
    OverflowScroll = "scroll"
    OverflowAuto = "auto"
    OverflowOverlay = "overlay"

  CSSBorderStyle* = enum
    BorderStyleNone = "none"
    BorderStyleHidden = "hidden"
    BorderStyleDotted = "dotted"
    BorderStyleDashed = "dashed"
    BorderStyleSolid = "solid"
    BorderStyleDouble = "double"
    BorderStyleGroove = "groove"
    BorderStyleRidge = "ridge"
    BorderStyleInset = "inset"
    BorderStyleOutset = "outset"
    BorderStyleBracket = "-cha-bracket"
    BorderStyleParen = "-cha-paren"
    BorderStyleHash = "-cha-hash"
    BorderStylePeriod = "-cha-period"

  CSSJustifyContent* = enum
    JustifyContentFlexStart = "flex-start"
    JustifyContentFlexEnd = "flex-end"
    JustifyContentCenter = "center"
    JustifyContentSpaceBetween = "space-between"
    JustifyContentSpaceAround = "space-around"

  CSSAlignSelf = enum
    AlignSelfAuto = "auto"
    AlignSelfStretch = "stretch"
    AlignSelfFlexStart = "flex-start"
    AlignSelfFlexEnd = "flex-end"
    AlignSelfCenter = "center"
    AlignSelfBaseline = "baseline"

  CSSAlignItems* = enum
    # assumed to match CSSAlignSelf besides auto
    AlignItemsStretch = "stretch"
    AlignItemsFlexStart = "flex-start"
    AlignItemsFlexEnd = "flex-end"
    AlignItemsCenter = "center"
    AlignItemsBaseline = "baseline"

type
  # CSSLength may represent:
  # * if isNaN(px) and isNaN(perc), the ident "auto"
  # * if px == 0, {npx} pixels
  # * if perc == 0, {perc} * the parent dimensions (*not* a percentage)
  # * otherwise, {npx} pixels + {perc}%
  CSSLength* = object
    npx*: float32
    perc*: float32

  CSSContent* = ref object
    case t*: CSSContentType
    of ContentString:
      s*: Str
    of ContentCounter:
      counter*: CAtom
      counterStyle*: CSSListStyleType
    else:
      discard
    next: CSSContent

  # nil -> auto
  CSSQuotes* = ref object
    qs*: seq[tuple[s, e: Str]]

  CSSCounterSet* = object
    name*: CAtom
    num*: int32

  CSSCounterSetList* = ref object
    s: seq[CSSCounterSet]

  CSSZIndex* = distinct int64

  CSSValueBit* {.union.} = object
    dummy*: uint8
    alignItems*: CSSAlignItems
    alignSelf*: CSSAlignSelf
    bgcolorIsCanvas*: bool
    borderCollapse*: CSSBorderCollapse
    borderStyle*: CSSBorderStyle
    boxSizing*: CSSBoxSizing
    captionSide*: CSSCaptionSide
    clear*: CSSClear
    display*: CSSDisplay
    flexDirection*: CSSFlexDirection
    flexWrap*: CSSFlexWrap
    float*: CSSFloat
    fontStyle*: CSSFontStyle
    justifyContent*: CSSJustifyContent
    listStylePosition*: CSSListStylePosition
    listStyleType*: CSSListStyleType
    overflow*: CSSOverflow
    position*: CSSPosition
    textAlign*: CSSTextAlign
    textDecoration*: set[CSSTextDecoration]
    textTransform*: CSSTextTransform
    verticalAlign*: CSSVerticalAlign
    visibility*: CSSVisibility
    whiteSpace*: CSSWhiteSpace
    wordBreak*: CSSWordBreak

  CSSValueHWord* {.union.} = object
    dummy: uint32
    integer*: int32
    number*: float32
    lineWidth*: float32

  CSSValueWord* {.union.} = object
    dummy*: uint64
    color*: CSSColor
    length*: CSSLength
    zIndex*: CSSZIndex

  # Linked list of variable maps, except empty maps are skipped.
  CSSVariableMap* = ref object
    parent*: CSSVariableMap
    tab: seq[CSSVariable]
    load: int

  # Hash map for all existing CSSValues in the document.
  # New CSSValues objects are checked for an exact match; if there is one,
  # the old one is used (and the new one dropped).
  #TODO: we could split up CSSValues into smaller parts and intern those
  # too for more savings.
  CSSValuesMapObj* = object
    tab: seq[ptr CSSValuesHeader]
    load: int

  CSSValuesHeader = object
    hcache: Hash

  CSSValues* = ref CSSValuesObj

  CSSValuesObj = object
    header: CSSValuesHeader
    pseudo*: PseudoElement
    bits*: array[CSSPropertyType.low..LastBitPropType, CSSValueBit]
    hwords*: array[FirstHWordPropType..LastHWordPropType, CSSValueHWord]
    words*: array[FirstWordPropType..LastWordPropType, CSSValueWord]
    counters*: array[FirstCounterPropType..LastCounterPropType,
      CSSCounterSetList]
    content*: CSSContent
    quotes*: CSSQuotes
    image*: NetworkBitmap
    vars*: CSSVariableMap
    next*: CSSValues

  CSSOrigin* = enum
    coUserAgent
    coUser
    coAuthor

  CSSEntryType* = enum
    ceBit, ceHWord, ceWord, ceCounter, ceContent, ceQuotes, ceImage, ceVar,
    ceGlobal

  CSSVarItemType* = enum
    cvitVar, cvitToks

  CSSVarItem* = ref object
    name*: CAtom
    case t*: CSSVarItemType
    of cvitToks:
      toks*: seq[CSSToken]
    of cvitVar:
      fallback*: seq[CSSVarItem]

  CSSVarEntry* = ref object
    resolved*: seq[tuple[vars: CSSVariableMap; entries: seq[CSSComputedEntry]]]
    items*: seq[CSSVarItem]

  CSSComputedEntry* = object
    p*: CSSWidePropertyType
    case et*: CSSEntryType
    of ceBit:
      bit*: uint8
    of ceHWord:
      hword*: CSSValueHWord
    of ceWord:
      word*: CSSValueWord
    of ceCounter:
      counter*: CSSCounterSetList
    of ceContent:
      content*: CSSContent
    of ceQuotes:
      quotes*: CSSQuotes
    of ceImage:
      image*: NetworkBitmap
    of ceVar:
      cvar*: CSSVarEntry
    of ceGlobal:
      global*: CSSGlobalType

  CSSVariable* = ref object
    name*: CAtom
    items*: seq[CSSVarItem]

  CSSCalcSumType = enum
    ccstNumber, ccstLength, ccstDegree

  CSSCalcKeyword = enum
    ccskE = "e"
    ccskPi = "pi"
    ccskInfinity = "infinity"
    ccskMinusInfinity = "-infinity"
    ccskNaN = "NaN"

  CSSCalcSum = object
    case t: CSSCalcSumType
    of ccstNumber:
      n: float32
    of ccstLength:
      l: CSSLength
    of ccstDegree:
      deg: float32

# Forward declarations
proc del(map: var CSSValuesMapObj; computed: ptr CSSValuesHeader)
proc parseValue(ctx: var CSSParser; t: CSSPropertyType;
  entry: var CSSComputedEntry; attrs: WindowAttributes): Opt[void]
proc parseCalcSum(ctx: var CSSParser; attrs: ptr WindowAttributes):
  Opt[CSSCalcSum]
proc parseColor*(ctx: var CSSParser; attrs: WindowAttributes): Opt[CSSColor]

var computedMap {.global.}: CSSValuesMapObj

when defined(debug):
  proc serializeEmpty*(computed: CSSValues): Str

unionHooks(CSSValueBit)
unionHooks(CSSValueHWord)
unionHooks(CSSValueWord)

proc `=destroy`*(computed: var CSSValuesHeader) =
  computedMap.del(addr computed)

iterator items*(content: CSSContent): CSSContent =
  var content = content
  while content != nil:
    yield content
    content = content.next

iterator items*(list: CSSCounterSetList): CSSCounterSet =
  if list != nil:
    for it in list.s:
      yield it

proc newCSSCounterSet*(s: varargs[CSSCounterSet]): CSSCounterSetList =
  CSSCounterSetList(s: @s)

static:
  chaAssert sizeof(CSSValueBit) == 1
  chaAssert sizeof(CSSValueHWord) <= 4
  chaAssert sizeof(CSSValueWord) <= 8
  chaAssert sizeof(CSSComputedEntry()) <= 16

const ValueTypes = [
  # bits
  cptAlignItems: cvtAlignItems,
  cptAlignSelf: cvtAlignSelf,
  cptBgcolorIsCanvas: cvtBgcolorIsCanvas,
  cptBorderBottomStyle: cvtBorderStyle,
  cptBorderCollapse: cvtBorderCollapse,
  cptBorderLeftStyle: cvtBorderStyle,
  cptBorderRightStyle: cvtBorderStyle,
  cptBorderTopStyle: cvtBorderStyle,
  cptBoxSizing: cvtBoxSizing,
  cptCaptionSide: cvtCaptionSide,
  cptClear: cvtClear,
  cptDisplay: cvtDisplay,
  cptFlexDirection: cvtFlexDirection,
  cptFlexWrap: cvtFlexWrap,
  cptFloat: cvtFloat,
  cptFontStyle: cvtFontStyle,
  cptJustifyContent: cvtJustifyContent,
  cptListStylePosition: cvtListStylePosition,
  cptListStyleType: cvtListStyleType,
  cptOverflowX: cvtOverflow,
  cptOverflowY: cvtOverflow,
  cptPosition: cvtPosition,
  cptTextAlign: cvtTextAlign,
  cptTextDecoration: cvtTextDecoration,
  cptTextTransform: cvtTextTransform,
  cptVerticalAlign: cvtVerticalAlign,
  cptVisibility: cvtVisibility,
  cptWhiteSpace: cvtWhiteSpace,
  cptWordBreak: cvtWordBreak,

  # half-words
  cptBorderBottomWidth: cvtLineWidth,
  cptBorderLeftWidth: cvtLineWidth,
  cptBorderRightWidth: cvtLineWidth,
  cptBorderTopWidth: cvtLineWidth,
  cptChaColspan: cvtInteger,
  cptChaRowspan: cvtInteger,
  cptFlexGrow: cvtNumber,
  cptFlexShrink: cvtNumber,
  cptFontWeight: cvtInteger,
  cptInputIntrinsicSize: cvtNumber,
  cptOpacity: cvtNumber,

  # words
  cptBackgroundColor: cvtColor,
  cptBorderBottomColor: cvtColor,
  cptBorderLeftColor: cvtColor,
  cptBorderRightColor: cvtColor,
  cptBorderSpacingBlock: cvtLength,
  cptBorderSpacingInline: cvtLength,
  cptBorderTopColor: cvtColor,
  cptBottom: cvtLength,
  cptColor: cvtColor,
  cptFlexBasis: cvtLength,
  cptFontSize: cvtLength,
  cptHeight: cvtLength,
  cptLeft: cvtLength,
  cptMarginBottom: cvtLength,
  cptMarginLeft: cvtLength,
  cptMarginRight: cvtLength,
  cptMarginTop: cvtLength,
  cptMaxHeight: cvtLength,
  cptMaxWidth: cvtLength,
  cptMinHeight: cvtLength,
  cptMinWidth: cvtLength,
  cptPaddingBottom: cvtLength,
  cptPaddingLeft: cvtLength,
  cptPaddingRight: cvtLength,
  cptPaddingTop: cvtLength,
  cptRight: cvtLength,
  cptTop: cvtLength,
  cptVerticalAlignLength: cvtLength,
  cptWidth: cvtLength,
  cptZIndex: cvtZIndex,

  # counters
  cptCounterReset: cvtCounterSet,
  cptCounterIncrement: cvtCounterSet,
  cptCounterSet: cvtCounterSet,

  # pointers
  cptBackgroundImage: cvtImage,
  cptContent: cvtContent,
  cptQuotes: cvtQuotes,
]

const InheritedProperties = {
  cptColor, cptFontStyle, cptWhiteSpace, cptFontWeight, cptTextDecoration,
  cptWordBreak, cptListStyleType, cptTextAlign, cptListStylePosition,
  cptCaptionSide, cptBorderSpacingInline, cptBorderSpacingBlock,
  cptBorderCollapse, cptQuotes, cptVisibility, cptTextTransform
}

const OverflowScrollLike* = {OverflowScroll, OverflowAuto, OverflowOverlay}
const OverflowNonScrollable* = {OverflowVisible, OverflowClip}
const OverflowHiddenLike* = {OverflowHidden, OverflowClip}
const FlexReverse* = {FlexDirectionRowReverse, FlexDirectionColumnReverse}
const DisplayInlineLike* = {DisplayInline, DisplayInlineListItem}
const DisplayInlineBlockLike* = {
  DisplayInlineTable, DisplayInlineBlock, DisplayInlineFlex, DisplayInlineGrid,
  DisplayMarker, DisplayImageInline, DisplayInlineBlockListItem
}
const DisplayOuterInline* = DisplayInlineBlockLike + DisplayInlineLike
const DisplayOuterBlock* = {
  DisplayFlex, DisplayGrid, DisplayBlock, DisplayImageBlock, DisplayTable,
  DisplayFlowRoot, DisplayTableWrapper, DisplayListItem,
  DisplayFlowRootListItem
}
const DisplayInnerBlock* = {
  DisplayBlock, DisplayFlowRoot, DisplayTableCaption, DisplayTableCell,
  DisplayInlineBlock, DisplayListItem, DisplayFlowRootListItem,
  DisplayInlineBlockListItem, DisplayMarker
}
const DisplayInnerFlex* = {DisplayFlex, DisplayInlineFlex}
const DisplayInnerGrid* = {DisplayGrid, DisplayInlineGrid}
const DisplayListItemLike* = {
  DisplayListItem, DisplayInlineListItem, DisplayFlowRootListItem,
  DisplayInlineBlockListItem
}
const DisplayWithBFC* = {
  DisplayFlowRoot, DisplayTable, DisplayFlex, DisplayGrid, DisplayImageBlock,
  DisplayImageInline, DisplayFlowRootListItem
}
const RowGroupBox* = {
  # Note: caption is not included here
  DisplayTableRowGroup, DisplayTableHeaderGroup, DisplayTableFooterGroup
}
const DisplayInnerTable* = {DisplayTable, DisplayInlineTable}
const DisplayInternalTable* = {
  DisplayTableCell, DisplayTableRow, DisplayTableCaption, DisplayTableColumn,
  DisplayTableColumnGroup
} + RowGroupBox
const DisplayNeverHasStack* = DisplayInternalTable - {DisplayTableCell}
const PositionAbsoluteFixed* = {PositionAbsolute, PositionFixed}
const WhiteSpacePreserve* = {
  WhiteSpacePre, WhiteSpacePreLine, WhiteSpacePreWrap
}
const BorderStyleNoneHidden* = {BorderStyleNone, BorderStyleHidden}
const BorderStyleInput* = {
  BorderStyleBracket, BorderStyleParen, BorderStyleHash
}

# Changing these properties triggers a relayout for the box.
const LayoutProperties* = {
  cptMarginLeft, cptMarginRight, cptMarginTop, cptMarginBottom, cptPaddingLeft,
  cptPaddingRight, cptPaddingTop, cptPaddingBottom, cptBoxSizing,
  cptBorderLeftStyle, cptBorderRightStyle, cptBorderTopStyle,
  cptBorderBottomStyle,
  cptBorderLeftWidth, cptBorderRightWidth, cptBorderTopWidth,
  cptBorderBottomWidth,
  cptLeft, cptRight, cptTop, cptBottom, cptWidth, cptHeight,
  cptFlexShrink, cptFlexGrow,  cptFlexBasis, cptOverflowX, cptOverflowY,
  cptWhiteSpace, cptVerticalAlign, cptTextAlign, cptVerticalAlignLength,
  cptWordBreak, cptTextTransform, cptFloat, cptClear,
  cptMinWidth, cptMinHeight, cptMaxWidth, cptMaxHeight,
  cptChaColspan, cptChaRowspan, cptVisibility, # collapse affects tables
  cptBorderCollapse, cptBorderSpacingInline, cptBorderSpacingBlock,
  cptCaptionSide, cptPosition, cptJustifyContent
}

proc isSame(a, b: CSSValues): bool =
  if a.header.hcache != b.header.hcache or a.pseudo != b.pseudo:
    return false
  if cmpMem(addr a.bits, addr b.bits, sizeof(a.bits)) != 0:
    return false
  if cmpMem(addr a.hwords, addr b.hwords, sizeof(a.hwords)) != 0:
    return false
  if cmpMem(addr a.words, addr b.words, sizeof(a.words)) != 0:
    return false
  if cmpMem(addr a.counters, addr b.counters, sizeof(a.counters)) != 0:
    return false
  if a.content != b.content or a.quotes != b.quotes or a.image != b.image or
      a.vars != b.vars or a.next != b.next:
    return false
  true

proc putAgain(map: var CSSValuesMapObj; computed: ptr CSSValuesHeader) =
  let mask = map.tab.len - 1
  let hcache = computed.hcache
  var home = hcache and mask
  var current = computed
  for i, it in map.tab.mtabPairs(hcache):
    if it == nil:
      it = current
      break
    if tabSwap(home, it.hcache, i, mask): # displace
      swap(it, current)

proc put0(map: var CSSValuesMapObj; computed: ptr CSSValuesHeader):
    ptr CSSValuesHeader =
  let mask = map.tab.len - 1
  let hcache = computed.hcache
  var home = hcache and mask
  var current = computed
  for i, it in map.tab.mtabPairs(hcache):
    if it == nil:
      it = current
      break
    # if current was swapped out, then it cannot be in the table (otherwise
    # the other instance would come earlier)
    if current == computed and
        cast[CSSValues](current).isSame(cast[CSSValues](it)):
      return it # already added (for tags)
    if tabSwap(home, it.hcache, i, mask): # displace
      swap(it, current)
  computed

# If an equivalent computed is in map, return that.
# Otherwise, insert computed into map.
proc atomize(map: var CSSValuesMapObj; computed: CSSValues): CSSValues =
  if computed.next != nil:
    # next is part of the hash, so atomize computed first
    computed.next = map.atomize(computed.next)
  # compute hash
  var h: Hash = 0
  h = h !& int(computed.pseudo)
  h = h !& cast[int](computed.vars)
  h = h !& cast[int](computed.next)
  for it in computed.bits:
    h = h !& int(it.dummy)
  for it in computed.hwords:
    h = h !& cast[int](it.dummy)
  for it in computed.words:
    h = h !& cast[int](it.dummy)
  for it in computed.counters:
    h = h !& cast[int](it)
  h = h !& cast[int](computed.content)
  h = h !& cast[int](computed.quotes)
  h = h !& cast[int](computed.image)
  computed.header.hcache = !$h
  for it in map.tab.prepareTableAdd(map.load, 32):
    if it != nil:
      map.putAgain(it)
  let res = map.put0(cast[ptr CSSValuesHeader](computed))
  if res == cast[ptr CSSValuesHeader](computed):
    inc map.load
  cast[CSSValues](res)

proc atomize*(computed: CSSValues): CSSValues =
  computedMap.atomize(computed)

proc tabHashFast(item: ptr CSSValuesHeader): Hash =
  item.hcache

proc tabIsEmpty(item: ptr CSSValuesHeader): bool =
  item == nil

proc tabKeyEq(a, b: ptr CSSValuesHeader): bool =
  a == b

proc del(map: var CSSValuesMapObj; computed: ptr CSSValuesHeader) =
  tabDelImpl(map.tab, map.load, computed, computed.hcache)

proc newCSSVariableMap*(parent: CSSVariableMap): CSSVariableMap =
  return CSSVariableMap(parent: parent)

proc put0(map: CSSVariableMap; cvar: CSSVariable): bool =
  let hcache = cvar.name.hash()
  for i, it in map.tab.mtabPairs(hcache):
    if it == nil:
      it = cvar
      return true
    if it.name == cvar.name:
      break # already exists
  false

proc tabIsEmpty(cvar: CSSVariable): bool =
  cvar == nil

proc tabKeyEq(cvar: CSSVariable; name: CAtomRaw): bool =
  cvar.name == name

proc getOrDefault*(map: CSSVariableMap; name: CAtomRaw): CSSVariable =
  for it in map.tab.tabGetAll(name):
    return it
  nil

proc putIfAbsent*(map: CSSVariableMap; cvar: CSSVariable) =
  for it in map.tab.prepareTableAdd(map.load, init = 2):
    if it != nil:
      discard map.put0(it)
  if map.put0(cvar):
    inc map.load

proc isSame*(map, other: CSSVariableMap): bool =
  other != nil and map.load == other.load and map.tab == other.tab

type CSSPropertyReprType* = enum
  cprtBit, cprtHWord, cprtWord, cprtCounter, cprtContent, cprtQuotes, cprtImage

proc reprType*(t: CSSPropertyType): CSSPropertyReprType =
  case t
  of CSSPropertyType.low..LastBitPropType: cprtBit
  of FirstHWordPropType..LastHWordPropType: cprtHWord
  of FirstWordPropType..LastWordPropType: cprtWord
  of FirstCounterPropType..LastCounterPropType: cprtCounter
  of cptBackgroundImage: cprtImage
  of cptContent: cprtContent
  of cptQuotes: cprtQuotes

proc valueType*(prop: CSSPropertyType): CSSValueType =
  return ValueTypes[prop]

proc isSupportedProperty*(s: openArray[char]): bool =
  return anyPropertyType(s).isOk

proc isCurrentColor*(computed: CSSValues; t: CSSPropertyType): bool =
  valueType(t) == cvtColor and computed.words[t].color.t == cctCurrent

template auto*(length: CSSLength): bool =
  isNaN(length.npx)

template isPx*(length: CSSLength): bool =
  length.perc == 0

proc isPerc*(length: CSSLength): bool {.inline.} =
  not isNaN(length.perc) and length.perc != 0

proc isZero*(length: CSSLength): bool {.inline.} =
  length.npx == 0 and length.perc == 0

proc add(buf: var Growbuf; length: CSSLength) =
  if length.auto:
    buf &= "auto"
  elif length.npx == 0 and length.perc == 0:
    buf &= "0px"
  else:
    let calc = length.perc != 0 and length.npx != 0
    if calc:
      buf &= "calc("
    if length.perc != 0:
      buf.addDouble(length.perc * 100)
      buf &= '%'
    if length.npx != 0:
      var npx = length.npx
      if calc:
        if length.npx > 0:
          buf &= " + "
        else:
          npx = -npx
          buf &= " - "
      buf.addDouble(npx)
      buf &= "px"
    if calc:
      buf &= ')'

proc add(buf: var Growbuf; bmp: NetworkBitmap) =
  discard #TODO

proc add(buf: var Growbuf; quotes: CSSQuotes) =
  if quotes == nil:
    buf &= "auto"
  else:
    for (s, e) in quotes.qs:
      buf.addM("'", s.cssEscape(), "' '", e.cssEscape(), "'")

proc add(buf: var Growbuf; counterSet: CSSCounterSetList) =
  for it in counterSet:
    buf.addM(it.name.toStr(), ' ', it.num)

const CSSZIndexAuto = CSSZIndex(0xFFFFFFFF00000000'i64)

proc `auto`*(zIndex: CSSZIndex): bool =
  int64(zIndex) == int64(CSSZIndexAuto)

proc num*(zIndex: CSSZIndex): int32 =
  cast[int32](zIndex)

proc add(buf: var Growbuf; zIndex: CSSZIndex) =
  if zIndex.auto:
    buf &= "auto"
  else:
    buf &= zIndex.num

proc add(buf: var Growbuf; content: CSSContent) =
  var first = true
  for x in content:
    if first:
      first = false
    else:
      buf &= ' '
    buf &= x
    case x.t
    of ContentString:
      buf &= x.s
    of ContentCounter:
      buf &= "counter("
      buf &= x.counter
      buf.addM(", ", x.counterStyle, ')')
    of ContentOpenQuote, ContentCloseQuote, ContentNoOpenQuote,
        ContentNoCloseQuote:
      buf &= x.t.toStr()

# https://html.spec.whatwg.org/#serialisation-of-a-color
proc serialize*(c: ARGBColor; html: bool): Str =
  if html and c.a == 255:
    return c.rgb().toStr()
  var buf = initGrowbufM("rgba(", c.r, ", ", c.g, ", ", c.b, ", ")
  buf.addDouble(float64(c.a) / 255)
  buf &= ')'
  buf.toStr()

proc add(buf: var Growbuf; c: CSSColor) =
  case c.t
  of cctCell:
    buf.addM("-cha-ansi(", c.n, ')')
  of cctCurrent: buf &= "currentcolor"
  of cctOklab:
    #TODO should add oklch tag with same internal representation but
    # different serialization
    let oc = c.oklab()
    buf.addM("oklab(", oc.L, ' ', oc.A, ' ', oc.B)
    let a = c.a
    if a < 255:
      buf &= " / "
      buf.addDouble(float64(a) / 255)
    buf &= ')'
  of cctArgb:
    let c = c.argb()
    if c.a != 255:
      buf &= c.serialize(html = false)
    else:
      buf.addM("rgb(", c.r, ", ", c.g, ", ", c.b, ')')

proc toStr*(c: CSSColor): Str =
  var buf = initGrowbuf()
  buf &= c
  buf.toStr()

proc addProperty(buf: var Growbuf; val: CSSValueHWord; t: CSSValueType) =
  case t
  of cvtInteger: buf &= val.integer
  of cvtNumber: buf.addDouble(val.number)
  of cvtLineWidth:
    buf.addDouble(val.lineWidth)
    buf &= "px"
  else:
    chaAssert false

proc addProperty(buf: var Growbuf; val: CSSValueWord; t: CSSValueType) =
  case t
  of cvtColor: buf &= val.color
  of cvtLength: buf &= val.length
  of cvtZIndex: buf &= val.zIndex
  else: chaAssert false

proc addProperty(buf: var Growbuf; val: CSSValueBit; t: CSSValueType) =
  case t
  of cvtAlignItems: buf &= $val.alignItems
  of cvtAlignSelf: buf &= $val.alignSelf
  of cvtBgcolorIsCanvas: buf &= $val.bgcolorIsCanvas
  of cvtBorderCollapse: buf &= $val.borderCollapse
  of cvtBorderStyle: buf &= $val.borderStyle
  of cvtBoxSizing: buf &= $val.boxSizing
  of cvtCaptionSide: buf &= $val.captionSide
  of cvtClear: buf &= $val.clear
  of cvtDisplay: buf &= $val.display
  of cvtFlexDirection: buf &= $val.flexDirection
  of cvtFlexWrap: buf &= $val.flexWrap
  of cvtFloat: buf &= $val.float
  of cvtFontStyle: buf &= $val.fontStyle
  of cvtJustifyContent: buf &= $val.justifyContent
  of cvtListStylePosition: buf &= $val.listStylePosition
  of cvtListStyleType: buf &= $val.listStyleType
  of cvtOverflow: buf &= $val.overflow
  of cvtPosition: buf &= $val.position
  of cvtTextAlign: buf &= $val.textAlign
  of cvtTextDecoration: buf &= $val.textDecoration
  of cvtTextTransform: buf &= $val.textTransform
  of cvtVerticalAlign: buf &= $val.verticalAlign
  of cvtVisibility: buf &= $val.visibility
  of cvtWhiteSpace: buf &= $val.whiteSpace
  of cvtWordBreak: buf &= $val.wordBreak
  else:
    chaAssert false

proc addProperty(buf: var Growbuf; computed: CSSValues; p: CSSPropertyType) =
  case p.reprType
  of cprtBit: buf.addProperty(computed.bits[p], valueType(p))
  of cprtHWord: buf.addProperty(computed.hwords[p], valueType(p))
  of cprtWord: buf.addProperty(computed.words[p], valueType(p))
  of cprtCounter: buf &= computed.counters[p]
  of cprtContent: buf &= computed.content
  of cprtQuotes: buf &= computed.quotes
  of cprtImage: buf &= computed.image

proc toStr*(computed: CSSValues): Str =
  var buf = initGrowbuf()
  const skip = {
    cptVerticalAlignLength, cptBorderSpacingInline, cptBorderSpacingBlock
  }
  for p in CSSPropertyType:
    if p in skip:
      continue
    buf &= p.toStr()
    buf &= ':'
    if p == cptVerticalAlign:
      if computed.bits[p].verticalAlign == VerticalAlignLength:
        buf.addProperty(computed, cptVerticalAlignLength)
        buf &= ';'
        continue
    buf.addProperty(computed, p)
    buf &= ';'
  buf &= "border-spacing: "
  buf.addProperty(computed, cptBorderSpacingInline)
  buf &= ' '
  buf.addProperty(computed, cptBorderSpacingBlock)
  buf &= ';'
  buf.toStr()

when defined(debug):
  proc `$`*(val: CSSValues): string =
    $val.toStr()

  proc serialize(computed: CSSValues; p: CSSPropertyType): Str =
    var buf = initGrowbuf()
    buf.addProperty(computed, p)
    buf.toStr()

proc getLength*(computed: CSSValues; p: CSSPropertyType): CSSLength =
  computed.words[p].length

proc getLineWidth*(computed: CSSValues; p: CSSPropertyType): float32 =
  computed.hwords[p].lineWidth

proc getBorderStyle*(computed: CSSValues; p: CSSPropertyType): CSSBorderStyle =
  computed.bits[p].borderStyle

proc getOverflow*(computed: CSSValues; p: CSSPropertyType): CSSOverflow =
  computed.bits[p].overflow

macro `{}`*(vals: CSSValues; s: static string): untyped =
  let t = propertyType(s).get
  let vs = ident($valueType(t))
  case t.reprType
  of cprtBit:
    return quote do:
      `vals`.bits[CSSPropertyType(`t`)].`vs`
  of cprtHWord:
    return quote do:
      `vals`.hwords[CSSPropertyType(`t`)].`vs`
  of cprtWord:
    return quote do:
      `vals`.words[CSSPropertyType(`t`)].`vs`
  of cprtCounter:
    return quote do:
      `vals`.counters[CSSPropertyType(`t`)]
  of cprtContent:
    return quote do:
      `vals`.content
  of cprtQuotes:
    return quote do:
      `vals`.quotes
  of cprtImage:
    return quote do:
      `vals`.image

macro `{}=`*(vals: CSSValues; s: static string, val: typed) =
  let t = propertyType(s).get
  let v = valueType(t)
  let vs = ident($v)
  case t.reprType
  of cprtBit:
    return quote do:
      `vals`.bits[CSSPropertyType(`t`)] = CSSValueBit(`vs`: `val`)
  of cprtHWord:
    return quote do:
      `vals`.hwords[CSSPropertyType(`t`)] = CSSValueHWord(`vs`: `val`)
  of cprtWord:
    return quote do:
      `vals`.words[CSSPropertyType(`t`)] = CSSValueWord(`vs`: `val`)
  of cprtCounter:
    return quote do:
      `vals`.counters[CSSPropertyType(`t`)] = `val`
  of cprtContent:
    return quote do:
      `vals`.content = `val`
  of cprtQuotes:
    return quote do:
      `vals`.quotes = `val`
  of cprtImage:
    return quote do:
      `vals`.image = `val`

proc inherited*(t: CSSPropertyType): bool =
  return t in InheritedProperties

proc blockify*(display: CSSDisplay): CSSDisplay =
  case display
  of DisplayBlock, DisplayTable, DisplayListItem, DisplayNone, DisplayFlowRoot,
      DisplayFlex, DisplayTableWrapper, DisplayGrid, DisplayMarker,
      DisplayImageBlock, DisplayImageInline, DisplayFlowRootListItem:
    return display
  of DisplayInline, DisplayInlineBlock, DisplayTableRow,
      DisplayTableRowGroup, DisplayTableColumn,
      DisplayTableColumnGroup, DisplayTableCell, DisplayTableCaption,
      DisplayTableHeaderGroup, DisplayTableFooterGroup:
    return DisplayBlock
  of DisplayInlineBlockListItem, DisplayInlineListItem:
    return DisplayListItem
  of DisplayInlineTable:
    return DisplayTable
  of DisplayInlineFlex:
    return DisplayFlex
  of DisplayInlineGrid:
    return DisplayGrid

proc bfcify*(overflow: CSSOverflow): CSSOverflow =
  if overflow == OverflowVisible:
    return OverflowAuto
  if overflow == OverflowClip:
    return OverflowHidden
  return overflow

proc imgify*(display: CSSDisplay): CSSDisplay =
  case display
  of DisplayOuterInline: return DisplayImageInline
  of DisplayOuterBlock: return DisplayImageBlock
  of DisplayNone: return display
  of DisplayInternalTable: return DisplayImageBlock

const LowerAlphaMap = "abcdefghijklmnopqrstuvwxyz".toPoints()
const UpperAlphaMap = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".toPoints()
const LowerGreekMap = "αβγδεζηθικλμνξοπρστυφχψω".toPoints()
const HiraganaMap = ("あいうえおかきくけこさしすせそたちつてとなにぬねの" &
  "はひふへほまみむめもやゆよらりるれろわゐゑをん").toPoints()
const HiraganaIrohaMap = ("いろはにほへとちりぬるをわかよたれそつねならむ" &
  "うゐのおくやまけふこえてあさきゆめみしゑひもせす").toPoints()
const KatakanaMap = ("アイウエオカキクケコサシスセソタチツテトナニヌネノ" &
  "ハヒフヘホマミムメモヤユヨラリルレロワヰヱヲン").toPoints()
const KatakanaIrohaMap = ("イロハニホヘトチリヌルヲワカヨタレソツネナラム" &
  "ウヰノオクヤマケフコエテアサキユメミシヱヒモセス").toPoints()
const EarthlyBranchMap = "子丑寅卯辰巳午未申酉戌亥".toPoints()
const HeavenlyStemMap = "甲乙丙丁戊己庚辛壬癸".toPoints()

proc addNumToBase(buf: var Growbuf; n: int32; map: openArray[uint32]) =
  if n <= 0 or map.len == 0:
    buf &= n
  else:
    var tmp: seq[uint32] = @[]
    var n = n
    while n != 0:
      n -= 1
      tmp &= map[n mod map.len]
      n = n div int32(map.len)
    for u in tmp.ritems:
      buf.addUTF8(u)

proc addNumToFixed(buf: var Growbuf; n: int32; map: openArray[uint32]) =
  if n in 1 .. map.len:
    buf.addUTF8(map[n - 1])
  else:
    buf &= n

proc addNumberAdditive(buf: var Growbuf; i: int32; range: Slice[int32];
    symbols: openArray[(int32, cstring)]; lower: bool) =
  if i in range:
    var n = i
    var at = 0
    while n > 0:
      if n >= symbols[at][0]:
        n -= symbols[at][0]
        for c in symbols[at][1]:
          if lower:
            buf &= c.toLowerAscii()
          else:
            buf &= c
        continue
      inc at
  else:
    buf &= i

type Z = cstring
const romanNumbers = [
  (1000i32, Z"M"), (900i32, Z"CM"), (500i32, Z"D"), (400i32, Z"CD"),
  (100i32, Z"C"), (90i32, Z"XC"), (50i32, Z"L"), (40i32, Z"XL"), (10i32, Z"X"),
  (9i32, Z"IX"), (5i32, Z"V"), (4i32, Z"IV"), (1i32, Z"I")
]

proc addRomanNumber(buf: var Growbuf; i: int32; lower: bool) =
  buf.addNumberAdditive(i, 1i32..3999i32, romanNumbers, lower)

proc addJapaneseNumber(buf: var Growbuf; i: int32; formal: bool) =
  if i == 0:
    if formal:
      buf &= "〇"
    else:
      buf &= "零"
  else:
    var n = i
    if i < 0:
      buf &= "マイナス"
      n *= -1
    let o = n
    var ss: seq[cstring] = @[]
    var d = 0
    while n > 0:
      let m = n mod 10
      if m != 0:
        case d
        of 1:
          ss.add(if formal: cstring"拾" else: "十")
          if formal:
            ss.add("壱")
        of 2:
          ss.add("百")
          if formal:
            ss.add("壱")
        of 3:
          ss.add(if formal: cstring"阡" else: "千")
          if formal:
            ss.add("壱")
        of 4:
          ss.add("万")
          ss.add(if formal: cstring"壱" else: "一")
        of 5:
          ss.add("万")
          ss.add(if formal: cstring"拾" else: "十")
        of 6:
          ss.add("万")
          ss.add("百")
        of 7:
          ss.add("万")
          ss.add(if formal: cstring"阡" else: "千")
          ss.add(if formal: cstring"壱" else: "一")
        of 8:
          ss.add("億")
          ss.add(if formal: cstring"壱" else: "一")
        of 9:
          ss.add("億")
          ss.add(if formal: cstring"拾" else: "十")
        else: discard
      case m
      of 0:
        inc d
        n = n div 10
      of 1:
        if o == n:
          ss.add(if formal: cstring"壱" else: "一")
      of 2: ss.add(if formal: cstring"弐" else: "二")
      of 3: ss.add(if formal: cstring"参" else: "三")
      of 4: ss.add("四")
      of 5: ss.add(if formal: cstring"伍" else: "五")
      of 6: ss.add("六")
      of 7: ss.add("七")
      of 8: ss.add("八")
      of 9: ss.add("九")
      else: discard
      n -= m
    for it in ss.ritems:
      buf.addCString(it)

proc listMarker*(t: CSSListStyleType; i: int32; suffix: bool;
    hintMap: openArray[uint32]): Str =
  var buf = initGrowbuf()
  case t
  of ListStyleTypeNone: discard
  of ListStyleTypeDisc: return if suffix: str("• ") else: str("•") # U+2022
  of ListStyleTypeCircle: return if suffix: str("○ ") else: str("○") # U+25CB
  of ListStyleTypeSquare: return if suffix: str("□ ") else: str("□") # U+25A1
  of ListStyleTypeDisclosureClosed:
    return if suffix: str("▶ ") else: str("▶") # U+25B6
  of ListStyleTypeDisclosureOpen:
    return if suffix: str("▼ ") else: str("▼") # U+25BC
  of ListStyleTypeDecimal: buf &= i
  of ListStyleTypeUpperRoman: buf.addRomanNumber(i, lower = false)
  of ListStyleTypeLowerRoman: buf.addRomanNumber(i, lower = true)
  of ListStyleTypeUpperAlpha: buf.addNumToBase(i, UpperAlphaMap)
  of ListStyleTypeLowerAlpha: buf.addNumToBase(i, LowerAlphaMap)
  of ListStyleTypeLowerGreek: buf.addNumToBase(i, LowerGreekMap)
  of ListStyleTypeHiragana: buf.addNumToBase(i, HiraganaMap)
  of ListStyleTypeHiraganaIroha: buf.addNumToBase(i, HiraganaIrohaMap)
  of ListStyleTypeKatakana: buf.addNumToBase(i, KatakanaMap)
  of ListStyleTypeKatakanaIroha: buf.addNumToBase(i, KatakanaIrohaMap)
  of ListStyleTypeCjkEarthlyBranch: buf.addNumToFixed(i, EarthlyBranchMap)
  of ListStyleTypeCjkHeavenlyStem: buf.addNumToFixed(i, HeavenlyStemMap)
  of ListStyleTypeJapaneseInformal: buf.addJapaneseNumber(i, formal = false)
  of ListStyleTypeJapaneseFormal: buf.addJapaneseNumber(i, formal = true)
  of ListStyleTypeHint: buf.addNumToBase(i, hintMap)
  if suffix:
    case t
    of ListStyleTypeNone, ListStyleTypeHint, ListStyleTypeDisc,
        ListStyleTypeCircle, ListStyleTypeSquare, ListStyleTypeDisclosureOpen,
        ListStyleTypeDisclosureClosed:
      discard # handled above
    of ListStyleTypeDecimal, ListStyleTypeUpperRoman, ListStyleTypeLowerRoman,
        ListStyleTypeUpperAlpha, ListStyleTypeLowerAlpha, ListStyleTypeLowerGreek:
      buf &= ". "
    of ListStyleTypeHiragana, ListStyleTypeHiraganaIroha, ListStyleTypeKatakana,
        ListStyleTypeKatakanaIroha, ListStyleTypeCjkEarthlyBranch,
        ListStyleTypeCjkHeavenlyStem, ListStyleTypeJapaneseInformal,
        ListStyleTypeJapaneseFormal:
      buf &= "、"
  buf.toStr()

proc quoteStart*(level: int): Str =
  if level == 0:
    return str("“")
  return str("‘")

proc quoteEnd*(level: int): Str =
  if level == 0:
    return str("“")
  return str("‘")

proc parseIdent(map: openArray[IdentMapItem]; tok: CSSToken): int =
  if tok.t == cttIdent:
    return map.parseEnumNoCase0(tok.s.toOpenArray())
  return -1

proc parseIdent[T: enum](tok: CSSToken): Opt[T] =
  const IdentMap = getIdentMap(T)
  let n = IdentMap.parseIdent(tok)
  if n >= 0:
    return ok(T(n))
  return err()

proc parseIdent[T: enum](ctx: var CSSParser): Opt[T] =
  return parseIdent[T](ctx.consume())

template cssLength*(n: float32): CSSLength =
  CSSLength(npx: n)

template cssLengthFrac*(n: float32): CSSLength =
  CSSLength(perc: n)

template cssLengthPerc*(n: float32): CSSLength =
  cssLengthFrac(n / 100)

const CSSLengthAuto* = CSSLength(npx: NaN, perc: NaN)
const CSSLengthZero* = CSSLength(npx: 0, perc: 0)

proc resolveLength*(u: CSSUnit; val: float32; attrs: WindowAttributes):
    CSSLength =
  return case u
  of cuAuto: CSSLengthAuto
  of cuEm, cuRem, cuCap, cuRcap, cuLh, cuRlh:
    cssLength(val * float32(attrs.ppl))
  of cuCh, cuRch: cssLength(val * float32(attrs.ppc))
  of cuIc, cuRic: cssLength(val * float32(attrs.ppc) * 2)
  of cuEx, cuRex: cssLength(val * float32(attrs.ppc) / 2)
  of cuPx: cssLength(val)
  of cuCm: cssLength(val * 37.8)
  of cuMm: cssLength(val * 3.78)
  of cuIn: cssLength(val * 96)
  of cuPc: cssLength(val * 16)
  of cuPt: cssLength(val * 4 / 3)
  of cuDvw, cuVw, cuDvi, cuVi: cssLength(float32(attrs.widthPx) * val / 100)
  of cuDvh, cuVh, cuDvb, cuVb: cssLength(float32(attrs.heightPx) * val / 100)
  of cuVmin, cuSvmin, cuLvmin, cuDvmin:
    cssLength(min(attrs.widthPx, attrs.heightPx) / 100 * val)
  of cuVmax, cuSvmax, cuLvmax, cuDvmax:
    cssLength(max(attrs.widthPx, attrs.heightPx) / 100 * val)

proc parseLength(tok: CSSToken; attrs: WindowAttributes): Opt[CSSLength] =
  if tok.dt in CSSDimensionType(CSSUnit.low)..CSSDimensionType(CSSUnit.high):
    return ok(resolveLength(CSSUnit(tok.dt), tok.num, attrs))
  return err()

# The return value is in degrees.
proc parseAngle(tok: CSSToken): Opt[float32] =
  case tok.dt
  of catDeg: return ok(tok.num)
  of catGrad: return ok(tok.num * 0.9f32)
  of catRad: return ok(radToDeg(tok.num))
  of catTurn: return ok(tok.num * 360f32)
  else: return err()

template calcSumNumber(num: float32): CSSCalcSum =
  CSSCalcSum(t: ccstNumber, n: num)

proc parseCalcValue(ctx: var CSSParser; attrs: ptr WindowAttributes):
    Opt[CSSCalcSum] =
  ?ctx.skipBlanksCheckHas()
  case (let t = ctx.peekTokenType(); t)
  of cttNumber:
    let tok = ctx.consume()
    return ok(calcSumNumber(tok.num))
  of cttIdent:
    let tok = ctx.consume()
    let keyword = ?parseEnumNoCase[CSSCalcKeyword](tok.s)
    case keyword
    of ccskE: return ok(calcSumNumber(E))
    of ccskPi: return ok(calcSumNumber(PI))
    of ccskInfinity: return ok(calcSumNumber(Inf))
    of ccskMinusInfinity: return ok(calcSumNumber(-Inf))
    of ccskNaN: return err() #TODO it seems nobody implements this yet?
  of cttLparen, cttFunction:
    if t == cttFunction and ctx.peekToken().ft != cftCalc:
      return err()
    ctx.seekToken()
    var res = ctx.parseCalcSum(attrs)
    if ctx.has() and ctx.peekTokenType() != cttRparen:
      res = Opt[CSSCalcSum].err()
    ctx.skipFunction()
    return res
  of cttPercentage:
    let tok = ctx.consume()
    let length = cssLengthPerc(tok.num)
    return ok(CSSCalcSum(t: ccstLength, l: length))
  of cttDimension:
    let tok = ctx.consume()
    if deg := parseAngle(tok):
      return ok(CSSCalcSum(t: ccstDegree, deg: deg))
    if attrs == nil:
      return err()
    let length = ?parseLength(tok, attrs[])
    return ok(CSSCalcSum(t: ccstLength, l: length))
  else:
    return err()

proc parseCalcProduct(ctx: var CSSParser; attrs: ptr WindowAttributes):
    Opt[CSSCalcSum] =
  var a = ?ctx.parseCalcValue(attrs)
  while ctx.skipBlanksCheckHas().isOk:
    let t = ctx.peekTokenType()
    if t notin {cttStar, cttSlash}:
      break
    let delim = ctx.consume().t
    var b = ?ctx.parseCalcProduct(attrs)
    var n = 0f32
    if delim == cttSlash: # division: b must be a number
      if b.t != ccstNumber or b.n == 0:
        return err()
      n = 1 / b.n
    else: # multiplication: either can be length, but not both
      if b.t != ccstNumber:
        swap(a, b)
      if b.t != ccstNumber:
        return err()
      n = b.n
    case a.t
    of ccstLength:
      a.l.npx *= n
      a.l.perc *= n
    of ccstNumber:
      a.n *= n
    of ccstDegree:
      a.deg *= n
  ok(a)

proc parseCalcSum(ctx: var CSSParser; attrs: ptr WindowAttributes):
    Opt[CSSCalcSum] =
  var a = ?ctx.parseCalcProduct(attrs)
  while ctx.skipBlanksCheckHas().isOk:
    let t = ctx.peekTokenType()
    if t notin {cttPlus, cttMinus}:
      break
    let mul = if ctx.consume().t == cttPlus: 1f32 else: -1f32
    var b = ?ctx.parseCalcProduct(attrs)
    if a.t != b.t:
      # cannot add length to number
      return err()
    case b.t
    of ccstLength:
      a.l.npx += mul * b.l.npx
      a.l.perc += mul * b.l.perc
    of ccstDegree:
      a.deg += mul * b.deg
    of ccstNumber:
      a.n += mul * b.n
  ok(a)

# Note: `attrs' may be nil, in that case only numbers are accepted.
proc parseCalc(ctx: var CSSParser; attrs: ptr WindowAttributes):
    Opt[CSSCalcSum] =
  var res = ctx.parseCalcSum(attrs)
  if ctx.has() and ctx.peekTokenType() != cttRparen:
    res = Opt[CSSCalcSum].err()
  ctx.skipFunction()
  res

type
  CSSColorComponentType = enum
    ccctNone = "none"
    ccctA = "a"
    ccctB = "b"
    ccctC = "c"
    ccctG = "g"
    ccctH = "h"
    ccctL = "l"
    ccctR = "r"
    ccctS = "s"
    ccctNumber = "-cha-number"
    ccctDegree = "-cha-degree"
    ccctPercentage = "-cha-percentage"

  CSSColorComponent = object
    t: CSSColorComponentType
    n: float32

proc colorComponent(t: CSSColorComponentType): CSSColorComponent =
  CSSColorComponent(t: t)

proc colorComponentNum(n: float32): CSSColorComponent =
  CSSColorComponent(t: ccctNumber, n: n)

proc colorComponentPerc(n: float32): CSSColorComponent =
  CSSColorComponent(t: ccctPercentage, n: n)

proc colorComponentDegree(n: float32): CSSColorComponent =
  CSSColorComponent(t: ccctDegree, n: n)

proc parseColorComponent(ctx: var CSSParser): Opt[CSSColorComponent] =
  ?ctx.skipBlanksCheckHas()
  case ctx.peekTokenType()
  of cttFunction:
    if ctx.peekToken().ft != cftCalc:
      ctx.seek()
      return err()
    ctx.seekToken()
    let res = ?ctx.parseCalc(nil)
    case res.t
    of ccstNumber: return ok(colorComponentNum(res.n))
    of ccstDegree: return ok(colorComponentDegree(res.deg))
    of ccstLength: return ok(colorComponentPerc(res.l.perc * 100))
  of cttNumber:
    let tok = ctx.consume()
    return ok(colorComponentNum(tok.num))
  of cttPercentage:
    let tok = ctx.consume()
    return ok(colorComponentPerc(tok.num))
  of cttDimension:
    let tok = ctx.consume()
    let deg = ?parseAngle(tok)
    return ok(colorComponentDegree(deg))
  of cttIdent:
    let tok = ctx.consume()
    const IdentMap = getIdentMap(ccctNone, ccctS)
    let n = IdentMap.parseIdent(tok)
    if n < 0:
      return err()
    return ok(colorComponent(CSSColorComponentType(n)))
  else: return err()

proc parseRGBComponent(c: CSSColorComponent): Opt[uint8] =
  case c.t
  of ccctNone:
    return ok(0u8)
  of ccctNumber, ccctPercentage:
    var res = c.n
    if c.t == ccctPercentage:
      res *= 2.55
    res += 0.5
    ok(uint8(clamp(res, 0, 255))) # number
  else:
    return err()

proc parseHue(c: CSSColorComponent): Opt[uint16] =
  var n = 0i32
  case c.t
  of ccctNumber, ccctDegree:
    n = int32(c.n + 0.5)
  of ccctNone: discard
  else: return err()
  n = n mod 360
  if n < 0:
    n = n + 360
  return ok(uint16(n))

proc parseSatOrLight(c: CSSColorComponent): Opt[uint8] =
  if c.t in {ccctNumber, ccctPercentage}:
    return ok(uint8(clamp(c.n, 0, 100) + 0.5))
  if c.t == ccctNone:
    return ok(0)
  return err()

proc roundL(a: float32): uint16 =
  uint16(round(clamp(a, 0, 1) * 65535))

proc roundAB(c: CSSColorComponent): int32 =
  var a = c.n
  if c.t == ccctPercentage:
    a *= 0.004
  a = round(a * 65535)
  if a >= 2147483520'f32:
    return int32.high
  if a <= -2147483520'f32:
    return int32.low + 1 # allow negation without overflow
  int32(a)

proc parseOkLight(c: CSSColorComponent): Opt[uint16] =
  case c.t
  of ccctNumber: return ok(roundL(c.n))
  of ccctPercentage: return ok(roundL(c.n / 100))
  of ccctNone: return ok(0)
  else: return err()

proc parseOkAB(c: CSSColorComponent): Opt[int32] =
  case c.t
  of ccctNumber, ccctPercentage: return ok(roundAB(c))
  of ccctNone: return ok(0)
  else: return err()

proc parseOkC(c: CSSColorComponent): Opt[int32] =
  case c.t
  of ccctNumber, ccctPercentage: return ok(max(roundAB(c), 0))
  of ccctNone: return ok(0)
  else: return err()

proc parseAlphaComponent(ctx: var CSSParser; legacy: bool;
    fallback: uint8): Opt[uint8] =
  if ctx.skipBlanksCheckHas().isOk and ctx.peekTokenType() != cttRparen:
    if ctx.peekTokenType() != (if legacy: cttComma else: cttSlash):
      return err()
    ctx.seekToken()
    let v4 = ?ctx.parseColorComponent()
    case v4.t
    of ccctPercentage:
      return ok(uint8(clamp(v4.n, 0, 100) * 2.55 + 0.5))
    of ccctNumber:
      return ok(uint8(clamp(v4.n, 0, 1) * 255 + 0.5))
    else:
      return err()
  return ok(fallback)

proc parseLegacyColorFun(ctx: var CSSParser; ft: CSSFunctionType):
    Opt[CSSColor] =
  let v1 = ?ctx.parseColorComponent()
  ?ctx.skipBlanksCheckHas()
  let legacy = ctx.peekTokenType() == cttComma
  if legacy:
    ctx.seekToken()
  let v2 = ?ctx.parseColorComponent()
  if legacy:
    ?ctx.skipBlanksCheckHas()
    if ctx.consume().t != cttComma:
      return err()
  let v3 = ?ctx.parseColorComponent()
  if legacy and (v1.t == ccctNone or v2.t == ccctNone or v3.t == ccctNone):
    return err() # legacy doesn't accept "none"
  let a = ?ctx.parseAlphaComponent(legacy, fallback = 255)
  case ft
  of cftRgb, cftRgba:
    if legacy and (v1.t != v2.t or v2.t != v3.t):
      return err()
    let r = ?parseRGBComponent(v1)
    let g = ?parseRGBComponent(v2)
    let b = ?parseRGBComponent(v3)
    return ok(rgba(r, g, b, a).cssColor())
  of cftHsl, cftHsla:
    if legacy and (v1.t == ccctNone or v2.t != ccctPercentage or
        v3.t != ccctPercentage):
      return err()
    let h = ?parseHue(v1)
    let s = ?parseSatOrLight(v2)
    let l = ?parseSatOrLight(v3)
    return ok(hsla(h, s, l, a).argb().cssColor())
  else:
    return err()

proc parseNewColorFun(ctx: var CSSParser; ft: CSSFunctionType): Opt[CSSColor] =
  let v1 = ?ctx.parseColorComponent()
  let v2 = ?ctx.parseColorComponent()
  let v3 = ?ctx.parseColorComponent()
  let a = ?ctx.parseAlphaComponent(legacy = false, fallback = 255)
  case ft
  of cftOklab:
    let L = ?parseOkLight(v1)
    let A = ?parseOkAB(v2)
    let B = ?parseOkAB(v3)
    return ok(oklab(L, A, B).rgb().argb(a).cssColor())
  of cftOklch:
    let L = ?parseOkLight(v1)
    let C = ?parseOkC(v2)
    let H = ?parseHue(v3)
    return ok(oklch(L, C, H).rgb().argb(a).cssColor())
  else:
    return err()

proc parseRelativeColorFun(ctx: var CSSParser; orig: CSSColor;
    ft: CSSFunctionType): Opt[CSSColor] =
  if orig.t notin {cctArgb, cctOklab}:
    #TODO we'll have to do something with ccctCurrent eventually
    return err()
  let v1 = ?ctx.parseColorComponent()
  let v2 = ?ctx.parseColorComponent()
  let v3 = ?ctx.parseColorComponent()
  let a = ?ctx.parseAlphaComponent(legacy = false, fallback = orig.a)
  case ft
  of cftRgb, cftRgba:
    let orig = orig.argb()
    let r = if v1.t == ccctR: orig.r else: ?parseRGBComponent(v1)
    let g = if v2.t == ccctG: orig.g else: ?parseRGBComponent(v2)
    let b = if v3.t == ccctB: orig.b else: ?parseRGBComponent(v3)
    return ok(rgba(r, g, b, a).cssColor())
  of cftHsl, cftHsla:
    let orig = orig.argb().rgb().hsl()
    let h = if v1.t == ccctH: orig.h else: ?parseHue(v1)
    let s = if v2.t == ccctS: orig.s else: ?parseSatOrLight(v2)
    let l = if v3.t == ccctL: orig.l else: ?parseSatOrLight(v3)
    return ok(hsla(h, s, l, a).argb().cssColor())
  of cftOklab:
    let orig = orig.oklab()
    let L = if v1.t == ccctL: orig.L else: ?parseOkLight(v1)
    let A = if v2.t == ccctA: orig.A else: ?parseOkAB(v2)
    let B = if v3.t == ccctB: orig.B else: ?parseOkAB(v3)
    return ok(oklab(L, A, B).rgb().argb(a).cssColor())
  of cftOklch:
    let orig = orig.oklab()
    let L = if v1.t == ccctL: orig.L else: ?parseOkLight(v1)
    let C = if v2.t == ccctC: orig.C else: ?parseOkC(v2)
    let H = if v3.t == ccctH: orig.H else: ?parseHue(v3)
    return ok(oklch(L, C, H).rgb().argb(a).cssColor())
  else:
    return err()

proc ansiColorNumeric(n: int32): Opt[CSSColor] =
  if n < 0 or n > 255:
    return err()
  ok(ANSIColor(n).cssColor())

# syntax: -cha-ansi( number | ident )
# where number is an ANSI color (0..255)
# and ident is in NameTable and may start with "bright-"
proc parseANSI(ctx: var CSSParser): Opt[CSSColor] =
  ?ctx.skipBlanksCheckHas()
  let tok = ctx.consume()
  case tok.t
  of cttNumber:
    return ansiColorNumeric(tok.toi)
  of cttFunction:
    if tok.ft != cftCalc:
      ctx.skipFunction()
      return err()
    let res = ?ctx.parseCalc(nil)
    if res.t == ccstNumber:
      return ansiColorNumeric(int32(res.n))
  of cttIdent:
    var name = tok.s
    if name.equalsIgnoreCase("default"):
      return ok(defaultColor.cssColor())
    var bright = false
    if name.startsWithIgnoreCase("bright-"):
      bright = true
      name = name.substr("bright-".len)
    const NameTable = [
      str("black"),
      str("red"),
      str("green"),
      str("yellow"),
      str("blue"),
      str("magenta"),
      str("cyan"),
      str("white")
    ]
    for i, it in NameTable.mypairs:
      if it.equalsIgnoreCase(name):
        var u = uint8(i)
        if bright:
          u += 8
        return ok(ANSIColor(u).cssColor())
  else: discard
  return err()

proc parseColorFun(ctx: var CSSParser; ft: CSSFunctionType;
    attrs: WindowAttributes): Opt[CSSColor] =
  ?ctx.skipBlanksCheckHas()
  let resx = if ctx.peekIdentNoCase("from"):
    ctx.seekToken()
    let origin = ?ctx.parseColor(attrs)
    ctx.parseRelativeColorFun(origin, ft)
  else:
    case ft
    of cftRgb, cftRgba, cftHsl, cftHsla: ctx.parseLegacyColorFun(ft)
    of cftOklab, cftOklch: ctx.parseNewColorFun(ft)
    of cftChaAnsi: ctx.parseANSI()
    of cftLightDark:
      let light = ?ctx.parseColor(attrs)
      if not ctx.has() or ctx.peekTokenType() != cttComma:
        return err()
      ctx.seekToken()
      let dark = ?ctx.parseColor(attrs)
      if attrs.prefersDark:
        ok(dark)
      else:
        ok(light)
    else: return err()
  let res = ?resx
  ?ctx.checkFunctionEnd()
  ok(res)

proc parseColor*(ctx: var CSSParser; attrs: WindowAttributes): Opt[CSSColor] =
  ?ctx.skipBlanksCheckHas()
  let tok = ctx.consume()
  case tok.t
  of cttHash:
    let c = ?parseHexColor(tok.s.toOpenArray())
    return ok(c.cssColor())
  of cttIdent:
    if tok.s.equalsIgnoreCase("transparent"):
      return ok(rgba(0, 0, 0, 0).cssColor())
    if tok.s.equalsIgnoreCase("currentcolor"):
      return ok(cssCurrentColor())
    if x := namedRGBColor(tok.s.toOpenArray()):
      return ok(x.cssColor())
    elif tok.s.equalsIgnoreCase("canvas") or
        tok.s.equalsIgnoreCase("canvastext"):
      # Not really compliant, but if you're setting text color to
      # canvas you're doing it wrong anyway.
      return ok(defaultColor.cssColor())
    else:
      return err()
  of cttFunction:
    #TODO add some sub-parser interface because this is horrible
    let res = ctx.parseColorFun(tok.ft, attrs)
    if res.isErr:
      ctx.skipFunction()
    return res
  else:
    return err()

proc parseLength*(ctx: var CSSParser; attrs: WindowAttributes;
    hasAuto = true; allowNegative = true): Opt[CSSLength] =
  ?ctx.skipBlanksCheckHas()
  case (let tok = ctx.consume(); tok.t)
  of cttNumber:
    if tok.num == 0:
      return ok(CSSLengthZero)
  of cttPercentage:
    let n = tok.num
    if not allowNegative and n < 0:
      return err()
    return ok(cssLengthPerc(n))
  of cttDimension:
    if not allowNegative and tok.num < 0:
      return err()
    return parseLength(tok, attrs)
  of cttIdent:
    if hasAuto and tok.s.equalsIgnoreCase("auto"):
      return ok(CSSLengthAuto)
  of cttFunction:
    if tok.ft != cftCalc:
      ctx.skipFunction()
      return err()
    let res = ?ctx.parseCalc(unsafeAddr attrs)
    if res.t == ccstLength:
      return ok(res.l)
  else: discard
  err()

proc parseLength*(toks: openArray[CSSToken]; attrs: WindowAttributes;
    hasAuto = true; allowNegative = true): Opt[CSSLength] =
  var ctx = initCSSParser(toks)
  return ctx.parseLength(attrs, hasAuto, allowNegative)

proc parseAbsoluteLength(tok: CSSToken; attrs: WindowAttributes):
    Opt[CSSLength] =
  case tok.t
  of cttNumber:
    if tok.num == 0:
      return ok(CSSLengthZero)
  of cttDimension:
    if tok.num >= 0:
      return parseLength(tok, attrs)
  else: discard
  err()

proc parseQuotes(ctx: var CSSParser): Opt[CSSQuotes] =
  case ctx.peekTokenType()
  of cttIdent:
    let tok = ctx.consume()
    if tok.s.equalsIgnoreCase("auto"):
      return ok(nil)
    elif tok.s.equalsIgnoreCase("none"):
      return ok(CSSQuotes())
    return err()
  of cttString:
    var res = CSSQuotes()
    while ctx.has():
      ?ctx.skipBlanksCheckHas()
      if ctx.peekTokenType() != cttString:
        return err()
      let tok1 = ctx.consume()
      ?ctx.skipBlanksCheckHas()
      if ctx.peekTokenType() != cttString:
        return err()
      let tok2 = ctx.consume()
      res.qs.add((tok1.s, tok2.s))
    return ok(move(res))
  else:
    return err()

type CSSContentInit = object
  head: CSSContent
  tail: CSSContent

proc add(init: var CSSContentInit; content: CSSContent) =
  if init.tail != nil:
    init.tail.next = content
  else:
    init.head = content
  init.tail = content

proc parseContent(ctx: var CSSParser): Opt[CSSContent] =
  var init = CSSContentInit()
  ctx.skipBlanks()
  while ctx.has():
    case (let tok = ctx.consume(); tok.t)
    of cttIdent:
      let content = if tok.s.equalsIgnoreCase("open-quote"):
        CSSContent(t: ContentOpenQuote)
      elif tok.s.equalsIgnoreCase("no-open-quote"):
        CSSContent(t: ContentNoOpenQuote)
      elif tok.s.equalsIgnoreCase("close-quote"):
        CSSContent(t: ContentCloseQuote)
      elif tok.s.equalsIgnoreCase("no-close-quote"):
        CSSContent(t: ContentNoCloseQuote)
      else:
        nil
      if content != nil:
        init.add(content)
    of cttSlash:
      break
    of cttString:
      init.add(CSSContent(t: ContentString, s: tok.s))
    of cttWhitespace:
      discard
    of cttFunction:
      case tok.ft
      of cftCounter:
        ctx.skipBlanks()
        if ctx.peekTokenType() != cttIdent:
          ctx.skipFunction()
          return err()
        let name = ctx.consume().s.toAtom()
        var style = ListStyleTypeDecimal
        ctx.skipBlanks()
        if ctx.has() and (let tok = ctx.consume(); tok.t != cttRparen):
          if tok.t != cttComma:
            ctx.skipFunction()
            return err()
          ctx.skipBlanks()
          if ctx.has() and (let tok = ctx.consume(); tok.t != cttRparen):
            # stick with decimal if not found
            style = parseIdent[CSSListStyleType](tok).get(style)
            ctx.skipBlanks()
            if ctx.consume().t != cttRparen:
              ctx.skipFunction()
              return err()
        init.add(CSSContent(
          t: ContentCounter,
          counter: name,
          counterStyle: style
        ))
      else:
        ctx.skipFunction()
        return err()
    else:
      return err()
  ok(init.head)

proc parseFontWeight(ctx: var CSSParser): Opt[int32] =
  let tok = ctx.consume()
  case tok.t
  of cttIdent:
    const FontWeightMap = {
      "bold": 700,
      "bolder": 700,
      "normal": 400,
      "lighter": 400
    }
    let i = FontWeightMap.parseIdent(tok)
    if i != -1:
      return ok(int32(i))
  elif tok.t == cttNumber:
    let i = tok.toi
    if i in 1i32..1000i32:
      return ok(i)
  return err()

proc parseTextDecoration(ctx: var CSSParser): Opt[set[CSSTextDecoration]] =
  var s: set[CSSTextDecoration] = {}
  while ctx.has():
    let tok = ctx.consume()
    if tok.t == cttIdent:
      let td = ?parseIdent[CSSTextDecoration](tok)
      if td == TextDecorationNone:
        if s != {}:
          return err()
        return ok(s)
      s.incl(td)
  return ok(s)

proc parseCounterSet(ctx: var CSSParser; n: int32): Opt[CSSCounterSetList] =
  let res = CSSCounterSetList()
  while ctx.has():
    if ctx.peekTokenType() != cttIdent:
      return err()
    let tok = ctx.consume()
    var r = CSSCounterSet(name: tok.s.toAtom())
    ctx.skipBlanks()
    if ctx.has() and ctx.peekTokenType() == cttNumber:
      r.num = ctx.consume().toi
      res.s.add(r)
    else:
      r.num = n
      res.s.add(r)
    ctx.skipBlanks()
  return ok(res)

proc parseMaxSize(ctx: var CSSParser; attrs: WindowAttributes):
    Opt[CSSLength] =
  ?ctx.skipBlanksCheckHas()
  if ctx.peekTokenType() == cttIdent and
      ctx.consume().s.equalsIgnoreCase("none"):
    return ok(CSSLengthAuto)
  return ctx.parseLength(attrs, hasAuto = true, allowNegative = false)

#TODO should be URL (parsed with baseurl of document...)
proc parseURL*(ctx: var CSSParser; tok: CSSToken; src = false): Opt[Str] =
  case tok.t
  of cttUrl: return ok(tok.s)
  of cttString:
    if src:
      return err()
    return ok(tok.s)
  of cttFunction:
    if tok.ft != cftUrl and (not src or tok.ft != cftSrc):
      return err()
    ?ctx.skipBlanksCheckHas()
    let tok = ctx.consume()
    if tok.t != cttString:
      return err()
    ctx.skipBlanks()
    if ctx.has() and ctx.consume().t != cttRparen:
      ctx.skipFunction()
      return err()
    return ok(tok.s)
  else: return err()

#TODO this should be bg-image, add gradient, etc etc
proc parseImage(ctx: var CSSParser): Opt[NetworkBitmap] =
  #TODO bg-image only
  ?ctx.skipBlanksCheckHas()
  let tok = ctx.consume()
  if tok.t == cttIdent and tok.s.equalsIgnoreCase("none"):
    return ok(nil)
  let url = ?ctx.parseURL(tok, src = true)
  #TODO do something with the URL
  discard url
  return ok(NetworkBitmap(cacheId: -1, imageId: -1))

proc parseInteger(ctx: var CSSParser; range: Slice[int32]): Opt[int32] =
  let i = ?ctx.consumeInt()
  if i in range:
    return ok(i)
  return err()

proc parseZIndex(ctx: var CSSParser): Opt[CSSZIndex] =
  if ctx.peekIdentNoCase("auto"):
    ctx.seekToken()
    return ok(CSSZIndexAuto)
  let n = ?ctx.parseInteger(int32.low .. int32.high)
  return ok(CSSZIndex(n))

proc parseNumber(ctx: var CSSParser; range: Slice[float32]): Opt[float32] =
  let tok = ctx.peekToken()
  if tok.t == cttNumber:
    if (let n = tok.num; n in range):
      ctx.seekToken()
      return ok(n)
  return err()

type LineWidthKeyword = enum
  lwkThin = (1, "thin")
  lwkMedium = (2, "medium")
  lwkThick = (3, "thick")

proc parseLineWidth(ctx: var CSSParser; attrs: WindowAttributes): Opt[float32] =
  let tok = ctx.peekToken()
  if tok.t == cttIdent:
    ctx.seek()
    let s = ?parseEnumNoCase[LineWidthKeyword](tok.s)
    return ok(float32(s))
  let l = ?ctx.parseLength(attrs, hasAuto = false, allowNegative = false)
  if l.isPerc:
    return err()
  ok(l.npx)

proc parseDisplayIdent(tok: CSSToken): Opt[CSSDisplay] =
  const DisplayIdentMap = getIdentMap(CSSDisplay.low, DisplayInlineGrid)
  let n = DisplayIdentMap.parseIdent(tok)
  if n == -1:
    return err()
  ok(CSSDisplay(n))

proc parseDisplay(ctx: var CSSParser): Opt[CSSDisplay] =
  var outer = DisplayNone
  var res = DisplayNone
  var listItem = false
  var i = 0
  while i < 3 and ctx.skipBlanksCheckHas().isOk:
    let tok = ctx.consume()
    if d1 := parseDisplayIdent(tok):
      if i == 0 and ctx.skipBlanksCheckDone().isOk:
        return ok(d1)
      if outer == DisplayNone and d1 in {DisplayInline, DisplayBlock}:
        outer = d1
      elif res == DisplayNone and
          d1 in {DisplayFlowRoot, DisplayTable, DisplayFlex, DisplayGrid}:
        res = d1
      elif not listItem and d1 == DisplayListItem:
        listItem = true
      else:
        return err()
    elif res == DisplayNone and tok.s.equalsIgnoreCase("flow"):
      res = DisplayBlock
    else:
      return err()
    inc i
  if outer == DisplayInline:
    case res
    of DisplayFlowRoot: res = DisplayInlineBlock
    of DisplayTable: res = DisplayInlineTable
    of DisplayFlex: res = DisplayInlineFlex
    of DisplayGrid: res = DisplayInlineGrid
    of DisplayNone: res = DisplayInline
    else: discard
  if listItem:
    case res
    of DisplayBlock, DisplayNone: res = DisplayListItem
    of DisplayInline: res = DisplayInlineListItem
    of DisplayFlowRoot: res = DisplayFlowRootListItem
    of DisplayInlineBlock: res = DisplayInlineBlockListItem
    else: return err()
  ok(res)

proc makeEntry*(t: CSSPropertyType; counter: CSSCounterSetList):
    CSSComputedEntry =
  return CSSComputedEntry(et: ceCounter, p: wide(t), counter: counter)

proc makeEntry(t: CSSPropertyType; hword: CSSValueHWord): CSSComputedEntry =
  return CSSComputedEntry(et: ceHWord, p: wide(t), hword: hword)

proc makeEntry(t: CSSPropertyType; word: CSSValueWord): CSSComputedEntry =
  return CSSComputedEntry(et: ceWord, p: wide(t), word: word)

proc makeEntry*(t: CSSPropertyType; bit: CSSValueBit): CSSComputedEntry =
  return CSSComputedEntry(et: ceBit, p: wide(t), bit: bit.dummy)

proc makeEntry(t: CSSPropertyType; global: CSSGlobalType): CSSComputedEntry =
  return CSSComputedEntry(et: ceGlobal, p: wide(t), global: global)

proc makeEntry*(t: CSSPropertyType; length: CSSLength): CSSComputedEntry =
  var w: CSSValueWord
  w.length = length
  makeEntry(t, w)

proc makeEntry*(t: CSSPropertyType; color: CSSColor): CSSComputedEntry =
  makeEntry(t, CSSValueWord(color: color))

proc makeEntry(t: CSSPropertyType; zIndex: CSSZIndex): CSSComputedEntry =
  var w: CSSValueWord
  w.zIndex = zIndex
  makeEntry(t, w)

proc makeEntry*(t: CSSPropertyType; integer: int32): CSSComputedEntry =
  makeEntry(t, CSSValueHWord(integer: integer))

proc makeEntry*(t: CSSPropertyType; number: float32): CSSComputedEntry =
  makeEntry(t, CSSValueHWord(number: number))

proc makeEntry(t: CSSPropertyType; image: NetworkBitmap): CSSComputedEntry =
  CSSComputedEntry(et: ceImage, p: wide(t), image: image)

proc makeEntry(t: CSSPropertyType; content: CSSContent): CSSComputedEntry =
  CSSComputedEntry(et: ceContent, p: wide(t), content: content)

proc makeEntry(t: CSSPropertyType; quotes: CSSQuotes): CSSComputedEntry =
  CSSComputedEntry(et: ceQuotes, p: wide(t), quotes: quotes)

template makeEntry*[T: enum|set](t: CSSPropertyType; val: T): CSSComputedEntry =
  CSSComputedEntry(et: ceBit, p: wide(t), bit: cast[uint8](val))

proc parseDeclWithVar0(ctx: var CSSParser; nested: bool): seq[CSSVarItem] =
  ctx.skipBlanks()
  var parenStackTop = cttColon
  var parenStack: seq[CSSTokenType] = @[]
  var items: seq[CSSVarItem] = @[]
  while ctx.has():
    let tok = ctx.consume()
    if tok.t == cttFunction and tok.ft == cftVar:
      if ctx.skipBlanksCheckHas().isErr:
        return @[]
      let tok = ctx.consume()
      if tok.t != cttIdent:
        return @[]
      var name = tok.s.substr(2).toAtom()
      ctx.skipBlanks()
      var fallback: seq[CSSVarItem]
      if ctx.has() and (let tok = ctx.consume(); tok.t != cttRparen):
        if tok.t != cttComma:
          return @[]
        if ctx.skipBlanksCheckHas().isOk:
          if ctx.peekTokenType() != cttRparen:
            fallback = ctx.parseDeclWithVar0(nested = true)
            if fallback.len == 0:
              return @[] # error in parsing fallback
          else:
            ctx.seekToken()
      items.add(CSSVarItem(
        t: cvitVar,
        name: move(name),
        fallback: move(fallback)
      ))
    elif nested and tok.t == cttRparen and parenStackTop == cttColon:
      break
    else:
      if items.len == 0 or items[^1].name != CAtomNull:
        items.add(CSSVarItem(t: cvitToks, name: CAtomNull))
      let pair = tok.t.tokenPair
      if pair != tok.t:
        if parenStackTop != cttColon:
          parenStack.add(parenStackTop)
        parenStackTop = pair
      elif tok.t in {cttRparen, cttRbracket, cttRbrace}:
        if nested and parenStackTop != tok.t:
          return @[] # invalid
        if parenStack.len > 0:
          parenStackTop = parenStack.pop()
        else:
          parenStackTop = cttColon
      items[^1].toks.add(tok)
  move(items)

proc parseDeclWithVar1*(value: openArray[CSSToken]): seq[CSSVarItem] =
  var ctx = initCSSParser(value)
  ctx.parseDeclWithVar0(nested = false)

proc parseDeclWithVar*(p: CSSWidePropertyType; value: openArray[CSSToken]):
    Opt[CSSComputedEntry] =
  var items = parseDeclWithVar1(value)
  if items.len == 0:
    return err()
  let cvar = CSSVarEntry(items: move(items))
  return ok(CSSComputedEntry(et: ceVar, p: p, cvar: cvar))

proc toAlignItems(val: CSSAlignSelf): CSSAlignItems =
  CSSAlignItems(int(val) - 1)

proc getAlignSelf*(computed: CSSValues; alignItems: CSSAlignItems):
    CSSAlignItems =
  let alignSelf = computed{"align-self"}
  if alignSelf == AlignSelfAuto:
    return alignItems
  alignSelf.toAlignItems()

proc parseValue(ctx: var CSSParser; t: CSSPropertyType;
    entry: var CSSComputedEntry; attrs: WindowAttributes): Opt[void] =
  ?ctx.skipBlanksCheckHas()
  let v = valueType(t)
  entry = case v
  of cvtDisplay: makeEntry(t, ?parseDisplay(ctx))
  of cvtWhiteSpace: makeEntry(t, ?parseIdent[CSSWhiteSpace](ctx))
  of cvtWordBreak: makeEntry(t, ?parseIdent[CSSWordBreak](ctx))
  of cvtListStyleType: makeEntry(t, ?parseIdent[CSSListStyleType](ctx))
  of cvtFontStyle: makeEntry(t, ?parseIdent[CSSFontStyle](ctx))
  of cvtColor: makeEntry(t, ?ctx.parseColor(attrs))
  of cvtLength:
    case t
    of cptMinWidth, cptMinHeight:
      makeEntry(t, ?ctx.parseLength(attrs, hasAuto = true,
        allowNegative = false))
    of cptMaxWidth, cptMaxHeight:
      makeEntry(t, ?ctx.parseMaxSize(attrs))
    of cptPaddingLeft, cptPaddingRight, cptPaddingTop, cptPaddingBottom:
      makeEntry(t, ?ctx.parseLength(attrs, hasAuto = false,
        allowNegative = false))
    #TODO content for flex-basis
    else:
      makeEntry(t, ?ctx.parseLength(attrs, hasAuto = true,
        allowNegative = true))
  of cvtContent: makeEntry(t, ?ctx.parseContent())
  of cvtInteger:
    case t
    of cptFontWeight: makeEntry(t, ?ctx.parseFontWeight())
    of cptChaColspan: makeEntry(t, ?ctx.parseInteger(1i32 .. 1000i32))
    of cptChaRowspan: makeEntry(t, ?ctx.parseInteger(0i32 .. 65534i32))
    else: return err()
  of cvtZIndex: makeEntry(t, ?ctx.parseZIndex())
  of cvtTextDecoration: makeEntry(t, ?ctx.parseTextDecoration())
  of cvtVerticalAlign: makeEntry(t, ?parseIdent[CSSVerticalAlign](ctx))
  of cvtTextAlign: makeEntry(t, ?parseIdent[CSSTextAlign](ctx))
  of cvtListStylePosition: makeEntry(t, ?parseIdent[CSSListStylePosition](ctx))
  of cvtPosition: makeEntry(t, ?parseIdent[CSSPosition](ctx))
  of cvtCaptionSide: makeEntry(t, ?parseIdent[CSSCaptionSide](ctx))
  of cvtBorderCollapse: makeEntry(t, ?parseIdent[CSSBorderCollapse](ctx))
  of cvtBorderStyle: makeEntry(t, ?parseIdent[CSSBorderStyle](ctx))
  of cvtQuotes: makeEntry(t, ?ctx.parseQuotes())
  of cvtCounterSet:
    let n = if t == cptCounterIncrement: 1i32 else: 0i32
    makeEntry(t, ?ctx.parseCounterSet(n))
  of cvtImage: makeEntry(t, ?ctx.parseImage())
  of cvtFloat: makeEntry(t, ?parseIdent[CSSFloat](ctx))
  of cvtVisibility: makeEntry(t, ?parseIdent[CSSVisibility](ctx))
  of cvtBoxSizing: makeEntry(t, ?parseIdent[CSSBoxSizing](ctx))
  of cvtClear: makeEntry(t, ?parseIdent[CSSClear](ctx))
  of cvtTextTransform: makeEntry(t, ?parseIdent[CSSTextTransform](ctx))
  of cvtBgcolorIsCanvas: return err() # internal value
  of cvtFlexDirection: makeEntry(t, ?parseIdent[CSSFlexDirection](ctx))
  of cvtFlexWrap: makeEntry(t, ?parseIdent[CSSFlexWrap](ctx))
  of cvtNumber:
    if t == cptOpacity:
      makeEntry(t, ?ctx.parseNumber(0f32..1f32))
    else: # flex-grow, flex-shrink
      makeEntry(t, ?ctx.parseNumber(0f32..float32.high))
  of cvtOverflow: makeEntry(t, ?parseIdent[CSSOverflow](ctx))
  of cvtLineWidth: makeEntry(t, ?ctx.parseLineWidth(attrs))
  of cvtJustifyContent: makeEntry(t, ?parseIdent[CSSJustifyContent](ctx))
  of cvtAlignSelf: makeEntry(t, ?parseIdent[CSSAlignSelf](ctx))
  of cvtAlignItems:
    let x = ?parseIdent[CSSAlignSelf](ctx)
    if x == AlignSelfAuto:
      return err()
    makeEntry(t, x.toAlignItems())
  ok()

proc getInitialColor(t: CSSPropertyType): CSSColor =
  case t
  of cptBackgroundColor: return rgba(0, 0, 0, 0).cssColor()
  of cptBorderLeftColor, cptBorderRightColor, cptBorderTopColor,
      cptBorderBottomColor:
    return cssCurrentColor()
  else: return defaultColor.cssColor()

proc getInitialLength(t: CSSPropertyType): CSSLength =
  case t
  of cptWidth, cptHeight, cptLeft, cptRight, cptTop, cptBottom, cptMaxWidth,
      cptMaxHeight, cptMinWidth, cptMinHeight, cptFlexBasis:
    return CSSLengthAuto
  of cptFontSize:
    return cssLength(16)
  else:
    return CSSLengthZero

proc getInitialInteger(t: CSSPropertyType): int32 =
  case t
  of cptChaColspan, cptChaRowspan:
    return 1
  of cptFontWeight:
    return 400 # normal
  else:
    return 0

proc getInitialNumber(t: CSSPropertyType): float32 =
  if t in {cptFlexShrink, cptOpacity}:
    return 1
  return 0

proc getDefaultHWord(t: CSSPropertyType): CSSValueHWord =
  case valueType(t)
  of cvtInteger: return CSSValueHWord(integer: getInitialInteger(t))
  of cvtNumber: return CSSValueHWord(number: getInitialNumber(t))
  of cvtLineWidth: return CSSValueHWord(lineWidth: 1) # medium
  else: return CSSValueHWord(dummy: 0)

proc getDefaultWord(t: CSSPropertyType): CSSValueWord =
  case valueType(t)
  of cvtColor: return CSSValueWord(color: getInitialColor(t))
  of cvtLength: return CSSValueWord(length: getInitialLength(t))
  of cvtZIndex: return CSSValueWord(zIndex: CSSZIndexAuto)
  else: return CSSValueWord(dummy: 0)

proc makeDefaultEntry(t: CSSPropertyType): CSSComputedEntry =
  case t.reprType
  of cprtBit: return makeEntry(t, CSSValueBit(dummy: 0))
  of cprtHWord: return makeEntry(t, getDefaultHWord(t))
  of cprtWord: return makeEntry(t, getDefaultWord(t))
  of cprtCounter: return makeEntry(t, CSSCounterSetList(nil))
  of cprtContent: return makeEntry(t, CSSContent(nil))
  of cprtQuotes: return makeEntry(t, CSSQuotes(nil))
  of cprtImage: return makeEntry(t, NetworkBitmap(nil))

const ShorthandMap* = [
  cstNone: @[],
  cstAll: @[],
  cstMargin: @[cptMarginTop, cptMarginRight, cptMarginBottom, cptMarginLeft],
  cstPadding: @[cptPaddingTop, cptPaddingRight, cptPaddingBottom,
    cptPaddingLeft],
  cstInset: @[cptTop, cptRight, cptBottom, cptLeft],
  cstBorderStyle: @[cptBorderTopStyle, cptBorderRightStyle,
    cptBorderBottomStyle, cptBorderLeftStyle],
  cstBorderColor: @[cptBorderTopColor, cptBorderRightColor,
    cptBorderBottomColor, cptBorderLeftColor],
  cstBorderWidth: @[cptBorderTopWidth, cptBorderRightWidth,
    cptBorderBottomWidth, cptBorderLeftWidth],
  cstBackground: @[cptBackgroundColor, cptBackgroundImage],
  cstListStyle: @[cptListStylePosition, cptListStyleType],
  cstFlex: @[cptFlexGrow, cptFlexShrink, cptFlexBasis],
  cstFlexFlow: @[cptFlexDirection, cptFlexWrap],
  cstOverflow: @[cptOverflowX, cptOverflowY],
  cstVerticalAlign: @[cptVerticalAlign, cptVerticalAlignLength],
  cstBorderSpacing: @[cptBorderSpacingInline, cptBorderSpacingBlock],
  cstBorderBottom: @[cptBorderBottomStyle, cptBorderBottomColor,
    cptBorderBottomWidth],
  cstBorderLeft: @[cptBorderLeftStyle, cptBorderLeftColor, cptBorderLeftWidth],
  cstBorderRight: @[cptBorderRightStyle, cptBorderRightColor,
    cptBorderRightWidth],
  cstBorderTop: @[cptBorderTopStyle, cptBorderTopColor, cptBorderTopWidth],
  cstBorder: @[cptBorderTopStyle, cptBorderRightStyle, cptBorderBottomStyle,
    cptBorderLeftStyle, cptBorderTopColor, cptBorderRightColor,
    cptBorderBottomColor, cptBorderLeftColor, cptBorderTopWidth,
    cptBorderRightWidth, cptBorderBottomWidth, cptBorderLeftWidth],
  cstMarginInlineStart: @[cptMarginLeft],
  cstMarginInlineEnd: @[cptMarginRight],
  cstMarginBlockStart: @[cptMarginTop],
  cstMarginBlockEnd: @[cptMarginBottom],
  cstMarginInline: @[cptMarginLeft, cptMarginRight],
  cstMarginBlock: @[cptMarginTop, cptMarginBottom],
  cstPaddingInlineStart: @[cptPaddingLeft],
  cstPaddingInlineEnd: @[cptPaddingRight],
  cstPaddingBlockStart: @[cptPaddingTop],
  cstPaddingBlockEnd: @[cptPaddingBottom],
  cstPaddingInline: @[cptPaddingLeft, cptPaddingRight],
  cstPaddingBlock: @[cptPaddingTop, cptPaddingBottom],
  cstInsetInlineStart: @[cptLeft],
  cstInsetInlineEnd: @[cptRight],
  cstInsetBlockStart: @[cptTop],
  cstInsetBlockEnd: @[cptBottom],
  cstInsetInline: @[cptLeft, cptRight],
  cstInsetBlock: @[cptTop, cptBottom],
  cstBorderInlineStartStyle: @[cptBorderLeftStyle],
  cstBorderInlineEndStyle: @[cptBorderRightStyle],
  cstBorderBlockStartStyle: @[cptBorderTopStyle],
  cstBorderBlockEndStyle: @[cptBorderBottomStyle],
  cstBorderInlineStyle: @[cptBorderLeftStyle, cptBorderRightStyle],
  cstBorderBlockStyle: @[cptBorderTopStyle, cptBorderBottomStyle],
  cstBorderInlineStartColor: @[cptBorderLeftColor],
  cstBorderInlineEndColor: @[cptBorderRightColor],
  cstBorderBlockStartColor: @[cptBorderTopColor],
  cstBorderBlockEndColor: @[cptBorderBottomColor],
  cstBorderInlineColor: @[cptBorderLeftColor, cptBorderRightColor],
  cstBorderBlockColor: @[cptBorderTopColor, cptBorderBottomColor],
  cstBorderInlineStartWidth: @[cptBorderLeftWidth],
  cstBorderInlineEndWidth: @[cptBorderRightWidth],
  cstBorderBlockStartWidth: @[cptBorderTopWidth],
  cstBorderBlockEndWidth: @[cptBorderBottomWidth],
  cstBorderInlineWidth: @[cptBorderLeftWidth, cptBorderRightWidth],
  cstBorderBlockWidth: @[cptBorderTopWidth, cptBorderBottomWidth],
  cstBorderInlineStart: @[cptBorderLeftStyle, cptBorderLeftColor,
    cptBorderLeftWidth],
  cstBorderInlineEnd: @[cptBorderRightStyle, cptBorderRightColor,
    cptBorderRightWidth],
  cstBorderBlockStart: @[cptBorderTopStyle, cptBorderTopColor,
    cptBorderTopWidth],
  cstBorderBlockEnd: @[cptBorderBottomStyle, cptBorderBottomColor,
    cptBorderBottomWidth],
  cstBorderInline: @[cptBorderLeftStyle, cptBorderLeftColor,
    cptBorderLeftWidth, cptBorderRightStyle, cptBorderRightColor,
    cptBorderRightWidth],
  cstBorderBlock: @[cptBorderTopStyle, cptBorderTopColor,
    cptBorderTopWidth, cptBorderBottomStyle, cptBorderBottomColor,
    cptBorderBottomWidth],
  cstOverflowInline: @[cptOverflowX],
  cstOverflowBlock: @[cptOverflowY],
  cstInlineSize: @[cptWidth],
  cstBlockSize: @[cptHeight],
  cstMinInlineSize: @[cptMinWidth],
  cstMinBlockSize: @[cptMinHeight],
  cstMaxInlineSize: @[cptMaxWidth],
  cstMaxBlockSize: @[cptMaxHeight],
]

proc parseBorder(ctx: var CSSParser; sh: CSSShorthandType;
    attrs: WindowAttributes; res: var seq[CSSComputedEntry]): Opt[void] =
  var style = makeDefaultEntry(cptBorderLeftStyle)
  var color = makeDefaultEntry(cptBorderLeftColor)
  var width = makeDefaultEntry(cptBorderLeftWidth)
  var nstyle = 0u
  var ncolor = 0u
  var nwidth = 0u
  while ctx.has():
    case ctx.peekTokenType()
    of cttHash:
      color = makeEntry(cptBorderLeftColor, ?ctx.parseColor(attrs))
      inc ncolor
    of cttIdent:
      let s = ctx.peekToken().s
      if x := parseEnumNoCase[CSSBorderStyle](s):
        ctx.seek()
        style = makeEntry(cptBorderLeftStyle, x)
        inc nstyle
      elif x := parseEnumNoCase[LineWidthKeyword](s):
        ctx.seek()
        width = makeEntry(cptBorderLeftWidth, float32(x))
        inc nwidth
      else:
        color = makeEntry(cptBorderLeftColor, ?ctx.parseColor(attrs))
        inc ncolor
    of cttFunction:
      if ctx.peekToken().ft == cftCalc:
        width = makeEntry(cptBorderLeftWidth, ?ctx.parseLineWidth(attrs))
        inc nwidth
      else:
        color = makeEntry(cptBackgroundColor, ?ctx.parseColor(attrs))
        inc ncolor
    of cttDimension, cttNumber:
      width = makeEntry(cptBorderLeftWidth, ?ctx.parseLineWidth(attrs))
      inc nwidth
    else:
      return err()
    ctx.skipBlanks()
  if ncolor > 1 or nwidth > 1 or nstyle > 1:
    return err()
  for t in ShorthandMap[sh]:
    case valueType(t)
    of cvtBorderStyle:
      style.p = wide(t)
      res.add(style)
    of cvtColor:
      color.p = wide(t)
      res.add(color)
    of cvtLineWidth:
      width.p = wide(t)
      res.add(width)
    else: discard
  return ctx.skipBlanksCheckDone()

proc parseBoxShorthand(ctx: var CSSParser; props: openArray[CSSPropertyType];
    attrs: WindowAttributes; res: var seq[CSSComputedEntry]): Opt[void] =
  var entries: seq[CSSComputedEntry] = @[]
  for i, t in props:
    if ctx.skipBlanksCheckHas().isErr:
      break
    var entry: CSSComputedEntry
    ?ctx.parseValue(t, entry, attrs)
    entries.add(entry)
  case entries.len
  of 1: # top, bottom, left, right
    for t in props:
      entries[0].p = wide(t)
      res.add(entries[0])
  of 2: # top, bottom | left, right
    for i, t in props.mypairs:
      entries[i mod 2].p = wide(t)
      res.add(entries[i mod 2])
  of 3: # top | left, right | bottom
    for i, t in props.mypairs:
      let j = if i == 0:
        0 # top
      elif i == 2:
        2 # bottom
      else:
        1 # left, right
      entries[j].p = wide(t)
      res.add(entries[j])
  of 4: # top | right | bottom | left
    res.add(entries)
  else: discard
  return ctx.skipBlanksCheckDone()

proc parseBackground(ctx: var CSSParser; attrs: WindowAttributes;
    res: var seq[CSSComputedEntry]): Opt[void] =
  var color = makeDefaultEntry(cptBackgroundColor)
  var image = makeDefaultEntry(cptBackgroundImage)
  while ctx.has():
    case ctx.peekTokenType()
    of cttHash:
      color = makeEntry(cptBackgroundColor, ?ctx.parseColor(attrs))
    of cttString:
      image = makeEntry(cptBackgroundImage, ?ctx.parseImage())
    of cttIdent:
      if ctx.peekIdentNoCase("none"):
        image = makeEntry(cptBackgroundImage, ?ctx.parseImage())
      elif x := ctx.parseColor(attrs):
        color = makeEntry(cptBackgroundColor, x)
    of cttFunction:
      if ctx.peekToken().ft == cftUrl:
        image = makeEntry(cptBackgroundImage, ?ctx.parseImage())
      elif x := ctx.parseColor(attrs):
        color = makeEntry(cptBackgroundColor, x)
    else:
      #TODO when we implement the other shorthands too
      #return err()
      while ctx.has() and ctx.peekTokenType() != cttWhitespace:
        ctx.seek()
    ctx.skipBlanks()
  res.add(color)
  res.add(image)
  return ctx.skipBlanksCheckDone()

proc parseListStyle(ctx: var CSSParser; attrs: WindowAttributes;
    res: var seq[CSSComputedEntry]): Opt[void] =
  var typeVal = CSSValueBit()
  var positionVal = CSSValueBit()
  while ctx.skipBlanksCheckHas().isOk:
    let tok = ctx.consume()
    if r := parseIdent[CSSListStylePosition](tok):
      positionVal.listStylePosition = r
    elif r := parseIdent[CSSListStyleType](tok):
      typeVal.listStyleType = r
    else:
      while ctx.has() and ctx.peekTokenType() != cttWhitespace:
        ctx.seek()
      #TODO list-style-image
      #return err()
  res.add(makeEntry(cptListStylePosition, positionVal))
  res.add(makeEntry(cptListStyleType, typeVal))
  return ctx.skipBlanksCheckDone()

proc parseFlex(ctx: var CSSParser; attrs: WindowAttributes;
    res: var seq[CSSComputedEntry]): Opt[void] =
  if r := ctx.parseNumber(0f32..float32.high):
    # flex-grow
    res.add(makeEntry(cptFlexGrow, r))
    if ctx.skipBlanksCheckHas().isOk:
      if r := ctx.parseNumber(0f32..float32.high):
        # flex-shrink
        res.add(makeEntry(cptFlexShrink, r))
        ctx.skipBlanks()
  if res.len < 1: # flex-grow omitted, default to 1
    res.add(makeEntry(cptFlexGrow, 1f32))
  if res.len < 2: # flex-shrink omitted, default to 1
    res.add(makeEntry(cptFlexShrink, 1f32))
  if ctx.has():
    # flex-basis
    res.add(makeEntry(cptFlexBasis, ?ctx.parseLength(attrs)))
  else: # omitted, default to 0px
    res.add(makeEntry(cptFlexBasis, CSSLengthZero))
  return ctx.skipBlanksCheckDone()

proc parseFlexFlow(ctx: var CSSParser; attrs: WindowAttributes;
    tok0: CSSToken; res: var seq[CSSComputedEntry]): Opt[void] =
  if dir := parseIdent[CSSFlexDirection](tok0):
    # flex-direction
    ctx.seekToken()
    var val = CSSValueBit(flexDirection: dir)
    res.add(makeEntry(cptFlexDirection, val))
    ctx.skipBlanks()
  if ctx.has():
    let tok = ctx.consume()
    let wrap = ?parseIdent[CSSFlexWrap](tok)
    var val = CSSValueBit(flexWrap: wrap)
    res.add(makeEntry(cptFlexWrap, val))
  return ctx.skipBlanksCheckDone()

proc parseOverflow(ctx: var CSSParser; attrs: WindowAttributes;
    tok0: CSSToken; res: var seq[CSSComputedEntry]): Opt[void] =
  let overflow = ?parseIdent[CSSOverflow](tok0)
  ctx.seekToken()
  let x = CSSValueBit(overflow: overflow)
  var y = x
  if ctx.skipBlanksCheckHas().isOk:
    let tok = ctx.consume()
    y.overflow = ?parseIdent[CSSOverflow](tok)
  res.add(makeEntry(cptOverflowX, x))
  res.add(makeEntry(cptOverflowY, y))
  return ctx.skipBlanksCheckDone()

proc parseVerticalAlign(ctx: var CSSParser; attrs: WindowAttributes;
    res: var seq[CSSComputedEntry]): Opt[void] =
  if ctx.peekTokenType() == cttIdent:
    var entry = CSSComputedEntry()
    ?ctx.parseValue(cptVerticalAlign, entry, attrs)
    res.add(entry)
  else:
    let length = ?ctx.parseLength(attrs, hasAuto = false)
    let val = CSSValueBit(verticalAlign: VerticalAlignLength)
    res.add(makeEntry(cptVerticalAlign, val))
    res.add(makeEntry(cptVerticalAlignLength, length))
  return ctx.skipBlanksCheckDone()

proc parseBorderSpacing(ctx: var CSSParser; attrs: WindowAttributes;
    tok0: CSSToken; res: var seq[CSSComputedEntry]): Opt[void] =
  let a = ?parseAbsoluteLength(tok0, attrs)
  ctx.seekToken()
  ctx.skipBlanks()
  let b = if ctx.has(): ?parseAbsoluteLength(ctx.consume(), attrs) else: a
  res.add(makeEntry(cptBorderSpacingInline, a))
  res.add(makeEntry(cptBorderSpacingBlock, b))
  return ctx.skipBlanksCheckDone()

proc addGlobal(res: var seq[CSSComputedEntry]; p: CSSWidePropertyType;
    global: CSSGlobalType) =
  case p.sh
  of cstNone: res.add(makeEntry(p.p, global))
  of cstAll:
    for t in CSSPropertyType:
      res.add(makeEntry(t, global))
  else:
    for t in ShorthandMap[p.sh]:
      res.add(makeEntry(t, global))

const MarginAlias = {
  cstMarginInlineStart, cstMarginInlineEnd, cstMarginBlockStart,
  cstMarginBlockEnd, cstMarginInline, cstMarginBlock
}

const PaddingAlias = {
  cstPaddingInlineStart, cstPaddingInlineEnd, cstPaddingBlockStart,
  cstPaddingBlockEnd, cstPaddingInline, cstPaddingBlock
}

const InsetAlias = {
  cstInsetInlineStart, cstInsetInlineEnd, cstInsetBlockStart, cstInsetBlockEnd,
  cstInsetInline, cstInsetBlock
}

const BorderBoxAlias = {
  cstBorderInlineStyle, cstBorderBlockStyle, cstBorderInlineStartStyle,
  cstBorderInlineEndStyle, cstBorderBlockStartStyle, cstBorderBlockEndStyle,
  cstBorderInlineColor, cstBorderBlockColor, cstBorderInlineStartColor,
  cstBorderInlineEndColor, cstBorderBlockStartColor, cstBorderBlockEndColor,
  cstBorderInlineWidth, cstBorderBlockWidth, cstBorderInlineStartWidth,
  cstBorderInlineEndWidth, cstBorderBlockStartWidth, cstBorderBlockEndWidth
}

const BorderAlias = {
  cstBorderInline, cstBorderBlock, cstBorderInlineStart,
  cstBorderInlineEnd, cstBorderBlockStart, cstBorderBlockEnd
}

proc parseValueOuter(ctx: var CSSParser; p: CSSPropertyType;
    attrs: WindowAttributes; res: var seq[CSSComputedEntry]): Opt[void] =
  var entry = CSSComputedEntry()
  ?ctx.parseValue(p, entry, attrs)
  res.add(entry)
  return ctx.skipBlanksCheckDone()

proc parseComputedValues0*(ctx: var CSSParser; p: CSSWidePropertyType;
    attrs: WindowAttributes; res: var seq[CSSComputedEntry]): Opt[void] =
  ?ctx.skipBlanksCheckHas()
  let tok = ctx.peekToken()
  if global := parseIdent[CSSGlobalType](tok):
    ctx.seekToken()
    res.addGlobal(p, global)
    return ctx.skipBlanksCheckDone()
  case p.sh
  of cstNone: return ctx.parseValueOuter(p.p, attrs, res)
  of cstAll: return err()
  of cstBorder, cstBorderBottom, cstBorderLeft, cstBorderRight, cstBorderTop,
      BorderAlias:
    return ctx.parseBorder(p.sh, attrs, res)
  of cstMargin, cstPadding, cstBorderStyle, cstBorderColor, cstBorderWidth,
      cstInset, MarginAlias, PaddingAlias, BorderBoxAlias, InsetAlias:
    return ctx.parseBoxShorthand(ShorthandMap[p.sh], attrs, res)
  of cstBackground: return ctx.parseBackground(attrs, res)
  of cstListStyle: return ctx.parseListStyle(attrs, res)
  of cstFlex: return ctx.parseFlex(attrs, res)
  of cstFlexFlow: return ctx.parseFlexFlow(attrs, tok, res)
  of cstOverflow: return ctx.parseOverflow(attrs, tok, res)
  of cstVerticalAlign: return ctx.parseVerticalAlign(attrs, res)
  of cstBorderSpacing: return ctx.parseBorderSpacing(attrs, tok, res)
  of cstOverflowInline, cstOverflowBlock, cstInlineSize, cstBlockSize,
      cstMinInlineSize, cstMinBlockSize, cstMaxInlineSize, cstMaxBlockSize:
    return ctx.parseValueOuter(ShorthandMap[p.sh][0], attrs, res)

proc parseComputedValues*(res: var seq[CSSComputedEntry];
    p: CSSWidePropertyType; toks: openArray[CSSToken];
    attrs: WindowAttributes) =
  var ctx = initCSSParser(toks)
  let olen = res.len
  if ctx.parseComputedValues0(p, attrs, res).isErr:
    res.setLen(olen)

proc copyFrom*(a, b: CSSValues; t: CSSPropertyType) =
  case t.reprType
  of cprtBit: a.bits[t] = b.bits[t]
  of cprtHWord: a.hwords[t] = b.hwords[t]
  of cprtWord: a.words[t] = b.words[t]
  of cprtCounter: a.counters[t] = b.counters[t]
  of cprtContent: a.content = b.content
  of cprtQuotes: a.quotes = b.quotes
  of cprtImage: a.image = b.image

proc setInitial*(a: CSSValues; t: CSSPropertyType) =
  case t.reprType
  of cprtBit: a.bits[t].dummy = 0
  of cprtHWord: a.hwords[t] = getDefaultHWord(t)
  of cprtWord: a.words[t] = getDefaultWord(t)
  of cprtCounter: a.counters[t] = nil
  of cprtContent: a.content = nil
  of cprtQuotes: a.quotes = nil
  of cprtImage: a.image = nil

# Note: this doesn't work with objects (it doesn't have to.)
proc equals*(a, b: CSSValues; t: CSSPropertyType): bool =
  return case t.reprType
  of cprtBit: a.bits[t].dummy == b.bits[t].dummy
  of cprtHWord: a.hwords[t].dummy == b.hwords[t].dummy
  of cprtWord: a.words[t].dummy == b.words[t].dummy
  of cprtCounter: a.counters[t] == b.counters[t]
  of cprtContent: a.content == b.content
  of cprtQuotes: a.quotes == b.quotes
  of cprtImage: a.image == b.image

proc initialOrInheritFrom*(a, b: CSSValues; t: CSSPropertyType) =
  if t.inherited and b != nil:
    a.copyFrom(b, t)
  else:
    a.setInitial(t)

proc initialOrCopyFrom*(a, b: CSSValues; t: CSSPropertyType) =
  if b != nil:
    a.copyFrom(b, t)
  else:
    a.setInitial(t)

proc inheritProperties*(parent: CSSValues): CSSValues =
  let computed = CSSValues()
  for t in CSSPropertyType:
    if t.inherited:
      computed.copyFrom(parent, t)
    else:
      computed.setInitial(t)
  computed

proc copyProperties*(props: CSSValues): CSSValues =
  let computed = CSSValues()
  computed[] = props[]
  computed

proc rootProperties*(): CSSValues =
  let computed = CSSValues()
  for t, it in computed.hwords.mpairs:
    it = getDefaultHWord(t)
  for t, it in computed.words.mpairs:
    it = getDefaultWord(t)
  computed

# Separate CSSValues of a table into those of the wrapper and the actual
# table.
proc splitTable*(computed: CSSValues): tuple[outer, innner: CSSValues] =
  var outer = CSSValues()
  var inner = CSSValues()
  const props = {
    cptPosition, cptFloat, cptMarginLeft, cptMarginRight, cptMarginTop,
    cptMarginBottom, cptTop, cptRight, cptBottom, cptLeft,
    # Note: the standard does not ask us to include padding or sizing, but the
    # wrapper & actual table layouts share the same sizing from the wrapper,
    # so we must add them here.
    cptPaddingLeft, cptPaddingRight, cptPaddingTop, cptPaddingBottom,
    cptWidth, cptHeight, cptBoxSizing,
    # no clue why this isn't included in the standard
    cptClear, cptZIndex
  }
  for t in CSSPropertyType:
    if t in props:
      outer.copyFrom(computed, t)
      inner.setInitial(t)
    else:
      inner.copyFrom(computed, t)
      outer.setInitial(t)
  outer{"display"} = computed{"display"}
  inner{"display"} = DisplayTableWrapper
  return (outer, inner)

type BoxDrawingChar* = enum
  bdcHorizontalBarTop = "\u2500"
  bdcHorizontalBarBottom = "\u2500"
  bdcVerticalBarLeft = "\u2502"
  bdcVerticalBarRight = "\u2502"
  bdcCornerTopLeft = "\u250C"
  bdcCornerTopRight = "\u2510"
  bdcCornerBottomLeft = "\u2514"
  bdcCornerBottomRight = "\u2518"
  bdcSideBarLeft = "\u251C"
  bdcSideBarRight = "\u2524"
  bdcSideBarTop = "\u252C"
  bdcSideBarBottom = "\u2534"
  bdcSideBarCross = "\u253C"

const HorizontalBar = {bdcHorizontalBarTop, bdcHorizontalBarBottom}
const VerticalBar = {bdcVerticalBarLeft, bdcVerticalBarRight}

proc borderChar*(style: CSSBorderStyle; c: BoxDrawingChar): Str =
  return case style
  of BorderStyleNone, BorderStyleHidden: str("")
  of BorderStyleDotted:
    case c
    of HorizontalBar: str("\u2508")
    of VerticalBar: str("\u250A")
    else: c.toStr() # no dotted corners in Unicode
  of BorderStyleDashed:
    case c
    of HorizontalBar: str("\u254C")
    of VerticalBar: str("\u254E")
    else: c.toStr() # likewise
  of BorderStyleSolid: # the default
    c.toStr()
  of BorderStyleOutset, BorderStyleGroove: # like solid, but thicker
    case c
    of HorizontalBar: str("\u2501")
    of VerticalBar: str("\u2503")
    of bdcCornerTopLeft: str("\u250F")
    of bdcCornerTopRight: str("\u2513")
    of bdcCornerBottomLeft: str("\u2517")
    of bdcCornerBottomRight: str("\u251B")
    of bdcSideBarLeft: str("\u2523")
    of bdcSideBarRight: str("\u252B")
    of bdcSideBarTop: str("\u2533")
    of bdcSideBarBottom: str("\u253B")
    of bdcSideBarCross: str("\u254B")
  of BorderStyleDouble, BorderStyleInset, BorderStyleRidge:
    # interpret inset/ridge as double
    case c
    of HorizontalBar: str("\u2550")
    of VerticalBar: str("\u2551")
    of bdcCornerTopLeft: str("\u2554")
    of bdcCornerTopRight: str("\u2557")
    of bdcCornerBottomLeft: str("\u255A")
    of bdcCornerBottomRight: str("\u255D")
    of bdcSideBarLeft: str("\u2560")
    of bdcSideBarRight: str("\u2563")
    of bdcSideBarTop: str("\u2566")
    of bdcSideBarBottom: str("\u2569")
    of bdcSideBarCross: str("\u256C")
  of BorderStyleBracket: # proprietary extension
    case c
    of bdcVerticalBarLeft: str("[")
    of bdcVerticalBarRight: str("]")
    else: str(" ")
  of BorderStyleParen: # likewise
    case c
    of bdcVerticalBarLeft: str("(")
    of bdcVerticalBarRight: str(")")
    else: str(" ")
  of BorderStyleHash: # likewise
    case c
    of bdcHorizontalBarBottom: return str("#")
    of bdcHorizontalBarTop: return str("_")
    else: str(" ")
  of BorderStylePeriod: # likewise
    case c
    of bdcHorizontalBarBottom: return str(".")
    else: str(" ")

when defined(debug):
  proc serializeEmpty*(computed: CSSValues): Str =
    let default = rootProperties()
    var buf = initGrowbuf()
    for p in CSSPropertyType:
      let a = computed.serialize(p)
      let b = default.serialize(p)
      if a != b and not b.equalsIgnoreCase("currentcolor"):
        buf.addM(p, ':', a, ';')
    buf.toStr()

{.pop.} # raises: []
