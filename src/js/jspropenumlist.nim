{.push raises: [].}

import js/quickjs
import utils/cowstr

type
  JSPropertyEnumArray* = ptr UncheckedArray[JSPropertyEnum]

  JSPropertyEnumList* = object
    buffer*: JSPropertyEnumArray
    size: uint32
    len*: uint32
    ctx*: JSContext

proc newJSPropertyEnumList*(ctx: JSContext; size: uint32): JSPropertyEnumList =
  let p = if size != 0:
    js_malloc(ctx, csize_t(sizeof(JSPropertyEnum)) * csize_t(size))
  else:
    nil
  return JSPropertyEnumList(
    ctx: ctx,
    buffer: cast[JSPropertyEnumArray](p),
    size: size
  )

proc fail(this: var JSPropertyEnumList) =
  for u in 0 ..< this.len:
    `=destroy`(this.buffer[u])
  js_free(this.ctx, this.buffer)
  this.buffer = nil
  this.size = 0
  this.len = 0
  this.ctx = nil

proc add(this: var JSPropertyEnumList; atom: sink JSAtom) =
  if this.ctx != nil:
    let i = this.len
    inc this.len
    if this.size < this.len:
      if this.size == 0:
        this.size = 1
      this.size *= 2
      let p = js_realloc(this.ctx, this.buffer,
        csize_t(sizeof(JSPropertyEnum)) * csize_t(this.size))
      if p != nil:
        this.buffer = cast[JSPropertyEnumArray](p)
        if this.size >= uint32.high div uint32(sizeof(JSPropertyEnum)) div 2:
          JS_ThrowOutOfMemory(this.ctx)
          this.fail()
      else:
        this.fail()
    if this.buffer != nil:
      wasMoved(this.buffer[i].atom)
      this.buffer[i].atom = atom

proc contains(this: JSPropertyEnumList; atom: JSAtom): bool =
  for i in 0 ..< this.len:
    if this.buffer[i].atom == atom:
      return true
  false

proc incl(this: var JSPropertyEnumList; atom: sink JSAtom) =
  if atom notin this:
    this.add(atom)

proc add*(this: var JSPropertyEnumList; val: uint32) =
  let atom = JS_NewAtomUInt32(this.ctx, val)
  this.add(atom)

proc add*(this: var JSPropertyEnumList; val: Str) =
  let atom = JS_NewAtomLen(this.ctx, val.toCStringConst, csize_t(val.len))
  this.add(atom)

proc incl*(this: var JSPropertyEnumList; val: uint32) =
  let atom = JS_NewAtomUInt32(this.ctx, val)
  this.incl(atom)

proc incl*(this: var JSPropertyEnumList; val: Str) =
  let atom = JS_NewAtomLen(this.ctx, val.toCStringConst, csize_t(val.len))
  this.incl(atom)

{.pop.} # raises
