{.push raises: [].}

import html/catom
import html/domexception
import io/console
import js/fromjs
import js/jsbind
import js/jsnull
import js/jsopaque
import js/jsref
import js/jstypes
import js/jsutils
import js/quickjs
import js/tojs
import utils/assert
import utils/chaos
import utils/cowstr
import utils/opt
import utils/twtstr

type
  EventPhase = enum
    NONE = 0u16
    CAPTURING_PHASE = 1u16
    AT_TARGET = 2u16
    BUBBLING_PHASE = 3u16

  EventFlag* = enum
    efStopPropagation
    efStopImmediatePropagation
    efCanceled
    efInPassiveListener
    efComposed
    efInitialized
    efDispatch
    efBubbles
    efCancelable
    efTrusted

  EventObj* = object of JSRootObj
    timeStamp: float64
    target*: EventTarget
    currentTarget*: EventTarget
    eventType*: CAtom
    eventPhase: uint16
    flags*: set[EventFlag]

  Event* = JSRef[EventObj]

  CustomEventObj = object of EventObj
    detail: JSValueTraced

  CustomEvent = JSRef[CustomEventObj]

  MessageEventObj = object of EventObj
    data: JSValueTraced
    origin: Str

  MessageEvent = JSRef[MessageEventObj]

  SubmitEventObj = object of EventObj
    submitter: EventTarget

  SubmitEvent = JSRef[SubmitEventObj]

  UIEventObj = object of EventObj
    detail: int32
    view: EventTarget

  UIEvent = JSRef[UIEventObj]

  MouseEventObj = object of UIEventObj
    screenX: int32
    screenY: int32
    clientX: int32
    clientY: int32
    button: int16
    buttons: uint16
    ctrlKey: bool
    shiftKey: bool
    altKey: bool
    metaKey: bool
    relatedTarget: EventTarget
    #TODO and the others

  MouseEvent = JSRef[MouseEventObj]

  InputEventObj = object of UIEventObj
    data: DOMStringNil
    isComposing: bool
    inputType: DOMString

  InputEvent = JSRef[InputEventObj]

  ProgressEventObj = object of EventObj
    lengthComputable: bool
    loaded: float64
    total: float64

  ProgressEvent = JSRef[ProgressEventObj]

  ToggleEventObj = object of EventObj
    oldState: CAtom
    newState: CAtom
    #TODO source

  ToggleEvent = JSRef[ToggleEventObj]

  EventTargetObj* = object of JSRootObj
    eventListener: EventListener

  EventTarget* = JSRef[EventTargetObj]

  MutationRecordType* = enum
    mrtAttributes = "attributes"
    mrtCharacterData = "characterData"
    mrtChildList = "childList"

  MutationRecordObj = object
    t: MutationRecordType
    attributeName: CAtom
    attributeNamespace: CAtom
    oldValue: StrNil
    target: EventTarget
    addedNodes: JSRootRef
    removedNodes: JSRootRef
    previousSibling: EventTarget
    nextSibling: EventTarget

  MutationRecord = JSRef[MutationRecordObj]

  MutationObserverObj = object
    callback*: JSCallback
    nodes: seq[JSWeakRef[EventTargetObj]]
    records*: seq[MutationRecord]

  MutationObserver* = JSRef[MutationObserverObj]

  EventListenerType = enum
    eltEventListener, eltMutationObserver

  ObservedItemFlag* = enum
    oifChildList, oifAttributes, oifAttributeFilter, oifAttributeOldValue,
    oifCharacterData, oifCharacterDataOldValue, oifSubtree

  EventListenerFlag = enum
    elfOnce, elfPassive, elfRemoved, elfInternal

  EventListener {.acyclic.} = ref object
    eventType: CAtom
    eflags: set[EventListenerFlag]
    capture: bool
    flags*: set[ObservedItemFlag]
    case t: EventListenerType
    of eltEventListener:
      # callback may be
      # * null (accepted from addEventListener)
      # * an object (whose handleEvent property will be invoked)
      # * a function
      callback: JSObjectNil
      signal: AbortSignal
    of eltMutationObserver:
      observer*: MutationObserver
      attributeFilter*: DOMTokenArray
    # order is: eltEventListener nodes -> eltMutationObserver nodes
    next: EventListener

  AbortSignal = JSRef[AbortSignalObj]

  AbortSignalObj = object of EventTargetObj
    reason: JSValueTraced
    abortSteps: seq[JSCallback]
    #TODO source/dependent signals

  AbortControllerObj = object
    signal*: AbortSignal

  AbortController* = JSRef[AbortControllerObj]

# Forward declarations
proc removeEventListener*(ctx: JSContext; eventTarget: EventTarget;
  eventType: CAtom; callback: JSObjectNil; options = JS_UNDEFINED.vc):
  Opt[void]
proc getClassID*(t: typedesc[EventTarget]): JSClassID
proc getClassID(t: typedesc[AbortSignal]): JSClassID
proc getClassID*(t: typedesc[Event]): JSClassID
proc getClassID(t: typedesc[MessageEvent]): JSClassID
proc dispatch*(target: EventTarget; event: Event; targetOverride = false): bool

# Forward declaration hack
proc isDefaultPassive(target: EventTarget): bool {.importc: "cha_$1".}
proc getParentImpl(target: EventTarget; isLoad: bool): EventTarget {.
  importc: "cha_$1".}
proc setEvent(ctx: JSContext; event: Event): Event {.importc: "cha_$1".}

var windowClassID* {.global.}: JSClassID
var nodeClassID* {.global.}: JSClassID
var htmlElementClassID* {.global.}: JSClassID

iterator eventListenersRaw(this: EventTarget): EventListener =
  # includes mutation observers too!
  var it = this.eventListener
  while it != nil:
    yield it
    it = it.next

iterator eventListeners(this: EventTarget): EventListener =
  for el in this.eventListenersRaw:
    if el.t == eltEventListener:
      yield el
    else:
      break

iterator mutationObservers*(this: EventTarget): EventListener =
  for el in this.eventListenersRaw:
    if el.t == eltMutationObserver:
      yield el

type
  EventInit* = object of JSDict
    bubbles* {.jsdefault.}: bool
    cancelable* {.jsdefault.}: bool
    composed* {.jsdefault.}: bool

  CustomEventInit = object of EventInit
    detail {.jsdefault: trace(JS_NULL).}: JSValueTraced

  MessageEventInit* = object of EventInit
    data* {.jsdefault: trace(JS_NULL).}: JSValueTraced
    origin {.jsdefault.}: Str
    lastEventId {.jsdefault.}: DOMString

  ProgressEventInit = object of EventInit
    lengthComputable {.jsdefault.}: bool
    loaded {.jsdefault.}: float64
    total {.jsdefault.}: float64

# Event
template asEvent*[T: EventObj](x: JSRef[T]): Event =
  Event(x)

proc innerEventCreationSteps*(event: Event; eventInitDict: EventInit) =
  event.flags = {efInitialized}
  #TODO this should measure time starting from when the script was started.
  event.timeStamp = float64(getUnixMillis())
  if eventInitDict.bubbles:
    event.flags.incl(efBubbles)
  if eventInitDict.cancelable:
    event.flags.incl(efCancelable)
  if eventInitDict.composed:
    event.flags.incl(efComposed)

proc newEvent*(ctx: JSContext; eventType: StaticAtom; target: EventTarget;
    bubbles, cancelable: bool): Event =
  let event = ctx.jsNew EventObj(
    eventType: eventType.view(),
    target: target,
    currentTarget: target,
  )
  if event != nil:
    if bubbles:
      event.flags.incl(efBubbles)
    if cancelable:
      event.flags.incl(efCancelable)
  event

proc newTrustedEvent*(ctx: JSContext; eventType: StaticAtom;
    target: EventTarget; bubbles, cancelable: bool): Event =
  let event = ctx.newEvent(eventType, target, bubbles, cancelable)
  if event != nil:
    event.flags.incl(efTrusted)
  event

proc setTrusted*(event: Event) =
  event.flags.incl(efTrusted)

jsClassPublicDef(Event):
  jsget Event, timeStamp
  jsget Event, target, "target", "srcElement"
  jsget Event, currentTarget
  jsget Event, eventType, "type"
  jsget Event, eventPhase

  proc newEvent(ctx: JSContext; eventType: CAtom; eventInitDict = EventInit()):
      Event {.jsctor.} =
    let event = ctx.jsNew EventObj(eventType: eventType)
    if event != nil:
      event.innerEventCreationSteps(eventInitDict)
    return event

  proc eventFlag(event: Event; flag: EventFlag): bool {.
      jsmfget("bubbles", efBubbles), jsmfget("cancelable", efCancelable),
      jsmfget("isTrusted", efTrusted), jsmfget("defaultPrevented", efCanceled),
      jsmfget("cancelBubble", efStopPropagation),
      jsmfget("composed", efComposed).} =
    flag in event.flags

  proc initialize*(this: Event; eventType: CAtom; bubbles, cancelable: bool) =
    this.flags.incl(efInitialized)
    this.flags.excl(efTrusted)
    this.target = EventTarget(nil)
    this.eventType = eventType
    this.flags.toggleIf(efBubbles, bubbles)
    this.flags.toggleIf(efCancelable, cancelable)

  proc initEvent(this: Event; eventType: CAtom; bubbles, cancelable: bool)
      {.jsfunc.} =
    if efDispatch notin this.flags:
      this.initialize(eventType, bubbles, cancelable)

  #TODO shadow DOM etc.
  proc composedPath(this: Event): seq[EventTarget] {.jsfunc.} =
    if this.currentTarget == nil:
      return newSeq[EventTarget]()
    return @[this.currentTarget]

  proc stopPropagation(this: Event) {.jsfunc.} =
    this.flags.incl(efStopPropagation)

  proc `cancelBubble=`(this: Event; flag: EventFlag; cancel: bool) {.
      jsmfset("cancelBubble", efStopPropagation).} =
    if cancel:
      this.stopPropagation()

  proc stopImmediatePropagation(this: Event) {.jsfunc.} =
    this.flags.incl({efStopPropagation, efStopImmediatePropagation})

  proc preventDefault(this: Event) {.jsfunc.} =
    if efCancelable in this.flags and efInPassiveListener notin this.flags:
      this.flags.incl(efCanceled)

  proc returnValue(this: Event): bool {.jsfget.} =
    efCanceled notin this.flags

  proc `returnValue=`(this: Event; value: bool) {.jsfset: "returnValue".} =
    if not value:
      this.preventDefault()

# CustomEvent
jsClassDef(CustomEvent):
  jsextends EventDef

  jsget CustomEvent, detail

  proc newCustomEvent*(ctx: JSContext; eventType: CAtom;
      eventInitDict: sink CustomEventInit = CustomEventInit(
        detail: trace(JS_NULL)
      )): CustomEvent {.jsctor.} =
    let event = ctx.jsNew CustomEventObj(
      eventType: eventType,
      detail: move(eventInitDict.detail)
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInitDict))
    event

  proc initCustomEvent(ctx: JSContext; this: CustomEvent; eventType: CAtom;
      bubbles, cancelable: bool; detail: JSValueConst) {.jsfunc.} =
    if efDispatch notin this.flags:
      this.asEvent.initialize(eventType, bubbles, cancelable)
      this.detail = ctx.dupTrace(detail)

# MessageEvent
jsClassDef(MessageEvent):
  jsextends EventDef

  jsget MessageEvent, data
  jsget MessageEvent, origin

  proc newMessageEvent*(ctx: JSContext; eventType: CAtom;
      eventInit: sink MessageEventInit = MessageEventInit(
        data: trace(JS_NULL)
      )): MessageEvent {.jsctor.} =
    let event = ctx.jsNew MessageEventObj(
      eventType: eventType,
      data: move(eventInit.data),
      origin: move(eventInit.origin)
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInit))
    return event

# SubmitEvent
type EventTargetHTMLElement* = distinct EventTarget
proc fromJS(ctx: JSContext; val: JSValueConst; res: var EventTargetHTMLElement):
    JSCode =
  var res0: pointer
  ?ctx.fromJS(val, htmlElementClassID, res0)
  res = cast[EventTargetHTMLElement](res0)
  fjOk

type SubmitEventInit* = object of EventInit
  submitter* {.jsdefault.}: EventTargetHTMLElement

jsClassDef(SubmitEvent):
  jsextends EventDef

  jsget SubmitEvent, submitter

  proc newSubmitEvent*(ctx: JSContext; eventType: CAtom;
      eventInit = SubmitEventInit()): SubmitEvent {.jsctor.} =
    let event = ctx.jsNew SubmitEventObj(
      eventType: eventType,
      submitter: EventTarget(eventInit.submitter)
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInit))
    event

# UIEvent
type EventTargetWindowNull* = distinct EventTarget

proc fromJS(ctx: JSContext; val: JSValueConst; res: var EventTargetWindowNull):
    JSCode =
  if JS_IsNull(val):
    res = EventTargetWindowNull(nil)
  else:
    var res0: pointer
    ?ctx.fromJS(val, windowClassID, res0)
    res = EventTargetWindowNull(cast[EventTarget](res0))
  fjOk

type UIEventInit = object of EventInit
  view* {.jsdefault.}: EventTargetWindowNull
  detail* {.jsdefault.}: int32

jsClassDef(UIEvent):
  jsextends EventDef

  jsget UIEvent, detail
  jsget UIEvent, view

  proc newUIEvent*(ctx: JSContext; eventType: CAtom;
      eventInit = UIEventInit()): UIEvent {.jsctor.} =
    let event = ctx.jsNew UIEventObj(
      eventType: eventType,
      view: EventTarget(eventInit.view),
      detail: eventInit.detail
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInit))
    return event

  proc initUIEvent(this: UIEvent; eventType: CAtom; bubbles = false;
      cancelable = false; view = EventTargetWindowNull(nil); detail = 0'i32)
      {.jsfunc.} =
    if efDispatch notin this.flags:
      this.asEvent.initialize(eventType, bubbles, cancelable)
      this.view = EventTarget(view)
      this.detail = detail

type EventModifierInit = object of UIEventInit
  ctrlKey {.jsdefault.}: bool
  shiftKey {.jsdefault.}: bool
  altKey {.jsdefault.}: bool
  metaKey {.jsdefault.}: bool
  #TODO and the others...

# MouseEvent
type MouseEventInit* = object of EventModifierInit
  screenX* {.jsdefault.}: int32
  screenY* {.jsdefault.}: int32
  clientX* {.jsdefault.}: int32
  clientY* {.jsdefault.}: int32
  button* {.jsdefault.}: int16
  buttons* {.jsdefault.}: uint16
  relatedTarget {.jsdefault.}: JSNullRef[EventTargetObj]

jsClassDef(MouseEvent):
  jsextends UIEventDef

  jsget MouseEvent, screenX
  jsget MouseEvent, screenY
  jsget MouseEvent, clientX, "clientX", "x"
  jsget MouseEvent, clientY, "clientY", "y"
  jsget MouseEvent, button
  jsget MouseEvent, buttons
  jsget MouseEvent, ctrlKey
  jsget MouseEvent, shiftKey
  jsget MouseEvent, altKey
  jsget MouseEvent, metaKey
  jsget MouseEvent, relatedTarget

  proc newMouseEvent*(ctx: JSContext; eventType: CAtom;
      eventInit = MouseEventInit()): MouseEvent {.jsctor.} =
    let event = ctx.jsNew MouseEventObj(
      eventType: eventType,
      view: EventTarget(eventInit.view),
      screenX: eventInit.screenX,
      screenY: eventInit.screenY,
      clientX: eventInit.clientX,
      clientY: eventInit.clientY,
      ctrlKey: eventInit.ctrlKey,
      shiftKey: eventInit.shiftKey,
      altKey: eventInit.altKey,
      metaKey: eventInit.metaKey,
      button: cast[int16](eventInit.button),
      buttons: uint16(eventInit.buttons),
      relatedTarget: eventInit.relatedTarget.get
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInit))
    event

# InputEvent
type InputEventInit* = object of UIEventInit
  data* {.jsdefault.}: DOMStringNil
  isComposing* {.jsdefault.}: bool
  inputType* {.jsdefault.}: DOMString

jsClassDef(InputEvent):
  jsextends UIEventDef

  jsget InputEvent, data
  jsget InputEvent, isComposing
  jsget InputEvent, inputType

  proc newInputEvent*(ctx: JSContext; eventType: CAtom;
      eventInit = InputEventInit()): InputEvent {.jsctor.} =
    let event = ctx.jsNew InputEventObj(
      eventType: eventType,
      view: EventTarget(eventInit.view),
      data: eventInit.data,
      isComposing: eventInit.isComposing,
      inputType: eventInit.inputType,
      detail: eventInit.detail
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(eventInit))
    event

# ProgressEvent
jsClassDef(ProgressEvent):
  jsextends EventDef

  jsget ProgressEvent, lengthComputable
  jsget ProgressEvent, loaded
  jsget ProgressEvent, total

  proc newProgressEvent(ctx: JSContext; eventType: CAtom;
      init = ProgressEventInit()): ProgressEvent {.jsctor.} =
    let event = ctx.jsNew ProgressEventObj(
      eventType: eventType,
      lengthComputable: init.lengthComputable,
      loaded: init.loaded,
      total: init.total
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(init))
    event

proc fireProgressEvent*(target: EventTarget; name: StaticAtom;
    loaded, length: int64) =
  let event = target.realm.newProgressEvent(name.view(), ProgressEventInit(
    loaded: float64(loaded),
    total: float64(length),
    lengthComputable: length != 0
  ))
  if event != nil:
    event.asEvent.setTrusted()
    discard target.dispatch(event.asEvent)

# ToggleEvent
type ToggleEventInit* = object of EventInit
  oldState* {.jsdefault: satUempty.view().}: CAtom
  newState* {.jsdefault: satUempty.view().}: CAtom
  #TODO source

jsClassDef(ToggleEvent):
  jsextends EventDef

  jsget ToggleEvent, oldState
  jsget ToggleEvent, newState

  proc newToggleEvent*(ctx: JSContext; eventType: CAtom;
      init = ToggleEventInit()): ToggleEvent {.jsctor.} =
    let event = ctx.jsNew ToggleEventObj(
      oldState: init.oldState,
      newState: init.newState,
      #TODO source
    )
    if event != nil:
      event.asEvent.innerEventCreationSteps(EventInit(init))
    event

# MutationRecord
jsClassDef(MutationRecord):
  jsget MutationRecord, t, "type"
  jsget MutationRecord, target
  jsget MutationRecord, addedNodes
  jsget MutationRecord, removedNodes
  jsget MutationRecord, previousSibling
  jsget MutationRecord, nextSibling
  jsget MutationRecord, attributeName
  jsget MutationRecord, attributeNamespace
  jsget MutationRecord, oldValue

# MutationObserver
type NodeView = distinct ptr EventTargetObj

proc fromJS(ctx: JSContext; val: JSValueConst; res: var NodeView): JSCode =
  var targetp: pointer
  ?ctx.fromJS(val, nodeClassID, targetp)
  res = cast[NodeView](targetp)
  fjOk

type MutationObserverInit = object of JSDict
  childList {.jsdefault.}: bool
  attributes {.jsdefault.}: OptionalBool
  characterData {.jsdefault.}: OptionalBool
  subtree {.jsdefault.}: bool
  attributeOldValue {.jsdefault.}: OptionalBool
  characterDataOldValue {.jsdefault.}: OptionalBool
  attributeFilter {.jsdefault: trace(JS_UNDEFINED).}: JSValueTraced

proc queueRecord*(observer: MutationObserver; target: EventTarget;
    t: MutationRecordType; name, namespace: CAtom; oldValue: StrNil;
    addedNodes, removedNodes: JSRootRef;
    previousSibling, nextSibling: EventTarget) =
  let realm = target.realm #TODO or maybe observer's realm?
  let record = realm.jsNew MutationRecordObj(
    t: t,
    target: target,
    attributeName: name,
    attributeNamespace: namespace,
    oldValue: oldValue,
    addedNodes: addedNodes,
    removedNodes: removedNodes,
    previousSibling: previousSibling,
    nextSibling: nextSibling
  )
  if record != nil:
    observer.records.add(record)

jsClassDef(MutationObserver):
  proc newMutationObserver(ctx: JSContext; callback: JSCallback):
      MutationObserver {.jsctor.} =
    ctx.jsNew MutationObserverObj(callback: callback)

  proc mark(rt: JSRuntime; this: MutationObserver; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for record in this.records:
      rt.markObj(record, markFunc)

  proc observe(ctx: JSContext; this: MutationObserver; target: NodeView;
      init = MutationObserverInit(attributeFilter: trace(JS_UNDEFINED))):
      JSValue {.jsfunc.} =
    let target {.cursor.} = cast[EventTarget](target)
    var flags: set[ObservedItemFlag]
    var attributeFilter: seq[CAtom]
    if not JS_IsUndefined(init.attributeFilter):
      flags.incl(oifAttributeFilter)
    if oifAttributeFilter in flags:
      ?ctx.fromJS(init.attributeFilter, attributeFilter)
    if (oifAttributeFilter in flags or init.attributeOldValue == obTrue) and
        init.attributes == obFalse or
        init.characterDataOldValue == obTrue and init.characterData == obFalse:
      return JS_ThrowTypeError(ctx, "incompatible MutationObserver flags")
    if oifAttributeFilter in flags or init.attributeOldValue != obNone or
        init.attributes == obTrue:
      flags.incl(oifAttributes)
    if init.attributes == obFalse:
      flags.excl(oifAttributes)
    if init.attributeOldValue == obTrue:
      flags.incl(oifAttributeOldValue)
    if init.characterDataOldValue != obNone or init.characterData == obTrue:
      flags.incl(oifCharacterData)
    if init.characterData == obFalse:
      flags.excl(oifCharacterData)
    if init.characterDataOldValue == obTrue:
      flags.incl(oifCharacterDataOldValue)
    if init.childList:
      flags.incl(oifChildList)
    if init.subtree:
      flags.incl(oifSubtree)
    block add:
      for el in target.mutationObservers:
        if el.observer == this:
          #TODO remove transient registered observers
          el.flags = flags
          el.attributeFilter = newDOMTokenArray(attributeFilter)
          break add
      let el = EventListener(
        t: eltMutationObserver,
        observer: this,
        flags: flags,
        attributeFilter: newDOMTokenArray(attributeFilter)
      )
      var it = target.eventListener
      if it == nil:
        target.eventListener = el
      else:
        # insert after event listeners
        while it.next != nil and it.next.t == eltEventListener:
          it = it.next
        el.next = it.next
        it.next = el
      this.nodes.add(target.toWeak())
    return JS_UNDEFINED

  proc disconnect(this: MutationObserver) {.jsfunc.} =
    for node in this.nodes:
      let node {.cursor.} = node[]
      if node == nil:
        continue
      var it = node.eventListener
      var prev: EventListener = nil
      while it != nil:
        if it.t == eltMutationObserver and it.observer == this:
          if prev == nil:
            node.eventListener = it.next
          else:
            prev.next = it.next
        prev = it
        it = it.next
    this.nodes = @[]
    this.records = @[]

  proc takeRecords(this: MutationObserver): seq[MutationRecord] {.jsfunc.} =
    move(this.records)

# EventTarget
template asEventTarget*[T: EventTargetObj](x: JSRef[T]): EventTarget =
  EventTarget(x)

proc defaultPassiveValue(eventType: CAtom; eventTarget: EventTarget): bool =
  const check = [satTouchstart, satTouchmove, satWheel, satMousewheel]
  return eventType.toStaticAtom() in check and eventTarget.isDefaultPassive()

proc findEventListener(eventTarget: EventTarget; eventType: CAtom;
    callback: JSObjectNil; capture: bool): EventListener =
  for it in eventTarget.eventListeners:
    if it.eflags * {elfInternal, elfRemoved} == {} and
        it.eventType == eventType and it.callback == callback and
        it.capture == capture:
      return it
  nil

proc findInternalEventListener(eventTarget: EventTarget;
    eventType: StaticAtom): EventListener =
  for it in eventTarget.eventListeners:
    if it.eflags * {elfInternal, elfRemoved} == {elfInternal} and
        it.eventType == eventType:
      return it
  nil

proc hasEventListener*(eventTarget: EventTarget; eventType: CAtom): bool =
  for it in eventTarget.eventListeners:
    if it.eventType == eventType:
      return true
  false

proc invoke(ctx: JSContext; listener: EventListener; event: Event): JSValue =
  if listener.callback == nil:
    return JS_UNDEFINED
  let this = ?trace(ctx.toJS(event.currentTarget))
  let arg = ?trace(ctx.toJS(event))
  ctx.callUserObject(JSObject(listener.callback), jstHandleEvent, this.vc,
    arg.vc)

proc removeEventListenerData(ctx: JSContext; _: JSValueConst; argc: cint;
    argv: JSValueConstArray; magic: cint; funcData: JSValueArray): JSValue
    {.cdecl.} =
  var this: EventTarget
  ?ctx.fromJS(funcData[0].vc, this)
  var eventType: CAtom
  ?ctx.fromJS(funcData[1].vc, eventType)
  ?ctx.removeEventListener(this, eventType,
    cast[JSObjectNil](JS_VALUE_GET_PTR(funcData[2].vc)), funcData[3].vc)
  return JS_UNDEFINED

proc addEventListener(ctx: JSContext; target: EventTarget; eventType: CAtom;
    capture, once, internal: bool; passive: OptionalBool;
    callback: JSObjectNil; signal: AbortSignal): Opt[void] =
  if signal != nil and not JS_IsUndefined(signal.reason):
    return ok()
  let passive = case passive
  of obNone: defaultPassiveValue(eventType, target)
  of obTrue: true
  of obFalse: false
  if target.findEventListener(eventType, callback, capture) == nil:
    # dedup
    let listener = EventListener(
      t: eltEventListener,
      eventType: eventType,
      capture: capture,
      callback: callback,
      next: target.eventListener,
      signal: signal
    )
    if passive:
      listener.eflags.incl(elfPassive)
    if once:
      listener.eflags.incl(elfOnce)
    if internal:
      listener.eflags.incl(elfInternal)
    target.eventListener = listener
    if signal != nil:
      let jsTarget = ?trace(ctx.toJS(target))
      let jsType = ?trace(ctx.toJS(eventType))
      let jsCapture = ctx.toJSConst(capture)
      let fun = ?ctx.newCFunctionData(removeEventListenerData,
        "event listener abort steps", 0, 0,
        jsTarget.vc, jsType.vc, callback.value, jsCapture)
      signal.abortSteps.add(fun)
  ok()

proc flatten(ctx: JSContext; options: JSValueConst): Opt[bool] =
  var res = false
  if JS_IsBool(options):
    ?ctx.fromJS(options, res)
  elif JS_IsObject(options):
    discard ?ctx.fromJSGetProp(options, "capture", res)
  ok(res)

type FlattenMoreResult = object
  capture: bool
  once: bool
  passive: OptionalBool
  signal: AbortSignal

proc fromJS(ctx: JSContext; options: JSValueConst; res: var FlattenMoreResult):
    JSCode =
  let capture = ?ctx.flatten(options)
  var once = false
  var passive = obNone
  var signal: AbortSignal
  if JS_IsObject(options):
    discard ?ctx.fromJSGetProp(options, "once", once)
    discard ?ctx.fromJSGetProp(options, "passive", passive)
    discard ?ctx.fromJSGetProp(options, "signal", signal)
  res = FlattenMoreResult(
    capture: capture,
    once: once,
    passive: passive,
    signal: signal
  )
  fjOk

proc removeInternalEventListener(eventTarget: EventTarget;
    eventType: StaticAtom) =
  var prev: EventListener = nil
  for it in eventTarget.eventListeners:
    if it.eventType == eventType and elfInternal in it.eflags:
      it.callback = JSObjectNil(nil)
      it.eflags.incl(elfRemoved)
      if prev == nil:
        eventTarget.eventListener = it.next
      else:
        prev.next = it.next
      break
    prev = it

proc addInternalEventListener(ctx: JSContext; eventTarget: EventTarget;
    eventType: StaticAtom; callback: JSObjectNil): Opt[void] =
  eventTarget.removeInternalEventListener(eventType)
  ctx.addEventListener(eventTarget, eventType.view(), capture = false,
    once = false, internal = true, passive = obNone, callback,
    signal = AbortSignal(nil))

# Event reflection
proc eventReflectGetImpl*(ctx: JSContext; this: EventTarget; name: StaticAtom):
    JSValue {.cdecl.} =
  if this == nil:
    return JS_EXCEPTION
  let el = this.findInternalEventListener(name)
  if el == nil:
    return JS_NULL
  return JS_DupValue(ctx, el.callback.value)

proc eventReflectSetImpl*(ctx: JSContext; this: EventTarget; val: JSValueConst;
    atom: StaticAtom): JSValue =
  if this == nil:
    return JS_EXCEPTION
  if JS_IsNull(val):
    this.removeInternalEventListener(atom)
  elif JS_IsFunction(ctx, val):
    ?ctx.addInternalEventListener(this, atom,
      cast[JSObjectNil](JS_VALUE_GET_PTR(val)))
  return JS_UNDEFINED

type
  DispatchItem = object
    target: EventTarget
    els: seq[EventListener]

  DispatchContext = object
    event: Event
    ctx: JSContext
    stop: bool
    canceled: bool
    capture: seq[DispatchItem]
    bubble: seq[DispatchItem]

proc collectItems(dctx: var DispatchContext; target: EventTarget) =
  let eventType = dctx.event.eventType
  let bubbles = efBubbles in dctx.event.flags
  let isLoad = dctx.event.eventType == satLoad
  var it = target
  while it != nil:
    var capture: seq[EventListener] = @[]
    var bubble: seq[EventListener] = @[]
    for el in it.eventListeners:
      if el.eventType == eventType:
        if el.capture:
          capture.add(el)
        elif bubbles or it == target:
          bubble.add(el)
    if capture.len > 0:
      dctx.capture.add(DispatchItem(target: it, els: move(capture)))
    if bubble.len > 0:
      dctx.bubble.add(DispatchItem(target: it, els: move(bubble)))
    it = it.getParentImpl(isLoad)

proc dispatchEvent0(dctx: var DispatchContext; item: DispatchItem) =
  let ctx = dctx.ctx
  let event = dctx.event
  event.currentTarget = item.target
  for el in item.els.ritems:
    if elfRemoved in el.eflags:
      continue # removed, presumably by a previous handler
    if elfPassive in el.eflags:
      event.flags.incl(efInPassiveListener)
    block:
      let e = trace(ctx.invoke(el, event))
      if JS_IsException(e):
        ctx.logException()
    if elfPassive in el.eflags:
      event.flags.excl(efInPassiveListener)
    if efCanceled in event.flags:
      dctx.canceled = true
    if {efStopPropagation, efStopImmediatePropagation} * event.flags != {}:
      dctx.stop = true
    if efStopImmediatePropagation in event.flags:
      break

proc dispatch*(target: EventTarget; event: Event; targetOverride = false):
    bool =
  # returns true if canceled, false otherwise
  let realm = target.realm
  #TODO we should set the event for the handler's relevant realm instead
  # (alas, JS objects are currently not guaranteed to have one...)
  let prev = realm.setEvent(event)
  var dctx = DispatchContext(ctx: realm, event: event)
  event.flags.incl(efDispatch)
  if not targetOverride:
    event.target = target
  dctx.collectItems(target)
  event.eventPhase = 1
  for item in dctx.capture.ritems:
    if dctx.stop:
      break
    if item.target == target:
      event.eventPhase = 2
    dctx.dispatchEvent0(item)
  event.eventPhase = 2
  for item in dctx.bubble:
    if dctx.stop:
      break
    if item.target != target:
      event.eventPhase = 3
    dctx.dispatchEvent0(item)
  event.eventPhase = 0
  event.flags.excl(efDispatch)
  discard realm.setEvent(prev)
  return dctx.canceled

proc fireEvent*(target: EventTarget; event: Event) =
  discard target.dispatch(event)

proc fireEvent*(target: EventTarget; name: StaticAtom;
    bubbles, cancelable: bool) =
  let realm = target.realm
  let event = realm.newTrustedEvent(name, target, bubbles, cancelable)
  if event != nil:
    discard target.dispatch(event)

jsClassPublicDef(EventTarget):
  proc mark(rt: JSRuntime; this: EventTarget; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for el in this.eventListenersRaw:
      case el.t
      of eltEventListener:
        JS_MarkValue(rt, el.callback, markFunc)
        rt.markObj(el.signal, markFunc)
      of eltMutationObserver:
        rt.markObj(el.observer, markFunc)

  proc newEventTarget(ctx: JSContext): EventTarget {.jsctor.} =
    ctx.jsNew EventTargetObj()

  proc addEventListener*(ctx: JSContext; eventTarget: EventTarget;
      eventType: CAtom; callback: JSObjectNil;
      options = FlattenMoreResult()): Opt[void] {.jsfunc.} =
    ctx.addEventListener(eventTarget, eventType, options.capture, options.once,
      internal = false, options.passive, callback, options.signal)

  proc removeEventListener*(ctx: JSContext; eventTarget: EventTarget;
      eventType: CAtom; callback: JSObjectNil; options = JS_UNDEFINED.vc):
      Opt[void] {.jsfunc.} =
    let capture = ?ctx.flatten(options)
    var prev: EventListener = nil
    for it in eventTarget.eventListeners:
      if it.eflags * {elfInternal, elfRemoved} == {} and
          it.eventType == eventType and it.callback == callback and
          it.capture == capture:
        it.callback = JSObjectNil(nil)
        it.eflags.incl(elfRemoved)
        if prev == nil:
          eventTarget.eventListener = it.next
        else:
          prev.next = it.next
        break
      prev = it
    ok()

  proc dispatchEvent(ctx: JSContext; this: EventTarget; event: Event): JSValue
      {.jsfunc.} =
    if efDispatch in event.flags:
      return JS_ThrowDOMException(ctx, "InvalidStateError",
        "event's dispatch flag is already set")
    if efInitialized notin event.flags:
      return JS_ThrowDOMException(ctx, "InvalidStateError",
        "event is not initialized")
    event.flags.excl(efTrusted)
    ctx.toJS(not this.dispatch(event))

proc addEventGetSetImpl*(ctx: JSContext; obj: JSObject; id: JSClassID;
    atoms: openArray[StaticAtom]; get: JSGetterMagicFunction;
    set: JSSetterMagicFunction): Opt[void] =
  chaAssert ctx.isInstanceOf(id, EventTargetDef.id)
  for atom in atoms:
    let name = initStrM("on", atom.toStr())
    ?ctx.definePropertyGetSetCE(obj, name.toCString(), get, set, cint(atom))
  ok()

proc fromJSEventTarget(ctx: JSContext; this: JSValueConst;
    tclassid: JSClassID): EventTarget =
  let ctxOpaque = ctx.getOpaque()
  var classid: JSClassID
  var p: pointer
  if cast[pointer](ctxOpaque.global) != JS_VALUE_GET_PTR(this):
    p = JS_GetAnyOpaque(this, classid)
  else:
    classid = ctxOpaque.gclass
    p = ctxOpaque.globalObj
  if not ctx.isInstanceOf(classid, tclassid):
    JS_ThrowTypeErrorInvalidClass(ctx, tclassid)
    return EventTarget(nil)
  return cast[EventTarget](p)

template addEventGetSetObj*(ctx2: JSContext; obj: JSObject; id: JSClassID;
    atoms: varargs[StaticAtom]): Opt[void] =
  proc eventReflectGet(ctx: JSContext; this: JSValueConst; magic: cint):
      JSValue {.cdecl.} =
    let target = ctx.fromJSEventTarget(this, id)
    ctx.eventReflectGetImpl(target, cast[StaticAtom](magic))

  proc eventReflectSet(ctx: JSContext; this, val: JSValueConst;
      magic: cint): JSValue {.cdecl.} =
    let target = ctx.fromJSEventTarget(this, id)
    ctx.eventReflectSetImpl(target, val, cast[StaticAtom](magic))

  ctx2.addEventGetSetImpl(obj, id, atoms, eventReflectGet, eventReflectSet)

template addEventGetSet*(ctx: JSContext; id: JSClassID;
    atoms: varargs[StaticAtom]): Opt[void] =
  if ctx.getOpaque() == nil:
    return ok()
  let proto = ctx.getClassProto(id)
  ctx.addEventGetSetObj(proto, id, atoms)

# AbortSignal
proc toSignalReason(ctx: JSContext; reason: JSValueConst): JSValueTraced =
  if not JS_IsUndefined(reason):
    return ctx.dupTrace(reason)
  JS_ThrowDOMException(ctx, "AbortError", "aborted (core not dumped)")
  return trace(JS_GetException(ctx))

jsClassDef(AbortSignal):
  jsextends EventTargetDef

  proc addAbortSignalEvents(ctx: JSContext): Opt[void] =
    ctx.addEventGetSet(classDef.id, satAbort)

  jsget AbortSignal, reason

  proc aborted*(this: AbortSignal): bool {.jsfget.} =
    not JS_IsUndefined(this.reason)

  proc mark(rt: JSRuntime; this: AbortSignal; markFun: JS_MarkFunc) {.
      jsmark.} =
    for it in this.abortSteps:
      JS_MarkValue(rt, it, markFun)

  proc abort(ctx: JSContext; reason = JS_UNDEFINED.vc): AbortSignal
      {.jsstfunc.} =
    ctx.jsNew AbortSignalObj(reason: ctx.toSignalReason(reason))

  proc throwIfAborted(ctx: JSContext; signal: AbortSignal): JSValue
      {.jsfunc.} =
    if signal.aborted:
      return JS_Throw(ctx, JS_DupValue(ctx, signal.reason.vc))
    return JS_UNDEFINED

  #TODO _any

# AbortController
jsClassDef(AbortController):
  jsget AbortController, signal

  proc newAbortController*(ctx: JSContext): AbortController {.jsctor.} =
    let signal = ctx.jsNew AbortSignalObj(reason: trace(JS_UNDEFINED))
    if signal == nil:
      return AbortController(nil)
    ctx.jsNew AbortControllerObj(signal: signal)

  proc abort*(ctx: JSContext; this: AbortController; reason = JS_UNDEFINED.vc):
      JSValue {.jsfunc.} =
    let signal = this.signal
    if JS_IsUndefined(signal.reason):
      signal.reason = ctx.toSignalReason(reason)
      #TODO dependent signals
      var steps = move(signal.abortSteps)
      for step in steps.mitems:
        discard ?trace(ctx.call(move(step), JS_UNDEFINED.vc))
      let event = ctx.newTrustedEvent(satAbort, signal.asEventTarget,
        bubbles = false, cancelable = false)
      if event != nil:
        signal.asEventTarget.fireEvent(event)
    return JS_UNDEFINED

proc addEventTarget*(ctx: JSContext): JSCode =
  # must do this first, so that we can init Window ASAP
  ctx.registerClass(EventTargetDef)

proc addEventModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(EventDef)
  ?ctx.registerClass(CustomEventDef)
  ?ctx.registerClass(MessageEventDef)
  ?ctx.registerClass(SubmitEventDef)
  ?ctx.registerClass(UIEventDef)
  ?ctx.registerClass(MouseEventDef)
  ?ctx.registerClass(InputEventDef)
  ?ctx.registerClass(ProgressEventDef)
  ?ctx.registerClass(ToggleEventDef)
  ?ctx.defineConsts(EventDef.id, EventPhase)
  ?ctx.registerClass(MutationRecordDef)
  ?ctx.registerClass(MutationObserverDef)
  ?ctx.registerClass(AbortSignalDef)
  ?ctx.addAbortSignalEvents()
  ?ctx.registerClass(AbortControllerDef)
  ok()

{.pop.} # raises: []
