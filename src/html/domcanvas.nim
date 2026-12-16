{.push raises: [].}

import std/math

import config/conftypes
import css/color
import css/cssvalues
import html/domexception
import html/event
import html/path
import io/dynstream
import io/packetwriter
import js/fromjs
import js/jsbind
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/headers
import server/loaderiface
import server/request
import utils/cowstr
import utils/opt
import utils/strwidth
import utils/twtstr

type
  DrawingState = ref object
    # CanvasTransform
    transformMatrix: Matrix
    # CanvasFillStrokeStyles
    fillStyle: ARGBColor
    strokeStyle: ARGBColor
    # CanvasPathDrawingStyles
    lineWidth: float64
    # CanvasTextDrawingStyles
    textAlign: CanvasTextAlign
    # CanvasPath
    path: Path
    next: DrawingState

  TextMetricsObj = object
    # x-direction
    width: float64
    actualBoundingBoxLeft: float64
    actualBoundingBoxRight: float64
    # y-direction
    fontBoundingBoxAscent: float64
    fontBoundingBoxDescent: float64
    actualBoundingBoxAscent: float64
    actualBoundingBoxDescent: float64
    emHeightAscent: float64
    emHeightDescent: float64
    hangingBaseline: float64
    alphabeticBaseline: float64
    ideographicBaseline: float64

  TextMetrics = JSRef[TextMetricsObj]

  CanvasRenderingContext2DObj* = object
    canvas: EventTarget
    bitmap: NetworkBitmap
    state: DrawingState
    ps*: PosixStream

  CanvasRenderingContext2D* = JSRef[CanvasRenderingContext2DObj]

# Forward declarations
proc getClassID(t: typedesc[CanvasRenderingContext2D]): JSClassID
proc getClassID(t: typedesc[TextMetrics]): JSClassID

# Forward declaration hack
proc parseColorImpl(target: EventTarget; s: sink DOMString): Opt[ARGBColor]
  {.importc: "cha_$1".}

proc parseColor(target: EventTarget; s: sink DOMString): Opt[ARGBColor] =
  return target.parseColorImpl(s)

proc resetTransform(state: var DrawingState) =
  state.transformMatrix = newIdentityMatrix(3)

proc resetState(state: var DrawingState) =
  state.resetTransform()
  state.fillStyle = rgba(0, 0, 0, 255)
  state.strokeStyle = rgba(0, 0, 0, 255)
  state.path = newPath()

proc create2DContext*(loader: FileLoader; target: EventTarget;
    bitmap: NetworkBitmap; options: JSValueConst): CanvasRenderingContext2D =
  let ctx = target.realm
  let imageId = bitmap.imageId
  let (ps, ctlres) = loader.doPipeRequest(ctx, initStrM("canvas-ctl-", imageId))
  if ps == nil:
    return CanvasRenderingContext2D(nil)
  let cacheId = loader.addCacheFile(ctlres.outputId)
  bitmap.cacheId = cacheId
  let request = ctx.newRequest(
    str("img-codec+x-cha-canvas:decode"),
    httpMethod = hmPost,
    headers = ctx.newHeaders(hgRequest, @{
      byteStr("Cha-Image-Info-Only"): byteStr("1")
    }),
    body = RequestBody(t: rbtOutput, outputId: ctlres.outputId),
    internal = true
  )
  let response = loader.doRequest(request)
  loader.close(ctlres)
  if response.stream == nil:
    # no canvas module; give up
    ps.sclose()
    return CanvasRenderingContext2D(nil)
  loader.close(response)
  ps.withPacketWriterFire w:
    w.swrite(pcSetDimensions)
    w.swrite(bitmap.width)
    w.swrite(bitmap.height)
  let ctx2d = ctx.jsNew CanvasRenderingContext2DObj(
    bitmap: bitmap,
    canvas: target,
    ps: ps,
    state: DrawingState()
  )
  if ctx2d != nil:
    ctx2d.state.resetState()
  else:
    ps.sclose()
  return ctx2d

proc fillRect(ctx: CanvasRenderingContext2D; x1, y1, x2, y2: int;
    color: ARGBColor) =
  if ctx.ps != nil:
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcFillRect)
      w.swrite(x1)
      w.swrite(y1)
      w.swrite(x2)
      w.swrite(y2)
      w.swrite(color)

proc strokeRect(ctx: CanvasRenderingContext2D; x1, y1, x2, y2: int;
    color: ARGBColor) =
  if ctx.ps != nil:
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcStrokeRect)
      w.swrite(x1)
      w.swrite(y1)
      w.swrite(x2)
      w.swrite(y2)
      w.swrite(color)

proc fillPath(ctx: CanvasRenderingContext2D; path: Path; color: ARGBColor;
    fillRule: CanvasFillRule) =
  if ctx.ps != nil:
    let lines = path.getLineSegments()
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcFillPath)
      w.swrite(lines)
      w.swrite(color)
      w.swrite(fillRule)

proc strokePath(ctx: CanvasRenderingContext2D; path: Path; color: ARGBColor) =
  if ctx.ps != nil:
    let lines = path.getLines()
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcStrokePath)
      w.swrite(lines)
      w.swrite(color)

proc fillText(ctx: CanvasRenderingContext2D; text: DOMString; x, y: float64;
    color: ARGBColor; align: CanvasTextAlign) =
  if ctx.ps != nil:
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcFillText)
      w.swrite(text.toOpenArray())
      w.swrite(x)
      w.swrite(y)
      w.swrite(color)
      w.swrite(align)

proc strokeText(ctx: CanvasRenderingContext2D; text: DOMString; x, y: float64;
    color: ARGBColor; align: CanvasTextAlign) =
  if ctx.ps != nil:
    ctx.ps.withPacketWriterFire w:
      w.swrite(pcStrokeText)
      w.swrite(text.toOpenArray())
      w.swrite(x)
      w.swrite(y)
      w.swrite(color)
      w.swrite(align)

proc clearRect(ctx: CanvasRenderingContext2D; x1, y1, x2, y2: int) =
  ctx.fillRect(0, 0, ctx.bitmap.width, ctx.bitmap.height, rgba(0, 0, 0, 0))

proc clear(ctx: CanvasRenderingContext2D) =
  ctx.clearRect(0, 0, ctx.bitmap.width, ctx.bitmap.height)

proc transform(ctx: CanvasRenderingContext2D; v: Vector2D): Vector2D =
  let mul = ctx.state.transformMatrix * newMatrix(@[v.x, v.y, 1], 1, 3)
  return Vector2D(x: mul.me[0], y: mul.me[1])

jsClassDef(CanvasRenderingContext2D):
  jsget CanvasRenderingContext2D, canvas

  proc save(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    let state = DrawingState()
    state[] = ctx.state[]
    state.next = ctx.state
    ctx.state = state

  proc restore(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    if ctx.state.next != nil:
      ctx.state = ctx.state.next

  proc resetState(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    ctx.clear()
    ctx.state.next = nil
    ctx.state.resetState()

  #TODO scale
  proc rotate(ctx: CanvasRenderingContext2D; angle: float64) {.jsfunc.} =
    if classify(angle) in {fcInf, fcNegInf, fcNan}:
      return
    ctx.state.transformMatrix *= newMatrix(
      me = @[
        cos(angle), -sin(angle), 0,
        sin(angle), cos(angle), 0,
        0, 0, 1
      ],
      w = 3,
      h = 3
    )

  proc translate(ctx: CanvasRenderingContext2D; x, y: float64) {.jsfunc.} =
    for v in [x, y]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    ctx.state.transformMatrix *= newMatrix(
      me = @[
        1f64, 0, x,
        0, 1, y,
        0, 0, 1
      ],
      w = 3,
      h = 3
    )

  proc transform(ctx: CanvasRenderingContext2D; a, b, c, d, e, f: float64)
      {.jsfunc.} =
    for v in [a, b, c, d, e, f]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    ctx.state.transformMatrix *= newMatrix(
      me = @[
        a, c, e,
        b, d, f,
        0, 0, 1
      ],
      w = 3,
      h = 3
    )

  #TODO getTransform, setTransform with DOMMatrix (i.e. we're missing DOMMatrix)
  proc setTransform(ctx: CanvasRenderingContext2D; a, b, c, d, e, f: float64)
      {.jsfunc.} =
    for v in [a, b, c, d, e, f]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    ctx.state.resetTransform()
    ctx.transform(a, b, c, d, e, f)

  proc resetTransform(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    ctx.state.resetTransform()

  proc fillStyle(ctx: CanvasRenderingContext2D): Str {.jsfget.} =
    return ctx.state.fillStyle.serialize(html = true)

  proc fillStyle(ctx: CanvasRenderingContext2D; s: sink DOMString) {.jsfset.} =
    #TODO gradient, pattern
    if color := ctx.canvas.parseColor(s):
      ctx.state.fillStyle = color

  proc strokeStyle(ctx: CanvasRenderingContext2D): Str {.jsfget.} =
    return ctx.state.strokeStyle.serialize(html = true)

  proc strokeStyle(ctx: CanvasRenderingContext2D; s: sink DOMString)
      {.jsfset.} =
    #TODO gradient, pattern
    if color := ctx.canvas.parseColor(s):
      ctx.state.strokeStyle = color

  proc clearRect(ctx: CanvasRenderingContext2D; x, y, w, h: float64)
      {.jsfunc.} =
    for v in [x, y, w, h]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    #TODO clipping regions (right now we just clip to default)
    let bw = float64(ctx.bitmap.width)
    let bh = float64(ctx.bitmap.height)
    let x1 = int(min(max(x, 0), bw))
    let y1 = int(min(max(y, 0), bh))
    let x2 = int(min(max(x + w, 0), bw))
    let y2 = int(min(max(y + h, 0), bh))
    ctx.clearRect(x1, y1, x2, y2)

  proc fillRect(ctx: CanvasRenderingContext2D; x, y, w, h: float64)
      {.jsfunc.} =
    for v in [x, y, w, h]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    #TODO do we have to clip here?
    if w == 0 or h == 0:
      return
    let bw = float64(ctx.bitmap.width)
    let bh = float64(ctx.bitmap.height)
    let x1 = int(min(max(x, 0), bw))
    let y1 = int(min(max(y, 0), bh))
    let x2 = int(min(max(x + w, 0), bw))
    let y2 = int(min(max(y + h, 0), bh))
    ctx.fillRect(x1, y1, x2, y2, ctx.state.fillStyle)

  proc strokeRect(ctx: CanvasRenderingContext2D; x, y, w, h: float64)
      {.jsfunc.} =
    for v in [x, y, w, h]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    #TODO do we have to clip here?
    if w == 0 or h == 0:
      return
    let bw = float64(ctx.bitmap.width)
    let bh = float64(ctx.bitmap.height)
    let x1 = int(min(max(x, 0), bw))
    let y1 = int(min(max(y, 0), bh))
    let x2 = int(min(max(x + w, 0), bw))
    let y2 = int(min(max(y + h, 0), bh))
    ctx.strokeRect(x1, y1, x2, y2, ctx.state.strokeStyle)

  proc beginPath(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    ctx.state.path.beginPath()

  proc fill(ctx: CanvasRenderingContext2D; fillRule = cfrNonZero) {.jsfunc.} =
    #TODO path
    ctx.state.path.tempClosePath()
    ctx.fillPath(ctx.state.path, ctx.state.fillStyle, fillRule)
    ctx.state.path.tempOpenPath()

  proc stroke(ctx: CanvasRenderingContext2D) {.jsfunc.} = #TODO path
    ctx.strokePath(ctx.state.path, ctx.state.strokeStyle)

  proc clip(ctx: CanvasRenderingContext2D; fillRule = cfrNonZero) {.jsfunc.} =
    #TODO path
    discard #TODO implement

  #TODO maxwidth
  proc fillText(ctx: CanvasRenderingContext2D; text: DOMString; x, y: float64)
      {.jsfunc.} =
    for v in [x, y]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    let vec = ctx.transform(Vector2D(x: x, y: y))
    ctx.fillText(text, vec.x, vec.y, ctx.state.fillStyle, ctx.state.textAlign)

  #TODO maxwidth
  proc strokeText(ctx: CanvasRenderingContext2D; text: DOMString;
      x, y: float64) {.jsfunc.} =
    for v in [x, y]:
      if classify(v) in {fcInf, fcNegInf, fcNan}:
        return
    let vec = ctx.transform(Vector2D(x: x, y: y))
    ctx.strokeText(text, vec.x, vec.y, ctx.state.strokeStyle,
      ctx.state.textAlign)

  proc measureText(ctx: JSContext; ctx2d: CanvasRenderingContext2D;
      text: DOMString): TextMetrics {.jsfunc.} =
    let tw = text.asStr.width()
    ctx.jsNew TextMetricsObj(
      width: 8 * float64(tw),
      actualBoundingBoxLeft: 0,
      actualBoundingBoxRight: 8 * float64(tw),
      #TODO and the rest...
    )

  proc lineWidth(ctx: CanvasRenderingContext2D): float64 {.jsfget.} =
    return ctx.state.lineWidth

  proc lineWidth(ctx: CanvasRenderingContext2D; f: float64) {.jsfset.} =
    if classify(f) in {fcZero, fcNegZero, fcInf, fcNegInf, fcNan}:
      return
    ctx.state.lineWidth = f

  proc setLineDash(ctx: CanvasRenderingContext2D; segments: seq[float64])
      {.jsfunc.} =
    discard #TODO implement

  proc getLineDash(ctx: CanvasRenderingContext2D): seq[float64] {.jsfunc.} =
    discard #TODO implement
    newSeq[float64]()

  proc textAlign(ctx: CanvasRenderingContext2D): CanvasTextAlign {.jsfget.} =
    return ctx.state.textAlign

  proc textAlign(ctx: CanvasRenderingContext2D; s: DOMString) {.jsfset.} =
    if x := parseEnumNoCase[CanvasTextAlign](s.toOpenArray()):
      ctx.state.textAlign = x

  proc closePath(ctx: CanvasRenderingContext2D) {.jsfunc.} =
    ctx.state.path.closePath()

  proc moveTo(ctx: CanvasRenderingContext2D; x, y: float64) {.jsfunc.} =
    ctx.state.path.moveTo(x, y)

  proc lineTo(ctx: CanvasRenderingContext2D; x, y: float64) {.jsfunc.} =
    ctx.state.path.lineTo(x, y)

  proc quadraticCurveTo(ctx: CanvasRenderingContext2D; cpx, cpy, x,
      y: float64) {.jsfunc.} =
    ctx.state.path.quadraticCurveTo(cpx, cpy, x, y)

  proc radiusThrow(ctx: JSContext): JSValue =
    return JS_ThrowDOMException(ctx, "IndexSizeError",
      "expected positive radius, but got negative")

  proc arcTo(jsctx: JSContext; ctx: CanvasRenderingContext2D;
      x1, y1, x2, y2, radius: float64): JSValue {.jsfunc.} =
    if radius < 0:
      return jsctx.radiusThrow()
    ctx.state.path.arcTo(x1, y1, x2, y2, radius)
    return JS_UNDEFINED

  proc arc(jsctx: JSContext; ctx: CanvasRenderingContext2D;
      x, y, radius, startAngle, endAngle: float64;
      counterclockwise = false): JSValue {.jsfunc.} =
    if radius < 0:
      return jsctx.radiusThrow()
    ctx.state.path.arc(x, y, radius, startAngle, endAngle, counterclockwise)
    return JS_UNDEFINED

  proc ellipse(jsctx: JSContext; ctx: CanvasRenderingContext2D;
      x, y, radiusX, radiusY, rotation, startAngle, endAngle: float64;
      counterclockwise = false): JSValue {.jsfunc.} =
    if radiusX < 0 or radiusY < 0:
      return jsctx.radiusThrow()
    ctx.state.path.ellipse(x, y, radiusX, radiusY, rotation, startAngle,
      endAngle, counterclockwise)
    return JS_UNDEFINED

  proc rect(ctx: CanvasRenderingContext2D; x, y, w, h: float64) {.jsfunc.} =
    ctx.state.path.rect(x, y, w, h)

  proc roundRect(ctx: CanvasRenderingContext2D; x, y, w, h, radii: float64)
      {.jsfunc.} =
    ctx.state.path.roundRect(x, y, w, h, radii)

jsClassDef(TextMetrics):
  jsget TextMetrics, width
  jsget TextMetrics, actualBoundingBoxLeft
  jsget TextMetrics, actualBoundingBoxRight
  jsget TextMetrics, fontBoundingBoxAscent
  jsget TextMetrics, fontBoundingBoxDescent
  jsget TextMetrics, actualBoundingBoxAscent
  jsget TextMetrics, actualBoundingBoxDescent
  jsget TextMetrics, emHeightAscent
  jsget TextMetrics, emHeightDescent
  jsget TextMetrics, hangingBaseline
  jsget TextMetrics, alphabeticBaseline
  jsget TextMetrics, ideographicBaseline

proc addCanvasModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(CanvasRenderingContext2DDef)
  ?ctx.registerClass(TextMetricsDef)
  ok()

{.pop.} # raises: []
