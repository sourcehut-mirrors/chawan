{.push raises: [].}

import css/cssparser
import html/catom
import html/dom
import html/form
import js/jsref
import utils/cowstr
import utils/opt

# Matching is slightly complicated by dependency tracking.
# In general, dependencies must be added for any element whose state
# affects the selectors matched onto the element.  However, consider the
# following situation:
#
#   * to match: x > y:hover
#   * on elements: <z><y>test</y></z>
#
# A naive algorithm would mark a dependency of y on itself, since it
# y:hover depends on y's hover status.  But upon closer inspection, we
# can see that it is *not necessary*: y's parent is x, not z, so no
# matter if y is hovered, matching it again would be pointless.
#
# Hence it is more efficient for us to *continue matching* upon seeing
# y:hover, and discard the dependency once it is determined that the
# parent doesn't match z.
#
# A similar situation arises for compound selectors as well, and even
# selector lists (in case of pseudo-class functions).

# Forward declarations
proc matches(element, scope: Element; cxsel: ComplexSelector;
  depends: var DependencyInfo; ohasDeps: var bool): bool
proc matches(element, scope: Element; sels: CompoundSelector;
  depends: var DependencyInfo; ohasDeps: var bool; host = false): bool

type CaseSensitivity = enum
  csI, csS

proc attrCase(sel: Selector; element: Element): CaseSensitivity =
  case sel.rel.flag
  of rfNone:
    if element.namespaceURI == satNamespaceHTML:
      return csI
    return csS
  of rfS: return csS
  of rfI: return csI

proc matchesAttr(element: Element; sel: Selector): bool =
  let u = element.findAttr(sel.atom)
  if u == uint32.high:
    return false
  if sel.rel.t == rtExists:
    return true # skip Str dup
  let val = element.getAttr(u)
  return case sel.rel.t
  of rtExists: true
  of rtEquals:
    case sel.attrCase(element)
    of csI: val.equalsIgnoreCase(sel.value)
    of csS: val == sel.value
  of rtToken:
    case sel.attrCase(element)
    of csI: val.containsTokenIgnoreCase(sel.value.toOpenArray())
    of csS: val.containsToken(sel.value.toOpenArray())
  of rtBeginDash:
    case sel.attrCase(element)
    of csI:
      val.startsWithIgnoreCase(sel.value) and
        (val.len <= sel.value.len or val[sel.value.len] == '-')
    of csS:
      val.startsWith(sel.value) and
        (val.len <= sel.value.len or val[sel.value.len] == '-')
  of rtStartsWith:
    case sel.attrCase(element)
    of csI: val.startsWithIgnoreCase(sel.value)
    of csS: val.startsWith(sel.value)
  of rtEndsWith:
    case sel.attrCase(element)
    of csI: val.endsWithIgnoreCase(sel.value)
    of csS: val.endsWith(sel.value)
  of rtContains:
    case sel.attrCase(element)
    of csI: sel.value.toLowerAscii() in val.toLowerAscii()
    of csS: sel.value in val

proc matches(element, scope: Element; slist: SelectorList;
    depends: var DependencyInfo; ohasDeps: var bool): bool =
  var pmatch = false
  var rhasDeps = false
  for cxsel in slist:
    var hasDeps = false
    let match = element.matches(scope, cxsel, depends, hasDeps)
    if not hasDeps:
      if match:
        return true
      if pmatch:
        # already seen a matching selector; merge depends and return
        # false.
        break
    else:
      rhasDeps = true
      pmatch = match
  ohasDeps = rhasDeps
  return pmatch

proc matches(element, scope: Element; pc: PseudoClass;
    depends: var DependencyInfo; hasDeps: var bool; host: bool): bool =
  case pc
  of pcFirstChild:
    return element.elIndex == 0
  of pcLastChild:
    let parentNode {.cursor.} = element.asNode.parentNode
    return parentNode != nil and parentNode.lastElementChild == element
  of pcFirstNode: return element.isFirstVisualNode()
  of pcLastNode: return element.isLastVisualNode()
  of pcEmpty: return element.isVisuallyEmpty()
  of pcScope: return element == scope
  of pcOnlyChild:
    let parentNode {.cursor.} = element.asNode.parentNode
    return parentNode != nil and parentNode.firstElementChild == element and
      parentNode.lastElementChild == element
  of pcFirstOfType:
    if element.elIndex == 0:
      return true # fast path
    let parentNode {.cursor.} = element.asNode.parentNode
    return parentNode != nil and
      parentNode.findFirstChildOf(element.localName, element.namespaceURI) ==
        element
  of pcLastOfType:
    let parentNode {.cursor.} = element.asNode.parentNode
    return parentNode != nil and
      parentNode.findLastChildOf(element.localName, element.namespaceURI) ==
        element
  of pcHover:
    hasDeps = true
    depends.add(element, dtHover)
    return element.hover
  of pcRoot:
    return element == element.asNode.document.asParentNode.firstElementChild
  of pcChecked:
    if (let element = element as HTMLInputElement; element != nil):
      hasDeps = true
      depends.add(element.asElement, dtChecked)
      return element.checked
    elif (let element = element as HTMLOptionElement; element != nil):
      hasDeps = true
      depends.add(element.asElement, dtChecked)
      return element.selected
    return false
  of pcFocus:
    hasDeps = true
    depends.add(element, dtFocus)
    return element.asNode.document.focus == element
  of pcTarget:
    hasDeps = true
    depends.add(element, dtTarget)
    return element.asNode.document.target == element
  of pcLink:
    return element.tagType in {ttA, ttArea} and element.attrb(satHref)
  of pcVisited:
    # Matches self-URLs and URLs clicked from the current buffer.
    # See cha-css(7) for details.
    return efVisited in element.flags
  of pcDisabled:
    return element.isDisabled()
  of pcBorderNonzero:
    return element.attrb(satBorder) and element.attrul(satBorder).get(1) != 0
  of pcHost:
    return host
  of pcDefined:
    return element.isDefined()

proc matchesLang(element: Element; lang: Str): bool =
  for element in element.branchElems:
    let u = element.findAttr(satLang)
    if u != uint32.high:
      return element.getAttr(u) == lang
  false

proc matchesNthChild(element, scope: Element; nthChild: CSSNthChild;
    depends: var DependencyInfo; ohasDeps: var bool): bool =
  let parentNode {.cursor.} = element.asNode.parentNode
  if parentNode == nil:
    return false
  let A = nthChild.anb.A # step
  let B = nthChild.anb.B # start
  if nthChild.ofsels.len == 0:
    let i = int64(element.elIndex + 1)
    if A == 0:
      return i == B
    let j = (i - B)
    if A < 0:
      return j <= 0 and j mod A == 0
    return j >= 0 and j mod A == 0
  if element.matches(scope, nthChild.ofsels, depends, ohasDeps):
    var i = 1
    for child in parentNode.elementList:
      if child == element:
        if A == 0:
          return i == B
        let j = (i - B)
        if A < 0:
          return j <= 0 and j mod A == 0
        return j >= 0 and j mod A == 0
      var hasDeps = false
      if child.matches(scope, nthChild.ofsels, depends, hasDeps):
        inc i
      ohasDeps = ohasDeps or hasDeps
  false

proc matchesNthLastChild(element, scope: Element; nthChild: CSSNthChild;
    depends: var DependencyInfo; ohasDeps: var bool): bool =
  let parentNode {.cursor.} = element.asNode.parentNode
  if parentNode == nil:
    return false
  let A = nthChild.anb.A # step
  let B = nthChild.anb.B # start
  if nthChild.ofsels.len == 0:
    let last = parentNode.lastElementChild
    let i = int64(last.elIndex + 1 - element.elIndex)
    if A == 0:
      return i == B
    let j = (i - B)
    if A < 0:
      return j <= 0 and j mod A == 0
    return j >= 0 and j mod A == 0
  if element.matches(scope, nthChild.ofsels, depends, ohasDeps):
    var i = 1
    for child in parentNode.relementList:
      if child == element:
        if A == 0:
          return i == B
        let j = (i - B)
        if A < 0:
          return j <= 0 and j mod A == 0
        return j >= 0 and j mod A == 0
      var hasDeps: bool
      if child.matches(scope, nthChild.ofsels, depends, hasDeps):
        inc i
      ohasDeps = ohasDeps or hasDeps
  false

proc matches(element, scope: Element; sel: Selector;
    depends: var DependencyInfo; ohasDeps: var bool; host: bool): bool =
  case sel.t
  of stType:
    return element.localName == sel.atom
  of stClass:
    return element.hasClass(sel.atom)
  of stId:
    return element.hasId(sel.atom)
  of stAttr:
    return element.matchesAttr(sel)
  of stPseudoClass:
    return element.matches(scope, sel.pc, depends, ohasDeps, host)
  of stUniversal:
    return true
  of stNthChild:
    return element.matchesNthChild(scope, sel.nthChild, depends, ohasDeps)
  of stNthLastChild:
    return element.matchesNthLastChild(scope, sel.nthChild, depends, ohasDeps)
  of stNot:
    return not element.matches(scope, sel.fsels, depends, ohasDeps)
  of stIs, stWhere:
    return element.matches(scope, sel.fsels, depends, ohasDeps)
  of stLang:
    return element.matchesLang(sel.value)
  of stHost:
    return host and element.matches(scope, sel.host.csel, depends, ohasDeps)

proc matches(element, scope: Element; sels: CompoundSelector;
    depends: var DependencyInfo; ohasDeps: var bool; host = false): bool =
  var pmatch = true
  for sel in sels:
    var hasDeps = false
    let match = element.matches(scope, sel, depends, hasDeps, host)
    if not hasDeps:
      if not match:
        return false
      if not pmatch:
        # already seen a matching selector; merge depends and return
        # false.
        break
    else:
      ohasDeps = true
      pmatch = match
  return pmatch

proc matches(element, scope: Element; cxsel: ComplexSelector;
    depends: var DependencyInfo; ohasDeps: var bool): bool =
  var e {.cursor.} = element
  var pmatch = true
  var mdepends = DependencyInfo.default
  for csel in cxsel.ritems:
    var match = false
    var hasDeps = false
    case csel.ct
    of ctNone:
      match = e.matches(scope, csel, mdepends, hasDeps)
    of ctDescendant:
      while true:
        let e2 {.cursor.} = e.asNode.parentNode as Element
        if e2 == nil:
          let shadow {.cursor.} = e.asNode.parentNode as ShadowRoot
          if shadow != nil:
            match = shadow.host.matches(scope, csel, mdepends, hasDeps,
              host = true)
        e = e2
        if e == nil:
          break
        if e.matches(scope, csel, mdepends, hasDeps):
          match = true
          break
    of ctChild:
      if (let e2 {.cursor.} = e.asNode.parentNode as Element; e2 != nil):
        e = e2
        match = e != nil and e.matches(scope, csel, mdepends, hasDeps)
      elif (let shadow {.cursor.} = e.asNode.parentNode as ShadowRoot;
          shadow != nil):
        match = shadow.host.matches(scope, csel, mdepends, hasDeps,
          host = true)
        e = Element(nil)
    of ctNextSibling:
      e = e.previousElementSibling
      match = e != nil and e.matches(scope, csel, mdepends, hasDeps)
    of ctSubsequentSibling:
      var it = e.previousElementSibling
      while it != nil:
        if it.matches(scope, csel, mdepends, hasDeps):
          e = it
          match = true
          break
        it = it.previousElementSibling
    if not hasDeps:
      if not match:
        return false # we can discard depends.
      if not pmatch:
        # already seen a non-matching selector; merge depends and return
        # false.
        break
    else:
      ohasDeps = true
      pmatch = match
    if e == nil:
      break
  depends.merge(mdepends)
  return pmatch

# Note: this modifies "depends".
proc matches*(element, scope: Element; cxsel: ComplexSelector;
    depends: var DependencyInfo): bool =
  var dummy: bool
  return element.matches(scope, cxsel, depends, dummy)

proc matchesList(element, scope: Element; slist: SelectorList): bool {.
    exportc: "cha_$1".} =
  var dummy = DependencyInfo.default
  var dummy2: bool
  return element.matches(scope, slist, dummy, dummy2)

{.pop.} # raises: []
