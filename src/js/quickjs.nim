{.push raises: [].}

import io/chafile
import js/constcharp
import js/cutils
import js/dtoa
import js/libregexp
import utils/twtstr

{.passl: "-lm".}

const CFLAGS = "-fwrapv -DCONFIG_VERSION='\"cha\"' -DCONFIG_NO_ATOMICS"

{.compile("../../lib/quickjs/quickjs.c", CFLAGS).}

{.passc: "-I" & currentSourcePath().parentDir().}

const qjsheader = "../../lib/quickjs/quickjs.h"

const
  # all tags with a reference count are negative
  JS_TAG_FIRST* = -8 ## first negative tag
  JS_TAG_FOREIGN_OBJ* = -8 ## used in GC callbacks
  JS_TAG_BIG_INT* = -7
  JS_TAG_SYMBOL* = -6
  JS_TAG_STRING* = -5
  JS_TAG_STRING_ROPE* = -4
  JS_TAG_MODULE* = -3 ## used internally
  JS_TAG_FUNCTION_BYTECODE* = -2 ## used internally
  JS_TAG_OBJECT* = -1
  JS_TAG_INT* = 0
  JS_TAG_BOOL* = 1
  JS_TAG_NULL* = 2
  JS_TAG_UNDEFINED* = 3
  JS_TAG_UNINITIALIZED* = 4
  JS_TAG_CATCH_OFFSET* = 5
  JS_TAG_EXCEPTION* = 6
  JS_TAG_SHORT_BIG_INT* = 7
  JS_TAG_FLOAT64* = 8 ##  any larger tag is FLOAT64 if JS_NAN_BOXING

when sizeof(int) < sizeof(int64):
  const JS_NAN_BOXING = true
  const JS_NAN_BOX_TAG_SHIFT = 32
elif defined(amd64) or defined(arm64) and defined(macosx) or defined(riscv64):
  # we assume pointers fit on 47 bits
  const JS_NAN_BOXING = true
  const JS_NAN_BOX_TAG_SHIFT = 47
else:
  const JS_NAN_BOXING = false

when JS_NAN_BOXING:
  type JSValue* {.importc, header: qjsheader.} = distinct uint64

  type JSValueConst* {.importc: "JSValueConst".} = distinct JSValue

  template JS_VALUE_GET_TAG*(v: JSValueConst): int32 =
    cast[int32](cast[int64](v) shr JS_NAN_BOX_TAG_SHIFT)

  template JS_VALUE_GET_PTR*(v: JSValueConst): pointer =
    cast[pointer](cast[uint](v) and ((1'u64 shl JS_NAN_BOX_TAG_SHIFT) - 1))

  template JS_MKVAL*(t, val: untyped): JSValue =
    JSValue((cast[uint64](int64(t)) shl JS_NAN_BOX_TAG_SHIFT) or uint32(val))

  template JS_MKPTR*(t, p: untyped): JSValue =
    JSValue((cast[uint64](int64(t)) shl JS_NAN_BOX_TAG_SHIFT) or cast[uint](p))
else:
  type
    JSValueUnion* {.importc, completeStruct, header: qjsheader,
        union.} = object
      uint64*: uint64
      float64*: float64
      `ptr`*: pointer
      when sizeof(int) >= sizeof(int64):
        short_big_int*: int64
      else:
        short_big_int*: int32

    JSValue* {.importc, completeStruct, header: qjsheader.} = object
      u*: JSValueUnion
      tag*: int64

  type JSValueConst* {.importc: "JSValueConst".} = distinct JSValue

  template JS_VALUE_GET_TAG*(v: JSValueConst): int32 =
    cast[int32](JSValue(v).tag)

  template JS_VALUE_GET_PTR*(v: JSValueConst): pointer =
    JSValue(v).u.ptr

  template JS_MKVAL*(t, val: untyped): JSValue =
    JSValue(u: JSValueUnion(uint64: val), tag: t)

  template JS_MKPTR*(t, p: untyped): JSValue =
    JSValue(u: JSValueUnion(`ptr`: p), tag: t)

type
  JSValueArray* = ptr UncheckedArray[JSValue]
  JSValueConstArray* = ptr UncheckedArray[JSValueConst]

  JSRuntimeT {.importc: "JSRuntime", header: qjsheader,
    incompleteStruct.} = object
  JSContextT {.importc: "JSContext", header: qjsheader,
    incompleteStruct.} = object
  JSModuleDefT {.importc: "JSModuleDef", header: qjsheader,
    incompleteStruct.} = object

  JSRuntime* = ptr JSRuntimeT
  JSContext* = ptr JSContextT
  JSModuleDef* = ptr JSModuleDefT
  JSCFunction* = proc(ctx: JSContext; this_val: JSValueConst; argc: cint;
      argv: JSValueConstArray): JSValue {.cdecl, raises: [].}
  JSCFunctionMagic* = proc(ctx: JSContext; this_val: JSValueConst; argc: cint;
      argv: JSValueConstArray; magic: cint): JSValue {.cdecl, raises: [].}
  JSCFunctionData* = proc(ctx: JSContext; this_val: JSValueConst; argc: cint;
    argv: JSValueConstArray; magic: cint; func_data: JSValueArray): JSValue
    {.cdecl, raises: [].}
  JSGetterFunction* = proc(ctx: JSContext; this_val: JSValueConst): JSValue
    {.cdecl, raises: [].}
  JSSetterFunction* = proc(ctx: JSContext; this_val, val: JSValueConst):
    JSValue {.cdecl, raises: [].}
  JSGetterMagicFunction* = proc(ctx: JSContext; this_val: JSValueConst;
    magic: cint): JSValue {.cdecl, raises: [].}
  JSSetterMagicFunction* = proc(ctx: JSContext; this_val, val: JSValueConst;
    magic: cint): JSValue {.cdecl, raises: [].}
  JSIteratorNextFunction* = proc(ctx: JSContext; this_val: JSValueConst;
    argc: cint; argv: JSValueConstArray; pdone: var JS_BOOL; magic: cint):
    JSValue {.cdecl, raises: [].}
  JSClassID* = distinct uint32
  JSAtomRaw {.importc: "JSAtom", header: qjsheader.} = distinct uint32
  JSAtom* = distinct JSAtomRaw
  JSClassFinalizer* = proc(rt: JSRuntime; val: JSValueConst) {.
    cdecl, raises: [].}
  JSClassGCMark* = proc(rt: JSRuntime; val: JSValueConst;
    mark_func: JS_MarkFunc) {.cdecl, raises: [].}
  JS_MarkFunc* = proc(rt: JSRuntime; gp: ptr JSGCObjectHeader) {.
    cdecl, raises: [].}
  JSModuleNormalizeFunc* = proc(ctx: JSContext; module_base_name,
    module_name: cstringConst; opaque: pointer): cstring {.cdecl, raises: [].}
  JSModuleLoaderFunc* = proc(ctx: JSContext; module_name: cstringConst,
    opaque: pointer): JSModuleDef {.cdecl.}
  JSJobFunc* = proc(ctx: JSContext; argc: cint;
    argv: JSValueConstArray): JSValue {.cdecl.}
  JSGCObjectHeader* {.importc, header: qjsheader.} = object
  JSFreeArrayBufferDataFunc* = proc(rt: JSRuntime; opaque, p: pointer) {.
    cdecl, raises: [].}

  JSPropertyDescriptor* {.importc, header: qjsheader.} = object
    flags*: cint
    value*: JSValue
    getter*: JSValue
    setter*: JSValue

  JSClassExoticMethods* {.importc, header: qjsheader, completeStruct.} = object
    # Return -1 if exception (can only happen in case of Proxy object),
    # FALSE if the property does not exists, TRUE if it exists. If 1 is
    # returned, the property descriptor 'desc' is filled if != NULL.
    get_own_property*: proc(ctx: JSContext; desc: ptr JSPropertyDescriptor;
      obj: JSValueConst; prop: JSAtom): cint {.cdecl.}
    # '*ptab' should hold the '*plen' property keys. Return 0 if OK,
    # -1 if exception. The 'is_enumerable' field is ignored.
    get_own_property_names*: proc(ctx: JSContext;
      ptab: ptr ptr UncheckedArray[JSPropertyEnum]; plen: ptr uint32;
      obj: JSValueConst): cint {.cdecl.}
    # return < 0 if exception, or TRUE/FALSE
    delete_property*: proc(ctx: JSContext; obj: JSValueConst; prop: JSAtom):
      cint {.cdecl.}
    # return < 0 if exception or TRUE/FALSE
    define_own_property*: proc(ctx: JSContext; this_obj: JSValueConst;
      prop: JSAtom; val, getter, setter: JSValueConst; flags: cint): cint
      {.cdecl.}
    # The following methods can be emulated with the previous ones,
    # so they are usually not needed
    # return < 0 if exception or TRUE/FALSE
    has_property*: proc(ctx: JSContext; obj: JSValueConst; atom: JSAtom): cint
      {.cdecl.}
    get_property*: proc(ctx: JSContext; obj: JSValueConst; atom: JSAtom;
      receiver: JSValueConst): JSValue {.cdecl.}
    set_property*: proc(ctx: JSContext; obj: JSValueConst; atom: JSAtom;
      value, receiver: JSValueConst; flags: cint): cint {.cdecl.}
    # To get a consistent object behavior when get_prototype != NULL,
    # get_property, set_property and set_prototype must be != NULL
    # and the object must be created with a JS_NULL prototype.
    get_prototype*: proc(ctx: JSContext; obj: JSValueConst): JSValue {.cdecl.}
    # return < 0 if exception or TRUE/FALSE
    set_prototype*: proc(ctx: JSContext; obj, proto_val: JSValueConst): cint {.
      cdecl.}
    # return < 0 if exception or TRUE/FALSE
    is_extensible*: proc(ctx: JSContext; obj: JSValueConst): cint {.cdecl.}
    # return < 0 if exception or TRUE/FALSE
    prevent_extensions*: proc(ctx: JSContext; obj: JSValueConst): cint {.cdecl.}

  JSClassExoticMethodsConst* {.importc: "const JSClassExoticMethods *",
    header: qjsheader.} = ptr JSClassExoticMethods

  JSClassCallP* {.importc: "JSClassCall *".} =
    proc(ctx: JSContext; func_obj, this_val: JSValueConst; argc: cint;
      argv: JSValueConstArray; flags: cint): JSValue {.cdecl.}

  JSClassDef* {.importc, header: qjsheader, completeStruct.} = object
    class_name*: cstring # pure ASCII only!
    finalizer*: JSClassFinalizer
    gc_mark*: JSClassGCMark
    # if call != NULL, the object is a function. If (flags &
    # JS_CALL_FLAG_CONSTRUCTOR) != 0, the function is called as a constructor.
    # In this case, 'this_val' is new.target. A constructor call only happens
    # if the object constructor bit is set (see JS_SetConstructorBit()).
    call*: JSClassCallP
    exotic*: JSClassExoticMethodsConst

  JSClassDefConst* {.importc: "const JSClassDef *",
    header: qjsheader.} = ptr JSClassDef

  JSCFunctionEnum* {.size: sizeof(uint8).} = enum
    JS_CFUNC_generic
    JS_CFUNC_generic_magic
    JS_CFUNC_constructor
    JS_CFUNC_constructor_magic
    JS_CFUNC_constructor_or_func
    JS_CFUNC_constructor_or_func_magic
    JS_CFUNC_f_f
    JS_CFUNC_f_f_f
    JS_CFUNC_getter
    JS_CFUNC_setter
    JS_CFUNC_getter_magic
    JS_CFUNC_setter_magic
    JS_CFUNC_iterator_next
    JS_CFUNC_generic_strict
    JS_CFUNC_generic_magic_strict
    JS_CFUNC_constructor_strict
    JS_CFUNC_constructor_magic_strict
    JS_CFUNC_constructor_or_func_strict
    JS_CFUNC_constructor_or_func_magic_strict

  JSCFunctionType* {.importc, union.} = object
    generic*: JSCFunction
    generic_magic*: JSCFunctionMagic
    constructor*: JSCFunction
    constructor_magic*: JSCFunctionMagic
    constructor_or_func*: JSCFunction
    # note: f_f, f_f_f omitted
    getter*: JSGetterFunction
    setter*: JSSetterFunction
    getter_magic*: JSGetterMagicFunction
    setter_magic*: JSSetterMagicFunction
    iterator_next*: JSIteratorNextFunction

  JSCFunctionListP* = ptr UncheckedArray[JSCFunctionListEntry]

  JSCFunctionListEntryFunc = object
    length*: uint8
    cproto*: JSCFunctionEnum
    cfunc*: JSCFunctionType

  JSCFunctionListEntryGetSet = object
    get*: JSCFunctionType
    set*: JSCFunctionType

  JSCFunctionListEntryAlias = object
    name: cstring
    base: cint

  JSCFunctionListEntryPropList = object
    tab: JSCFunctionListP
    len: cint

  JSCFunctionListEntryU* {.union.} = object
    `func`* {.importc: "func".}: JSCFunctionListEntryFunc
    getset: JSCFunctionListEntryGetSet
    alias: JSCFunctionListEntryAlias
    prop_list: JSCFunctionListEntryPropList
    str: cstring
    i32: int32
    i64: int64
    f64: cdouble

  JSCFunctionListEntry* {.importc.} = object
    name*: cstring # pure ASCII or UTF-8 encoded
    prop_flags*: uint8
    def_type*: uint8
    magic*: int16
    u* {.importc.}: JSCFunctionListEntryU

  JSPropertyEnum* {.importc.} = object
    is_enumerable*: JS_BOOL
    atom*: JSAtom

  JSMallocState* {.importc.} = object
    malloc_count*: csize_t
    malloc_size*: csize_t
    malloc_limit*: csize_t
    opaque*: pointer

  JSMallocStateP* = ptr JSMallocState

  JSMallocFunctions* {.importc.} = object
    js_malloc*: proc(s: JSMallocStateP; size: csize_t): pointer {.cdecl.}
    js_free*: proc(s: JSMallocStateP; p: pointer) {.cdecl.}
    js_realloc*: proc(s: JSMallocStateP; p: pointer; size: csize_t): pointer
      {.cdecl.}
    js_malloc_usable_size*: proc(p: pointer) {.cdecl.}

  JSSharedArrayBufferFunctions* {.importc.} = object
    sab_alloc*: proc(opaque: pointer; size: csize_t): pointer {.cdecl.}
    sab_free*: proc(opaque: pointer) {.cdecl.}
    sab_dup*: proc(opaque: pointer): pointer {.cdecl.}
    sab_opaque*: pointer

  JSPromiseStateEnum* {.size: sizeof(cint).} = enum
    JS_PROMISE_PENDING
    JS_PROMISE_FULFILLED
    JS_PROMISE_REJECTED

proc `==`*(a, b: JSValue): bool {.error.} =
  discard

proc `==`*(a, b: JSAtomRaw): bool {.borrow.}
proc `==`*(a, b: JSAtom): bool {.borrow.}
proc `==`*(a, b: JSClassID): bool {.borrow.}

proc `$`*(id: JSClassID): string {.borrow.}

template vc*(val: JSValue): JSValueConst =
  JSValueConst(val)

template toJSValueConstArray*(val: JSValueArray): JSValueConstArray =
  cast[JSValueConstArray](val)

template JS_NULL*(): untyped = JS_MKVAL(JS_TAG_NULL, 0)
template JS_UNDEFINED*(): untyped = JS_MKVAL(JS_TAG_UNDEFINED, 0)
template JS_FALSE*(): untyped = JS_MKVAL(JS_TAG_BOOL, 0)
template JS_TRUE*(): untyped = JS_MKVAL(JS_TAG_BOOL, 1)
template JS_EXCEPTION*(): untyped = JS_MKVAL(JS_TAG_EXCEPTION, 0)
template JS_UNINITIALIZED*(): untyped = JS_MKVAL(JS_TAG_UNINITIALIZED, 0)

const
  JS_EVAL_TYPE_GLOBAL* = cint(0 shl 0) ## global code (default)
  JS_EVAL_TYPE_MODULE* = cint(1 shl 0) ## module code
  JS_EVAL_TYPE_DIRECT* = cint(2 shl 0) ## direct call (internal use)
  JS_EVAL_TYPE_INDIRECT* = cint(3 shl 0) ## indirect call (internal use)
  JS_EVAL_TYPE_MASK* = cint(3 shl 0)
  JS_EVAL_FLAG_STRICT* = cint(1 shl 3) ##  force 'strict' mode
  JS_EVAL_FLAG_COMPILE_ONLY* = cint(1 shl 5) ## compile but do not run.
  ## The result is an object with a JS_TAG_FUNCTION_BYTECODE or
  ## JS_TAG_MODULE tag.  It can be executed with JS_EvalFunction().
  JS_EVAL_FLAG_BACKTRACE_BARRIER* = cint(1 shl 6) ## allow top-level await in normal
  ## script.  JS_Eval() returns a promise.  Only allowed with
  ## JS_EVAL_TYPE_GLOBAL

const
  JS_DEF_CFUNC* = 0
  JS_DEF_CGETSET* = 1
  JS_DEF_CGETSET_MAGIC* = 2
  JS_DEF_PROP_STRING* = 3
  JS_DEF_PROP_INT32* = 4
  JS_DEF_PROP_INT64* = 5
  JS_DEF_PROP_DOUBLE* = 6
  JS_DEF_PROP_UNDEFINED* = 7
  JS_DEF_OBJECT* = 8
  JS_DEF_ALIAS* = 9
  JS_DEF_PROP_ATOM* = 10
  JS_DEF_PROP_BOOL* = 11

const
  JS_PROP_CONFIGURABLE* = (1 shl 0)
  JS_PROP_WRITABLE* = (1 shl 1)
  JS_PROP_ENUMERABLE* = (1 shl 2)
  JS_PROP_C_W_E* = (JS_PROP_CONFIGURABLE or JS_PROP_WRITABLE or
    JS_PROP_ENUMERABLE)
  JS_PROP_LENGTH* = (1 shl 3) # used internally in Arrays
  JS_PROP_TMASK* = (3 shl 4) # mask for NORMAL, GETSET, VARREF, AUTOINIT
  JS_PROP_NORMAL* = (0 shl 4)
  JS_PROP_GETSET* = (1 shl 4)
  JS_PROP_VARREF* = (2 shl 4) # used internally
  JS_PROP_AUTOINIT* = (3 shl 4) # used internally
  JS_PROP_THROW* = (1 shl 14)
  JS_PROP_THROW_STRICT* = (1 shl 15) # throw an exception if false would be
                                     # returned in strict mode (JS_SetProperty)
  JS_PROP_NO_EXOTIC* = (1 shl 16) # internal use

# Flags for JS_DefineProperty
const
  JS_PROP_HAS_SHIFT* = cint(8)
  JS_PROP_HAS_CONFIGURABLE* = cint(1 shl 8)
  JS_PROP_HAS_WRITABLE* = cint(1 shl 9)
  JS_PROP_HAS_ENUMERABLE* = cint(1 shl 10)
  JS_PROP_HAS_GET* = cint(1 shl 11)
  JS_PROP_HAS_SET* = cint(1 shl 12)
  JS_PROP_HAS_VALUE* = cint(1 shl 13)

template JS_CFUNC_DEF*(n: cstring; len: uint8; func1: JSCFunction;
    flags: cint): JSCFunctionListEntry =
  JSCFunctionListEntry(name: n,
                       prop_flags: flags,
                       def_type: JS_DEF_CFUNC,
                       u: JSCFunctionListEntryU(
                         `func`: JSCFunctionListEntryFunc(
                           length: len,
                           cproto: JS_CFUNC_generic_strict,
                           cfunc: JSCFunctionType(generic: func1))))

template JS_CFUNC_MAGIC_DEF*(n: cstring; len: uint8; func1: JSCFunctionMagic;
    m: int16; flags: cint): JSCFunctionListEntry =
  JSCFunctionListEntry(name: n,
                       prop_flags: flags,
                       def_type: JS_DEF_CFUNC,
                       magic: m,
                       u: JSCFunctionListEntryU(
                         `func`: JSCFunctionListEntryFunc(
                           length: len,
                           cproto: JS_CFUNC_generic_magic_strict,
                           cfunc: JSCFunctionType(generic_magic: func1))))

template JS_CFUNC_DEF*(n: string; len: uint8; func1: JSCFunction):
    JSCFunctionListEntry =
  JS_CFUNC_DEF(n, len, func1, JS_PROP_WRITABLE or JS_PROP_CONFIGURABLE)

template JS_CGETSET_DEF*(n: string; fgetter: JSGetterFunction;
    fsetter: JSSetterFunction; flags: cint): JSCFunctionListEntry =
  JSCFunctionListEntry(name: cstring(n),
                       prop_flags: flags,
                       def_type: JS_DEF_CGETSET,
                       u: JSCFunctionListEntryU(
                         getset: JSCFunctionListEntryGetSet(
                           get: JSCFunctionType(getter: fgetter),
                           set: JSCFunctionType(setter: fsetter))))

template JS_CGETSET_DEF*(n: string; fgetter: JSGetterFunction;
    fsetter: JSSetterFunction): JSCFunctionListEntry =
  JS_CGETSET_DEF(n, fgetter, fsetter, JS_PROP_CONFIGURABLE)

template JS_CGETSET_MAGIC_DEF*(n: cstring; fgetter: JSGetterMagicFunction;
    fsetter: JSSetterMagicFunction; m: int16; flags: cint):
    JSCFunctionListEntry =
  JSCFunctionListEntry(name: n,
                       prop_flags: flags,
                       def_type: JS_DEF_CGETSET_MAGIC,
                       magic: m,
                       u: JSCFunctionListEntryU(
                         getset: JSCFunctionListEntryGetSet(
                           get: JSCFunctionType(getter_magic: fgetter),
                           set: JSCFunctionType(setter_magic: fsetter))))

template JS_CGETSET_MAGIC_DEF*(n: cstring; fgetter: JSGetterMagicFunction;
    fsetter: JSSetterMagicFunction; m: int16): JSCFunctionListEntry =
  JS_CGETSET_MAGIC_DEF(n, fgetter, fsetter, m, JS_PROP_CONFIGURABLE)

template JS_PROP_STRING_DEF*(n, cstr: cstring; f: cint):
    JSCFunctionListEntry =
  JSCFunctionListEntry(name: n,
                       prop_flags: f,
                       def_type: JS_DEF_PROP_STRING,
                       magic: 0,
                       u: JSCFunctionListEntryU(str: cstr))

template JS_PROP_INT32_DEF*(nameParam: cstring; valParam: int32; f: cint):
    JSCFunctionListEntry =
  JSCFunctionListEntry(name: nameParam,
                       prop_flags: f,
                       def_type: JS_DEF_PROP_INT32,
                       magic: 0,
                       u: JSCFunctionListEntryU(i32: valParam))

template JS_PROP_INT64_DEF*(nameParam: cstring; valParam: int64; f: cint):
    JSCFunctionListEntry =
  JSCFunctionListEntry(name: nameParam,
                       prop_flags: f,
                       def_type: JS_DEF_PROP_INT64,
                       magic: 0,
                       u: JSCFunctionListEntryU(i64: valParam))

template JS_ITERATOR_NEXT_DEF*(n: cstring; len: uint8;
    func1: JSIteratorNextFunction; m: cint): JSCFunctionListEntry =
  JSCFunctionListEntry(name: n,
                       prop_flags: JS_PROP_WRITABLE or JS_PROP_CONFIGURABLE,
                       magic: m,
                       def_type: JS_DEF_CFUNC,
                       u: JSCFunctionListEntryU(
                         `func`: JSCFunctionListEntryFunc(
                           length: len,
                           cproto: JS_CFUNC_iterator_next,
                           cfunc: JSCFunctionType(iterator_next: func1))))

{.push header: qjsheader, importc.}
proc JS_NewRuntime*(): JSRuntime
proc JS_SetRuntimeInfo*(rt: JSRuntime; info: cstringConst) ##
  ## info lifetime must
  ## exceed that of rt
proc JS_GetGCThreshold*(rt: JSRuntime): csize_t
proc JS_SetGCThreshold*(rt: JSRuntime; gc_threshold: csize_t)
proc JS_SetMaxStackSize*(rt: JSRuntime; stack_size: csize_t) ##
  ## use 0 to disable
  ## maximum stack check
proc JS_UpdateStackTop*(rt: JSRuntime) ##
  ## should be called when changing thread to update the stack top value
  ## used to check stack overflow.
proc JS_NewRuntime2*(mf: ptr JSMallocFunctions; opaque: pointer): JSRuntime
proc JS_FreeRuntime*(rt: JSRuntime)
proc JS_GetRuntimeOpaque*(rt: JSRuntime): pointer
proc JS_SetRuntimeOpaque*(rt: JSRuntime; p: pointer)
proc JS_MarkValue*(rt: JSRuntime; val: JSValueConst; mark_func: JS_MarkFunc)
proc JS_RunGC*(rt: JSRuntime)
proc JS_IsLiveObject*(rt: JSRuntime; obj: JSValueConst): JS_BOOL

proc JS_NewContext*(rt: JSRuntime): JSContext
proc JS_FreeContext*(ctx: JSContext)
proc JS_DupContext*(ctx: JSContext): JSContext
proc JS_SetContextOpaque*(ctx: JSContext; opaque: pointer)
proc JS_GetContextOpaque*(ctx: JSContext): pointer
proc JS_GetRuntime*(ctx: JSContext): JSRuntime
proc JS_SetClassProto*(ctx: JSContext; class_id: JSClassID; obj: JSValue)
proc JS_GetClassProto*(ctx: JSContext; class_id: JSClassID): JSValue

# the following functions are used to select the intrinsic object to save memory
proc JS_NewContextRaw*(rt: JSRuntime): JSContext
proc JS_AddIntrinsicBaseObjects*(ctx: JSContext): cint
proc JS_AddIntrinsicDate*(ctx: JSContext): cint
proc JS_AddIntrinsicEval*(ctx: JSContext): cint
proc JS_AddIntrinsicStringNormalize*(ctx: JSContext): cint
proc JS_AddIntrinsicRegExpCompiler*(ctx: JSContext)
proc JS_AddIntrinsicRegExp*(ctx: JSContext): cint
proc JS_AddIntrinsicJSON*(ctx: JSContext): cint
proc JS_AddIntrinsicProxy*(ctx: JSContext): cint
proc JS_AddIntrinsicMapSet*(ctx: JSContext): cint
proc JS_AddIntrinsicTypedArrays*(ctx: JSContext): cint
proc JS_AddIntrinsicPromise*(ctx: JSContext): cint
proc JS_AddIntrinsicWeakRef*(ctx: JSContext): cint

proc js_string_codePointRange*(ctx: JSContext; this_val: JSValueConst;
  argc: cint; argv: JSValueConstArray): JSValue

proc js_malloc_rt*(rt: JSRuntime; size: csize_t): pointer
proc js_free_rt*(rt: JSRuntime; p: pointer)
proc js_realloc_rt*(rt: JSRuntime; p: pointer; size: csize_t): pointer
proc js_malloc_usable_size_rt*(rt: JSRuntime; p: pointer): csize_t
proc js_mallocz_rt*(rt: JSRuntime; size: csize_t): pointer

proc js_malloc*(ctx: JSContext; size: csize_t): pointer
proc js_free*(ctx: JSContext; p: pointer)
proc js_realloc*(ctx: JSContext; p: pointer; size: csize_t): pointer
proc js_malloc_usable_size*(ctx: JSContext; p: pointer): csize_t
proc js_realloc2*(ctx: JSContext; p: pointer; size: csize_t;
  pslack: ptr csize_t): pointer
proc js_mallocz*(ctx: JSContext; size: csize_t): pointer
proc js_strdup*(ctx: JSContext; str: cstringConst): cstring
proc js_strndup*(ctx: JSContext; str: cstringConst; n: csize_t): cstring

type JSMemoryUsage* {.importc, header: qjsheader.} = object
  malloc_size*, malloc_limit*, memory_used_size*: int64
  malloc_count*: int64
  memory_used_count*: int64
  atom_count*, atom_size*: int64
  str_count*, str_size*: int64
  obj_count*, obj_size*: int64
  prop_count*, prop_size*: int64
  shape_count*, shape_size*: int64
  js_func_count*, js_func_size*, js_func_code_size*: int64
  js_func_pc2line_count*, js_func_pc2line_size*: int64
  c_func_count*, array_count*: int64
  fast_array_count*, fast_array_elements*: int64
  binary_object_count*, binary_object_size*: int64

proc JS_ComputeMemoryUsage*(rt: JSRuntime; s: var JSMemoryUsage)
proc JS_DumpMemoryUsage*(fp: ChaFile; s: var JSMemoryUsage; rt: JSRuntime)

# atom support
const JS_ATOM_NULL* = JSAtom(0)

proc JS_NewAtomLen*(ctx: JSContext; str: cstringConst; len: csize_t): JSAtom
proc JS_NewAtom*(ctx: JSContext; str: cstringConst): JSAtom
proc JS_NewAtomUInt32*(ctx: JSContext; u: uint32): JSAtom
proc JS_DupAtomRT(rt: JSRuntime; v: JSAtom): JSAtomRaw
proc JS_AtomIsArrayIndex*(ctx: JSContext; pval: var uint32; atom: JSAtom):
  JS_BOOL
proc JS_FreeAtomRT(rt: JSRuntime; atom: JSAtom)
proc JS_AtomToValue*(ctx: JSContext; atom: JSAtom): JSValue
proc JS_AtomToString*(ctx: JSContext; atom: JSAtom): JSValue
proc JS_AtomToCStringLen*(ctx: JSContext; plen: var csize_t; atom: JSAtom):
  cstringConst
proc JS_AtomToCString*(ctx: JSContext; atom: JSAtom): cstringConst
proc JS_ValueToAtom*(ctx: JSContext; val: JSValueConst): JSAtom

# object class support
const JS_INVALID_CLASS_ID* = JSClassID(0)

proc JS_NewClassID*(pclass_id: var JSClassID): JSClassID
proc JS_GetClassID*(obj: JSValueConst): JSClassID
proc JS_NewClass*(rt: JSRuntime; class_id: JSClassID;
  class_def: ptr JSClassDef): cint
proc JS_IsRegisteredClass*(rt: JSRuntime; class_id: JSClassID): cint

# value handling
proc JS_NewBool*(ctx: JSContext; val: JS_BOOL): JSValue
proc JS_NewInt32*(ctx: JSContext; val: int32): JSValue
proc JS_NewCatchOffset*(ctx: JSContext; val: int32): JSValue
proc JS_NewInt64*(ctx: JSContext; val: int64): JSValue
proc JS_NewUint32*(ctx: JSContext; val: uint32): JSValue
proc JS_NewNumber*(ctx: JSContext; val: cdouble): JSValue
proc JS_NewBigInt64*(ctx: JSContext; val: int64): JSValue
proc JS_NewBigUInt64*(ctx: JSContext; val: uint64): JSValue
proc JS_NewFloat64*(ctx: JSContext; val: cdouble): JSValue
{.pop.} # header: qjsheader, importc

{.push header: qjsheader.}
proc JS_IsNumberImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsNumber".}
proc JS_IsBigIntImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsBigInt".}
proc JS_IsBoolImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsBool".}
proc JS_IsNullImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsNull".}
proc JS_IsUndefinedImpl*(v: JSValueConst): JS_BOOL {.
  importc: "JS_IsUndefined".}
proc JS_IsExceptionImpl*(v: JSValueConst): JS_BOOL {.
  importc: "JS_IsException".}
proc JS_IsUninitializedImpl*(v: JSValueConst): JS_BOOL {.
  importc: "JS_IsUninitialized".}
proc JS_IsStringImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsString".}
proc JS_IsSymbolImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsSymbol".}
proc JS_IsObjectImpl*(v: JSValueConst): JS_BOOL {.importc: "JS_IsObject".}
{.pop.} # header: qjsheader

template JS_IsNumber*(v: JSValueConst): bool = JS_IsNumberImpl(v) != 0
template JS_IsBigInt*(v: JSValueConst): bool = JS_IsBigIntImpl(v) != 0
template JS_IsBool*(v: JSValueConst): bool = JS_IsBoolImpl(v) != 0
template JS_IsNull*(v: JSValueConst): bool = JS_IsNullImpl(v) != 0
template JS_IsUndefined*(v: JSValueConst): bool = JS_IsUndefinedImpl(v) != 0
template JS_IsException*(v: JSValueConst): bool = JS_IsExceptionImpl(v) != 0
template JS_IsUninitialized*(v: JSValueConst): bool =
  JS_IsUninitializedImpl(v) != 0
template JS_IsString*(v: JSValueConst): bool = JS_IsStringImpl(v) != 0
template JS_IsSymbol*(v: JSValueConst): bool = JS_IsSymbolImpl(v) != 0
template JS_IsObject*(v: JSValueConst): bool = JS_IsObjectImpl(v) != 0

{.push header: qjsheader, importc.}
proc JS_Throw*(ctx: JSContext; obj: JSValue): JSValue
proc JS_SetUncatchableException*(ctx: JSContext; flag: JS_BOOL)
proc JS_GetException*(ctx: JSContext): JSValue
proc JS_HasException*(ctx: JSContext): JS_BOOL
proc JS_IsError*(v: JSValueConst): JS_BOOL
proc JS_NewError*(ctx: JSContext): JSValue
proc JS_ThrowSyntaxError*(ctx: JSContext; fmt: cstring): JSValue {.varargs,
  discardable.}
proc JS_ThrowTypeError*(ctx: JSContext; fmt: cstring): JSValue {.varargs,
  discardable.}
proc JS_ThrowReferenceError*(ctx: JSContext; fmt: cstring): JSValue {.varargs,
  discardable.}
proc JS_ThrowRangeError*(ctx: JSContext; fmt: cstring): JSValue {.varargs,
  discardable.}
proc JS_ThrowInternalError*(ctx: JSContext; fmt: cstring): JSValue {.varargs,
  discardable.}
proc JS_ThrowOutOfMemory*(ctx: JSContext): JSValue {.discardable.}

proc JS_FreeValue*(ctx: JSContext; v: JSValue)
proc JS_FreeValueRT*(rt: JSRuntime; v: JSValue)
proc JS_DupValue*(ctx: JSContext; v: JSValueConst): JSValue
proc JS_DupValueRT*(rt: JSRuntime; v: JSValueConst): JSValue

proc JS_StrictEq*(ctx: JSContext; op1, op2: JSValueConst): JS_BOOL
proc JS_SameValue*(ctx: JSContext; op1, op2: JSValueConst): JS_BOOL
# Similar to same-value equality, but +0 and -0 are considered equal.
proc JS_SameValueZero*(ctx: JSContext; op1, op2: JSValueConst): JS_BOOL

# return -1 for JS_EXCEPTION
proc JS_ToObject*(ctx: JSContext; val: JSValueConst): JSValue
const
  JS_HINT_STRING* = 0
  JS_HINT_NUMBER* = 1
  JS_HINT_NONE* = 2
proc JS_ToPrimitive*(ctx: JSContext; val: JSValueConst; hint: cint): JSValue
proc JS_ToBool*(ctx: JSContext; val: JSValueConst): cint
proc JS_ToInt32*(ctx: JSContext; pres: var int32; val: JSValueConst): cint
proc JS_ToUint32*(ctx: JSContext; pres: var uint32; val: JSValueConst): cint
proc JS_ToInt32Sat*(ctx: JSContext; pres: var cint; val: JSValueConst);
proc JS_ToInt64*(ctx: JSContext; pres: var int64; val: JSValueConst): cint
proc JS_ToIndex*(ctx: JSContext; plen: var uint64; val: JSValueConst): cint
proc JS_ToFloat64*(ctx: JSContext; pres: var float64; val: JSValueConst): cint
# return an exception if 'val' is a Number
proc JS_ToBigInt64*(ctx: JSContext; pres: var int64; val: JSValueConst): cint
# same as JS_ToInt64 but allow BigInt
proc JS_ToInt64Ext*(ctx: JSContext; pres: var int64; val: JSValueConst): cint
proc JS_NewBigInt128*(ctx: JSContext; low, high: uint64): JSValue
proc JS_ToBigInt128*(ctx: JSContext; plow, phigh: var uint64;
  val: JSValueConst): cint
proc JS_ToBigInt128Sat*(ctx: JSContext; plow, phigh: var uint64;
  val: JSValueConst): cint

proc JS_NewStringLen*(ctx: JSContext; str: cstringConst; len1: csize_t): JSValue
proc JS_NewNarrowStringLen*(ctx: JSContext; str: cstringConst; len1: csize_t):
  JSValue
proc JS_NewString*(ctx: JSContext; str: cstring): JSValue
proc JS_NewAtomString*(ctx: JSContext; str: cstring): JSValue
proc JS_ToString*(ctx: JSContext; val: JSValueConst): JSValue
proc JS_ToPropertyKey*(ctx: JSContext; val: JSValueConst): JSValue
proc JS_ToCStringLen2*(ctx: JSContext; plen: var csize_t; val1: JSValueConst;
  cesu8: JS_BOOL): cstringConst
proc JS_ToCStringLen*(ctx: JSContext; plen: var csize_t; val1: JSValueConst):
  cstringConst
proc JS_ToCString*(ctx: JSContext; val1: JSValueConst): cstringConst
proc JS_ToCStringNZ*(ctx: JSContext; val1: JSValueConst): cstringConst
proc JS_ToCStringUSVLen*(ctx: JSContext; plen: var csize_t;
  val1: JSValueConst): cstringConst
proc JS_ToCStringNarrowLen*(ctx: JSContext; plen: var csize_t;
  val1: JSValueConst): cstringConst
proc JS_DupCStringRT*(rt: JSRuntime; p: cstringConst): cstringConst
proc JS_FreeCString*(ctx: JSContext; p: cstringConst)
proc JS_FreeCStringRT*(rt: JSRuntime; p: cstringConst)
proc JS_ToUTF32String*(ctx: JSContext; pbuf: var ptr uint32;
  val: JSValueConst): cstringConst

proc JS_NewSymbol*(ctx: JSContext; description: cstringConst;
  is_global: JS_BOOL): JSValue

# cha extensions - unstable API!
proc JS_NewForeignObject*(ctx: JSContext; classId: JSClassID; size: csize_t):
  pointer
proc JS_DupForeignObject*(ctx: JSContext; p: pointer): pointer
proc JS_DupForeignObjectRT*(rt: JSRuntime; p: pointer): pointer
proc JS_GetForeignObjectRealm*(rt: JSRuntime; p: pointer): JSContext
proc JS_MarkForeignObject*(rt: JSRuntime; p: pointer; mark_func: JS_MarkFunc)
proc JS_FreeForeignObject*(ctx: JSContext; p: pointer)
proc JS_FreeForeignObjectRT*(rt: JSRuntime; p: pointer)
proc JS_GetForeignClassID*(p: pointer): JSClassID
proc JS_ForeignObjectToValue*(ctx: JSContext; p: pointer; ctor: JSValueConst;
  is_new: var JS_BOOL): JSValue
proc JS_GetForeignObjectRefs*(p: pointer): cint {.importc.}
proc JS_AddForeignWeakRef*(rt: JSRuntime; p: pointer): pointer
proc JS_RemoveForeignWeakRef*(rt: JSRuntime; p: pointer)
proc JS_DerefForeignWeakRef*(p: pointer): pointer

proc JS_GetRegExpBytecode*(ctx: JSContext; obj: JSValueConst; plen: var cint):
  ptr uint8
proc JS_ThrowTypeErrorOrFalse*(ctx: JSContext; flags: cint; fmt: cstring):
  cint {.varargs.}
proc JS_NewPrivateSymbol*(ctx: JSContext): JSValue

proc JS_NewObjectProtoClass*(ctx: JSContext; proto: JSValueConst;
  class_id: JSClassID): JSValue
proc JS_NewObjectClass*(ctx: JSContext; class_id: JSClassID): JSValue
proc JS_NewObjectProto*(ctx: JSContext; proto: JSValueConst): JSValue
proc JS_NewObject*(ctx: JSContext): JSValue
proc JS_CreateFromConstructor*(ctx: JSContext; ctor: JSValueConst;
  class_id: JSClassID): JSValue
{.pop.} # header: qjsheader, importc

{.push header: qjsheader.}
proc JS_IsFunctionImpl*(ctx: JSContext; val: JSValueConst): JS_BOOL {.
  importc: "JS_IsFunction".}
proc JS_IsConstructorImpl*(ctx: JSContext; val: JSValueConst): JS_BOOL {.
  importc: "JS_IsConstructor".}
proc JS_SetConstructorBit*(ctx: JSContext; func_obj: JSValueConst;
  val: JS_BOOL): JS_BOOL
{.pop.} # header: qjsheader

template JS_IsFunction*(ctx: JSContext; val: JSValueConst): bool =
  JS_IsFunctionImpl(ctx, val) != 0
template JS_IsConstructor*(ctx: JSContext; val: JSValueConst): bool =
  JS_IsConstructorImpl(ctx, val) != 0

{.push header: qjsheader, importc.}
proc JS_NewArray*(ctx: JSContext): JSValue
proc JS_NewArrayFrom*(ctx: JSContext; len: cint; tab: JSValueArray):
  JSValue ## consumes values in tab
proc JS_IsArray*(ctx: JSContext; v: JSValueConst): cint

proc JS_NewDate*(ctx: JSContext; epoch_ms: float64): JSValue
proc JS_ThisDateValue*(ctx: JSContext; valp: var float64; this: JSValueConst):
  JSValue

type JSTimezoneOffsetFunc = proc(opaque: pointer; time: int64): cint {.cdecl.}
proc JS_SetTimezoneOffsetFunc*(rt: JSRuntime; fun: JSTimezoneOffsetFunc)

proc JS_GetProperty*(ctx: JSContext; this_obj: JSValueConst; prop: JSAtom):
  JSValue
proc JS_GetPropertyStr*(ctx: JSContext; this_obj: JSValueConst;
  prop: cstringConst): JSValue
proc JS_GetPropertyUint32*(ctx: JSContext; this_obj: JSValueConst; idx: uint32):
  JSValue

proc JS_SetProperty*(ctx: JSContext; this_obj: JSValueConst; prop: JSAtom;
  val: JSValue): cint
proc JS_SetPropertyUint32*(ctx: JSContext; this_obj: JSValueConst; idx: uint32;
  val: JSValue): cint
proc JS_SetPropertyInt64*(ctx: JSContext; this_obj: JSValueConst; idx: int64;
  val: JSValue): cint
proc JS_SetPropertyStr*(ctx: JSContext; this_obj: JSValueConst; prop: cstring;
  val: JSValue): cint
proc JS_HasProperty*(ctx: JSContext; this_obj: JSValueConst; prop: JSAtom): cint
proc JS_IsExtensible*(ctx: JSContext; obj: JSValueConst): cint
proc JS_PreventExtensions*(ctx: JSContext; obj: JSValueConst): cint
proc JS_DeleteProperty*(ctx: JSContext; obj: JSValueConst; prop: JSAtom;
  flags: cint): cint
proc JS_SetPrototype*(ctx: JSContext; obj, proto_val: JSValueConst): cint
proc JS_GetPrototype*(ctx: JSContext; val: JSValueConst): JSValue
proc JS_GetLength*(ctx: JSContext; obj: JSValueConst; pres: var int64): cint

const
  JS_GPN_STRING_MASK* = cint(1 shl 0)
  JS_GPN_SYMBOL_MASK* = cint(1 shl 1)
  JS_GPN_PRIVATE_MASK* = cint(1 shl 2)
  JS_GPN_ENUM_ONLY* = cint(1 shl 3)
  JS_GPN_SET_ENUM* = cint(1 shl 4)

proc JS_GetOwnPropertyNames*(ctx: JSContext;
  ptab: ptr ptr UncheckedArray[JSPropertyEnum]; plen: ptr uint32;
  obj: JSValueConst; flags: cint): cint
proc JS_GetOwnProperty*(ctx: JSContext; desc: ptr JSPropertyDescriptor;
  obj: JSValueConst; prop: JSAtom): cint
proc JS_FreePropertyEnum*(ctx: JSContext;
  tab: ptr UncheckedArray[JSPropertyEnum]; len: uint32)

proc JS_Call*(ctx: JSContext; func_obj, this_obj: JSValueConst; argc: cint;
  argv: JSValueConstArray): JSValue
proc JS_Invoke*(ctx: JSContext; this_obj: JSValueConst; atom: JSAtom;
  argc: cint; argv: JSValueConstArray): JSValue
proc JS_CallConstructor*(ctx: JSContext; func_obj: JSValueConst; argc: cint;
  argv: JSValueConstArray): JSValue
proc JS_CallConstructor2*(ctx: JSContext; func_obj, new_target: JSValueConst;
  argc: cint; argv: JSValueConstArray): JSValue
proc JS_DetectModule*(input: cstringConst; input_len: csize_t): JS_BOOL
# 'input' must be zero terminated i.e. input[input_len] = '\0'.
proc JS_Eval*(ctx: JSContext; input: cstringConst; input_len: csize_t;
  filename: cstringConst; eval_flags: cint): JSValue
# same as JS_Eval() but with an explicit 'this_obj' parameter
proc JS_EvalThis*(ctx: JSContext; this_obj: JSValueConst; input: cstringConst;
  input_len: csize_t; filename: cstringConst; eval_flags: cint): JSValue
proc JS_GetGlobalObject*(ctx: JSContext): JSValue
proc JS_OrdinaryIsInstanceOf*(ctx: JSContext; val, obj: JSValueConst): cint
proc JS_IsInstanceOf*(ctx: JSContext; val, obj: JSValueConst): cint
proc JS_DefineProperty*(ctx: JSContext; this_obj: JSValueConst; prop: JSAtom;
  val, getter, setter: JSValueConst; flags: cint): cint
proc JS_DefinePropertyValue*(ctx: JSContext; this_obj: JSValueConst;
  prop: JSAtom; val: JSValue; flags: cint): cint
proc JS_DefinePropertyValueUint32*(ctx: JSContext; this_obj: JSValueConst;
  idx: uint32; val: JSValue; flags: cint): cint
proc JS_DefinePropertyValueStr*(ctx: JSContext; this_obj: JSValueConst;
  prop: cstring; val: JSValue; flags: cint): cint
proc JS_DefinePropertyGetSet*(ctx: JSContext; this_obj: JSValueConst;
  prop: JSAtom; getter, setter: JSValue; flags: cint): cint
proc JS_SetOpaque*(obj: JSValueConst; opaque: pointer)
proc JS_GetOpaque*(obj: JSValueConst; class_id: JSClassID): pointer
proc JS_GetOpaque2*(ctx: JSContext; obj: JSValueConst; class_id: JSClassID):
  pointer
proc JS_GetAnyOpaque*(obj: JSValueConst; class_id: var JSClassID): pointer

# 'buf' must be zero terminated i.e. buf[buf_len] = '\0'.
proc JS_ParseJSON*(ctx: JSContext; buf: cstringConst; buf_len: csize_t;
  filename: cstringConst): JSValue
proc JS_JSONStringify*(ctx: JSContext; obj, replacer, space0: JSValueConst):
  JSValue
proc JS_NewArrayBuffer*(ctx: JSContext; buf: ptr UncheckedArray[uint8];
  len: csize_t; free_func: JSFreeArrayBufferDataFunc; opaque: pointer;
  is_shared: JS_BOOL): JSValue
proc JS_NewArrayBufferCopy*(ctx: JSContext; buf: ptr UncheckedArray[uint8];
  len: csize_t): JSValue
proc JS_DetachArrayBuffer*(ctx: JSContext; obj: JSValueConst)
proc JS_GetArrayBuffer*(ctx: JSContext; psize: var csize_t; obj: JSValueConst):
  ptr uint8

proc JS_IsArrayBuffer*(obj: JSValueConst): JS_BOOL
proc JS_GetUint8Array*(ctx: JSContext; psize: ptr csize_t; obj: JSValueConst):
  ptr UncheckedArray[uint8]

type JSTypedArrayEnum* {.size: sizeof(cint).} = enum
  JS_TYPED_ARRAY_UINT8C = 0
  JS_TYPED_ARRAY_INT8
  JS_TYPED_ARRAY_UINT8
  JS_TYPED_ARRAY_INT16
  JS_TYPED_ARRAY_UINT16
  JS_TYPED_ARRAY_INT32
  JS_TYPED_ARRAY_UINT32
  JS_TYPED_ARRAY_BIG_INT64
  JS_TYPED_ARRAY_BIG_UINT64
  JS_TYPED_ARRAY_FLOAT16
  JS_TYPED_ARRAY_FLOAT32
  JS_TYPED_ARRAY_FLOAT64

proc JS_NewTypedArray*(ctx: JSContext; argc: cint;
  argv: JSValueConstArray; array_type: JSTypedArrayEnum): JSValue
proc JS_GetTypedArrayBuffer*(ctx: JSContext; obj: JSValueConst;
  pbyte_offset, pbyte_length, pbytes_per_element: var csize_t): JSValue
proc JS_GetTypedArrayType*(obj: JSValueConst): cint
proc JS_SetSharedArrayBufferFunctions*(rt: JSRuntime;
  sf: ptr JSSharedArrayBufferFunctions)

proc JS_NewPromiseCapability*(ctx: JSContext;
  resolving_funcs: JSValueArray): JSValue
proc JS_PromiseState*(ctx: JSContext; promise: JSValueConst): JSPromiseStateEnum
proc JS_PromiseResult*(ctx: JSContext; promise: JSValueConst): JSValue

# is_handled = TRUE means that the rejection is handled
type JSHostPromiseRejectionTracker =
  proc(ctx: JSContext; promise, reason: JSValueConst; is_handled: JS_BOOL;
    opaque: pointer) {.cdecl.}
proc JS_SetHostPromiseRejectionTracker*(rt: JSRuntime;
  cb: JSHostPromiseRejectionTracker; opaque: pointer)

# return != 0 if the JS code needs to be interrupted
type JSInterruptHandler* = proc(rt: JSRuntime; opaque: pointer): cint {.cdecl.}
proc JS_SetInterruptHandler*(rt: JSRuntime; cb: JSInterruptHandler;
  opaque: pointer)
# if can_block is TRUE, Atomics.wait() can be used
proc JS_SetCanBlock*(rt: JSRuntime; can_block: JS_BOOL)
# select which debug info is stripped from the compiled code
const JS_STRIP_SOURCE* = cint(1 shl 0) ## strip source code
const JS_STRIP_DEBUG* = cint(1 shl 1) ## strip all debug info including source
                                      ## code
proc JS_SetStripInfo*(rt: JSRuntime; flags: cint)
proc JS_GetStripInfo*(rt: JSRuntime): cint

# set the [IsHTMLDDA] internal slot
proc JS_SetIsHTMLDDA*(ctx: JSContext; obj: JSValueConst)

proc JS_SetModuleLoaderFunc*(rt: JSRuntime;
  module_normalize: JSModuleNormalizeFunc; module_loader: JSModuleLoaderFunc;
  opaque: pointer)
proc JS_GetImportMeta*(ctx: JSContext; m: JSModuleDef): JSValue
proc JS_GetModuleName*(ctx: JSContext; m: JSModuleDef): JSAtom
proc JS_GetModuleNamespace*(ctx: JSContext; m: JSModuleDef): JSValue

# JS Job support
proc JS_EnqueueJob*(ctx: JSContext; job_func: JSJobFunc; argc: cint;
  argv: JSValueConstArray): cint

proc JS_IsJobPending*(rt: JSRuntime): JS_BOOL
proc JS_ExecutePendingJob*(rt: JSRuntime; pctx: var JSContext): cint

type JSSABTab* {.importc.} = object
  tab*: ptr ptr UncheckedArray[uint8]
  len*: csize_t

# Object Writer/Reader (currently only used to handle precompiled code)
const
  JS_WRITE_OBJ_BYTECODE* = (1 shl 0) ## allow function/module
  JS_WRITE_OBJ_BSWAP* = 0 ## byte swapped output
  JS_WRITE_OBJ_SAB* = (1 shl 2) ## allow SharedArrayBuffer
  JS_WRITE_OBJ_REFERENCE* = (1 shl 3) ## allow object references to encode
                                      ## arbitrary object graph
proc JS_WriteObject*(ctx: JSContext; psize: var csize_t; obj: JSValueConst;
  flags: cint): ptr UncheckedArray[uint8]
proc JS_WriteObject2*(ctx: JSContext; psize: var csize_t; obj: JSValueConst;
  flags: cint; psab_tab: ptr JSSABTab; psab_tab_len: ptr csize_t):
  ptr UncheckedArray[uint8]

const
  JS_READ_OBJ_BYTECODE* = (1 shl 0) ## allow function/module
  JS_READ_OBJ_ROM_DATA* = 0 ## avoid duplicating 'buf' data
  JS_READ_OBJ_SAB* = (1 shl 2) ## allow SharedArrayBuffer
  JS_READ_OBJ_REFERENCE* = (1 shl 3) ## allow object references
proc JS_ReadObject*(ctx: JSContext; buf: ptr uint8; buf_len: csize_t;
  flags: cint): JSValue
proc JS_ReadObject2*(ctx: JSContext; buf: ptr uint8; buf_len: csize_t;
  flags: cint; psab_tab: ptr JSSABTab): JSValue
proc JS_EvalFunction*(ctx: JSContext; val: JSValue): JSValue ## instantiate
  ## and evaluate a bytecode function. Only used when reading a script or
  ## module with JS_ReadObject()
proc JS_ResolveModule*(ctx: JSContext; obj: JSValueConst): cint ## load the
  ## dependencies of the module 'obj'. Useful when JS_ReadObject() returns
  ## a module.

# only exported for os.Worker()
proc JS_GetScriptOrModuleName*(ctx: JSContext; n_stack_levels: cint): JSAtom
# only exported for os.Worker()
proc JS_LoadModule*(ctx: JSContext; basename, filename: cstringConst): JSValue

# C function definition
proc JS_NewCFunction2*(ctx: JSContext; cfunc: JSCFunction; name: cstringConst;
  length: cint; proto: JSCFunctionEnum; magic: cint): JSValue
proc JS_NewCFunctionData*(ctx: JSContext; cfunc: JSCFunctionData;
  length, magic, data_len: cint; data: JSValueConstArray): JSValue
proc JS_NewCFunction*(ctx: JSContext; cfunc: JSCFunction; name: cstringConst;
  length: cint): JSValue
proc JS_SetConstructor*(ctx: JSContext; func_obj, proto: JSValueConst)

# C property definition
proc JS_SetPropertyFunctionList*(ctx: JSContext; obj: JSValueConst;
  tab: JSCFunctionListP; len: cint): cint

const JS_NEW_CTOR_NO_GLOBAL* = (1 shl 0) # don't create a global binding
const JS_NEW_CTOR_PROTO_CLASS* = (1 shl 1) # don't create a global binding
const JS_NEW_CTOR_PROTO_EXIST* = (1 shl 2) # the prototype is already defined
const JS_NEW_CTOR_READONLY* = (1 shl 3) # read-only constructor field

proc JS_NewCConstructor*(ctx: JSContext; class_id: cint; name: cstringConst;
  fun: JSCFunction; length: cint; cproto: JSCFunctionEnum; magic: cint;
  parent_ctor: JSValueConst; ctor_fields: JSCFunctionListP;
  ctor_n_fields: cint; proto_fields: JSCFunctionListP;
  proto_n_fields, flags: cint): JSValue

# iterator helpers

proc JS_GetIterator*(ctx: JSContext; obj: JSValueConst; is_async: JS_BOOL):
  JSValue
proc JS_IteratorNext*(ctx: JSContext; enum_obj, method_val: JSValueConst;
  pdone: var JS_BOOL): JSValue
proc JS_IteratorClose*(ctx: JSContext; enum_obj: JSValueConst;
  is_exception_pending: JS_BOOL): cint

# C module definition
type JSModuleInitFunc* = proc(ctx: JSContext; m: JSModuleDef): cint
proc JS_NewCModule*(ctx: JSContext; name_str: cstringConst;
  fun: JSModuleInitFunc): JSModuleDef
# can only be called before the module is instantiated
proc JS_AddModuleExport*(ctx: JSContext; m: JSModuleDef; name_str: cstringConst):
  cint
proc JS_AddModuleExportList*(ctx: JSContext; m: JSModuleDef;
  tab: JSCFunctionListP; len: cint): cint
# can only be called after the module is instantiated
proc JS_SetModuleExport*(ctx: JSContext; m: JSModuleDef;
  export_name: cstringConst; val: JSValue): cint
proc JS_SetModuleExportList*(ctx: JSContext; m: JSModuleDef;
  tab: JSCFunctionListP; len: cint): cint
proc JS_SetModulePrivateValue*(ctx: JSContext; m: JSModuleDef;
  val: JSValue): cint ## associate a JSValue to a C module
proc JS_GetModulePrivateValue*(ctx: JSContext; m: JSModuleDef): JSValue

# debug value output
type
  JSPrintValueOptions {.importc.} = object
    show_hidden {.bitsize: 8.}: JS_BOOL # only show enumerable properties
    raw_dump {.bitsize: 8.}: JS_BOOL # avoid doing autoinit and avoid any
                                     # malloc() call (for internal use)
    max_depth: uint32 # recurse up to this depth, 0 = no limit
    max_string_length: uint32 # print no more than this length for
                              # strings, 0 = no limit
    max_item_count: uint32 # print no more than this count for arrays or
                           # objects, 0 = no limit

  JSPrintValueWrite = proc(opaque: pointer; buf: cstringConst; len: csize_t) {.
    cdecl, raises: [].}

proc JS_PrintValueSetDefaultOptions*(options: ptr JSPrintValueOptions)
proc JS_PrintValueRT*(rt: JSRuntime; write_func: JSPrintValueWrite;
  write_opaque: pointer; val: JSValueConst; options: ptr JSPrintValueOptions)
proc JS_PrintValue*(ctx: JSContext; write_func: JSPrintValueWrite;
  write_opaque: pointer; val: JSValueConst; options: ptr JSPrintValueOptions)
{.pop.} # header, importc

var globalRuntime* {.global.}: JSRuntime

proc `=destroy`*(atom: var JSAtom) =
  JS_FreeAtomRT(globalRuntime, atom)

proc `=sink`*(dst: var JSAtom; src: JSAtom) =
  `=destroy`(dst)
  cast[ptr JSAtomRaw](addr dst)[] = cast[ptr JSAtomRaw](unsafeAddr src)[]

proc `=dup`*(atom: JSAtom): JSAtom {.noinit.} =
  cast[ptr JSAtomRaw](addr result)[] = JS_DupAtomRT(globalRuntime, atom)

proc `=copy`*(dst: var JSAtom; src: JSAtom) =
  `=destroy`(dst)
  cast[ptr JSAtomRaw](addr dst)[] = JS_DupAtomRT(globalRuntime, src)

{.pop.} # raises
