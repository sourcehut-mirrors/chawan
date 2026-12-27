## Minimal DOMBuilder example. Implements the absolute minimum required
## for htmlparser to work correctly.
##
## For an example of a complete implementation (with JS support and
## document.write), see Chawan's chadombuilder.
##
## Note: this only works with UTF-8 inputs. For a variant that can
## switch encodings when meta tags are encountered etc. see
## [chame/minidom_cs](minidom_cs.html).

{.push raises: [].}

import html/catom
import utils/cowstr

import htmlparser

# Node types
type
  Node* = ref object of RootObj
    childList*: seq[Node]
    parentNode*: Node

  CharacterData* = ref object of Node
    data*: Str

  Comment* = ref object of CharacterData

  Document* = ref object of Node

  Text* = ref object of CharacterData

  DocumentType* = ref object of Node
    name*: Str
    publicId*: Str
    systemId*: Str

  Element* = ref object of Node
    localName*: CAtom
    namespace*: Namespace
    attrs*: AttrDataList
    document*: Document

  DocumentFragment* = ref object of Node

  HTMLTemplateElement* = ref object of Element
    content*: DocumentFragment

type
  MiniDOMBuilder* = ref object of DOMBuilder[Node]
    document*: Document

type
  DOMBuilderImpl = MiniDOMBuilder
  AtomImpl = CAtom
  HandleImpl = Node

include htmlparseriface

iterator ancestors*(node: Node): Node =
  var it = node.parentNode
  while it != nil:
    yield it
    it = it.parentNode

iterator descendants*(node: Node): Node =
  var stack = newSeqOfCap[Node](node.childList.len)
  for i in countdown(node.childList.high, 0):
    stack.add(node.childList[i])
  while stack.len > 0:
    let node = stack.pop()
    yield node
    for i in countdown(node.childList.high, 0):
      stack.add(node.childList[i])

proc findAttribute(element: Element; name: StaticAtom): uint32 =
  for u, it in element.attrs:
    if it.name == name:
      return u
  return uint32.high

proc clone*(node: Node; deep: bool): Node =
  let copy = if node of Element:
    let element = Element(node)
    Node(Element(
      localName: element.localName,
      namespace: element.namespace,
      attrs: element.attrs,
      document: element.document
    ))
  elif node of Text:
    Node(Text(data: Text(node).data))
  elif node of Comment:
    Node(Comment(data: Comment(node).data))
  elif node of Document:
    Node(Document())
  elif node of DocumentType:
    let doctype = DocumentType(node)
    Node(DocumentType(
      name: doctype.name,
      publicId: doctype.publicId,
      systemId: doctype.systemId
    ))
  elif node of DocumentFragment:
    Node(DocumentFragment())
  else:
    chaAssert false
    Node(nil)
  if deep:
    for child in node.childList:
      copy.childList.add(child.clone(deep = true))
  return copy

proc tagType*(element: Element): TagType =
  return element.localName.toTagType()

proc atomToTagTypeImpl(builder: MiniDOMBuilder; atom: CAtom): TagType =
  return atom.toTagType()

proc getDocumentImpl(builder: MiniDOMBuilder): lent Node =
  return builder.document

proc getParentNodeImpl(builder: MiniDOMBuilder; handle: Node): lent Node =
  return handle.parentNode

proc createElement(document: Document; localName: CAtom; namespace: Namespace):
    Element =
  let element = if localName.toTagType() == ttTemplate and
      namespace == nsHTML:
    HTMLTemplateElement(
      content: DocumentFragment()
    )
  else:
    Element()
  element.localName = localName
  element.namespace = namespace
  element.document = document
  return element

proc createHTMLElementImpl(builder: MiniDOMBuilder): Node =
  builder.document.createElement(ttHtml.view(), nsHTML)

proc createElementForTokenImpl(builder: MiniDOMBuilder; localName: CAtom;
    namespace: Namespace; intendedParent: Node; attrs: sink AttrDataList):
    Node =
  let element = builder.document.createElement(localName, namespace)
  element.attrs = move(attrs)
  return element

proc getLocalNameImpl(builder: MiniDOMBuilder; handle: Node): CAtom =
  Element(handle).localName

proc getNamespaceImpl(builder: MiniDOMBuilder; handle: Node): Namespace =
  Element(handle).namespace

proc getTemplateContentImpl(builder: MiniDOMBuilder, handle: Node): lent Node =
  HTMLTemplateElement(handle).content

proc insertBefore(parent, child, before: Node) =
  chaAssert child.parentNode == nil
  if before == nil:
    parent.childList.add(child)
  else:
    let i = parent.childList.find(before)
    parent.childList.insert(child, i)
  child.parentNode = parent

proc insertBeforeImpl(builder: MiniDOMBuilder; parent, child, before: Node) =
  parent.insertBefore(child, before)

proc insertCommentImpl(builder: MiniDOMBuilder; parent: Node;
    text: sink Growbuf; before: Node) =
  let comment = Comment(data: text.toStr())
  parent.insertBefore(comment, before)

proc appendDocumentTypeImpl(builder: MiniDOMBuilder, name, publicId,
    systemId: sink Growbuf) =
  let doctype = DocumentType(
    name: name.toStr(),
    publicId: publicId.toStr(),
    systemId: systemId.toStr()
  )
  builder.document.insertBefore(doctype, nil)

proc insertTextImpl(builder: MiniDOMBuilder; parent: Node; text: sink Str;
    before: Node) =
  chaAssert parent != builder.document
  let prevSibling = if before != nil:
    let i = parent.childList.find(before)
    if i == 0:
      nil
    else:
      parent.childList[i - 1]
  elif parent.childList.len > 0:
    parent.childList[^1]
  else:
    nil
  if prevSibling != nil and prevSibling of Text:
    Text(prevSibling).data &= text
  else:
    let text = Text(data: text)
    parent.insertBefore(text, before)

proc removeImpl(builder: MiniDOMBuilder; child: Node) =
  if child.parentNode != nil:
    let i = child.parentNode.childList.find(child)
    child.parentNode.childList.delete(i)
    child.parentNode = nil

proc moveChildrenImpl(builder: MiniDOMBuilder; fromNode, toNode: Node) =
  let tomove = @(fromNode.childList)
  fromNode.childList.setLen(0)
  for child in tomove:
    child.parentNode = nil
    toNode.insertBefore(child, nil)

proc elementPoppedImpl(builder: MiniDOMBuilder; element: Node) =
  let popped = Element(element)
  if popped.namespace != nsHTML or popped.tagType != ttOption:
    return
  let selected = popped.findAttribute(satSelected) != uint32.high
  for ancestor in popped.ancestors:
    if not (ancestor of Element):
      break
    let ancestor = Element(ancestor)
    if ancestor.namespace != nsHTML or ancestor.tagType != ttSelect:
      continue
    var found: Element = nil
    for child in ancestor.descendants:
      if not (child of Element):
        continue
      let child = Element(child)
      if child.namespace == nsHTML:
        if child.tagType == ttOption and child != popped and not selected:
          # emulate selectedness by declaring the first option selected
          found = nil
          break
        if child.tagType == ttSelectedcontent:
          found = child
    if found != nil:
      for it in found.childList:
        it.parentNode = nil
      found.childList.setLen(0)
      for child in popped.childList:
        found.childList.add(child.clone(deep = true))
    break

proc addAttrsIfMissingImpl(builder: MiniDOMBuilder; handle: Node;
    attrs: AttrDataList) =
  let element = Element(handle)
  for attr in attrs:
    element.attrs.add(attr)
  element.attrs.sortAttrs()

proc setQuirksModeImpl(builder: MiniDOMBuilder; quirksMode: QuirksMode) =
  discard

proc associateWithFormImpl(builder: MiniDOMBuilder;
    element, form, intendedParent: Node) =
  discard

method setEncoding(builder: MiniDOMBuilder; encoding: Str):
    SetEncodingResult {.base, raises: [].} =
  # Provided as a method for minidom_cs to override.
  seContinue

proc setEncodingImpl(builder: MiniDOMBuilder; encoding: Str):
    SetEncodingResult =
  builder.setEncoding(encoding)

proc setScriptAlreadyStartedImpl(builder: MiniDOMBuilder; script: Node) =
  discard

proc newMiniDOMBuilder*(): MiniDOMBuilder =
  let document = Document()
  MiniDOMBuilder(document: document)

proc parseFromStream(parser: var HTML5Parser[Node]; buffer: openArray[char]) =
  let n = buffer.len
  # res can be pcrContinue or pcrScript. pcrStop is only returned
  # on charset switching, and minidom does not support that.
  var res = parser.parseChunk(buffer)
  # Important: we must repeat parseChunk with the same contents for the script
  # end tag result, with reprocess = true.
  #
  # (This is only relevant for calls where scripting = true; with scripting =
  # false, pcrScript would never be returned.)
  var ip = 0
  while res == pcrScript and (ip += parser.getInsertionPoint(); ip != n):
    res = parser.parseChunk(buffer.toOpenArray(ip, n - 1))
  parser.finish()

proc parseHTML*(inputStream: openArray[char]; opts = HTML5ParserOpts[Node]()):
    Document =
  ## Read, parse and return an HTML document from `inputStream`, using
  ## parser options `opts`.
  ##
  ## `inputStream` is not required to be seekable.
  ##
  ## For a description of `HTML5ParserOpts`, see the `htmlparser` module's
  ## documentation.
  let builder = newMiniDOMBuilder()
  var parser = initHTML5Parser(builder, opts)
  parser.parseFromStream(inputStream)
  return builder.document

proc parseHTMLFragment*(inputStream: openArray[char]; element: Element;
    opts: HTML5ParserOpts[Node]): seq[Node] =
  ## Read, parse and return the children of an HTML fragment from `inputStream`,
  ## using context element `element` and parser options `opts`.
  ##
  ## For information on `opts` (an `HTML5ParserOpts` object), please consult
  ## the documentation of chame/htmlparser.nim.
  ##
  ## For details on the HTML fragment parsing algorithm, see
  ## https://html.spec.whatwg.org/multipage/parsing.html#parsing-html-fragments
  ##
  ## Note: the members `ctx` and `openElementsInit` of `opts` are
  ## overridden (in accordance with the standard).
  let builder = newMiniDOMBuilder()
  let document = builder.document
  let root = Element(
    localName: ttHtml.view(),
    namespace: nsHTML,
    document: document
  )
  document.childList = @[Node(root)]
  var opts = opts
  opts.ctx = element
  opts.openElementsInit = root
  if element.namespace == nsMathML and
      element.localName.toTagType() == ttAnnotationXml:
    let u = element.findAttribute(satEncoding)
    if u != uint32.high:
      let val = element.attrs[u].value.toLowerAscii()
      opts.ctxIsIntegrationPoint =
        val == "text/html" or val == "application/xhtml+xml"
  elif element.namespace == nsSVG:
    let tagType = element.localName.toTagType()
    opts.ctxIsIntegrationPoint = tagType in {ttForeignObject, ttDesc, ttTitle}
  var parser = initHTML5Parser(builder, opts)
  parser.parseFromStream(inputStream)
  return root.childList

proc parseHTMLFragment*(s: Str; element: Element): seq[Node] =
  ## Convenience wrapper around parseHTMLFragment with opts.
  ##
  ## Read, parse and return the children of an HTML fragment from the string `s`,
  ## using context element `element`.
  ##
  ## For details on the HTML fragment parsing algorithm, see
  ## https://html.spec.whatwg.org/multipage/parsing.html#parsing-html-fragments
  let opts = HTML5ParserOpts[Node](isIframeSrcdoc: false, scripting: false)
  return parseHTMLFragment(s.toOpenArray(), element, opts)

{.pop.} # raises: []
