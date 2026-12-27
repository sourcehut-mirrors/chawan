{.push raises: [].}

import std/posix

import config/mimetypes
import encoding/charset
import encoding/decoder
import html/catom
import html/domexception
import html/event
import io/dynstream
import io/packetreader
import io/packetwriter
import js/constcharp
import js/fromjs
import js/jsbind
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import utils/assert
import utils/chaos
import utils/cowstr
import utils/opt
import utils/twtstr

type
  DeallocFun = proc(opaque, p: pointer) {.nimcall, raises: [].}

  BlobObj = object of JSRootObj
    size*: int
    contentType*: Str
    buffer*: pointer
    opaque*: pointer
    deallocFun*: DeallocFun

  Blob* = JSRef[BlobObj]

  WebFileObj = object of BlobObj
    webkitRelativePath: Str
    name*: Str
    lastModified*: int64
    fd*: cint

  WebFile* = JSRef[WebFileObj]

  FileListObj* = object
    files: seq[WebFile]

  FileList* = JSRef[FileListObj]

  EndingType = enum
    etTransparent = "transparent"
    etNative = "native"

  FileReaderState = enum
    frsEmpty = (0u16, "EMPTY")
    frsLoading = (1u16, "LOADING")
    frsDone = (2u16, "DONE")

  PackageType = enum
    ptDataURL, ptText, ptArrayBuffer, ptBinaryString

  FileReaderObj = object of EventTargetObj
    error: JSObject # may be nil
    result: JSValueTraced # may be null
    blob: Blob # set when a job is running
    abort: AbortController # ditto
    readyState: FileReaderState
    packageType: PackageType

  FileReader = JSRef[FileReaderObj]

# Forward declarations
proc deallocBlob*(opaque, p: pointer)
proc getClassID(t: typedesc[Blob]): JSClassID
proc getClassID*(t: typedesc[WebFile]): JSClassID
proc getClassID(t: typedesc[FileList]): JSClassID
proc getClassID(t: typedesc[FileReader]): JSClassID

# Iterators
iterator items*(this: FileList): lent WebFile =
  for it in this.files:
    yield it

# Blob
template asBlob*[T: BlobObj](x: JSRef[T]): Blob =
  Blob(x)

proc swrite*(w: var PacketWriter; blob: Blob) =
  w.swrite(blob of WebFile)
  if blob of WebFile:
    let file = WebFile(blob)
    let fd = dup(file.fd)
    w.swrite(fd != -1)
    if fd != -1:
      w.sendFd(fd)
    w.swrite(file.name)
  w.swrite(blob.contentType)
  w.swrite(blob.size)
  if blob.size > 0:
    w.writeData(blob.buffer, blob.size)

proc sread*(r: var PacketReader; blob: var Blob; ctx: JSContext): PacketCode =
  var isWebFile: bool
  ?r.sread(isWebFile)
  blob = if isWebFile:
    (ctx.jsNew WebFileObj()).asBlob
  else:
    ctx.jsNew BlobObj()
  #TODO handle OOM (but really this shouldn't exist at all)
  chaAssert blob != nil
  if isWebFile:
    let file = WebFile(blob)
    var hasFd: bool
    ?r.sread(hasFd)
    if hasFd:
      file.fd = ?r.recvFd()
    else:
      file.fd = -1
    ?r.sread(file.name)
  ?r.sread(blob.contentType)
  ?r.sread(blob.size)
  if blob.size > 0:
    let buffer = alloc(blob.size)
    ?r.readData(buffer, blob.size)
    blob.buffer = buffer
    blob.deallocFun = deallocBlob
  ok()

type
  BlobPropertyBag = object of JSDict
    `type` {.jsdefault.}: DOMString
    endings {.jsdefault.}: EndingType

  BlobPartType = enum
    bptString, bptBlob, bptBufferSource

  BlobPart = ref object
    case t: BlobPartType
    of bptString:
      s: Str
    of bptBlob:
      blob: Blob
    of bptBufferSource:
      abuf: BufferSource

proc getBase(ctx: JSContext; part: BlobPart; p: var pointer): int =
  case part.t
  of bptString:
    p = cast[pointer](part.s.toCStringConst())
    return part.s.len
  of bptBlob:
    p = part.blob.buffer
    return part.blob.size
  of bptBufferSource:
    let view = ctx.getUnsafeView(part.abuf)
    p = view.base
    return view.len

proc fromJS(ctx: JSContext; val: JSValueConst; res: var BlobPart):
    JSCode =
  var blob: Blob
  var abuf: BufferSource
  if ctx.fromJS(val, blob).isOk:
    #TODO this doesn't work for File
    res = BlobPart(t: bptBlob, blob: blob)
  elif ctx.fromJS(val, abuf).isOk:
    res = BlobPart(t: bptBufferSource, abuf: abuf)
  else:
    res = BlobPart(t: bptString)
    ?ctx.fromJS(val, res.s)
  fjOk

proc init(ctx: JSContext; blob: Blob; parts: seq[BlobPart];
    blobType: DOMString): Opt[void] =
  var len = 0
  for part in parts:
    var p: pointer
    let n = ctx.getBase(part, p)
    if n < 0:
      return err()
    len += n
  blob.buffer = alloc(len)
  blob.deallocFun = deallocBlob
  let buffer = cast[ptr UncheckedArray[uint8]](blob.buffer)
  var i = 0
  for part in parts:
    var p: pointer
    let n = ctx.getBase(part, p)
    if n < 0:
      return err()
    chaAssert i + n <= len
    copyMem(addr buffer[i], p, n)
    i += n
  blob.size = len
  if AllChars - {char(0x20)..char(0x7E)} notin blobType.asStr:
    blob.contentType = blobType.asStr.toLowerAscii()
  ok()

proc init(ctx: JSContext; blob: Blob; parts: seq[BlobPart];
    blobType: DOMString; endings: EndingType): Opt[void] =
  if endings == etNative:
    for part in parts:
      if part.t == bptString:
        part.s = part.s.normalizeLF()
  ctx.init(blob, parts, blobType)

proc newBlob*(ctx: JSContext; buffer: pointer; size: int; contentType: Str;
    deallocFun: DeallocFun; opaque: pointer = nil): Blob =
  ctx.jsNew BlobObj(
    buffer: buffer,
    size: size,
    contentType: contentType,
    deallocFun: deallocFun,
    opaque: opaque
  )

proc deallocBlob*(opaque, p: pointer) =
  if p != nil:
    dealloc(p)

proc getSize*(this: Blob): int =
  if this of WebFile:
    let file = WebFile(this)
    if file.fd != -1:
      var statbuf: Stat
      if fstat(file.fd, statbuf) < 0:
        return 0
      return int(statbuf.st_size)
  return this.size

template toOpenArray*(blob: Blob): openArray[char] =
  let p = cast[ptr UncheckedArray[char]](blob[].buffer)
  if p != nil:
    p.toOpenArray(0, blob[].size - 1)
  else:
    p.toOpenArray(0, -1)

jsClassDef(Blob):
  jsget Blob, size
  jsget Blob, contentType, "type"

  proc newBlob(ctx: JSContext; blobParts: seq[BlobPart] = @[];
      options = BlobPropertyBag()): Opt[Blob] {.jsctor.} =
    let blob = ctx.jsNew BlobObj()
    if blob != nil:
      ?ctx.init(blob, blobParts, options.`type`, options.endings)
    ok(blob)

  proc finalize(rt: JSRuntime; blob: Blob) {.jsfin.} =
    if blob.deallocFun != nil:
      blob[].deallocFun(blob.opaque, blob.buffer)
      blob.buffer = nil

# File
proc newWebFile*(ctx: JSContext; name: Str; fd: cint): WebFile =
  ctx.jsNew WebFileObj(
    name: name,
    fd: fd,
    contentType: guessDefaultContentType(name)
  )

type FilePropertyBag = object of BlobPropertyBag
  lastModified {.jsdefault: getUnixMillis().}: int64

jsClassPublicNameDef(WebFile, "File"):
  jsextends BlobDef

  jsget WebFile, webkitRelativePath
  jsget WebFile, name
  jsget WebFile, lastModified

  proc finalize(rt: JSRuntime; file: WebFile) {.jsfin.} =
    if file.fd != -1:
      discard close(file.fd)

  proc newWebFile(ctx: JSContext; fileBits: seq[BlobPart]; fileName: sink Str;
      options = FilePropertyBag(lastModified: getUnixMillis())): Opt[WebFile]
      {.jsctor.} =
    let file = ctx.jsNew WebFileObj(
      name: fileName,
      fd: -1,
      lastModified: options.lastModified
    )
    if file != nil:
      ?ctx.init(cast[Blob](file), fileBits, options.`type`, options.endings)
    ok(file)

  proc size*(this: WebFile): int {.jsfget.} =
    return cast[Blob](this).getSize()

#TODO lastModified

# FileList
proc newFileList*(ctx: JSContext): FileList =
  ctx.jsNew FileListObj()

proc getName*(this: FileList): Str =
  var res = initGrowbuf()
  for i, file in this.files.mypairs:
    if i != 0:
      res &= ','
    res &= file.name
  res.toStr()

proc add*(this: FileList; file: WebFile) =
  this.files.add(file)

proc clear*(this: FileList) =
  this.files.setLen(0)

jsClassDef(FileList):
  classDef.iterable = jitValue

  proc mark(rt: JSRuntime; this: FileList; markFunc: JS_MarkFunc) {.jsmark.} =
    for file in this.files:
      rt.markObj(file, markFunc)

  proc length(this: FileList): uint32 {.jsfget.} =
    uint32(this.files.len)

  proc item(this: FileList; u: uint32): WebFile {.jsfunc.} =
    if int64(u) < int64(this.files.len):
      return this.files[int(u)]
    return WebFile(nil)

  proc getter(ctx: JSContext; this: FileList; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    return case ctx.fromIdx(atom, u)
    of fiIdx: ctx.toJS(this.item(u)).uninitIfNull()
    of fiStr: JS_UNINITIALIZED

# FileReader
#TODO definitely not compliant, but I guess it's fine for now
proc package(ctx: JSContext; s: openArray[char]; contentType: Str;
    packageType: PackageType; encoding: StrNil): JSValueTraced =
  case packageType
  of ptDataURL:
    var res = initGrowbufM("data:", contentType, ";base64,")
    res.addBtoa(s.toOpenArrayByte(0, s.high))
    return trace(ctx.toJS(res))
  of ptArrayBuffer:
    return trace(ctx.newArrayBuffer(s))
  of ptText:
    var charset = csUnknown
    if encoding != nil:
      charset = getCharset(encoding.asStr)
    if charset == csUnknown:
      charset = getCharset(contentType.getContentTypeAttr("charset"))
    if charset == csUnknown:
      charset = csUtf8
    return trace(ctx.toJS(s.decodeAll(charset)))
  of ptBinaryString:
    if s.len == 0:
      return trace(ctx.toJS(""))
    let res = JS_NewNarrowStringLen(ctx, cast[cstringConst](unsafeAddr s[0]),
      csize_t(s.len))
    return trace(res)

type
  FileReaderEnv {.final.} = ref object of JSTaskEnv
    this: FileReader
    encoding: StrNil
    len: int64

  ProgressEnv {.final.} = ref object of JSTaskEnv
    this: EventTarget
    name: StaticAtom
    loaded: int64
    length: int64

proc progressEventTask(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = ProgressEnv(env)
  ctx.fireProgressEvent(env.this, env.name, env.loaded, env.length)
  ok()

proc fulfillReadTask(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = FileReaderEnv(env)
  let this = env.this
  if this.abort != nil and this.abort.signal.aborted:
    return ok()
  this.readyState = frsDone
  if this.blob of WebFile:
    let fd = WebFile(this.blob).fd
    let ps = newPosixStream(fd)
    let res = ps.readAll()
    discard ps.seek(0)
    this.result = ?ctx.package(res.toOpenArray(), this.blob.contentType,
      this.packageType, env.encoding)
  else:
    this.result = ?ctx.package(this.blob.toOpenArray(), this.blob.contentType,
      this.packageType, env.encoding)
  let len = env.len
  ctx.fireProgressEvent(this.asEventTarget, satLoad, int64(len), int64(len))
  if this.abort != nil and this.abort.signal.aborted:
    return ok()
  if this.readyState == frsDone:
    ctx.fireProgressEvent(this.asEventTarget, satLoadend, int64(len),
      int64(len))
  ok()

proc startReadTask(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = FileReaderEnv(env)
  if env.this.abort != nil and env.this.abort.signal.aborted:
    return ok()
  let len = env.this.blob.getSize()
  ?ctx.queueTask(jtsFileReader, progressEventTask, ProgressEnv(
    this: env.this.asEventTarget,
    name: satLoadstart,
    loaded: 0,
    length: len
  ))
  env.len = len
  ctx.queueTask(jtsFileReader, fulfillReadTask, env)

proc filterFileReaderTask(source: JSTaskSource; env: JSTaskEnv;
    opaque: RootRef): bool =
  source == jtsFileReader

jsClassDef(FileReader):
  jsextends EventTargetDef

  jsget FileReader, result
  jsget FileReader, error

  proc newFileReader(ctx: JSContext): FileReader {.jsctor.} =
    ctx.jsNew FileReaderObj()

  proc read(ctx: JSContext; this: FileReader; packageType: PackageType;
      blob: Blob; jsEncoding = JS_UNDEFINED.vc): JSValue {.
      jsmfunc("readAsArrayBuffer", ptArrayBuffer),
      jsmfunc("readAsBinaryString", ptBinaryString),
      jsmfunc("readAsText", ptText), jsmfunc("readAsDataURL", ptDataURL).} =
    var encoding = str(nil)
    if packageType == ptText and not JS_IsUndefined(jsEncoding):
      var ds: DOMString
      ?ctx.fromJS(jsEncoding, ds)
      encoding = ds.asStr.toStrNil()
    if this.readyState == frsLoading:
      return JS_ThrowDOMException(ctx, "InvalidStateError",
        "a file is already being loaded")
    this.readyState = frsLoading
    this.result = trace(JS_NULL)
    this.error = JSObject(nil)
    this.blob = blob
    this.abort = ctx.newAbortController()
    this.packageType = packageType
    ?ctx.queueTask(jtsFileReader, startReadTask, FileReaderEnv(
      this: this,
      encoding: encoding
    ))
    return JS_UNDEFINED

  proc abort(ctx: JSContext; this: FileReader): Opt[void] {.jsfunc.} =
    this.result = trace(JS_NULL)
    if this.readyState == frsLoading:
      this.readyState = frsDone
      if this.abort != nil:
        discard ?trace(ctx.abort(this.abort))
        this.readyState = frsDone
      JS_GetRuntime(ctx).filterTasks(filterFileReaderTask, nil)
      ctx.fireProgressEvent(this.asEventTarget, satAbort, 0, 0)
      if this.readyState != frsLoading:
        ctx.fireProgressEvent(this.asEventTarget, satLoadend, 0, 0)
    ok()

  proc readyState(this: FileReader): uint16 {.jsfget.} =
    uint16(this.readyState)

  proc addFileReaderEvents(ctx: JSContext): Opt[void] =
    ctx.addEventGetSet(classDef.id, satLoadstart, satProgress, satLoad,
      satAbort, satError, satLoadend)

proc addBlobModule*(ctx: JSContext): JSCode =
  # only init the classes used in loader here
  # (TODO: ideally blob/webfile would refer to a backing object in loader,
  # then we wouldn't have to init them there at all)
  ?ctx.registerClass(BlobDef)
  ctx.registerClass(WebFileDef)

proc addFileReaderModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(FileReaderDef)
  ?ctx.defineConsts(FileReaderDef.id, FileReaderState)
  ?ctx.registerClass(FileListDef)
  ctx.addFileReaderEvents()

{.pop.} # raises: []
