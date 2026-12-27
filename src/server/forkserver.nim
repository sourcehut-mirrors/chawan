{.push raises: [].}

import std/posix

import config/config
import config/conftypes
import config/history
import config/mailcap
import encoding/charset
import io/chafile
import io/dynstream
import io/packetreader
import io/packetwriter
import io/poll
import js/fromjs
import js/jsopaque
import js/jsref
import js/quickjs
import local/bufferiface
import server/blob
import server/buffer
import server/headers
import server/loader
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/chaos
import utils/cowstr
import utils/opt
import utils/proctitle
import utils/sandbox
import utils/strwidth
import utils/twtstr

type
  ForkServer* = object
    pid*: Pid
    stream*: PosixStream
    estream*: PosixStream
    westream*: PosixStream

  ForkServerContext = object
    stream: PosixStream
    loaderStream: PosixStream
    pollData: PollData
    linkHintChars: seq[uint32]
    historySize: int32
    schemes: seq[Str]

proc loadConfig*(forkserver: ForkServer; config: Config;
    warnings: var seq[Str]): int =
  forkserver.stream.withPacketWriter w:
    w.swrite(config{"doubleWidthAmbiguous"})
    w.swrite(config{"linkHintChars"})
    w.swrite(LoaderConfig(
      cgiDir: config{"cgiDir"},
      tmpdir: config{"tmpdir"},
      configDir: config.dir,
      dataDir: config.dataDir,
      bookmark: config{"bookmark"},
      maxNetConnections: config{"maxNetConnections"},
    ))
    # client config for pager
    let proxy = config{"proxy"}
    w.swrite(LoaderClientConfig(
      defaultHeaders: config{"defaultHeaders"}.toList(),
      proxy: if proxy != nil: config{"proxy"}.toStr() else: str(""),
      allowSchemes: {SchemeType.low..SchemeType.high}
    ))
    w.swrite(config{"urimethodmap"})
    w.swrite(config{"autoBrowsecap"})
    w.swrite(config{"historySize"})
  do:
    return -1
  var process = -1
  var fswarnings: seq[Str]
  forkserver.stream.withPacketReaderFire r:
    r.assert(r.sread(process))
    r.assert(r.sread(fswarnings))
  warnings.add(fswarnings)
  return process

proc forkBuffer*(forkserver: ForkServer; config: BufferConfig; url: URL;
    attrs: WindowAttributes; ishtml: bool; charsetStack: seq[Charset];
    contentType: Str; history: History):
    tuple[pid: int; cstream: PosixStream] =
  var sv {.noinit.}: array[2, cint]
  if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, sv) != 0:
    return (-1, nil)
  let origin = url.authOrigin
  var fail = false
  forkserver.stream.withPacketWriter w:
    w.swrite(config)
    w.swrite(url.toStr())
    w.swrite(attrs)
    w.swrite(ishtml)
    w.swrite(charsetStack)
    w.swrite(contentType)
    # see cha-css(7) for an explanation
    if history != nil:
      for entry in history.itemsOfOrigin(origin.s):
        w.swrite(false)
        w.swrite(entry.s.until('\t'))
    w.swrite(true)
    w.sendFd(sv[1])
  do:
    fail = true
  var bufferPid = -1
  if not fail:
    forkserver.stream.withPacketReaderFire r:
      r.assert(r.sread(bufferPid))
  if bufferPid == -1:
    discard close(sv[0])
    return (-1, nil)
  return (bufferPid, newPosixStream(sv[0]))

when defined(nimUseStrictDefs):
  template myProveInit(x: untyped): untyped =
    {.warning[ProveInit]:off.}:
      x
else:
  template myProveInit(x: untyped): untyped =
    x

proc forkLoader(ctx: var ForkServerContext; jsctx: JSContext;
    config: LoaderConfig; loaderStream: sink PosixStream; pagerPid: int;
    pagerConfig: LoaderClientConfig; browsecap: Mailcap): (int, PosixStream)
    {.myProveInit.} =
  # loaderStream is a connection between main process <-> loader, but we
  # also need a connection between fork server <-> loader.
  # The naming here is very confusing, sorry about that.
  var sv {.noinit.}: array[2, cint]
  if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, sv) != 0:
    loaderStream.sclose()
    return (-1, nil)
  discard chaStderr.flush()
  let pid = fork()
  if pid == 0:
    # child process
    ctx.stream.sclose()
    discard close(sv[0])
    let forkStream = newPosixStream(sv[1])
    setProcessTitle(str("cha loader"))
    runFileLoader(jsctx, config, loaderStream, forkStream, pagerPid,
      pagerConfig, browsecap)
    exitnow(1)
  else:
    discard close(sv[1])
    loaderStream.sclose()
    return (int(pid), newPosixStream(sv[0]))

proc forkBuffer(ctx: var ForkServerContext; r: var PacketReader;
    jsctx: JSContext): int =
  var config: BufferConfig
  var urls: Str
  var attrs: WindowAttributes
  var ishtml: bool
  var charsetStack: seq[Charset]
  var contentType: Str
  r.assert(r.sread(config))
  r.assert(r.sread(urls))
  r.assert(r.sread(attrs))
  r.assert(r.sread(ishtml))
  r.assert(r.sread(charsetStack))
  r.assert(r.sread(contentType))
  let history = newHistory(ctx.historySize)
  while (var done: bool; r.assert(r.sread(done)); not done):
    var s: Str
    r.assert(r.sread(s))
    history.addRaw(s)
  let fd = r.recvFd().get
  discard chaStderr.flush()
  let pid = fork()
  if pid == 0:
    # child process
    ctx.stream.sclose()
    ctx.loaderStream.sclose()
    let linkHintChars = move(ctx.linkHintChars)
    let schemes = move(ctx.schemes)
    ctx = ForkServerContext() # pacify leak checkers
    block: # url must be freed
      let url = parseURL0(urls, jsctx)
      setBufferProcessTitle(url)
    let pid = int(getpid())
    let pstream = newPosixStream(fd)
    var cacheId: int
    var loaderStream: PosixStream
    var istream: PosixStream
    pstream.withPacketReader r:
      r.assert(r.sread(cacheId))
      loaderStream = newPosixStream(r.recvFd().get)
      istream = newPosixStream(r.recvFd().get)
    do: # EOF in pager; give up
      quit(1)
    discard chaStdout.flush()
    discard dup2(STDERR_FILENO, STDOUT_FILENO) # QJS logs errors to stdout
    setbuf(chaStdout, nil)
    # SIGPIPE remains ignored, because we don't want the buffer to signal
    # just because the pager unregistered it (this can also happen when a
    # buffer is cloned)
    enterBufferSandbox()
    let rt = JS_GetRuntime(jsctx)
    JS_FreeContext(jsctx)
    launchBuffer(rt, config, urls, attrs, ishtml, charsetStack, loaderStream,
      pstream, istream, pid, cacheId, contentType, linkHintChars, schemes,
      history)
  discard close(fd)
  return pid

proc forkCGI(ctx: var ForkServerContext; r: var PacketReader): int {.noinit.} =
  var hasIstream: bool
  r.assert(r.sread(hasIstream))
  let istream = if hasIstream: newPosixStream(r.recvFd().get) else: nil
  let ostream = newPosixStream(r.recvFd().get)
  # hack to detect when the child died
  var hasOstreamOut2: bool
  r.assert(r.sread(hasOstreamOut2))
  let ostreamOut2 = if hasOstreamOut2: newPosixStream(r.recvFd().get) else: nil
  var env: seq[EnvVar]
  var argv: seq[Str]
  var cmd: Str
  r.assert(r.sread(env))
  r.assert(r.sread(argv))
  r.assert(r.sread(cmd))
  let pid = fork()
  if pid == 0: # child
    ctx.stream.sclose()
    ctx.loaderStream.sclose()
    # we leave stderr open, so it can be seen in the browser console
    if istream != nil:
      istream.moveFd(STDIN_FILENO)
    else:
      closeStdin()
    ostream.moveFd(STDOUT_FILENO)
    # reset SIGCHLD to the default handler. this is useful if the child
    # process expects SIGCHLD to be untouched.
    # (e.g. git dies a horrible death with SIGCHLD as SIG_IGN)
    discard chaos.signal(SIGCHLD, chaos.SIG_DFL)
    # let's also reset SIGPIPE, which we ignored on init
    discard chaos.signal(SIGPIPE, chaos.SIG_DFL)
    const ExecErrorMsg = str("Cha-Control: ConnectionError InternalError ")
    env.add((str("SCRIPT_FILENAME"), cmd))
    for it in env:
      if setEnv(it.name, it.value).isErr:
        discard chaStdout.writeM(ExecErrorMsg,
          str(" failed to set env vars\n"))
        exitnow(1)
    var cmd = initGrowbuf(cmd)
    let i = cmd.rfind('/')
    cmd[i] = '\0'
    if chdir(cast[cstring](addr cmd[0])) != 0:
      discard chaStdout.writeM(ExecErrorMsg,
        str(" failed to set working directory\n"))
      exitnow(1)
    cmd[i] = '/'
    var cargv = newSeq[cstring](argv.len + 2)
    cargv[0] = cast[cstring](addr cmd[i + 1])
    for i in 0 ..< argv.len:
      cargv[i + 1] = argv[i].toCString()
    discard execv(cmd.toStr().toCString(), cast[cstringArray](addr cargv[0]))
    let es = strerror(errno).toStr()
    discard chaStdout.writeM(ExecErrorMsg, es.deleteChars({'\n', '\r'}))
    exitnow(1)
  else: # parent or error
    if istream != nil:
      istream.sclose()
    ostream.sclose()
    if ostreamOut2 != nil:
      ostreamOut2.sclose()
    return pid

proc setupForkServerEnv(config: LoaderConfig): Opt[void] =
  ?setEnv("SERVER_SOFTWARE", "Chawan")
  ?setEnv("SERVER_PROTOCOL", "HTTP/1.0")
  ?setEnv("SERVER_NAME", "localhost")
  ?setEnv("SERVER_PORT", "80")
  ?setEnv("REMOTE_HOST", "localhost")
  ?setEnv("REMOTE_ADDR", "127.0.0.1")
  ?setEnv("GATEWAY_INTERFACE", "CGI/1.1")
  ?setEnv("CHA_INSECURE_SSL_NO_VERIFY", "0")
  ?setEnv("CHA_TMP_DIR", config.tmpdir)
  ?setEnv("CHA_DIR", config.configDir)
  ?setEnv("CHA_DATA_DIR", config.dataDir)
  setEnv("CHA_BOOKMARK", config.bookmark)

const DefaultBrowsecap = """
http;			http %h %p %s %?;	cgioutput; resource; netpath
https;			https %h %p %s %?;	cgioutput; resource; netpath
finger/get;		finger %h %p %s;	cgioutput; resource; netpath
gemini;			gemini %h %p %s %?;	cgioutput; resource; netpath
file;			file %s;		cgioutput; resource
ftp/get;		ftp %h %p %s;		cgioutput; resource; netpath
sftp/get;		sftp %h %p %s;		cgioutput; resource; netpath
gopher/get;		gopher %h %p %s %?;	cgioutput; resource; netpath
spartan;		spartan %h %p %s %?;	cgioutput; resource; netpath
man/get;		man -r %s;		cgioutput; resource
man-k/get;		man -k %s;		cgioutput; resource
man-l/get;		man -l %s;		cgioutput; resource
cgi-bin;		%s%?;			cgioutput; resource
img-codec+png;		stbi png %s;		cgioutput; resource; internal
img-codec+jpeg;		stbi jpeg %s;		cgioutput; resource; internal
img-codec+gif;		stbi gif %s;		cgioutput; resource; internal
img-codec+bmp;		stbi bmp %s;		cgioutput; resource; internal
img-codec+x-unknown;	stbi x-unknown %s;	cgioutput; resource; internal
img-codec+webp;		jebp %s;		cgioutput; resource; internal
img-codec+x-sixel;	sixel %s;		cgioutput; resource; internal
img-codec+x-cha-canvas;	canvas %s;		cgioutput; resource; internal
img-codec+svg+xml;	nanosvg %s;		cgioutput; resource; internal
"""

proc getTimezoneOffset(opaque: pointer; time: int64): cint {.cdecl.} =
  0

proc runForkServer*(controlStream, loaderStream: sink PosixStream;
    pagerPid: int; rt: JSRuntime) =
  setProcessTitle(str("cha forkserver"))
  let jsctx = rt.newDummyContext()
  if jsctx == nil:
    quit(2)
  # init JS classes needed in forkserver & loader
  if jsctx.addURLModule().isErr or
      jsctx.addHeadersModule().isErr or
      jsctx.addBlobModule().isErr or
      jsctx.addRequestModule().isErr:
    quit(2)
  JS_SetTimezoneOffsetFunc(rt, getTimezoneOffset)
  var ctx = ForkServerContext(stream: controlStream)
  discard chaos.signal(SIGCHLD, chaos.SIG_IGN)
  discard chaos.signal(SIGPIPE, chaos.SIG_IGN)
  ctx.stream.withPacketReader r:
    var config: LoaderConfig
    var clientConfig: LoaderClientConfig
    var linkHintChars: Str
    var urimethodmapPaths: seq[Str]
    var autoBrowsecapPath: Str
    r.assert(r.sread(isCJKAmbiguous))
    r.assert(r.sread(linkHintChars))
    r.assert(r.sread(config))
    r.assert(r.sread(clientConfig))
    r.assert(r.sread(urimethodmapPaths))
    r.assert(r.sread(autoBrowsecapPath))
    r.assert(r.sread(ctx.historySize))
    ctx.linkHintChars = linkHintChars.toOpenArray().toPoints()
    # for CGI
    if setupForkServerEnv(config).isErr:
      quit(1)
    var warnings: seq[Str]
    var browsecap: Mailcap
    block:
      let res = browsecap.parseMailcap(autoBrowsecapPath, lenient = true)
      if res.isErr:
        warnings.add(res.error)
    for path in urimethodmapPaths:
      if file := chafile.afopen(path, "r"):
        discard browsecap.parseURIMethodMap(file)
    browsecap.parseBuiltin(DefaultBrowsecap)
    for t in browsecap.mainTypes:
      ctx.schemes.add(t)
    # returns a new stream that connects fork server <-> loader and
    # gives away main process <-> loader
    var (pid, loaderStream) = ctx.forkLoader(jsctx, config, loaderStream,
      pagerPid, clientConfig, browsecap)
    ctx.stream.withPacketWriter w:
      w.swrite(pid)
      w.swrite(warnings)
    do:
      pid = -1
    if pid == -1:
      # Notified main process of failure; our job is done.
      quit(1)
    ctx.loaderStream = loaderStream
  do:
    quit(1)
  ctx.pollData.register(ctx.stream.fd, POLLIN)
  ctx.pollData.register(ctx.loaderStream.fd, POLLIN)
  block mainLoop:
    while true:
      ctx.pollData.poll(-1)
      for event in ctx.pollData.events:
        if (event.revents and POLLIN) != 0:
          if event.fd == ctx.stream.fd:
            ctx.stream.withPacketReader r:
              let pid = ctx.forkBuffer(r, jsctx)
              ctx.stream.withPacketWriter w:
                w.swrite(pid)
              do:
                break mainLoop # EOF
            do:
              break mainLoop # EOF
          elif event.fd == ctx.loaderStream.fd:
            ctx.loaderStream.withPacketReader r:
              let pid = ctx.forkCGI(r)
              ctx.loaderStream.withPacketWriter w:
                w.swrite(pid)
              do:
                break mainLoop # EOF
            do:
              break mainLoop # EOF
        if (event.revents and POLLERR) != 0 or (event.revents and POLLHUP) != 0:
          break mainLoop # EOF
  ctx.stream.sclose()
  JS_FreeContext(jsctx)
  # Clean up when the main process crashed.
  discard kill(0, cint(SIGTERM))
  quit(0)

{.pop.} # raises: []
