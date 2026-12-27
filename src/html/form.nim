# Form-related DOM interfaces.

{.push raises: [].}

import config/conftypes
import config/history
import encoding/charset
import encoding/encoder
import html/catom
import html/dom
import html/domexception
import html/event
import html/window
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
import server/blob
import server/headers
import server/request
import server/url
import utils/assert
import utils/cowstr
import utils/opt
import utils/twtstr

type
  FormMethod* = enum
    fmGet = "get"
    fmPost = "post"
    fmDialog = "dialog"

  FormEncodingType* = enum
    fetUrlencoded = "application/x-www-form-urlencoded",
    fetMultipart = "multipart/form-data",
    fetTextPlain = "text/plain"

  InputType* = enum
    itText = "text"
    itButton = "button"
    itCheckbox = "checkbox"
    itColor = "color"
    itDate = "date"
    itDatetimeLocal = "datetime-local"
    itEmail = "email"
    itFile = "file"
    itHidden = "hidden"
    itImage = "image"
    itMonth = "month"
    itNumber = "number"
    itPassword = "password"
    itRadio = "radio"
    itRange = "range"
    itReset = "reset"
    itSearch = "search"
    itSubmit = "submit"
    itTel = "tel"
    itTime = "time"
    itURL = "url"
    itWeek = "week"

  ButtonType* = enum
    btSubmit = "submit"
    btReset = "reset"
    btButton = "button"

type
  HTMLFormControlsCollectionObj = object of HTMLCollectionObj

  HTMLFormControlsCollection = JSRef[HTMLFormControlsCollectionObj]

  HTMLOptionsCollectionObj = object of HTMLCollectionObj

  HTMLOptionsCollection = JSRef[HTMLOptionsCollectionObj]

  RadioNodeListObj = object of NodeListObj

  RadioNodeList = JSRef[RadioNodeListObj]

  HTMLFormElement* = JSRef[HTMLFormElementObj]

  HTMLFormElementObj = object of HTMLElementObj
    constructingEntryList*: bool
    firing*: bool
    controlsHead: FormAssociatedElement
    controlsTail: FormAssociatedElement
    relList: DOMTokenArray

  FormAssociatedElement* = JSRef[FormAssociatedElementObj]

  FormAssociatedElementObj* = object of HTMLElementObj
    form*: HTMLFormElement
    prev: FormAssociatedElement # previous control in form
    next: FormAssociatedElement # next control in form
    parserInserted*: bool

  HTMLButtonElement* = JSRef[HTMLButtonElementObj]

  HTMLButtonElementObj = object of FormAssociatedElementObj
    buttonType*: ButtonType

  HTMLSelectElement* = JSRef[HTMLSelectElementObj]

  HTMLSelectElementObj = object of FormAssociatedElementObj
    userValidity: bool

  HTMLOptionElement* = JSRef[HTMLOptionElementObj]

  HTMLOptionElementNil = JSNullRef[HTMLOptionElementObj]

  HTMLOptionElementObj = object of HTMLElementObj
    selected*: bool
    dirty: bool

  HTMLInputElement* = JSRef[HTMLInputElementObj]

  HTMLInputElementObj = object of FormAssociatedElementObj
    inputType*: InputType
    internalValue: Str
    internalChecked: bool
    internalFiles: FileList # may be nil
    xcoord*: int32
    ycoord*: int32

  HTMLTextAreaElement* = JSRef[HTMLTextAreaElementObj]

  HTMLTextAreaElementObj = object of FormAssociatedElementObj
    dirty: bool
    internalValue: DOMString

  HTMLOutputElement = JSRef[HTMLOutputElementObj]

  HTMLOutputElementObj = object of FormAssociatedElementObj
    dirty: bool
    internalValue: Str

  HTMLLabelElement* = JSRef[HTMLLabelElementObj]

  HTMLLabelElementObj = object of HTMLElementObj

  HTMLAreaElement = JSRef[HTMLAreaElementObj]

  HTMLAreaElementObj = object of HTMLHyperlinkElementObj

# Forward declarations
proc resetFormOwner(element: FormAssociatedElement)
proc canSubmitImplicitly*(form: HTMLFormElement): bool

proc files*(this: HTMLInputElement): FileList
proc checked*(input: HTMLInputElement): bool
proc setChecked*(input: HTMLInputElement; b: bool)
proc value*(this: HTMLInputElement): Str
proc setValue*(this: HTMLInputElement; value: sink Str)
proc selectedIndex*(this: HTMLSelectElement): int32
proc setSelectedness(select: HTMLSelectElement)
proc defaultValue(this: HTMLOutputElement): DOMString
proc value*(option: HTMLOptionElement): Str
proc value*(this: HTMLTextAreaElement): DOMString

proc getClassID(t: typedesc[HTMLAreaElement]): JSClassID
proc getClassID(t: typedesc[HTMLOutputElement]): JSClassID
proc getClassID(t: typedesc[HTMLTextAreaElement]): JSClassID
proc getClassID(t: typedesc[RadioNodeList]): JSClassID
proc getClassID*(t: typedesc[FormAssociatedElement]): JSClassID
proc getClassID*(t: typedesc[HTMLButtonElement]): JSClassID
proc getClassID*(t: typedesc[HTMLFormElement]): JSClassID
proc getClassID*(t: typedesc[HTMLInputElement]): JSClassID
proc getClassID*(t: typedesc[HTMLOptionElement]): JSClassID
proc getClassID*(t: typedesc[HTMLSelectElement]): JSClassID

iterator controls(form: HTMLFormElement): FormAssociatedElement {.inline.} =
  var control = form.controlsHead
  while control != nil:
    yield control
    control = control.next

iterator inputs(form: HTMLFormElement): HTMLInputElement {.inline.} =
  for control in form.controls:
    let control = control as HTMLInputElement
    if control != nil:
      yield control

iterator radiogroup(input: HTMLInputElement): HTMLInputElement {.inline.} =
  let name = input.asElement.name
  if name != CAtomNull and name != satUempty:
    if input.form != nil:
      for input in input.form.inputs:
        if input.asElement.name == name and input.inputType == itRadio:
          yield input
    else:
      let document = input.asNode.document
      for input in document.asParentNode.elementDescendants(ttInput):
        let input = input as HTMLInputElement
        if input.form == nil and input.asElement.name == name and
            input.inputType == itRadio:
          yield input

iterator options*(select: HTMLSelectElement): HTMLOptionElement {.inline.} =
  for child in select.asParentNode.elementList:
    if (let child = child as HTMLOptionElement; child != nil):
      yield child
    elif child.tagType == ttOptgroup:
      for opt in child.asParentNode.elementList:
        if (let opt = opt as HTMLOptionElement; opt != nil):
          yield opt

# Element extensions
proc insertionStepsForm(element: Element) {.exportc: "cha_$1".} =
  if element.tagType == ttOption:
    let parent = element.asNode.parentElement
    if parent != nil:
      var select = parent as HTMLSelectElement
      if select == nil and parent.tagType == ttOptgroup:
        select = parent.asNode.parentElement as HTMLSelectElement
      if select != nil:
        select.setSelectedness()
  if (let element = element as FormAssociatedElement; element != nil):
    if not element.parserInserted:
      element.resetFormOwner()

proc removingStepsForm(element: Element) {.exportc: "cha_$1".} =
  if (let element = element as FormAssociatedElement; element != nil):
    element.resetFormOwner()
  elif (let form = element as HTMLFormElement; form != nil):
    for control in form.controls:
      control.resetFormOwner()

proc movingStepsForm(element: Element) {.exportc: "cha_$1".} =
  let element = element as FormAssociatedElement
  if element != nil and element.form != nil and
      element.form.asNode.rootNode != element.asNode.rootNode:
    element.resetFormOwner()

proc cloningStepsForm(old, clone: Element) {.exportc: "cha_$1".} =
  if (let clone = clone as HTMLInputElement; clone != nil):
    let old = old as HTMLInputElement
    clone.inputType = old.inputType
    clone.setValue(old.value)
    #TODO dirty value flag
    clone.setChecked(old.checked)
    #TODO dirty checkedness flag

proc reflectAttributeForm(element: Element; name: StaticAtom; value: StrNil)
    {.exportc: "cha_$1".} =
  case element.tagType
  of ttInput:
    let input = element as HTMLInputElement
    case name
    of satValue: input.setValue(value.asStr)
    of satChecked: input.setChecked(value != nil)
    of satType:
      input.inputType =
        parseEnumNoCase[InputType](value.asStr.toOpenArray()).get(itText)
    else: discard
  of ttOption:
    let option = element as HTMLOptionElement
    if name == satSelected:
      option.selected = value != nil
  of ttButton:
    let button = element as HTMLButtonElement
    if name == satType:
      button.buttonType =
        parseEnumNoCase[ButtonType](value.asStr).get(btSubmit)
  of ttArea:
    let area = element as HTMLAreaElement
    if name == satHref:
      element.flags.excl(efVisited)
      let document = element.asNode.document
      if document.window != nil and document.window.history != nil and
          document.window.history.len > 0:
        let url = document.parseURL0(value.asStr)
        if url != nil and url.schemeType != stBlob:
          url.username = str("")
          url.password = str("")
          if url.toStr() in document.window.history:
            element.flags.incl(efVisited)
    elif name == satRel:
      area.asElement.reflectTokens(area.relList, satRel, value.asStr)
  else: discard

proc getElementForm(element: HTMLElement): HTMLElement {.exportc: "cha_$1".} =
  let element = element as FormAssociatedElement
  if element != nil:
    return element.form.asHTMLElement
  HTMLElement(nil)

proc parseFormMethod(s: Str): FormMethod =
  return parseEnumNoCase[FormMethod](s).get(fmGet)

proc getFormMethodAttr(element: HTMLElement; name: StaticAtom): Str
    {.exportc: "cha_$1".} =
  let s = element.asElement.attr(name)
  if name == satFormmethod and s == "":
    return str("")
  return parseFormMethod(s).toStr()

proc isSubmitButton(element: Element): bool =
  if (let element = element as HTMLButtonElement; element != nil):
    return element.buttonType == btSubmit
  elif (let element = element as HTMLInputElement; element != nil):
    return element.inputType in {itSubmit, itImage}
  return false

proc isButton*(element: Element): bool =
  if element.tagType == ttButton:
    return true
  if (let element = element as HTMLInputElement; element != nil):
    return element.inputType in {itSubmit, itButton, itReset, itImage}
  return false

proc getFormAction*(element: Element): Str =
  if element.isSubmitButton():
    if element.attrb(satFormaction):
      return element.attr(satFormaction)
  if (let element = element as FormAssociatedElement; element != nil):
    let form = element.form.asElement
    if form != nil:
      if form.attrb(satAction):
        return form.attr(satAction)
  if element.tagType == ttForm:
    return element.attr(satAction)
  return str("")

proc getFormEnctype*(element: Element): FormEncodingType =
  if element.tagType == ttForm:
    # Note: see below, this is not in the standard.
    if element.attrb(satEnctype):
      let s = element.attr(satEnctype)
      return parseEnumNoCase[FormEncodingType](s).get(fetUrlencoded)
  if element.isSubmitButton():
    if element.attrb(satFormenctype):
      let s = element.attr(satFormenctype)
      return parseEnumNoCase[FormEncodingType](s).get(fetUrlencoded)
  if (let element = element as FormAssociatedElement; element != nil):
    if (let form = element.form.asElement; form != nil):
      if form.attrb(satEnctype):
        let s = form.attr(satEnctype)
        return parseEnumNoCase[FormEncodingType](s).get(fetUrlencoded)
  return fetUrlencoded

proc getFormMethod*(element: Element): FormMethod =
  if element.tagType == ttForm:
    # The standard says nothing about this, but this code path is reached
    # on implicit form submission and other browsers seem to agree on this
    # behavior.
    return parseFormMethod(element.attr(satMethod))
  if element.isSubmitButton():
    if element.attrb(satFormmethod):
      return parseFormMethod(element.attr(satFormmethod))
  if (let element = element as FormAssociatedElement; element != nil):
    if (let form = element.form.asElement; form != nil):
      if form.attrb(satMethod):
        return parseFormMethod(form.attr(satMethod))
  return fmGet

proc resetElement*(element: Element; ctx: JSContext) =
  case element.tagType
  of ttInput:
    let input = element as HTMLInputElement
    case input.inputType
    of itCheckbox, itRadio:
      input.setChecked(input.asElement.attrb(satChecked))
    of itFile:
      if input.internalFiles != nil:
        input.internalFiles.clear()
    else:
      input.setValue(input.asElement.attr(satValue))
    input.asElement.invalidate()
  of ttSelect:
    let select = element as HTMLSelectElement
    select.userValidity = false
    for option in select.options:
      if option.asElement.attrb(satSelected):
        option.selected = true
      else:
        option.selected = false
      option.dirty = false
      option.asElement.invalidate(dtChecked)
    select.setSelectedness()
  of ttTextarea:
    let textarea = element as HTMLTextAreaElement
    textarea.dirty = false
    textarea.asElement.invalidate()
  of ttOutput:
    let output = element as HTMLOutputElement
    output.asParentNode.replaceAll(ctx, output.defaultValue)
    output.dirty = false
    output.internalValue = str("")
  else: discard

proc isLabelable(element: Element): bool =
  #TODO custom elements
  const LabelableElements = {
    ttButton, ttMeter, ttOutput, ttProgress, ttSelect, ttTextarea
  }
  if element.tagType in LabelableElements:
    return true
  let element = element as HTMLInputElement
  return element != nil and element.inputType != itHidden

# HTMLFormControlsCollection
proc populateCollectionForm(this: Collection) {.exportc: "cha_$1".} =
  let name = this.name
  case name
  of cnFormControls, cnRadioNodeList:
    let root = this.root as HTMLFormElement
    if root != nil:
      for control in root.controls:
        let tagType = control.asHTMLElement.tagType
        if tagType notin ListedElements:
          continue
        let input = control as HTMLInputElement
        if input != nil and input.inputType == itImage:
          continue
        if name == cnRadioNodeList and
            control.id != this.atoms[0] and control.name != this.atoms[0]:
          continue
        this.snapshot.add(control.asNode)
  of cnOptions, cnSelectedOptions:
    let root = this.root as HTMLSelectElement
    if root != nil:
      for child in root.options:
        if name == cnOptions or child.selected:
          this.snapshot.add(child.asNode)
  else:
    discard

jsClassDef(HTMLFormControlsCollection):
  jsextends HTMLCollectionDef

  proc namedItem(ctx: JSContext; this: HTMLFormControlsCollection;
      name: CAtom): JSValue {.jsfunc.} =
    let nodes = this.realm.jsNew RadioNodeListObj(
      root: this.root,
      invalid: false, # populated manually
      atoms: newDOMTokenArray(name),
      name: cnRadioNodeList
    )
    if nodes != nil:
      nodes.asCollection.populateCollectionForm()
      if nodes.snapshot.len == 0:
        return JS_NULL
      if nodes.snapshot.len == 1:
        return ctx.toJS(nodes.snapshot[0])
      nodes.asCollectionLike.attach()
    return ctx.toJSNew(nodes)

  proc names(ctx: JSContext; this: HTMLFormControlsCollection):
      JSPropertyEnumList {.jspropnames.} =
    return ctx.names(this.asHTMLCollection)

  proc getter(ctx: JSContext; this: HTMLFormControlsCollection; atom: JSAtom):
      JSValue {.jsgetownprop.} =
    var u: uint32
    var s: CAtom
    case ctx.fromIdx(atom, u, s)
    of fiIdx: ctx.toJS(this.asHTMLCollection.item(u)).uninitIfNull()
    of fiStr: ctx.namedItem(this, s).uninitIfNull()
    of fiErr: JS_EXCEPTION

# RadioNodeList
jsClassDef(RadioNodeList):
  jsextends NodeListDef

  proc value(this: RadioNodeList): DOMString {.jsfget.} =
    this.asCollection.refreshCollection()
    for node in this.snapshot:
      let input = node as HTMLInputElement
      if input != nil and input.inputType == itRadio and input.checked:
        let u = input.asElement.findAttr(satValue)
        if u != uint32.high:
          return input.asElement.getAttr(u).asDOMString
        return domStr("on")
    domStr("")

  proc setValue(this: RadioNodeList; s: DOMString) {.jsfset: "value".} =
    this.asCollection.refreshCollection()
    for node in this.snapshot:
      let input = node as HTMLInputElement
      if input != nil and input.inputType == itRadio:
        let u = input.asElement.findAttr(satValue)
        if u == uint32.high and s == "on" or
            u != uint32.high and input.asElement.getAttr(u) == s.asStr:
          input.setChecked(true)
          break

# HTMLOptionsCollection
jsClassDef(HTMLOptionsCollection):
  jsextends HTMLCollectionDef

  proc names(ctx: JSContext; this: HTMLOptionsCollection): JSPropertyEnumList
      {.jspropnames.} =
    return ctx.names(this.asHTMLCollection)

  proc getter(ctx: JSContext; this: HTMLOptionsCollection; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    return ctx.getter(this.asHTMLCollection, atom)

  proc add(ctx: JSContext; this: HTMLOptionsCollection; element: Element;
      before = JS_NULL.vc): JSValue {.jsfunc.} =
    if element.tagType notin {ttOption, ttOptgroup}:
      return JS_ThrowTypeError(ctx, "expected option or optgroup element")
    var beforeEl: HTMLElement
    var beforeIdx = -1
    if not JS_IsNull(before) and ctx.fromJS(before, beforeEl).isErr and
        ctx.fromJS(before, beforeIdx).isErr:
      return JS_EXCEPTION
    for it in this.root.ancestors:
      if element == it:
        return ctx.insertThrow("can't add ancestor of select")
    if beforeEl != nil and this.root notin beforeEl.asNode:
      return ctx.insertThrow(nil)
    if element != beforeEl:
      if beforeEl == nil:
        beforeEl = this.asHTMLCollection.item(uint32(beforeIdx)) as HTMLElement
      let parent = if beforeEl != nil:
        beforeEl.asNode.parentNode
      else:
        this.root as ParentNode
      return ctx.insertBeforeUndefined(parent, element.asNode,
        jsNull(beforeEl.asNode))
    return JS_UNDEFINED

  proc remove(ctx: JSContext; this: HTMLOptionsCollection; i: int32)
      {.jsfunc.} =
    let element = this.asHTMLCollection.item(uint32(i))
    if element != nil:
      element.asNode.remove(ctx)

  proc length(this: HTMLOptionsCollection): uint32 {.jsfget.} =
    this.asCollection.getLength()

  proc setLength(ctx: JSContext; this: HTMLOptionsCollection; n: uint32)
      {.jsfset: "length".} =
    let len = this.length
    if n > len:
      if n <= 100_000: # LOL
        let parent = this.root as ParentNode
        let document = parent.asNode.document
        for i in 0 ..< n - len:
          let option = document.newHTMLElement(ctx, ttOption)
          if option == nil:
            break
          parent.append(ctx, option.asNode)
    else:
      for i in 0 ..< len - n:
        let it = this.asHTMLCollection.item(uint32(i))
        it.asNode.remove(ctx)

  proc setter(ctx: JSContext; this: HTMLOptionsCollection; atom: JSAtom;
      value: HTMLOptionElementNil): JSValue {.jssetprop.} =
    var u: uint32
    case ctx.fromIdx(atom, u)
    of fiIdx: discard
    of fiStr: return JS_UNINITIALIZED
    let element = this.asHTMLCollection.item(u)
    let value = value.get.asNode
    if value == nil:
      if element != nil:
        element.asNode.remove(ctx)
      return JS_UNDEFINED
    let parent = this.root as ParentNode
    if element != nil:
      return ctx.replaceChildWithThrow(parent, element.asNode, value)
    let len = this.length
    let document = parent.asNode.document
    for i in len ..< u:
      let option = document.newHTMLElement(ctx, ttOption)
      if option == nil:
        return JS_EXCEPTION
      parent.append(ctx, option.asNode)
    ctx.insertBeforeUndefined(parent, value, jsNull(Node))

  proc selectedIndex(this: HTMLOptionsCollection): int {.jsfget.} =
    return (this.root as HTMLSelectElement).selectedIndex

# FormAssociatedElement
proc setForm*(element: FormAssociatedElement; form: HTMLFormElement) =
  element.form = form
  if form.controlsTail == nil:
    form.controlsHead = element
  else:
    form.controlsTail.next = element
  element.prev = form.controlsTail
  form.controlsTail = element
  form.asNode.document.invalidateCollections(cnFormControls, cnRadioNodeList)

proc canSubmitOnClick*(fae: FormAssociatedElement): bool =
  if fae.form == nil:
    return false
  fae.asElement.isSubmitButton() or fae.form.canSubmitImplicitly()

proc resetFormOwner(element: FormAssociatedElement) =
  element.parserInserted = false
  if element.form != nil:
    if element.asHTMLElement.tagType notin ListedElements:
      return
    let lastForm = element.asNode.findAncestor(ttForm)
    if not element.asElement.attrb(satForm) and lastForm == element.form:
      return
  let form = element.form
  if form != nil:
    if element.prev == nil:
      form.controlsHead = element.next
    else:
      element.prev.next = element.next
    if element.next == nil:
      form.controlsTail = element.prev
    else:
      element.next.prev = element.prev
    element.prev = FormAssociatedElement(nil)
    element.next = FormAssociatedElement(nil)
    element.form = HTMLFormElement(nil)
  if element.asHTMLElement.tagType in ListedElements and
      element.asNode.isConnected:
    let id = element.asElement.attr(satForm).toAtom()
    let form = element.asNode.document.asRootNode.getElementById(id) as
      HTMLFormElement
    if form != nil:
      element.setForm(form)
  if element.form == nil:
    for ancestor in element.asNode.ancestors:
      let ancestor = ancestor as HTMLFormElement
      if ancestor != nil:
        element.setForm(ancestor)

const AutoDirInput = {
  itHidden, itText, itSearch, itTel, itURL, itEmail, itPassword, itSubmit,
  itReset, itButton
}

jsClassPublicDef(FormAssociatedElement): # fake class
  jsextends HTMLElementDef

# <area>
jsClassDef(HTMLAreaElement):
  jsextends HTMLHyperlinkElementDef

  proc toString(this: HTMLAreaElement): Str {.jsfunc.} =
    if href := this.asElement.reinitURL():
      return href.toStr()
    return str("")

  proc getRelList(this: HTMLAreaElement): DOMTokenList {.jsfget: "relList".} =
    this.asElement.getDOMTokenList(this.relList, satRel)

  proc setRelList(ctx: JSContext; this: HTMLAreaElement; ds: sink DOMString) {.
      jsfset: "relList".} =
    this.asElement.setAttr(ctx, satRel, ds)

# <button>
jsClassPublicDef(HTMLButtonElement):
  jsextends FormAssociatedElementDef

  jsget HTMLButtonElement, buttonType, "type"

  proc setType(ctx: JSContext; this: HTMLButtonElement; s: sink DOMString) {.
      jsfset: "type".} =
    this.asElement.setAttr(ctx, satType, s)

# <form>
proc canSubmitImplicitly*(form: HTMLFormElement): bool =
  const BlocksImplicitSubmission = {
    itText, itSearch, itURL, itTel, itEmail, itPassword, itDate, itMonth,
    itWeek, itTime, itDatetimeLocal, itNumber
  }
  var found = false
  for control in form.controls:
    let input = control as HTMLInputElement
    if input != nil:
      if input.inputType in BlocksImplicitSubmission:
        if found:
          return false
        found = true
    elif control.asElement.isSubmitButton():
      return false
  return true

proc resetForm*(form: HTMLFormElement; ctx: JSContext) =
  for control in form.controls:
    control.asElement.resetElement(ctx)
    control.asElement.invalidate()

# https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#constructing-the-form-data-set
# Warning: we skip the first "constructing entry list" check; the caller must
# do it.
proc constructEntryList(form: HTMLFormElement; submitter: HTMLElement;
    charset = csUtf8): seq[FormDataEntry] =
  chaAssert not form.constructingEntryList
  form.constructingEntryList = true
  var entrylist: seq[FormDataEntry] = @[]
  for field in form.controls:
    if field.asNode.findAncestor(ttDatalist) != nil or
        field.asElement.attrb(satDisabled) or
        field.asElement.isButton() and submitter != field:
      continue
    if (let field = field as HTMLInputElement; field != nil):
      if field.inputType in {itCheckbox, itRadio} and not field.checked:
        continue
      if field.inputType == itImage:
        var name = initGrowbuf(field.asElement.attr(satName))
        if name != "":
          name &= '.'
        entrylist.add((initStrM(name, 'x'), field.xcoord.toStr()))
        name &= 'y'
        entrylist.add((name.toStr(), field.ycoord.toStr()))
        continue
    #TODO custom elements
    let name = field.asElement.attr(satName)
    if name == "":
      continue
    if (let field = field as HTMLSelectElement; field != nil):
      for option in field.options:
        if option.selected and not option.asElement.isDisabled:
          entrylist.add((name, option.value))
    elif (let field = field as HTMLInputElement; field != nil):
      case field.inputType
      of itCheckbox, itRadio:
        let v = field.asElement.attr(satValue)
        let value = if v != "":
          v
        else:
          str("on")
        entrylist.add((name, value))
      of itFile:
        for file in field.files:
          entrylist.add(FormDataEntry(
            name: name,
            filename: file.name,
            isstr: false,
            value: file.asBlob
          ))
      of itHidden:
        if name.equalsIgnoreCase("_charset_"):
          entrylist.add((name, charset.toStr()))
        else:
          entrylist.add((name, field.value))
      else:
        entrylist.add((name, field.value))
    elif (let field = field as HTMLButtonElement; field != nil):
      entrylist.add((name, field.asElement.attr(satValue)))
    elif (let field = field as HTMLTextAreaElement; field != nil):
      entrylist.add((name, field.value.asStr))
    else:
      chaAssert false
    let input = field as HTMLInputElement
    if field.asHTMLElement.tagType == ttTextarea or
        input != nil and input.inputType in AutoDirInput:
      let dirname = field.asElement.attr(satDirname)
      if dirname != "":
        let dir = str("ltr") #TODO bidi
        entrylist.add((dirname, dir))
  form.constructingEntryList = false
  move(entrylist)

proc serializePlainTextFormData(entryList: seq[FormDataEntry]): Str =
  var buf = initGrowbuf()
  for entry in entryList:
    let value = if entry.isstr: entry.svalue else: entry.name
    buf.addM(entry.name, '=', value, "\r\n")
  buf.toStr()

# https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#multipart/form-data-encoding-algorithm
proc makeCRLF(s: Str): Str =
  var buf = initGrowbufOfCap(s.len)
  for i, c in s:
    if c == '\n' and (i == 0 or s[i - 1] != '\r'):
      buf &= '\r'
    buf &= c
    if c == '\r' and (i + 1 >= s.len or s[i + 1] != '\n'):
      buf &= '\n'
  buf.toStr()

proc serializeFormURLEncoded(list: seq[FormDataEntry]; charset = csUtf8;
    spaceAsPlus = true; questionMark = false): Str =
  # https://url.spec.whatwg.org/#urlencoded-serializing
  var buf = initGrowbuf()
  if questionMark and list.len > 0:
    buf &= '?'
  for entry in list:
    let value = if entry.isstr: entry.svalue else: entry.name
    if charset != csUtf8:
      let name = entry.name.encodeAll(charset)
      let value = value.encodeAll(charset)
      buf.addFormKVPair(name, value, spaceAsPlus)
    else:
      buf.addFormKVPair(entry.name, value, spaceAsPlus)
  buf.toStr()

proc pickCharset(form: HTMLFormElement): Charset =
  if form.asElement.attrb(satAcceptCharset):
    let input = form.asElement.attr(satAcceptCharset)
    for label in input.split(AsciiWhitespace):
      let charset = getCharset(label)
      if charset != csUnknown:
        return charset.getOutputEncoding()
    return csUtf8
  return form.asNode.document.charset.getOutputEncoding()

# https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#form-submission-algorithm
# note: for the most part, this is a pure function so long as you set
# dispatchEvent = false, which is useful for checking what a form
# submission will do in advance
proc submitFormInit*(form: HTMLFormElement; window: Window;
    submitter: HTMLElement; dispatchEvent = true): Request =
  if form.constructingEntryList:
    return Request(nil)
  if dispatchEvent and window.settings.scripting != smFalse:
    if form.firing:
      return Request(nil)
    form.firing = true
    #TODO user validity/validity constraints
    let jsSubmitter = if submitter != form:
      submitter.asEventTarget
    else:
      EventTarget(nil)
    let event = form.realm.newSubmitEvent(satSubmit.view(), SubmitEventInit(
      submitter: EventTargetHTMLElement(jsSubmitter),
      bubbles: true,
      cancelable: true
    )).asEvent
    if event != nil:
      event.setTrusted()
      let canceled = window.realm.dispatch(form.asEventTarget, event)
      form.firing = false
      if canceled:
        return Request(nil)
  let charset = form.pickCharset()
  var entryList = form.constructEntryList(submitter, charset)
  let document = form.asNode.document
  let action = submitter.asElement.getFormAction()
  let parsedAction = if action != "":
    document.parseURL0(action)
  else:
    newURL(document.url)
  if parsedAction == nil:
    return Request(nil)
  let enctype = submitter.asElement.getFormEnctype()
  let formMethod = submitter.asElement.getFormMethod()
  let httpMethod = case formMethod
  of fmDialog: return Request(nil) #TODO
  of fmGet: hmGet
  of fmPost: hmPost
  #TODO target, noopener
  chaAssert httpMethod in {hmGet, hmPost}
  let schemeType = parsedAction.schemeType
  if schemeType == stMailto:
    if httpMethod == hmGet:
      # mail with headers
      let search = serializeFormURLEncoded(entryList, charset,
        spaceAsPlus = false, questionMark = true)
      parsedAction.setSearch(search)
      return window.realm.newRequest(parsedAction, httpMethod)
    # mail as body
    let body = if enctype == fetTextPlain: # ignores charset
      percentEncode(serializePlainTextFormData(entryList),
        PathPercentEncodeSet)
    else:
      serializeFormURLEncoded(entryList, charset)
    parsedAction.search = if parsedAction.search == "" or
        parsedAction.search == "?":
      initStrM("?body=", body)
    else:
      initStrM(parsedAction.search, "&body=", body)
    return window.realm.newRequest(parsedAction, httpMethod)
  elif schemeType in {stFtp, stJavascript} or
      schemeType == stData and httpMethod == hmPost:
    return window.realm.newRequest(parsedAction) # get action URL
  elif httpMethod == hmGet:
    # mutate action URL
    let search = serializeFormURLEncoded(entryList, charset,
      questionMark = true)
    parsedAction.setSearch(search)
    return window.realm.newRequest(parsedAction, httpMethod)
  else:
    # submit as entity body
    var contentType = enctype.toStr()
    let body = case enctype
    of fetUrlencoded:
      RequestBody(t: rbtString, s: serializeFormURLEncoded(entryList, charset))
    of fetMultipart:
      let formData = form.realm.newFormData0()
      if formData == nil:
        return Request(nil)
      formData.entries = move(entryList)
      for entry in formData.entries.mitems:
        if charset != csUtf8:
          entry.name = entry.name.encodeAll(charset)
          if entry.isstr:
            entry.svalue = entry.svalue.encodeAll(charset)
        entry.name = makeCRLF(entry.name)
        if entry.isstr:
          entry.svalue = makeCRLF(entry.svalue)
      contentType = formData.getContentType()
      RequestBody(t: rbtMultipart, multipart: formData)
    of fetTextPlain:
      var text = serializePlainTextFormData(entryList)
      if charset != csUtf8:
        text = text.encodeAll(charset)
      RequestBody(t: rbtString, s: text)
    let ctx = window.realm
    let headers = ctx.newHeaders(hgRequest, @{
      byteStr("Content-Type"): contentType.asByteString
    })
    if headers == nil:
      return Request(nil)
    return ctx.newRequest(parsedAction, httpMethod, headers, body)

proc newFormDataImpl(ctx: JSContext; argv: varargs[JSValueConst]):
    Opt[FormData] {.exportc: "cha_$1".} =
  let this = ctx.newFormData0()
  if this != nil and argv.len > 0:
    var form: HTMLFormElement
    var submitter: HTMLElement
    ?ctx.fromJS(argv[0], form)
    if argv.len > 1:
      ?ctx.fromJS(argv[1], submitter)
      if not submitter.asElement.isSubmitButton():
        JS_ThrowDOMException(ctx, "InvalidStateError",
          "submitter must be a submit button")
        return err()
      if (submitter as FormAssociatedElement).form != form:
        JS_ThrowDOMException(ctx, "InvalidStateError",
          "submitter's form owner is not form")
        return err()
    if not form.constructingEntryList:
      this.entries = constructEntryList(form, submitter)
  ok(this)

jsClassPublicDef(HTMLFormElement):
  jsextends HTMLElementDef

  proc getRelList(this: HTMLFormElement): DOMTokenList {.jsfget: "relList".} =
    this.asElement.getDOMTokenList(this.relList, satRel)

  proc setRelList(ctx: JSContext; this: HTMLFormElement; s: sink DOMString) {.
      jsfset: "relList".} =
    this.asElement.setAttr(ctx, satRel, s)

  proc elements(this: HTMLFormElement): HTMLFormControlsCollection
      {.jsnfget.} =
    var collection = this.asNode.getLiveCollection(cnFormControls) as
      HTMLFormControlsCollection
    if collection == nil:
      collection = this.realm.jsNew HTMLFormControlsCollectionObj(
        root: this.asNode,
        invalid: true,
        name: cnFormControls
      )
      if collection != nil:
        collection.asCollectionLike.attach()
    collection

  proc names(ctx: JSContext; this: HTMLFormElement): JSPropertyEnumList
      {.jspropnames.} =
    let elements = this.elements()
    if elements == nil:
      return JSPropertyEnumList() # OOM
    return ctx.names(elements.asHTMLCollection)

  proc getter(ctx: JSContext; this: HTMLFormElement; atom: JSAtom): JSValue
      {.jsgetownpropall.} =
    let elements = this.elements()
    if elements == nil:
      return JS_EXCEPTION # OOM
    return ctx.getter(elements, atom)

  proc length(this: HTMLFormElement): uint32 {.jsfget.} =
    let elements = this.elements()
    if elements == nil:
      return 0
    return elements.asCollection.getLength()

# <input>
proc setValue*(this: HTMLInputElement; value: sink Str) =
  this.internalValue = value
  this.asElement.invalidate()

proc addFile*(this: HTMLInputElement; file: WebFile) =
  this.files.add(file)
  this.asElement.invalidate()

proc inputString*(input: HTMLInputElement): Str =
  case input.inputType
  of itCheckbox, itRadio:
    if input.checked:
      return str("*")
    return str(" ")
  of itPassword:
    return '*'.repeat(input.value.toOpenArray().pointLen)
  of itReset:
    if input.asElement.attrb(satValue):
      return input.internalValue
    return str("RESET")
  of itSubmit, itButton:
    if input.asElement.attrb(satValue):
      return input.internalValue
    return str("SUBMIT")
  of itFile:
    return input.files.getName()
  else:
    return input.internalValue

jsClassPublicDef(HTMLInputElement):
  jsextends FormAssociatedElementDef

  jsget HTMLInputElement, inputType, "type"

  proc value*(this: HTMLInputElement): Str {.jsfget.} =
    this.internalValue

  proc setValue(this: HTMLInputElement; ds: sink DOMString) {.
      jsfset: "value".} =
    this.setValue(ds.asStr)

  proc setType(ctx: JSContext; this: HTMLInputElement; s: sink DOMString) {.
      jsfset: "type".} =
    this.asElement.setAttr(ctx, satType, s)

  proc checked*(input: HTMLInputElement): bool {.jsfget.} =
    return input.internalChecked

  proc setChecked*(input: HTMLInputElement; b: bool) {.jsfset: "checked".} =
    # Note: input elements are implemented as a replaced text, so we must
    # fully invalidate them on checked change.
    if input.inputType == itRadio and b:
      for radio in input.radiogroup:
        radio.asElement.invalidate(dtChecked)
        radio.asElement.invalidate()
        radio.internalChecked = false
    input.asElement.invalidate(dtChecked)
    input.asElement.invalidate()
    input.internalChecked = b

  proc files*(this: HTMLInputElement): FileList {.jsfget.} =
    if this.internalFiles == nil:
      this.internalFiles = this.realm.newFileList()
    this.internalFiles

  proc select(ctx: JSContext; input: HTMLInputElement) {.jsfunc.} =
    input.asElement.focus()

# <label>
jsClassDef(HTMLLabelElement):
  jsextends HTMLElementDef

  proc control*(label: HTMLLabelElement): HTMLElement {.jsfget.} =
    let u = label.asElement.findAttr(satFor)
    if u != uint32.high:
      let id = label.asElement.getAttr(u).toAtom()
      let element = label.asNode.document.asRootNode.getElementById(id)
      if element != nil and element.isLabelable():
        return element as HTMLElement
      return HTMLElement(nil)
    for element in label.asParentNode.elementDescendants:
      if element.isLabelable():
        return element as HTMLElement
    return HTMLElement(nil)

  proc form(label: HTMLLabelElement): HTMLFormElement {.jsfget.} =
    let control = label.control as FormAssociatedElement
    if control != nil:
      return control.form
    return HTMLFormElement(nil)

# <option>
proc newOption(ctx: JSContext; _: JSValueConst; argc: cint;
    argv: JSValueConstArray): JSValue {.cdecl.} =
  let document = ctx.getDocument()
  let this = document.newHTMLElement(ctx, ttOption) as HTMLOptionElement
  if argc >= 1 and not JS_IsUndefined(argv[0]):
    var text: DOMString
    ?ctx.fromJS(argv[0], text)
    if text.len > 0:
      let node = document.createTextNode(text)
      if node == nil:
        return JS_EXCEPTION
      this.asParentNode.append(ctx, node.asNode)
  if argc >= 2 and not JS_IsUndefined(argv[1]):
    var value: DOMString
    ?ctx.fromJS(argv[1], value)
    this.asElement.setAttr(ctx, satValue, value)
  if argc >= 3:
    var defaultSelected: bool
    ?ctx.fromJS(argv[2], defaultSelected)
    if defaultSelected:
      this.asElement.setAttr(ctx, satSelected, domStr(""))
  if argc >= 4:
    ?ctx.fromJS(argv[3], this.selected)
  ctx.toJS(this)

proc select*(option: HTMLOptionElement): HTMLSelectElement =
  for ancestor in option.asNode.ancestors:
    let select = ancestor as HTMLSelectElement
    if select != nil:
      return select
  return HTMLSelectElement(nil)

jsClassPublicDef(HTMLOptionElement):
  jsextends HTMLElementDef

  jsget HTMLOptionElement, selected

  proc text(option: HTMLOptionElement): Str {.jsfget.} =
    var s: Str
    for child in option.asParentNode.descendants:
      let parent = child.parentElement
      let child = child as Text
      if child != nil and (parent.tagTypeNoNS != ttScript or
          parent.namespaceURI notin [satNamespaceHTML, satNamespaceSVG]):
        s &= child.data.asStr
    s.stripAndCollapse()

  proc value*(option: HTMLOptionElement): Str {.jsfget.} =
    if option.asElement.attrb(satValue):
      return option.asElement.attr(satValue)
    return option.text

  proc setValue(ctx: JSContext; option: HTMLOptionElement;
      ds: sink DOMString) {.jsfset: "value".} =
    option.asElement.setAttr(ctx, satValue, ds)

  proc setSelected*(option: HTMLOptionElement; selected: bool)
      {.jsfset: "selected".} =
    option.asElement.invalidate(dtChecked)
    option.selected = selected
    let select = option.select
    if select != nil and not select.asElement.attrb(satMultiple):
      var firstOption: HTMLOptionElement
      var prevSelected: HTMLOptionElement
      for option in select.options:
        if firstOption == nil:
          firstOption = option
        if option.selected:
          if prevSelected != nil:
            prevSelected.selected = false
            prevSelected.asElement.invalidate(dtChecked)
          prevSelected = option
      if select.asElement.attrul(satSize).get(1) == 1 and
          prevSelected == nil and firstOption != nil:
        firstOption.selected = true
        firstOption.asElement.invalidate(dtChecked)

# <output>
jsClassDef(HTMLOutputElement):
  jsextends FormAssociatedElementDef

  proc getType(this: HTMLOutputElement): Str {.jsfget: "type".} =
    return str("output")

  proc defaultValue(this: HTMLOutputElement): DOMString {.jsfget.} =
    if this.dirty:
      return this.internalValue.asDOMString
    return this.asNode.textContent

  proc setDefaultValue(ctx: JSContext; this: HTMLOutputElement;
      ds: sink DOMString) {.jsfset: "defaultValue".} =
    if this.dirty:
      this.dirty = true
      this.internalValue = ds.asStr
    else:
      this.asParentNode.replaceAll(ctx, ds)

  proc value(this: HTMLOutputElement): DOMString {.jsfget.} =
    this.asNode.textContent

  proc setValue(ctx: JSContext; this: HTMLOutputElement; ds: sink DOMString) {.
      jsfset: "value".} =
    if not this.dirty:
      this.dirty = true
      this.internalValue = this.asNode.textContent.asStr
    this.asParentNode.replaceAll(ctx, ds)

# <select>
proc displaySize(select: HTMLSelectElement): uint32 =
  return select.asElement.attrul(satSize).get(1)

proc setSelectedness(select: HTMLSelectElement) =
  var firstOption: HTMLOptionElement
  var prevSelected: HTMLOptionElement
  if not select.asElement.attrb(satMultiple):
    let displaySize = select.displaySize
    for option in select.options:
      if firstOption == nil:
        firstOption = option
      if option.selected:
        if prevSelected != nil:
          prevSelected.selected = false
          prevSelected.asElement.invalidate(dtChecked)
        prevSelected = option
    if select.displaySize == 1 and prevSelected == nil and firstOption != nil:
      firstOption.selected = true

jsClassPublicDef(HTMLSelectElement):
  jsextends FormAssociatedElementDef

  proc jsType(this: HTMLSelectElement): Str {.jsfget: "type".} =
    if this.asElement.attrb(satMultiple):
      return str("select-multiple")
    return str("select-one")

  proc options(this: HTMLSelectElement): HTMLOptionsCollection {.jsnfget.} =
    var collection = this.asNode.getLiveCollection(cnOptions) as
      HTMLOptionsCollection
    if collection == nil:
      collection = this.realm.jsNew HTMLOptionsCollectionObj(
        root: this.asNode,
        invalid: true,
        name: cnOptions
      )
      if collection != nil:
        collection.asCollectionLike.attach()
    collection

  proc length(ctx: JSContext; this: HTMLSelectElement): uint32 {.jsfget.} =
    let options = this.options()
    if options == nil:
      return 0
    options.asCollection.getLength()

  proc setLength(ctx: JSContext; this: HTMLSelectElement; n: uint32) {.
      jsfset: "length".} =
    let options = this.options()
    if options != nil:
      ctx.setLength(options, n)

  proc names(ctx: JSContext; this: HTMLSelectElement): JSPropertyEnumList
      {.jspropnames.} =
    let elements = this.options()
    if elements == nil:
      return JSPropertyEnumList() # OOM
    return ctx.names(elements.asHTMLCollection)

  proc getter(ctx: JSContext; this: HTMLSelectElement; u: JSAtom): JSValue
      {.jsgetownprop.} =
    let options = this.options()
    if options == nil:
      return JS_EXCEPTION # OOM
    return ctx.getter(options, u)

  proc item(this: HTMLSelectElement; u: uint32): Element {.jsnfunc.} =
    let options = this.options()
    if options != nil:
      options.asHTMLCollection.item(u)
    else:
      Element(nil)

  proc namedItem(ctx: JSContext; this: HTMLSelectElement; atom: CAtom):
      Element {.jsnfunc.} =
    let options = this.options()
    if options != nil:
      options.asHTMLCollection.namedItem(atom)
    else:
      Element(nil)

  proc selectedOptions(this: HTMLSelectElement): HTMLCollection {.jsnfget.} =
    this.asParentNode.getHTMLCollection(cnSelectedOptions)

  proc selectedIndex*(this: HTMLSelectElement): int32 {.jsfget.} =
    var u = 0'u32
    for it in this.options:
      if it.selected:
        return cast[int32](u)
      inc u
    return -1

  proc setSelectedIndex*(this: HTMLSelectElement; n: int32)
      {.jsfset: "selectedIndex".} =
    var u = 0'u32
    for it in this.options:
      if u == uint32(n):
        it.selected = true
        it.dirty = true
      else:
        it.selected = false
      it.asElement.invalidate(dtChecked)
      inc u
    this.asNode.document.invalidateCollections(cnSelectedOptions)

  proc value(this: HTMLSelectElement): Str {.jsfget.} =
    for it in this.options:
      if it.selected:
        return it.value
    return str("")

  proc setValue(this: HTMLSelectElement; value: DOMString) {.jsfset: "value".} =
    var found = false
    for it in this.options:
      if not found and it.value == value.toOpenArray():
        found = true
        it.selected = true
        it.dirty = true
      else:
        it.selected = false
      it.asElement.invalidate(dtChecked)
    this.asNode.document.invalidateCollections(cnSelectedOptions)

  proc showPicker(ctx: JSContext; this: HTMLSelectElement): JSValue
      {.jsfunc.} =
    # Per spec, we should do something if it's being rendered and on
    # transient user activation.
    # If this is ever implemented, then the "is rendered" check must
    # be app mode only.
    return JS_ThrowDOMException(ctx, "NotAllowedError", "not allowed")

  proc add(ctx: JSContext; this: HTMLSelectElement; element: Element;
      before = JS_NULL.vc): JSValue {.jsfunc.} =
    let options = this.options()
    if options == nil:
      return JS_EXCEPTION # OOM
    return ctx.add(options, element, before)

  proc remove(ctx: JSContext; this: HTMLSelectElement;
      idx: varargs[JSValueConst]): Opt[void] {.jsfunc.} =
    if idx.len > 0:
      var i: int32
      ?ctx.fromJS(idx[0], i)
      let options = this.options()
      ctx.remove(options, i)
    else:
      this.asNode.remove(ctx)
    ok()

# <textarea>
jsClassDef(HTMLTextAreaElement):
  jsextends FormAssociatedElementDef

  proc value*(this: HTMLTextAreaElement): DOMString {.jsfget.} =
    if this.dirty:
      return this.internalValue
    return this.asParentNode.childTextContent.asDOMString

  proc setValue*(this: HTMLTextAreaElement; s: sink DOMString) {.
      jsfset: "value".} =
    this.dirty = true
    this.internalValue = s
    this.asElement.invalidate()

  proc defaultValue(this: HTMLTextAreaElement): Str {.jsfget.} =
    this.asParentNode.childTextContent

  proc setDefaultValue(ctx: JSContext; this: HTMLTextAreaElement;
      ds: sink DOMString) {.jsfset: "defaultValue".} =
    this.asParentNode.replaceAll(ctx, ds)

proc newHTMLElementForm(ctx: JSContext; tagType: TagType): HTMLElement {.
    exportc: "cha_$1".} =
  case tagType
  of ttForm: return (ctx.jsNew HTMLFormElementObj()).asHTMLElement
  of ttInput: return (ctx.jsNew HTMLInputElementObj()).asHTMLElement
  of ttSelect: return (ctx.jsNew HTMLSelectElementObj()).asHTMLElement
  of ttOption: return (ctx.jsNew HTMLOptionElementObj()).asHTMLElement
  of ttButton: return (ctx.jsNew HTMLButtonElementObj()).asHTMLElement
  of ttTextarea: return (ctx.jsNew HTMLTextAreaElementObj()).asHTMLElement
  of ttOutput: return (ctx.jsNew HTMLOutputElementObj()).asHTMLElement
  of ttLabel: return (ctx.jsNew HTMLLabelElementObj()).asHTMLElement
  of ttArea: return (ctx.jsNew HTMLAreaElementObj()).asHTMLElement
  else: return HTMLElement(nil)

proc addFormModule*(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(HTMLFormControlsCollectionDef)
  ?ctx.registerClass(RadioNodeListDef)
  ?ctx.registerClass(HTMLOptionsCollectionDef)
  ?ctx.registerFakeClass(FormAssociatedElementDef)
  ?ctx.registerClass(HTMLFormElementDef)
  ?ctx.registerClass(HTMLInputElementDef)
  ?ctx.registerClass(HTMLSelectElementDef)
  ?ctx.registerClass(HTMLOptionElementDef)
  ?ctx.registerClass(HTMLButtonElementDef)
  ?ctx.registerClass(HTMLTextAreaElementDef)
  ?ctx.registerClass(HTMLLabelElementDef)
  ?ctx.registerClass(HTMLOutputElementDef)
  ?ctx.registerClass(HTMLAreaElementDef)
  if ctx.getOpaque() != nil:
    ?ctx.addHyperlinkUtils(HTMLAreaElementDef.id)
    ?ctx.addConstructorAlias(newOption, HTMLOptionElementDef.id, "Option")
    ?ctx.reflectAttributes(HTMLFormElementDef.id, raName, raNovalidate,
      raMethod, raEnctype, raEncoding)
    ?ctx.reflectAttributes(HTMLInputElementDef.id, raRequired, raName,
      raSizeInput, raFormmethod, raSrc, raForm, raMaxStr, raMinStr)
    ?ctx.reflectAttributes(HTMLSelectElementDef.id, raRequired, raName,
      raSizeSelect, raDisabled, raForm)
    ?ctx.reflectAttributes(HTMLOptionElementDef.id, raSelected, raDisabled)
    ?ctx.reflectAttributes(HTMLButtonElementDef.id, raValueStr, raFormmethod)
    ?ctx.reflectAttributes(HTMLTextAreaElementDef.id, raRequired, raName,
      raCols, raRows, raForm)
    ?ctx.reflectAttributes(HTMLLabelElementDef.id, raTarget, raRel, raFor)
    ?ctx.reflectAttributes(HTMLOutputElementDef.id, raName, raFor, raForm)
    ?ctx.reflectAttributes(HTMLAreaElementDef.id, raTarget)
  ok()

{.pop.} # raises: []
