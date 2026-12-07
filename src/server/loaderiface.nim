# Interface to server/loader. The idea is that modules don't have to
# import the entire loader implementation to interact with it.
#
# See server/loader for a more detailed description of the protocol.

{.push raises: [].}

import std/posix

import config/conftypes
import config/cookie
import config/mimetypes
import encoding/charset
import encoding/decoder
import io/console
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import js/constcharp
import js/fromjs
import js/jsbind
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import server/blob
import server/headers
import server/request
import server/url
import utils/assert
import utils/cowstr
import utils/opt
import utils/twtstr

type
  FileLoader* = ref object
    clientPid*: int
    map: seq[MapData]
    mapFds*: int # number of fds in map
    pollData*: PollData
    unregistered*: seq[cint]
    # A mechanism to queue up new fds being added to the poll data
    # inside the events iterator.
    registerBlocked: bool
    registerQueue: seq[tuple[data: MapData; events: cshort]]
    # UNIX domain socket to the loader process.
    # We send all messages through this.
    controlStream*: PosixStream

  ConnectDataState* = enum
    cdsBeforeResult, cdsBeforeStatus

  MapData* {.inheritable.} = ref object
    stream*: PosixStream

  LoaderData = ref object of MapData

  FetchFinish* = proc(opaque: RootRef; res: Response) {.nimcall, raises: [].}

  ConnectData* {.final.} = ref object of LoaderData
    state: ConnectDataState
    outputId: int
    redirectNum: int
    finish: FetchFinish
    opaque*: RootRef
    request: Request

  LoaderCommand* = enum
    lcAddAuth
    lcAddCacheFile
    lcAddClient
    lcAddPipe
    lcGetCacheFile
    lcLoad
    lcLoadConfig
    lcOpenCachedItem
    lcPassFd
    lcRedirectToFile
    lcRemoveCachedItem
    lcRemoveClient
    lcResume
    lcShareCachedItem
    lcSuspend
    lcTee

  LoaderClientConfig* = object
    originURL*: URL
    originIp*: Str
    cookieJar*: CookieJar
    defaultHeaders*: Headers
    proxy*: URL
    allowSchemes*: set[SchemeType]
    insecureSslNoVerify*: bool
    referrerPolicy*: ReferrerPolicy
    cookieMode*: CookieMode

  ResponseType* = enum
    rtDefault = "default"
    rtBasic = "basic"
    rtCors = "cors"
    rtError = "error"
    rtOpaque = "opaque"
    rtOpaquedirect = "opaqueredirect"

  ResponseFlag* = enum
    rfAborted, rfBodyUsed, rfResumed

  ResponseFinish* = proc(response: Response; success: bool) {.
    nimcall, raises: [].}

  ResponseRead* = proc(response: Response) {.nimcall, raises: [].}

  ResponseMark* = proc(rt: JSRuntime; opaque: RootRef; markFunc: JS_MarkFunc)
    {.nimcall, raises: [].}

  Response* = JSRef[ResponseObj]

  ResponseObj* = object
    flags*: set[ResponseFlag]
    responseType*: ResponseType
    status*: uint16
    headers*: Headers
    stream*: PosixStream
    url*: URL #TODO should be urllist?
    onRead*: ResponseRead
    onFinish*: ResponseFinish
    outputId*: int
    opaque*: RootRef
    markOpaque*: ResponseMark

  OngoingData* {.final.} = ref object of LoaderData
    response*: Response

  TextResult* = object
    isOk*: bool
    get*: string

  BlobOpaque* = ref object of RootObj
    buf: Growbuf

  JSBlobOpaque {.final.} = ref object of BlobOpaque
    ctx: JSContextTraced
    resolve: JSCallback
    reject: JSCallback

# Forward declarations
proc bodyUsed*(response: Response): bool
proc get*(loader: FileLoader; fd: cint): MapData
proc resume*(loader: FileLoader; outputId: int)
proc unregister*(loader: FileLoader; data: MapData)
proc getClassID(t: typedesc[Response]): JSClassID

# Forward declaration hack
proc getLoader(ctx: JSContext): FileLoader {.importc: "cha_$1".}

# Response
template isErr*(x: TextResult): bool =
  not x.isOk

template ok*(t: typedesc[TextResult]; s: string): TextResult =
  TextResult(isOk: true, get: s)

template err*(t: typedesc[TextResult]): TextResult =
  TextResult()

proc toJS*(ctx: JSContext; x: TextResult): JSValue =
  if x.isOk:
    return ctx.toJS(x.get)
  return JS_ThrowTypeError(ctx, "error reading response body")

proc newResponse*(request: Request; stream: PosixStream; outputId: int):
    Response =
  let headers = newHeaders(hgResponse)
  if headers == nil:
    return Response(nil)
  jsNew ResponseObj(
    url: if request != nil: request.url else: URL(nil),
    stream: stream,
    outputId: outputId,
    headers: headers,
    status: 200
  )

proc getCharset*(this: Response; fallback: Charset): Charset =
  let header = this.headers.getFirst(byteStr("Content-Type")).toLowerAscii()
  if header != "":
    let cs = getCharset(Str(header).getContentTypeAttr("charset"))
    if cs != csUnknown:
      return cs
  return fallback

proc getLongContentType*(this: Response; fallback: Str): Str =
  let header = this.headers.getFirst(byteStr("Content-Type")).toStr()
  if header != "":
    return header
  # also use DefaultGuess for buffer, so that local mime.types cannot
  # override buffer mime.types
  return guessDefaultContentType(this.url.pathname, fallback)

proc getContentType*(this: Response;
    fallback = str("application/octet-stream")): Str =
  return this.getLongContentType(fallback).untilLower(';')

proc getContentLength*(this: Response): int64 =
  let x = this.headers.getFirst(byteStr("Content-Length"))
  let u = parseUInt64(x.toOpenArray(), allowSign = false)
    .get(uint64.high)
  if u <= uint64(int64.high):
    return int64(u)
  return -1

proc getReferrerPolicy*(this: Response): Opt[ReferrerPolicy] =
  for value in this.headers.getAllCommaSplit(byteStr("Referrer-Policy")):
    if policy := parseEnumNoCase[ReferrerPolicy](value.toOpenArray()):
      return ok(policy)
  err()

proc resume*(loader: FileLoader; response: Response) =
  chaAssert rfResumed notin response.flags
  loader.resume(response.outputId)
  response.flags.incl(rfResumed)

proc close*(loader: FileLoader; response: Response) =
  response.flags.incl(rfBodyUsed)
  if response.stream != nil:
    if rfResumed notin response.flags:
      loader.resume(response)
    let fd = response.stream.fd
    let data = loader.get(fd)
    if data != nil:
      loader.unregister(data)
    response.stream.sclose()
    response.stream = nil

const BufferSize = 4096

proc onReadBlob(response: Response) =
  let opaque = BlobOpaque(response.opaque)
  while true:
    let olen = opaque.buf.len
    opaque.buf.setLenUninit(olen + BufferSize)
    let n = response.stream.read(opaque.buf.toOpenArray(olen, opaque.buf.high))
    if n <= 0:
      chaAssert n != -1 or errno != EBADF
      opaque.buf.setLen(olen)
      break
    opaque.buf.setLen(olen + n)

proc onFinishGrowbuf*(response: Response): Growbuf =
  let opaque = BlobOpaque(response.opaque)
  move(opaque.buf)

proc onFinishBlob*(response: Response): Blob =
  #TODO blob should be managed by loader
  var buf = response.onFinishGrowbuf()
  let len = buf.len
  let p = movePtr(buf)
  newBlob(p, len, response.getContentType(), deallocGrowbuf)

proc blob*(loader: FileLoader; response: Response; opaque: BlobOpaque) =
  response.opaque = opaque
  if response.bodyUsed:
    response[].onFinish(response, false)
    return
  if response.stream == nil:
    response.flags.incl(rfBodyUsed)
    response[].onFinish(response, true)
    return
  opaque.buf = initGrowbuf()
  response.onRead = onReadBlob
  response.flags.incl(rfBodyUsed)
  loader.resume(response)

proc jsFinish0(opaque: JSBlobOpaque; val: JSValue) =
  let ctx = move(opaque.ctx)
  let resolve = move(opaque.resolve)
  let reject = move(opaque.reject)
  if not JS_IsException(val.vc):
    #TODO invoke?
    let res = trace(ctx.p.call(resolve, JS_UNDEFINED.vc, val.vc))
    JS_FreeValue(ctx.p, val)
    if JS_IsException(res):
      ctx.p.logException()
  else:
    discard ctx.p.enqueueRejection(reject)
  JS_GetRuntime(ctx.p).runMicrotasks()

proc jsBlobFinish(response: Response; success: bool) =
  let opaque = JSBlobOpaque(response.opaque)
  let val = if success:
    let blob = response.onFinishBlob()
    opaque.ctx.p.toJSNew(blob)
  else:
    JS_ThrowTypeError(opaque.ctx.p, "error reading response body")
  jsFinish0(opaque, val)

proc markJSBlob(rt: JSRuntime; opaque: RootRef; markFunc: JS_MarkFunc) =
  let opaque {.cursor.} = JSBlobOpaque(opaque)
  JS_MarkValue(rt, opaque.resolve, markFunc)
  JS_MarkValue(rt, opaque.reject, markFunc)

proc blob0(ctx: JSContext; response: Response; finish: ResponseFinish):
    JSValue =
  var resolve: JSCallback
  var reject: JSCallback
  let res = ?ctx.newPromiseCapability(resolve, reject)
  let opaque = JSBlobOpaque(
    ctx: ctx.dup(),
    resolve: move(resolve),
    reject: move(reject)
  )
  response.markOpaque = markJSBlob
  response.onFinish = finish
  let loader = ctx.getLoader()
  loader.blob(response, opaque)
  res.toJSValue()

proc onFinishText(response: Response; success: bool) =
  let opaque = JSBlobOpaque(response.opaque)
  let val = if success:
    let arr = response.onFinishGrowbuf()
    opaque.ctx.p.toJS(arr.toStr().toValidUTF8())
  else:
    JS_ThrowTypeError(opaque.ctx.p, "error reading response body")
  jsFinish0(opaque, val)

proc onFinishJSON(response: Response; success: bool) =
  let opaque = JSBlobOpaque(response.opaque)
  let val = if success:
    let arr = response.onFinishGrowbuf()
    let s = arr.toStr().toValidUTF8()
    JS_ParseJSON(opaque.ctx.p, s.toCStringConst, csize_t(s.len),
      "<input>".toCStringConst)
  else:
    JS_ThrowTypeError(opaque.ctx.p, "error reading response body")
  jsFinish0(opaque, val)

proc onFinishArrayBuffer(response: Response; success: bool) =
  let opaque = JSBlobOpaque(response.opaque)
  let val = if success:
    let buf = response.onFinishGrowbuf()
    opaque.ctx.p.newArrayBuffer(buf.toOpenArray())
  else:
    JS_ThrowTypeError(opaque.ctx.p, "error reading response body")
  jsFinish0(opaque, val)

jsClassDef(Response):
  jsget Response, responseType, "type"
  jsget Response, status
  jsget Response, headers

  proc mark(rt: JSRuntime; this: Response; fun: JS_MarkFunc) {.jsmark.} =
    if this.markOpaque != nil:
      this[].markOpaque(rt, this.opaque, fun)

  proc newResponse*(ctx: JSContext; body = JS_UNDEFINED.vc;
      init = JS_UNDEFINED.vc): Opt[Response] {.jsctor.} =
    if not JS_IsUndefined(body) or not JS_IsUndefined(init):
      #TODO
      JS_ThrowInternalError(ctx, "Response constructor with body or init")
      return err()
    return ok(newResponse(Request(nil), nil, -1))

  proc makeNetworkError*(): Response {.jsstfunc: "error".} =
    #TODO use "create" function
    let headers = newHeaders(hgImmutable)
    if headers == nil:
      return Response(nil)
    jsNew ResponseObj(
      responseType: rtError,
      status: 0,
      headers: headers,
      flags: {rfBodyUsed}
    )

  proc jsOk(response: Response): bool {.jsfget: "ok".} =
    return response.status in 200u16 .. 299u16

  proc surl*(response: Response): Str {.jsfget: "url".} =
    if response.responseType == rtError or response.url == nil:
      return str("")
    return response.url.toStr()

  proc bodyUsed*(response: Response): bool {.jsfget.} =
    rfBodyUsed in response.flags

  proc blob(ctx: JSContext; response: Response): JSValue {.jsfunc.} =
    return ctx.blob0(response, jsBlobFinish)

  proc text(ctx: JSContext; response: Response): JSValue {.jsfunc.} =
    return ctx.blob0(response, onFinishText)

  proc json(ctx: JSContext; this: Response): JSValue {.jsfunc.} =
    return ctx.blob0(this, onFinishJSON)

  proc arrayBuffer(ctx: JSContext; this: Response): JSValue {.jsfunc.} =
    return ctx.blob0(this, onFinishArrayBuffer)

proc addResponseModule*(ctx: JSContext): JSCode =
  ctx.registerClass(ResponseDef)

proc getRedirect*(response: Response; request: Request): Request =
  if response.status in 301u16..303u16 or response.status in 307u16..308u16:
    let location = response.headers.getFirst(byteStr("Location")).toStr()
    let url = parseURL0(location, request.url)
    if url != nil:
      let status = response.status
      if status == 303 and request.httpMethod notin {hmGet, hmHead} or
          status == 301 or
          status == 302 and request.httpMethod == hmPost:
        return newRequest(url, hmGet)
      return newRequest(url, request.httpMethod, body = request.body)
  return Request(nil)

# Sometimes, we can return a value even after the loader crashed.
# This improves reliability of the pager.
template withPacketWriter(loader: FileLoader; w, body, fallback: untyped) =
  loader.controlStream.withPacketWriter w:
    body
  do:
    fallback

template withPacketWriterFire(loader: FileLoader; w, body: untyped) =
  loader.controlStream.withPacketWriterFire w:
    body

template withPacketReaderFire(loader: FileLoader; r, body: untyped) =
  loader.controlStream.withPacketReaderFire r:
    body

# Start a request. This should not block (not for a significant amount
# of time anyway).
proc startRequest(loader: FileLoader; request: Request): PosixStream =
  loader.withPacketWriter w:
    w.swrite(lcLoad)
    w.swrite(request)
  do:
    return nil
  var success = false
  var fd: cint
  loader.withPacketReaderFire r:
    discard r.sread(success)
    if success:
      fd = r.recvFd().get(-1)
  if success:
    let res = newPosixStream(fd)
    res.setCloseOnExec()
    return res
  return nil

proc startRequest*(loader: FileLoader; request: Request;
    config: LoaderClientConfig): Result[PosixStream, cstring] =
  loader.withPacketWriter w:
    w.swrite(lcLoadConfig)
    w.swrite(request)
    w.swrite(config)
  do:
    return err("loader did not accept request")
  var fd = cint(-1)
  loader.withPacketReaderFire r:
    var success: bool
    if r.sread(success).isErr:
      return err(r.error)
    if success:
      let res = r.recvFd()
      if res.isErr:
        return err(r.error)
      fd = res.get
  if fd != -1:
    return ok(newPosixStream(fd))
  err("loader failed to start request")

iterator data*(loader: FileLoader): MapData {.inline.} =
  for it in loader.map:
    if it != nil:
      yield it

iterator ongoing*(loader: FileLoader): Response {.inline.} =
  for it in loader.data:
    if it of OngoingData:
      yield OngoingData(it).response

proc put*(loader: FileLoader; data: MapData) =
  let fd = int(data.stream.fd)
  if loader.map.len <= fd:
    loader.map.setLen(fd + 1)
  chaAssert loader.map[fd] == nil
  loader.map[fd] = data
  if data of LoaderData:
    inc loader.mapFds

proc get*(loader: FileLoader; fd: cint): MapData =
  if fd < loader.map.len:
    return loader.map[fd]
  return nil

proc unset*(loader: FileLoader; fd: cint) =
  let data = loader.map[fd]
  if data != nil and data of LoaderData:
    dec loader.mapFds
  let old = move(loader.map[fd])
  if old of OngoingData:
    OngoingData(old).response.opaque = nil
  elif old of ConnectData:
    ConnectData(old).opaque = nil

proc unset*(loader: FileLoader; data: MapData) =
  let fd = data.stream.fd
  if loader.get(fd) != nil:
    loader.unset(fd)

proc hasFds*(loader: FileLoader): bool =
  return loader.mapFds > 0 or loader.registerQueue.len > 0

proc register*(loader: FileLoader; data: MapData; events: cshort) =
  if loader.registerBlocked:
    loader.registerQueue.add((data, events))
  else:
    loader.pollData.register(data.stream.fd, events)
    loader.put(data)

proc register(loader: FileLoader; data: ConnectData) =
  loader.register(data, POLLIN)

proc unregister*(loader: FileLoader; fd: cint) =
  loader.pollData.unregister(fd)
  loader.unregistered.add(fd)

#TODO ideally this should be the only exposed unregister function
# (unset + unregister on fd belong together)
proc unregister*(loader: FileLoader; data: MapData) =
  loader.unset(data)
  loader.unregister(data.stream.fd)

proc blockRegister*(loader: FileLoader) =
  chaAssert not loader.registerBlocked
  loader.registerBlocked = true

proc unblockRegister*(loader: FileLoader) =
  chaAssert loader.registerBlocked
  loader.registerBlocked = false
  for it in loader.registerQueue:
    loader.register(it.data, it.events)
  loader.registerQueue.setLen(0)

proc fetch0(loader: FileLoader; input: Request; finish: FetchFinish;
    opaque: RootRef; redirectNum = 0) =
  let stream = loader.startRequest(input)
  if stream != nil:
    loader.register(ConnectData(
      opaque: opaque,
      finish: finish,
      request: input,
      stream: stream,
      redirectNum: redirectNum
    ))

proc fetch*(loader: FileLoader; input: Request; finish: FetchFinish;
    opaque: RootRef) =
  loader.fetch0(input, finish, opaque, 0)

proc suspend*(loader: FileLoader; fds: seq[int]) =
  loader.withPacketWriterFire w:
    w.swrite(lcSuspend)
    w.swrite(fds)

proc resume*(loader: FileLoader; outputIds: openArray[int]) =
  loader.withPacketWriterFire w:
    w.swrite(lcResume)
    w.swrite(outputIds)

proc resume*(loader: FileLoader; outputId: int) =
  loader.resume([outputId])

proc tee*(loader: FileLoader; sourceId, targetPid: int): (PosixStream, int) =
  loader.withPacketWriter w:
    w.swrite(lcTee)
    w.swrite(sourceId)
    w.swrite(targetPid)
  do:
    return (nil, -1)
  var outputId: int
  var fd = cint(-1)
  loader.withPacketReaderFire r:
    if r.sread(outputId).isOk and outputId != -1:
      fd = r.recvFd().get(-1)
  if fd != -1:
    return (newPosixStream(fd), outputId)
  return (nil, -1)

proc addCacheFile*(loader: FileLoader; outputId: int): int =
  loader.withPacketWriter w:
    w.swrite(lcAddCacheFile)
    w.swrite(outputId)
  do:
    return -1
  var cacheId = -1
  loader.withPacketReaderFire r:
    discard r.sread(cacheId)
  return cacheId

proc getCacheFile*(loader: FileLoader; cacheId, sourcePid: int): Str =
  loader.withPacketWriter w:
    w.swrite(lcGetCacheFile)
    w.swrite(cacheId)
    w.swrite(sourcePid)
  do:
    return str("")
  var s: Str
  loader.withPacketReaderFire r:
    discard r.sread(s)
  move(s)

proc redirectToFile*(loader: FileLoader; outputId: int; targetPath: Str;
    displayUrl: URL): bool =
  loader.withPacketWriter w:
    w.swrite(lcRedirectToFile)
    w.swrite(outputId)
    w.swrite(targetPath)
    w.swrite(displayUrl.toStr())
  do:
    return false
  var res = false
  loader.withPacketReaderFire r:
    if r.sread(res).isErr:
      return false
  return res

proc onConnected(loader: FileLoader; connectData: ConnectData) =
  let stream = connectData.stream
  let finish = connectData.finish
  let opaque = connectData.opaque
  let request = connectData.request
  stream.withPacketReader r:
    case connectData.state
    of cdsBeforeResult:
      var res: int
      var msg: Str
      r.assert(r.sread(res)) # packet 1
      if res == 0:
        r.assert(r.sread(connectData.outputId)) # packet 1
        r.assert(r.sread(msg)) # packet 1
        inc connectData.state
      else:
        # msg is discarded.
        r.assert(r.sread(msg)) # packet 1
        let fd = connectData.stream.fd
        loader.unregister(fd)
        stream.sclose()
        # delete before resolving the promise
        loader.unset(connectData)
        finish(opaque, Response(nil))
    of cdsBeforeStatus:
      let response = newResponse(request, stream, connectData.outputId)
      # packet 2
      r.assert(r.sread(response.status))
      r.assert(r.sreadList(response.headers))
      # Only a stream of the response body may arrive after this point.
      response.stream = stream
      # delete before resolving the promise
      loader.unset(connectData)
      let redirect = response.getRedirect(request)
      if redirect != nil:
        loader.unregister(stream.fd)
        stream.sclose()
        let redirectNum = connectData.redirectNum + 1
        if redirectNum < 5: #TODO use config.network.max_redirect?
          loader.fetch0(redirect, finish, opaque, redirectNum)
        else:
          finish(opaque, Response(nil))
      else:
        let ongoing = OngoingData(stream: stream, response: response)
        stream.setBlocking(false)
        loader.put(ongoing)
        finish(opaque, response)
  do: # loader died
    loader.unregister(connectData.stream.fd)
    stream.sclose()
    # delete before resolving the promise
    loader.unset(connectData)
    finish(opaque, Response(nil))

proc onRead*(loader: FileLoader; response: Response) =
  response[].onRead(response)
  if response.stream.isend:
    if response.onFinish != nil:
      response[].onFinish(response, true)
    response.onFinish = nil
    loader.close(response)

proc onRead*(loader: FileLoader; fd: int) =
  let data = loader.map[fd]
  if data of ConnectData:
    loader.onConnected(ConnectData(data))
  else:
    loader.onRead(OngoingData(data).response)

proc onError*(loader: FileLoader; response: Response) =
  if response.onFinish != nil:
    response[].onFinish(response, true)
  response.onFinish = nil
  loader.close(response)

proc onError*(loader: FileLoader; fd: int): bool =
  let data = loader.map[fd]
  if data of ConnectData:
    # probably shouldn't happen. TODO
    return false
  else:
    loader.onError(OngoingData(data).response)
    return true

# Note: this blocks until headers are received.
proc doRequest*(loader: FileLoader; request: Request): Response =
  let stream = loader.startRequest(request)
  let response = newResponse(request, nil, -1)
  var r: PacketReader
  if stream != nil and stream.initPacketReader(r):
    var res: int
    r.assert(r.sread(res)) # packet 1
    if res == 0:
      r.assert(r.sread(response.outputId)) # packet 1
      if stream.initPacketReader(r): # packet 2
        r.assert(r.sread(response.status))
        r.assert(r.sreadList(response.headers))
        # Only a stream of the response body may arrive after this point.
        response.stream = stream
      else: # EOF
        stream.sclose()
    else:
      var msg: Str
      r.assert(r.sread(msg)) # packet 1
      stream.sclose()
  else: # EOF
    if stream != nil:
      stream.sclose()
  return response

proc shareCachedItem*(loader: FileLoader; id, targetPid: int; sourcePid = -1):
    bool =
  let sourcePid = if sourcePid != -1: sourcePid else: loader.clientPid
  loader.withPacketWriterFire w:
    w.swrite(lcShareCachedItem)
    w.swrite(sourcePid)
    w.swrite(targetPid)
    w.swrite(id)
  var success = false
  loader.withPacketReaderFire r:
    discard r.sread(success)
  return success

proc openCachedItem*(loader: FileLoader; cacheId: int): PosixStream =
  loader.withPacketWriter w:
    w.swrite(lcOpenCachedItem)
    w.swrite(cacheId)
  do:
    return nil
  var fd = cint(-1)
  loader.withPacketReaderFire r:
    var success: bool
    discard r.sread(success)
    if success:
      fd = r.recvFd().get(-1)
  if fd != -1:
    return newPosixStream(fd)
  return nil

proc passFd*(loader: FileLoader; id: Str; fd: cint) =
  loader.withPacketWriterFire w:
    w.swrite(lcPassFd)
    w.swrite(id)
    w.sendFd(fd)

proc removeCachedItem*(loader: FileLoader; cacheId: int) =
  loader.withPacketWriterFire w:
    w.swrite(lcRemoveCachedItem)
    w.swrite(cacheId)

proc addAuth*(loader: FileLoader; url: URL) =
  loader.withPacketWriterFire w:
    w.swrite(lcAddAuth)
    w.swrite(url)

proc addClient*(loader: FileLoader; pid: int; config: LoaderClientConfig):
    PosixStream =
  loader.withPacketWriter w:
    w.swrite(lcAddClient)
    w.swrite(pid)
    w.swrite(config)
  do:
    return nil
  var success = false
  var fd: cint
  loader.withPacketReaderFire r:
    discard r.sread(success)
    if success:
      fd = r.recvFd().get(-1)
  if success:
    return newPosixStream(fd)
  return nil

proc removeClient*(loader: FileLoader; pid: int) =
  loader.withPacketWriterFire w:
    w.swrite(lcRemoveClient)
    w.swrite(pid)

# Equivalent to creating a pipe and passing its read half of it through
# passFd.
proc addPipe*(loader: FileLoader; id: Str): PosixStream =
  loader.withPacketWriter w:
    w.swrite(lcAddPipe)
    w.swrite(id)
  do:
    return nil
  var fd: cint = -1
  loader.withPacketReaderFire r:
    var success: bool
    discard r.sread(success)
    if success:
      fd = r.recvFd().get(-1)
  if fd != -1:
    return newPosixStream(fd)
  return nil

proc doPipeRequest*(loader: FileLoader; id: Str):
    tuple[ps: PosixStream; response: Response] =
  let ps = loader.addPipe(id)
  if ps == nil:
    return (nil, Response(nil))
  let request = newRequest(initStrM("stream:", id))
  let response = loader.doRequest(request)
  if response.stream == nil:
    ps.sclose()
    return (nil, Response(nil))
  return (ps, response)

proc newFileLoader*(clientPid: int; controlStream: PosixStream):
    FileLoader =
  return FileLoader(
    clientPid: clientPid,
    controlStream: controlStream
  )

{.pop.}
