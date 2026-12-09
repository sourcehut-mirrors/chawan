{.push raises: [].}

import io/chafile
import js/constcharp
import js/fromjs
import js/jsbind
import js/jsopaque
import js/jstypes
import js/jsutils
import js/quickjs
import server/url
import utils/cowstr
import utils/opt
import utils/twtstr

type Console* = ref object
  err*: ChaFile

# Forward declarations
proc flush*(console: Console)

# Forward declaration hacks
# set in html/env
proc getConsole(ctx: JSContext): Console {.importc: "cha_$1".}

proc newConsole*(err: ChaFile): Console =
  return Console(err: err)

proc setStream*(console: Console; file: ChaFile; close: bool) =
  if console.err != nil and close:
    discard console.err.close()
  console.err = file

proc write*(console: Console; s: openArray[char]) =
  discard console.err.write(s)

proc write*(console: Console; s: Str) =
  console.write(s.toOpenArray())

proc write*(console: Console; c: char) =
  console.write([c])

proc log*(console: Console; ss: varargs[Str]) =
  var buf = initGrowbuf()
  for i, s in ss.mypairs:
    buf &= s
    if i != ss.high:
      buf &= ' '
  buf &= '\n'
  console.write(buf.toStr())

proc error*(console: Console; ss: varargs[Str]) =
  console.log(ss)

proc error*(console: Console; s: openArray[char]) =
  console.write(s)
  console.write('\n')

proc consoleWriteCb(opaque: pointer; buf: cstringConst; len: csize_t) {.
    cdecl.} =
  if len > 0 and len <= csize_t(int.high):
    let H = int(len) - 1
    cast[Console](opaque).write(cstring(buf).toOpenArray(0, H))

jsNamespaceDef(console):
  proc log(ctx: JSContext; argv: varargs[JSValueConst]): Opt[void] {.jsstfunc,
      jsstfunc: "debug", jsstfunc: "error", jsstfunc: "info", jsstfunc: "warn",
      jsstfunc: "assert".} =
    let console = ctx.getConsole()
    for i, val in argv:
      if JS_IsString(val):
        var res: Str
        ?ctx.fromJS(val, res)
        console.write(res.toOpenArray())
      elif (var url: URL; ctx.fromJS(val, url).isOk):
        console.write(url.toStr())
      else:
        JS_PrintValue(ctx, consoleWriteCb, cast[pointer](console), val, nil)
      if i != argv.high:
        console.write(' ')
    console.write('\n')
    console.flush()
    ok()

  proc clear() {.jsstfunc.} =
    discard

proc addConsoleModule*(ctx: JSContext): Opt[void] =
  if ctx.getOpaque() == nil:
    return ok()
  let obj = ?ctx.registerNamespace(consoleDef)
  let proto = ?ctx.newObject()
  if JS_SetPrototype(ctx, obj.value, proto.value) < 0:
    return err()
  ok()

proc flush*(console: Console) =
  discard console.err.flush()

proc writeException*(console: Console; ctx: JSContext) =
  console.write(ctx.getExceptionMsg())
  console.flush()

proc logException*(ctx: JSContext) =
  let console = ctx.getConsole()
  console.writeException(ctx)

{.pop.} # raises: []
