{.push raises: [].}

import config/conftypes
import encoding/jsencoding
import html/catom
import html/chadombuilder
import html/dom
import html/domcanvas
import html/domexception
import html/domrect
import html/event
import html/form
import html/performance
import html/window
import html/storage
import html/xml
import html/xmlhttprequest
import io/console
import io/dynstream
import js/constcharp
import js/cutils
import js/fromjs
import js/jsbind
import js/jsintl
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/blob
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/cowstr
import utils/opt

# ResizeObserver
type
  ResizeObserverObj = object
    element: Element
    callback: JSCallback

  ResizeObserver = JSRef[ResizeObserverObj]

  ResizeObserverBoxOptions = enum
    robContentBox = "content-box"
    robBorderBox = "border-box"
    robDevicePixelContentBox = "device-pixel-content-box"

  ResizeObserverOptions = object of JSDict
    box {.jsdefault.}: ResizeObserverBoxOptions

jsClassDef(ResizeObserver):
  proc newResizeObserver(callback: JSCallback): ResizeObserver {.jsctor.} =
    jsNew ResizeObserverObj()

  proc observe(this: ResizeObserver; target: Element;
      options = ResizeObserverOptions()) {.jsfunc.} =
    discard #TODO

  proc unobserve(this: ResizeObserver; target: Element) {.jsfunc.} =
    discard #TODO

  proc disconnect(this: ResizeObserver) {.jsfunc.} =
    discard #TODO

proc normalizeModuleName(ctx: JSContext; baseName, name: cstringConst;
    opaque: pointer): cstring {.cdecl.} =
  let sname = cstring(name).toStr()
  let url = parseURL0(sname)
  if url != nil:
    return js_strdup(ctx, name)
  if name[0] == '.' and name[1] == '.' and name[2] == '/' or
      name[0] == '.' and name[1] == '/' or
      name[0] == '/':
    let url = parseURL0(sname, parseURL0(cstring(baseName).toStr()))
    if url != nil:
      let surl = url.toStr()
      return js_strdup(ctx, surl.toCStringConst)
  #TODO importmap
  JS_ThrowTypeError(ctx, "relative module names must start with ./, ../ or /")
  return nil

proc loadJSModule(ctx: JSContext; moduleName: cstringConst; opaque: pointer):
    JSModuleDef {.cdecl.} =
  let window = ctx.getWindow()
  let name = cstring(moduleName).toStr()
  let url = parseURL0(name)
  if url == nil:
    JS_ThrowTypeError(ctx, "invalid URL: %s", moduleName)
    return nil
  let request = newRequest(url)
  if not window.checkCORSRequest(request):
    JS_ThrowTypeError(ctx, "CORS request to %s not allowed", moduleName)
    return nil
  var module = window.settings.moduleMap.get(url, mtJavascript)
  if module == nil:
    let response = window.loader.doRequest(request)
    if response.stream == nil:
      JS_ThrowTypeError(ctx, "Failed to load module %s", moduleName)
      return nil
    window.loader.resume(response)
    let source = response.stream.readAll()
    window.loader.close(response)
    #TODO ScriptOptions
    module = ctx.newJSModuleScript(source, url, ScriptOptions(),
      window.settings)
    if JS_IsException(module.script.record):
      return nil
    window.settings.moduleMap.put(url, mtJavascript, module)
    if ctx.setImportMeta(module.script.record.vc, false) == fjErr:
      return nil
  # it seems QJS treats the return value as a const
  return cast[JSModuleDef](JS_VALUE_GET_PTR(module.script.record.vc))

proc rejectionHandler(ctx: JSContext; promise, reason: JSValueConst;
    isHandled: JS_BOOL; opaque: pointer) {.cdecl.} =
  let rtOpaque = JS_GetRuntime(ctx).getOpaque()
  if isHandled == 0:
    rtOpaque.unhandledPromises.add((ctx.dupTrace(promise), ctx.dupTrace(reason)))
  else:
    var i = 0
    while i < rtOpaque.unhandledPromises.len:
      let it = rtOpaque.unhandledPromises[i].promise.vc
      if JS_SameValue(ctx, it, promise) != 0:
        break
      inc i
    if i < rtOpaque.unhandledPromises.len:
      rtOpaque.unhandledPromises.del(i)

proc windowPropsGetOwnProperty(ctx: JSContext; desc: ptr JSPropertyDescriptor;
    this: JSValueConst; prop: JSAtom): cint {.cdecl.} =
  let window = ctx.getWindow()
  let document = window.document
  if document != nil:
    var id: CAtomRaw
    if ctx.fromJSView(prop, id).isErr:
      return -1
    if id == CAtomNull:
      return 0
    let element = document.getElementsById(id.view(), nameOnly = false)
    if element != nil:
      if desc != nil:
        let element = ctx.toJS(element)
        if JS_IsException(element.vc):
          return -1
        desc.flags = JS_PROP_CONFIGURABLE or JS_PROP_WRITABLE
        desc.setter = JS_UNDEFINED
        desc.getter = JS_UNDEFINED
        desc.value = element
      return 1
  return 0

proc windowPropsDeleteProperty(ctx: JSContext; obj: JSValueConst;
    prop: JSAtom): cint {.cdecl.} =
  return 0

proc windowPropsDefineOwnProperty(ctx: JSContext; obj: JSValueConst;
    prop: JSAtom; val, getter, setter: JSValueConst; flags: cint): cint
    {.cdecl.} =
  return JS_ThrowTypeErrorOrFalse(ctx, flags,
    "cannot set indexed property on window")

proc JS_SetGlobalExotic(ctx: JSContext; exotic: JSClassExoticMethodsConst)
  {.importc.}

proc windowSetPrototype(ctx: JSContext; obj, proto: JSValueConst): cint
    {.cdecl.} =
  let ours = trace(JS_GetPrototype(ctx, obj))
  if JS_IsException(ours):
    return -1
  JS_SameValue(ctx, obj, ours.vc)

proc windowIsExtensible(ctx: JSContext; obj: JSValueConst): cint {.cdecl.} =
  return 1

proc windowPreventExtensions(ctx: JSContext; obj: JSValueConst): cint
    {.cdecl.} =
  return 0

proc windowDefineOwnProperty(ctx: JSContext; obj: JSValueConst; prop: JSAtom;
    val, getter, setter: JSValueConst; flags: cint): cint {.cdecl.} =
  var idx: uint32
  case ctx.fromIdx(prop, idx)
  of fiStr:
    return JS_DefineProperty(ctx, obj, prop, val, getter, setter,
      flags or JS_PROP_NO_EXOTIC)
  of fiIdx:
    return JS_ThrowTypeErrorOrFalse(ctx, flags,
      "cannot set indexed property on window")

proc addWindowProperties(ctx: JSContext): JSValue =
  var exotic {.global.} = JSClassExoticMethods(
    get_own_property: windowPropsGetOwnProperty,
    delete_property: windowPropsDeleteProperty,
    define_own_property: windowPropsDefineOwnProperty,
    set_prototype: windowSetPrototype, # same as Window
    prevent_extensions: windowPreventExtensions # same as Window
  )
  var cd {.global.} = JSClassDef(
    class_name: "WindowProperties",
    gc_mark: nil,
    exotic: JSClassExoticMethodsConst(addr exotic)
  )
  let cdef = JSClassDefConst(addr cd)
  let rt = JS_GetRuntime(ctx)
  var res: JSClassID
  discard JS_NewClassID(res)
  if JS_NewClass(rt, res, cdef) != 0:
    return JS_EXCEPTION
  let ctxOpaque = ctx.getOpaque()
  if ctxOpaque == nil:
    return JS_UNDEFINED
  let name = ?trace(JS_NewString(ctx, "WindowProperties"))
  let parentProto = ctx.getClassProto(EventTargetDef.id)
  let proto = ?trace(JS_NewObjectProtoClass(ctx, parentProto.value, res))
  # must circumvent the exotic handler here
  if JS_DefinePropertyValue(ctx, proto.vc, ctx.getAtom(jsyToStringTag),
      name.toJSValue(), JS_PROP_CONFIGURABLE or JS_PROP_NO_EXOTIC) < 0:
    return JS_EXCEPTION
  proto.toJSValue()

proc addWindow*(ctx: JSContext): JSCode =
  ?ctx.addEventTarget()
  let proto = ?trace(ctx.addWindowProperties())
  ctx.registerWindow(proto.vc)

proc addCommonModules(ctx: JSContext; window: Window; url: URL): Opt[void] =
  ?ctx.setGlobal(window)
  ?ctx.addEventModule()
  ?ctx.addWindowEvents()
  ?ctx.registerClass(ResizeObserverDef)
  JS_SetHostPromiseRejectionTracker(JS_GetRuntime(ctx), rejectionHandler, nil)
  ?ctx.addConsoleModule()
  ?ctx.addStorageModule()
  ?ctx.addNavigatorModule(url)
  ?ctx.addDOMExceptionModule()
  ?ctx.addDOMRectModule()
  ?ctx.addDOMModule()
  ?ctx.addFormModule()
  ?ctx.addCanvasModule()
  ?ctx.addXMLModule()
  ?ctx.addURLModule()
  ?ctx.addHTMLModule()
  ?ctx.addIntlModule()
  ?ctx.addBlobModule()
  ?ctx.addFileReaderModule()
  ?ctx.addXMLHttpRequestModule()
  ?ctx.addHeadersModule()
  ?ctx.addRequestModule()
  ?ctx.addResponseModule()
  ?ctx.addEncodingModule()
  ctx.addPerformanceModule()

proc getConsole(ctx: JSContext): Console {.exportc: "cha_$1".} =
  ctx.getGlobal().console

proc getLoader(ctx: JSContext): FileLoader {.exportc: "cha_$1".} =
  ctx.getGlobal().loader

proc addScripting*(window: Window; ctx: JSContext; url: URL): Opt[void] =
  if window == nil:
    JS_ThrowOutOfMemory(ctx)
    return err()
  let rt = JS_GetRuntime(ctx)
  let ctxOpaque = ctx.getOpaque()
  ?ctx.addCommonModules(window, url)
  if ctxOpaque != nil:
    JS_SetModuleLoaderFunc(rt, normalizeModuleName, loadJSModule, nil)
    if window.settings.scripting == smApp:
      window.settings.scriptAttrsp = window.settings.attrsp
    else:
      window.settings.scriptAttrsp = unsafeAddr dummyAttrs
    var globalExotic {.global.} = JSClassExoticMethods(
      define_own_property: windowDefineOwnProperty,
      #TODO get_own_property, get, set, delete, own property keys
      set_prototype: windowSetPrototype,
      is_extensible: windowIsExtensible,
      prevent_extensions: windowPreventExtensions,
    )
    JS_SetGlobalExotic(ctx, addr globalExotic)
  ok()

proc newClient*(ctx: JSContext; loader: FileLoader; urandom: PosixStream):
    Window =
  # global object in the pager
  if ctx.addWindow().isErr or ctx.addURLModule().isErr:
    return Window(nil)
  let url = parseURL0("about:blank")
  if url == nil:
    JS_ThrowOutOfMemory(ctx)
    return Window(nil)
  let window = newWindow(ctx, smApp, images = false, styling = false,
    autofocus = false, hmFalse, unsafeAddr dummyAttrs, loader, url, urandom,
    @[], str(""), str(""), str(""), nil)
  if window == nil:
    JS_ThrowOutOfMemory(ctx)
    return Window(nil)
  if ctx.addCommonModules(window, url).isErr:
    return Window(nil)
  window.document = newDocument(url, url.origin)
  if window.document == nil:
    JS_ThrowOutOfMemory(ctx)
    return Window(nil)
  window

{.pop.} # raises: []
