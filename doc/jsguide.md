# JavaScript guide

Chawan uses QuickJS for implementing JavaScript, related APIs, and parts of
the browser shell itself.  This document details how this works, as well as
what one should be careful about when working with related code.

Note: this is aimed at people interested in modifying Chawan's code.
If you are looking for the JS command API, check [**cha-api**](api.md)(7)
instead.

## WebIDL

Major browsers tend to use WebIDL for binding generation.  In Chawan
however, we use Nim macros as a more ergonomic and powerful alternative.
That being said, you should always consult the relevant
[standards](hacking.md#resources) when implementing interfaces.

The WebIDL *interface* concept is mostly identical to Chawan's *class*,
which in turn is built upon QuickJS's `JSClass` feature.  Usually, our
documentation uses *class* when talking about the implementation, and
*interface* when talking about the user-facing concept, but it's not 100%
consistent.

## JS types

A JS type must be defined as follows:

```nim
import js/jsref

type
  MyClass = JSRef[MyClassObj]

  MyClassObj = object of JSRootObj
    someField: int

  # or, if not inherited:
  MyClassObj = object
    someField: int
```

Constructing such an object is performed using the `jsNew` template:

```nim
jsClassDef(MyClass): # see below for jsClassDef
  proc newMyClass(ctx: JSContext): MyClass {.jsctor.} =
    let obj = ctx.jsNew MyClassObj(
      someField: 1234
    )
    if obj != nil: # obj may be nil
      obj.initialize()
    obj
```

`jsNew` must be invoked on a `JSContext` parameter.  In general, you
will want to use a `ctx` parameter in `jsctor`, and `this.realm` in other
function types; see the [Realms](#realms) section for details.

Note that in theory, `jsNew` may return a `nil` pointer.  (In practice,
it currently never does, but I am considering a "memory limit" config
option which would make it possible.)  Accordingly, returning `nil` from a
constructor throws an OOM exception.

Also note that, due to an implementation detail, a `jsmark` hook (detailed
[below](#jsmark-mark-functions)) can run *before* the class object is
assigned to the pointer.  The practical consequence is that if your object
owns any `ref` fields with `JSValue`s to mark, `jsmark` *must* first check
if the `ref` is nil before marking any sub-fields.

## Implementing interfaces

Interfaces are implemented using the `jsClassDef` macro.  Example:

```nim
jsClassDef(Node):
  jsextends EventTargetDef

  proc firstChild(this: Node): Node {.jsfget.} =
    # ...

  proc lastChild(this: Node): Node {.jsfget.} =
    # ...

  proc cloneNode(ctx: JSContext; this: Node): Node {.jsfunc.} =
    # ...
```

The macro will produce a function wrapper for each pragma-annotated
function, and store the result in the `NodeDef` variable (i.e., the type
name and then `Def`).  Some variants are:

* `jsClassNameDef`: same as `jsClassDef`, but the JS interface's name will
  be a string you supply instead of the Nim type's name.  Useful if
  the interface's name would clash with another commonly used Nim type
  (e.g., `File`).

* `jsPublicClassDef`: same as `jsClassDef`, but the result is "public",
  i.e., you can use it from another module.

* `jsPublicClassNameDef`: combination of the above two.

* `jsNamespaceDef`: creates a WebIDL namespace.  This is just an object
  with a bunch of static functions (`.jsstfunc`).

* `jsClassRaw`: creates a "raw" class that isn't bound to a specific Nim
  type.  It can be used without setting an opaque Nim pointer at all, or by
  setting any other arbitrary pointer.

  Note that this is very hard to use correctly, because JavaScript
  can usually hold any type longer than its parent.  For example, if
  you're holding an unrelated `JSRef` in an instantiated class, you'll
  probably want to store the pointer from `JS_DupForeignObject`, and
  then `JS_FreeForeignObjectRT` inside `.jsfin` (don't forget `.jsmark`
  either).

  Also note that a raw class derived from a non-raw class behaves like a
  non-raw class.  This behavior is subject to change.

After declaring such a class, you also have to register it.
This is typically done inside an `add[...]Module` procedure, such as:

```nim
proc registerEventModule(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(EventDef)
  ?ctx.registerClass(UIEventDef)
  # ...
  ok()
```

Always make sure that parent interfaces are registered before their
children; if you fail to do so, `registerClass` will assert.

For registering namespaces, use `registerNamespace`.

Sometimes, it is useful to derive two unrelated WebIDL interfaces from
the same parent Nim object.  For example, `HTMLCollection` and
`HTMLAllCollection` have similar behavior, and are both derived from
`Collection`.  Still, this is just an implementation detail, and we don't
actually want to expose `Collection` to the web.

In such classes, use `registerFakeClass`, which the runtime treats as
a class on the Nim side, but from the JS side, it will look as if the
prototype were the class's prototype.  Such classes must be treated as
"abstract", i.e., you shouldn't instantiate the class itself with `jsNew`,
only derived classes.

### Commands & function pragmas

It is possible to define getters, setters, functions, etc. inside a
`jsClassDef` either by issuing a `js[...]` *command*, or by defining a
procedure with a `.js[...]` pragma attached (as seen above).

Commands look like this:

```nim
jsClassDef(TreeWalker):
  jsextends CollectionLikeDef

  jsget TreeWalker, root
  jsget TreeWalker, whatToShow
  jsget TreeWalker, filter
  jsgetset TreeWalker, currentNode
```

Currently implemented commands are:

* `jsextends` denotes the parent class's definition object.

* `jsget`, `jsset`, `jsgetset` generate a setter, getter, or both for
  an object field.  For now, both the type and the field must be declared.
  (TODO at the moment this is 100% redundant...)

  It is possible to expose a field under a different name by passing three
  or more string parameters, e.g.

  ```nim
  jsget MouseEvent clientX, "clientX", "x"
  ```

  In this case, the field `clientX` is made accessible through the getter
  `clientX` as well as `x`.

* Finally, `jsufget` declares a field with a
  [`LegacyUnforgeable`](#the-legacyunforgeable-property) name.

For implementing anything more complex, you'll have to use a procedure with
a pragma.

### jsfunc, jsstfunc: functions

The simplest pragma is `.jsfunc`.  This marks the procedure as a member
of the JS interface associated with the first parameter's type.

Example:

```nim
jsClassDef(TreeWalker):
  proc parentNode(this: TreeWalker): Opt[Node] {.jsfunc.} =
    var node = this.currentNode
    # ...
    ok(node)
```

This will result in a function `parentNode()` being defined on
`TreeWalker`.  Using a different name for the JS function than the Nim
procedure is also possible:

```nim
jsClassDef(TreeWalker):
  proc parentNodeImpl(this: TreeWalker): Opt[Node] {.jsfunc: "parentNode".} =
    var node = this.currentNode
    # ...
    ok(node)
```

The first parameter of a `jsfunc` must either be of the interface's type
itself, one of its parents, or JSValueConst.  Whatever this may be, the
object is nonetheless guaranteed to have a class id associated with the
interface defined.

Subsequent parameters may be of any type supported by `toJS`.  (If a type
isn't supported, you can implement a converter yourself.)

It is also possible to insert a "zeroeth" parameter to get a reference to
the current JS context.  This is useful if you want to access state global
to the JS context without storing a backreference to the global object:

```nim
jsClassDef(TreeWalker):
  proc parentNode(ctx: JSContext; this: TreeWalker): Opt[Node] {.jsfunc.} =
    var node = this.currentNode
    # do something with ctx...
    ok(node)
```

Note: `ctx` corresponds to what ECMA-262 calls the "current realm".
Sometimes you may need "relevant realm" instead, which you can get by
calling `this.realm`.  See [Realms](#realms) for details.

TODO: really the ctx should be the second parameter so it doesn't mess with
UFCS.

A variant of `jsfunc` is `jsstfunc`; this generates a static function for
which no `this` value is generated.

It is also possible to use `varargs` in `.jsfunc`s:

```nim
jsNamespaceDef(console):
  proc log(ctx: JSContext; ss: varargs[JSValueConst]) {.jsstfunc.} =
    discard # can be called like `console.log("a", "b", "c", "d")`
```

Only `JSValueConst` varargs are supported.

### jsctor: constructors

The `.jsctor` pragma is used to define a constructor for a specific
type:

```nim
jsClassDef(CustomElementRegistry):
  proc newCustomElementRegistry*(ctx: JSContext): CustomElementRegistry
      {.jsctor.} =
    ctx.jsNew CustomElementRegistryObj(scoped: true)
```

`.jsctor`, like other pragmas, supports the same "zeroeth" JSContext
parameter as [jsfunc](#jsfunc-jsstfunc-functions), which is useful when the
global object is needed for resource allocation.

### jsfget, jsfset: custom property reflectors

The `.jsfget` and `.jsfset` pragmas can be used to define custom
getter/setter functions.

Like `jsget` and `jsset` commands, they appear as regular getters and
setters in JS.  However, instead of automatically reflecting a property,
`.jsfget` and `.jsfset` allows you to write custom code to handle property
accesses.

Example:

```nim
jsClassDef(Attr):
  proc value(attr: Attr): string {.jsfget.} =
    return attr.data.value

  proc setValue(ctx: JSContext; attr: Attr; ds: DOMString) {.
      jsfset: "value".} =
    attr.ownerElement.setAttr(ctx, attr.data.name.view(), ds)
```

### Magic functions

`.jsmfget`, `.jsmfset` and `.jsmffunc` used to declare magic functions.
The idea is that for functions with different names that behave similarly,
we don't necessarily need yet another function declaration, instead we get
passed a 16-bit value used to discriminate between the functions.

The magic parameter always comes after the `this` parameter.  e.g.,

```nim
jsClassDef(HTMLTableElement):
  proc createTableChild(ctx: JSContext; this: HTMLTableElement;
      tagType: TagType): Element {.jsmfunc("createCaption", ttCaption),
      jsmfunc("createTHead", ttThead), jsmfunc("createTBody", ttTbody),
      jsmfunc("createTFoot", ttTfoot).} =
    # simplified for demonstration purposes
    var element = this.asParentNode.findFirstChildOf(tagType)
    if element == nil:
      element = this.asNode.document.newHTMLElement(tagType).asElement
      if element != nil:
        this.asParentNode.insert(element.asNode, nil, ctx)
    return element
```

### The LegacyUnforgeable property

The pragmas `.jsuffunc`, `.jsufget` and `.jsuffget` correspond to the WebIDL
[`[LegacyUnforgeable]`](https://webidl.spec.whatwg.org/#LegacyUnforgeable)
property.

Concretely, this means that the function (or getter) is defined on
instances of the interface, not on the interface (i.e. object prototype)
as a non-configurable property.  Even more concretely, this means that the
function (or getter) cannot be changed by JavaScript code.

### jsgetownprop, jsgetownpropall, jsgetprop, jssetprop, jsdelprop, jshasprop, jspropnames: magic functions

`.jsgetownprop`, `.jsgetownpropall`, `.jsgetprop`, `.jssetprop`,
`.jsdelprop`, `.jshasprop` and `.jspropnames` generate bindings for magic
functions.  These are mainly useful for collections, where you want to
provide custom behavior for property accesses.

In general, you'll only need `.jsgetownprop` and `jspropnames`, all others
are optimizations.  Sometimes we use `.jssetprop` too but I'm not sure
if it's correct...

On interfaces with the WebIDL
[`[LegacyOverrideBuiltIns]`](https://webidl.spec.whatwg.org/#LegacyUnforgeable)
attribute, use `.jsgetownpropall`.

### jsfin: object finalizers

The `.jsfin` pragma can be used to clean up resources used by objects
at the end of their lifetime.  It is also useful for emulating "weak"
references.

The first parameter must be a JSRuntime, while the second parameter is a
reference to the object in question.  Only one `.jsfin` procedure per
reference type is allowed, but parent `.jsfin` finalizers are inherited.

Do note that `JSRef` and `JSValue` members are automatically collected,
and therefore do not need a `jsfin`.  The exception is `seq[JSValue]`
or more generally, `JSValue`s stored in any sub-object/sub-ref field.

Example:

```nim
jsClassDef(CollectionLike):
  proc finalize(rt: JSRuntime; collection: CollectionLike) {.jsfin.} =
    # remove live collections from the document
    if collection.document != nil:
      let collection = cast[ptr CollectionLikeObj](collection)
      if collection.prev != nil:
        collection.prev.next = collection.next
      else:
        collection.document.liveCollectionsHead = collection.next
      if collection.next != nil:
        collection.next.prev = collection.prev
```

### jsmark: mark functions

`jsmark` assists the QuickJS GC in breaking up cyclic references.  Usually,
`jsClassDef` will generate these automatically for you, except if your
object has a `seq` of `JSValue`s or `JSRef`s, or `JSValue`s/`JSRef`s in an
`object` field.

In such cases, you should define `jsmark` to prevent leaks:

```nim
type
  Collection = JSRef[CollectionObj]

  CollectionObj = object of CollectionLikeObj
    root: Node # this is automatically marked
    snapshot: seq[Node] # Node in a seq, cannot be automatically marked

jsClassDef(Collection):
  jsextends CollectionLikeDef

  proc mark(rt: JSRuntime; this: Collection; markFunc: JS_MarkFunc)
      {.jsmark.} =
    # note: we have to mark objects of Collection, but not the parent
    # class (here, CollectionLikeObj)
    for node in this.snapshot:
      rt.markObj(node, markFunc)
```

Note that the fields `jsmark` automatically finds is a subset of what
`jsfin` automatically does.  The primary reason is that `jsfin` uses ARC's
`=destroy` generator facility, while `jsmark` relies on a macro; while
it would be possible to extend it to support all cases, the resulting
complexity and compilation speed slowdown is not worth it.

Warning: an unmarked `JSRef` type may leak **even if there are no
cycles** if the ref's owner is collected in a cycle.  For example, this
leaks even if the `URL` objects are not exposed to JS but `Example` is:

```nim
type
  Example = JSRef[ExampleObj]

  ExampleObj = object
    urls: seq[URL]

jsClassDef(ExampleObj):
  proc newExample(ctx: JSContext; urls: openArray[URL]): Example {.jsctor.} =
    ctx.jsNew ExampleObj(urls: @urls)
```

The reason is that during cycle collection, the GC defers freeing objects
whose refcount reaches zero as they would be put in the zero refcount list
by the mark function anyway, but obviously this only works if the mark
function reaches all objects (which never happens here).

Warning 2: `JSRef` refcounting operations *must* be avoided inside
`jsmark`.  This obviously means things like `let a = this.a` are
forbidden; less obviously, a lot of iterators copy:

* `array[n, JSRef[T]]` - iterate using `myitems` instead (note: this is not
  necessary with `seq`, only `array`)
* linked lists - these you'll have to cast to `ptr` I'm afraid
* various modules in the standard library, in particular `std/tables`
  (but `std` is generally best avoided anyway)

---

## toJS, fromJS

While in many cases it is possible to avoid using `JSValue`s, Chawan does
not go out of its way to completely eliminate them.

In particular, handling `JSValue`s is unavoidable when:

* You want to do something with `eval()`'s result.
* You want to call a callback.
* You want a dynamically typed variable, e.g. for "union" types.

### Opt

`Opt[T]` is used for representing errors using Chawan's result type defined
in `types/opt`.

Typically, it is returned from fromJS as `Opt[void]`.  It is also possible
to return a `Opt[T]` from a bound procedure, making it easy to return error
conditions from procs used both in Nim and JS.  (However, returning a
JSValue is usually more efficient.)

### `null`, `undefined`

By default, `null` is not accepted for types in converters
(e.g. `.jsfunc`).

The conventional way to accept null values for object types is to `import
js/jsnull`, and take `JSNull[T]` as a parameter.  For strings, use `StrNil`
which is a regular `Str` with the default state reserved for a "null" value.

Meanwhile, `undefined` is accepted for any optional parameter, e.g.

```nim
proc foo(a: MyObject; b = 3) {.jsfunc.} =
  # may be called as a.foo() and then you get "3" as b's value
```

For enums, you can create a `distinct` integer type with separate
converters that reserves a separate value for `null`.  The same approach is
used for accepting `undefined`.

Finally, for one-off cases it may be easier to just give up on type-safety
and use `JS_IsNull`/`JS_IsUndefined` directly.

### Using `JSValue`

In general, it is recommended to use `JSValueTraced` instead of `JSValue`,
because it's less error-prone (as you don't have to call `JS_FreeValue`).
When calling a procedure that takes `JSValueConst`, use `value.vc`.
For procedures taking `JSValue`, use `value.toJSValue()`.  (The latter
`sink`s the `JSValueTraced`, so it won't result in redundant refcounting
operations.)

`JSValueTraced` also has the variants `JSObject`, `JSCallback`, etc.
Besides type safety, they also have the benefit that they take less memory
to store - `JSValue` is two machine words, but `JSObject` fits into one
word, because it doesn't store the tag.

Note that `nil` is not a valid state for `JSObject`.  For a `JSObject` that
allows `null` too, use `JSObjectNil`.  For returning a `JSObject` or an
exception state, use `JSObjectErr`.

### Using raw JSValues

When passing around raw `JSValue`s, make sure you reference/unreference
appropriately using the `JS_DupValue` and `JS_FreeValue` functions from
QuickJS.  (When you only have access to a `JSRuntime`, use `JS_FreeValueRT`
and `JS_DupValueRT` instead.)

`JSValueConst` is a distinct subtype of `JSValue` that indicates that the
value will be free'd by the caller.  In contrast, procedures that take a
non-const `JSValue` are expected to take ownership of said JSValue and
eventually free it.  This behavior is similar to Nim's `sink` keyword.

To get raw `JSValue`s in `.jsfunc` (or similar) bound functions, set the
desired parameter's type to `JSValueConst`.

Since JSValues need a JSContext to do anything useful, you'll want to set
the first parameter of such functions to a `JSContext` type; this passes
the current JSContext on to the bound function.  See
[above](#jsfunc-jsstfunc-functions) for details.

Warning: a footgun exists when `JS_Call`ing `JSValue`s stored in an
object.  E.g.,

```nim
type
  EventListener = ref object
    callback: JSValue

proc invoke(ctx: JSContext; listener: EventListener; event: Event): JSValue =
  # simplified for demonstration purposes
  let jsTarget = ctx.toJS(event.currentTarget)
  if JS_IsException(jsTarget):
    return jsTarget
  let jsEvent = ctx.toJS(event)
  if JS_IsException(jsEvent):
    JS_FreeValue(ctx, jsTarget)
    return jsEvent
  # horrible bug!
  let argv = [jsTarget, jsEvent]
  let ret = JS_Call(ctx, listener.callback, argv.toJSValueConstArray(), 2)
  JS_FreeValue(ctx, jsTarget)
  JS_FreeValue(ctx, jsEvent)
```

Here, the call is **incorrect**.  The reason is that QuickJS *borrows*
`listener.callback`, so if the callback removes `listener` (e.g., with
removeEventListener), then you're suddenly looking at memory corruption.

This can be avoided by storing the callback as `JSCallback` and using
the `ctx.call(callback, ...)` wrapper (from `js/jsutils`) instead.
The reason is that `call` dup's the callback before calling, so it is
guaranteed to remain valid.

### JSAtom

QuickJS has its own string interning facility called `JSAtom`.  Currently
this is distinct from Chawan's string interning facility called `CAtom`,
but they might be merged in the future.

A `JSAtom` is manually refcounted on the QuickJS side, with callee-cleanup
semantics.  In Chawan's bindings however, it is attached a set of Nim hooks
that automate this, so you don't have to bother with JS_FreeAtom etc. so
long as you're writing Nim code.

(This is a deviation from how we handle `JSValue`; ideally, `JSValue`
should be automatically refcounted too in the future for improved safety.)

### Using toJS

```nim
proc toJS[T](ctx: JSContext; val: T): JSValue
```

The `jsClassDef` macro uses the overloaded `toJS` function to convert bound
function return values to JS values.  This can be called by user code too
by importing `js/tojs`.

`JSValue`s you get from toJS are owned by you, so you should call
`JS_FreeValue` on these when you no longer need them.

The `tojs` module also includes some other convenience functions:

* `defineProperty`, `definePropertyC`, `definePropertyE`,
  `definePropertyCW`, `definePropertyCWE`: simple wrappers around
  `JS_DefineProperty*` functions from the QuickJS API.

  The `C`, `E`, `CW`, `CWE` represent the "configurable", "enumerable",
  and "writable" flags of the property.

  Warning: like in QuickJS, these functions *consume* a JSValue; that
  is, if you pass a JSValue, then the function will call `JS_FreeValue`
  on it.

* `newFunction`: creates a new JavaScript function.  `args` is a list of
  parameter names, `body` is the JavaScript function body.

* For some primitive values, a `toJSConst` variant exists which works like
  `toJS` but returns a `JSValueConst`.  `toJSConst` never allocates, and
  therefore a) cannot return `JS_EXCEPTION` b) the result does not have to
  be freed.

### Using fromJS

```nim
proc fromJS[T](ctx: JSContext; val: JSValueConst; res: var T): FromJSResult
```

`fromJS` converts QJS `JSValue`s into Nim values.  The default converters
reside in `js/fromjs`.

On success, `fromJS` fills `res` and returns `fjOk`.

On failure, `res` is set to an unspecified value, a QuickJS exception is
thrown (typically a `TypeError`), and `fjErr` is returned.

Passing `JS_EXCEPTION` to `fromJS` is invalid.

### Custom type converters

It is possible to add custom `fromJS` and `toJS` overloads for any type.
In most cases, these should be scoped to the module where you need them,
and only exported if the types are converted from/to JS in other modules
too.

### Realms

In JavaScript, a "realm" corresponds to a global object and the built-in
functions it comes with.  This means that, in principle, there could be
more than one global object accessible to one website - for now, this is
*not* true in Chawan, but it will be in the future once we implement
frames.

Notably, there is a 1:1 correspondence between Realms (JSContext), global
objects (Window), and "environment settings".  Each JSContext also has
a helper `JSContextOpaque` which saves necessary values at startup which
QuickJS lacks an API to retrieve.  Further, the spec calls a collection of
"realms" with access to each other an "agent"; this is represented in
QuickJS by the `JSRuntime` type.

The `ctx` parameter automatically passed to a `.jsfunc` etc. represents
the "current realm".  Additionally, each `JSRef` holds a strong reference
to its "relevant realm" (aka \[\[Realm\]\] slot), which is accessible by
calling `this.realm`.  Beware that the result is not reference counted and
is therefore only valid as long as `someObj` is valid too.

For object creation with `jsNew`,

* if defined in the spec, use that realm
* if you're allocating a DOM node, use the initial owner document's realm
  (`document.realm` - note that this is *not* updated when a document
  from another realm adopts the node)
* if you're in a constructor, use the "current realm" (`ctx` param)
* otherwise, use the `this` value's "relevant realm" (`this.realm`)

Interestingly, a JS-created object (aka `JSObject`, usually in a
`JSValue`) does *not* have a realm field unless it's a function in
ECMA-262 (and therefore QuickJS), but WebIDL refers to it anyway.  At the
moment we deal with this by simply using the current realm and hoping for
the best, but this might have to be fixed eventually.  (I *think* it only
matters in `jsutils.callUserObject` aka "call a user object operation".)

---

## Debugging

If you hope to figure out anything you'll want to use `make TARGET=debug`.
Besides showing a Nim stack trace, this will also dump leaked GC objects
when a buffer is closed or the browser ends.  (Note that buffer leak
information is swallowed if you simply press `q`.)

`make TARGET=asan` may help with memory errors too, although it is
significantly slower than `TARGET=debug`.

Some other useful flags are defined in QuickJS.  The simplest way to
enable these is to uncomment them in `lib/quickjs/quickjs.c`:

* FORCE_GC_AT_MALLOC: forces a GC before each JS object allocation.
  Useful to stress test init, but very slow.
* JS_MALLOC_LARGE_BLOCKS_ONLY: QuickJS has a custom malloc that is very
  fast, but also interacts poorly with valgrind and is generally more
  forgiving with UAFs.

---

## Implementation

The main difficulty here is creating a memory model that allows three types
of references: JS only, Nim only, and JS + Nim.

So the core idea we use is to have a single refcount in *all three cases*.
QuickJS and its cycle collector only sees a bound object as one object, so
no cycle collection must be done in the default case, and even with cycle
collection, pairing objects is trivial.

### ARC

Chawan uses the *ARC* Nim memory manager.  The ORC cycle collector is
not enabled, meaning `ref`s are reference counted, but cycles between
`ref`s have to be broken up manually.

For inherently cyclic graphs (pretty much every JS API), we instead
use the custom `JSRef` type.  This is implemented using Nim's [lifetime
hooks](https://nim-lang.org/docs/destructors.html), and a QuickJS patch to
support *foreign objects*.

### Foreign objects

A *foreign object* is a QuickJS GC object type.  Every Nim type exposed to JS
is allocated using the QuickJS GC, and wrapped in a `JSForeignObject`
header that includes

* The class id (`JSClassID`).
* A pointer to either the foreign object itself (a self-reference), or to a
  `JSObject`.  (In practice, this is optimized out, see below.)
* A reference to the `JSContext` the object was created in (its
  [realm](#realms)).

When converting the foreign object to a JSValue, it is checked if the
pointer is a `JSObject *`.  If yes, we simply dup and return that pointer.

Otherwise, we create a new `JSObject`, transfer the `JSForeignObject`'s
reference count to that, and finally remove the `JSForeignObject` from
the GC.

This means the opaque pointer always points to an active GC object whose
reference count represents the number of active JS *and* Nim references to
the object.  Once this reference count reaches zero, the class finalizer
is called using a `JSValue`:

* If there is a corresponding `JSObject` (i.e., the object was ever used
  in JS), the passed `JSValue` is of `JS_TAG_OBJECT`.  The foreign object
  is retrieved by calling `JS_GetOpaque`.
* Otherwise, the passed `JSValue` is of `JS_TAG_FOREIGN_OBJ`.  The foreign
  object is the JSValue's pointer.

The finalizer invokes a chain of functions which first run any operations
defined in `jsfin` and then call `=destroy` (or JS_FreeValueRT) on the
object's fields.  `gc_mark` works similarly, except we call the
appropriate mark functions on the object's fields.

Note: the above description mentions a reference to the corresponding
`JSObject` and the realm (a `JSContext`).  In practice, we optimize these
out.

First, a `JSForeignObject` attached to a `JSObject` does not participate
in the GC (only its `JSObject` does), hence its GC header always has two
NULL pointers.  In this case, the `JSObject` is stored in the `next`
field, and the `prev` field is left as NULL.

In contrast, a `JSForeignObject` not attached to a `JSObject` *does*
participate in the GC, so we know that both fields in its
`JSGCObjectHeader` are non-NULL.  The two cases are distinguished by
checking the `prev` field for NULL.

For the realm, we employ a sort of pointer compression so that it fits
into 16 bits next to the `JSClassID`: every `JSContext` is stored in
the `JSRuntime`'s `context_array`, and we refer to the creating realm
indirectly by pointing to its index in this array.

### JSRef

As mentioned above, the `JSForeignObject`s are automatically refcounted in
Nim using `JSRef`.  While its use is mostly straightforward, there are some
caveats.

First, `JSRef` is implemented using `distinct`.  The benefit is that this
compiles to a C pointer, so the compiler gets as much type information as
it can, without having to generate a million structs for each and every
object.

The drawback is that `distinct` is a bit finnicky, here's how we work
around that...

#### Conversions

A generic `distinct` cannot borrow the `.` operator, so an alternative
solution is needed.  An easy way is to use the `experimental:dotOperators`
feature with the following template:

```nim
template `.`[T](r: JSRef[T]; field: untyped): untyped =
  convertToPtr(r).field
```

The problem here is `convertToPtr`.  There are two ways to convert a
variable `r` of `JSRef[T]` to `ptr T`.

1. `(ptr T)(r)`
2. `cast[ptr T](r)`

The catch is that both are glitched in their own exciting way.

First, when `(ptr T)(r)` *converts* the object to a `ptr T`, it also
removes any `=destroy` hooks to be called.  That doesn't sound so bad until
you consider:

```nim
proc firstChild(r: Node): Node =
  # simplified for demonstration purposes
  r.internalFirst

proc insert(a, b, c: Node) =
  # ...
  a.firstChild.parentNode = a
  # ...will be transformed into
  # (ptr T)(a.firstChild).parentNode = a
```

This is transformed into:

```nim
proc firstChild(r: Node): Node =
  cha_jsDup(r.internalFirst)

proc insert(a, b, c: Node)
  (ptr T)(a.firstChild).parentNode = a
```

i.e., firstChild is never unref'd, we get a leak.

`cast[ptr T](r)` behaves better, but it has the issue that Nim will not
consider it an access to `r` itself..  e.g.,

```nim
proc restart(builder: ChaDOMBuilder) =
  let document = newDocument(builder.document.url)
  let window = builder.document.window
  document.window = window
  window.document = document
  # ...
```

gets transformed into

```nim
proc restart(builder: ChaDOMBuilder) =
  let document = newDocument(cast[ptr DocumentObj](builder.document).url)
  var window = cha_jsDup(cast[ptr DocumentObj](builder.document).window)
  cast[ptr DocumentObj](document).window = move(window)
  cast[ptr DocumentObj](window).document = document
```

and since `window` got moved, the `document` assignment is now directed to
the zero page.  See [bug report](https://github.com/nim-lang/Nim/issues/26123).

Luckily, most of the damage can be backwards-compatibly undone by a macro:
if there was a call, the value could not have been derived from a local,
so cast.  For other expressions, we know that we aren't responsible for
decref, so convert.

This is, of course, a horrible hack, but as far as I can tell, it works
everywhere.

### JSWeakRef

It is possible to hold memory-safe weak references to `JSRef`s.  The API
works roughly like

```nim
var weak: JSWeakRef[SomeObj]
block:
  let obj = ctx.jsNew SomeObj()
  if obj == nil:
    return JS_ThrowOutOfMemory(ctx)
  useObj(obj)
  weak = obj.toWeak()
  useWeak(weak[])
# obj went out of scope, weak[] now returns nil (this is safe)
chaAssert weak[] == nil
```

Notice that `weak[]` always dereferences to nil once the referred object
is garbage collected.  What happens in the background is that the
`JSForeignObject` keeps track of how many times it is weakly referenced,
and then if its GC'ed with a `weakref_count` > 0, the allocation is
held onto after running the finalizer.  Then, once we access it through
`JS_DerefForeignWeakRef`, it returns NULL if the (strong) `ref_count`
equals zero.  The memory will be collected once `weakref_count` actually
drops to zero.

On one hand, this is useful to speed up cycle collection, as these
references need not be traced by the GC.  On the other hand, one must be
careful when designing object graphs with `JSWeakRef` so that the GC
collecting a weak ref early isn't observable from JS.

For example, using a weak ref is acceptable for `DOMTokenList`:

```nim
type
  DOMTokenList = JSRef[DOMTokenListObj]

  DOMTokenListObj = object of ElementAccessorObj
    toks: DOMTokenArray
    element: JSWeakRef[ElementObj]
```

Note that `element[]` still has to be checked against `nil`, but since we
have a sensible fallback behavior in this case (just update `toks` without
reflecting them on `element`), this is valid.

At the same time, doing the same for `NamedNodeMap` would be **wrong**:

```nim
type NamedNodeMap = object of ElementAccessorObj
  element: JSWeakRef[ElementObj] # <- incorrect
  attrlist: seq[Attr]
```

...because the DOM allows observing the owner element:

```js
const attrs = document.createElement("span").attributes;
/* with a weak ref, the span would be GC'ed immediately, but that's wrong: */
const el2 = document.createElement("div");
el2.setAttribute("a", "b");
attrs.setNamedItem(el2.attributes.removeNamedItem("a"));
console.log(attrs[0].ownerElement.tagName); /* should be SPAN; can't work
                                               with a weak ref */
```

The good news however is that even if you mess it up, the worst that can
happen is a nil dereference.

### Runtime initialization

The order required is:

1. Register the global object's class in the runtime.
2. Register the global object in the context.
3. Register everything else.

Since we treat QJS as a runtime, these steps must run even in buffers that
do not use JavaScript.  However, in those buffers the `JSContext` is set to
a dummy created with `JS_NewContextRaw`, which uses minimal resources.

#### The global object

...is a special case.  We aren't allowed to set the opaque for
`JS_GetGlobalObject(ctx)`, because QuickJS already uses it for storing
global variables.  So we do it in the following way:

* Allocate a new Window foreign object.
* Allocate a dummy `JSObject` with Window's class.  Set this as Window's
  foreign opaque and Window as the dummy object's opaque.
* Finally, define a property on the global object that holds the foreign
  object.  (The property name is a private symbol, so this isn't accessible
  from JS.)
* When converting a `JSValue` to a `JSRef`, special case the global object:
  if the `JSValue` holds the global `JSObject`, then return `Window`
  (stored as `globalObj` in `JSContextOpaque`).
* When converting a `JSRef` to a `JSValue`, do the same, except now check
  for `globalObj` and return `JS_GetGlobalObject(ctx)`.

This will presumably work with frames too, once they are supported.
