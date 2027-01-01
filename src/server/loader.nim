# A file loader server (?)
# We receive various types of requests on a control socket, then respond
# to each with a response.  In case of the "load" request, we return one
# half of a socket pair, and then send connection information before the
# response body so that the protocol looks like:
# C: RawRequest
# S: (packet 1) res (0 => success, _ => error)
# if success:
#  S: (packet 1) output ID
#  S: (packet 2) status code, headers
#  C: resume (on control socket)
#  S: response body
# else:
#  S: (packet 1) error message
#
# The body is passed to the stream as-is, so effectively nothing can follow it.
#
# Note: if the consumer closes the request's body after headers have been
# passed, it will *not* be cleaned up until a `resume' command is
# received. (This allows for passing outputIds to the pager for later
# addCacheFile commands there.)

{.push raises: [].}

import std/algorithm
import std/posix

import config/conftypes
import config/cookie
import config/mailcap
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import js/jsref
import js/jstypes
import js/quickjs
import server/blob
import server/connectionerror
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

# Try to make it a SmallChunk.
# We must subtract SmallChunk size, and then FreeCell size.
# (See system/alloc.nim for details.)
#TODO measure this on 32-bit too, we get a few more bytes there
const LoaderBufferPageSize = 4016 # 4096 - 64 - 16

type
  CachedItem = ref object
    id: int
    refc: int
    offset: int64
    path: Str

  LoaderBuffer {.acyclic.} = ref object
    len: int
    page: seq[uint8]
    next: LoaderBuffer

  LoaderHandle = ref object of RootObj
    registered: bool # track registered state
    stream: PosixStream # input/output stream depending on type
    url: URL # URL nominally retrieved by handle before rewrites

  InputHandle {.final.} = ref object of LoaderHandle
    outputs: seq[OutputHandle] # list of outputs to be streamed into
    cacheId: int # if cached, our ID in a client cacheMap
    cacheRef: CachedItem # if this is a tocache handle, a ref to our cache item
    parser: HeaderParser # only exists for CGI handles
    rstate: ResponseState # track response state
    credentials: bool # normalized to "include" (true) or "omit" (false)
    contentLen: uint64 # value of Content-Length; uint64.high if no such header
    bytesSeen: uint64 # number of bytes read until now
    startTime: int64 # time when download of the body was started in seconds
    connectionOwner: ClientHandle # set if the handle counts in numConnections
    lastBuffer: LoaderBuffer # tail of buffer linked list

  OutputHandle {.final.} = ref object of LoaderHandle
    parent: InputHandle
    currentBuffer: LoaderBuffer
    currentBufferIdx: int
    owner: ClientHandle
    outputId: int
    istreamAtEnd: bool
    suspended: bool
    dead: bool
    bytesSent: uint64

  HandleParserState = enum
    hpsBeforeLines, hpsAfterFirstLine, hpsControlDone

  HeaderParser = ref object
    state: HandleParserState
    status: uint16
    lineBuffer: Growbuf
    headers: seq[HTTPHeader]

  ResponseState = enum
    rsBeforeResult, rsAfterFailure, rsBeforeStatus, rsAfterHeaders

  AuthItem = ref object
    origin: Origin
    username: Str
    password: Str

  PendingRequest = ref object
    handle: InputHandle
    body: RequestBody
    tocache: bool
    cmd: Str
    env: seq[EnvVar]
    argv: seq[Str]
    next: PendingRequest

  ClientHandle {.final.} = ref object of LoaderHandle
    pid: int
    # List of cached resources.
    cacheMap: seq[CachedItem]
    # List of file descriptors passed by the client.
    passedFdMap: seq[tuple[name: Str; ps: PosixStream]] # host -> ps
    config: LoaderClientConfig
    # List of credentials the client has access to (same origin only).
    authMap: seq[AuthItem]
    # Number of ongoing requests in this client.
    numConnections: int
    # Requests that will only be sent once numConnections no longer exceeds
    # maxNetConnections.
    pendingHead: PendingRequest
    pendingTail: PendingRequest

  ClientMapItem {.final.} = ref object of IntMapItem
    handle: ClientHandle

  DownloadItem = ref object
    escapedPath: Str
    displayUrl: Str
    output: OutputHandle
    sent: uint64
    contentLen: uint64
    startTime: int64

  LoaderContext = object
    jsctx: JSContext # dummy JSContext
    pid: int
    pagerClient: ClientHandle
    forkStream: PosixStream # handle to the fork server
    config: LoaderConfig
    handleMap: seq[LoaderHandle]
    pollData: PollData
    tmpfSeq: uint
    # List of existing clients (buffer or pager) that may make requests.
    clientMap: IntMap # pid -> data
    # ID of next output. TODO: find a better allocation scheme
    outputNum: int
    # List of *all* credentials the loader knows of.
    authMap: seq[AuthItem]
    # Handles to unregister and close at the end of this iteration.
    # This is needed so that we don't accidentally replace them with new
    # streams in the same iteration as they got closed.
    unregRead: seq[InputHandle]
    unregWrite: seq[OutputHandle]
    unregClient: seq[ClientHandle]
    downloadList: seq[DownloadItem]
    cookieStream: InputHandle
    pendingConnections: seq[ClientHandle]
    browsecap: Mailcap

  LoaderConfig* = object
    cgiDir*: seq[Str]
    tmpdir*: Str
    configDir*: Str
    dataDir*: Str
    bookmark*: Str
    maxNetConnections*: int

  PushBufferResult = enum
    pbrDone, pbrUnregister

  CommandResult = enum
    cmdrDone, cmdrEOF

# Forward declarations
proc loadCGI(ctx: var LoaderContext; client: ClientHandle; handle: InputHandle;
  body: var RequestBody; config: LoaderClientConfig; cmd: Str;
  env: var seq[EnvVar]; argv: openArray[Str]; tocache, canThrottle: bool)
proc pushBuffer(ctx: var LoaderContext; handle: InputHandle;
  buffer: LoaderBuffer; ignoreSuspension: bool;
  unregWrite: var seq[OutputHandle])

proc `$`*(buffer: LoaderBuffer): string {.deprecated: "for debugging only".} =
  if buffer.len == 0:
    return ""
  let p = cast[ptr UncheckedArray[char]](buffer.page[0])
  p.toOpenArray(0, buffer.len - 1).substr()

template withPacketWriter(client: ClientHandle; w, body, fallback: untyped) =
  client.stream.withPacketWriter w:
    body
  do:
    fallback

template withPacketWriterReturnEOF(client: ClientHandle; w, body: untyped) =
  client.withPacketWriter w:
    body
  do:
    return cmdrEOF

proc put(ctx: var LoaderContext; handle: LoaderHandle) =
  let fd = int(handle.stream.fd)
  if ctx.handleMap.len <= fd:
    ctx.handleMap.setLen(fd + 1)
  chaAssert ctx.handleMap[fd] == nil
  ctx.handleMap[fd] = handle

proc unset(ctx: var LoaderContext; handle: LoaderHandle) =
  chaAssert not handle.registered
  let fd = int(handle.stream.fd)
  if fd < ctx.handleMap.len:
    ctx.handleMap[fd] = nil

proc getOutputId(ctx: var LoaderContext): int =
  let id = ctx.outputNum
  inc ctx.outputNum
  id

# Create a new loader handle, with the output stream ostream.
proc newInputHandle(ctx: var LoaderContext; ostream: PosixStream;
    owner: ClientHandle; url: URL; credentials: bool; suspended = true):
    InputHandle =
  let handle = InputHandle(
    cacheId: -1,
    contentLen: uint64.high,
    url: url,
    credentials: credentials
  )
  let output = OutputHandle(
    stream: ostream,
    parent: handle,
    outputId: ctx.getOutputId(),
    owner: owner,
    url: url,
    suspended: suspended
  )
  ctx.put(output)
  handle.outputs.add(output)
  return handle

proc cap(buffer: LoaderBuffer): int {.inline.} =
  return LoaderBufferPageSize

template isEmpty(output: OutputHandle): bool =
  output.currentBuffer == nil and not output.suspended

proc newLoaderBuffer(size = LoaderBufferPageSize): LoaderBuffer =
  return LoaderBuffer(page: newSeqUninit[uint8](size))

proc newLoaderBuffer(s: openArray[uint8]): LoaderBuffer =
  let buffer = newLoaderBuffer(s.len)
  buffer.len = s.len
  chaArrayCopy(buffer.page, s.toOpenArray(0, s.high))
  buffer

proc newLoaderBuffer(s: openArray[char]): LoaderBuffer =
  newLoaderBuffer(s.toOpenArrayByte(0, s.high))

proc tee(ctx: var LoaderContext; outputIn: OutputHandle; ostream: PosixStream;
    owner: ClientHandle): OutputHandle =
  chaAssert outputIn.suspended
  let output = OutputHandle(
    parent: outputIn.parent,
    stream: ostream,
    currentBuffer: outputIn.currentBuffer,
    currentBufferIdx: outputIn.currentBufferIdx,
    istreamAtEnd: outputIn.istreamAtEnd,
    outputId: ctx.getOutputId(),
    owner: owner,
    suspended: outputIn.suspended,
    url: outputIn.url
  )
  ctx.put(output)
  if outputIn.parent != nil:
    chaAssert outputIn.parent.parser == nil
    outputIn.parent.outputs.add(output)
  return output

template output(handle: InputHandle): OutputHandle =
  chaAssert handle.outputs.len == 1
  handle.outputs[0]

template bufferFromWriter(w, body: untyped): LoaderBuffer =
  var w = initPacketWriter()
  body
  w.writeSize()
  LoaderBuffer(page: move(w.buffer), len: w.bufLen)

proc sendResult(ctx: var LoaderContext; handle: InputHandle; res: int;
    msg = str("")): PushBufferResult =
  chaAssert handle.rstate == rsBeforeResult
  let output = handle.output
  inc handle.rstate
  let buffer = bufferFromWriter w:
    w.swrite(res)
    if res == 0: # success
      w.swrite(output.outputId)
      inc handle.rstate
    w.swrite(msg)
  var unregWrite: seq[OutputHandle] = @[]
  ctx.pushBuffer(handle, buffer, ignoreSuspension = true, unregWrite)
  if unregWrite.len > 0:
    return pbrUnregister
  pbrDone

proc updateCookies(ctx: var LoaderContext; cookieJar: CookieJar;
    url: URL; owner: ClientHandle; values: openArray[ByteString]) =
  # Syntax: {jarId} RS {url} RS {persist?} RS {header} [ CR {header} ... ] LF
  # Persist is ASCII digit 1 if persist, 0 if not.
  const RS = '\x1E' # ASCII record separator
  let persist = if owner.config.cookieMode == cmSave: str("1") else: str("0")
  var buf = initGrowbufM(cookieJar.s, RS, url.toStr(), RS, persist, RS)
  for i, it in values.mypairs:
    buf.addM(Str(it), (if i == values.high: '\n' else: '\r'))
  let buffer = newLoaderBuffer(buf.toOpenArray())
  ctx.pushBuffer(ctx.cookieStream, buffer, ignoreSuspension = false,
    ctx.unregWrite)
  if ctx.cookieStream.output.dead:
    ctx.cookieStream = nil

proc sendStatus(ctx: var LoaderContext; handle: InputHandle; status: uint16;
    headers: openArray[HTTPHeader]): PushBufferResult =
  chaAssert handle.rstate == rsBeforeStatus
  inc handle.rstate
  let contentLens = headers.getFirst(byteStr("Content-Length"))
  handle.startTime = getUnixSeconds()
  handle.contentLen = parseUInt64(contentLens.toOpenArray()).get(uint64.high)
  let output = handle.output
  let cookieJar = output.owner.config.cookieJar
  if cookieJar != nil and handle.credentials:
    # Never persist in loader; we save cookies in the pager.
    let values = headers.getAllNoComma(byteStr("Set-Cookie"))
    if values.len > 0:
      let url = handle.url
      cookieJar.setCookie(values, url, persist = false, http = true)
      if ctx.cookieStream != nil:
        ctx.updateCookies(cookieJar, url, output.owner, values)
  let buffer = bufferFromWriter w:
    w.swrite(status)
    w.swrite(headers)
  var unregWrite: seq[OutputHandle] = @[]
  ctx.pushBuffer(handle, buffer, ignoreSuspension = true, unregWrite)
  if unregWrite.len > 0:
    return pbrUnregister
  pbrDone

proc sendConnectedStatus(ctx: var LoaderContext; handle: InputHandle;
    status: uint16; headers: openArray[HTTPHeader]): PushBufferResult =
  case ctx.sendResult(handle, 0)
  of pbrDone: discard
  of pbrUnregister: return pbrUnregister
  ctx.sendStatus(handle, status, headers)

proc write(ps: PosixStream; buffer: LoaderBuffer; si = 0): int {.inline.} =
  let len = buffer.len - si
  if len == 0:
    # Warning: this can happen when using partially cached handles.
    return 0
  chaAssert len > 0
  return ps.write(addr buffer.page[si], len)

proc iclose(ctx: var LoaderContext; handle: InputHandle) =
  if handle.stream != nil:
    ctx.unset(handle)
    handle.stream.sclose()
    handle.stream = nil
  let client = move(handle.connectionOwner)
  if client != nil:
    if client.numConnections == ctx.config.maxNetConnections and
        client.pendingHead != nil:
      ctx.pendingConnections.add(client)
    dec client.numConnections

proc oclose(ctx: var LoaderContext; output: OutputHandle) =
  ctx.unset(output)
  output.stream.sclose()
  output.stream = nil

proc close(ctx: var LoaderContext; handle: InputHandle) =
  ctx.iclose(handle)
  for output in handle.outputs:
    if output.stream != nil:
      ctx.oclose(output)

proc close(ctx: var LoaderContext; client: ClientHandle) =
  # Do *not* unset the client, that breaks temp-file cleanup.
  client.stream.sclose()
  client.stream = nil
  for it in client.cacheMap:
    dec it.refc
    if it.refc == 0:
      discard unlink(it.path.toCString())

proc isPrivileged(ctx: LoaderContext; client: ClientHandle): bool =
  return ctx.pagerClient == client

proc rejectHandle(ctx: var LoaderContext; handle: InputHandle;
    code: ConnectionError; msg = str("")) =
  case ctx.sendResult(handle, int(code), msg)
  of pbrDone: discard
  of pbrUnregister:
    ctx.unregWrite.add(handle.output)
    handle.output.dead = true

# use this when the handle is known to not have been registered yet
proc rejectHandleClose(ctx: var LoaderContext; handle: InputHandle;
    code: ConnectionError; msg = str("")) =
  ctx.rejectHandle(handle, code, msg)
  # it is possible that the other side is busy and so we cannot send the
  # entire rejection yet
  if not handle.registered:
    ctx.close(handle)

iterator inputHandles(ctx: LoaderContext): InputHandle {.inline.} =
  for it in ctx.handleMap:
    if it != nil and it of InputHandle:
      yield InputHandle(it)

iterator outputHandles(ctx: LoaderContext): OutputHandle {.inline.} =
  for it in ctx.handleMap:
    if it != nil and it of OutputHandle:
      yield OutputHandle(it)

proc findOutput(ctx: var LoaderContext; id: int;
    client: ClientHandle): OutputHandle =
  chaAssert id != -1
  for it in ctx.outputHandles:
    if it.outputId == id:
      # verify that it's safe to access this handle.
      chaAssert ctx.isPrivileged(client) or client == it.owner
      return it
  return nil

proc findCachedHandle(ctx: LoaderContext; cacheId: int): InputHandle =
  chaAssert cacheId != -1
  for it in ctx.inputHandles:
    if it.cacheId == cacheId:
      return it
  return nil

proc find(cacheMap: openArray[CachedItem]; id: int): int =
  for i, it in cacheMap.mypairs:
    if it.id == id:
      return i
  -1

proc register(ctx: var LoaderContext; handle: InputHandle) =
  chaAssert not handle.registered
  ctx.pollData.register(handle.stream.fd, cshort(POLLIN))
  handle.registered = true

proc unregister(ctx: var LoaderContext; handle: InputHandle) =
  chaAssert handle.registered
  ctx.pollData.unregister(int(handle.stream.fd))
  handle.registered = false

proc register(ctx: var LoaderContext; output: OutputHandle) =
  chaAssert not output.registered
  ctx.pollData.register(int(output.stream.fd), cshort(POLLOUT))
  output.registered = true

proc unregister(ctx: var LoaderContext; output: OutputHandle) =
  chaAssert output.registered
  ctx.pollData.unregister(int(output.stream.fd))
  output.registered = false

proc register(ctx: var LoaderContext; client: ClientHandle) =
  chaAssert not client.registered
  ctx.clientMap.put(ClientMapItem(n: client.pid, handle: client))
  ctx.pollData.register(client.stream.fd, cshort(POLLIN))
  client.registered = true

proc unregister(ctx: var LoaderContext; client: ClientHandle) =
  chaAssert client.registered
  discard ctx.clientMap.pop(client.pid)
  ctx.pollData.unregister(int(client.stream.fd))
  client.registered = false

# Either write data to the target output, or append it to the list of
# buffers to write and register the output in our selector.
# ignoreSuspension is meant to be used when sending the connection
# result and headers, which are sent irrespective of whether the handle
# is suspended or not.
proc pushBuffer(ctx: var LoaderContext; handle: InputHandle;
    buffer: LoaderBuffer; ignoreSuspension: bool;
    unregWrite: var seq[OutputHandle]) =
  if handle.lastBuffer == nil:
    handle.lastBuffer = buffer
  else:
    handle.lastBuffer.next = buffer
    handle.lastBuffer = buffer
  for output in handle.outputs:
    if output.dead:
      # do not push to unregWrite candidates
      continue
    if output.currentBuffer == nil:
      if output.suspended and not ignoreSuspension:
        output.currentBuffer = buffer
        output.currentBufferIdx = 0
      else:
        var n = output.stream.write(buffer)
        if n < 0:
          let e = errno
          if e == EAGAIN or e == EWOULDBLOCK or e == EINTR:
            n = 0
          else:
            chaAssert e == EPIPE, strerror(e)
            output.dead = true
            unregWrite.add(output)
            continue
        else:
          output.bytesSent += uint64(n)
        if n < buffer.len:
          output.currentBuffer = buffer
          output.currentBufferIdx = n
          ctx.register(output)

proc redirectToFile(ctx: var LoaderContext; output: OutputHandle;
    targetPath: Str; fileOutput: var OutputHandle; osent: var uint64): bool =
  discard mkdir(ctx.config.tmpdir.toCString(), 0o700)
  discard unlink(targetPath.toCString())
  let ps = newPosixStream(targetPath.toCString(),
    O_CREAT or O_WRONLY or O_EXCL, 0o600)
  if ps == nil:
    return false
  var buffer = output.currentBuffer
  var m = output.currentBufferIdx
  while buffer != nil:
    while m < buffer.len:
      let n = ps.write(buffer, m)
      if n <= 0:
        ps.sclose()
        return false
      m += n
      osent += uint64(n)
    m = 0
    buffer = buffer.next
  if output.istreamAtEnd:
    ps.sclose()
  elif output.parent != nil:
    fileOutput = OutputHandle(
      parent: output.parent,
      stream: ps,
      istreamAtEnd: output.istreamAtEnd,
      outputId: ctx.getOutputId(),
      bytesSent: osent,
      url: output.url
    )
    output.parent.outputs.add(fileOutput)
  return true

proc getTempFile(ctx: var LoaderContext): Str =
  let s = initStrM(ctx.config.tmpdir / str("chaltmp"), ctx.pid, '-',
    ctx.tmpfSeq)
  inc ctx.tmpfSeq
  s

proc addCacheFile(ctx: var LoaderContext; client: ClientHandle;
    output: OutputHandle): int =
  if output.parent != nil and output.parent.cacheId != -1:
    # may happen e.g. if client tries to cache a `cache:' URL
    return output.parent.cacheId
  var tmpf = ctx.getTempFile()
  var dummy: OutputHandle
  var sent: uint64
  if ctx.redirectToFile(output, tmpf, dummy, sent):
    let cacheId = output.outputId
    if output.parent != nil:
      output.parent.cacheId = cacheId
    client.cacheMap.add(CachedItem(id: cacheId, path: move(tmpf), refc: 1))
    return cacheId
  return -1

proc openCachedItem(client: ClientHandle; id: int): (PosixStream, int) =
  let n = client.cacheMap.find(id)
  if n != -1:
    let item = client.cacheMap[n]
    let ps = newPosixStream(client.cacheMap[n].path.toCString(), O_RDONLY, 0)
    if ps == nil:
      client.cacheMap.del(n)
      return (nil, -1)
    chaAssert item.offset != -1
    if ps.seek(item.offset) >= 0:
      return (ps, n)
  return (nil, -1)

proc addFd(ctx: var LoaderContext; handle: InputHandle) =
  handle.stream.setBlocking(false)
  ctx.register(handle)
  ctx.put(handle)

type ControlResult = enum
  crDone, crContinue, crError

proc handleFirstLine(ctx: var LoaderContext; handle: InputHandle;
    line: Growbuf): ControlResult =
  if line.startsWithIgnoreCase("HTTP/1.0") or
      line.startsWithIgnoreCase("HTTP/1.1"):
    let codes = line.until(' ', "HTTP/1.0 ".len)
    let code = parseUInt16(codes.toOpenArray()).get(1000)
    if code > 999:
      ctx.rejectHandle(handle, ceCGIMalformedHeader)
      return crError
    case ctx.sendResult(handle, 0) # Success
    of pbrDone: discard
    of pbrUnregister: return crError
    handle.parser.status = code
    return crDone
  let k = line.until(':')
  if k.len == line.len:
    # invalid
    ctx.rejectHandle(handle, ceCGIMalformedHeader)
    return crError
  let v = line.substr(k.len + 1).strip()
  if k.equalsIgnoreCase("Status"):
    let code = parseUInt16(v.toOpenArray())
    if v.len > 3 or code.isErr:
      ctx.rejectHandle(handle, ceCGIMalformedHeader)
      return crError
    handle.parser.status = code.get
    case ctx.sendResult(handle, 0) # success
    of pbrDone: discard
    of pbrUnregister: return crError
    return crContinue
  if k.equalsIgnoreCase("Cha-Control"):
    if v.startsWithIgnoreCase("Connected"):
      let originIp = v.substr("Connected ".len)
      case ctx.sendResult(handle, 0, originIp) # success
      of pbrDone: discard
      of pbrUnregister: return crError
      return crContinue
    if v.startsWithIgnoreCase("ConnectionError "):
      var code = ceCGIInvalidChaControl
      var message = str("")
      var i = "ConnectionError ".len
      let ns = v.until(' ', i)
      if ns.len > 0:
        if n := parseInt32(ns.toOpenArray()):
          if n > 0 and n <= int32(ConnectionError.high):
            code = ConnectionError(n)
        else:
          let x = strictParseEnum[ConnectionError](ns).get(ceNone)
          if x > ceNone:
            code = x
      i += ns.len + 1
      if i < v.len:
        message = v.substr(i)
      ctx.rejectHandle(handle, code, message)
      return crError
    if v.startsWithIgnoreCase("ControlDone"):
      case ctx.sendResult(handle, 0) # success
      of pbrDone: discard
      of pbrUnregister: return crError
      return crDone
    ctx.rejectHandle(handle, ceCGIInvalidChaControl)
    return crError
  case ctx.sendResult(handle, 0) # success
  of pbrDone: discard
  of pbrUnregister: return crError
  handle.parser.headers.add((k.asByteString, v.asByteString))
  return crDone

proc handleControlLine(parser: HeaderParser): ControlResult =
  let k = parser.lineBuffer.until(':')
  if k.len == parser.lineBuffer.len:
    # invalid
    return crError
  let valueIdx = parser.lineBuffer.toOpenArray().skipHTTPBlanks(k.len + 1)
  let v = parser.lineBuffer.substr(valueIdx)
  if k.equalsIgnoreCase("Status"):
    let code = parseUInt16(v.toOpenArray()).get(1000)
    if code > 999:
      return crError
    parser.status = code
    return crContinue
  if k.equalsIgnoreCase("Cha-Control"):
    if v.startsWithIgnoreCase("ControlDone"):
      return crDone
    return crError
  parser.headers.add((k.asByteString, v.asByteString))
  return crDone

proc handleLine(parser: HeaderParser) =
  let k = parser.lineBuffer.until(':')
  if k.len < parser.lineBuffer.len:
    let j = parser.lineBuffer.toOpenArray().skipHTTPBlanks(k.len + 1)
    let v = parser.lineBuffer.substr(j)
    parser.headers.add((k.asByteString, v.asByteString))

proc parseHeaders0(ctx: var LoaderContext; handle: InputHandle;
    data: openArray[char]): int =
  let parser = handle.parser
  var i = 0
  while i < data.len:
    let j = data.find('\n', i)
    if j < 0:
      parser.lineBuffer &= data
      return data.len
    parser.lineBuffer &= data.toOpenArray(i, j - 1)
    var k = parser.lineBuffer.high
    while k >= 0 and parser.lineBuffer[k] in HTTPWhitespace:
      dec k
    if k < 0: # empty line
      if parser.state == hpsBeforeLines:
        # body comes immediately, so we haven't had a chance to send result
        # yet.
        case ctx.sendResult(handle, 0)
        of pbrDone: discard
        of pbrUnregister:
          handle.parser = nil
          return -1
      parser.headers.sort()
      let res = ctx.sendStatus(handle, parser.status, parser.headers)
      handle.parser = nil
      return case res
      of pbrDone: j + 1 # +1 to skip \n
      of pbrUnregister: -1
    elif parser.lineBuffer[0] in HTTPWhitespace:
      # invalid
      if parser.state == hpsBeforeLines:
        ctx.rejectHandle(handle, ceCGIMalformedHeader)
        handle.parser = nil
        return -1
    else:
      parser.lineBuffer.setLen(k + 1)
      case parser.state
      of hpsBeforeLines:
        case ctx.handleFirstLine(handle, parser.lineBuffer)
        of crDone: parser.state = hpsControlDone
        of crContinue: parser.state = hpsAfterFirstLine
        of crError:
          handle.parser = nil
          return -1
      of hpsAfterFirstLine:
        case parser.handleControlLine()
        of crDone: parser.state = hpsControlDone
        of crContinue: discard
        of crError:
          parser.headers.sort()
          discard ctx.sendStatus(handle, 500, parser.headers)
          handle.parser = nil
          return -1
      of hpsControlDone:
        parser.handleLine()
      parser.lineBuffer.setLen(0)
    i = j + 1
  return data.len

proc parseHeaders(ctx: var LoaderContext; handle: InputHandle;
    buffer: LoaderBuffer): int =
  if buffer == nil:
    return ctx.parseHeaders0(handle, ['\n'])
  let p = cast[ptr UncheckedArray[char]](addr buffer.page[0])
  return ctx.parseHeaders0(handle, p.toOpenArray(0, buffer.len - 1))

proc finishParse(ctx: var LoaderContext; handle: InputHandle) =
  if handle.cacheRef != nil:
    chaAssert handle.cacheRef.offset == -1
    let ps = newPosixStream(handle.cacheRef.path.toCString(), O_RDONLY, 0)
    if ps != nil:
      var buffer {.noinit.}: array[4096, char]
      var off = 0i64
      while true:
        let n = ps.read(buffer)
        if n <= 0:
          chaAssert n == 0 or errno != EBADF
          break
        let pn = ctx.parseHeaders0(handle, buffer.toOpenArray(0, n - 1))
        if pn < 0:
          break
        off += int64(pn)
        if pn < n:
          handle.parser = nil
          break
      handle.cacheRef.offset = off
      ps.sclose()
    handle.cacheRef = nil
  if handle.parser != nil:
    discard ctx.parseHeaders(handle, nil)

type HandleReadResult = enum
  hrrDone, hrrUnregister, hrrBrokenPipe

# Called whenever there is more data available to read.
proc handleRead(ctx: var LoaderContext; handle: InputHandle;
    unregWrite: var seq[OutputHandle]): HandleReadResult =
  let maxUnregs = unregWrite.len + handle.outputs.len
  while true:
    var buffer = newLoaderBuffer()
    let n = handle.stream.read(buffer.page)
    if n < 0:
      let e = errno
      if e == EAGAIN or e == EWOULDBLOCK or e == EINTR: # retry later
        break
      else: # sender died; stop streaming
        chaAssert e == EPIPE, strerror(e)
        return hrrBrokenPipe
    if n == 0: # EOF
      return hrrUnregister
    buffer.len = n
    var si = 0
    if handle.parser != nil:
      si = ctx.parseHeaders(handle, buffer)
      if si < 0: # died while parsing headers; unregister
        return hrrUnregister
      if si == n: # parsed the entire buffer as headers; skip output handling
        continue
      if si != 0:
        # Some parts of the buffer have been consumed as headers; others
        # must be passed on to the client.
        # We *could* store si as an offset to the buffer, but it would
        # make things much more complex.  Let's just copy it:
        buffer = newLoaderBuffer(buffer.page.toOpenArray(si, buffer.len - 1))
        chaAssert buffer.len > 0
    else:
      handle.bytesSeen += uint64(n)
      #TODO stop reading if Content-Length exceeded
    ctx.pushBuffer(handle, buffer, ignoreSuspension = false, unregWrite)
    if unregWrite.len == maxUnregs:
      # early return: no more outputs to write to
      break
    if n < buffer.cap:
      break
  hrrDone

# stream is a regular file, so we can't select on it.
#
# cachedHandle is used for attaching the output handle to another
# InputHandle when loadFromCache is called while a download is still
# ongoing (and thus some parts of the document are not cached yet).
proc loadStreamRegular(ctx: var LoaderContext;
    handle, cachedHandle: InputHandle) =
  chaAssert handle.parser == nil # parser is only used with CGI
  var unregWrite: seq[OutputHandle] = @[]
  let r = ctx.handleRead(handle, unregWrite)
  for output in unregWrite:
    output.parent = nil
    let i = handle.outputs.find(output)
    if output.registered:
      ctx.unregister(output)
    handle.outputs.del(i)
  if r == hrrBrokenPipe:
    for output in handle.outputs:
      ctx.oclose(output)
      output.parent = nil
  elif cachedHandle != nil:
    if handle.lastBuffer != nil:
      # cachedHandle has a different tail than handle, so output's
      # linked list will eventually break.
      # To fix this, we create a "ghost" buffer whose only purpose is to
      # connect the two chains, by setting it as the tail of both.
      # Note: we know that handle has read cachedHandle.lastBuffer,
      # because handle's input is taken synchronously from cachedHandle.
      let buffer = newLoaderBuffer(1)
      if cachedHandle.lastBuffer != nil:
        # I'm not 100% sure if this can be nil, but better safe than
        # sorry.
        cachedHandle.lastBuffer.next = buffer
      cachedHandle.lastBuffer = buffer
      handle.lastBuffer.next = buffer
    for output in handle.outputs:
      output.parent = cachedHandle
      cachedHandle.outputs.add(output)
  else:
    for output in handle.outputs:
      output.parent = nil
      if output.registered or output.suspended:
        output.istreamAtEnd = true
      else:
        ctx.oclose(output)
  handle.outputs.setLen(0)
  ctx.iclose(handle)

proc findItem(authMap: seq[AuthItem]; origin: Origin): AuthItem =
  for it in authMap:
    if origin.isSameOrigin(it.origin):
      return it
  return nil

proc includeCredentials(config: LoaderClientConfig; request: RawRequest;
    url: URL): bool =
  if request.credentials == cmInclude:
    return true
  if request.credentials != cmSameOrigin:
    return false
  if config.originURL == "": # pager
    return true
  let originURL = parseURL0(config.originURL, url.realm)
  return url.origin.isSameOrigin(originURL.origin)

proc findAuth(client: ClientHandle; ctx: LoaderContext; request: RawRequest;
    url: URL): AuthItem =
  if not request.headers.contains(byteStr("Authorization")) and
      client.config.includeCredentials(request, url):
    if request.urlCredentials and url.includesCredentials():
      #TODO this should be sent only after 401 I guess?
      # (otherwise we should return nil, *not* fallback to authMap)
      return AuthItem(
        origin: url.authOrigin,
        username: percentDecode(url.username),
        password: percentDecode(url.password)
      )
    if client.authMap.len > 0:
      return client.authMap.findItem(url.authOrigin)
  return nil

proc setupEnv(env: var seq[EnvVar]; request: RawRequest; contentLen: int;
    config: LoaderClientConfig) =
  env.add((str("REQUEST_METHOD"), request.httpMethod.toStr()))
  var contentTypeSeen = false
  var contentType = str("")
  var cookieSeen = false
  var refererSeen = false
  var authorizationSeen = false
  var headers = initGrowbuf()
  for it in request.headers:
    headers.addM(Str(it.name), ": ", Str(it.value), "\r\n")
    if not contentTypeSeen and it.name.equalsIgnoreCase("Content-Type"):
      contentType = it.value.toStr()
      contentTypeSeen = true
    elif not cookieSeen and it.name.equalsIgnoreCase("Cookie"):
      env.add((str("HTTP_COOKIE"), it.value.toStr()))
      cookieSeen = true
    elif not refererSeen and it.name.equalsIgnoreCase("Referer"):
      env.add((str("HTTP_REFERER"), it.value.toStr()))
      refererSeen = true
    elif not authorizationSeen and it.name.equalsIgnoreCase("Authorization"):
      let val = it.value.toStr()
      if val.startsWithIgnoreCase("Basic "):
        var val2: Str
        if val2.atob(val.toOpenArray("Basic ".len, val.high)).isOk:
          env.add((str("REMOTE_USER"), val2.until(':')))
      env.add((str("HTTP_AUTHORIZATION"), val))
      authorizationSeen = true
  env.add((str("REQUEST_HEADERS"), headers.toStr()))
  if request.httpMethod == hmPost:
    if request.body.t == rbtMultipart:
      env.add((str("CONTENT_TYPE"), request.body.multipart.getContentType()))
    else:
      env.add((str("CONTENT_TYPE"), move(contentType)))
    env.add((str("CONTENT_LENGTH"), contentLen.toStr()))
  if config.proxy != "":
    env.add((str("ALL_PROXY"), config.proxy))
  if config.insecureSslNoVerify:
    env.add((str("CHA_INSECURE_SSL_NO_VERIFY"), str("1")))
  if config.originIp != "":
    env.add((str("CHA_ORIGIN_ADDR"), config.originIp))

proc writeBody(ctx: var LoaderContext; ostream, istream2: PosixStream;
    body: RequestBody; client: ClientHandle; outputIn: OutputHandle;
    cachedHandle: InputHandle) =
  case body.t
  of rbtString:
    discard ostream.writeLoop(body.s.toOpenArray())
    ostream.sclose()
  of rbtBlob:
    discard ostream.writeLoop(body.blob.toOpenArray())
    ostream.sclose()
  of rbtMultipart:
    discard ostream.write(body.multipart)
    ostream.sclose()
  of rbtOutput:
    ostream.setBlocking(false)
    let output = ctx.tee(outputIn, ostream, client)
    output.suspended = false
    if not output.isEmpty:
      ctx.register(output)
  of rbtCache:
    if ostream != nil:
      let handle = ctx.newInputHandle(ostream, client,
        parseURL0("cache:/dev/null", ctx.jsctx), credentials = false,
        suspended = false)
      handle.stream = istream2
      ostream.setBlocking(false)
      ctx.loadStreamRegular(handle, cachedHandle)
      chaAssert handle.stream == nil
      ctx.close(handle)
  of rbtNone:
    discard

proc setupCmd(ctx: LoaderContext; path: Str; cmd: var Str;
    env: var seq[EnvVar]): ConnectionError =
  var path = path
  env.add((str("REQUEST_URI"), path))
  if path.startsWith("/cgi-bin/"):
    path.delete(0 .. "/cgi-bin/".high)
  elif path.startsWith("/$LIB/"):
    path.delete(0 .. "/$LIB/".high)
  if path.len <= 0:
    return ceInvalidCGIPath
  if path[0] == '/':
    for dir in ctx.config.cgiDir:
      if path.startsWith(dir):
        let basename = path.until('/', dir.len)
        cmd = dir / basename
        if fileExists(cmd):
          env.add((str("SCRIPT_NAME"), path.substr(0, dir.len + basename.len)))
          var pathInfo = path.substr(dir.len + basename.len)
          if pathInfo != "":
            env.add((str("PATH_INFO"), move(pathInfo)))
          return ceNone
  else:
    let basename = path.until('/')
    for dir in ctx.config.cgiDir:
      cmd = dir / basename
      if fileExists(cmd):
        env.add((str("SCRIPT_NAME"), initStrM("/cgi-bin/", basename)))
        var pathInfo = path.substr(basename.len)
        if pathInfo != "":
          env.add((str("PATH_INFO"), move(pathInfo)))
        return ceNone
  ceCGIFileNotFound

proc loadCGIImpl(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; body: var RequestBody; config: LoaderClientConfig;
    cmd: Str; env: var seq[EnvVar]; argv: openArray[Str];
    tocache, canThrottle: bool): ConnectionError =
  if canThrottle:
    # Quick hack to throttle the number of simultaneous ongoing
    # connections.
    # We do not want to throttle non-net paths and requests originating
    # from the pager (i.e. client is privileged); in the former case, we
    # are probably dealing with local requests, and in the latter case, the
    # config may be different than client.config.
    handle.connectionOwner = client
    if client.numConnections >= ctx.config.maxNetConnections:
      let pending = PendingRequest(
        handle: handle,
        body: move(body),
        tocache: tocache,
        argv: @argv,
        cmd: cmd,
        env: move(env)
      )
      if client.pendingTail != nil:
        client.pendingTail.next = pending
      else:
        client.pendingHead = pending
      client.pendingTail = pending
      return ceNone
    inc client.numConnections
  # Pipe the response body as stdout.
  var pipefd: array[2, cint] # child -> parent
  if pipe(pipefd) == -1:
    return ceFailedToSetUpCGI
  let istreamOut = newPosixStream(pipefd[0]) # read by loader
  var ostreamOut = newPosixStream(pipefd[1]) # written by child
  var ostreamOut2: PosixStream = nil
  if tocache:
    # Set stdout to a file, and repurpose the pipe as a dummy to detect when
    # the process ends. outputId is the cache id.
    var tmpf = ctx.getTempFile()
    ostreamOut2 = ostreamOut
    discard unlink(tmpf.toCString())
    # RDWR, otherwise mmap won't work
    ostreamOut = newPosixStream(tmpf.toCString(), O_CREAT or O_RDWR or O_EXCL,
      0o600)
    if ostreamOut == nil:
      return ceCGIFailedToOpenCacheOutput
    let cacheId = handle.output.outputId # welp
    let item = CachedItem(id: cacheId, path: move(tmpf), refc: 1, offset: -1)
    handle.cacheRef = item
    client.cacheMap.add(item)
  # Pipe the request body as stdin for POST.
  var istream: PosixStream = nil # child end (read)
  var ostream: PosixStream = nil # parent end (write)
  var istream2: PosixStream = nil # child end (read) for rbtCache
  var cachedHandle: InputHandle = nil # for rbtCache
  var outputIn: OutputHandle = nil # for rbtOutput
  if body.t == rbtCache:
    var n: int
    (istream, n) = client.openCachedItem(body.cacheId)
    if istream == nil:
      return ceCGICachedBodyNotFound
    cachedHandle = ctx.findCachedHandle(body.cacheId)
    if cachedHandle != nil: # cached item still open, switch to streaming mode
      if client.cacheMap[n].offset == -1:
        return ceCGICachedBodyUnavailable
      istream2 = istream
  elif body.t == rbtOutput:
    outputIn = ctx.findOutput(body.outputId, client)
    if outputIn == nil:
      return ceCGIOutputHandleNotFound
  if body.t notin {rbtNone, rbtCache} or istream2 != nil:
    var pipefdRead: array[2, cint] # parent -> child
    if pipe(pipefdRead) == -1:
      return ceFailedToSetUpCGI
    istream = newPosixStream(pipefdRead[0])
    ostream = newPosixStream(pipefdRead[1])
  var pid: int
  ctx.forkStream.withPacketWriter w:
    w.swrite(istream != nil)
    if istream != nil:
      w.sendFd(istream.fd)
    w.sendFd(ostreamOut.fd)
    w.swrite(ostreamOut2 != nil)
    if ostreamOut2 != nil:
      w.sendFd(ostreamOut2.fd)
    w.swrite(env)
    w.swrite(argv)
    w.swrite(cmd)
  do:
    pid = -1
  if pid != -1:
    ctx.forkStream.withPacketReader r:
      r.assert(r.sread(pid))
    do:
      pid = -1
  if pid == -1:
    if ostream != nil:
      ostream.sclose()
    return ceFailedToSetUpCGI
  handle.parser = HeaderParser()
  handle.stream = istreamOut
  ctx.writeBody(ostream, istream2, body, client, outputIn, cachedHandle)
  ceNone

proc loadCGI(ctx: var LoaderContext; client: ClientHandle; handle: InputHandle;
    body: var RequestBody; config: LoaderClientConfig; cmd: Str;
    env: var seq[EnvVar]; argv: openArray[Str]; tocache, canThrottle: bool) =
  let code = ctx.loadCGIImpl(client, handle, body, config, cmd, env, argv,
    tocache, canThrottle)
  if code == ceNone:
    if handle.stream != nil:
      ctx.addFd(handle)
  else:
    ctx.rejectHandleClose(handle, code)

proc findPassedFd(client: ClientHandle; name: Str): int =
  for i in 0 ..< client.passedFdMap.len:
    if client.passedFdMap[i].name == name:
      return i
  return -1

proc loadStream(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; request: RawRequest) =
  let i = client.findPassedFd(request.url.pathname)
  if i < 0:
    ctx.rejectHandleClose(handle, ceFileNotFound, str("stream not found"))
    return
  case ctx.sendResult(handle, 0)
  of pbrDone: discard
  of pbrUnregister: return
  case ctx.sendStatus(handle, 200, [])
  of pbrDone: discard
  of pbrUnregister: return
  let ps = client.passedFdMap[i].ps
  var stats: Stat
  chaAssert fstat(ps.fd, stats) != -1
  handle.stream = ps
  client.passedFdMap.del(i)
  if S_ISCHR(stats.st_mode) or S_ISREG(stats.st_mode):
    # regular file: e.g. cha <file
    # or character device: e.g. cha </dev/null
    handle.output.stream.setBlocking(false)
    # not loading from cache, so cachedHandle is nil
    ctx.loadStreamRegular(handle, nil)

proc loadFromCache(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; request: RawRequest) =
  let id = parseInt32(request.url.pathname.toOpenArray()).get(-1)
  let startFrom = if request.url.search.len > 0:
    parseInt64(request.url.search.toOpenArray(1, request.url.search.high))
      .get(0)
  else:
    0
  let (ps, n) = client.openCachedItem(id)
  if ps != nil:
    if startFrom != 0:
      discard ps.seek(startFrom)
    handle.stream = ps
    if ps == nil:
      ctx.rejectHandle(handle, ceFileNotInCache)
      client.cacheMap.del(n)
      return
    case ctx.sendConnectedStatus(handle, 200, [])
    of pbrDone:
      handle.output.stream.setBlocking(false)
      let cachedHandle = ctx.findCachedHandle(id)
      ctx.loadStreamRegular(handle, cachedHandle)
    of pbrUnregister:
      client.cacheMap.del(n)
      ctx.close(handle)
  else:
    ctx.rejectHandle(handle, ceURLNotInCache)

proc finishOutputSend(ctx: var LoaderContext; output: OutputHandle) =
  if not output.dead and (output.registered or output.suspended):
    output.istreamAtEnd = true
  else:
    if output.registered:
      ctx.unregister(output)
    ctx.oclose(output)
    output.parent = nil

# Data URL handler.
# Moved back into loader from CGI, because data URLs can get extremely long
# and thus no longer fit into the environment.
proc loadDataSend(ctx: var LoaderContext; handle: InputHandle; s, ct: Str) =
  let code = ctx.sendConnectedStatus(handle, 200, {
    byteStr("Content-Type"): ct.asByteString
  })
  case code
  of pbrDone: discard
  of pbrUnregister:
    ctx.close(handle)
    return
  let output = handle.output
  if s.len == 0:
    ctx.finishOutputSend(output)
    return
  let buffer = newLoaderBuffer(s.toOpenArray())
  var dummy: seq[OutputHandle] = @[]
  ctx.pushBuffer(handle, buffer, ignoreSuspension = false, dummy)
  ctx.finishOutputSend(output)

proc loadData(ctx: var LoaderContext; handle: InputHandle;
    request: RawRequest) =
  let url = request.url
  var ct = url.pathname.until(',')
  if ct.len == url.pathname.len or NonAscii + Controls - {'\t'} in ct:
    ctx.rejectHandle(handle, ceInvalidURL, str("invalid data URL"))
    return
  let sd = ct.len + 1 # data start
  var body = percentDecode(url.pathname, sd)
  body &= percentDecode(url.search)
  if ct.endsWith(";base64"):
    var d: Str
    if d.atob(body.toOpenArray()).isErr:
      ctx.rejectHandle(handle, ceInvalidURL, str("invalid data URL"))
      return
    ct.setLen(ct.len - ";base64".len) # remove base64 indicator
    ctx.loadDataSend(handle, d, ct)
  else:
    ctx.loadDataSend(handle, body, ct)

# Download manager. Based on (you guessed it) w3m.
proc formatSize(size: uint64): Str =
  var buf = initGrowbuf()
  var size = size
  while size > 0:
    let n = size mod 1000
    size = size div 1000
    var ns = initGrowbuf()
    if size != 0:
      ns &= ','
      if n < 100:
        ns &= '0'
      if n < 10:
        ns &= '0'
    ns &= n
    buf.insert(ns.toStr(), 0)
  buf.toStr()

proc formatDuration(secs: int64): Str =
  const MinuteSeconds = 60
  const HourSeconds = MinuteSeconds * 60
  const DaySeconds = HourSeconds * 24
  const WeekSeconds = DaySeconds * 7
  var secs = secs
  var res = initGrowbuf()
  let weeks = secs div WeekSeconds
  secs -= weeks * WeekSeconds
  if weeks != 0:
    res.addM(weeks, " Week")
    if weeks > 1:
      res &= 's'
    res &= ", "
  let days = secs div DaySeconds
  secs -= days * DaySeconds
  if days != 0:
    res.addM(days, " Day")
    if days > 1:
      res &= 's'
    res &= ", "
  let hours = secs div HourSeconds
  secs -= hours * HourSeconds
  let mins = secs div MinuteSeconds
  secs -= mins * MinuteSeconds
  for i, it in [hours, mins, secs]:
    if i > 0:
      res &= ':'
    if it in 0..9:
      res &= '0'
    res &= it
  res.toStr()

proc makeProgress(it: DownloadItem; now: int64): Str =
  var buf = initGrowbufM(it.displayUrl.htmlEscape(), '\n', "  -> ")
  if it.output == nil: # linkify path on completion
    buf.addM("<a href=\"file:", it.escapedPath, "\">", it.escapedPath, "</a>")
  else:
    buf &= it.escapedPath
  buf.addM("\n  <progress value=", it.sent, " max=", it.contentLen,
    "></progress>  \n  ", formatSize(it.sent))
  if it.sent < it.contentLen and
      (it.contentLen < uint64.high or it.output != nil):
    if it.contentLen < uint64.high and it.contentLen > 0:
      buf.addM(" / ", formatSize(it.contentLen), " bytes (",
        it.sent * 100 div it.contentLen, "%)  ")
    else:
      buf &= " bytes loaded  "
    let dur = now - it.startTime
    buf.addM(formatDuration(dur), "  rate ")
    let udur = uint64(max(dur, 1))
    let rate = it.sent div udur
    buf.addM(convertSize(rate), "/sec")
    if it.contentLen < uint64.high:
      let left = it.contentLen - it.sent
      let eta = int64(left div max(rate, 1))
      buf.addM("  eta ", formatDuration(eta))
  else:
    buf &= " bytes loaded"
  buf &= '\n'
  buf.toStr()

type
  DownloadActionType = enum
    datRemove

  DownloadAction = object
    n: int
    t: DownloadActionType

proc parseDownloadActions(ctx: LoaderContext; s: openArray[char]):
    seq[DownloadAction] =
  var items: seq[DownloadAction] = @[]
  for it in s.split('&'):
    let name = it.until('=')
    if name.startsWith("stop"):
      let n = parseIntP(name.substr("stop".len).toOpenArray()).get(-1)
      if n >= 0 and n < ctx.downloadList.len:
        items.add(DownloadAction(n: n, t: datRemove))
  items.sort(proc(a, b: DownloadAction): int = return cmp(a.n, b.n),
    Descending)
  items

proc loadDownloads(ctx: var LoaderContext; handle: InputHandle;
    request: RawRequest) =
  if request.httpMethod == hmPost:
    # OK clicked
    if request.body.t != rbtString:
      ctx.rejectHandle(handle, ceInvalidURL, str("wat"))
      return
    for it in ctx.parseDownloadActions(request.body.s.toOpenArray()):
      let dl = ctx.downloadList[it.n]
      if dl.output != nil:
        ctx.unregWrite.add(dl.output)
      ctx.downloadList.del(it.n)
  var body = initGrowbuf("""
<!DOCTYPE html>
<title>Download List Panel</title>
<style>progress { width: calc(100% - 4ch) } </style>
<body>
<h1 align=center>Download List Panel</h1>
<form method=POST action=about:downloads>
<hr>
<pre>
""")
  let now = getUnixSeconds()
  var refresh = false
  for i, it in ctx.downloadList.mpairs:
    if it.output != nil:
      it.sent = it.output.bytesSent
      if it.output.stream == nil:
        it.output = nil
      refresh = true
    body.addM(it.makeProgress(now),
      "<input type=submit name=stop", i)
    if it.output != nil:
      body &= " value=STOP"
    else:
      body &= " value=OK"
    body &= ">\n\n<hr>"
  if refresh:
    body &= "<meta http-equiv=refresh content=1>" # :P
  body &= """
</pre>
</body>
"""
  ctx.loadDataSend(handle, body.toStr(), str("text/html"))

# Stream for notifying the pager of new cookies set in the loader.
proc loadCookieStream(ctx: var LoaderContext; handle: InputHandle;
    request: RawRequest) =
  if ctx.cookieStream != nil:
    ctx.rejectHandle(handle, ceCookieStreamExists)
    return
  case ctx.sendConnectedStatus(handle, 200, [])
  of pbrDone:
    ctx.cookieStream = handle
  of pbrUnregister:
    ctx.close(handle)

proc loadAbout(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; request: RawRequest) =
  let url = request.url
  if not ctx.isPrivileged(client) and url.pathname != "blank":
    ctx.rejectHandle(handle, ceDisallowedURL)
    return
  if url.pathname == "blank":
    ctx.loadDataSend(handle, str(""), str("text/html"))
  elif url.pathname == "chawan":
    const body = str(staticRead"res/chawan.html")
    ctx.loadDataSend(handle, body, str("text/html"))
  elif url.pathname == "downloads":
    ctx.loadDownloads(handle, request)
  elif url.pathname == "license":
    const body = str(staticRead"res/license.md")
    ctx.loadDataSend(handle, body, str("text/markdown"))
  else:
    ctx.rejectHandle(handle, ceInvalidURL, str("invalid about URL"))

proc loadGetCookie(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle) =
  case ctx.sendConnectedStatus(handle, 200, [])
  of pbrDone: discard
  of pbrUnregister:
    ctx.close(handle)
    return
  let output = handle.output
  let cookieJar = client.config.cookieJar
  if cookieJar != nil:
    let originURL = parseURL0(client.config.originURL, ctx.jsctx)
    let s = cookieJar.serialize(originURL, http = false)
    if s.len > 0:
      let buffer = newLoaderBuffer(s.toOpenArray())
      var dummy: seq[OutputHandle] = @[]
      ctx.pushBuffer(handle, buffer, ignoreSuspension = false, dummy)
  ctx.finishOutputSend(output)

proc loadSetCookie(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; request: RawRequest) =
  case ctx.sendConnectedStatus(handle, 200, [])
  of pbrDone: discard
  of pbrUnregister:
    ctx.close(handle)
    return
  let output = handle.output
  let cookieJar = client.config.cookieJar
  if cookieJar != nil:
    var cookies: seq[ByteString] = @[]
    for it in request.headers:
      if it.name.equalsIgnoreCase("Set-Cookie"):
        cookies.add(it.value)
    let originURL = parseURL0(client.config.originURL, ctx.jsctx)
    cookieJar.setCookie(cookies, originURL, persist = false, http = false)
    if ctx.cookieStream != nil:
      ctx.updateCookies(cookieJar, originURL, output.owner, cookies)
  ctx.finishOutputSend(output)

proc loadXChaCookie(ctx: var LoaderContext; client: ClientHandle;
    handle: InputHandle; request: RawRequest) =
  let url = request.url
  if not ctx.isPrivileged(client) and
      url.pathname != "get-all" and
      url.pathname != "set":
    ctx.rejectHandle(handle, ceDisallowedURL)
    return
  if url.pathname == "get-all":
    ctx.loadGetCookie(client, handle)
  elif url.pathname == "set":
    ctx.loadSetCookie(client, handle, request)
  elif url.pathname == "stream":
    ctx.loadCookieStream(handle, request)
  else:
    ctx.rejectHandle(handle, ceInvalidURL)

proc loadResource(ctx: var LoaderContext; client: ClientHandle;
    config: LoaderClientConfig; request: var RawRequest; handle: InputHandle;
    resource: bool) =
  var typeBuf = initStrM(request.url.scheme, "/",
    request.httpMethod.toStr().toLowerAscii())
  var netPathSeen = false
  var internalSeen = false
  var listSeen = false
  let entry = ctx.browsecap.findResourceMut(ctx.jsctx, typeBuf, request.url,
    netPathSeen, internalSeen, listSeen, resource, request.internal)
  if entry != nil and mfCgioutput in entry.flags:
    var path: Str
    var argv: seq[Str]
    var env: seq[EnvVar]
    let auth = client.findAuth(ctx, request, request.url)
    let res = parseCGICommand(entry.cmd, typeBuf, request.url, path, argv, env)
    if res.isOk:
      var cmd: Str
      let code = ctx.setupCmd(path, cmd, env)
      if code == ceNone:
        let canThrottle = not ctx.isPrivileged(client) and
          request.url.isNetPath()
        let contentLen = request.body.contentLength()
        if auth != nil:
          let buf = initGrowbufM(auth.username, ':', auth.password)
          var buf2 = initGrowbuf("Basic ")
          buf2.addBtoa(buf.toOpenArray())
          request.headers.addIfNotFound(byteStr("Authorization"),
            buf2.toStr().asByteString)
        if mfUrimethodmap in entry.flags: # backwards-compat
          env.add((str("MAPPED_URI_SCHEME"), request.url.scheme))
          if auth != nil:
            let user = percentEncode(auth.username, UserInfoPercentEncodeSet)
            let pass = percentEncode(auth.password, UserInfoPercentEncodeSet)
            env.add((str("MAPPED_URI_USERNAME"), user))
            env.add((str("MAPPED_URI_PASSWORD"), pass))
          env.add((str("MAPPED_URI_HOST"), request.url.hostname))
          env.add((str("MAPPED_URI_PORT"), request.url.port))
          env.add((str("MAPPED_URI_PATH"), request.url.pathname))
          env.add((str("MAPPED_URI_QUERY"), request.url.search.substr(1)))
        env.setupEnv(request, contentLen, config)
        ctx.loadCGI(client, handle, request.body, config, cmd, env, argv,
          request.tocache, canThrottle)
      else:
        ctx.rejectHandleClose(handle, code)
    else:
      ctx.rejectHandleClose(handle, ceInvalidBrowsecapEntry, res.error.toStr())
  elif entry != nil and not resource:
    ctx.rejectHandleClose(handle, ceMailcap, entry.toStr(typeBuf))
  else:
    # handle built-in schemes here, because findResourceMut might have
    # rewritten the URL into one
    case request.url.schemeType
    of stStream:
      ctx.loadStream(client, handle, request)
      if handle.stream != nil:
        ctx.addFd(handle)
    of stCache:
      ctx.loadFromCache(client, handle, request)
      chaAssert handle.stream == nil
    of stData:
      ctx.loadData(handle, request)
    of stAbout:
      ctx.loadAbout(client, handle, request)
    of stXChaCookie:
      if request.internal:
        ctx.loadXChaCookie(client, handle, request)
      else:
        ctx.rejectHandleClose(handle, ceInternalScheme)
    elif netPathSeen:
      ctx.rejectHandleClose(handle, ceNetPathExpected)
    elif internalSeen:
      ctx.rejectHandleClose(handle, ceInternalScheme)
    elif listSeen:
      ctx.rejectHandleClose(handle, ceInvalidMethod)
    else:
      ctx.rejectHandleClose(handle, ceUnknownScheme)

proc setupRequestDefaults(request: var RawRequest; ctx: JSContext;
    config: LoaderClientConfig; credentials: bool) =
  for it in config.defaultHeaders:
    request.headers.addIfNotFound(it.name, it.value)
  if config.cookieJar != nil and credentials:
    let cookie = config.cookieJar.serialize(request.url, http = true)
    if cookie != "":
      request.headers.addIfNotFound(byteStr("Cookie"), cookie.asByteString)
  let originURL = parseURL0(config.originURL, ctx)
  request.headers.setupReferrer(ctx, originURL, request.url,
    request.hasReferrer, config.referrerPolicy)

proc load(ctx: var LoaderContext; request: var RawRequest;
    client: ClientHandle; config: LoaderClientConfig;
    resource: bool): CommandResult =
  var pipev {.noinit.}: array[2, cint]
  var fail = false
  client.withPacketWriterReturnEOF w:
    if pipe(pipev) == 0:
      w.swrite(true)
      w.sendFd(pipev[0])
    else:
      fail = true
      w.swrite(false)
  if not fail:
    let stream = newPosixStream(pipev[1])
    stream.setBlocking(false)
    let originURL = parseURL0(config.originURL, ctx.jsctx)
    let credentials = config.includeCredentials(request, request.url)
    let handle = ctx.newInputHandle(stream, client, request.url, credentials)
    if config.allowSchemes != {SchemeType.low..SchemeType.high} and
        request.url.scheme != originURL.scheme and
        request.url.schemeType notin config.allowSchemes and
        not request.url.scheme.startsWith("img-codec+"):
      ctx.rejectHandle(handle, ceDisallowedURL)
    else:
      request.setupRequestDefaults(ctx.jsctx, config, credentials)
      ctx.loadResource(client, config, request, handle, resource)
  cmdrDone

proc loadCmd(ctx: var LoaderContext; client: ClientHandle; r: var PacketReader):
    CommandResult =
  var request: RawRequest
  r.assert(r.sread(request, ctx.jsctx))
  ctx.load(request, client, client.config, resource = true)

proc loadConfigCmd(ctx: var LoaderContext; client: ClientHandle;
    r: var PacketReader): CommandResult =
  var request: RawRequest
  var config: LoaderClientConfig
  r.assert(r.sread(request, ctx.jsctx))
  r.assert(r.sread(config))
  ctx.load(request, client, config, resource = false)

proc getClientByPid(ctx: LoaderContext; pid: int): ClientHandle =
  let item = ClientMapItem(ctx.clientMap.getOrDefault(pid))
  if item != nil:
    return item.handle
  return nil

proc getCacheFileCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var cacheId: int
  var sourcePid: int
  r.assert(r.sread(cacheId))
  r.assert(r.sread(sourcePid))
  let client = ctx.getClientByPid(sourcePid)
  let n = if client != nil: client.cacheMap.find(cacheId) else: -1
  rclient.withPacketWriterReturnEOF w:
    if n != -1:
      w.swrite(client.cacheMap[n].path)
    else:
      w.swrite(str(""))
  cmdrDone

proc addClientCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var pid: int
  var config: LoaderClientConfig
  r.assert(r.sread(pid))
  r.assert(r.sread(config))
  chaAssert ctx.clientMap.getOrDefault(pid) == nil
  var sv {.noinit.}: array[2, cint]
  var res = cmdrDone
  rclient.withPacketWriter w:
    if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, sv) == 0:
      let stream = newPosixStream(sv[0])
      let client = ClientHandle(stream: stream, pid: pid, config: config)
      ctx.register(client)
      ctx.put(client)
      if ctx.authMap.len > 0:
        let originURL = parseURL0(config.originURL, ctx.jsctx)
        let origin = originURL.authOrigin
        for it in ctx.authMap:
          if it.origin.isSameOrigin(origin):
            client.authMap.add(it)
      w.swrite(true)
      w.sendFd(sv[1])
    else:
      w.swrite(false)
  do:
    res = cmdrEOF
  res

proc removeClientCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var pid: int
  r.assert(r.sread(pid))
  let client = ctx.getClientByPid(pid)
  if client != nil:
    ctx.unregClient.add(client)
  cmdrDone

proc addCacheFileCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var outputId: int
  r.assert(r.sread(outputId))
  let output = ctx.findOutput(outputId, rclient)
  rclient.withPacketWriter w:
    if output == nil:
      w.swrite(-1)
    else:
      w.swrite(ctx.addCacheFile(rclient, output))
  do:
    return cmdrEOF
  cmdrDone

proc redirectToFileCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var outputId: int
  var targetPath: Str
  var displayUrl: Str
  r.assert(r.sread(outputId))
  r.assert(r.sread(targetPath))
  r.assert(r.sread(displayUrl))
  let output = ctx.findOutput(outputId, rclient)
  var success = false
  if output != nil:
    var fileOutput: OutputHandle = nil
    var sent = 0'u64
    success = ctx.redirectToFile(output, targetPath, fileOutput, sent)
    let contentLen = if output.parent != nil:
      output.parent.contentLen
    else:
      uint64.high
    let startTime = if output.parent != nil:
      output.parent.startTime
    else:
      #TODO ???
      0'i64
    ctx.downloadList.add(DownloadItem(
      escapedPath: targetPath.htmlEscape(),
      output: fileOutput,
      displayUrl: displayUrl,
      sent: sent,
      contentLen: contentLen,
      startTime: startTime
    ))
  rclient.withPacketWriter w:
    w.swrite(success)
  do:
    return cmdrEOF
  cmdrDone

proc shareCachedItemCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  # share a cached file with another buffer. this is for newBufferFrom
  # (i.e. view source)
  var sourcePid: int # pid of source client
  var targetPid: int # pid of target client
  var id: int
  r.assert(r.sread(sourcePid))
  r.assert(r.sread(targetPid))
  r.assert(r.sread(id))
  let sourceClient = ctx.getClientByPid(sourcePid)
  let targetClient = ctx.getClientByPid(targetPid)
  let n = if sourceClient != nil and targetClient != nil:
    sourceClient.cacheMap.find(id)
  else:
    -1
  if n != -1:
    let item = sourceClient.cacheMap[n]
    inc item.refc
    targetClient.cacheMap.add(item)
  rclient.withPacketWriter w:
    w.swrite(n != -1)
  do:
    return cmdrEOF
  cmdrDone

proc openCachedItemCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  # open a cached item
  var id: int
  r.assert(r.sread(id))
  let (ps, _) = rclient.openCachedItem(id)
  rclient.withPacketWriter w:
    w.swrite(ps != nil)
    if ps != nil:
      w.sendFd(ps.fd)
  do:
    return cmdrEOF
  cmdrDone

proc passFdCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var id: Str
  r.assert(r.sread(id))
  let fd = r.recvFd().get
  #TODO cloexec?
  rclient.passedFdMap.add((id, newPosixStream(fd)))
  cmdrDone

proc addPipeCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var id: Str
  r.assert(r.sread(id))
  var pipefd {.noinit.}: array[2, cint]
  if pipe(pipefd) == -1:
    rclient.withPacketWriter w:
      w.swrite(false)
    do:
      return cmdrEOF
  else:
    var success = true
    rclient.withPacketWriter w:
      w.swrite(true)
      w.sendFd(pipefd[1])
    do:
      discard close(pipefd[0])
      return cmdrEOF
    discard close(pipefd[1])
    if success:
      let ps = newPosixStream(pipefd[0])
      ps.setCloseOnExec()
      rclient.passedFdMap.add((id, ps))
    else:
      discard close(pipefd[0])
  cmdrDone

proc removeCachedItemCmd(ctx: var LoaderContext; client: ClientHandle;
    r: var PacketReader): CommandResult =
  var id: int
  r.assert(r.sread(id))
  let n = client.cacheMap.find(id)
  if n != -1:
    let item = client.cacheMap[n]
    client.cacheMap.del(n)
    dec item.refc
    if item.refc == 0:
      discard unlink(item.path.toCString())
  cmdrDone

proc teeCmd(ctx: var LoaderContext; rclient: ClientHandle; r: var PacketReader):
    CommandResult =
  var sourceId: int
  var targetPid: int
  r.assert(r.sread(sourceId))
  r.assert(r.sread(targetPid))
  let outputIn = ctx.findOutput(sourceId, rclient)
  let target = ctx.getClientByPid(targetPid)
  var pipev {.noinit.}: array[2, cint]
  var res = cmdrDone
  if target != nil and outputIn != nil and pipe(pipev) == 0:
    let ostream = newPosixStream(pipev[1])
    ostream.setBlocking(false)
    let output = ctx.tee(outputIn, ostream, target)
    rclient.withPacketWriter w:
      w.swrite(output.outputId)
      w.sendFd(pipev[0])
    do:
      res = cmdrEOF
  else:
    rclient.withPacketWriter w:
      w.swrite(-1)
    do:
      res = cmdrEOF
  res

proc addAuthCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var urls: Str
  r.assert(r.sread(urls))
  let url = parseURL0(urls, ctx.jsctx)
  let origin = url.authOrigin
  let item = ctx.authMap.findItem(origin)
  if item != nil:
    # Only replace the old item if the URL sets a password or the old
    # item's username is different.
    # This way, loading a URL with only the username set still lets us
    # load the password which is already associated with said username.
    if url.password != "" or item.username != url.username:
      item.username = percentDecode(url.username)
      item.password = percentDecode(url.password)
  else:
    let item = AuthItem(
      origin: url.authOrigin,
      username: percentDecode(url.username),
      password: percentDecode(url.password)
    )
    ctx.authMap.add(item)
    ctx.pagerClient.authMap.add(item)
  cmdrDone

proc suspendCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var ids: seq[int]
  r.assert(r.sread(ids))
  for id in ids:
    let output = ctx.findOutput(id, rclient)
    if output != nil:
      output.suspended = true
      if output.registered:
        # do not waste cycles trying to push into output
        ctx.unregister(output)
  cmdrDone

proc resumeCmd(ctx: var LoaderContext; rclient: ClientHandle;
    r: var PacketReader): CommandResult =
  var ids: seq[int]
  r.assert(r.sread(ids))
  for id in ids:
    let output = ctx.findOutput(id, rclient)
    if output != nil:
      output.suspended = false
      if not output.isEmpty or output.istreamAtEnd:
        ctx.register(output)
  cmdrDone

const CommandMap = [
  lcAddAuth: addAuthCmd,
  lcAddCacheFile: addCacheFileCmd,
  lcAddClient: addClientCmd,
  lcAddPipe: addPipeCmd,
  lcGetCacheFile: getCacheFileCmd,
  lcLoad: loadCmd,
  lcLoadConfig: loadConfigCmd,
  lcOpenCachedItem: openCachedItemCmd,
  lcPassFd: passFdCmd,
  lcRedirectToFile: redirectToFileCmd,
  lcRemoveCachedItem: removeCachedItemCmd,
  lcRemoveClient: removeClientCmd,
  lcResume: resumeCmd,
  lcShareCachedItem: shareCachedItemCmd,
  lcSuspend: suspendCmd,
  lcTee: teeCmd,
]

const UnprivilegedCommands = {
  lcAddCacheFile, lcAddPipe, lcLoad, lcRemoveCachedItem, lcResume, lcSuspend,
  lcTee
}
const PrivilegedCommands = {LoaderCommand.low .. LoaderCommand.high} -
  UnprivilegedCommands

proc readCommand(ctx: var LoaderContext; rclient: ClientHandle) =
  chaAssert not rclient.stream.isend
  var res = cmdrEOF
  rclient.stream.withPacketReaderFire r:
    var cmd: LoaderCommand
    r.assert(r.sread(cmd))
    if cmd in PrivilegedCommands:
      chaAssert ctx.isPrivileged(rclient)
    res = CommandMap[cmd](ctx, rclient, r)
  case res
  of cmdrDone: discard
  of cmdrEOF: ctx.unregClient.add(rclient)

proc exitLoader(ctx: LoaderContext) =
  for it in ctx.handleMap:
    if it of ClientHandle:
      let client = ClientHandle(it)
      for it in client.cacheMap:
        dec it.refc
        if it.refc <= 0:
          discard unlink(it.path.toCString())
  exitnow(1)

# This is only called when an OutputHandle could not read enough of one (or
# more) buffers, and we asked select to notify us when it will be available.
proc handleWrite(ctx: var LoaderContext; output: OutputHandle;
    unregWrite: var seq[OutputHandle]) =
  while output.currentBuffer != nil:
    let buffer = output.currentBuffer
    let n = output.stream.write(buffer, output.currentBufferIdx)
    if n < 0:
      let e = errno
      if e == EAGAIN or e == EWOULDBLOCK or e == EINTR: # never mind
        break
      else: # receiver died; stop streaming
        chaAssert e == EPIPE, strerror(e)
        unregWrite.add(output)
        break
    output.bytesSent += uint64(n)
    output.currentBufferIdx += n
    if output.currentBufferIdx < buffer.len:
      break
    # swap out buffer
    output.currentBufferIdx = 0
    output.currentBuffer = buffer.next
  if output.isEmpty:
    if output.istreamAtEnd:
      # after EOF, no need to send anything more here
      unregWrite.add(output)
    else:
      # all buffers sent, no need to select on this output again for now
      ctx.unregister(output)

proc finishCycle(ctx: var LoaderContext) =
  # Unregister handles queued for unregistration.
  # It is possible for both unregRead and unregWrite to contain duplicates. To
  # avoid double-close/double-unregister, we set the istream/ostream of
  # unregistered handles to nil.
  for handle in ctx.unregRead:
    if handle.stream != nil:
      ctx.unregister(handle)
      if handle.parser != nil:
        ctx.finishParse(handle)
      ctx.iclose(handle)
      for output in handle.outputs:
        output.istreamAtEnd = true
        if output.isEmpty:
          ctx.unregWrite.add(output)
  for output in ctx.unregWrite:
    if output.stream != nil:
      if output.registered:
        ctx.unregister(output)
      ctx.oclose(output)
      let handle = move(output.parent)
      if handle != nil: # may be nil if from loadStream S_ISREG
        let i = handle.outputs.find(output)
        handle.outputs.del(i)
        if handle.outputs.len == 0 and handle.stream != nil:
          # premature end of all output streams; kill istream too
          ctx.unregister(handle)
          if handle.parser != nil:
            ctx.finishParse(handle)
          ctx.iclose(handle)
  for client in ctx.unregClient:
    if client.stream != nil:
      # Do it in this exact order, or the cleanup procedure will have
      # trouble finding all clients if we got interrupted in this loop.
      ctx.unregister(client)
      let fd = int(client.stream.fd)
      ctx.close(client)
      if fd < ctx.handleMap.len:
        ctx.handleMap[fd] = nil
  ctx.unregRead.setLen(0)
  ctx.unregWrite.setLen(0)
  ctx.unregClient.setLen(0)
  for client in ctx.pendingConnections:
    if client.stream == nil:
      continue
    while client.pendingHead != nil:
      if client.numConnections >= ctx.config.maxNetConnections:
        break
      let pending = move(client.pendingHead)
      client.pendingHead = move(pending.next)
      if client.pendingHead == nil:
        client.pendingTail = nil
      ctx.loadCGI(client, pending.handle, pending.body, client.config,
        pending.cmd, pending.env, pending.argv, pending.tocache,
        canThrottle = true)
  ctx.pendingConnections.setLen(0)

proc loaderLoop(ctx: var LoaderContext) =
  while true:
    ctx.pollData.poll(-1)
    for event in ctx.pollData.events:
      let efd = int(event.fd)
      if (event.revents and POLLIN) != 0:
        let handle = ctx.handleMap[efd]
        if handle of ClientHandle:
          ctx.readCommand(ClientHandle(handle))
        else:
          let handle = InputHandle(handle)
          case ctx.handleRead(handle, ctx.unregWrite)
          of hrrDone: discard
          of hrrUnregister, hrrBrokenPipe: ctx.unregRead.add(handle)
      if (event.revents and POLLOUT) != 0:
        let handle = ctx.handleMap[efd]
        ctx.handleWrite(OutputHandle(handle), ctx.unregWrite)
      if (event.revents and POLLERR) != 0 or (event.revents and POLLHUP) != 0:
        let handle = ctx.handleMap[efd]
        if handle of InputHandle: # istream died
          ctx.unregRead.add(InputHandle(handle))
        elif handle of OutputHandle: # ostream died
          ctx.unregWrite.add(OutputHandle(handle))
        else: # client died
          chaAssert handle of ClientHandle
          ctx.unregClient.add(ClientHandle(handle))
    ctx.finishCycle()
  ctx.exitLoader()

proc runFileLoader*(jsctx: JSContext; config: LoaderConfig;
    stream, forkStream: PosixStream; pagerPid: int;
    pagerConfig: LoaderClientConfig; browsecap: Mailcap) =
  var ctx {.global.}: LoaderContext
  ctx = LoaderContext(
    jsctx: jsctx,
    config: config,
    pid: int(getpid()),
    forkStream: forkStream,
    browsecap: browsecap
  )
  onSignal SIGTERM:
    discard sig
    ctx.exitLoader()
  ctx.pagerClient = ClientHandle(
    pid: pagerPid,
    stream: stream,
    config: pagerConfig
  )
  ctx.register(ctx.pagerClient)
  ctx.put(ctx.pagerClient)
  ctx.loaderLoop()

{.pop.} # raises: []
