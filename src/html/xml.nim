# ugh

{.push raises: [].}

import config/conftypes
import html/catom
import html/dom
import html/window
import io/console
import io/dynstream
import js/jsbind
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/cowstr
import utils/opt
import utils/tabutil

type
  CachedSVG* {.final.} = ref object of StrMapItem
    window*: JSWeakRef[WindowObj]
    shared*: seq[JSWeakRef[SVGSVGElementObj]] # elements that serialize to
                                              # the same string
    bmp: NetworkBitmap
    cacheId: int
    imageId: int

  SVGElementObj = object of ElementObj

  SVGElement = JSRef[SVGElementObj]

  SVGSVGElementObj = object of SVGElementObj
    bitmap*: NetworkBitmap
    parserDocument*: Document
    fetchStarted: bool

  SVGSVGElement* = JSRef[SVGSVGElementObj]

# Forward declarations
proc loadSVG*(window: Window; svg: SVGSVGElement)

proc getClassID*(t: typedesc[SVGSVGElement]): JSClassID

# XMLSerializer
jsClassRaw(XMLSerializerDef, "XMLSerializer"):
  proc newXMLSerializer(ctx: JSContext; ctor: JSValueConst): JSValue
      {.jsctor2.} =
    return JS_CreateFromConstructor(ctx, ctor, classDef.id)

  proc serializeToString(ctx: JSContext; this: JSValueConst; root: Node):
      JSValue {.jsfunc.} =
    #TODO ...yeah
    var buf = initGrowbuf()
    buf.serializeFragmentInner(root, ttUnknown, writeShadow = true)
    ctx.toJS(buf.toStr())

# SVGAnimatedString
jsClassRaw(SVGAnimatedStringDef, "SVGAnimatedString"):
  discard #TODO

# SVGElement
proc insertionStepsSVG(element: Element) {.exportc: "cha_$1".} =
  #TODO this doesn't work if JS adds descendants to the SVG tag
  let svg = element as SVGSVGElement
  if svg != nil:
    let document = svg.asNode.document
    if svg.parserDocument != document:
      let window = document.window
      if window != nil:
        window.loadSVG(svg)

jsClassDef(SVGElement):
  jsextends ElementDef

# SVGSVGElement
jsClassPublicDef(SVGSVGElement):
  jsextends SVGElementDef

proc getBitmapSVG(element: Element): NetworkBitmap {.exportc: "cha_$1".} =
  (element as SVGSVGElement).bitmap

# Window extensions
proc loadSVGFinish(opaque: RootRef; response: Response) =
  let env = CachedSVG(opaque)
  #TODO this won't work with iframes (window may be nil)
  let window {.cursor.} = env.window[]
  if response == nil: # no SVG module; give up
    window.imageLoaded()
    return
  let loader = window.loader
  # close immediately; all data we're interested in is in the headers.
  loader.close(response)
  let dims = response.headers.getFirst(byteStr("Cha-Image-Dimensions"))
  let (width, height) = parseDimensions(Str(dims))
  if width < 0 or height < 0:
    window.console.error(str("wrong Cha-Image-Dimensions in"),
      response.url.toStr())
    window.imageLoaded()
    return
  let bitmap = NetworkBitmap(
    width: width,
    height: height,
    cacheId: env.cacheId,
    imageId: env.imageId,
    contentType: str("image/svg+xml"),
    vector: true
  )
  env.bmp = bitmap
  for svg in env.shared:
    let svg {.cursor.} = svg[]
    if svg != nil:
      svg.bitmap = bitmap
      svg.asElement.invalidate()
  window.imageLoaded()

proc loadSVG*(window: Window; svg: SVGSVGElement) =
  if not window.settings.images:
    if svg.bitmap != nil:
      svg.asElement.invalidate()
      svg.bitmap = nil
    svg.fetchStarted = false
    return
  if svg.fetchStarted:
    return
  svg.fetchStarted = true
  var s = svg.asElement.outerHTML
  if s.len <= 4096: # try to dedupe if the SVG is small enough.
    let item = CachedSVG(window.svgCache.getOrDefault(s.toOpenArray()))
    if item != nil:
      svg.bitmap = item.bmp
      if svg.bitmap != nil: # already decoded
        svg.asElement.invalidate()
      else: # tell me when you're done
        item.shared.add(svg.toWeak())
      return
  let imageId = window.getImageId()
  let loader = window.loader
  let (ps, svgres) = loader.doPipeRequest(initStrM("svg-", imageId))
  if ps == nil:
    return
  let cacheId = loader.addCacheFile(svgres.outputId)
  let res = ps.writeLoop(s.toOpenArray())
  ps.sclose()
  if res.isErr:
    return
  let request = newRequest(
    str("img-codec+svg+xml:decode"),
    httpMethod = hmPost,
    headers = newHeaders(hgRequest, @{
      byteStr("Cha-Image-Info-Only"): byteStr("1")
    }),
    body = RequestBody(t: rbtOutput, outputId: svgres.outputId),
    internal = true
  )
  let env = CachedSVG(
    window: window.toWeak(),
    shared: @[svg.toWeak()],
    cacheId: cacheId,
    imageId: imageId
  )
  if s.len <= 4096:
    env.s = s
    window.svgCache.put(env)
  inc window.remoteImageNum
  loader.fetch(request, loadSVGFinish, env)
  loader.close(svgres)

# etc.
proc newSVGElementInternal(ctx: JSContext; tagType: TagType): Element {.
    exportc: "cha_$1".} =
  if tagType == ttSvg:
    (ctx.jsNew SVGSVGElementObj()).asElement
  else:
    (ctx.jsNew SVGElementObj()).asElement

proc addXMLModule*(ctx: JSContext): JSCode =
  ?ctx.registerClass(SVGAnimatedStringDef)
  ?ctx.registerClass(SVGElementDef)
  ?ctx.registerClass(SVGSVGElementDef)
  ctx.registerClass(XMLSerializerDef)

{.pop.}
