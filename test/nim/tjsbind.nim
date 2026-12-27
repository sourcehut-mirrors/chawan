import std/options
import std/os
import std/posix
import std/unittest

import js/fromjs
import js/jsbind
import js/jsnull
import js/jsopaque
import js/jspropenumlist
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import utils/assert
import utils/cowstr
import utils/opt

proc evalConvert(ctx: JSContext; code: Str; file = cstring("<input>");
    flags = JS_EVAL_TYPE_GLOBAL): Result[Str, Str] =
  let val = trace(ctx.eval(code, file, flags))
  var res: Str
  if ctx.fromJS(val.vc, res).isErr:
    # Exception when converting the value.
    return err(ctx.getExceptionMsg())
  # All ok; return the converted object.
  ok(res)

proc free(ctx: JSContext) =
  # also dealloc context opaque
  let rt = JS_GetRuntime(ctx)
  rt.freeContextOpaque(ctx.getOpaque())
  JS_FreeContext(ctx)

proc testHelloWorld() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    const code = str("'Hello from JS!'")
    let val = trace(ctx.eval(code))
    var res: Str
    check ctx.fromJS(val.vc, res).isOk
    check res == "Hello from JS!"
  ctx.free()
  rt.free()

proc testErrorHandling() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  const code = str("abcd")
  let res = ctx.eval(code, "<test>")
  check JS_IsException(res.vc)
  const ex = """
ReferenceError: 'abcd' is not defined
    at <eval> (<test>:1:1)
"""
  check ctx.getExceptionMsg() == ex
  check evalConvert(ctx, code, "<test>").error == ex
  JS_FreeValue(ctx, res)
  ctx.free()
  rt.free()

type
  Planet = JSRef[PlanetObj]

  PlanetObj = object of JSRootObj

  Earth = JSRef[EarthObj]

  EarthObj = object of PlanetObj
    moon: Moon
    name: Str
    population: int64

  Moon = JSRef[MoonObj]

  MoonObj = object of PlanetObj

jsClassDef(Planet):
  discard

jsClassDef(Earth):
  jsextends PlanetDef

  jsget Earth, moon
  jsgetset Earth, name
  jsgetset Earth, population

  proc jsAssert(earth: Earth; pred: bool) {.jsfunc: "assert".} =
    chaAssert pred

jsClassDef(Moon):
  jsextends PlanetDef

template `?`(x: JSCode) =
  chaAssert x == fjOk

proc testRegisterClass() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerClass(PlanetDef)
  ?ctx.registerClass(MoonDef)
  block:
    const code = str("Moon")
    let val = trace(ctx.eval(code))
    var res: Str
    check ctx.fromJS(val.vc, res).isOk
    check res == """
function Moon() {
    [native code]
}"""
  ctx.free()
  rt.free()

proc testGlobalObjects() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    ?ctx.registerClass(PlanetDef)
    ?ctx.registerGlobalClass(EarthDef)
    let earth = ctx.jsNew EarthObj()
    ?ctx.setGlobal(earth)
    const code = str("assert(globalThis instanceof Earth)")
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testInheritance() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerClass(PlanetDef)
  ?ctx.registerGlobalClass(EarthDef)
  ?ctx.registerClass(MoonDef)
  block:
    ?ctx.setGlobal(ctx.jsNew EarthObj())
    const code = str("assert(globalThis instanceof Planet)")
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testGetSet() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    ?ctx.registerClass(PlanetDef)
    ?ctx.registerGlobalClass(EarthDef)
    ?ctx.registerClass(MoonDef)
    let moon = ctx.jsNew MoonObj()
    let earth = ctx.jsNew EarthObj(moon: moon, population: 1, name: str("Earth"))
    ?ctx.setGlobal(earth)
    const code = str("""
globalThis.population = 8e9;
"name: " + globalThis.name + ", moon: " + globalThis.moon;
  """)
    let val = trace(ctx.eval(code))
    var res: Str
    check ctx.fromJS(val.vc, res).isOk
    check res == "name: Earth, moon: [object Moon]"
    check earth.population == int64(8e9)
  ctx.free()
  rt.free()

type
  Window = JSRef[WindowObj]

  WindowObj = object
    console: Console

  Console = JSRef[ConsoleObj]

  ConsoleObj = object
    logged: Str

jsClassDef(Window):
  jsget Window, console

  # aux stuff for tests
  proc jsAssert(window: Window; pred: bool) {.jsfunc: "assert".} =
    chaAssert pred

jsClassDef(Console):
  proc log(console: Console; s: Str) {.jsfunc.} =
    console.logged = s

proc testFunctions() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(ConsoleDef)
  block:
    let window = ctx.jsNew WindowObj(console: ctx.jsNew ConsoleObj())
    ?ctx.setGlobal(window)
    const code = str("""
console.log('Hello, world!')
""")
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    check window.console.logged == "Hello, world!"
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

type
  JSFile = JSRef[JSFileObj]

  JSFileObj = object
    buffer: pointer # some internal buffer handled as managed memory
    path: Str

jsClassNameDef(JSFile, "File"):
  jsget JSFile, path

  proc newJSFile(ctx: JSContext; path: Str): JSFile {.jsctor.} =
    ctx.jsNew JSFileObj(
      path: path,
      buffer: alloc(4096)
    )

  proc name(file: JSFile): Str {.jsfget.} =
    return file.path.substr(file.path.rfind('/') + 1)

  proc setName(file: JSFile; s: Str) {.jsfset: "name".} =
    let i = file.path.rfind('/')
    file.path = initStrM(file.path.substr(0, i), s)

  proc jsExists(path: Str): bool {.jsstfunc: "exists".} =
    return true

  # this will always return the result of the fstat call.
  proc owner(file: JSFile): int {.jsuffget.} =
    let fd = open(file.path.toCString(), O_RDONLY, 0)
    if fd == -1: return -1
    var stats = Stat.default
    if fstat(fd, stats) == -1:
      discard close(fd)
      return -1
    return int(stats.st_uid)

  proc getOwner(file: JSFile): int {.jsuffget.} =
    return file.owner

  var unrefd {.global.} = 0
  proc finalize(rt: JSRuntime; file: JSFile) {.jsfin.} =
    if file.buffer != nil:
      dealloc(file.buffer)
      inc unrefd

proc testConstructors() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(JSFileDef)
  block:
    ?ctx.setGlobal(ctx.jsNew WindowObj())
    const code = str("""
assert(new File('/path/to/file') + '' == '[object File]')
  """)
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testFunctionGetSet() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(JSFileDef)
  block:
    ?ctx.setGlobal(ctx.jsNew WindowObj())
    const code = str("""
const file = new File("/path/to/file");
assert(file.path === "/path/to/file");
assert(file.name === "file"); /* file */
file.name = "new-name";
assert(file.path === "/path/to/new-name");
    """)
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testStaticFunctions() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(JSFileDef)
  block:
    ?ctx.setGlobal(ctx.jsNew WindowObj())
    const code = str("""
assert(File.exists("doc/manual.md"));
    """)
    let val = ctx.eval(code)
    check not JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testUnforgeable() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(JSFileDef)
  block:
    const code = str("""
const file = new File("doc/manual.md");
const oldGetOwner = file.getOwner;
file.getOwner = () => -2; /* doesn't work */
assert(oldGetOwner == file.getOwner);
Object.defineProperty(file, "owner", { value: -2 }); /* throws */
    """)
    let val = ctx.eval(code)
    check JS_IsException(val.vc)
    JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testFinalizers() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  unrefd = 0 # ignore previous unrefs
  ?ctx.registerGlobalClass(WindowDef)
  ?ctx.registerClass(JSFileDef)
  block:
    const code = str("""
/* this doesn't leak. yay :D */
{ const file = new File("doc/manual.md"); }
/* note that I put the above call in a separate scope, so QJS can unref
 * it immediately. in contrast, following file will not be deallocated until
 * the runtime is gone. */
const file = new File("doc/manual.md");
    """)
    JS_FreeValue(ctx, ctx.eval(code))
    check unrefd == 1 # first file is already deallocated
  ctx.free()
  check unrefd == 1 # the second file is still available
  rt.free()
  check unrefd == 2 # runtime is freed, so the second file gets deallocated too

type TestEnum = enum
  teA = "a", teB = "b", teC = "c"

type TestEnum2 = enum
  te2C = "c", te2B = "b", te2A = "a"

proc testEnums() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    let val = trace(ctx.toJS(teB))
    var e: TestEnum
    check ctx.fromJS(val.vc, e).isOk
    check e == teB
  block:
    var e2: TestEnum2
    let val2 = trace(ctx.toJS(te2A))
    check ctx.fromJS(val2.vc, e2).isOk
    check e2 == te2A
  block:
    let val3 = trace(ctx.toJS("b\0c"))
    var e: TestEnum
    check ctx.fromJS(val3.vc, e).isErr
  ctx.free()
  rt.free()

type
  TestDict0 = object of JSDict
    a {.jsdefault: true.}: bool
    b: int
    c {.jsdefault.}: TestEnum
    d: TestDict1
    e {.jsdefault.}: int32
    f {.jsdefault.}: JSObjectNil

  TestDict1 = object of JSDict
    a: JSValueTraced

  TestDict2 = object of JSDict
    a {.jsdefault: trace(JS_UNDEFINED).}: JSValueTraced
    b {.jsdefault: 2.}: int
    c {.jsdefault.}: Str

  TestDict3 = object of TestDict2

proc default(e: typedesc[TestEnum]): TestEnum =
  return teB

proc testJSDictUndefined() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    var res: TestDict0
    chaAssert ctx.fromJS(JS_UNDEFINED.vc, res).isErr
  block:
    var res: TestDict2
    chaAssert ctx.fromJS(JS_UNDEFINED.vc, res).isOk, ctx.getExceptionMsg()
  block:
    var res: TestDict3
    chaAssert ctx.fromJS(JS_UNDEFINED.vc, res).isOk, ctx.getExceptionMsg()
    check res.b == 2
  ctx.free()
  rt.free()

proc subroutine(ctx: JSContext; val: JSValueConst) =
  var res: TestDict0
  chaAssert ctx.fromJS(val, res).isOk, ctx.getExceptionMsg()
  discard ctx.eval(str("delete val.f"), "<input>")
  check res.a
  check res.b == 1
  check res.c == teB
  check res.e == 0
  check JS_IsNull(res.d.a)
  check ctx.defineProperty(JSObject(res.f), "x", JS_NewInt32(ctx, 9)) == fjOk

proc testJSDictTransitive() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  const code = str("""
const val = {
  b: 1,
  d: { a: null },
  f: { x: 1 }
}
val""")
  let val = ctx.eval(code, "<input>")
  ctx.subroutine(val.vc)
  JS_FreeValue(ctx, val)
  ctx.free()
  rt.free()

proc testJSPropEnumList() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    var list = newJSPropertyEnumListIndices(ctx, 3)
    list.add(str("hi"))
    check list.len == 4
    JS_FreePropertyEnum(ctx, list.buffer, list.len)
  ctx.free()
  rt.free()

proc testSeq() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  var test = @[1, 2, 3, 4]
  block:
    let jsTest = trace(ctx.toJS(test))
    var test2: seq[int]
    check ctx.fromJS(jsTest.vc, test2).isOk
    check test2 == test
  ctx.free()
  rt.free()

proc testTuple() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  block:
    var test = (2, str("hi"))
    let jsTest = trace(ctx.toJS(test))
    var test2: tuple[n: int; s: Str]
    check ctx.fromJS(jsTest.vc, test2).isOk
    check test2 == test
  ctx.free()
  rt.free()

type
  X = JSRef[XObj]

  XObj = object

jsClassDef(X):
  proc foo(x: X; s: sink Str) {.jsfunc.} =
    discard

  proc bar(x: X; s: sink(Str)) {.jsfunc.} =
    discard

proc testSink() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerClass(XDef)
  ctx.free()
  rt.free()

type
  CursorTestRef = ref object
    n: int

  CursorTest = JSRef[CursorTestObj]

  CursorTestObj = object
    x {.cursor.}: CursorTestRef

jsClassDef(CursorTest):
  discard

proc testCursor() =
  let rt = newGlobalJSRuntime()
  let ctx = rt.newJSContext()
  ?ctx.registerClass(CursorTestDef)
  block:
    let x = CursorTestRef(n: 1)
    block:
      let obj = ctx.jsNew CursorTestObj()
      obj.x = x
    let y = CursorTestRef(n: 2)
    check x.n == 1
    check y.n == 2
  ctx.free()
  rt.free()

proc testContextOOM() {.used.} =
  # takes up lots of memory so you have to run it manually...
  let rt = JS_NewRuntime()
  JS_SetGCThreshold(rt, csize_t.high)
  var ctxs: seq[JSContext]
  for i in 0 ..< 65534:
    let ctx = JS_NewContext(rt)
    chaAssert ctx != nil
    ctxs.add(ctx)
  chaAssert JS_NewContext(rt) == nil
  JS_FreeContext(ctxs[0])
  JS_RunGC(rt)
  ctxs[0] = JS_NewContext(rt)
  chaAssert ctxs[0] != nil
  for ctx in ctxs:
    JS_FreeContext(ctx)
  JS_FreeRuntime(rt)

proc main() =
  testHelloWorld()
  testErrorHandling()
  testRegisterClass()
  testGlobalObjects()
  testInheritance()
  testGetSet()
  testFunctions()
  testConstructors()
  testFunctionGetSet()
  testStaticFunctions()
  testUnforgeable()
  testFinalizers()
  testEnums()
  testJSDictUndefined()
  testJSDictTransitive()
  testJSPropEnumList()
  testSeq()
  testTuple()
  testSink()
  testCursor()
  # testContextOOM()

main()
