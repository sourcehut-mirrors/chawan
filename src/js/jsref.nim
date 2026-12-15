# Custom object hierarchy and ref type, implemented in QJS.
# The idea is to avoid duplicate work that would result from running both
# the QJS cycle collector and ORC.

{.push raises: [].}

import std/macrocache

import js/jsopaque
import js/jstypes
import js/quickjs
import utils/assert
import utils/macroutil

type
  JSRootObj* {.pure, inheritable.} = object

  JSRef*[T] = distinct ptr T

proc destroyAux(p: ptr pointer) {.exportc: "cha_jsDestroyImpl".} =
  chaDebugAssert p[] == nil or not globalRuntime.getOpaque().marking
  JS_FreeForeignObject(globalRuntime, p[])

proc dupAux(p: pointer): pointer {.exportc: "cha_jsDup".} =
  if p == nil:
    return nil
  chaDebugAssert not globalRuntime.getOpaque().marking
  return JS_DupForeignObject(globalRuntime, p)

proc copyAux(dest: ptr pointer; r: pointer) {.exportc: "cha_jsCopyImpl".} =
  if dest[] != r:
    destroyAux(dest)
    dest[] = dupAux(r)

proc sinkAux(dest: ptr pointer; r: pointer) {.exportc: "cha_jsSinkImpl".} =
  destroyAux(dest)
  dest[] = r

proc `=destroy`*[T](r: var JSRef[T]) {.
  importc: "cha_jsDestroy", header: "quickjs-aux.h".}

proc `=copy`*[T](dest: var JSRef[T]; r: JSRef[T]) {.
  importc: "cha_jsCopy", header: "quickjs-aux.h".}

proc `=dup`*[T](r: JSRef[T]): JSRef[T] {.
  importc: "cha_jsDup", header: "quickjs-aux.h".}

proc `=sink`*[T](dest: var JSRef[T]; r: JSRef[T]) {.
  importc: "cha_jsSink", header: "quickjs-aux.h".}

type
  JSWeakRef*[T] = object
    p: ptr T

proc `=destroy`*[T](r: var JSWeakRef[T]) =
  if r.p != nil:
    JS_RemoveForeignWeakRef(globalRuntime, r.p)

proc `=copy`*[T](dest: var JSWeakRef[T]; r: JSWeakRef[T]) =
  let rp = r.p
  if dest.p != rp:
    if dest.p != nil:
      JS_RemoveForeignWeakRef(globalRuntime, dest.p)
    if rp != nil:
      dest.p = cast[ptr T](JS_AddForeignWeakRef(globalRuntime, rp))
    else:
      dest.p = nil

proc `=sink`*[T](dest: var JSWeakRef[T]; r: JSWeakRef[T]) =
  `=destroy`(dest)
  dest.p = r.p

proc `=dup`*[T](r: JSWeakRef[T]): JSWeakRef[T] =
  let p = if r.p != nil:
    cast[ptr T](JS_AddForeignWeakRef(globalRuntime, r.p))
  else:
    nil
  JSWeakRef[T](p: p)

type JSRootRef* = JSRef[JSRootObj]

template asRootRef*[T: JSRootObj](r: JSRef[T]): JSRootRef =
  JSRootRef(r)

template markObj*[T](rt: JSRuntime; r: JSRef[T]; markFunc: JS_MarkFunc) =
  JS_MarkForeignObject(rt, dotGet(ptr T, r), markFunc)

template realm*[T](r: JSRef[T]): JSContext =
  JS_GetForeignObjectRealm(globalRuntime, dotGet(ptr T, r))

proc jsNew0(ctx: JSContext; p: ptr pointer; class: JSClassID; size: csize_t) =
  chaDebugAssert class != JS_INVALID_CLASS_ID
  p[] = JS_NewForeignObject(ctx, class, size)

template jsNewOf*[T](ctx: JSContext; x: T; classid: JSClassID): JSRef[T] =
  ## Create a new JSForeignObject with a specific classid.  Useful if you
  ## want to instantiate a fake subclass.
  # Can't noinit, because p can be hoisted up by Nim's asinine codegen.
  # Simply assigning to a pointer doesn't work either as that would result
  # in a dup at the end (i.e., once we cast to JSRef).
  var r: JSRef[T]
  jsNew0(ctx, cast[ptr pointer](addr r), classid, csize_t(sizeof(T)))
  if r != nil:
    # Assign x to a temporary, copy it to the pointer, then inhibit its
    # destruction.  Effectively this is the same as storing it there,
    # but it avoids an unnecessary =destroy call.
    var y = x
    copyMem(cast[ptr T](r), addr y, sizeof(T))
    # inhibit destroy
    {.cast(raises: []).}:
      wasMoved(y)
  r

template jsNew*[T](ctx: JSContext; x: T): JSRef[T] =
  ## Create a new JSForeignObject.  The class id is derived from the
  ## getClassID procedure, so to use this before the class definition,
  ## you have to forward-declare getClassID.
  ##
  ## In general, this should be used for objects that aren't immediately
  ## converted to JS.
  mixin getClassID
  ctx.jsNewOf(x, getClassID(JSRef[T]))

proc jsNew0(p: ptr pointer; class: JSClassID; size: csize_t) =
  chaDebugAssert class != JS_INVALID_CLASS_ID
  p[] = JS_NewForeignObjectRT(globalRuntime, class, size)

template jsNewOf[T](x: T; classid: JSClassID): JSRef[T] =
  ## Create a new JSForeignObject with a specific classid.  Useful if you
  ## want to instantiate a fake subclass.
  # Can't noinit, because p can be hoisted up by Nim's asinine codegen.
  # Simply assigning to a pointer doesn't work either as that would result
  # in a dup at the end (i.e., once we cast to JSRef).
  var r: JSRef[T]
  jsNew0(cast[ptr pointer](addr r), classid, csize_t(sizeof(T)))
  if r != nil:
    # Assign x to a temporary, copy it to the pointer, then inhibit its
    # destruction.  Effectively this is the same as storing it there,
    # but it avoids an unnecessary =destroy call.
    var y = x
    copyMem(cast[ptr T](r), addr y, sizeof(T))
    # inhibit destroy
    {.cast(raises: []).}:
      wasMoved(y)
  r

template jsNew*[T](x: T): JSRef[T] =
  ## Like jsNew, but does not take a context.  toJS will set the [[Realm]]
  ## field to the invoking procedure's context instead.
  mixin getClassID
  jsNewOf(x, getClassID(JSRef[T]))

template `==`*[T](t: typeof(nil); t2: JSRef[T]): bool =
  dotGet(ptr T, t2) == nil

template `==`*[T](t2: JSRef[T]; t: typeof(nil)): bool =
  dotGet(ptr T, t2) == nil

template `==`*[T; U: T](a: JSRef[T]; b: JSRef[U]): bool =
  dotGet(ptr T, a) == dotGet(ptr U, b)

template `[]`*[T](r: JSRef[T]): T =
  dotGet(ptr T, r)[]

template `[]=`*[T](a: JSRef[T]; b: T) =
  dotGet(ptr T, a)[] = b

template `.`*[T](t: JSRef[T]; field: untyped): untyped =
  dotGet(ptr T, t).field

template `.=`*[T](t: JSRef[T]; field, val: untyped): untyped =
  dotGet(ptr T, t).field = val

proc ofImpl(p: pointer; target: JSClassID): bool =
  if p == nil:
    return false
  let rtOpaque = globalRuntime.getOpaque()
  let classid = JS_GetForeignClassID(p)
  if classid == target:
    return true
  if rtOpaque.classes[int(target)].final:
    return false
  return target in rtOpaque.classes[int(classid)].ancestors

template `of`*[T; U: T](r: JSRef[T]; u: typedesc[JSRef[U]]): bool =
  mixin getClassID
  ofImpl(dotGet(ptr T, r), getClassID(JSRef[U]))

proc sameClass*[T, U](a: JSRef[T]; b: JSRef[U]): bool =
  let aclass = JS_GetForeignClassID(addr a[])
  let bclass = JS_GetForeignClassID(addr b[])
  return aclass == bclass

proc asImpl(p: pointer; classid: JSClassID): pointer =
  if ofImpl(p, classid):
    return p
  nil

template `as`*[T; U: T](r: JSRef[T]; u: typedesc[JSRef[U]]): JSRef[U] =
  mixin getClassID
  cast[u](asImpl(dotGet(ptr T, r), getClassID(JSRef[U])))

template `[]`*[T](r: JSWeakRef[T]): JSRef[T] =
  cast[JSRef[T]](JS_DerefForeignWeakRef(r.p))

template toWeak*[T](r: JSRef[T]): JSWeakRef[T] =
  JSWeakRef[T](
    p: cast[ptr T](JS_AddForeignWeakRef(globalRuntime, dotGet(ptr T, r)))
  )

template weakNil*[T](t: typedesc[JSRef[T]]): JSWeakRef[T] =
  JSWeakRef[T](p: nil)

# `fastEq' tests for pointer identity, so that e.g. r.fastEq(nil)
# returns false even if the weak ref itself is a zombie (unlike
# `r[] == nil' which would return true in this case).
# Prefer a[] == b[] unless you are 100% sure that neither a nor b is nil.
template fastEq*[T](t1: JSRef[T]; t2: JSWeakRef[T]): bool =
  dotGet(ptr T, t1) == t2.p

template fastEq*[T](t1: JSWeakRef[T]; t2: JSRef[T]): bool =
  t1.p == dotGet(ptr T, t2)

template fastEq*[T](t1, t2: JSWeakRef[T]): bool =
  t1.p == t2.p

template fastEq*[T](t1: JSWeakRef[T]; t2: typeof(nil)): bool =
  t1.p == t2

template unsafeGetPtr*[T](t: JSWeakRef[T]): ptr T =
  t.p

{.pop.}
