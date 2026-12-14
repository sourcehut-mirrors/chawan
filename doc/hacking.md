# Hacking

Some notes on modifying Chawan's code.

## Style

Refer to the [NEP1](https://nim-lang.org/docs/nep1.html) for the basics.
Also, try to keep the style of existing code.

In particular, style of vendored libraries should not be changed unless
upstream is dead.

### General

* Prefer short (but descriptive) names.  Don't copy verbose naming from
  the standard.

* Comment what is not obvious, don't comment what is obvious.  Whether
  something is obvious or not is left to your judgment.

* Do not paste standard prose into the code.  Besides issues of copyright
  and churn when the spec is updated, this encourages blind copy-pasting
  without considering if the spec makes sense at all.  (It is OK to *link*
  to the spec, but that's also prone to link rot so use sparingly.)

  On the other hand, sometimes the spec is needed to explain some
  non-obvious piece of code.  In that case, make it clear that you're
  quoting the spec and abridge the prose if it makes sense.

### Nim style

* Types and constants use PascalCase.  Otherwise, all identifiers are
  camelCase.  Enums are camelCase too, where the first part is an
  abbreviation of the type name, e.g. members of `SomeEnum` start with
  "se".  Nonetheless, we keep style of external C libraries, which is
  often snake_case.

* 80 chars per line (except for URL comments).  No blank lines inside
  procedures (and other code blocks); a single blank line separates two
  procs, type defs, etc.  If your proc doesn't fit on two 24-line screens,
  split it up into more procs instead of inserting blank lines.

  (Occasionally a proc will get larger than two screens, and that's ok,
  but try to avoid it.)

* Use semicolons to separate parameters with different types; commas are
  reserved for separating names belonging to the same type.  E.g.,

  ```nim
  proc foo(p1: int; p2, p3: Str; p4 = true) # Good

  proc bar(p1: int, p2, p3: Str, p4 = true) # Bad
  ```

### C style

Note that most C code included in this repository is from vendored external
libraries like QuickJS; following points only apply to code we own, such
as chaseccomp.

* 80 characters per line.  Indent with 4 spaces (not mixed with tabs).
* Local variable declarations come before their use (a la C89).  The two
  sections have a blank line inbetween.
* Braces go on the same line as the statement, except for functions where
  they go on the next line.
* `if`, `for`, etc. must have braces unless each part fits on a single line.
* Boolean operators (`||` etc.) belong on the same line as the left-hand
  expression.

### JavaScript style

Similar to C style.

* 80 characters per line.  Indent with 4 spaces (not mixed with tabs).
* Prefer `const`/`let` to `var`.
* Braces go on the same line as the statement or function.
* `if`, `for`, etc. must have braces unless each part fits on a single line.
* Boolean operators (`||` etc.) belong on the same line as the left-hand
  expression.

Note: although QJS has an optimizer, compared to that of a static language
it is very limited.  Some ugliness is acceptable if it results in more
efficient code.

### Fixing cyclic imports

In Nim, you can't have circular dependencies between modules.  This gets
unwieldy as the HTML/DOM/etc. specs are a huge cyclic OOP mess.

The preferred workaround is using the foreign function interface:

```nim
# Forward declaration hack
proc forwardDecl(window: Window; x, y: int) {.importc: "cha_$1".}
# in the other module:
proc forwardDecl(window: Window; x, y: int) {.exportc: "cha_$1".} =
  # [...]
```

Don't forget to comment "Forward declaration hack" above.  (Hopefully we
can remove these once Nim supports cyclic module dependencies.)

## Features to avoid

List of Nim features/patterns that sound like a good idea but aren't, for
non-obvious reasons.

### `string`

Instead of `system.string`, Chawan uses `Str` from `utils/cowstr`, which
has copy-on-write semantics and can hold references to QuickJS strings
without copying.

The main difference from `system.string` is that `Str` does not double as
a string-builder.  Instead, you'd normally use the separate `Growbuf` type
to construct a `Str`, like so:

```nim
var buf = initGrowbuf()
for it in foo:
  buf &= it
let res = buf.toStr() # creates a `Str`
# ...
```

Often times it's also possible to build a `Str`/`Growbuf` in-place
using `initStrM` and `initGrowbufM`.  These take a variable amount of
parameters that are concatenated in the end:

```nim
let s = initStrM("Count: ", num, ", char: ", c, " other str: ", s2")
var buf = initGrowbufM('(', name)
buf &= ...
```

While `Str` is copy-on-write, `Growbuf` isn't; copying the latter is only
possible by passing a `Growbuf` to `initGrowbuf`.

Finally, initialization from string literals is special-cased so that it
points to the original string in the ROM.  To construct a `Str` from a
literal, use `str`:

```nim
foo(str("abcdef"))
```

### Exceptions

Avoid at all costs.  If a standard library procedure throws, do not use it.
Also avoid `try...finally` (even without `except`).

For own procs, use Result/Opt instead.  For large objects this may result in
excessive copying; to avoid inefficient code, either make them `ref` or use
manual RVO:

```nim
proc blah(input: int; output: var BigObject): Opt[void] =
  if input < 0:
    return err()
  output = BigObject(...)
  ok()
```

In new modules, always specify:

```nim
# This is an example module.
# After any header comments, but before imports:

{.push raises: [].}

import ...

# At the end of the file:
{.pop.} # raises: []
```

### Implicit initialization

Usually, the correct way to create an object is:

```nim
let myObj = MyObject(
  param1: x,
  param2: y
  # if there's e.g. a param3 too, it's OK to leave it out and let it be
  # default initialized.
)
```

For primitive types, just set them to 0, "", etc.

As a special case, implicit initialization is recommended for arrays:

```nim
var buf1: array[1234, char] # when you need 0-initialization
var buf2 {.noinit.}: array[1234, char] # when you don't need 0-initialization
```

Note that the second example is unsafe and doesn't work with GC'ed types,
so don't use it unless you know what you're doing.

### `.cursor`

`.cursor` applied to object members is broken for custom types on Nim
2.0.0.  For storing weak references, use `JSWeakRef` instead (or `ptr` if
you must, but that's rarely needed).

For local variables, `.cursor` is fine, but it's nevertheless unsafe, so
try to avoid it if possible.

### `.union`

This is C's untagged union, as such it is inherently unsafe (for example,
its fields may not refer to GC'ed memory).  In most cases you'll want to
use a `case` object instead.

On the other hand, `.union` is required for some optimizations.  In such
cases, always add `unionHook` before any other procedures:

```nim
type MyUnion {.union.} = object
  # blah...

unionHook(MyUnion)
```

This is a workaround for a [compiler
bug](https://github.com/nim-lang/Nim/issues/25236) affecting Nim versions
up to & including 2.2.8.

### `func`, `.noSideEffect`

These introduce function coloring for little to no benefit.

Just use `proc` without `.noSideEffect`.

### Closures

A closure is an anonymous `proc` that uses ("captures") variables in its
wrapper `proc`.  These introduce implicit GC'ed environments which are
often wasteful, and combined with JS they are an easy way to produce memory
leaks.

To enforce this rule, `proc` variables or members always have a `nimcall`
(or `cdecl`) pragma.  The environment can be passed explicitly, e.g.:

```nim
type
  FooCallback = proc(foo: Foo; opaque: RootRef) {.nimcall, raises: [].}

  Foo = ref object
    callback: FooCallback
    opaque: RootRef # add an explicit environment like this if needed
```

### Globals

In most cases, context-style objects should be preferred.  Nevertheless,
globals are acceptable if the following circumstances are fulfilled:

1. Creating multiple instances of the variable makes no sense in a single
   process.
2. Passing the variable everywhere would be extremely tedious, wasteful,
   or straight up impossible (e.g. signal handlers).

Examples are interning maps (which exist to dedupe immutable objects) and
QuickJS class ids (which by design are shared across runtimes).

Globals should always be tagged with the `.global` pragma, even in the
global scope:

```nim
var myVariable {.global.}: int
```

### Standard library

For most std modules, Chawan has its own counterparts in the utils
directory:

* `std/strutils`, `std/unicode` -> `utils/twtstr`, `utils/cowstr`
* `std/os` -> `utils/chaos`
* `std/hashes` -> `utils/chahash`
* `std/tables` -> `utils/tabutil`
* `std/assertions` -> `utils/assert`

There are several reasons for not using std: poor performance from using
old idioms, unpredictable backwards-compatibility, code bloat, and bugs.

This doesn't mean using std is /forbidden/ (at least not yet), there are
still many modules for which we don't have (or need) custom counterparts.
The only rule is that when you *do* use std, you should prefix the imports
with `std/`, e.g.:

```nim
import algorithm # bad
import std/algorithm # good
```

### `converter`

Avoid, it slows down the compiler to a crawl.

## Tips for writing fast code

Generally, do the simplest thing that works.  But for a browser, it's
often important that the result is also fast, so here are some tricks.

### Reducing copies

`substr` and `x[n..m]` copies. Try to use `toOpenArray` instead, which is a
non-copying slice.  (Obviously, you should use `substr` if you *need* to
copy.)

For `ref`, `JSRef` and `Str`, the assignment operator `=` just increases a
reference count.  For other types however, it *copies* the object;
notably, this includes non-ref `object`s and `seq`s.

If you're copying a large object a lot, you may want to set its type to
`ref`.  Also, the `move` statement is useful when copying values out of an
object; note that this zeroes out the original value, so it's safe to use.

Beware of `pairs` on sequences of objects; it copies.  Use `mypairs` if you
don't need mutation, `mpairs` if you do:

```nim
proc foo(objs: openArray[SomeObj]) =
  for i, obj in objs: # Bad. this copies. obj's type is "SomeObj".
    obj.bar(i)
  # import utils/twtstr to use mypairs.
  for i, obj in objs.mypairs: # OK, doesn't copy. obj's type is "lent "SomeObj".
    obj.bar(i)
  for i, obj in objs.mpairs: # OK, doesn't copy. obj's type is "var SomeObj".
    obj.i = i
```

Similarly, the regular `items` on `array`s copies; use `myitems` instead.

### Object layout

Nim does not optimize object layout for you, so it's useful to familiarize
yourself with how alignment works.  First, take a look at the following
(bad) example:

```nim
type Foo = ref object
  color: uint32 4 bytes
  len: int # 8 bytes
  invalid: bool # 1 byte
  next: Foo # 8 bytes
```

Intuitively one would think the total size is 4 + 8 + 1 + 8 = 21 bytes.
But in fact, on a 64-bit CPU this is turned into something like

```nim
type Foo = ref object
  color: uint32 # 4 bytes
  padding: array[4, uint8] # 4 bytes
  len: int # 8 bytes
  invalid: bool # 1 byte
  padding2: array[7, uint8] # 7 bytes
  next: Foo # 8 bytes

echo sizeof(Foo()[]) # 32
```

Without this, e.g. `len` and `next` would have to be accessed at an
address that starts at 4/13 bytes, but CPUs aren't very good at that (some
do it slowly, some refuse to do it at all).  So the compiler helps us out
by stuffing the object with padding, but now it's larger than it needs
to be.

The solution is to move small fields near each other:

```nim
type Foo = ref object
  len: int
  next: Foo
  color: uint32 # 4 bytes
  invalid: bool # 1 byte
  # padding of 3 bytes

echo sizeof(Foo()[]) # 24
```

With this we won 8 bytes per object.  Now, say we add a couple more flags:

```nim
type Foo = ref object
  len: int
  next: Foo
  color: uint32 # 4 bytes
  invalid: bool # 1 byte
  hover: bool # 1 byte
  focus: bool # 1 byte
  readonly: bool # 1 byte
  writeonly: bool # 1 byte
  # padding of 7 bytes

echo sizeof(Foo()[]) # 32
```

The problem now is that these flags are really just a single bit, but
we're wasting an entire *byte* on them.  Luckily, Nim has a convenient
solution for this:

```nim
type FooFlag = enum
  ffInvalid, ffHover, ffFocus, ffReadonly, ffWriteonly

type Foo = ref object
  color: uint32 # 4 bytes
  flags: set[FooFlag] # 1 byte (compiles to a bit field)
  # padding of 3 bytes
  len: int
  next: Foo

echo sizeof(Foo()[]) # 24
```

And we saved 8 bytes again.

## Debugging

Note: following text assumes you are compiling in debug mode, i.e.
`make TARGET=debug`.

### The universal debugger

"eprint x, y" prints x, y to stderr, space separated.

Normally you can view what you printed through the `M-c M-c` (type
`ESC` then `c`, twice) console.  Except when you're printing from the
pager, then do `cha [...] 2>a` and check the "a" file.

Sometimes, printing to the console triggers a self-feeding loop of printing
to the console.  To avoid this, disable the console buffer:
`cha [...] -o start.console-buffer=false 2>a`. Then check the "a" file.

You can also inspect open buffers from the console.  Note that you must run
these *before* switching to the console buffer (i.e. before the second M-c),
or it will show info about the console buffer.

* `pager.process`: the current buffer's PID.
* `pager.cacheFile`: the current buffer's cache file.
* `pager.cacheId`: the cache ID of said file.  Open the `cache:id` URL to
   view the file.

### gdb

gdb should work fine too.  You can attach it to buffers by putting a long
sleep call in runBuffer, then retrieving the PID as described above.  Note
that this will upset seccomp, so you should compile with
`make TARGET=debug DANGER_DISABLE_SANDBOX=1`.

### Debugging layout bugs

One possible workflow:

* Save page from your favorite graphical browser.
* Binary search the HTML by deleting half of the file at each step.  Be
  careful to not remove any stylesheet LINK or STYLE tags.
* Binary search the CSS using the same method.  You can format it using the
  graphical browser's developer tools.

The `-o start.console-buffer=false` trick (see above) is especially useful
when debugging a flow layout path that the console buffer also needs.

Don't forget to add a test case after the fix:

```sh
$ ./test/layout/add test/layout/my-test-case.html
```

### Debugging JavaScript issues

While Chawan lacks a real debugger, it is possible to "mock" resources for
e.g. console.log based debugging.  For example, you can replace a remote
JS file with a local copy (saved using e.g. `s S`) by adding to
`~/.chawan/browsecap`:

```
https; file:///home/me/.chawan/mock/blah.js; uri; resource; match=https://example\.org/js/blah\.js
```

Now you can edit ~/.chawan/mock/blah.js to your heart's content until the
source of the issue becomes clear.

Further, for mocking dynamic pages, you can use a local CGI script.
In `~/.chawan/browsecap`:

```
https; /cgi-bin/example.cgi %s %?; cgioutput; resource; match=https://example\.org/.*
```

Then, create a CGI script in ~/.chawan/cgi-bin/get-custom-js:

```
#!/bin/sh

echo Content-Type: text/html
echo

case $1 in
index.html)
	echo "this will be printed in place of index.html's contents"
	echo "query string: $2"
esac
```

See [**cha-mailcap**](mailcap.md)(5) for details on the browsecap system.

### Sandbox violations

You got a syscall number (assuming you're on Linux); look it up in the Linux
syscall table for your architecture.

To get more context on what happened, you can run
`strace -f ./cha -o start.console-buffer=false [...] 2>a`, trigger the
crash, then search for the last occurrence of "--- SIGSYS".  Then search
backwards on the PID to see the last syscalls.

(*strace* also shows the syscall name, so it may be easier to check like
that than looking it up in the syscall table.)

## Resources

You may find these links useful.

### Chawan

Of particular interest in the documentation are:

* The [architecture](architecture.md) document.
* The [JS guide](jsguide.md), for working with JS-related code.

### WHATWG

* HTML: <https://html.spec.whatwg.org/multipage/>.  Includes everything and
  then some more.
* DOM: <https://dom.spec.whatwg.org/>. Includes events, basic node-related
  stuff, etc.
* Encoding: <https://encoding.spec.whatwg.org/>.  These algorithms are
  implemented in encoding.
* URL: <https://url.spec.whatwg.org/>.  For some incomprehensible reason,
  it's defined as an equally incomprehensible state machine.  types/url
  implements this.
* Fetch: <https://fetch.spec.whatwg.org/>.  Networking stuff.  Also see
  <https://xhr.spec.whatwg.org> for XMLHttpRequest.
* Web IDL: <https://webidl.spec.whatwg.org/>.  Relevant for JS bindings.

Note that some of these are updated daily, such as the HTML standard.

### CSS standards

* CSS 2.1: <https://www.w3.org/TR/CSS2/>.  There's also an "Editor's
  Draft" 2.2 version: <https://drafts.csswg.org/css2/>, but so far I
  haven't encountered significant differences.

Good news is that unlike WHATWG specs, this doesn't change daily.  Bad news
is that CSS 2.1 was the last real CSS version, and newer features are spread
across a bunch of random documents with questionable status of stability:
<https://www.w3.org/Style/CSS/specs.en.html>.

### Other standards

It's unlikely that you will need these, but for completeness' sake:

* TOML: <https://toml.io/en/v1.1.0>. config.toml's base language.
* Mailcap: <https://www.rfc-editor.org/rfc/rfc1524>.
* Cookies: <https://www.rfc-editor.org/rfc/rfc6265>.
* EcmaScript: <https://tc39.es/ecma262/> is the latest draft.

### Nim docs

* Manual: <https://nim-lang.org/docs/manual.html>.  A detailed description
  of all language features.
* Standard library docs: <https://nim-lang.org/docs/lib.html>.
  Everything found in the "std/" namespace.

### MDN

<https://developer.mozilla.org/en-US/docs/Web>

MDN is useful if you don't quite understand how a certain feature is
supposed to work.  It also has links to relevant standards in page footers.
