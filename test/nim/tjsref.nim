import std/unittest

import js/jsbind
import js/jsopaque
import js/jsref
import js/jsutils
import js/quickjs

type
  Test = JSRef[TestObj]

  TestObj = object
    other: Test

var count = 0

jsClassDef(Test):
  proc finalize(rt: JSRuntime; this: Test) {.jsfin.} =
    inc count

type TestSeq = object
  s: seq[Test]

proc `[]`(t: TestSeq; i: int): Test =
  t.s[i]

proc testHooks() =
  block:
    let test = jsNew TestObj()
    let other = jsNew TestObj()
    test.other = other
    other.other = test
  block:
    let test = jsNew TestObj()
    var other: array[1, Test]
    other[0] = jsNew TestObj()
    test.other = other[0]
    other[0].other = test
  block:
    let test = jsNew TestObj()
    var other = TestSeq(s: newSeq[Test](1))
    other.s[0] = jsNew TestObj()
    test.other = other[0].other

type
  TestCycle = JSRef[TestCycleObj]

  TestCycleObj = object
    a: TestCycle
    b: JSWeakRef[TestCycleObj]

jsClassDef(TestCycle):
  discard

proc testWeak() =
  var weak: JSWeakRef[TestObj]
  block:
    let test = jsNew TestObj()
    weak = test.toWeak()
    check weak[] == test
  check weak[] == nil
  block:
    let obj = jsNew TestCycleObj()
    obj.a = obj
    obj.b = obj.toWeak()
    check obj.b[] == obj
  block:
    let obj3 = jsNew TestCycleObj()
    block:
      let obj = jsNew TestCycleObj()
      let obj2 = jsNew TestCycleObj(a: obj)
      obj.a = obj2
      obj.b = obj2.toWeak()
      obj2.b = obj.toWeak()
      obj3.b = obj2.toWeak()
      check obj.b[] == obj2
      check obj2.b.fastEq(obj)
    # GC doesn't run yet (implementation detail but reliable, decref
    # running GC would have curious consequences)
    check obj3.b[] != nil
    JS_RunGC(globalRuntime)
    # now weak is cleared
    check obj3.b[] == nil
  block:
    # own weak unset in finalizer
    let obj = jsNew TestCycleObj()
    obj.b = obj.toWeak()
  block:
    # own weak unset in finalizer (cycle collection)
    let obj1 = jsNew TestCycleObj()
    let obj2 = jsNew TestCycleObj()
    obj1.a = obj2
    obj2.a = obj1
    obj1.b = obj1.toWeak()
    obj2.b = obj2.toWeak()

proc main() =
  let rt = newGlobalJSRuntime()
  let ctx = JS_NewContext(rt)
  check ctx.registerClass(TestDef) == fjOk
  check ctx.registerClass(TestCycleDef) == fjOk
  testHooks()
  testWeak()
  JS_FreeContext(ctx)
  rt.free()
  check count == 7

main()
