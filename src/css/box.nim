{.push raises: [].}

import css/cssparser
import css/cssvalues
import css/lunit
import html/dom
import html/domrect
import js/jsref
import config/conftypes
import utils/refstring

type
  DimensionType* = enum
    dtHorizontal, dtVertical

  Offset* = array[DimensionType, LUnit]

  Size* = array[DimensionType, LUnit]

  # Note: with some effort this could be turned into a non-ref object,
  # but that's slower (at least with refc).
  TextRun* = ref object
    offset*: Offset
    s*: string

  BorderStyleSpan* = object
    start*: CSSBorderStyle
    send*: CSSBorderStyle

  CSSBorder* = array[DimensionType, BorderStyleSpan]

  CSSBorderMerge* = array[DimensionType, bool]

  PendingFloat* = ref object
    offset*: Offset
    bfcOffset*: Offset
    space*: Space
    box* {.cursor.}: BlockBox # the box is owned by the tree anyway, but a
                              # strong ref would leak because subsequent
                              # siblings can point to previous floats
    marginOffset*: Offset
    outerSize*: Size
    newLine*: bool # "should we put this on a new line?"
    next*: PendingFloat

  Exclusion* = ref object
    offset*: Offset
    size*: Size
    t*: CSSFloat
    id*: uint32
    next*: Exclusion

  BoxLayoutState* = object
    # offset relative to parent
    offset*: Offset
    # padding size
    size*: Size
    # intrinsic minimum size (e.g. longest word)
    intr*: Size
    # Margin left to add to the next box.
    marginTodo*: Span
    # The first uncleared float.  (clear: both flushes existing floats.)
    exclusionsHead*: Exclusion
    # Last float seen among descendants.
    exclusionsTail*: Exclusion
    # First float whose Y position is not resolved yet.
    pendingFloatsHead*: PendingFloat
    # Last float whose Y position is not resolved yet.
    pendingFloatsTail*: PendingFloat
    # baseline of the first line box of all descendants
    firstBaseline*: LUnit
    # baseline of the last line box of all descendants
    baseline*: LUnit
    # Top margin that was resolved in this box, but belongs to an ancestor.
    marginOutput*: LUnit
    # Additional y position to be added to our own offset (=flushed margin).
    yshift*: LUnit
    # Maximum float height relative to the BFC.
    maxFloatHeight*: LUnit
    # Clear offset for floats (and floats *only*), relative to the BFC.
    clearOffset*: LUnit
    # Indicates which borders have been merged with an adjacent one.
    merge*: CSSBorderMerge
    # Whether or not a line box has set a baseline for us.
    baselineSet*: bool
    # Whether our margin has been flushed (either by this box or its
    # descendants.)
    marginResolved*: bool

  Area* = object
    offset*: Offset
    size*: Size

  InlineBoxState* = object
    startOffset*: Offset # offset of the first word, for position: absolute
    areas*: seq[Area] # background that should be painted by box

  Span* = object
    start*: LUnit
    send*: LUnit

  RelativeRect* = array[DimensionType, Span]

  StackItem* = ref object
    box*: CSSBox
    index*: int32
    children*: seq[StackItem]

  ClipBox* = object
    start*: Offset
    send*: Offset

  BoxRenderState* = object
    # Whether the following two variables have been initialized.
    rendered*: bool
    offset*: Offset
    clipBox*: ClipBox

  # min-content: box width is longest word's width
  # max-content: box width is content width without wrapping
  # stretch: box width is n px wide
  # fit-content: also known as shrink-to-fit, box width is
  #   min(max-content, stretch(availableWidth))
  #   in other words, as wide as needed, but wrap if wider than allowed
  # (note: I write width here, but it can apply for any constraint)
  SizeConstraintType* = enum
    scStretch, scFitContent, scMinContent, scMaxContent, scMeasure

  SizeConstraint* = object
    t*: SizeConstraintType
    u*: LUnit

  Space* = array[DimensionType, SizeConstraint]

  BoundsPart* = array[DimensionType, Span]

  Bounds* = object
    a*: BoundsPart # width clamp
    mi*: BoundsPart # intrinsic clamp

  LayoutInput* = object
    # BFC offset before flushing margins.
    # Also, `position: absolute' recycles bfcOffset for storing storing its
    # own position which is typically computed by other boxes in the tree.
    bfcOffset*: Offset
    margin*: RelativeRect
    padding*: RelativeRect
    space*: Space
    bounds*: Bounds
    marginTodo*: Span
    pendingFloatsHead*: PendingFloat
    pendingFloatsTail*: PendingFloat
    exclusionsHead*: Exclusion
    exclusionsTail*: Exclusion
    clearOffset*: LUnit
    border*: CSSBorder
    marginResolved*: bool

  CSSBoxType* = enum
    cbtElement, cbtAnonymous, cbtText

  CSSBoxStackState* = enum
    cbssNone, cbssStack, cbssPositioned

  CSSBox* = ref object of RootObj
    parent* {.cursor.}: CSSBox #TODO can we move this to the DOM?
    firstChild*: CSSBox
    next*: CSSBox
    absolute*: CSSAbsolute
    pseudo*: PseudoElement
    t*: CSSBoxType
    keepLayout*: bool
    stackState*: CSSBoxStackState # whether we participate in positioned layout
                                  # or have an associated stack item
    render*: BoxRenderState # render output
    computed*: CSSValues
    elementPtr*: ptr ElementObj

  CSSAbsolute* {.acyclic.} = ref object
    box*: BlockBox
    next*: CSSAbsolute

  BlockBox* {.final.} = ref object of CSSBox
    input*: LayoutInput # tree builder output -> layout input
    state*: BoxLayoutState # layout output -> render input

  InlineBox* = ref object of CSSBox
    state*: InlineBoxState

  InlineTextBox* {.final.} = ref object of InlineBox
    runs*: seq[TextRun] # state
    text*: RefString
    len*: int # must invalidate if text.s.len != len

  InlineNewLineBox* {.final.} = ref object of InlineBox

proc offset*(x, y: LUnit): Offset =
  return [dtHorizontal: x, dtVertical: y]

proc x*(offset: Offset): LUnit {.inline.} =
  return offset[dtHorizontal]

proc x*(offset: var Offset): var LUnit {.inline.} =
  return offset[dtHorizontal]

proc `x=`*(offset: var Offset; x: LUnit) {.inline.} =
  offset[dtHorizontal] = x

proc y*(offset: Offset): LUnit {.inline.} =
  return offset[dtVertical]

proc y*(offset: var Offset): var LUnit {.inline.} =
  return offset[dtVertical]

proc `y=`*(offset: var Offset; y: LUnit) {.inline.} =
  offset[dtVertical] = y

proc size*(w, h: LUnit): Size =
  return [dtHorizontal: w, dtVertical: h]

proc w*(size: Size): LUnit {.inline.} =
  return size[dtHorizontal]

proc w*(size: var Size): var LUnit {.inline.} =
  return size[dtHorizontal]

proc `w=`*(size: var Size; w: LUnit) {.inline.} =
  size[dtHorizontal] = w

proc h*(size: Size): LUnit {.inline.} =
  return size[dtVertical]

proc h*(size: var Size): var LUnit {.inline.} =
  return size[dtVertical]

proc `h=`*(size: var Size; h: LUnit) {.inline.} =
  size[dtVertical] = h

proc `+`*(a, b: Offset): Offset =
  return offset(x = a.x + b.x, y = a.y + b.y)

proc `-`*(a, b: Offset): Offset =
  return offset(x = a.x - b.x, y = a.y - b.y)

proc `+=`*(a: var Offset; b: Offset) =
  a.x += b.x
  a.y += b.y

proc `-=`*(a: var Offset; b: Offset) =
  a.x -= b.x
  a.y -= b.y

proc left*(s: RelativeRect): LUnit =
  return s[dtHorizontal].start

proc right*(s: RelativeRect): LUnit =
  return s[dtHorizontal].send

proc top*(s: RelativeRect): LUnit =
  return s[dtVertical].start

proc bottom*(s: RelativeRect): LUnit =
  return s[dtVertical].send

proc left*(b: CSSBorder): CSSBorderStyle =
  return b[dtHorizontal].start

proc right*(b: CSSBorder): CSSBorderStyle =
  return b[dtHorizontal].send

proc top*(b: CSSBorder): CSSBorderStyle =
  return b[dtVertical].start

proc bottom*(b: CSSBorder): CSSBorderStyle =
  return b[dtVertical].send

proc topLeft*(s: RelativeRect): Offset =
  return offset(x = s.left, y = s.top)

proc bottomRight*(s: RelativeRect): Offset =
  return offset(x = s.right, y = s.bottom)

proc `+=`*(span: var Span; u: LUnit) =
  span.start += u
  span.send += u

proc `<`*(a, b: Offset): bool =
  a.x < b.x and a.y < b.y

proc `<=`*(a, b: Offset): bool =
  a.x <= b.x and a.y <= b.y

proc sum*(span: Span): LUnit =
  return span.start + span.send

proc sum*(rect: RelativeRect): Size =
  return [
    dtHorizontal: rect[dtHorizontal].sum(),
    dtVertical: rect[dtVertical].sum()
  ]

const Offset0* = offset(0'lu, 0'lu)

proc borderTopLeft*(input: LayoutInput; cellSize: Size): Offset =
  var o = Offset0
  if input.border.left notin BorderStyleNoneHidden:
    o.x += cellSize.w
  if input.border.top notin BorderStyleNoneHidden:
    o.y += cellSize.h
  o

proc borderBottomRight*(input: LayoutInput; cellSize: Size): Offset =
  var o = Offset0
  if input.border.right notin BorderStyleNoneHidden:
    o.x += cellSize.w
  if input.border.bottom notin BorderStyleNoneHidden + BorderStyleInput:
    o.y += cellSize.h
  o

iterator children*(box: CSSBox): CSSBox =
  var it = box.firstChild
  while it != nil:
    yield it
    it = it.next

proc resetState(box: CSSBox) =
  box.render = BoxRenderState()

proc resetState*(ibox: InlineBox) =
  CSSBox(ibox).resetState()
  ibox.state = InlineBoxState()

proc resetState*(box: BlockBox) =
  CSSBox(box).resetState()
  box.state = BoxLayoutState()

const DefaultClipBox* = ClipBox(send: offset(LUnit.high, LUnit.high))

proc newDOMRect(offset: Offset; size: Size): DOMRect =
  newDOMRect(
    offset.x.toFloat64(),
    offset.y.toFloat64(),
    size.w.toFloat64(),
    size.h.toFloat64()
  )

template element*(box: CSSBox): Element =
  cast[Element](box.elementPtr)

proc getClientRects(res: var seq[DOMRect]; box: CSSBox;
    firstOnly, blockOnly: bool) =
  if box of BlockBox:
    let box = BlockBox(box)
    res.add(newDOMRect(box.render.offset, box.state.size))
  elif not blockOnly:
    let ibox = InlineBox(box)
    for area in ibox.state.areas:
      let offset = ibox.render.offset - ibox.state.startOffset + area.offset
      res.add(newDOMRect(offset, area.size))
      if firstOnly:
        break
    for it in ibox.children:
      if it.element == box.element and it of InlineBox:
        res.getClientRects(it, firstOnly, false)

proc unlinkElementBoxRecurse(box: CSSBox; element: Element) =
  if box.element == element:
    box.elementPtr = nil
    for child in box.children:
      unlinkElementBoxRecurse(box, element)

proc unlinkElementBox(element: Element) {.exportc: "cha_$1".} =
  if element.box != nil:
    let box = CSSBox(element.box)
    box.elementPtr = nil
    # Ensure that any anonymous parent & child boxes lose the element
    # reference as well.
    var parent = box
    while parent != nil:
      if parent.element != element:
        break
      parent.elementPtr = nil
      parent = parent.parent
    for child in box.children:
      unlinkElementBoxRecurse(child, element)

proc getClientRects(element: Element; firstOnly, blockOnly: bool):
    seq[DOMRect] {.exportc: "cha_$1".} =
  result = @[]
  if element.box != nil:
    result.getClientRects(CSSBox(element.box), firstOnly, blockOnly)

# Currently, getBitmap and getImageBitmap is effectively the same.
# The separation exists so that in the future, getBitmap can be expanded
# to return background-image too.
proc getBitmap*(box: BlockBox): NetworkBitmap =
  box.element.getBitmap()

proc getImageBitmap*(box: BlockBox): NetworkBitmap =
  if box.computed{"display"} in {DisplayImageInline, DisplayImageBlock}:
    return box.getBitmap()
  return nil

when defined(debug):
  import chame/tags

  proc `$`*(box: CSSBox; pass2 = true): string =
    if box.stackState != cbssNone and not pass2:
      return ""
    result = "<"
    let name = if box.computed{"display"} != DisplayInline:
      if box.element.tagType in {ttHtml, ttBody}:
        $box.element.tagType
      else:
        "div"
    elif box of InlineNewLineBox:
      "br"
    else:
      "span"
    result &= name
    let computed = box.computed.copyProperties()
    if computed{"display"} == DisplayBlock:
      computed{"display"} = DisplayInline
    var style = $computed.serializeEmpty()
    if style != "":
      if style[^1] == ';':
        style.setLen(style.high)
      result &= " style='" & style & "'"
    result &= ">"
    if box of InlineNewLineBox:
      return
    if box of BlockBox:
      result &= '\n'
    for it in box.children:
      result &= `$`(it, pass2 = false)
    if box of InlineTextBox:
      for run in InlineTextBox(box).runs:
        result &= run.s
    if box of BlockBox:
      result &= '\n'
    result &= "</" & name & ">"

  proc `$`*(stack: StackItem): string =
    result = "<STACK index=" & $stack.index & ">\n"
    result &= `$`(stack.box, pass2 = true)
    result &= "\n"
    for child in stack.children:
      result &= "<child>\n"
      result &= $child
      result &= "</child>\n"
    result &= "</STACK>\n"

{.pop.}
