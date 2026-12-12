{.push raises: [].}

import std/posix

import config/chapath
import config/config
import config/conftypes
import encoding/charset
import html/catom
import html/env
import html/window
import io/chafile
import io/console
import io/dynstream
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
import local/bufferiface
import local/clientutil
import local/lineedit
import local/pager
import local/select
import local/term
import server/forkserver
import server/loaderiface
import utils/chaos
import utils/cowstr
import utils/opt
import utils/sandbox
import utils/strwidth
import utils/twtstr

const chaVersion {.strdefine.} = "version unset"
const ChaVersionStr0 = "Chawan browser " & chaVersion

const ChaVersionStr = block:
  var s = ChaVersionStr0 & " ("
  when defined(debug):
    s &= "debug"
  else:
    s &= "release"
  s &= ", "
  s &= $SandboxMode
  s &= ", "
  s &= $PollMode
  s & ")\n"

const ChaVersionStrLong = block:
  var s = ChaVersionStr0 & " ("
  when defined(debug):
    s &= "debug"
  else:
    s &= "release"
  s &= ", "
  when SandboxMode == stNone:
    s &= "not sandboxed"
  else:
    s &= "sandboxed by " & $SandboxMode
  s &= ", "
  s &= "poll uses " & $PollMode
  s & ")\n"

proc die2(s: Str) {.noreturn.} =
  # note: for some reason overloading die2 with die crashes Nim 2.2.4
  discard chaStderr.writeLine(initStrM("cha: ", s))
  quit(1)

template die(s: static string) =
  die2(str(s))

proc help(i: int) {.noreturn.} =
  let s = ChaVersionStr & """
Usage: cha [options] [URL(s) or file(s)...]
Options:
    --                         Interpret all following arguments as URLs
    -c, --css <stylesheet>     Pass stylesheet (e.g. -c 'a {color: blue}')
    -d, --dump                 Print page to stdout
    -h, --help                 Print this usage message
    -o, --opt <config>         Pass config options (e.g. -o buffer.images=true)
    -e, --eval <expr>          Evaluate passed JS expression
    -r, --run <file>           Run passed file as ES module
    -v, --version              Print version information
    -C, --config <file>        Override config path
    -I, --input-charset <enc>  Specify document charset
    -M, --monochrome           Set color-mode to 'monochrome'
    -O, --output-charset <enc> Specify display charset
    -T, --type <type>          Specify content mime type
    -V, --visual               Visual startup mode
"""
  if i == 0:
    discard chaStdout.write(s)
  else:
    discard chaStderr.write(s)
  quit(i)

proc version() =
  discard chaStdout.write(ChaVersionStrLong)
  quit(0)

type ParamParseContext = object
  i: int
  next: Str
  configPath: Str
  contentType: Str
  charset: Charset
  visual: bool
  eval: JSValueTraced
  opts: seq[Str]
  stylesheet: Str
  ctx: JSContext
  pages: seq[JSValue]

proc addPage(ppc: var ParamParseContext; s: Str): Opt[void] =
  let val = ppc.ctx.toJS(s)
  if JS_IsException(val.vc):
    return err()
  ppc.pages.add(val)
  ok()

proc addDefaultPages(ppc: var ParamParseContext; config: Config;
    history: var bool): Opt[void] =
  if ppc.visual:
    history = false
    return ppc.addPage(config{"visualHome"})
  if (let httpHome = getEnvEmpty("HTTP_HOME"); httpHome != ""):
    history = false
    return ppc.addPage(httpHome)
  if (let wwwHome = getEnvEmpty("WWW_HOME"); wwwHome != ""):
    history = false
    return ppc.addPage(wwwHome)
  ok()

when defined(nimUseStrictDefs):
  template myProveInit(x: untyped): untyped =
    {.warning[ProveInit]:off.}:
      x
else:
  template myProveInit(x: untyped): untyped =
    x

proc getNext(ppc: var ParamParseContext): Str {.myProveInit.} =
  if ppc.next != "":
    return move(ppc.next)
  inc ppc.i
  if ppc.i < getArgvCount():
    return getArgv(ppc.i)
  help(1)

proc parseConfig(ppc: var ParamParseContext) =
  ppc.configPath = ppc.getNext()
  if ppc.configPath == "":
    die("config override cannot be empty")

proc parseMonochrome(ppc: var ParamParseContext) =
  ppc.opts.add(str("display.color-mode = monochrome"))

proc parseVisual(ppc: var ParamParseContext) =
  ppc.visual = true

proc parseContentType(ppc: var ParamParseContext) =
  ppc.contentType = ppc.getNext()

proc getCharset(ppc: var ParamParseContext): Charset =
  let s = ppc.getNext()
  let charset = getCharset(s)
  if charset == csUnknown:
    die2(initStrM("unknown charset ", s))
  return charset

proc parseInputCharset(ppc: var ParamParseContext) =
  ppc.charset = ppc.getCharset()

proc parseOutputCharset(ppc: var ParamParseContext) =
  ppc.opts.add(initStrM("encoding.display-charset = '",
    ppc.getCharset().toStr(), "'"))

proc parseDump(ppc: var ParamParseContext) =
  ppc.opts.add(str("start.headless = 'dump'"))

proc parseCSS(ppc: var ParamParseContext) =
  ppc.stylesheet &= ppc.getNext()

proc parseOpt(ppc: var ParamParseContext) =
  ppc.opts.add(ppc.getNext())

proc parseRun(ppc: var ParamParseContext) =
  if not JS_IsUninitialized(ppc.eval.vc):
    die("only one -r/-e switch allowed")
  let relativePath = ppc.getNext()
  let res = ChaPath(relativePath).unquote(chaos.getcwd())
  if res.isErr:
    die2(res.error)
  let absolutePath = res.get
  var src: Str
  if chafile.readFile(absolutePath, src).isErr:
    die("failed to read script")
  let obj = ppc.ctx.compileModule(src, absolutePath.toCString())
  if JS_IsException(obj.vc):
    die2(ppc.ctx.getExceptionMsg())
  ppc.eval = trace(obj)
  ppc.opts.add(str("start.headless = true"))

proc parseEval(ppc: var ParamParseContext) =
  if not JS_IsUninitialized(ppc.eval.vc):
    die("only one -r/-e switch allowed")
  let src = ppc.getNext()
  let obj = ppc.ctx.compileModule(src, "<eval>")
  if JS_IsException(obj.vc):
    die2(ppc.ctx.getExceptionMsg())
  ppc.eval = trace(obj)
  ppc.opts.add(str("start.headless = true"))

type ParamKey = enum
  pkUnknown = ""
  pkConfig = "config"
  pkInputCharset = "input-charset"
  pkMonochrome = "monochrome"
  pkOutputCharset = "output-charset"
  pkType = "type"
  pkVisual = "visual"
  pkCss = "css"
  pkDump = "dump"
  pkHelp = "help"
  pkOpt = "opt"
  pkRun = "run"
  pkEval = "eval"
  pkVersion = "version"

proc parseKey(ppc: var ParamParseContext; key: ParamKey) =
  case key
  of pkConfig: ppc.parseConfig()
  of pkInputCharset: ppc.parseInputCharset()
  of pkMonochrome: ppc.parseMonochrome()
  of pkOutputCharset: ppc.parseOutputCharset()
  of pkType: ppc.parseContentType()
  of pkVisual: ppc.parseVisual()
  of pkCss: ppc.parseCSS()
  of pkDump: ppc.parseDump()
  of pkHelp: help(0)
  of pkOpt: ppc.parseOpt()
  of pkRun: ppc.parseRun()
  of pkEval: ppc.parseEval()
  of pkVersion: version()
  else: help(1)

proc parse(ppc: var ParamParseContext): Opt[void] =
  var escapeAll = false
  while ppc.i < getArgvCount():
    let param = getArgv(ppc.i)
    if escapeAll: # after --
      ?ppc.addPage(param)
      inc ppc.i
      continue
    if param.len <= 0:
      inc ppc.i
      continue
    if param[0] == '-':
      if param.len == 1:
        # If param == "-", i.e. it is a single dash, then ignore it.
        # (Some programs use single-dash to read from stdin, but we do that
        # automatically when stdin is not a tty. So ignoring it entirely
        # is probably for the best.)
        inc ppc.i
        continue
      if param[1] != '-':
        for j in 1 ..< param.len:
          const NeedsNextParam = {'C', 'I', 'O', 'T', 'c', 'o', 'r'}
          var hasNext = false
          if j < param.high and param[j] in NeedsNextParam:
            ppc.next = param.substr(j + 1)
            hasNext = true
          let key = case param[j]
          of 'C': pkConfig
          of 'I': pkInputCharset
          of 'M': pkMonochrome
          of 'O': pkOutputCharset
          of 'T': pkType
          of 'V': pkVisual
          of 'c': pkCss
          of 'd': pkDump
          of 'h': pkHelp
          of 'o': pkOpt
          of 'r': pkRun
          of 'e': pkEval
          of 'v': pkVersion
          else: pkUnknown
          ppc.parseKey(key)
          if hasNext:
            ppc.next = str("")
            break
      elif param.len == 2: # --
        escapeAll = true
      else:
        let key = strictParseEnum[ParamKey](param.toOpenArray(2, param.high))
          .get(pkUnknown)
        ppc.parseKey(key)
    else:
      ?ppc.addPage(param)
    inc ppc.i
  ok()

proc initConfig(ppc: ParamParseContext; warnings: var seq[Str];
    ctx: JSContext): Result[Config, Str] =
  var dir, dataDir: Str
  let file = openConfig(dir, dataDir, ppc.configPath, warnings)
  if file.isErr and ppc.configPath.len > 0:
    # The user specified a non-existent config file.
    return err(initStrM("failed to open config file ", ppc.configPath))
  if setEnv("CHA_DIR", dir).isErr or setEnv("CHA_DATA_DIR", dataDir).isErr:
    return err(str("failed to set env vars"))
  let config = newConfig(ctx, dir, dataDir)
  if config == nil:
    return err(ctx.getExceptionMsg())
  let cwd = chaos.getcwd()
  if file.isOk:
    let name = if ppc.configPath.len > 0:
      ppc.configPath.afterLast('/')
    else:
      str("config.toml")
    ?config.parseConfig(config.dir, file.get, warnings, ctx, name)
  for opt in ppc.opts:
    ?config.parseConfig(cwd, opt, warnings, ctx, str("<input>"),
      laxnames = true)
  config{"userStyle"} &= ppc.stylesheet
  isCJKAmbiguous = config{"doubleWidthAmbiguous"}
  ok(config)

const libexecPath {.strdefine.} = "$CHA_BIN_DIR/../libexec/chawan"

proc forkForkServer(loaderSockVec: array[2, cint]; pagerPid: int;
    rt: JSRuntime): ForkServer {.myProveInit.} =
  var sockVec {.noinit.}: array[2, cint] # stdin in forkserver
  var pipeFdErr {.noinit.}: array[2, cint] # stderr in forkserver
  if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, sockVec) != 0:
    die("failed to open fork server i/o socket")
  if pipe(pipeFdErr) == -1:
    die("failed to open fork server error pipe")
  var westream = newPosixStream(pipeFdErr[1])
  let pid = fork()
  if pid == -1:
    die("failed to fork fork the server process")
  elif pid == 0:
    # child process
    discard setpgid(0, 0)
    closeStdin()
    closeStdout()
    westream.moveFd(STDERR_FILENO)
    westream = nil # pacify leak checkers
    discard close(pipeFdErr[0]) # close read
    discard close(sockVec[0])
    discard close(loaderSockVec[0])
    let controlStream = newPosixStream(sockVec[1])
    let loaderStream = newPosixStream(loaderSockVec[1])
    runForkServer(controlStream, loaderStream, pagerPid, rt)
    exitnow(1)
  else:
    discard close(sockVec[1])
    discard close(loaderSockVec[1])
    let stream = newPosixStream(sockVec[0])
    stream.setCloseOnExec()
    let estream = newPosixStream(pipeFdErr[0])
    estream.setCloseOnExec()
    estream.setBlocking(false)
    return ForkServer(
      pid: pid,
      stream: stream,
      estream: estream,
      westream: westream
    )

when defined(embedStartup):
  proc readStartupScriptROM(ctx: JSContext; src: string): JSValue =
    JS_ReadObject(ctx, cast[ptr uint8](unsafeAddr src[0]),
      csize_t(src.len), JS_READ_OBJ_BYTECODE or JS_READ_OBJ_ROM_DATA)

proc setupStartupScript(ctx: JSContext) =
  when defined(embedStartup):
    const src = staticRead".obj/init.jsb"
    let obj = ctx.readStartupScriptROM(src)
  else:
    let path = ChaPath(str("$CHA_LIBEXEC_DIR/init.jsb")).unquoteGet()
    let ps = newPosixStream(path)
    if ps == nil:
      die2(initStrM("failed to read startup bytecode at ", path))
    let src = ps.readAll()
    let obj = JS_ReadObject(ctx, cast[ptr uint8](src.toCString()),
      csize_t(src.len), JS_READ_OBJ_BYTECODE)
  if JS_IsException(obj.vc):
    die2(ctx.getExceptionMsg())
  let ret = ctx.evalFunction(obj)
  if JS_IsException(ret):
    die2(ctx.getExceptionMsg())

jsNamespaceDef(Client): # fake namespace
  proc readFile(ctx: JSContext; path: CStringNZ): JSValue {.jsstfunc.} =
    var s: Str
    if chafile.readFile(path.p, s).isOk:
      return ctx.toJS(s)
    return JS_NULL

  proc writeFile(ctx: JSContext; path: CStringNZ; content: Str;
      mode = cint(0o644)): JSValue {.jsstfunc.} =
    if chafile.writeFile(path.p, content.toOpenArray(), mode).isOk:
      return JS_UNDEFINED
    return JS_ThrowTypeError(ctx, "Could not write to file %s", path.p)

  proc getenv(ctx: JSContext; s: CStringNZ; fallback = JS_NULL.vc): JSValue
      {.jsstfunc.} =
    let env = getEnvCString(s.p)
    if env == nil:
      return JS_DupValue(ctx, fallback)
    return JS_NewString(ctx, env)

  proc setenv(ctx: JSContext; s: CStringNZ; val: JSValueConst): JSValue
      {.jsstfunc.} =
    if JS_IsNull(val):
      unsetEnv(s.p)
    else:
      var vals: CStringNZ
      ?ctx.fromJS(val, vals)
      if setEnv(s.p, vals.p).isErr:
        return JS_ThrowTypeError(ctx, "Failed to set environment variable")
    return JS_UNDEFINED

proc addJSModules(client: Window; ctx: JSContext): JSCode =
  ?ctx.setPropertyFunctionList(ctx.getOpaque().global, ClientDef.staticFuns)
  ?ctx.addUtilModule()
  ?ctx.addLineEditModule()
  ?ctx.addConfigModule()
  ?ctx.addPagerModule()
  ?ctx.addBufferInterfaceModule()
  ctx.addSelectModule()

proc logExceptionPager(ctx: JSContext) =
  # log exception for main process
  let client = ctx.getWindow()
  client.console.writeException(ctx)

proc main2(ctx: JSContext; loaderSockVec: array[2, cint]; pagerPid: int;
    forkserver: ForkServer): int =
  let urandom = newPosixStream("/dev/urandom", O_RDONLY, 0)
  if urandom == nil:
    die("failed to open /dev/urandom")
  urandom.setCloseOnExec()
  var ppc = ParamParseContext(ctx: ctx, i: 1, eval: trace(JS_UNINITIALIZED))
  if ppc.parse().isErr:
    die2(ctx.getExceptionMsg())
  let loaderControl = newPosixStream(loaderSockVec[0])
  loaderControl.setCloseOnExec()
  let loader = newFileLoader(pagerPid, loaderControl)
  let client = newClient(ctx, loader, urandom)
  if client == nil or client.addJSModules(ctx).isErr:
    die2(initStrM("failed to initialize JS: ", ctx.getExceptionMsg()))
  var warnings = newSeq[Str]()
  let cres = ppc.initConfig(warnings, ctx)
  if cres.isErr:
    die2(cres.error)
  let config = cres.get
  if ctx.definePropertyConvert(ctx.getOpaque().global, jstConfig,
      config).isErr:
    die2(ctx.getExceptionMsg())
  var history = true
  let ps = newPosixStream(STDIN_FILENO)
  if ppc.pages.len == 0 and ps.isatty():
    if ppc.addDefaultPages(config, history).isErr:
      die2(ctx.getExceptionMsg())
  if ppc.pages.len == 0 and config{"headless"} != hmTrue:
    if ps.isatty():
      help(1)
  # make sure tmpdir exists
  let tmpdir = config{"tmpdir"}.toCString()
  discard mkdir(tmpdir, 0o700)
  if chown(tmpdir, getuid(), getgid()) != 0:
    die2(initStrM("failed to set ownership of ", config{"tmpdir"}))
  if chmod(tmpdir, 0o700) != 0:
    die2(initStrM("failed to set permissions of ", config{"tmpdir"}))
  let loaderPid = forkserver.loadConfig(config, warnings)
  if loaderPid == -1:
    die("failed to fork loader process")
  onSignal SIGINT:
    discard sig
    if acceptSigint:
      sigintCaught = true
    else:
      discard chaos.signal(SIGINT, chaos.SIG_DFL);
      discard kill(getpid(), SIGINT)
  ctx.setupStartupScript()
  let pager = newPager(config, forkserver, ctx, warnings, move(ppc.eval),
    loader, loaderPid, client.console, addr client.timeouts)
  if pager == nil:
    die("failed to create pager")
  client.settings.attrsp = addr pager.term.attrs
  client.settings.scriptAttrsp = addr pager.term.attrs
  return pager.run(ctx, ppc.pages, ppc.contentType, ppc.charset, history)

proc normalizeModuleName(ctx: JSContext; baseName, name: cstringConst;
    opaque: pointer): cstring {.cdecl.} =
  let moduleName = cstring(name).toStr()
  let res = if cstring(baseName) == "<startup-script>":
    ChaPath(moduleName).unquote(getEnvEmpty("CHA_DIR"))
  else:
    ChaPath(moduleName).unquote(chaos.getcwd())
  if res.isErr:
    JS_ThrowTypeError(ctx, "%s", res.error)
    return nil
  let name = res.get
  var s = cast[cstring](js_malloc(ctx, csize_t(name.len + 1)))
  if s == nil:
    return nil
  chaArrayCopy(s.toOpenArray(0, name.len - 1), name.toOpenArray())
  s[name.len] = '\0'
  return s

proc loadJSModule(ctx: JSContext; moduleName: cstringConst; opaque: pointer):
    JSModuleDef {.cdecl.} =
  #TODO module map
  var source: Str
  if chafile.readFile(cstring(moduleName), source).isOk:
    let funcVal = trace(compileModule(ctx, source, cstring(moduleName)))
    if JS_IsException(funcVal):
      return nil
    if ctx.setImportMeta(funcVal.vc, false) == fjErr:
      return nil
    # it seems QJS treats the return value as a const
    return cast[JSModuleDef](JS_VALUE_GET_PTR(funcVal.vc))
  JS_ThrowTypeError(ctx, "failed to read file %s", moduleName)
  return nil

proc interruptHandler(rt: JSRuntime; opaque: pointer): cint {.cdecl.} =
  let res = cint(term.sigintCaught)
  term.sigintCaught = false
  res

proc main() =
  let rt = newGlobalJSRuntime()
  initCAtomFactory()
  block:
    if setEnv("CHA_BIN_DIR", chaos.getAppFilename().parentDir()).isErr or
        setEnv("CHA_LIBEXEC_DIR", ChaPath(str(libexecPath)).unquoteGet()).isErr:
      die("failed to set env vars")
  var loaderSockVec {.noinit.}: array[2, cint]
  if socketpair(AF_UNIX, SOCK_STREAM, IPPROTO_IP, loaderSockVec) != 0:
    die("failed to set up initial socket pair")
  let pagerPid = int(getpid())
  let forkserver = forkForkServer(loaderSockVec, pagerPid, rt)
  let ctx = rt.newJSContext()
  rt.getOpaque().logExceptionCb = logExceptionPager
  JS_SetModuleLoaderFunc(rt, normalizeModuleName, loadJSModule, nil)
  JS_SetInterruptHandler(rt, interruptHandler, nil)
  let code = main2(ctx, loaderSockVec, pagerPid, forkserver)
  deinitCAtomFactory()
  ctx.logPromises(chaStderr)
  JS_FreeContext(ctx)
  rt.free()
  quit(code)

main()

{.pop.} # raises: []
