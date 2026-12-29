{.push raises: [].}

import std/algorithm
import std/math
import std/setutils

import config/conftypes
import config/history
import config/mimetypes
import css/color
import css/cssparser
import css/cssvalues
import css/mediaquery
import css/sheet
import encoding/charset
import encoding/decoder
import html/catom
import html/domcanvas
import html/domexception
import html/domrect
import html/event
import html/window
import io/console
import io/dynstream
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
import server/headers
import server/loaderiface
import server/request
import server/url
import utils/assert
import utils/chahash
import utils/chaos
import utils/cowstr
import utils/dtoawrap
import utils/opt
import utils/tabutil
import utils/twtstr

type
  DocumentReadyState* = enum
    rsLoading = "loading"
    rsInteractive = "interactive"
    rsComplete = "complete"

type
  NodeType = enum
    ntElement = (1u16, "ELEMENT_NODE")
    ntAttribute = (2u16, "ATTRIBUTE_NODE")
    ntText = (3u16, "TEXT_NODE")
    ntCdataSection = (4u16, "CDATA_SECTION_NODE")
    ntEntityReference = (5u16, "ENTITY_REFERENCE_NODE")
    ntEntity = (6u16, "ENTITY_NODE")
    ntProcessingInstruction = (7u16, "PROCESSING_INSTRUCTION_NODE")
    ntComment = (8u16, "COMMENT_NODE")
    ntDocument = (9u16, "DOCUMENT_NODE")
    ntDocumentType = (10u16, "DOCUMENT_TYPE_NODE")
    ntDocumentFragment = (11u16, "DOCUMENT_FRAGMENT_NODE")
    ntNotation = (12u16, "NOTATION_NODE")

type DocumentPosition = enum
  dpDisconnected = (0'u16, "DOCUMENT_POSITION_DISCONNECTED")
  dpPreceding = (1'u16, "DOCUMENT_POSITION_PRECEDING")
  dpFollowing = (2'u16, "DOCUMENT_POSITION_FOLLOWING")
  dpContains = (3'u16, "DOCUMENT_POSITION_CONTAINS")
  dpContainedBy = (4'u16, "DOCUMENT_POSITION_CONTAINED_BY")
  dpImplementationSpecific =
    (5'u16, "DOCUMENT_POSITION_IMPLEMENTATION_SPECIFIC")

type
  DependencyType* = enum
    dtHover, dtChecked, dtFocus, dtTarget

  DependencyItem = object
    key: ptr ElementObj
    value: ptr ElementObj
    hcache: Hash

  DependencyMap = object
    tab: seq[DependencyItem]
    load: int

  DependencyMapPair = object
    dependsOn: DependencyMap
    dependedBy: DependencyMap

  DependencyInfo* = array[DependencyType, seq[Element]]

  LoadSheetResult = object
    head: CSSStylesheet
    tail: CSSStylesheet

  CachedURLImage* {.final.} = ref object of StrMapItem
    window*: JSWeakRef[WindowObj]
    expiry: int64
    loading: bool
    shared*: seq[JSWeakRef[HTMLImageElementObj]]
    bmp: NetworkBitmap
    cacheId: int
    subtype: Str

  CECallbackType = enum
    cctConnected = "connectedCallback"
    cctDisconnected = "disconnectedCallback"
    cctAdopted = "adoptedCallback"
    cctConnectedMove = "connectedMoveCallback"
    cctAttributeChanged = "attributeChangedCallback"
    # note: if you add more, update define0 too
    cctFormAssociated = "formAssociatedCallback"
    cctFormReset = "formResetCallback"
    cctFormDisabled = "formDisabledCallback"
    cctFormStateRestore = "formStateRestoreCallback"

  CECallbackMap = array[CECallbackType, JSCallback]

  CustomElementFlag = enum
    cefFormAssociated, cefInternals, cefShadow

  CustomElementDef = ref object
    name: CAtom
    localName: CAtom
    ctor: JSCallback
    observedAttrs: seq[CAtom]
    callbacks: CECallbackMap
    flags: set[CustomElementFlag]
    next: CustomElementDef

  CustomElementRegistryObj = object
    defsHead: CustomElementDef
    defsTail: CustomElementDef
    inDefine: bool
    scoped: bool
    scopedDocuments: seq[Document]

  CustomElementRegistry* = JSRef[CustomElementRegistryObj]

  ElementAccessor = JSRef[ElementAccessorObj]

  ElementAccessorObj = object of JSRootObj
    name: StaticAtom
    nextAccessor: ElementAccessor

  NamedNodeMap = JSRef[NamedNodeMapObj]

  NamedNodeMapObj = object of ElementAccessorObj
    element: Element
    attrlist: seq[Attr]

  NodeFilterResult = enum
    nfrAccept = (1, "FILTER_ACCEPT")
    nfrReject = (2, "FILTER_REJECT")
    nfrSkip = (3, "FILTER_SKIP")

  ParseSheetEnv = ref object
    sheet: CSSStylesheet
    sheets: seq[LoadSheetResult]
    loaded: int
    finish: LoadSheetFinish
    parent: ParseSheetEnv
    i: int

  DetailsTaskEnv {.final.} = ref object of JSTaskEnv
    element: Element
    oldState: bool
    open: bool

  LoadSheetFinish = proc(window: Window; this: SheetElement;
    res: LoadSheetResult; env: ParseSheetEnv; i: int) {.  nimcall, raises: [].}

  CollectionName* = enum
    cnStatic
    # node iteration
    cnNodeIterator
    cnTreeWalker
    # live collections
    cnChildren
    cnChildNodes
    cnForms
    cnLinks
    cnImages
    cnGetElementsByName
    cnGetElementsByTagName
    cnGetElementsByTagNameNS
    cnGetElementsByClassName
    cnWindowProps
    cnDocumentProps
    cnSelectedOptions
    cnTBodies
    cnSectionRows
    cnTableRows
    cnCells
    cnOptions
    cnAll
    cnFormControls
    cnRadioNodeList

  CollectionLike = JSRef[CollectionLikeObj]

  # hidden ancestor for NodeIteratorLike & Collection
  # these are stored inside the RootNode of root, keyed on root itself
  CollectionLikeObj = object of JSRootObj
    hcache: Hash
    name*: CollectionName
    invalid*: bool # only used in Collection, stored here to reduce padding
    root*: Node
    # If not nil, this is a live collection.
    document: JSWeakRef[DocumentObj]

  Collection* = JSRef[CollectionObj]

  # hidden ancestor for NodeList & Collection (for code sharing)
  CollectionObj = object of CollectionLikeObj
    snapshot*: seq[Node]
    atoms*: DOMTokenArray

  NodeIteratorLike = JSRef[NodeIteratorLikeObj]

  # hidden ancestor for NodeIterator & TreeWalker (for code sharing)
  NodeIteratorLikeObj = object of CollectionLikeObj
    active: bool
    before: bool # used in NodeIterator; declared here to suppress padding
    iterBefore: bool # ditto
    whatToShow: uint32
    filter: JSObjectNil
    currentNode: Node

  NodeIteratorObj = object of NodeIteratorLikeObj
    iterNode: Node

  NodeIterator = JSRef[NodeIteratorObj]

  NodeListObj* = object of CollectionObj

  NodeList = JSRef[NodeListObj]

  HTMLCollectionObj* = object of CollectionObj

  HTMLCollection* = JSRef[HTMLCollectionObj]

  HTMLAllCollectionObj = object of CollectionObj

  HTMLAllCollection = JSRef[HTMLAllCollectionObj]

  DOMTokenList* = JSRef[DOMTokenListObj]

  DOMTokenListObj = object of ElementAccessorObj
    toks: DOMTokenArray
    element: JSWeakRef[ElementObj]

  DOMStringMapObj = object of ElementAccessorObj
    target: HTMLElement

  DOMStringMap = JSRef[DOMStringMapObj]

  # Nodes are organized as doubly linked lists, which normally have
  # two unused pointers (prev of head, next of tail).  We exploit this
  # property to elide two other pointers as follows:
  # * The tail of the child linked list is stored as the prev pointer of
  #   the first child.
  # * The root of the tree is stored as the next pointer of the last
  #   child.  The root in turn stores either the owner document (detached
  #   tree) or nil (ShadowRoot, Document).
  #
  # Whether the next sibling is the root node can be determined by testing
  # its parent against the current node's parent.  Note that it is *not*
  # guaranteed that the root's parent is nil; in particular, when the
  # insertion steps are running, the root is already attached to another
  # tree.
  #
  # On the other hand, if internalFirst is a shadow root, then its parent
  # is nil in all cases.
  #
  # GC: we can store the prev and parent pointers as weak references
  # because a) the parent is kept alive by the root reference, b) the
  # previous sibling is kept alive by the parent.
  Node* = JSRef[NodeObj]

  NodeNil = JSNullRef[NodeObj]

  NodeObj = object of EventTargetObj
    internalParent: JSWeakRef[ParentNodeObj] # weak ref to parentNode
    internalNext: Node # either nextSibling, rootNode or ownerDocument
    internalPrev: JSWeakRef[NodeObj] # either previousSibling or
                                     # parentNode.lastChild

  ParentNode* = JSRef[ParentNodeObj]

  ParentNodeObj = object of NodeObj
    internalFirst: Node # either firstChild or shadow root

  SlotMapItem = object
    hcache: int
    node: JSWeakRef[NodeObj] # key
    slot: JSWeakRef[HTMLSlotElementObj]

  ElementIdMapType = enum
    eimtId, eimtName

  ElementIdMapItem = object
    t: ElementIdMapType
    element: JSWeakRef[ElementObj]

  RootNode* = JSRef[RootNodeObj]

  RootNodeObj = object of ParentNodeObj
    elementIdMap: seq[ElementIdMapItem] # map for id -> element (also
                                        # name -> element for some tag types)
    elementIdMapLoad: int
    authorSheetsHead: CSSStylesheet
    ruleMap: CSSRuleMap
    styleDependencies: array[DependencyType, DependencyMapPair]
    # In Document, slotMap maps manually assigned nodes to the slot.
    # In ShadowRoot, slotMap maps slottables to the currently assigned slot.
    slotMap: seq[SlotMapItem] # keyed on node
    slotMapLoad: int

  Attr = JSRef[AttrObj]

  AttrObj = object of NodeObj
    dataIdx: uint32
    internalOwnerElement: Element # may be nil

  DOMImplementation = distinct Document # strong ref

  DocumentWriteBuffer* = ref object
    data*: Growbuf
    i*: int
    prev*: DocumentWriteBuffer

  Document* = JSRef[DocumentObj]

  DocumentObj = object of RootNodeObj
    activeParserWasAborted: bool
    invalid*: bool # whether the document must be rendered again
    charset*: Charset
    quirksMode*: QuirksMode
    readyState*: DocumentReadyState
    contentType*: StaticAtom
    window*: Window
    url*: URL # not nil
    currentScript: HTMLScriptElement
    implementation: JSObject
    internalBaseURL: URL # roughly the same as "frozen base URL" in spec
    fallbackBaseURL: URL # usually same as url
    origin*: Origin
    # document.write
    ignoreDestructiveWrites: int
    throwOnDynamicMarkupInsertion*: int
    writeBuffersTop*: DocumentWriteBuffer
    scriptsToExecSoon: HTMLScriptElement
    scriptsToExecInOrder: HTMLScriptElement
    scriptsToExecInOrderTail: HTMLScriptElement
    scriptsToExecOnLoad*: HTMLScriptElement
    scriptsToExecOnLoadTail*: HTMLScriptElement
    parserBlockingScript*: HTMLScriptElement
    internalFocus: Element
    internalTarget: Element
    renderBlockingElements: seq[JSWeakRef[ElementObj]]
    uaSheetsHead: CSSStylesheet
    userSheetsHead: CSSStylesheet
    defaultSheetTitle: Str
    sheetTitle*: Str
    parser*: RootRef
    # note: the spec allows GC'ing unused live collections like this
    liveCollections: seq[ptr CollectionLikeObj]
    liveCollectionsLoad: int
    customElements*: CustomElementRegistry
    shadowHead: JSWeakRef[ShadowRootObj]

  XMLDocumentObj = object of DocumentObj

  XMLDocument = JSRef[XMLDocumentObj]

  CharacterDataObj = object of NodeObj
    data*: DOMString

  CharacterData* = JSRef[CharacterDataObj]

  TextObj = object of CharacterDataObj

  Text* = JSRef[TextObj]

  CommentObj = object of CharacterDataObj

  Comment* = JSRef[CommentObj]

  CDATASectionObj = object of TextObj

  CDATASection = JSRef[CDATASectionObj]

  ProcessingInstructionObj = object of CharacterDataObj
    target: DOMString

  ProcessingInstruction = JSRef[ProcessingInstructionObj]

  DocumentFragmentObj = object of RootNodeObj
    host*: Element

  DocumentFragment* = JSRef[DocumentFragmentObj]

  ShadowRootInit = object of JSDict
    mode: ShadowRootMode
    delegatesFocus {.jsdefault.}: bool
    slotAssignment {.jsdefault.}: SlotAssignmentMode
    clonable {.jsdefault.}: bool
    serializable {.jsdefault.}: bool
    customElementRegistry {.jsdefault.}: CustomElementRegistry

  ShadowRootMode = enum
    srmOpen = "open", srmClosed = "closed"

  SlotAssignmentMode = enum
    samNamed = "named", samManual = "manual"

  ShadowRoot* = JSRef[ShadowRootObj]

  ShadowRootObj = object of DocumentFragmentObj
    mode: ShadowRootMode
    delegatesFocus: bool
    slotAssignment: SlotAssignmentMode
    clonable: bool
    serializable: bool
    declarative: bool
    unsetCustomElements: bool
    customElements: CustomElementRegistry
    prev: JSWeakRef[ShadowRootObj]
    next: JSWeakRef[ShadowRootObj]
    #TODO onslotchange

  DocumentTypeObj = object of NodeObj
    name*: Str
    publicId*: Str
    systemId*: Str

  DocumentType = JSRef[DocumentTypeObj]

  CustomElementState = enum
    cesUndefined = "undefined"
    cesFailed = "failed"
    cesUncustomized = "uncustomized"
    cesPrecustomized = "precustomized"
    cesCustom = "custom"

  ElementFlag* = enum # 2 free
    efChildElIndicesInvalid # elIndex for children must be updated
    efRestyle # restyle pending
    efQuirks # document is in quirks mode (only here for convenience)
    efHint # generates ::-cha-link-hint
    efHover # matched by :hover
    efVisited # matched by :visited

  CSSStyleDeclarationObj = object
    computed: bool
    readonly: bool
    updating: bool
    decls*: seq[CSSDeclaration]
    element: JSWeakRef[ElementObj]

  CSSStyleDeclaration* = JSRef[CSSStyleDeclarationObj]

  Element* = JSRef[ElementObj]

  ElementObj* = object of ParentNodeObj
    namespaceURI*: CAtom # 4
    tagName: CAtom # 8
    relayout*: set[PseudoElement] # 9
    flags*: set[ElementFlag] # 10
    selfDepends: set[DependencyType] # 11
    custom: CustomElementState # 12
    localName*: CAtom # 16
    id*: CAtom # 20
    name*: CAtom # 24
    classList*: DOMTokenArray # 32
    attrs*: AttrDataList # 40, sorted by uint32(name)
    cachedStyle*: CSSStyleDeclaration # 48
    computed*: CSSValues # 56
    box*: RootRef # 64, CSSBox
    accessorsHead: ElementAccessor # 72, JS-specific helper objects
    internalElIndex: uint32 # 76
    slot: CAtom # 80, stored to use up padding

  AttrDummyElementObj = object of ElementObj

  AttrDummyElement = JSRef[AttrDummyElementObj]

  HTMLElementObj* = object of ElementObj

  HTMLElement* = JSRef[HTMLElementObj]

  HTMLElementNil = JSNullRef[HTMLElementObj]

  HTMLHyperlinkElement* = JSRef[HTMLHyperlinkElementObj]

  HTMLHyperlinkElementObj* = object of HTMLElementObj
    relList*: DOMTokenArray

  HTMLAnchorElement* = JSRef[HTMLAnchorElementObj]

  HTMLAnchorElementObj = object of HTMLHyperlinkElementObj

  SheetElement = JSRef[SheetElementObj]

  SheetElementObj = object of HTMLElementObj
    sheetHead: CSSStylesheet
    sheetTail: CSSStylesheet

  HTMLStyleElement* = JSRef[HTMLStyleElementObj]

  HTMLStyleElementObj = object of SheetElementObj

  HTMLLinkElement* = JSRef[HTMLLinkElementObj]

  HTMLLinkElementObj = object of SheetElementObj
    relList: DOMTokenArray
    fetchStarted: bool
    enabled: OptionalBool

  HTMLTemplateElement* = JSRef[HTMLTemplateElementObj]

  HTMLTemplateElementObj = object of HTMLElementObj
    content*: DocumentFragment

  HTMLScriptElement* = JSRef[HTMLScriptElementObj]

  HTMLScriptElementObj = object of HTMLElementObj
    parserDocument*: Document
    preparationTimeDocument*: Document
    forceAsync*: bool
    external*: bool
    readyForParserExec*: bool
    alreadyStarted*: bool
    delayingTheLoadEvent: bool
    scriptType: ScriptType
    internalNonce: Str
    scriptResult*: ScriptResult
    onReady: (proc(element: HTMLScriptElement) {.nimcall, raises: [].})
    next*: HTMLScriptElement # scriptsToExecSoon/InOrder/OnLoad

  OnCompleteProc = proc(element: HTMLScriptElement; res: ScriptResult)

  HTMLBaseElement = JSRef[HTMLBaseElementObj]

  HTMLBaseElementObj = object of HTMLElementObj

  HTMLCanvasElement* = JSRef[HTMLCanvasElementObj]

  HTMLCanvasElementObj = object of HTMLElementObj
    ctx2d*: CanvasRenderingContext2D
    bitmap*: NetworkBitmap

  HTMLImageElement* = JSRef[HTMLImageElementObj]

  HTMLImageElementObj = object of HTMLElementObj
    bitmap*: NetworkBitmap
    fetchStarted: bool

  HTMLVideoElement* = JSRef[HTMLVideoElementObj]

  HTMLVideoElementObj = object of HTMLElementObj

  HTMLAudioElement* = JSRef[HTMLAudioElementObj]

  HTMLAudioElementObj = object of HTMLElementObj

  HTMLIFrameElement = JSRef[HTMLIFrameElementObj]

  HTMLIFrameElementObj = object of HTMLElementObj

  HTMLTableElement = JSRef[HTMLTableElementObj]

  HTMLTableElementObj = object of HTMLElementObj

  HTMLTableSectionElement = JSRef[HTMLTableSectionElementObj]

  HTMLTableSectionElementObj = object of HTMLElementObj

  HTMLTableRowElement = JSRef[HTMLTableRowElementObj]

  HTMLTableRowElementObj = object of HTMLElementObj

  HTMLFrameElement = JSRef[HTMLFrameElementObj]

  HTMLFrameElementObj = object of HTMLElementObj

  HTMLHeadElement = JSRef[HTMLHeadElementObj]

  HTMLHeadElementObj = object of HTMLElementObj

  HTMLObjectElement = JSRef[HTMLObjectElementObj]

  HTMLObjectElementObj = object of HTMLElementObj

  HTMLSlotElement* = JSRef[HTMLSlotElementObj]

  HTMLSlotElementObj = object of HTMLElementObj
    nodes: seq[Node]
    manual: seq[JSWeakRef[NodeObj]]

# Forward declarations
proc loadSheet(window: Window; this: SheetElement; url: URL; charset: Charset;
  layer: CAtom; finish: LoadSheetFinish; i: int; parseEnv: ParseSheetEnv)

proc newCDATASection(document: Document; data: sink DOMString): CDATASection
proc createComment*(document: Document; data: sink DOMString): Comment
proc createTextNode*(document: Document; data: sink DOMString): Text
proc newDocument*(ctx: JSContext; url: URL; origin: Origin): Document
proc newDOMImplementation(ctx: JSContext; document: Document): JSObjectErr
proc newDocumentType*(document: Document; name, publicId, systemId: sink Str):
  DocumentType
proc createDocumentFragment(document: Document): DocumentFragment
proc newProcessingInstruction(document: Document; target, data: DOMString):
  ProcessingInstruction
proc newElement*(document: Document; localName: CAtom;
  namespace = satNamespaceHTML): Element
proc newElement(document: Document;
  localName, namespaceURI, tagName: sink CAtom): Element
proc newHTMLElement*(document: Document; tagType: TagType): HTMLElement
proc newHTMLCollection(root: Node; name: CollectionName): HTMLCollection
proc newNodeList(realm: JSContext; nodes: varargs[Node]): NodeList
proc newNodeList(root: Node; name: CollectionName): NodeList
proc newCSSStyleDeclaration(ctx: JSContext; element: Element; value: Str;
  computed = false; readonly = false): CSSStyleDeclaration

proc isConnected*(node: Node): bool
proc lastChildSlow(node: Node): Node
proc nextDescendant(node, start: Node; skip = false): Node
proc nextDescendantShadow(node, start: Node; skip = false): Node
proc parentElement*(node: Node): Element
proc previousSibling*(node: Node): Node
proc precedes(this, other: Node): bool
proc rootNode*(node: Node): Node
proc serializeFragment(res: var Growbuf; node: Node; writeShadow: bool)
proc serializeFragmentInner*(res: var Growbuf; child: Node; parentType: TagType;
  writeShadow: bool)
proc document*(node: Node): Document

proc append*(parent: ParentNode; ctx: JSContext; node: Node)
proc insert*(parent: ParentNode; ctx: JSContext; node, before: Node;
  suppressObservers = false)
proc replaceAll*(parent: ParentNode; ctx: JSContext; s: sink DOMString)
proc replaceChildWithThrow*(parent: ParentNode; ctx: JSContext;
  child, node: Node): JSValue
proc firstChild(parent: ParentNode): lent Node
proc nextSibling(node: Node): lent Node
proc previousElementSiblingImpl(this: Node): Element
proc setFirstChild(node: ParentNode; child: Node)
proc firstElementChild*(node: ParentNode): Element
proc replaceChildWith*(parent: ParentNode; ctx: JSContext; child, node: Node):
  Err[cstring]
proc removeImpl(parent: ParentNode; node: Node; suppressObservers: bool)
proc insertBefore(parent: ParentNode; ctx: JSContext; node, before: Node):
  Err[cstring]
proc insertBeforeUndefined*(parent: ParentNode; ctx: JSContext; node: Node;
  before: NodeNil): JSValue

proc addElementId(this: RootNode; element: Element)
proc removeElementId(this: RootNode; element: Element)
proc getSlot(this: RootNode; node: Node): HTMLSlotElement

proc setData(this: CharacterData; data: sink DOMStringEmpty)

proc addLiveCollection(document: Document; collection: CollectionLike)
proc removeLiveCollection(document: Document; collection: CollectionLike)
proc adopt(document: Document; node: Node)
proc applyStyleDependencies*(root: RootNode; element: Element;
  depends: DependencyInfo)
proc baseURL*(document: Document): URL
proc findFirst*(document: Document; tagType: TagType): HTMLElement
proc focus*(document: Document): Element
proc invalidateCollectionsRemove(document: Document; node: Node)
proc parseURL0*(document: Document; s: Str): URL

proc adjustForRemoval(iter: NodeIterator; node: Node)

proc newAttr(document: Document; data: AttrData): Attr
proc data(attr: Attr): lent AttrData
proc setValue(ctx: JSContext; attr: Attr; ds: DOMString)
proc ownerElement(attr: Attr): Element

proc attachShadowInternal(this: Element; init: ShadowRootInit;
  customElements: CustomElementRegistry): ShadowRoot
proc setAttr(element: Element; ctx: JSContext; name: CAtom;
  value: sink DOMString)
proc setAttr*(element: Element; ctx: JSContext; name: StaticAtom;
  value: sink DOMString)
proc setAttrNS(element: Element; ctx: JSContext; namespace: CAtomNullable;
  qualifiedName: CAtom; value: sink DOMString): Opt[void]
proc attr*(element: Element; name: StaticAtom): Str
proc attrb*(element: Element; name: StaticAtom): bool
proc delAttr(element: Element; ctx: JSContext; u: uint32)
proc delAttr(element: Element; ctx: JSContext; name: CAtom)
proc elIndex*(this: Element): uint32
proc ensureStyle*(element: Element)
proc findAttr*(element: Element; name: StaticAtom): uint32
proc findAttrNS(element: Element; namespace, localName: CAtom): uint32
proc findAttrQName(element: Element; qualifiedName: CAtom): uint32
proc getCachedAttributes(element: Element): NamedNodeMap
proc getBoundingClientRect(element: Element): DOMRect
proc getCharset(element: Element): Charset
proc getComputedStyle*(element: Element; pseudo: PseudoElement): CSSValues
proc hasClass*(element: Element; class: CAtom): bool
proc insertionSteps(element: Element; ctx: JSContext;
  postConnectionNodes: var seq[Element])
proc movingSteps(element: Element; isSubtreeRoot: bool; oldRootNode: RootNode)
proc invalidate*(element: Element)
proc invalidate*(element: Element; dep: DependencyType)
proc nextDisplayedElement(element: Element): Element
proc nextElementSibling*(element: Element): Element
proc precedes(this, other: Element): bool
proc previousElementSibling*(element: Element): Element
proc removingSteps(element: Element; oldRootNode: RootNode)
proc scriptingEnabled(element: Element): bool
proc shadowRoot(this: Element): ShadowRoot
proc tagType*(element: Element; namespace = satNamespaceHTML): TagType

proc globalCustomElements(this: ShadowRoot): CustomElementRegistry
proc findSlot(shadow: ShadowRoot; node: Node; open = false): HTMLSlotElement
proc assignSlottables(slot: HTMLSlotElement; shadow: ShadowRoot)
proc assignFirstSlot(shadow: ShadowRoot; node: Node)

proc tagType*(element: HTMLElement): TagType

proc insertSheet(this: SheetElement)
proc removeSheet(this: SheetElement; oldRootNode: RootNode)
proc updateSheet(this: SheetElement; head, tail: CSSStylesheet)
proc updateDisabled(this: SheetElement)
proc toBlob(ctx: JSContext; this: HTMLCanvasElement; callback: JSCallback;
  contentType = str("image/png"); qualityVal = JS_UNDEFINED.vc)
proc getImageRect(this: HTMLImageElement): tuple[w, h: float64]
proc isDisabled(link: HTMLLinkElement): bool
proc execute*(element: HTMLScriptElement)
proc prepare*(element: HTMLScriptElement)
proc fetchDescendantsAndLink(element: HTMLScriptElement; script: Script;
  destination: RequestDestination; onComplete: OnCompleteProc)
proc fetchSingleModule(element: HTMLScriptElement; ctx: JSContext; url: URL;
  destination: RequestDestination; options: ScriptOptions; referrer: URL;
  isTopLevel: bool; onComplete: OnCompleteProc)
proc updateSheet*(this: HTMLStyleElement)

proc filterDetailsTask(source: JSTaskSource; env: JSTaskEnv; opaque: RootRef):
  bool
proc findOpenDetailsInGroup(element: Element; value: Str): Element
proc toggleDetailsTask(ctx: JSContext; env: JSTaskEnv): Opt[void]

proc cssText(this: CSSStyleDeclaration): Str

proc getClassID(t: typedesc[AttrDummyElement]): JSClassID
proc getClassID(t: typedesc[Attr]): JSClassID
proc getClassID(t: typedesc[CDATASection]): JSClassID
proc getClassID(t: typedesc[CSSStyleDeclaration]): JSClassID
proc getClassID(t: typedesc[CharacterData]): JSClassID
proc getClassID(t: typedesc[Collection]): JSClassID
proc getClassID(t: typedesc[Comment]): JSClassID
proc getClassID(t: typedesc[DOMStringMap]): JSClassID
proc getClassID(t: typedesc[DOMTokenList]): JSClassID
proc getClassID(t: typedesc[DocumentFragment]): JSClassID
proc getClassID(t: typedesc[DocumentType]): JSClassID
proc getClassID(t: typedesc[HTMLAllCollection]): JSClassID
proc getClassID(t: typedesc[HTMLHeadElement]): JSClassID
proc getClassID(t: typedesc[HTMLSlotElement]): JSClassID
proc getClassID(t: typedesc[HTMLTableRowElement]): JSClassID
proc getClassID(t: typedesc[HTMLTableSectionElement]): JSClassID
proc getClassID(t: typedesc[NamedNodeMap]): JSClassID
proc getClassID(t: typedesc[NodeIterator]): JSClassID
proc getClassID(t: typedesc[ProcessingInstruction]): JSClassID
proc getClassID(t: typedesc[SheetElement]): JSClassID
proc getClassID(t: typedesc[XMLDocument]): JSClassID
proc getClassID*(t: typedesc[Document]): JSClassID
proc getClassID*(t: typedesc[Element]): JSClassID
proc getClassID*(t: typedesc[HTMLAnchorElement]): JSClassID
proc getClassID*(t: typedesc[HTMLCanvasElement]): JSClassID
proc getClassID*(t: typedesc[HTMLCollection]): JSClassID
proc getClassID*(t: typedesc[HTMLElement]): JSClassID
proc getClassID*(t: typedesc[HTMLImageElement]): JSClassID
proc getClassID*(t: typedesc[HTMLLinkElement]): JSClassID
proc getClassID*(t: typedesc[HTMLScriptElement]): JSClassID
proc getClassID*(t: typedesc[HTMLStyleElement]): JSClassID
proc getClassID*(t: typedesc[HTMLTemplateElement]): JSClassID
proc getClassID*(t: typedesc[NodeList]): JSClassID
proc getClassID*(t: typedesc[Node]): JSClassID
proc getClassID*(t: typedesc[ParentNode]): JSClassID
proc getClassID*(t: typedesc[RootNode]): JSClassID
proc getClassID*(t: typedesc[ShadowRoot]): JSClassID
proc getClassID*(t: typedesc[Text]): JSClassID

# Forward declaration hacks
proc matchesList(element, scope: Element; cxsels: SelectorList): bool {.
  importc: "cha_$1".}
proc parseHTMLFragment(element: Element; s: openArray[char]): HTMLElement
  {.importc: "cha_$1".}
proc parseDocumentWriteChunk(wrapper: RootRef) {.importc: "cha_$1".}
proc applyStyle(element: Element; window: Window) {.importc: "cha_$1".}
proc getClientRects(element: Element; firstOnly, blockOnly: bool): seq[DOMRect]
  {.importc: "cha_$1".}
proc ensureLayout(bc: RootRef; element: Element) {.importc: "cha_$1".}
proc clickCallback(bc: RootRef; element: HTMLElement) {.importc: "cha_$1".}
proc insertionStepsForm(element: Element) {.importc: "cha_$1".}
proc removingStepsForm(element: Element) {.importc: "cha_$1".}
proc movingStepsForm(element: Element) {.importc: "cha_$1".}
proc cloningStepsForm(old, clone: Element) {.importc: "cha_$1".}
proc reflectAttributeForm(element: Element; name: StaticAtom; value: StrNil)
  {.importc: "cha_$1".}
proc getElementForm(element: HTMLElement): HTMLElement {.importc: "cha_$1".}
proc populateCollectionForm(this: Collection) {.importc: "cha_$1".}
proc getFormMethodAttr(element: HTMLElement; name: StaticAtom): Str {.
  importc: "cha_$1".}
proc newHTMLElementForm(ctx: JSContext; tagType: TagType): HTMLElement {.
  importc: "cha_$1".}
proc insertionStepsSVG(element: Element) {.importc: "cha_$1".}
proc getBitmapSVG(element: Element): NetworkBitmap {.importc: "cha_$1".}
proc newSVGElementInternal(ctx: JSContext; tagType: TagType): Element {.
  importc: "cha_$1".}

var TreeWalkerDef {.global, noinit.}: ChaClassDef

const VoidElements = {
  ttArea, ttBase, ttBr, ttCol, ttEmbed, ttHr, ttImg, ttInput,
  ttLink, ttMeta, ttSource, ttTrack, ttWbr
}

# Converters
template asNode*[T: NodeObj](x: JSRef[T]): Node =
  Node(x)

template asParentNode*[T: ParentNodeObj](x: JSRef[T]): ParentNode =
  ParentNode(x)

template asRootNode*[T: RootNodeObj](x: JSRef[T]): RootNode =
  RootNode(x)

template asElement*[T: ElementObj](x: JSRef[T]): Element =
  Element(x)

template asSheetElement[T: SheetElementObj](x: JSRef[T]): SheetElement =
  SheetElement(x)

template asHTMLElement*[T: HTMLElementObj](x: JSRef[T]): HTMLElement =
  HTMLElement(x)

template asHTMLHyperlinkElement*[T: HTMLHyperlinkElementObj](x: JSRef[T]):
    HTMLHyperlinkElement =
  HTMLHyperlinkElement(x)

template asElementAccessor[T: ElementAccessorObj](x: JSRef[T]):
    ElementAccessor =
  ElementAccessor(x)

template document*(window: Window): Document =
  Document(window.internalDocument)

template `document=`*(window: Window; document: Document) =
  window.internalDocument = document.asEventTarget

template parentNode*(node: Node): ParentNode =
  node.internalParent[]

# Iterators
iterator childList*(node: ParentNode): Node {.inline.} =
  var it = node.firstChild
  if it != nil:
    while true:
      yield it
      it = it.internalNext
      if not it.internalParent.fastEq(node):
        break # root node (stored next pointer of as last child)

iterator safeChildList*(node: ParentNode): Node {.inline.} =
  var node = node.firstChild
  while node != nil:
    let next = node.nextSibling
    yield node
    node = next

# child list of the shadow root (if any) or of node otherwise
iterator shadowChildList*(node: ParentNode): Node {.inline.} =
  var node = node
  var it = node.internalFirst
  if it != nil:
    if it.internalParent.fastEq(nil): # shadow root
      node = it as ParentNode
      it = node.internalFirst
    if it != nil:
      while true:
        yield it
        it = it.internalNext
        if not it.internalParent.fastEq(node):
          break # root node (stored next pointer of as last child)

iterator rchildList*(node: ParentNode): Node {.inline.} =
  let first = node.firstChild
  if first != nil:
    var it {.cursor.} = first.internalPrev[]
    while true:
      yield it
      if it == first:
        break
      it = it.internalPrev[]

iterator precedingSiblings(node: Node): Node {.inline.} =
  let parent = node.parentNode
  if parent != nil:
    let first = parent.firstChild
    if node != first:
      var it {.cursor.} = node.internalPrev[]
      while true:
        yield it
        if it == first:
          break
        it = it.internalPrev[]

iterator subsequentSiblings(node: Node): Node {.inline.} =
  var it = node.internalNext
  if it != nil:
    let parent = node.parentNode
    while it.internalParent.fastEq(parent):
      yield it
      it = it.internalNext

iterator elementList*(node: ParentNode): Element {.inline.} =
  for child in node.childList:
    if (let child = child as Element; child != nil):
      yield child

iterator relementList*(node: ParentNode): Element {.inline.} =
  for child in node.rchildList:
    if (let child = child as Element; child != nil):
      yield child

iterator ancestors*(node: Node): Element {.inline.} =
  var element = node.parentElement
  while element != nil:
    yield element
    element = element.asNode.parentElement

# inclusive ancestors
iterator branch(node: Node): Node {.inline.} =
  var node = node
  while node != nil:
    yield node
    node = node.parentNode.asNode

iterator branchHost(node: Node): Node {.inline.} =
  # node must not be nil
  var node = node
  while true:
    if not node.internalParent.fastEq(nil):
      node = node.parentNode.asNode
    elif (let fragment = node as DocumentFragment; fragment != nil):
      node = fragment.host.asNode
      if node == nil:
        break
    else:
      break
    yield node

iterator branchElems*(element: Element): Element {.inline.} =
  var element = element
  while element != nil:
    yield element
    element = element.asNode.parentElement

iterator descendants*(node: ParentNode): Node {.inline.} =
  var it = node.firstChild
  while it != nil:
    yield it
    it = it.nextDescendant(node.asNode)

iterator descendantsIncl(node: ParentNode): Node {.inline.} =
  var it = node.asNode
  while it != nil:
    yield it
    it = it.nextDescendant(node.asNode)

iterator descendantsShadowIncl*(node: Node): Node {.inline.} =
  var it = node
  while it != nil:
    yield it
    it = it.nextDescendantShadow(node)

iterator elementDescendants*(node: ParentNode): Element {.inline.} =
  for child in node.descendants:
    if (let child = child as Element; child != nil):
      yield child

iterator elementDescendants*(node: ParentNode; tag: TagType): HTMLElement
    {.inline.} =
  for desc in node.descendants:
    if (let desc = desc as HTMLElement; desc != nil):
      if desc.tagType == tag:
        yield desc

iterator displayedElements*(window: Window): Element {.inline.} =
  var element = window.document.asParentNode.firstElementChild
  while element != nil:
    yield element
    element = element.nextDisplayedElement

iterator sheets(this: SheetElement): CSSStylesheet {.inline.} =
  var sheet = this.sheetHead
  let tail = this.sheetTail
  while sheet != nil:
    yield sheet
    if sheet == tail:
      break
    sheet = sheet.next

iterator activeNodes*(this: HTMLSlotElement): lent Node {.inline.} =
  for node in this.nodes:
    yield node

proc tabIsEmpty(collection: ptr CollectionLikeObj): bool =
  collection == nil

proc tabKeyEq(collection: ptr CollectionLikeObj; node: Node): bool =
  collection.root == node

proc tabKeyEq(a, b: ptr CollectionLikeObj): bool =
  a == b

proc tabHashFast(collection: ptr CollectionLikeObj): Hash =
  collection.hcache

proc hash(node: Node): Hash =
  hash(cast[pointer](node))

iterator liveCollections(document: Document; node: Node): lent CollectionLike =
  for it in document.liveCollections.tabGetAll(node):
    yield CollectionLike(it)

proc getAPIBaseURL(ctx: JSContext): URL {.exportc: "cha_$1".} =
  let window = ctx.getWindow()
  if window == nil or window.document == nil:
    return URL(nil)
  return window.document.baseURL

proc getDocumentURL(document: EventTarget): URL {.exportc: "cha_$1".} =
  (document as Document).url

proc getDocumentCustomElements(ctx: JSContext; document: EventTarget): JSValue
    {.exportc: "cha_$1".} =
  ctx.toJS((document as Document).customElements)

proc importSheetFinish(window: Window; this: SheetElement;
    res: LoadSheetResult; env: ParseSheetEnv; i: int) =
  env.sheets[i] = res
  inc env.loaded
  if env.loaded == env.sheets.len:
    var head = move(env.sheet)
    var tail = head
    for res in env.sheets:
      if res.head != nil:
        #TODO check import media query here
        if tail == nil:
          head = res.head
        else:
          tail.next = res.head
        tail = res.tail
    env.finish(window, this, LoadSheetResult(head: head, tail: tail),
      env.parent, env.i)
  window.sheetLoaded()

proc parseStylesheet(window: Window; this: SheetElement; s: Str;
    baseURL: URL; charset: Charset; layer: CAtom; finish: LoadSheetFinish;
    parseEnv: ParseSheetEnv; i: int) =
  let title = this.asElement.attr(satTitle)
  let sheet = s.parseStylesheet(title, baseURL, window.settings, coAuthor,
    layer)
  let importList = move(sheet.s.importList)
  if importList.len == 0:
    let res = LoadSheetResult(head: sheet, tail: sheet)
    finish(window, this, res, parseEnv, i)
  else:
    var env = ParseSheetEnv(
      sheet: sheet,
      sheets: newSeq[LoadSheetResult](importList.len),
      finish: finish,
      parent: parseEnv,
      i: i
    )
    for i, it in importList.mypairs:
      inc window.remoteSheetNum
      window.loadSheet(this, it.url, charset, it.layer, importSheetFinish,
        i, env)

proc cssDecode(iq: Str; fallback: Charset): Str =
  var charset = fallback
  var offset = 0
  const charsetRule = "@charset \""
  if iq.startsWith("\xFE\xFF"):
    charset = csUtf16be
    offset = 2
  elif iq.startsWith("\xFF\xFE"):
    charset = csUtf16le
    offset = 2
  elif iq.startsWith("\xEF\xBB\xBF"):
    charset = csUtf8
    offset = 3
  elif iq.startsWith(charsetRule):
    let i = iq.toOpenArray(0, min(iq.high, 1024)).find('"', charsetRule.len)
    if i >= 0 and i + 1 < iq.len and iq[i + 1] == ';':
      let si = iq.find(AllChars - AsciiWhitespace, charsetRule.len, i - 1)
      let ei = iq.rfind(AllChars - AsciiWhitespace, charsetRule.len, i - 1)
      if si < ei:
        charset = getCharset(initStr(iq.toOpenArray(si, ei)))
        if charset in {csUtf16le, csUtf16be, csUnknown}:
          charset = csUtf8
  if offset == 0 and charset == csUtf8:
    return iq.toValidUTF8()
  iq.toOpenArray(offset, iq.high).decodeAll(charset)

type
  LoadSheetEnv {.final.} = ref object of BlobOpaque
    window: Window
    this: SheetElement
    url: URL
    finish: LoadSheetFinish
    charset: Charset
    layer: CAtom
    i: int
    parseEnv: ParseSheetEnv

proc onFinishCSSText(response: Response; opaque: RootRef; success: bool) =
  let env = LoadSheetEnv(opaque)
  let window = env.window
  let this = env.this
  let finish = env.finish
  if success:
    let buf = env.takeBuf()
    let charset = env.charset
    let s = buf.toStr().cssDecode(charset)
    window.parseStylesheet(this, s, env.url, charset, env.layer, finish,
      env.parseEnv, env.i)
  else:
    finish(window, this, LoadSheetResult(), env.parseEnv, env.i)

proc loadSheet0(opaque: RootRef; response: Response) =
  let env = LoadSheetEnv(opaque)
  let window = env.window
  if response != nil:
    if response.getContentType().equalsIgnoreCase("text/css"):
      response.onFinish = onFinishCSSText
      window.loader.blob(response, env)
      return
    window.loader.close(response)
  env.finish(window, env.this, LoadSheetResult(), env.parseEnv, env.i)

proc loadSheet(window: Window; this: SheetElement; url: URL; charset: Charset;
    layer: CAtom; finish: LoadSheetFinish; i: int;
    parseEnv: ParseSheetEnv) =
  let env = LoadSheetEnv(
    window: window,
    this: this,
    url: url,
    charset: charset,
    layer: layer,
    parseEnv: parseEnv,
    i: i,
    finish: finish
  )
  let ctx = window.realm
  window.corsFetch(ctx.newRequest(url), loadSheet0, env)

proc loadSheet(window: Window; this: SheetElement; url: URL;
    finish: LoadSheetFinish) =
  let charset = this.asElement.getCharset()
  window.loadSheet(this, url, charset, CAtomNull, finish, 0, nil)

proc loadLinkFinish(window: Window; this: SheetElement;
    res: LoadSheetResult; env: ParseSheetEnv; i: int) =
  let link = this as HTMLLinkElement
  let media = link.asElement.attr(satMedia)
  var applies = true
  if media != "":
    var ctx = initCSSParser(media)
    let media = ctx.parseMediaQueryList(window.settings.attrsp)
    applies = media.appliesSheet(window.settings)
  # Note: we intentionally load all sheets first and *then* check
  # whether media applies, to prevent media query based tracking.
  #TODO should we really keep the current sheet if the result is nil?
  if res.head != nil:
    link.asSheetElement.updateSheet(res.head, res.tail)
    let disabled = link.isDisabled()
    for sheet in link.asSheetElement.sheets:
      sheet.disabled = disabled
      sheet.applies = applies
      sheet.media = media
  window.sheetLoaded()

proc loadLink*(window: Window; link: HTMLLinkElement) =
  if link.fetchStarted or not window.settings.styling or
      not link.relList.containsIgnoreCase(satStylesheet) or
      not link.enabled.get(true):
    link.asSheetElement.updateDisabled()
    return
  link.fetchStarted = true
  let href = link.asElement.attr(satHref)
  if href == "":
    return
  let url = link.asNode.document.parseURL0(href)
  if url != nil:
    inc window.remoteSheetNum
    window.loadSheet(link.asSheetElement, url, loadLinkFinish)

type LoadEnv {.final.} = ref object of JSTaskEnv
  element: HTMLImageElement

proc fireLoadTask(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = LoadEnv(env)
  let event = ctx.newTrustedEvent(satLoad, env.element.asEventTarget,
    bubbles = false, cancelable = false)
  if event != nil:
    ctx.fireEvent(event, env.element.asEventTarget)
  ok()

proc loadImageFinish(opaque: RootRef; response: Response) =
  let cachedURL = CachedURLImage(opaque)
  let window = cachedURL.window[]
  if window == nil:
    return
  let shared = move(cachedURL.shared)
  if response == nil:
    window.imageLoaded()
    return
  # close immediately; all data we're interested in is in the headers.
  window.loader.close(response)
  let headers = response.headers
  let dims = headers.getFirst(byteStr("Cha-Image-Dimensions"))
  let (width, height) = parseDimensions(Str(dims))
  if width < 0 or height < 0:
    window.console.error(str("wrong Cha-Image-Dimensions in"),
      response.url.toStr())
    window.imageLoaded()
    return
  let bmp = NetworkBitmap(
    width: width,
    height: height,
    cacheId: cachedURL.cacheId,
    imageId: window.getImageId(),
    contentType: initStrM("image/", cachedURL.subtype),
    vector: cachedURL.subtype == "svg+xml"
  )
  cachedURL.bmp = bmp
  for share in shared:
    let share = share[]
    if share != nil:
      share.bitmap = bmp
      share.asElement.invalidate()
      #TODO fire error on error
      if window.settings.scripting != smFalse:
        discard window.realm.queueTask(jtsDOMManipulation, fireLoadTask,
          LoadEnv(element: share))
  window.imageLoaded()

proc loadImage0(opaque: RootRef; response: Response) =
  let cachedURL = CachedURLImage(opaque)
  let window = cachedURL.window[]
  if window == nil:
    return
  if response == nil:
    window.imageLoaded()
    return
  let contentType = response.getContentType(str("image/x-unknown"))
  if not contentType.startsWith("image/"):
    window.loader.close(response)
    window.imageLoaded()
    return
  var subtype = contentType.after('/')
  if subtype == "x-unknown":
    let ext = response.url.pathname.getFileExt()
    # Note: imageTypes is taken from mime.types.
    # To avoid fingerprinting, we
    # a) always download the entire image (through addCacheFile) -
    #    this prevents the server from knowing what content type
    #    is supported
    # b) prevent mime.types extensions for images defined by
    #    ourselves
    # In fact, a) would by itself be enough, but I'm not sure if
    # it's the best way, so I added b) as a fallback measure.
    let i = window.imageTypes.binarySearch(ext,
      proc(x: MimeTypesImageItem; ext: Str): int {.nimcall.} =
        cmp(x.ext, ext)
    )
    if i >= 0:
      subtype = window.imageTypes[i].subtype
  cachedURL.cacheId = window.loader.addCacheFile(response.outputId)
  let realm = window.realm
  let url = parseURL0(initStrM("img-codec+", subtype, ":decode"), realm)
  if url == nil:
    window.loader.close(response)
    window.imageLoaded()
    return
  let headers = realm.newHeaders(hgRequest, @{
    byteStr("Cha-Image-Info-Only"): byteStr("1")
  })
  if headers != nil:
    let request = realm.newRequest(
      url,
      httpMethod = hmPost,
      headers = headers,
      body = RequestBody(t: rbtOutput, outputId: response.outputId),
      internal = true
    )
    if request != nil:
      window.corsFetch(request, loadImageFinish, opaque)
  cachedURL.subtype = subtype
  window.loader.close(response)
  var expiry = -1i64
  for s in response.headers.getAllCommaSplit(byteStr("Cache-Control")):
    if s.startsWithIgnoreCase("max-age="):
      let i = s.toOpenArray().skipBlanks("max-age=".len)
      let s = s.until(NonDigit, i)
      if pi := parseInt64(s.toOpenArray()):
        expiry = getUnixSeconds() + pi
      break
  cachedURL.loading = false
  cachedURL.expiry = expiry

proc loadImageFromCache(window: Window; image: HTMLImageElement; surl: Str):
    bool =
  let cachedURL = CachedURLImage(window.imageURLCache.getOrDefault(surl))
  if cachedURL == nil:
    return false
  if cachedURL.expiry > getUnixSeconds():
    image.bitmap = cachedURL.bmp
    image.asElement.invalidate()
    return true
  if cachedURL.loading:
    cachedURL.shared.add(image.toWeak())
    return true
  false

proc loadImage*(window: Window; image: HTMLImageElement) =
  if not window.settings.images:
    if image.bitmap != nil:
      image.asElement.invalidate()
      image.bitmap = nil
    image.fetchStarted = false
    return
  if image.fetchStarted:
    return
  image.fetchStarted = true
  let src = image.asElement.attr(satSrc)
  if src == "":
    return
  let url = window.document.parseURL0(src)
  if url == nil:
    return
  if window.document.url.schemeType == stHttps and url.schemeType == stHttp:
    # mixed content :/
    #TODO maybe do this in loader?
    url.setProtocol(str("https"))
  var surl = url.toStr()
  if window.loadImageFromCache(image, surl):
    return
  let cachedURL = CachedURLImage(
    s: move(surl),
    cacheId: -1,
    window: window.toWeak(),
    expiry: -1,
    loading: true,
    shared: @[image.toWeak()]
  )
  window.imageURLCache.put(cachedURL)
  let ctx = window.realm
  let headers = ctx.newHeaders(hgRequest, @{byteStr("Accept"): byteStr("*/*")})
  if headers != nil:
    let request = ctx.newRequest(url, headers = headers)
    if request != nil:
      inc window.remoteImageNum
      window.corsFetch(request, loadImage0, cachedURL)

proc ensureLayout(window: Window; element: Element) =
  if window.bc != nil:
    ensureLayout(window.bc, element)

proc click(window: Window; element: HTMLElement) =
  if window.bc != nil:
    clickCallback(window.bc, element)

proc windowChange*(window: Window) =
  let document = window.document
  document.ruleMap = nil
  let root = document.asParentNode.firstElementChild
  if root != nil:
    root.invalidate()
  let baseURL = document.baseURL
  var sheet = document.uaSheetsHead
  while sheet != nil:
    sheet.windowChange(baseURL)
    sheet = sheet.next
  sheet = document.userSheetsHead
  while sheet != nil:
    sheet.windowChange(baseURL)
    sheet = sheet.next
  sheet = document.authorSheetsHead
  var shadow {.cursor.} = document.shadowHead[]
  while true:
    while sheet != nil:
      sheet.windowChange(baseURL)
      if sheet.media != "":
        var ctx = initCSSParser(sheet.media)
        let media = ctx.parseMediaQueryList(window.settings.attrsp)
        sheet.applies = media.appliesSheet(window.settings)
      sheet = sheet.next
    if shadow == nil:
      break
    sheet = shadow.authorSheetsHead
    shadow = shadow.next[]

proc getComputedStyleImpl(ctx: JSContext; window: Window;
    jsElement, pseudoElt: JSValueConst): JSValue {.exportc: "cha_$1".} =
  var element: Element
  ?ctx.fromJS(jsElement, element)
  let realm = window.realm
  var pseudo = peNone
  if not JS_IsUndefined(pseudoElt):
    # This isn't what the spec says, but it seems to be what others do.
    # Note: in Gecko this is case-sensitive, in Blink it isn't.  CSS itself
    # is case-insensitive so I assume it's a Gecko bug.
    var s: CSSOMString
    ?ctx.fromJS(pseudoElt, s)
    let i = if s.startsWith("::"): 2 elif s.startsWith(":"): 1 else: 0
    if i != 0: # if no : at the beginning, ignore pseudoElt
      pseudo = parseEnumNoCase[PseudoElement](s.toOpenArray(i, s.high))
        .get(peNone)
      if pseudo == peNone or pseudo notin {peBefore, peAfter} and i == 1:
        return ctx.toJSNew(realm.newCSSStyleDeclaration(Element(nil), str("")))
  if not element.asNode.isConnected():
    return ctx.toJSNew(realm.newCSSStyleDeclaration(Element(nil), str("")))
  if window.settings.scripting == smApp:
    element.ensureStyle()
    let decl = realm.newCSSStyleDeclaration(element,
      element.getComputedStyle(pseudo).toStr(), computed = true,
      readonly = true)
    return ctx.toJSNew(decl)
  # In lite mode, we just parse the "style" attribute and hope for
  # the best.
  let decl = realm.newCSSStyleDeclaration(element, element.attr(satStyle),
    computed = true, readonly = true)
  ctx.toJSNew(decl)

# CustomElementRegistry
iterator defs(this: CustomElementRegistry): CustomElementDef =
  var def = this.defsHead
  while def != nil:
    yield def
    def = def.next

type ElementDefinitionOptions = object of JSDict
  extends {.jsdefault.}: DOMStringNil #TODO this shouldn't be optional

proc find(this: CustomElementRegistry; name: CAtom): CustomElementDef =
  for it in this.defs:
    if it.name == name:
      return it
  return nil

proc find(this: CustomElementRegistry; ctx: JSContext; ctor: JSCallback):
    CustomElementDef =
  for it in this.defs:
    if it.ctor == ctor:
      return it
  return nil

proc tryGetStrSeq(ctx: JSContext; ctor: JSCallback; name: JSStrRef;
    res: var seq[CAtom]): JSCode =
  let val = ?trace(JS_GetProperty(ctx, ctor.value, ctx.getAtom(name)))
  if not JS_IsUndefined(val.vc):
    ctx.fromJS(val.vc, res)
  else:
    fjOk

proc tryGetCallback(ctx: JSContext; proto: JSValueConst; t: CECallbackType;
    callbacks: var CECallbackMap): Opt[void] =
  let val = JS_GetPropertyStr(ctx, proto, t.toStr().toCStringConst())
  if JS_IsException(val.vc):
    return err()
  if not JS_IsUndefined(val.vc):
    ?ctx.fromJSFree(val, callbacks[t])
  ok()

proc define0(ctx: JSContext; this: CustomElementRegistry; name: CAtom;
    ctor: JSCallback; proto: JSValueConst; def: CustomElementDef): Opt[void] =
  if not JS_IsObject(proto):
    JS_ThrowTypeError(ctx, "prototype is not an object")
    return err()
  for t in cctConnected..cctAttributeChanged:
    ?ctx.tryGetCallback(proto, t, def.callbacks)
  if def.callbacks[cctAttributeChanged] != nil:
    ?ctx.tryGetStrSeq(ctor, jstObservedAttributes, def.observedAttrs)
  var disabled: seq[CAtom]
  ?ctx.tryGetStrSeq(ctor, jstDisabledFeatures, disabled)
  if satInternals in disabled:
    def.flags.excl(cefInternals)
  if satShadow in disabled:
    def.flags.excl(cefShadow)
  var formAssociated: bool
  discard ?ctx.fromJSGetProp(ctor.value, "formAssociated", formAssociated)
  if formAssociated:
    def.flags.incl(cefFormAssociated)
    for t in cctFormAssociated..cctFormStateRestore:
      ?ctx.tryGetCallback(proto, t, def.callbacks)
  ok()

proc newCustomElementDef(name, localName: CAtom): CustomElementDef =
  CustomElementDef(
    name: name,
    localName: localName,
    flags: {cefInternals, cefShadow}
  )

proc addScopedDocument(this: CustomElementRegistry; document: Document) =
  if document notin this.scopedDocuments:
    this.scopedDocuments.add(document)

jsClassDef(CustomElementRegistry):
  proc newCustomElementRegistry*(ctx: JSContext): CustomElementRegistry
      {.jsctor.} =
    ctx.jsNew CustomElementRegistryObj(scoped: true)

  proc mark(rt: JSRuntime; this: CustomElementRegistry; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for def in this.defs:
      JS_MarkValue(rt, def.ctor.value, markFunc)
      for cb in def.callbacks.myitems:
        if cb != nil:
          JS_MarkValue(rt, cb.value, markFunc)
    for document in this.scopedDocuments:
      rt.markObj(document, markFunc)

  proc define(ctx: JSContext; this: CustomElementRegistry; name: CAtom;
      ctor: JSCallback; options = ElementDefinitionOptions()): JSValue
      {.jsfunc.} =
    if not JS_IsConstructor(ctx, ctor.value):
      return JS_ThrowTypeError(ctx, "constructor expected")
    if this.find(name) != nil or this.find(ctx, ctor) != nil:
      return JS_ThrowDOMException(ctx, "NotSupportedError",
        "a custom element with this name/constructor is already defined")
    if StrNil(options.extends) != nil:
      #TODO extends
      return JS_ThrowDOMException(ctx, "NotSupportedError",
        "extends not supported yet")
    if this.inDefine:
      return JS_ThrowDOMException(ctx, "NotSupportedError",
        "recursive custom element definition is not allowed")
    this.inDefine = true
    let def = newCustomElementDef(name, name) #TODO extends/localName
    let res = block:
      let proto = ctx.getProperty(JSObject(ctor), jstPrototype)
      if JS_IsException(proto):
        this.inDefine = false
        return JS_EXCEPTION
      ctx.define0(this, name, ctor, proto.vc, def)
    this.inDefine = false
    if res.isErr:
      return JS_EXCEPTION
    def.ctor = ctor
    if this.defsTail == nil:
      this.defsHead = def
    else:
      this.defsTail.next = def
    this.defsTail = def
    #TODO is scoped
    #TODO upgrade
    #TODO when-defined
    return JS_UNDEFINED

  proc get(ctx: JSContext; this: CustomElementRegistry; name: CAtom):
      JSValue {.jsfunc.} =
    let def = this.find(name)
    if def != nil:
      return def.ctor.toJSValue()
    return JS_UNDEFINED

  proc getName(ctx: JSContext; this: CustomElementRegistry; ctor: JSCallback):
      CAtom {.jsfunc.} =
    let def = this.find(ctx, ctor)
    if def != nil:
      return def.name
    return CAtomNull

  #TODO whenDefined, initialize

# Node
when defined(debug):
  proc `$`*(node: Node): string =
    if node == nil:
      return "null"
    if node of Document:
      return "Document"
    if node of ShadowRoot:
      return "ShadowRoot"
    var buf = initGrowbuf()
    buf.serializeFragmentInner(node, ttUnknown, writeShadow = true)
    $buf

template lastChild*(parent: ParentNode): Node =
  var first {.cursor.} = parent.firstChild
  if first != nil:
    first = first.internalPrev[]
  first

proc document*(node: Node): Document =
  # Return the owner document, or node itself if it is a document.
  var node = (ptr NodeObj)(node) # skip some refcounts
  while true:
    let parent {.cursor.} = node.internalParent[]
    if parent != nil:
      node = (ptr NodeObj)(parent.lastChild.internalNext)
    if Node(node) of Document:
      break
    if not (Node(node) of ShadowRoot):
      return node.internalNext as Document
    node = (ptr NodeObj)(ShadowRoot(node).host)
  cast[Document](node)

# The DOM tree is guaranteed to keep the parent alive, so comparing it
# with fastEq is sound.
proc hasSameParentAs(a, b: Node): bool =
  a.internalParent.fastEq(b.internalParent)

proc hasParent*(node: Node; parent: ParentNode): bool {.inline.} =
  node.internalParent.fastEq(parent)

proc hasParentAsNode(node, parent: Node): bool =
  node.internalParent.fastEq(cast[ParentNode](parent))

proc hasParent(node: Node): bool =
  not node.internalParent.fastEq(nil)

# Return the next descendant if it isn't `start', and nil otherwise.
# When `skip' is true, skip children of `node'.
# Note: `start' must be either an ancestor of `node', `node` itself, or nil.
proc nextDescendant(node, start: Node; skip = false): Node =
  if not skip and (let node {.cursor.} = node as ParentNode; node != nil):
    let first {.cursor.} = node.firstChild
    if first != nil:
      return first
  # climb up until we find a non-last leaf (this might be node itself)
  var it {.cursor.} = node
  while it != start:
    let next {.cursor.} = it.internalNext
    if next != nil and next.hasSameParentAs(it):
      return next
    it = it.parentNode.asNode
  # done
  Node(nil)

proc nextDescendantShadow(node, start: Node; skip = false): Node =
  if not skip and (let node {.cursor.} = node as ParentNode; node != nil):
    if node.internalFirst != nil:
      return node.internalFirst
  # climb up until we find a non-last leaf (this might be node itself)
  var node {.cursor.} = node
  while node != start:
    let next {.cursor.} = node.internalNext
    # if node is a shadow root, then it has no parent; check the next node
    if next != nil and (not node.hasParent() or next.hasSameParentAs(node)):
      return next
    if not node.hasParent() and
        (let shadow {.cursor.} = node as ShadowRoot; shadow != nil):
      node = shadow.host.asNode
    else:
      node = node.parentNode.asNode
  # done
  Node(nil)

proc previousDescendant(node: Node): Node =
  var prev = node.previousSibling
  if prev == nil:
    return node.parentNode.asNode
  while (let pnode = prev as ParentNode; pnode != nil):
    if pnode.firstChild == nil:
      break
    prev = pnode.lastChild
  prev

proc previousDescendant(node, start: Node): Node =
  if node == start:
    return Node(nil)
  node.previousDescendant()

proc nodeTypeEnum(node: Node): NodeType =
  if node of CDATASection:
    return ntCdataSection
  elif node of Comment:
    return ntComment
  elif node of Text:
    return ntText
  elif node of Element:
    return ntElement
  elif node of Document:
    return ntDocument
  elif node of DocumentType:
    return ntDocumentType
  elif node of Attr:
    return ntAttribute
  elif node of DocumentFragment:
    return ntDocumentFragment
  else: # ProcessingInstruction
    return ntProcessingInstruction

proc isValidChild(node: Node): bool =
  return node of Element or node of CharacterData or
    node of DocumentFragment or node of DocumentType

proc checkParentValidity(parent: Node): Result[ParentNode, cstring] =
  if (let parent = parent as ParentNode; parent != nil):
    return ok(parent)
  return err("parent must be a document, a document fragment, or an element")

proc rootNode*(node: Node): Node =
  # Return the root node (may be shadow root, or a disconnected element)
  # Warning: during element insertion, this returns the old root node for
  # nodes that haven't been visited yet.
  let parent = node.parentNode
  if parent == nil:
    return node
  parent.lastChild.internalNext

proc rootNodeComposed(node: Node): Node =
  var node = node.rootNode
  while (let shadow = node as ShadowRoot; shadow != nil):
    node = shadow.host.asNode.rootNode
  node

proc isInclusiveAncestorHost(a, b: Node): bool =
  # b must not be nil
  for it in b.branchHost:
    if it == a:
      return true
  return false

proc textContent*(node: Node): DOMString =
  if (let characterData = node as CharacterData; characterData != nil):
    return characterData.data
  elif (let node = node as ParentNode; node != nil):
    # Use Str instead of Growbuf here so that if we have a single text
    # descendant, its data is returned without copying.
    var buf: Str
    for child in node.childList:
      if not (child of Comment):
        buf &= child.textContent.asStr
    return buf.asDOMString
  domStr("")

proc inSameTree*(a, b: Node): bool =
  chaAssert a != nil
  chaAssert b != nil
  a.rootNode == b.rootNode

# a == b or a in b's ancestors
proc contains*(a, b: Node): bool =
  for node in b.branch:
    if node == a:
      return true
  return false

type ObserverItem = object
  observer: MutationObserver
  oldValue: bool

proc find(observers: openArray[ObserverItem]; observer: MutationObserver):
    int =
  for i, item in observers.mypairs:
    if item.observer == observer:
      return i
  -1

#TODO put this in runtime opaque
var pendingObservers {.global.}: seq[MutationObserver]

proc mutationJob(ctx: JSContext; argc: cint; argv: JSValueConstArray):
    JSValue {.cdecl.} =
  let rt = JS_GetRuntime(ctx)
  rt.getOpaque().mutationJobQueued = false
  let observers = move(pendingObservers)
  #TODO signal slots
  for observer in observers:
    let records = move(observer.records)
    #TODO remove transient registered observers for observer.nodes
    if records.len > 0:
      let records = ?trace(ctx.toJS(records))
      let this = trace(ctx.toJS(observer)) # cannot fail
      discard ?trace(ctx.invokeCallback(observer.callback, this.vc, records.vc,
        this.vc))
  return JS_UNDEFINED

proc queueMutationJob(ctx: JSContext) =
  let rtOpaque = JS_GetRuntime(ctx).getOpaque()
  if not rtOpaque.mutationJobQueued and ctx.enqueueJob(mutationJob) == fjOk:
    rtOpaque.mutationJobQueued = true

proc queueMutationRecord(target: Node; t: MutationRecordType;
    name, namespace: CAtom; oldValue: StrNil; added, removed: openArray[Node];
    previousSibling, nextSibling: Node) =
  let realm = target.realm
  if realm.getOpaque() == nil:
    return # no scripting
  var observers: seq[ObserverItem] = @[]
  #TODO can we do this without actually traversing ancestors somehow?
  # (maybe link the last observer with parent's first observer?)
  for it in target.branch:
    for el in it.asEventTarget.mutationObservers:
      var oldValue = false
      if oifSubtree notin el.flags and it != target:
        continue
      case t
      of mrtAttributes:
        if oifAttributes notin el.flags or
            oifAttributeFilter in el.flags and (namespace != CAtomNull or
            name notin el.attributeFilter):
          continue
        oldValue = oifAttributeOldValue in el.flags
      of mrtCharacterData:
        if oifCharacterData notin el.flags:
          continue
        oldValue = oifCharacterDataOldValue in el.flags
      of mrtChildList:
        if oifChildList notin el.flags:
          continue
      let i = observers.find(el.observer)
      if i < 0:
        observers.add(ObserverItem(observer: el.observer, oldValue: oldValue))
      elif oldValue:
        observers[i].oldValue = true
  if observers.len > 0:
    # It's not clear in the spec if these should be different objects.
    # What's worse, Blink uses the same objects and Gecko different ones;
    # we follow Blink because it's more efficient that way.
    let addedNodes = realm.newNodeList(added)
    let removedNodes = realm.newNodeList(removed)
    for it in observers:
      it.observer.queueRecord(target.asEventTarget, t, name, namespace,
        oldValue, addedNodes.asRootRef, removedNodes.asRootRef,
        previousSibling.asEventTarget, nextSibling.asEventTarget)
      pendingObservers.add(it.observer)
    realm.queueMutationJob()

proc assignSlottableDescendants(root: Node) =
  let root = root as ParentNode
  let shadow = root as ShadowRoot
  if root != nil:
    for desc in root.descendantsIncl:
      if (let slot = desc as HTMLSlotElement; slot != nil):
        slot.assignSlottables(shadow)

proc removeNodeInternal(node: Node; parent: ParentNode;
    document: Document; oldRootNode: Node): Node =
  # returns previousSibling
  document.invalidateCollectionsRemove(node)
  let next = node.internalNext
  var prev = move(node.internalPrev)
  if parent.firstChild == node:
    # note: we can test parentNode against nil because we are not in
    # insertion steps
    if next != nil and next.hasParent():
      # first child removed; link new first child to last child, and then
      # shadow to new first child
      next.internalPrev = move(prev)
      parent.setFirstChild(next)
    else:
      # no children left
      prev = JSWeakRef[NodeObj].default
      parent.setFirstChild(Node(nil))
  else:
    if next != nil and next.hasParent():
      # non-first, non-last child removed; link nextSibling to
      # previousSibling
      next.internalPrev = prev
    else:
      # last child removed, but there are others left; link first to
      # previous
      parent.firstChild.internalPrev = prev
    # either way, prev must link to next
    prev[].internalNext = next
  node.internalNext = document.asNode
  node.internalParent = weakNil(ParentNode)
  let nodeAsElement = node as Element
  let parentAsElement = parent as Element
  if parentAsElement != nil:
    parentAsElement.invalidate()
    let shadow = parentAsElement.shadowRoot
    if shadow != nil:
      let slot = shadow.asRootNode.getSlot(node)
      if slot != nil:
        slot.assignSlottables(shadow)
  else:
    # we're removing all elements; the document must still be invalidated
    document.invalid = true
  if oldRootNode of ShadowRoot:
    let shadow = ShadowRoot(oldRootNode)
    let parentAsSlot = parent as HTMLSlotElement
    if parentAsSlot != nil:
      #TODO signal slot change if parent is slot without assigned nodes
      discard shadow
  if nodeAsElement != nil:
    if parentAsElement != nil and next.hasParent(parent):
      # removed node was not the last one
      parentAsElement.flags.incl(efChildElIndicesInvalid)
    nodeAsElement.internalElIndex = 0
  prev[]

proc remove*(node: Node; suppressObservers = false) =
  let parent = node.parentNode
  if parent != nil:
    parent.removeImpl(node, suppressObservers)

# e may be nil
proc insertThrow*(ctx: JSContext; e: cstring): JSValue =
  if e == nil:
    return JS_ThrowDOMException(ctx, "NotFoundError",
      "reference node is not a child of parent")
  return JS_ThrowDOMException(ctx, "HierarchyRequestError", e)

proc insertBeforeSlow(parent: Node; ctx: JSContext; node, before: Node):
    Err[cstring] =
  let parent = ?parent.checkParentValidity() # produces ParentNode
  parent.insertBefore(ctx, node, before)

proc replaceChildWithSlow(parent: Node; ctx: JSContext; child, node: Node):
    Err[cstring] =
  let parent = ?parent.checkParentValidity() # turn into ParentNode
  parent.replaceChildWith(ctx, child, node)

proc clone(node: Node; ctx: JSContext; document: Document; deep: bool;
    fallbackRegistry: CustomElementRegistry): Node =
  let copy = if (let element = node as Element; element != nil):
    #TODO is value
    let x = document.newElement(element.localName, element.namespaceURI,
      element.tagName)
    if x != nil:
      x.id = element.id
      x.name = element.name
      x.slot = element.slot
      x.classList = element.classList
      x.attrs = element.attrs
      # Cloning steps
      if (let x = x as HTMLScriptElement; x != nil):
        let element = element as HTMLScriptElement
        x.alreadyStarted = element.alreadyStarted
      else:
        cloningStepsForm(element, x)
    x.asNode
  elif (let attr = node as Attr; attr != nil):
    newAttr(attr.asNode.document, attr.data).asNode
  elif (let node = node as Text; node != nil):
    if node of CDATASection:
      document.newCDATASection(node.data).asNode
    else:
      document.createTextNode(node.data).asNode
  elif (let node = node as Comment; node != nil):
    document.createComment(node.data).asNode
  elif (let node = node as ProcessingInstruction; node != nil):
    document.newProcessingInstruction(node.target, node.data).asNode
  elif (let document = node as Document; document != nil):
    let x = newDocument(document.realm, document.url, document.origin)
    if x != nil:
      x.charset = document.charset
      x.contentType = document.contentType
      x.quirksMode = document.quirksMode
    x.asNode
  elif (let node = node as DocumentType; node != nil):
    document.newDocumentType(node.name, node.publicId, node.systemId).asNode
  elif node of DocumentFragment:
    document.createDocumentFragment().asNode
  else:
    chaAssert false
    Node(nil)
  copy

proc cloneNodeImpl(node: Node; ctx: JSContext; document: Document; deep: bool;
    parent: ParentNode; fallbackRegistry: CustomElementRegistry): Opt[Node] =
  let copy = node.clone(ctx, document, deep, fallbackRegistry)
  if copy == nil:
    return err() # OOM
  if parent != nil:
    parent.append(ctx, copy)
  if deep:
    let node = node as ParentNode
    if node != nil:
      if (let node = node as HTMLTemplateElement; node != nil):
        let copy = copy as HTMLTemplateElement
        for child in node.content.asParentNode.childList:
          discard ?child.cloneNodeImpl(ctx, document, deep,
            copy.content.asParentNode, fallbackRegistry)
      let copy = copy as ParentNode
      for child in node.childList:
        discard ?child.cloneNodeImpl(ctx, document, deep, copy,
          fallbackRegistry)
  if (let element = node as Element; element != nil):
    let shadow = element.shadowRoot
    if shadow != nil:
      let copyShadow = (copy as Element).attachShadowInternal(ShadowRootInit(
        mode: shadow.mode,
        serializable: shadow.serializable,
        delegatesFocus: shadow.delegatesFocus,
        slotAssignment: shadow.slotAssignment,
      ), shadow.globalCustomElements)
      if copyShadow == nil:
        return err() # OOM
      copyShadow.declarative = shadow.declarative
      copyShadow.unsetCustomElements = shadow.unsetCustomElements
      for child in shadow.asParentNode.childList:
        discard ?child.cloneNodeImpl(ctx, document, deep = true,
          copyShadow.asParentNode, CustomElementRegistry(nil))
  ok(copy)

proc previousElementSiblingImpl(this: Node): Element =
  for it in this.precedingSiblings:
    if (let element = it as Element; element != nil):
      return element
  Element(nil)

proc nextElementSiblingImpl(this: Node): Element =
  for it in this.subsequentSiblings:
    if (let element = it as Element; element != nil):
      return element
  Element(nil)

proc serializeFragmentInner*(res: var Growbuf; child: Node;
    parentType: TagType; writeShadow: bool) =
  if (let element = child as Element; element != nil):
    const LocalNamespace = [
      satNamespaceHTML, satNamespaceMathML, satNamespaceSVG
    ]
    let tag = if element.namespaceURI in LocalNamespace:
      element.localName
    else:
      element.tagName
    res.addM('<', tag.toStr())
    #TODO custom elements
    for attr in element.attrs:
      res &= ' '
      let namespace = attr.namespace.toStaticAtom()
      var local = false
      case namespace
      of satNamespaceXML:
        res &= "xml:"
        local = true
      of satNamespaceXMLNS:
        if not attr.name.matchesLocalName(satXmlns.view()):
          res &= "xmlns:"
        local = true
      of satNamespaceXLink:
        res &= "xlink:"
        local = true
      else:
        res &= attr.name.toStr()
      if local:
        let i = attr.name.find(':') + 1
        res &= attr.name.toStr().substr(i)
      res.addM("=\"", attr.value.htmlEscape(mode = emAttribute), "\"")
    res &= '>'
    res.serializeFragment(element.asNode, writeShadow)
    res.addM("</", tag.toStr(), '>')
  elif (let text = child as Text; text != nil):
    const LiteralTags = {
      ttStyle, ttScript, ttXmp, ttIframe, ttNoembed, ttNoframes,
      ttPlaintext, ttNoscript
    }
    if parentType in LiteralTags:
      res &= text.data.asStr
    else:
      res &= text.data.asStr.htmlEscape(mode = emText)
  elif (let comment = child as Comment; comment != nil):
    res.addM("<!--", comment.data.asStr, "-->")
  elif (let inst = child as ProcessingInstruction; inst != nil):
    res.addM("<?", inst.target.asStr, ' ', inst.data.asStr, '>')
  elif (let child = child as DocumentType; child != nil):
    res.addM("<!DOCTYPE ", child.name, '>')

proc serializeFragment(res: var Growbuf; node: Node; writeShadow: bool) =
  var node = node
  var parentType = ttUnknown
  if (let element = node as Element; element != nil):
    const Extra = {ttBasefont, ttBgsound, ttFrame, ttKeygen, ttParam}
    if element.tagType in VoidElements + Extra:
      return
    if (let templ = element as HTMLTemplateElement; templ != nil):
      node = templ.content.asNode
    else:
      parentType = element.tagType
      if parentType == ttNoscript and not element.scriptingEnabled:
        # Pretend parentType is not noscript, so we do not append literally
        # in serializeFragmentInner.
        parentType = ttUnknown
      let shadow = element.shadowRoot
      if shadow != nil and writeShadow and shadow.serializable:
        res.addM("<template shadowrootmode=\"", shadow.mode.toStr(), '"')
        if shadow.delegatesFocus:
          res &= " shadowrootdelegatesfocus=\"\""
        if shadow.serializable:
          res &= " shadowrootserializable=\"\""
        if shadow.clonable:
          res &= " shadowrootclonable=\"\""
        let docCustomElements = node.document.customElements
        let shadowCustomElements = shadow.customElements
        if docCustomElements != nil and not docCustomElements.scoped or
            shadowCustomElements != nil and not shadowCustomElements.scoped:
          res &= " shadowrootcustomelementregistry=\"\""
        res &= '>'
        res.serializeFragment(shadow.asNode, writeShadow)
        res &= "</template>"
  if (let node = node as ParentNode; node != nil):
    for child in node.childList:
      res.serializeFragmentInner(child, parentType, writeShadow)

proc serializeFragment*(node: Node; writeShadow: bool): Str =
  var buf = initGrowbuf()
  buf.serializeFragment(node, writeShadow)
  buf.toStr()

proc findAncestor*(node: Node; tagType: TagType): Element =
  for element in node.ancestors:
    if element.tagType == tagType:
      return element
  return Element(nil)

proc assignedSlot(node: Node): HTMLSlotElement =
  # Warning: this is *not* the same as the "assigned slot" in the spec.
  # I have no idea why (other than making our lives harder).
  let parent = node.parentElement
  if parent != nil:
    let shadow = parent.shadowRoot
    if shadow != nil:
      return shadow.findSlot(node, open = true)
  HTMLSlotElement(nil)

proc getLiveCollection*(node: Node; name: CollectionName): CollectionLike =
  # Returns the live collection with magic `name' rooted at `node'.
  let document = node.document
  for collection in document.liveCollections(node):
    if collection.name == name:
      return collection
  CollectionLike(nil)

proc isDefaultPassive(target: EventTarget): bool {.exportc: "cha_$1".} =
  let node = target as Node
  if node == nil:
    return false
  #TODO what with Window?
  let document = node.document
  return document.asEventTarget == target or
    document.asParentNode.firstElementChild.asEventTarget == target or
    document.findFirst(ttBody).asEventTarget == target

proc getParentImpl(eventTarget: EventTarget; isLoad: bool): EventTarget {.
    exportc: "cha_$1".} =
  let node = eventTarget as Node
  if node != nil:
    let document = node as Document
    if document != nil:
      if isLoad:
        return EventTarget(nil)
      # if no browsing context, then window will be nil anyway
      return document.window.asEventTarget
    if eventTarget of ShadowRoot:
      let shadow = ShadowRoot(eventTarget)
      #TODO composed
      return shadow.host.asEventTarget
    return node.parentNode.asEventTarget
  return EventTarget(nil)

type GetRootNodeOptions = object of JSDict
  composed {.jsdefault.}: bool

jsClassDef(Node):
  jsextends EventTargetDef

  proc parentNodeSlow(node: Node): Node {.jsfget: "parentNode".} =
    node.parentNode.asNode

  proc baseURI(node: Node): Str {.jsfget.} =
    return node.document.baseURL.toStr()

  proc getRootNode(node: Node; options = GetRootNodeOptions()): Node
      {.jsfunc.} =
    if options.composed:
      return node.rootNodeComposed
    node.rootNode

  proc parentElement*(node: Node): Element {.jsfget.} =
    node.parentNode as Element

  proc nextSibling(node: Node): lent Node {.jsfget.} =
    let next = node.internalNext
    if next == nil:
      # node is a Document.
      return node.internalNext
    if not next.hasSameParentAs(node):
      # next is the root, or node is a shadow root (whose parent is nil).
      # return nil.
      let hack {.global.} = Node(nil)
      return hack
    return node.internalNext

  proc previousSibling*(node: Node): Node {.jsfget.} =
    let prev = node.internalPrev[]
    if prev == nil or not prev.hasParent() or prev.internalNext != node:
      # prev is none (detached node), shadow root or last sibling
      return Node(nil)
    return prev

  proc ownerDocument(node: Node): Document {.jsfget.} =
    if node of Document:
      return Document(nil)
    return node.document

  proc nodeType(node: Node): uint16 {.jsfget.} =
    return uint16(node.nodeTypeEnum)

  proc nodeName(ctx: JSContext; node: Node): JSValue {.jsfget.} =
    if (let node = node as Element; node != nil):
      return ctx.toJS(node.tagName)
    if (let node = node as Attr; node != nil):
      return ctx.toJS(node.data.name)
    if (let node = node as DocumentType; node != nil):
      return ctx.toJS(node.name)
    if node of CDATASection:
      return JS_NewString(ctx, "#cdata-section")
    if node of Comment:
      return JS_NewString(ctx, "#comment")
    if node of Document:
      return JS_NewString(ctx, "#document")
    if node of DocumentFragment:
      return JS_NewString(ctx, "#document-fragment")
    if (let node = node as ProcessingInstruction; node != nil):
      return ctx.toJS(node.target)
    return JS_NewString(ctx, "#text")

  proc nodeValue(ctx: JSContext; node: Node): JSValue {.jsfget.} =
    if (let node = node as CharacterData; node != nil):
      return ctx.toJS(node.data)
    elif (let node = node as Attr; node != nil):
      return ctx.toJS(node.data.value)
    return JS_NULL

  proc textContent(ctx: JSContext; node: Node): JSValue {.jsfget.} =
    if node of Document or node of DocumentType:
      return JS_NULL
    return ctx.toJS(node.textContent)

  proc isConnected*(node: Node): bool {.jsfget.} =
    node.rootNodeComposed of Document

  proc contains(a: Node; b: NodeNil): bool {.jsfunc.} =
    let b = b.get
    if b == nil:
      return false
    a.contains(b)

  proc firstChildSlow(node: Node): Node {.jsfget: "firstChild".} =
    if (let node = node as ParentNode; node != nil):
      return node.firstChild
    Node(nil)

  proc lastChildSlow(node: Node): Node {.jsfget: "lastChild".} =
    if (let node = node as ParentNode; node != nil):
      return node.lastChild
    Node(nil)

  proc hasChildNodes(node: Node): bool {.jsfunc.} =
    return node.firstChildSlow != nil

  proc removeChild(ctx: JSContext; parent, node: Node): JSValue {.jsfunc.} =
    if not node.hasParentAsNode(parent):
      return ctx.insertThrow(nil)
    node.remove()
    return ctx.toJS(node)

  proc insertBefore(ctx: JSContext; parent, node: Node; before: NodeNil):
      JSValue {.jsfunc.} =
    let res = parent.insertBeforeSlow(ctx, node, before.get)
    if res.isErr:
      return ctx.insertThrow(res.error)
    return ctx.toJS(node)

  proc appendChild(ctx: JSContext; parent, node: Node): JSValue {.jsfunc.} =
    return ctx.insertBefore(parent, node, jsNull(Node))

  # Warning: the ordering is counter-intuitive here.
  proc jsReplaceChild(ctx: JSContext; parent, node, child: Node): JSValue {.
      jsfunc: "replaceChild".} =
    let res = parent.replaceChildWithSlow(ctx, child, node)
    if res.isErr:
      return ctx.insertThrow(res.error)
    return ctx.toJS(child)

  proc cloneNode(ctx: JSContext; node: Node; deep = false): Opt[Node]
      {.jsfunc.} =
    if node of ShadowRoot:
      JS_ThrowDOMException(ctx, "NotSupportedError",
        "cannot clone shadow roots")
      return err()
    node.cloneNodeImpl(ctx, node.document, deep, ParentNode(nil),
      CustomElementRegistry(nil))

  proc childNodes(node: Node): NodeList {.jsnfget.} =
    var list = node.getLiveCollection(cnChildNodes) as NodeList
    if list == nil:
      list = newNodeList(node, cnChildNodes)
    move(list)

  proc isEqualNode(node, other: Node): bool {.jsfunc.} =
    if (let node = node as DocumentType; node != nil):
      let other = other as DocumentType
      if other == nil:
        return false
      if node.name != other.name or node.publicId != other.publicId or
          node.systemId != other.systemId:
        return false
    elif (let node = node as ParentNode; node != nil):
      if (let node = node as Element; node != nil):
        let other = other as Element
        if other == nil or node.namespaceURI != other.namespaceURI or
            node.tagName != other.tagName or node.attrs != other.attrs:
          return false
      elif node of Document and not (other of Document):
        return false
      elif node of DocumentFragment and not (other of DocumentFragment):
        return false
      var it = other.firstChildSlow
      for child in node.childList:
        if it == nil or not child.isEqualNode(it):
          return false
        it = it.nextSibling
    elif (let node = node as Attr; node != nil):
      let other = other as Attr
      if other == nil or node.data != other.data:
        return false
    elif (let node = node as ProcessingInstruction; node != nil):
      let other = other as ProcessingInstruction
      if other == nil or node.target != other.target or
          node.data != other.data:
        return false
    elif (let node = node as CharacterData; node != nil):
      let other = other as CharacterData
      if other == nil or not node.sameClass(other):
        return false
      return node.data == other.data
    true

  proc isSameNode(this, other: Node): bool {.jsfunc.} =
    return this == other

  proc compareDocumentPosition(this, other: Node): uint16 {.jsfunc.} =
    if this == other:
      return 0
    let attr1 = other as Attr
    let attr2 = this as Attr
    let node1 = if attr1 != nil: attr1.ownerElement.asNode else: other
    let node2 = if attr2 != nil: attr2.ownerElement.asNode else: this
    if attr2 != nil:
      if attr1 != nil and node1 != nil and node2 == node1:
        let res = if attr1.dataIdx < attr2.dataIdx:
          {dpImplementationSpecific, dpPreceding}
        else:
          {dpImplementationSpecific, dpFollowing}
        return cast[uint16](res)
    if node1 == nil or node2 == nil or node1.rootNode != node2.rootNode:
      #TODO this matches the spec, but I'm not a fan
      let res = if cast[uint](node1) < cast[uint](node2):
        {dpDisconnected, dpImplementationSpecific, dpPreceding}
      else:
        {dpDisconnected, dpImplementationSpecific, dpFollowing}
      return cast[uint16](res)
    if node1 == node2 and attr2 != nil or
        attr1 == nil and node1.contains(node2):
      return cast[uint16]({dpContains, dpPreceding})
    if node1 == node2 and attr1 != nil or
        attr2 == nil and node2.contains(node1):
      return cast[uint16]({dpContainedBy, dpFollowing})
    if node1.precedes(node2):
      return cast[uint16]({dpPreceding})
    cast[uint16]({dpFollowing})

  proc setNodeValue(ctx: JSContext; node: Node; data: DOMStringEmpty): Opt[void]
      {.jsfset: "nodeValue".} =
    if (let node = node as CharacterData; node != nil):
      node.setData(data)
    elif (let node = node as Attr; node != nil):
      ctx.setValue(node, DOMString(data))
    return ok()

  proc setTextContent(ctx: JSContext; node: Node; data: DOMStringEmpty):
      Opt[void] {.jsfset: "textContent".} =
    if node of Element or node of DocumentFragment:
      let node = node as ParentNode
      node.replaceAll(ctx, DOMString(data))
      return ok()
    return ctx.setNodeValue(node, data)

#TODO mixin?
proc toNodes(ctx: JSContext; nodes: openArray[JSValueConst];
    document: Document; res: var seq[Node]): Opt[void] =
  for it in nodes:
    var node: Node
    if ctx.fromJS(it, node).isOk:
      res.add(node)
    else:
      var ds: DOMString
      ?ctx.fromJS(it, ds)
      let text = document.createTextNode(ds)
      if text == nil:
        return err() # OOM
      res.add(text.asNode)
  ok()

proc toNode(ctx: JSContext; nodes: openArray[Node]; document: Document): Node =
  if nodes.len == 1:
    return nodes[0]
  let fragment = document.createDocumentFragment()
  if fragment != nil:
    for node in nodes:
      fragment.asParentNode.append(ctx, node)
  fragment.asNode

proc toNode(ctx: JSContext; argv: openArray[JSValueConst];
    document: Document): Opt[Node] =
  var nodes: seq[Node] = @[]
  ?ctx.toNodes(argv, document, nodes)
  let fragment = ctx.toNode(nodes, document)
  if fragment == nil:
    return err() # OOM
  ok(fragment)

proc previousSiblingExcept(this: Node; nodes: openArray[Node]): Node =
  var node = this.previousSibling
  while node != nil:
    if node notin nodes:
      break
    node = node.previousSibling
  node

proc nextSiblingExcept(this: Node; nodes: openArray[Node]): Node =
  var node = this.nextSibling
  while node != nil:
    if node notin nodes:
      break
    node = node.nextSibling
  node

type ChildNodeInsertMagic = enum
  cnimBefore, cnimAfter, cnimReplaceWith, cnimRemove

proc childNodeFunc(this: Node; ctx: JSContext; m: ChildNodeInsertMagic;
    argv: varargs[JSValueConst]): JSValue =
  # mixin ChildNode
  if m == cnimRemove:
    this.remove()
  else:
    var nodes: seq[Node]
    ?ctx.toNodes(argv, this.document, nodes)
    let parent = this.parentNode
    if parent != nil:
      let prev = if m == cnimBefore:
        this.previousSiblingExcept(nodes)
      else:
        this.nextSiblingExcept(nodes)
      let node = ctx.toNode(nodes, this.document)
      case m
      of cnimBefore:
        let before = if prev != nil: prev.nextSibling else: parent.firstChild
        return parent.insertBeforeUndefined(ctx, node, jsNull(before))
      of cnimAfter:
        return parent.insertBeforeUndefined(ctx, node, jsNull(prev))
      of cnimReplaceWith:
        if not this.hasParent(parent):
          return parent.replaceChildWithThrow(ctx, this, node)
        parent.insert(ctx, node, prev)
      of cnimRemove: discard
  return JS_UNDEFINED

# ParentNode
proc firstChild(parent: ParentNode): lent Node =
  let child = parent.internalFirst
  if child != nil and not child.hasParent():
    chaDebugAssert child of ShadowRoot
    return child.internalNext
  return parent.internalFirst

proc setFirstChild(node: ParentNode; child: Node) =
  let first = node.internalFirst
  if first != nil and not first.hasParent(): # shadow root
    first.internalNext = child
  else:
    node.internalFirst = child

proc lastChildBefore*(parent: ParentNode; before: Node): Node =
  if before != nil:
    before.previousSibling
  else:
    parent.lastChild

proc firstElementChild*(node: ParentNode): Element =
  for child in node.elementList:
    return child
  return Element(nil)

proc lastElementChild*(node: ParentNode): Element =
  for child in node.relementList:
    return child
  return Element(nil)

proc findFirstChildOf*(node: ParentNode; localName, namespace: CAtom):
    Element =
  for element in node.elementList:
    if element.localName == localName and element.namespaceURI == namespace:
      return element
  return Element(nil)

proc findFirstChildOf(node: ParentNode; localName, namespace: StaticAtom):
    Element =
  node.findFirstChildOf(localName.view(), namespace.view())

proc findFirstChildOf(node: ParentNode; tagType: TagType): Element =
  node.findFirstChildOf(tagType.view(), satNamespaceHTML.view())

proc findLastChildOf*(node: ParentNode; localName, namespace: CAtom): Element =
  for element in node.relementList:
    if element.localName == localName and element.namespaceURI == namespace:
      return element
  return Element(nil)

proc findLastChildOf(node: ParentNode; tagType: TagType): Element =
  node.findLastChildOf(tagType.view(), satNamespaceHTML.view())

proc findFirstChildNotOf(node: ParentNode; tagType: set[TagType]): Element =
  for element in node.elementList:
    if element.tagType notin tagType:
      return element
  return Element(nil)

proc getChildList(node: ParentNode): seq[Node] =
  var list: seq[Node] = @[]
  for child in node.childList:
    list.add(child)
  list

proc getHTMLCollection*(node: ParentNode; name: CollectionName):
    HTMLCollection =
  let collection = node.asNode.getLiveCollection(name)
  if collection != nil:
    return collection as HTMLCollection
  newHTMLCollection(node.asNode, name)

proc queueTreeMutationRecord(parent: ParentNode;
    added, removed: openArray[Node]; previousSibling, nextSibling: Node) =
  parent.asNode.queueMutationRecord(mrtChildList, CAtomNull,
    CAtomNull, str(nil), added, removed, previousSibling, nextSibling)

proc removeImpl(parent: ParentNode; node: Node; suppressObservers: bool) =
  let oldRootNode = node.rootNode
  let document = oldRootNode.document
  # document is only nil for Document nodes, but those cannot call
  # remove().
  chaAssert document != nil
  #TODO live ranges
  let oldNextSibling = node.nextSibling
  let oldPreviousSibling = node.removeNodeInternal(parent, document,
    oldRootNode)
  let parentConnected = oldRootNode.isConnected
  let oldRootDocumentLike = oldRootNode as RootNode
  var slotRemoved = false
  for desc in node.descendantsShadowIncl:
    let last = desc.lastChildSlow
    if last != nil and last.internalNext == oldRootNode: # update root
      last.internalNext = node
    if (let element = desc as Element; element != nil):
      if (let slot = desc as HTMLSlotElement; slot != nil):
        slotRemoved = true
        slot.assignSlottables(node as ShadowRoot)
      if oldRootDocumentLike != nil:
        # try to remove from the old root; this might not do anything if
        # this is a descendant of a shadow root
        oldRootDocumentLike.removeElementId(element)
        oldRootDocumentLike.applyStyleDependencies(element,
          DependencyInfo.default)
      element.removingSteps(oldRootDocumentLike)
      if element.custom == cesCustom and parentConnected:
        discard #TODO queue disconnectedCallback
    elif (let shadow = desc as ShadowRoot; shadow != nil):
      let prev = move(shadow.prev)
      let next = move(shadow.next)
      if prev[] != nil:
        prev[].next = next
      else:
        document.shadowHead = next
      if next[] != nil:
        next[].prev = prev
  if slotRemoved:
    oldRootNode.assignSlottableDescendants()
  #TODO transient registered observers
  if not suppressObservers:
    parent.queueTreeMutationRecord([], [node], oldPreviousSibling,
      oldNextSibling)
  #TODO children changed steps

type PreInsertExclude = enum
  pieNone, pieBefore, pieChildren

proc canInsertIntoDocument(parent: ParentNode; node, before: Node;
    t: NodeType; excl: PreInsertExclude): bool =
  var beforeSeen = false
  for child in parent.childList:
    if (before == nil or t == ntElement) and child of Element or
        t == ntDocumentType and child of DocumentType:
      if excl == pieNone or excl == pieBefore and child != before:
        return false # document would have two element/doctype children
    if beforeSeen and t == ntElement and child of DocumentType:
      return false # a doctype is following before
    if child == before:
      beforeSeen = true
  if before != nil:
    if t == ntDocumentType:
      return before.previousElementSiblingImpl == nil
    # if excl is before or children, then before must have been excluded,
    # so its type does not matter
    if excl == pieNone and before of DocumentType:
      return false
  return true

# Note: the ordering of the arguments in the standard is whack so this
# doesn't match that.  Also, in the spec, "before" is called "child".
proc checkPreInsertValidity(parent: ParentNode; node, before: Node;
    excl: PreInsertExclude): Result[ParentNode, cstring] =
  if node.isInclusiveAncestorHost(parent.asNode):
    return err("node is an ancestor of parent")
  if before != nil and not before.hasParent(parent):
    return err(nil)
  if not node.isValidChild():
    return err("node is not a valid child")
  if parent of Document:
    if (let node = node as DocumentFragment; node != nil):
      var elemSeen = false
      for child in node.asParentNode.childList:
        if child of Element:
          if elemSeen:
            return err("cannot insert two elements into document")
          if not parent.canInsertIntoDocument(node.asNode, before, ntElement,
              excl):
            return err("cannot insert fragment into document here")
          elemSeen = true
        if child of Text:
          return err("cannot insert text into document")
    elif (let node = node as Element; node != nil):
      if not parent.canInsertIntoDocument(node.asNode, before, ntElement,
          excl):
        return err("cannot insert element into document here")
    elif (let node = node as DocumentType; node != nil):
      if not parent.canInsertIntoDocument(node.asNode, before, ntDocumentType,
          excl):
        return err("cannot insert document type before an element node")
    elif node of Text:
      return err("cannot insert text into document")
    else: discard
  elif node of DocumentType:
    return err("document type can only be inserted into document")
  ok(parent)

# before may be nil
proc insertBefore(parent: ParentNode; ctx: JSContext; node, before: Node):
    Err[cstring] =
  let parent = ?parent.checkPreInsertValidity(node, before, pieNone)
  let referenceChild = if before == node:
    node.nextSibling
  else:
    before
  parent.insert(ctx, node, referenceChild)
  ok()

proc insertBeforeUndefined*(parent: ParentNode; ctx: JSContext; node: Node;
    before: NodeNil): JSValue =
  let res = parent.insertBefore(ctx, node, before.get)
  if res.isErr:
    return ctx.insertThrow(res.error)
  return JS_UNDEFINED

proc append*(parent: ParentNode; ctx: JSContext; node: Node) =
  parent.insert(ctx, node, Node(nil))

# Replace child with node.
# Note: the argument ordering here is the opposite of replaceChild.
proc replaceChildWith*(parent: ParentNode; ctx: JSContext; child, node: Node):
    Err[cstring] =
  let parent = ?parent.checkPreInsertValidity(node, child, pieBefore)
  let childNextSibling = child.nextSibling
  let childPreviousSibling = child.previousSibling
  let referenceChild = if childNextSibling == node:
    node.nextSibling
  else:
    childNextSibling
  parent.asNode.document.adopt(node)
  var removedIdx = -1
  if child.hasParent():
    removedIdx = 0
  var nodes: seq[Node] = @[]
  let fragment = node as DocumentFragment
  if fragment != nil:
    nodes = fragment.asParentNode.getChildList()
  child.remove(suppressObservers = true)
  parent.insert(ctx, node, referenceChild, suppressObservers = true)
  if fragment != nil:
    parent.queueTreeMutationRecord(nodes, [child], childPreviousSibling,
      referenceChild)
  else:
    parent.queueTreeMutationRecord([node], [child].toOpenArray(0, removedIdx),
      childPreviousSibling, referenceChild)
  ok()

proc replaceChildWithThrow*(parent: ParentNode; ctx: JSContext;
    child, node: Node): JSValue =
  let res = parent.replaceChildWith(ctx, child, node)
  if res.isErr:
    return ctx.insertThrow(res.error)
  return JS_UNDEFINED

proc replaceAll(parent: ParentNode; ctx: JSContext; node: Node) =
  let removedNodes = parent.getChildList()
  for child in removedNodes:
    child.remove(true)
  if node != nil:
    if (let fragment = node as DocumentFragment; fragment != nil):
      let nodes = fragment.asParentNode.getChildList()
      for it in nodes:
        parent.insert(ctx, it, Node(nil), suppressObservers = true)
      parent.queueTreeMutationRecord(nodes, removedNodes, Node(nil), Node(nil))
    else:
      parent.insert(ctx, node, Node(nil), suppressObservers = true)
      parent.queueTreeMutationRecord([node], removedNodes, Node(nil),
        Node(nil))
  elif removedNodes.len > 0:
    parent.queueTreeMutationRecord([], removedNodes, Node(nil), Node(nil))

proc replaceAll*(parent: ParentNode; ctx: JSContext; s: sink DOMString) =
  let text = if s.len > 0:
    parent.asNode.document.createTextNode(s)
  else:
    Text(nil)
  parent.replaceAll(ctx, text.asNode)

type ParentNodeInsertMagic = enum
  pnimPrepend, pnimAppend, pnimReplaceChildren

proc parentNodeInsert(parent: ParentNode; ctx: JSContext;
    m: ParentNodeInsertMagic; nodes: openArray[JSValueConst]): JSValue =
  # merged ParentNode insertion functions (for smaller code)
  let node = ?ctx.toNode(nodes, parent.asNode.document)
  case m
  of pnimPrepend:
    parent.insertBeforeUndefined(ctx, node, jsNull(parent.firstChild))
  of pnimAppend:
    parent.insertBeforeUndefined(ctx, node, jsNull(Node))
  of pnimReplaceChildren:
    let node = ?ctx.toNode(nodes, parent.asNode.document)
    let parent = parent.checkPreInsertValidity(node, Node(nil), pieChildren)
    if parent.isErr:
      return ctx.insertThrow(parent.error)
    parent.get.replaceAll(ctx, node)
    JS_UNDEFINED

proc childElementCountImpl(node: ParentNode): uint32 =
  let last = node.lastElementChild
  if last == nil:
    return 0
  return last.elIndex + 1

proc childTextContent*(node: ParentNode): Str =
  var buf: Str
  for child in node.childList:
    if (let child = child as Text; child != nil):
      buf &= child.data.asStr
  buf

proc getParamCollection(root: ParentNode; name: CollectionName;
    params: varargs[CAtom]): Collection =
  let document = root.asNode.document
  for collection in document.liveCollections(root.asNode):
    if collection.name == name:
      let collection = collection as Collection
      var matches = true
      for i, atom in params.mypairs:
        if atom != collection.atoms[uint32(i)]:
          matches = false
          break
      if matches:
        return collection
  Collection(nil)

proc getHTMLParamCollection(root: ParentNode; name: CollectionName;
    params: varargs[CAtom]): HTMLCollection =
  let collection = root.getParamCollection(name, params)
  if collection != nil:
    return collection as HTMLCollection
  let this = newHTMLCollection(root.asNode, name)
  if this != nil:
    if name == cnGetElementsByClassName:
      this.atoms = newDOMTokenArray(params[0].toStr(), addSelf = true)
    else:
      this.atoms = newDOMTokenArray(params)
  this

proc getElementsByTagNameImpl(root: ParentNode; tagName: CAtom):
    HTMLCollection =
  root.getHTMLParamCollection(cnGetElementsByTagName, tagName)

proc getElementsByTagNameNSImpl(root: ParentNode;
    namespaceURI, localName: CAtom): HTMLCollection =
  root.getHTMLParamCollection(cnGetElementsByTagNameNS, namespaceURI,
    localName)

proc getElementsByClassNameImpl(root: ParentNode; classNames: CAtom):
    HTMLCollection =
  root.getHTMLParamCollection(cnGetElementsByClassName, classNames)

proc insertNodeInternal(parent: ParentNode; node, before: Node;
    parentAsElement: Element) =
  if before == nil:
    let first = parent.firstChild
    if first != nil:
      let last = first.internalPrev
      last[].internalNext = node
      node.internalPrev = last
      first.internalPrev = node.toWeak()
    else:
      parent.setFirstChild(node)
      node.internalPrev = node.toWeak()
  else:
    node.internalNext = before
    let prev = move(before.internalPrev)
    if prev[].internalNext == before and prev[].hasParent():
      # prev is neither the last sibling, nor a shadow root
      prev[].internalNext = node
    node.internalPrev = prev
    before.internalPrev = node.toWeak()
    if before == parent.firstChild:
      parent.setFirstChild(node)
  node.internalParent = parent.toWeak()
  let nodeAsElement = node as Element
  if nodeAsElement != nil:
    if before != nil and parentAsElement != nil:
      parentAsElement.flags.incl(efChildElIndicesInvalid)
    elif (let prev = nodeAsElement.previousElementSibling; prev != nil):
      nodeAsElement.internalElIndex = prev.internalElIndex + 1
    else:
      nodeAsElement.internalElIndex = 0

proc insert1(parent: ParentNode; ctx: JSContext; node, before: Node;
    postConnectionNodes: var seq[Element]) =
  let parentDocument = parent.asNode.document
  parentDocument.adopt(node)
  let rootNode = parent.asNode.rootNode
  let parentAsElement = parent as Element
  parent.insertNodeInternal(node, before, parentAsElement)
  if parentAsElement != nil:
    let shadow = parentAsElement.shadowRoot
    if shadow != nil and shadow.slotAssignment == samNamed and
        (node of Element or node of Text):
      shadow.assignFirstSlot(node)
    if parentAsElement.tagType == ttSlot and rootNode of ShadowRoot:
      discard #TODO signal a slot change
    #TODO assign slottables for a tree with root
  if node.nextSibling == nil:
    node.internalNext = rootNode
  let rootDocumentLike = rootNode as RootNode
  var slotInserted = false
  for desc in node.descendantsShadowIncl:
    let last = desc.lastChildSlow
    if last != nil and last.internalNext == node:
      # update root (but only if it isn't a shadow root inside node)
      last.internalNext = rootNode
    if (let element = desc as Element; element != nil):
      slotInserted = slotInserted or element.tagType == ttSlot
      if element.asNode.rootNode == rootDocumentLike.asNode:
        # rootNode cannot be nil, so neither can rootDocumentLike here
        rootDocumentLike.addElementId(element)
      element.insertionSteps(ctx, postConnectionNodes)
      if element.custom == cesCustom:
        #TODO append parentDocument to element custom registry
        #TODO enqueue connectedCallback (custom elements)
        discard
      else:
        discard #TODO try to upgrade (custom elements)
    elif (let shadow = desc as ShadowRoot; shadow != nil):
      if parent.asNode.isConnected():
        let customElements = shadow.customElements
        if customElements != nil and customElements.scoped:
          customElements.addScopedDocument(parentDocument)
        let next = move(parentDocument.shadowHead)
        if next[] != nil:
          next[].prev = shadow.toWeak()
        shadow.next = next
        parentDocument.shadowHead = shadow.toWeak()
  if slotInserted:
    rootNode.assignSlottableDescendants()

# WARNING ditto
proc insert0(parent: ParentNode; ctx: JSContext; nodes: openArray[Node];
    before: Node; suppressObservers: bool) =
  if before != nil:
    #TODO live ranges
    discard
  if (let parent = parent as Element; parent != nil):
    parent.invalidate()
  let beforeBefore = parent.lastChildBefore(before)
  var postConnectionNodes: seq[Element] = @[]
  for node in nodes:
    parent.insert1(ctx, node, before, postConnectionNodes)
  #TODO children changed steps for parent
  if not suppressObservers:
    parent.queueTreeMutationRecord(nodes, [], beforeBefore, before)
  for element in postConnectionNodes:
    if (let element = element as HTMLScriptElement; element != nil):
      if element.asNode.isConnected and element.parserDocument == nil:
        element.prepare()

proc insert*(parent: ParentNode; ctx: JSContext; node, before: Node;
    suppressObservers = false) =
  if (let fragment = node as DocumentFragment; fragment != nil):
    let nodes = fragment.asParentNode.getChildList()
    if nodes.len > 0:
      for child in nodes:
        child.remove(suppressObservers = true)
      fragment.asParentNode.queueTreeMutationRecord(nodes, [], Node(nil),
        Node(nil))
      parent.insert0(ctx, nodes, before, suppressObservers)
  else:
    parent.insert0(ctx, [node], before, suppressObservers)

proc moveBefore(parent: ParentNode; ctx: JSContext; node, child: Node):
    Err[cstring] =
  # child may be nil
  if parent.asNode.rootNodeComposed != node.rootNodeComposed:
    return err("parent's root is not the same as node's root")
  if node.isInclusiveAncestorHost(parent.asNode):
    return err("node is an ancestor of parent")
  if child != nil and not child.hasParent(parent):
    return err("reference child is not an ancestor of parent")
  let nodeAsElement = node as Element
  if nodeAsElement == nil and not (node of CharacterData):
    return err("expected node to be an Element or CharacterData")
  if node of Text and parent of Document:
    return err("cannot move Text into Document")
  if parent of Document and nodeAsElement != nil and
      (parent.firstElementChild != nil or child of DocumentType or
      child != nil and child.nextSibling of DocumentType):
    return err("cannot insert element before document type")
  let document = parent.asNode.document
  let oldParent = node.parentNode
  let oldRootNode = oldParent.asNode.rootNode
  #TODO live range pre-remove steps
  let oldPreviousSibling = node.removeNodeInternal(oldParent, document,
    oldRootNode)
  let oldNextSibling = node.nextSibling
  #TODO transient registered observers
  #TODO live ranges
  let newPreviousSibling = if child != nil:
    child.previousSibling
  else:
    parent.lastChild
  let parentAsElement = parent as Element
  parent.insertNodeInternal(node, child, parentAsElement)
  let oldRootNodeLike = oldRootNode as RootNode
  let rootNode = parent.asNode.rootNode
  let rootNodeLike = rootNode as RootNode
  var slotRemoved = false
  for desc in node.descendantsShadowIncl:
    let last = desc.lastChildSlow
    if last != nil and last.internalNext == node:
      # update root (but only if it isn't a shadow root inside node)
      last.internalNext = rootNode
    let descAsElement = desc as Element
    if descAsElement != nil:
      if (let slot = desc as HTMLSlotElement; slot != nil):
        slotRemoved = true
        slot.assignSlottables(node as ShadowRoot)
      if oldRootNodeLike != nil:
        oldRootNodeLike.removeElementId(descAsElement)
      if rootNodeLike != nil:
        rootNodeLike.addElementId(descAsElement)
      descAsElement.movingSteps(descAsElement.asNode == node, oldRootNodeLike)
    #TODO connectedMoveCallback
  if slotRemoved:
    oldRootNode.assignSlottableDescendants()
  oldParent.queueTreeMutationRecord([], [node], oldPreviousSibling,
    oldNextSibling)
  parent.queueTreeMutationRecord([node], [], newPreviousSibling, child)
  ok()

proc moveBeforeImpl(parent: ParentNode; ctx: JSContext; node: Node;
    child: NodeNil): JSValue =
  let child = if Node(child) == node: node.nextSibling else: Node(child)
  let res = parent.moveBefore(ctx, node, child)
  if res.isErr:
    return ctx.insertThrow(res.error)
  return JS_UNDEFINED

proc parseSelectors(ctx: JSContext; ds: DOMString): SelectorList =
  var sels = parseSelectors(ds.asStr)
  if sels.len == 0:
    JS_ThrowDOMException(ctx, "SyntaxError", "invalid selector: %s",
      ds.asStr.toCStringConst())
  move(sels)

proc querySelector(node: ParentNode; ctx: JSContext; all: bool; q: DOMString):
    JSValue =
  let selectors = ctx.parseSelectors(q)
  if selectors.len == 0:
    return JS_EXCEPTION
  let nodes = if all: node.realm.newNodeList() else: NodeList(nil)
  if not all or nodes != nil:
    let scope = node as Element
    for element in node.elementDescendants:
      if element.matchesList(scope, selectors):
        if not all:
          return ctx.toJS(element)
        nodes.snapshot.add(element.asNode)
  if all:
    return ctx.toJSNew(nodes)
  return JS_NULL

jsClassPublicDef(ParentNode): # fake class
  jsextends NodeDef

# RootNode
proc tabHashFast(item: ElementIdMapItem): Hash =
  case item.t
  of eimtId: item.element[].id.hash()
  of eimtName: item.element[].name.hash()

proc tabIsEmpty(item: ElementIdMapItem): bool =
  item.element.fastEq(nil)

proc atom(item: ElementIdMapItem): uint32 =
  case item.t
  of eimtId: uint32(item.element[].id)
  of eimtName: uint32(item.element[].name)

proc tabKeyEq(item: ElementIdMapItem; id: CAtom): bool =
  item.atom == uint32(id)

proc tabKeyEq(a, b: ElementIdMapItem): bool =
  a.t == b.t and a.element == b.element

proc addElementId0(this: RootNode; item: sink ElementIdMapItem) =
  let mask = this.elementIdMap.len - 1
  var item = item
  let hcache = tabHashFast(item)
  var home = hcache and mask
  for i, it in this.elementIdMap.mtabPairs(hcache):
    if tabIsEmpty(it):
      it = item
      break
    # if either
    # * "it"'s id is closer to its home than element's id
    # * or if "it" has the same id as element, but element comes earlier
    # then swap out "it" for element.
    let ihash = tabHashFast(it)
    if tabSwap(home, ihash, i, mask) or
        it.atom == item.atom and item.element[].precedes(it.element[]):
      swap(it, item)
      home = ihash and mask

# elements whose name prop is cached in elementIdMap
# (note: it also includes a[name] for faster fragment matching)
const NamePropElements = {ttEmbed, ttForm, ttImg, ttObject, ttA}

proc addElementId(this: RootNode; t: ElementIdMapType; element: Element) =
  let oldLoad = this.elementIdMapLoad
  for it in this.elementIdMap.prepareTableAdd(oldLoad, init = 32):
    if not tabIsEmpty(it):
      this.addElementId0(it)
  inc this.elementIdMapLoad
  this.addElementId0(ElementIdMapItem(t: t, element: element.toWeak()))

proc addElementId(this: RootNode; element: Element) =
  if element.id != satUempty:
    this.addElementId(eimtId, element)
  if element.tagType in NamePropElements and
      element.name != satUempty and element.name != CAtomNull:
    this.addElementId(eimtName, element)

proc getElementById*(this: RootNode; id: CAtom): Element =
  if id != CAtomNull and id != satUempty:
    for it in this.elementIdMap.tabGetAll(id):
      if it.t == eimtId:
        return it.element[]
  Element(nil)

proc getElementById(this: RootNode; ctx: JSContext; val: JSValueConst):
    JSValue =
  let atom = ?JS_ValueToAtom(ctx, val)
  var id: CAtomRaw
  ?ctx.fromJSView(atom, id)
  ctx.toJS(this.getElementById(id.view()))

proc removeElementId(this: RootNode; t: ElementIdMapType; element: Element) =
  let item = ElementIdMapItem(t: t, element: element.toWeak())
  tabDelImpl(this.elementIdMap, this.elementIdMapLoad, item, tabHashFast(item))

proc removeElementId(this: RootNode; element: Element) =
  if element.id != satUempty:
    this.removeElementId(eimtId, element)
  if element.tagType in NamePropElements and
      element.name != satUempty and element.name != CAtomNull:
    this.removeElementId(eimtName, element)

proc tabKeyEq(item: SlotMapItem; node: Node): bool =
  # note: we depend on fastEq returning false for dead weak refs here
  item.node.fastEq(node)

proc tabIsEmpty(item: SlotMapItem): bool =
  # ditto
  item.node.fastEq(nil)

proc tabHashFast(item: SlotMapItem): int =
  item.hcache

proc unsetSlot(this: RootNode; node: Node) =
  tabDelImpl(this.slotMap, this.slotMapLoad, node, hash(node))

proc setSlot0(this: RootNode; item: SlotMapItem): bool =
  let mask = this.slotMap.len - 1
  var item = item
  let hcache = item.hcache
  var home = hcache and mask
  var deadNode: ptr NodeObj = nil
  while true:
    for i, it in this.slotMap.mtabPairs(home):
      if it.node[] == nil:
        if not it.node.fastEq(nil):
          # weak reference stuck in the table; clear & then redo
          # (this is horrible, but doing it in the finalizer is harder &
          # slower.)
          deadNode = it.node.unsafeGetPtr()
          break
        it = item
        break
      if it.hcache == item.hcache and it.node == item.node:
        # already in table
        it = item
        return false
      if tabSwap(home, it.hcache, i, mask): # displace
        swap(it, item)
    if deadNode == nil:
      break
    this.unsetSlot(cast[Node](deadNode))
    deadNode = nil
  true

proc setSlot(this: RootNode; node: Node; slot: HTMLSlotElement) =
  let item = SlotMapItem(
    hcache: hash(cast[pointer](node)),
    node: node.toWeak(),
    slot: slot.toWeak()
  )
  for it in this.slotMap.prepareTableAdd(this.slotMapLoad, init = 4):
    if it.node[] != nil:
      discard this.setSlot0(it)
  this.slotMapLoad += int(this.setSlot0(item))

proc getSlot(this: RootNode; node: Node): HTMLSlotElement =
  if this.slotMap.len <= 0:
    return HTMLSlotElement(nil)
  let hcache = hash(cast[pointer](node))
  for i, it in this.slotMap.tabPairs(hcache):
    if it.node[] == nil:
      break
    if it.node[] == node:
      return it.slot[]
  return HTMLSlotElement(nil)

jsClassPublicDef(RootNode): # fake class
  jsextends ParentNodeDef

  proc finalize(rt: JSRuntime; this: RootNode) {.jsfin.} =
    # note: only author sheets are cyclic
    var sheet = move(this.authorSheetsHead)
    while sheet != nil:
      let next = move(sheet.next)
      sheet.prev = nil
      sheet = next

# ElementAccessor
jsClassDef(ElementAccessor): # fake class
  discard

# Collection
template asCollection*[T: CollectionObj](x: JSRef[T]): Collection =
  Collection(x)

template asCollectionLike*[T: CollectionLikeObj](x: JSRef[T]): CollectionLike =
  CollectionLike(x)

proc classesMatch(this: Collection; element: Element): bool =
  let L = this.atoms.len
  for u in 1 ..< L:
    if not element.hasClass(this.atoms[u]):
      return false
  L > 1

proc populateCollection(this: Collection) =
  let root = this.root as ParentNode
  if root != nil:
    let name = this.name
    case name
    of cnStatic, cnNodeIterator, cnTreeWalker:
      discard
    of cnChildNodes:
      for child in root.childList:
        this.snapshot.add(child)
    of cnChildren:
      for child in root.childList:
        if child of Element:
          this.snapshot.add(child)
    of cnTBodies, cnSectionRows, cnCells:
      let tagType = if name == cnTBodies:
        ttTbody
      elif name == cnSectionRows:
        ttTr
      else: # cnCells
        ttTd
      for child in root.childList:
        if (let child = child as HTMLElement; child != nil):
          if child.tagType == tagType or
              name == cnCells and child.tagType == ttTh:
            this.snapshot.add(child.asNode)
    of cnTableRows:
      for tag in [ttThead, ttTbody, ttTfoot]:
        for child in root.childList:
          if (let element = child as HTMLElement; element != nil):
            if element.tagType == tag:
              for child in element.asParentNode.childList:
                if (let child = child as HTMLElement; child != nil):
                  if child.tagType == ttTr:
                    this.snapshot.add(child.asNode)
            elif tag == ttTbody and element.tagType == ttTr:
              this.snapshot.add(element.asNode)
    of cnForms, cnImages, cnLinks:
      for desc in root.descendants:
        if (let element = desc as HTMLElement; element != nil):
          let tagType = element.tagType
          let matches = case name
          of cnForms: tagType == ttForm
          of cnImages: tagType == ttImg
          of cnLinks:
            tagType in {ttA, ttArea} and element.asElement.attrb(satHref)
          else:
            false
          if matches:
            this.snapshot.add(element.asNode)
    of cnAll, cnGetElementsByClassName, cnGetElementsByName,
        cnGetElementsByTagName, cnGetElementsByTagNameNS:
      for element in root.elementDescendants:
        let matches = case name
        of cnAll:
          true
        of cnGetElementsByName:
          element.name == this.atoms[0]
        of cnGetElementsByTagName:
          this.atoms[0].toStr() == "*" or
            element.tagName.equalsIgnoreCase(this.atoms[0])
        of cnGetElementsByTagNameNS:
          let namespace = this.atoms[0]
          let localName = this.atoms[1]
          (namespace.toStr() == "*" or namespace == element.namespaceURI) and
            (localName.toStr() == "*" or localName == element.localName)
        of cnGetElementsByClassName:
          this.classesMatch(element)
        else:
          false
        if matches:
          this.snapshot.add(element.asNode)
    of cnWindowProps, cnDocumentProps:
      let root = root as RootNode
      if root != nil:
        let atom = this.atoms[0]
        for it in root.elementIdMap.tabGetAll(atom):
          if it.t == eimtId and name != cnDocumentProps or
              it.t == eimtName and it.element[].tagType != ttA:
            this.snapshot.add(it.element[].asNode)
    of cnFormControls, cnRadioNodeList, cnOptions, cnSelectedOptions:
      this.populateCollectionForm()

proc refreshCollection*(this: Collection) =
  if this.invalid:
    chaAssert this.document[] != nil
    this.snapshot.setLen(0)
    this.populateCollection()
    this.invalid = false

proc getLength*(this: Collection): uint32 =
  this.refreshCollection()
  uint32(min(uint64(this.snapshot.len), uint32.high))

proc findNode(this: Collection; node: Node): int =
  this.refreshCollection()
  this.snapshot.find(node)

proc attach*(collection: CollectionLike) =
  let document = collection.root.document
  document.addLiveCollection(collection)

proc newNodeList(realm: JSContext; nodes: varargs[Node]): NodeList =
  realm.jsNew NodeListObj(snapshot: @nodes)

proc newHTMLCollection(root: Node; name: CollectionName): HTMLCollection =
  let this = root.realm.jsNew HTMLCollectionObj(
    root: root,
    invalid: true,
    name: name
  )
  if this != nil:
    this.asCollectionLike.attach()
  this

proc newNodeList(root: Node; name: CollectionName): NodeList =
  # returns a live node list
  let realm = root.realm
  let this = realm.jsNew NodeListObj(root: root, invalid: true, name: name)
  if this != nil:
    this.asCollectionLike.attach()
  this

jsClassDef(CollectionLike): # fake class
  proc finalize(rt: JSRuntime; collection: CollectionLike) {.jsfin.} =
    let document {.cursor.} = collection.document[]
    if document != nil:
      # Note that document may point to a zombie object; in that case
      # the liveCollections seq is automatically cleared, and this won't
      # do anything.
      document.removeLiveCollection(collection)

jsClassDef(Collection): # fake class
  jsextends CollectionLikeDef

  proc mark(rt: JSRuntime; this: Collection; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for node in this.snapshot:
      rt.markObj(node, markFunc)

# CharacterData
jsClassDef(CharacterData):
  jsextends NodeDef

  jsget CharacterData, data

  proc setData(this: CharacterData; data: sink DOMStringEmpty) {.
      jsfset: "data".} =
    this.asNode.queueMutationRecord(mrtCharacterData, CAtomNull,
      CAtomNull, this.data.asStr.toStrNil(), [], [], Node(nil), Node(nil))
    this.data = DOMString(data)

  proc length(this: CharacterData): int {.jsfget.} =
    var n = 0
    for u in this.data.asStr.points:
      if u < 0x10000: # ucs-2
        n += 1
      else: # surrogate
        n += 2
    n

  proc previousElementSibling(this: CharacterData): Element {.jsfget.} =
    return this.asNode.previousElementSiblingImpl

  proc nextElementSibling(this: CharacterData): Element {.jsfget.} =
    return this.asNode.nextElementSiblingImpl

  proc childNodeFunc(ctx: JSContext; this: CharacterData;
      m: ChildNodeInsertMagic; nodes: varargs[JSValueConst]): JSValue
      {.jsmfunc("before", cnimBefore), jsmfunc("after", cnimAfter),
      jsmfunc("replaceWith", cnimReplaceWith),
      jsmfunc("remove", cnimRemove).} =
    this.asNode.childNodeFunc(ctx, m, nodes)

# Text
jsClassPublicDef(Text):
  jsextends CharacterDataDef

  proc newText(ctx: JSContext; data: sink DOMString = domStr("")): Text
      {.jsctor.} =
    let window = ctx.getGlobal()
    window.document.createTextNode(data)

  proc assignedSlot(this: Text): HTMLSlotElement {.jsfget.} =
    this.asNode.assignedSlot

# CDATASection
proc newCDATASection(document: Document; data: sink DOMString): CDATASection =
  let realm = document.realm
  realm.jsNew CDATASectionObj(internalNext: document.asNode, data: data)

jsClassDef(CDATASection):
  jsextends TextDef

# ProcessingInstruction
proc newProcessingInstruction(document: Document; target, data: DOMString):
    ProcessingInstruction =
  document.realm.jsNew ProcessingInstructionObj(
    internalNext: document.asNode,
    target: target,
    data: data
  )

jsClassDef(ProcessingInstruction):
  jsextends CharacterDataDef

  jsget ProcessingInstruction, target

# Comment
jsClassDef(Comment):
  jsextends CharacterDataDef

  proc newComment(ctx: JSContext; data: sink DOMString = domStr("")): Comment
      {.jsctor.} =
    let window = ctx.getWindow()
    window.document.createComment(data)

# DocumentFragment
template asDocumentFragment[T: DocumentFragmentObj](x: JSRef[T]):
    DocumentFragment =
  DocumentFragment(x)

proc getDocument*(ctx: JSContext): Document =
  return ctx.getWindow().document

jsClassDef(DocumentFragment):
  jsextends RootNodeDef

  proc newDocumentFragment(ctx: JSContext): DocumentFragment {.jsctor.} =
    let window = ctx.getGlobal()
    window.document.createDocumentFragment()

  proc firstElementChild(this: DocumentFragment): Element {.jsfget.} =
    return this.asParentNode.firstElementChild

  proc lastElementChild(this: DocumentFragment): Element {.jsfget.} =
    return this.asParentNode.lastElementChild

  proc childElementCount(this: DocumentFragment): uint32 {.jsfget.} =
    return this.asParentNode.childElementCountImpl

  proc querySelector(ctx: JSContext; this: DocumentFragment; all: bool;
      q: DOMString): JSValue {.jsmfunc("querySelector", false),
      jsmfunc("querySelectorAll", true).} =
    this.asParentNode.querySelector(ctx, all, q)

  proc parentNodeInsert(ctx: JSContext; this: DocumentFragment;
      m: ParentNodeInsertMagic; nodes: varargs[JSValueConst]): JSValue
      {.jsmfunc("prepend", pnimPrepend), jsmfunc("append", pnimAppend),
      jsmfunc("replaceChildren", pnimReplaceChildren).} =
    this.asParentNode.parentNodeInsert(ctx, m, nodes)

  proc moveBefore(ctx: JSContext; this: DocumentFragment;
      node: Node; child: NodeNil): JSValue {.jsfunc.} =
    this.asParentNode.moveBeforeImpl(ctx, node, child)

  proc children(this: DocumentFragment): HTMLCollection {.jsnfget.} =
    this.asParentNode.getHTMLCollection(cnChildren)

  proc getElementById(ctx: JSContext; this: DocumentFragment;
      val: JSValueConst): JSValue {.jsfunc.} =
    this.asRootNode.getElementById(ctx, val)

# Document
template asDocument[T: DocumentObj](x: JSRef[T]): Document =
  Document(x)

proc newDocument*(ctx: JSContext; url: URL; origin: Origin): Document =
  ctx.jsNew DocumentObj(
    url: url,
    fallbackBaseURL: url,
    contentType: satApplicationXml,
    origin: origin,
    charset: csUtf8
  )

proc newDocumentType*(document: Document; name, publicId, systemId: sink Str):
    DocumentType =
  document.realm.jsNew DocumentTypeObj(
    internalNext: document.asNode,
    name: name,
    publicId: publicId,
    systemId: systemId
  )

proc isxml(document: Document): bool =
  return document.contentType != satTextHtml

proc globalCustomElements(document: Document): CustomElementRegistry =
  if document.customElements != nil and not document.customElements.scoped:
    return document.customElements
  CustomElementRegistry(nil)

proc addLiveCollection0(document: Document;
    collection: ptr CollectionLikeObj) =
  let mask = document.liveCollections.len - 1
  var home = collection.hcache and mask
  var collection = collection
  let hcache = collection.hcache
  for i, it in document.liveCollections.mtabPairs(hcache):
    if it == nil:
      it = collection
      break
    if tabSwap(home, it.hcache, i, mask):
      swap(it, collection)

proc addLiveCollection(document: Document; collection: CollectionLike) =
  let oldLoad = document.liveCollectionsLoad
  for it in document.liveCollections.prepareTableAdd(oldLoad, init = 32):
    if it != nil:
      document.addLiveCollection0(it)
  inc document.liveCollectionsLoad
  collection.hcache = hash(cast[pointer](collection.root))
  collection.document = document.toWeak()
  document.addLiveCollection0(addr collection[])

proc removeLiveCollection(document: Document; collection: CollectionLike) =
  tabDelImpl(document.liveCollections, document.liveCollectionsLoad,
    addr collection[], collection.hcache)

proc getLiveCollections(document: Document; node: Node): seq[CollectionLike] =
  # Returns all live collections rooted at `node'.
  var res: seq[CollectionLike] = @[]
  for collection in document.liveCollections(node):
    if collection.root == node:
      res.add(collection)
  move(res)

proc adopt(document: Document; node: Node) =
  let oldDocument = node.document
  node.remove()
  if oldDocument != document:
    # node is detached from the tree, so its internalNext is guaranteed to
    # be oldDocument; we want to override that.
    node.internalNext = document.asNode
    if (let node = node as ParentNode; node != nil):
      # The node document is already set, so we must update collections
      # before doing anything that might be observable.
      # (In principle we could do this without the seq but it seems like
      # a pain.)
      let collections = oldDocument.getLiveCollections(node.asNode)
      for collection in collections:
        oldDocument.removeLiveCollection(collection)
        document.addLiveCollection(collection)
      let quirks = document.quirksMode
      for desc in node.asNode.descendantsShadowIncl:
        if (let root = desc as ShadowRoot; root != nil):
          if root.customElements == nil and not root.unsetCustomElements or
              root.customElements != nil and not root.customElements.scoped:
            root.customElements = document.globalCustomElements
        elif (let element = desc as Element; element != nil):
          if quirks == qmQuirks:
            element.flags.incl(efQuirks)
          else:
            element.flags.excl(efQuirks)
          let map = element.getCachedAttributes()
          if map != nil:
            for it in map.attrlist:
              it.internalNext = document.asNode
          #TODO custom element registry, img relevant mutations, adoptedCallback
          if (let templ = element as HTMLTemplateElement; templ != nil):
            document.adopt(templ.content.asNode)
        if (let slot = oldDocument.asRootNode.getSlot(desc); slot != nil):
          # move manual slot assingment to new document
          oldDocument.asRootNode.unsetSlot(desc)
          document.asRootNode.setSlot(desc, slot)

proc getCookieWindow(ctx: JSContext; document: Document): Opt[Window] =
  let window = document.window
  if window == nil or document.url.schemeType notin {stHttp, stHttps}:
    return ok(Window(nil))
  if document.origin.t == otOpaque:
    JS_ThrowDOMException(ctx, "SecurityError",
      "sandboxed iframe cannot access cookies")
    return err()
  ok(window)

proc setFocus*(document: Document; element: Element) =
  if document.focus != nil:
    document.focus.invalidate(dtFocus)
  document.internalFocus = element
  if element != nil:
    element.invalidate(dtFocus)

proc findAutoFocus*(document: Document): Element =
  for child in document.asParentNode.elementDescendants:
    if child.attrb(satAutofocus):
      return child
  Element(nil)

proc target*(document: Document): Element =
  return document.internalTarget

proc setTarget*(document: Document; element: Element) =
  if document.target != nil:
    document.target.invalidate(dtTarget)
  document.internalTarget = element
  if element != nil:
    element.invalidate(dtTarget)

proc scriptingEnabled*(document: Document): bool =
  if document.window == nil:
    return false
  return document.window.settings.scripting != smFalse

proc getElementsById*(document: Document; id: CAtom; name: CollectionName):
    JSRootRef =
  # for WindowProperties & Document properties
  var first = Element(nil)
  if id != satUempty and document.elementIdMap.len > 0:
    for it in document.elementIdMap.tabGetAll(id):
      let element {.cursor.} = it.element[]
      if name == cnDocumentProps and it.t == eimtId and
          (element.tagType != ttImg or element.name == satUempty or
            element.name == CAtomNull):
        continue
      if first != nil:
        let collection = newHTMLCollection(document.asNode, name)
        if collection != nil:
          collection.atoms = newDOMTokenArray(id)
        return collection.asRootRef
      first = element
  first.asRootRef

proc baseURL*(document: Document): URL =
  if document.internalBaseURL == nil:
    for base in document.asParentNode.elementDescendants(ttBase):
      let u = base.asElement.findAttr(satHref)
      if u != uint32.high:
        let realm = document.realm
        let href = base.attrs[u].value
        let url = parseURL0(href, realm, document.fallbackBaseURL,
          document.charset)
        if url != nil and url.schemeType notin {stData, stJavascript}:
          #TODO CSP
          document.internalBaseURL = url
        break
    if document.internalBaseURL == nil:
      document.internalBaseURL = document.fallbackBaseURL
  return document.internalBaseURL

proc parseURL0*(document: Document; s: Str): URL =
  return parseURL0(s, document.realm, document.baseURL, document.charset)

proc parseURL0Document(document: EventTarget; s: Str): URL {.
    exportc: "cha_$1".} =
  (document as Document).parseURL0(s)

proc invalidateCollections(document: Document) =
  for collection in document.liveCollections:
    if collection != nil and collection.name > cnTreeWalker:
      collection.invalid = true

proc invalidateCollections*(document: Document; name: CollectionName;
    name2 = cnStatic) =
  chaDebugAssert name > cnTreeWalker and
    (name2 == cnStatic or name2 > cnTreeWalker)
  for collection in document.liveCollections:
    if collection != nil and
        (collection.name == name or collection.name == name2):
      collection.invalid = true

proc invalidateCollectionsRemove(document: Document; node: Node) =
  # node will be removed
  for collection in document.liveCollections:
    if collection != nil:
      if collection.name == cnNodeIterator:
        chaDebugAssert cast[CollectionLike](collection) of NodeIterator
        cast[NodeIterator](collection).adjustForRemoval(node)
      elif collection.name > cnTreeWalker:
        collection.invalid = true

proc isValidCustomElementName(atom: CAtom): bool =
  const Disallowed = [
    satAnnotationXml, satColorDashProfile, satFontDashFace,
    satFontDashFaceDashSrc, satFontDashFaceDashUri, satFontDashFaceDashFormat,
    satFontDashFaceDashName, satMissingDashGlyph
  ]
  if atom.toStaticAtom() in Disallowed:
    return false
  let s = atom.toStr()
  if s.len <= 0 or s[0] notin AsciiLowerAlpha:
    return false
  var dash = false
  for c in s:
    if c in AsciiUpperAlpha:
      return false
    dash = dash or c == '-'
  dash

proc validateElementName(ctx: JSContext; s: openArray[char]): Opt[void] =
  if s.len > 0:
    let c = s[0]
    if c in AsciiAlpha:
      if AsciiWhitespace + {'\0', '/', '>'} notin s:
        return ok()
    elif c notin AsciiDigit + {'-', '.'}:
      if Ascii - AsciiAlphaNumeric - {'-', '.', ':', '_'} notin s:
        return ok()
  JS_ThrowDOMException(ctx, "InvalidCharacterError", "invalid tag local name")
  err()

proc validateAttrName(ctx: JSContext; name: openArray[char]): Opt[void] =
  const AttrDisallowed = AsciiWhitespace + {'\0', '/', '=', '>'}
  if name.len > 0 and AttrDisallowed notin name:
    return ok()
  JS_ThrowDOMException(ctx, "InvalidCharacterError", "invalid attribute name")
  return err()

type NameValidator = enum
  nvAttribute, nvElement

# localName must be set to the qualified name before the call
proc validateAndExtract(ctx: JSContext; namespace, localName: var CAtom;
    t: NameValidator): Opt[void] =
  if namespace == satUempty:
    namespace = CAtomNull
  var prefix = CAtomNull
  let i = localName.find(':')
  if i >= 0:
    prefix = localName.substr(0, i - 1)
    localName = localName.substr(i + 1)
    if prefix == satUempty or AsciiWhitespace + {'\0', '/', '>'} in prefix:
      JS_ThrowDOMException(ctx, "InvalidCharacterError", "invalid prefix")
      return err()
  case t
  of nvAttribute: ?ctx.validateAttrName(localName.toStr().toOpenArray())
  of nvElement: ?ctx.validateElementName(localName.toStr().toOpenArray())
  let sns = namespace.toStaticAtom()
  let isXmlns = prefix == satXmlns or
    prefix == CAtomNull and localName == satXmlns
  if namespace == CAtomNull and prefix != CAtomNull or
      prefix == satXml and sns != satNamespaceXML or
      isXmlns != (sns == satNamespaceXMLNS):
    JS_ThrowDOMException(ctx, "NamespaceError", "unexpected namespace")
    return err()
  ok()

proc getReflectElement(ctx: JSContext; this: JSValueConst; magic: cint):
    ptr HTMLElementObj =
  let magic = uint16(magic)
  let class = JSClassID(uint32(magic shr 9) + uint32(getClassID(HTMLElement)))
  var p: pointer
  if ctx.fromJS(this, class, p).isErr:
    return nil
  return cast[ptr HTMLElementObj](p)

proc getEventTarget(element: HTMLElement; name: StaticAtom): EventTarget =
  if element.tagType in {ttBody, ttFrameset} and name in WindowEvents:
    let window = element.asNode.document.window
    if window == nil:
      return EventTarget(nil)
    return window.asEventTarget
  element.asEventTarget

proc reflectEvent(document: Document; target: EventTarget;
    name, eventType: StaticAtom; value: Str) =
  let ctx = document.realm
  let fun = trace(ctx.newFunction(["event"], value))
  chaAssert ctx != nil
  if JS_IsException(fun.vc):
    ctx.getGlobal().logException(document.baseURL)
  else:
    let res = trace(ctx.eventReflectSetImpl(target, fun.vc, eventType))
    if JS_IsException(res):
      ctx.getGlobal().logException(document.baseURL)

proc applyUASheet*(document: Document) =
  const ua = str(staticRead"res/ua.css")
  let sheet = parseStylesheet(ua, str(""), URL(nil), document.window.settings,
    coUserAgent, CAtomNull)
  chaDebugAssert sheet.s.importList.len == 0
  document.uaSheetsHead = sheet
  let root = document.asParentNode.firstElementChild
  if root != nil:
    root.invalidate()

proc applyQuirksSheet*(document: Document) =
  if document.window == nil:
    return
  const quirks = str(staticRead"res/quirk.css")
  let sheet = parseStylesheet(quirks, str(""), URL(nil),
    document.window.settings, coUserAgent, CAtomNull)
  chaDebugAssert sheet.s.importList.len == 0
  document.uaSheetsHead.next = sheet
  let root = document.asParentNode.firstElementChild
  if root != nil:
    root.invalidate()

proc applyUserSheets*(document: Document; user: openArray[Str]) =
  var tail: CSSStylesheet
  for s in user:
    let sheet = parseStylesheet(s, str(""), URL(nil), document.window.settings,
      coUser, CAtomNull)
    sheet.s.importList = @[]
    if tail != nil:
      tail.next = sheet
    else:
      document.userSheetsHead = sheet
    tail = sheet
  let root = document.asParentNode.firstElementChild
  if root != nil:
    root.invalidate()

proc getRuleMap*(document: Document; root: RootNode; window: Window):
    lent CSSRuleMap =
  if root.ruleMap == nil:
    let map = newCSSRuleMap(document.quirksMode == qmQuirks)
    var sheet = document.uaSheetsHead
    while sheet != nil:
      map.add(sheet)
      sheet = sheet.next
    sheet = document.userSheetsHead
    while sheet != nil:
      map.add(sheet)
      sheet = sheet.next
    sheet = root.authorSheetsHead
    while sheet != nil:
      if not sheet.disabled and sheet.applies:
        map.add(sheet)
      sheet = sheet.next
    root.ruleMap = map
  root.ruleMap

proc findAnchor*(document: Document; id: Str): Element =
  if id.len > 0:
    let id = id.toAtom()
    for it in document.elementIdMap.tabGetAll(id):
      if it.t == eimtId or it.t == eimtName and it.element[].tagType == ttA:
        return it.element[]
  return Element(nil)

proc findMetaRefresh*(document: Document): HTMLElement =
  for child in document.asParentNode.elementDescendants(ttMeta):
    if child.asElement.attr(satHttpEquiv).equalsIgnoreCase("refresh"):
      return child
  return HTMLElement(nil)

proc checkRegistryScope(ctx: JSContext; document: Document;
    registry: CustomElementRegistry): Opt[void] =
  if not registry.scoped and registry != document.customElements:
    JS_ThrowDOMException(ctx, "NotSupportedError",
      "wrong custom element registry scope")
    return err()
  ok()

proc findFirst*(document: Document; tagType: TagType): HTMLElement =
  for element in document.asParentNode.elementDescendants(tagType):
    return element as HTMLElement
  HTMLElement(nil)

proc getStyleSets*(document: Document): seq[Str] =
  var map = StrMap()
  var titles: seq[Str] = @[]
  var sheet = document.authorSheetsHead
  while sheet != nil:
    if sheet.title != "" and not map.hasKeyOrPut(StrMapItem(s: sheet.title)):
      titles.add(sheet.title)
    sheet = sheet.next
  if titles.len == 0:
    titles.add(str(""))
  # current title
  titles.add(document.sheetTitle)
  titles.add(document.defaultSheetTitle)
  titles

proc setStyleSet*(document: Document; window: Window; s: Str) =
  if document.sheetTitle != s:
    document.sheetTitle = s
    document.ruleMap = nil
    let html = document.asParentNode.firstElementChild
    if html != nil:
      html.invalidate()

proc updateSheetTitle(document: Document; element: Element) =
  if document.defaultSheetTitle == "":
    let title = element.attr(satTitle)
    document.defaultSheetTitle = title
    if document.sheetTitle == "":
      document.sheetTitle = title

jsClassPublicDef(Document):
  jsextends RootNodeDef

  jsget Document, charset, "charset", "characterSet", "inputEncoding"
  jsget Document, readyState
  jsget Document, contentType
  jsget Document, window, "defaultView"
  jsget Document, currentScript

  proc newDocument(ctx: JSContext): Document {.jsctor.} =
    let global = ctx.getWindow()
    let url = parseURL0("about:blank", ctx)
    if url == nil:
      return Document(nil)
    ctx.newDocument(url, global.document.origin)

  proc getImplementation(ctx: JSContext; document: Document): JSValue
      {.jsfget: "implementation".} =
    if document.implementation == nil:
      document.implementation = ?ctx.newDOMImplementation(document)
    return document.implementation.toJSValue()

  proc firstElementChild(this: Document): Element {.jsfget,
      jsfget: "documentElement".} =
    return this.asParentNode.firstElementChild

  proc lastElementChild(this: Document): Element {.jsfget.} =
    return this.asParentNode.lastElementChild

  proc adoptNode(ctx: JSContext; document: Document; node: Node): JSValue
      {.jsfunc.} =
    if node of Document:
      return JS_ThrowDOMException(ctx, "NotSupportedError",
        "document nodes cannot be adopted")
    if node of ShadowRoot:
      return JS_ThrowDOMException(ctx, "HierarchyRequestError",
        "shadow root nodes cannot be adopted")
    document.adopt(node)
    return ctx.toJS(node)

  proc importNode(ctx: JSContext; document: Document; node: Node;
      options = JS_UNDEFINED.vc): Opt[Node] {.jsfunc.} =
    if node of Document or node of ShadowRoot:
      JS_ThrowDOMException(ctx, "NotSupportedError",
        "node cannot be adopted")
      return err()
    var deep = false
    var registry = document.customElements
    if JS_IsBool(options):
      ?ctx.fromJS(options, deep)
    else:
      var selfOnly: bool
      discard ?ctx.fromJSGetProp(options, "selfOnly", selfOnly)
      deep = not selfOnly
      discard ?ctx.fromJSGetProp(options, "customElementRegistry", registry)
      ?ctx.checkRegistryScope(document, registry)
    node.cloneNodeImpl(ctx, document, deep, ParentNode(nil), registry)

  proc compatMode(document: Document): Str {.jsfget.} =
    if document.quirksMode == qmQuirks:
      return str("BackCompat")
    return str("CSS1Compat")

  proc getHTMLCollection(ctx: JSContext; document: Document;
      name: CollectionName): JSValue {.jsmfget("links", cnLinks),
      jsmfget("images", cnImages), jsmfget("forms", cnForms),
      jsmfget("children", cnChildren).} =
    ctx.toJSNew(document.asParentNode.getHTMLCollection(name))

  proc getURL(document: Document): Str {.jsfget: "URL",
      jsfget: "documentURI".} =
    document.url.toStr()

  proc cookie(ctx: JSContext; document: Document): JSValue {.jsfget.} =
    let window = ?ctx.getCookieWindow(document)
    if window == nil:
      return ctx.toJS("")
    let request = ctx.newRequest(str("x-cha-cookie:get-all"), internal = true)
    if request == nil:
      return JS_EXCEPTION
    let response = window.loader.doRequest(request)
    if response.stream == nil:
      return JS_ThrowInternalError(ctx, "internal error in cookie getter")
    window.loader.resume(response)
    let cookie = response.stream.readAll()
    return ctx.toJS(cookie)

  proc setCookie(ctx: JSContext; document: Document; cookie: Str): Opt[void]
      {.jsfset: "cookie".} =
    let window = ?ctx.getCookieWindow(document)
    if window == nil:
      return ok()
    let headers = ctx.newHeaders(hgRequest, @{
      byteStr("Set-Cookie"): cookie.asByteString
    })
    if headers == nil:
      return err()
    let request = ctx.newRequest(str("x-cha-cookie:set"), hmPost, headers,
      credentials = cmOmit, internal = true)
    if request == nil:
      return err()
    let response = window.loader.doRequest(request)
    window.loader.close(response)
    ok()

  proc focus*(document: Document): Element {.jsfget: "activeElement".} =
    return document.internalFocus

  proc hasFocus(document: Document): bool {.jsfunc.} =
    document.internalFocus != nil

  proc queryCommandSupported(document: Document): bool {.jsfunc.} =
    return false

  proc createCDATASection(ctx: JSContext; document: Document; data: DOMString):
      JSValue {.jsfunc.} =
    if not document.isxml:
      return JS_ThrowDOMException(ctx, "NotSupportedError",
        "CDATA sections are not supported in HTML")
    if "]]>" in data.toOpenArray():
      return JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "CDATA sections may not contain the string ]]>")
    return ctx.toJSNew(newCDATASection(document, data))

  proc createComment*(document: Document; data: sink DOMString): Comment
      {.jsnfunc.} =
    document.realm.jsNew CommentObj(internalNext: document.asNode, data: data)

  proc createProcessingInstruction(ctx: JSContext; document: Document;
      target, data: DOMString): JSValue {.jsfunc.} =
    if not target.toOpenArray().matchNameProduction() or
        "?>" in data.toOpenArray():
      return JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "invalid data for processing instruction")
    ctx.toJSNew(newProcessingInstruction(document, target, data))

  proc createEvent(document: Document; atom: CAtom): JSValue {.jsfunc.} =
    let ctx = document.realm
    let event = case atom.toStaticAtomLower()
    of satMessageevent:
      ctx.newMessageEvent(satUempty.view()).asEvent
    of satCustomevent:
      ctx.newCustomEvent(satUempty.view()).asEvent
    of satEvent, satEvents, satHtmlevents, satSvgevents:
      ctx.newEvent(satUempty, EventTarget(nil), bubbles = false,
        cancelable = false)
    of satUievent, satUievents:
      ctx.newUIEvent(satUempty.view()).asEvent
    of satMouseevent, satMouseevents:
      ctx.newMouseEvent(satUempty.view()).asEvent
    else:
      return JS_ThrowDOMException(ctx, "NotSupportedError", "event not supported")
    event.flags.excl(efInitialized)
    ctx.toJSNew(event)

  proc location(ctx: JSContext; document: Document): JSValue {.jsuffget.} =
    if document.window == nil:
      return JS_NULL
    ctx.getProperty(ctx.getOpaque().global, jstLocation).toJSValue()

  proc setLocation(ctx: JSContext; document: Document; s: Str): JSValue
      {.jsfset: "location".} =
    let obj = ?trace(ctx.location(document))
    let res = JS_SetProperty(ctx, obj.vc, ctx.getAtom(jstHref), ctx.toJS(s))
    if res < 0:
      return JS_EXCEPTION
    return JS_UNDEFINED

  proc head(document: Document): HTMLHeadElement {.jsfget.} =
    let html = document.asParentNode.firstElementChild
    if html != nil:
      for element in html.asParentNode.elementList:
        let head = element as HTMLHeadElement
        if head != nil:
          return head
    HTMLHeadElement(nil)

  proc body(document: Document): HTMLElement {.jsfget.} =
    let html = document.asParentNode.firstElementChild
    if html != nil:
      for element in html.asParentNode.elementList:
        if element.tagType in {ttBody, ttFrameset}:
          return element as HTMLElement
    HTMLElement(nil)

  # https://html.spec.whatwg.org/multipage/obsolete.html#Document-partial
  proc getBodyColorAttr(document: Document; magic: StaticAtom): Str {.
      jsmfget("bgColor", satBgcolor), jsmfget("fgColor", satText),
      jsmfget("linkColor", satLink), jsmfget("vlinkColor", satVlink),
      jsmfget("alinkColor", satAlink).} =
    let body = document.body.asElement
    if body != nil:
      return body.attr(magic)
    return str("")

  proc setBodyColorAttr(ctx: JSContext; document: Document; magic: StaticAtom;
      s: sink DOMStringEmpty) {.jsmfset("bgColor", satBgcolor),
      jsmfset("fgColor", satText), jsmfset("linkColor", satLink),
      jsmfset("vlinkColor", satVlink), jsmfset("alinkColor", satAlink).} =
    let body = document.body.asElement
    if body != nil:
      body.setAttr(ctx, magic, DOMString(s))

  proc title*(document: Document): Str {.jsfget.} =
    let root = document.asParentNode.firstElementChild
    let title = if root != nil and root.tagType(satNamespaceSVG) == ttSvg:
      root.asParentNode.findFirstChildOf(satTitle, satNamespaceSVG)
    else:
      document.findFirst(ttTitle).asElement
    if title != nil:
      return title.asParentNode.childTextContent.stripAndCollapse()
    return str("")

  proc setTitle(ctx: JSContext; document: Document; ds: DOMString) {.
      jsfset: "title".} =
    let root = document.asParentNode.firstElementChild
    var title = if root != nil and root.tagType(satNamespaceSVG) == ttSvg:
      root.asParentNode.findFirstChildOf(satTitle, satNamespaceSVG)
    elif root != nil and root.namespaceURI == satNamespaceHTML:
      document.findFirst(ttTitle).asElement
    else:
      return
    if title == nil:
      let namespace = root.namespaceURI.toStaticAtom()
      let head = if namespace == satNamespaceSVG:
        root
      else:
        document.head.asElement
      if head != nil:
        title = document.newElement(satTitle.view(), namespace)
        if title != nil:
          var before = Node(nil)
          if head == root:
            before = root.asParentNode.firstChild
          head.asParentNode.insert(ctx, title.asNode, before)
    if title != nil:
      title.asParentNode.replaceAll(ctx, ds)

  proc getElementById(ctx: JSContext; document: Document; val: JSValueConst):
      JSValue {.jsfunc.} =
    document.asRootNode.getElementById(ctx, val)

  proc getElementsByName(document: Document; name: CAtom): NodeList
      {.jsnfunc.} =
    let collection = document.asParentNode.getParamCollection(
      cnGetElementsByName, name)
    if collection != nil:
      return collection as NodeList
    let this = newNodeList(document.asNode, cnGetElementsByName)
    if this != nil:
      this.atoms = newDOMTokenArray(name)
    this

  proc getElementsByTagName(document: Document; tagName: CAtom):
      HTMLCollection {.jsnfunc.} =
    document.asParentNode.getElementsByTagNameImpl(tagName)

  proc getElementsByTagNameNS(document: Document; namespaceURI: CAtomNullable;
      localName: CAtom): HTMLCollection {.jsnfunc.} =
    document.asParentNode.getElementsByTagNameNSImpl(CAtom(namespaceURI),
      localName)

  proc getElementsByClassName(document: Document; classNames: CAtom):
      HTMLCollection {.jsnfunc.} =
    document.asParentNode.getElementsByClassNameImpl(classNames)

  proc querySelector(ctx: JSContext; this: Document; all: bool; q: DOMString):
      JSValue {.jsmfunc("querySelector", false),
      jsmfunc("querySelectorAll", true).} =
    this.asParentNode.querySelector(ctx, all, q)

  #TODO options/custom elements
  proc createElement(document: Document; localName: DOMString): JSValue
      {.jsfunc.} =
    let ctx = document.realm
    ?ctx.validateElementName(localName.toOpenArray())
    let localName = if not document.isxml:
      localName.toAtomLower()
    else:
      localName.toAtom()
    let namespace = if not document.isxml or
        document.contentType == satApplicationXmlHtml:
      satNamespaceHTML
    else:
      satUempty
    ctx.toJSNew(document.newElement(localName, namespace))

  proc createElementNS(ctx: JSContext; document: Document;
      namespace: CAtomNullable; qualifiedName: CAtom): Opt[Element]
      {.jsnfunc.} =
    var namespace = CAtom(namespace)
    var localName = qualifiedName
    ?ctx.validateAndExtract(namespace, localName, nvElement)
    #TODO custom elements (is)
    ok(document.newElement(localName, namespace, qualifiedName))

  proc createDocumentFragment(document: Document): DocumentFragment
      {.jsnfunc.} =
    document.realm.jsNew DocumentFragmentObj(internalNext: document.asNode)

  proc createTextNode*(document: Document; data: sink DOMString): Text {.
      jsnfunc.} =
    document.realm.jsNew TextObj(internalNext: document.asNode, data: data)

  proc parentNodeInsert(ctx: JSContext; this: Document;
      m: ParentNodeInsertMagic; nodes: varargs[JSValueConst]): JSValue
      {.jsmfunc("prepend", pnimPrepend), jsmfunc("append", pnimAppend),
      jsmfunc("replaceChildren", pnimReplaceChildren).} =
    this.asParentNode.parentNodeInsert(ctx, m, nodes)

  proc moveBefore(ctx: JSContext; this: Document; node: Node; child: NodeNil):
      JSValue {.jsfunc.} =
    this.asParentNode.moveBeforeImpl(ctx, node, child)

  # https://html.spec.whatwg.org/multipage/dynamic-markup-insertion.html#document-write-steps
  proc write(ctx: JSContext; document: Document; nl: bool;
      args: varargs[JSValueConst]): JSValue {.jsmfunc("write", false),
      jsmfunc("writeln", true).} =
    var text = initGrowbuf()
    for arg in args:
      # Note: this diverges from behavior in other browsers, but I'm not
      # convinced that modifying the parser to adjust for this edge case is
      # worth the trouble.
      var s: Str
      ?ctx.fromJS(arg, s)
      text &= s
    if nl:
      text &= '\n'
    if document.isxml:
      return JS_ThrowDOMException(ctx, "InvalidStateError",
        "document.write not supported in XML documents")
    if document.throwOnDynamicMarkupInsertion > 0:
      return JS_ThrowDOMException(ctx, "InvalidStateError",
        "throw-on-dynamic-markup-insertion counter > 0")
    if document.activeParserWasAborted:
      return JS_UNDEFINED
    if document.parser == nil:
      #TODO document.open
      return JS_UNDEFINED
    let buffer = document.writeBuffersTop
    if buffer == nil:
      return JS_UNDEFINED #TODO (probably covered by open above)
    buffer.data &= text
    if document.parserBlockingScript == nil:
      parseDocumentWriteChunk(document.parser)
    return JS_UNDEFINED

  proc childElementCount(this: Document): uint32 {.jsfget.} =
    return this.asParentNode.childElementCountImpl

  proc doctype(document: Document): DocumentType {.jsfget.} =
    document.asParentNode.firstChild as DocumentType

  proc scrollingElement(document: Document): Element {.jsfget.} =
    let window = document.window
    if document.quirksMode == qmQuirks and window != nil and
        window.settings.scripting == smApp:
      let body = document.body.asElement
      if body != nil:
        body.ensureStyle()
        window.ensureLayout(body)
        if body.box == nil:
          return body
        const NoScroll = {OverflowVisible, OverflowClip}
        const NoScroll2 = NoScroll + {OverflowHidden}
        let parent = body.asNode.parentElement
        parent.ensureStyle()
        if (parent.computed{"overflow-x"} in NoScroll2 or
            body.computed{"overflow-x"} in NoScroll) and
            (parent.computed{"overflow-y"} in NoScroll2 or
            body.computed{"overflow-y"} in NoScroll):
          return body
    document.asParentNode.firstElementChild

  proc names(ctx: JSContext; document: Document): JSPropertyEnumList
      {.jspropnames.} =
    var list = newJSPropertyEnumList(ctx, 0)
    for it in document.elementIdMap:
      if not tabIsEmpty(it):
        let element {.cursor.} = it.element[]
        case it.t
        of eimtId:
          if element.tagType == ttImg and
              element.name != CAtomNull and element.name != satUempty:
            list.incl(element.id.toStr())
        of eimtName:
          if element.tagType != ttA:
            list.incl(element.name.toStr())
    return list

  proc getter(ctx: JSContext; document: Document; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var id: CAtomRaw
    ?ctx.fromJSView(atom, id)
    if id != CAtomNull:
      let element = document.getElementsById(id.view(), cnDocumentProps)
      if element != nil:
        return ctx.toJS(element)
    return JS_UNINITIALIZED

  proc all(document: Document): JSValue {.jsfget.} =
    let realm = document.realm
    var collection = document.asNode.getLiveCollection(cnAll) as
      HTMLAllCollection
    if collection == nil:
      collection = realm.jsNew HTMLAllCollectionObj(
        root: document.asNode,
        invalid: true,
        name: cnAll
      )
      let val = realm.toJSNew(collection)
      if JS_IsException(val.vc):
        return JS_EXCEPTION
      collection.asCollectionLike.attach()
      JS_SetIsHTMLDDA(realm, val.vc)
      return val
    return realm.toJS(collection)

  proc fullscreen(document: Document): bool {.
      jsfget, jsfget: "fullscreenEnabled".} =
    false

  # "lenient setter"
  proc setFullscreen(document: Document; b: bool) {.
      jsfset: "fullscreen", jsfset: "fullscreenEnabled".} =
    discard

  proc fullscreenElement(document: Document): JSValue {.jsfget.} =
    return JS_NULL

  proc exitFullscreen(ctx: JSContext; document: Document): JSValue {.jsfunc.} =
    JS_ThrowTypeError(ctx, "fullscreen is not supported")
    let res = ?ctx.newRejectedPromise()
    return res.toJSValue()

  proc referrer(ctx: JSContext; document: Document): JSValue {.jsfget.} =
    if document.window != nil:
      return ctx.toJS(document.window.referrer)
    return ctx.toJS("")

  proc createNodeIterator(document: Document; root: Node;
      whatToShow = 0xFFFFFFFF'u32; filter = JSObjectNil(nil)): NodeIterator
      {.jsnfunc.} =
    let this = document.realm.jsNew NodeIteratorObj(
      root: root,
      currentNode: root,
      iterNode: root,
      whatToShow: whatToShow,
      before: true,
      filter: filter,
      name: cnNodeIterator
    )
    if this != nil:
      this.asCollectionLike.attach()
    this

  proc createTreeWalker(document: Document; root: Node;
      whatToShow = 0xFFFFFFFF'u32; filter = JSObjectNil(nil)): NodeIteratorLike
      {.jsnfunc.} =
    document.realm.jsNewOf(NodeIteratorLikeObj(
      root: root,
      currentNode: root,
      whatToShow: whatToShow,
      filter: filter,
      name: cnTreeWalker
    ), TreeWalkerDef.id)

# XMLDocument
jsClassDef(XMLDocument):
  jsextends DocumentDef

# DOMImplementation
jsClassRaw(DOMImplementationDef, "DOMImplementation"):
  # A JSObject holding a strong reference to the Document it originates
  # from.
  proc newDOMImplementation(ctx: JSContext; document: Document): JSObjectErr =
    let this = ?ctx.newObjectFromCtor(JS_UNDEFINED.vc, classDef.id)
    JS_SetOpaque(this.value, JS_DupForeignObject(ctx, cast[pointer](document)))
    JSObjectErr(this)

  proc finalizeDOMImpl(rt: JSRuntime; this: pointer) {.jsfin.} =
    JS_FreeForeignObjectRT(rt, this)

  proc markDOMImpl(rt: JSRuntime; this: pointer; markFunc: JS_MarkFunc)
      {.jsmark.} =
    JS_MarkForeignObject(rt, this, markFunc)

  proc createDocument(implementation: DOMImplementation;
      namespace: CAtomNullable; qualifiedName: DOMStringEmpty;
      doctype = jsNull(DocumentType)): JSValue {.jsfunc.} =
    let realm = Document(implementation).realm
    let url = parseURL0("about:blank", realm)
    if url == nil:
      return JS_ThrowOutOfMemory(realm)
    let document = realm.jsNew XMLDocumentObj(
      url: url,
      fallbackBaseURL: url,
      contentType: satApplicationXml,
      charset: csUtf8
    )
    if document == nil:
      return JS_EXCEPTION
    let qualifiedName = DOMString(qualifiedName).asStr.toAtom()
    let element = if qualifiedName != satUempty:
      ?realm.createElementNS(document.asDocument, namespace, qualifiedName)
    else:
      Element(nil)
    if doctype != nil:
      document.asParentNode.append(realm, doctype.get.asNode)
    if element != nil:
      document.asParentNode.append(realm, element.asNode)
    document.origin = Document(implementation).origin
    case CAtom(namespace).toStaticAtom()
    of satNamespaceHTML: document.contentType = satApplicationXmlHtml
    of satNamespaceSVG: document.contentType = satImageSvgXml
    else: discard
    realm.toJS(document)

  proc createHTMLDocument(ctx: JSContext; implementation: DOMImplementation;
      title = JS_UNDEFINED.vc): JSValue {.jsfunc.} =
    let doc = newDocument(ctx)
    if doc == nil:
      return JS_EXCEPTION
    doc.contentType = satTextHtml
    let doctype = doc.newDocumentType(str("html"), str(""), str(""))
    let html = doc.newHTMLElement(ttHtml)
    let head = doc.newHTMLElement(ttHead)
    let body = doc.newHTMLElement(ttBody)
    if doctype == nil or html == nil or head == nil or body == nil:
      return JS_EXCEPTION
    doc.asParentNode.append(ctx, doctype.asNode)
    doc.asParentNode.append(ctx, html.asNode)
    html.asParentNode.append(ctx, head.asNode)
    if not JS_IsUndefined(title):
      var ds: DOMString
      ?ctx.fromJS(title, ds)
      let titleElement = doc.newHTMLElement(ttTitle)
      let text = doc.createTextNode(ds)
      if titleElement == nil or text == nil:
        return JS_EXCEPTION
      titleElement.asParentNode.append(ctx, text.asNode)
      head.asParentNode.append(ctx, titleElement.asNode)
    html.asParentNode.append(ctx, body.asNode)
    doc.origin = Document(implementation).origin
    ctx.toJS(doc)

  proc createDocumentType(ctx: JSContext; implementation: DOMImplementation;
      qualifiedName, publicId, systemId: sink DOMString): JSValue {.jsfunc.} =
    if AsciiWhitespace + {'\0', '>'} in qualifiedName.toOpenArray():
      return JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "invalid character in qualified name")
    let document = Document(implementation)
    let doctype = document.newDocumentType(qualifiedName.asStr, publicId.asStr,
      systemId.asStr)
    ctx.toJS(doctype)

  proc hasFeature(implementation: DOMImplementation): bool {.jsfunc.} =
    return true

# DocumentType
jsClassDef(DocumentType):
  jsextends NodeDef

  jsget DocumentType, name
  jsget DocumentType, publicId
  jsget DocumentType, systemId

  proc childNodeFunc(ctx: JSContext; this: DocumentType;
      m: ChildNodeInsertMagic; nodes: varargs[JSValueConst]): JSValue
      {.jsmfunc("before", cnimBefore), jsmfunc("after", cnimAfter),
      jsmfunc("replaceWith", cnimReplaceWith),
      jsmfunc("remove", cnimRemove).} =
    this.asNode.childNodeFunc(ctx, m, nodes)

# NodeIterator
jsClassDef(NodeIteratorLike): # fake class
  jsextends CollectionLikeDef

proc filter(ctx: JSContext; this: NodeIteratorLike; node: Node): Opt[uint32] =
  if this.active:
    JS_ThrowDOMException(ctx, "InvalidStateError", "nested filter call")
    return err()
  let n = 1u32 shl (uint32(node.nodeType) - 1)
  if (this.whatToShow and n) == 0:
    return ok(uint32(nfrSkip))
  if this.filter == nil:
    return ok(uint32(nfrAccept))
  let node = ?trace(ctx.toJS(node))
  this.active = true
  let val = trace(ctx.callUserObject(JSObject(this.filter), jstAcceptNode,
    JS_UNDEFINED.vc, node.vc))
  if JS_IsException(val.vc):
    this.active = false
    return err()
  var res: uint32
  let status = ctx.fromJS(val.vc, res)
  this.active = false
  if status == fjErr:
    return err()
  ok(res)

template asNodeIteratorLike*[T: NodeIteratorLikeObj](x: JSRef[T]):
    NodeIteratorLike =
  NodeIteratorLike(x)

proc adjustForRemovalImpl(iter: NodeIterator; node: Node;
    referenceNode: var Node; before: var bool) =
  if not node.contains(iter.root) and node.contains(referenceNode):
    if before:
      let next = node.nextDescendant(iter.root, skip = true)
      if next != nil:
        referenceNode = next
        return
      before = false
    referenceNode = node.previousDescendant(iter.root)

proc adjustForRemoval(iter: NodeIterator; node: Node) =
  iter.adjustForRemovalImpl(node, iter.currentNode, iter.before)
  if iter.iterNode != nil:
    iter.adjustForRemovalImpl(node, iter.iterNode, iter.iterBefore)

jsClassDef(NodeIterator):
  jsextends NodeIteratorLikeDef

  jsget NodeIterator, currentNode, "referenceNode"
  jsget NodeIterator, before, "pointerBeforeReferenceNode"
  jsget NodeIterator, root
  jsget NodeIterator, whatToShow
  jsget NodeIterator, filter

  proc traverse(ctx: JSContext; this: NodeIterator; next: bool): Opt[Node] {.
      jsmfunc("previousNode", false), jsmfunc("nextNode", true).} =
    var resultNode = Node(nil)
    this.iterNode = this.currentNode
    this.iterBefore = this.before
    while true:
      if this.iterBefore == next:
        this.iterBefore = not next
      else:
        this.iterNode = if next:
          this.iterNode.nextDescendant(this.root)
        else:
          this.iterNode.previousDescendant(this.root)
        if this.iterNode == nil:
          return ok(Node(nil))
      resultNode = this.iterNode
      let res = ctx.filter(this.asNodeIteratorLike, resultNode)
      if res.isErr:
        this.iterNode = Node(nil)
        return err()
      if res.get == uint32(nfrAccept):
        break
    this.currentNode = move(this.iterNode)
    this.before = this.iterBefore
    ok(move(resultNode))

  proc detach(this: NodeIterator) {.jsfunc.} =
    discard

# TreeWalker
jsClassRawForward(TreeWalkerDef, "TreeWalker"):
  jsextends NodeIteratorLikeDef

  jsget NodeIteratorLike, root
  jsget NodeIteratorLike, whatToShow
  jsget NodeIteratorLike, filter
  jsgetset NodeIteratorLike, currentNode

  proc parentNode(ctx: JSContext; this: NodeIteratorLike): Opt[Node] {.
      jsfunc.} =
    var node = this.currentNode
    while node != nil and node != this.root:
      node = node.parentNode.asNode
      if node != nil and ?ctx.filter(this, node) == uint32(nfrAccept):
        this.currentNode = node
        return ok(node)
    ok(Node(nil))

  proc traverse(ctx: JSContext; this: NodeIteratorLike; last: bool): Opt[Node]
      {.jsmfunc("firstChild", false), jsmfunc("lastChild", true).} =
    let currentNode = this.currentNode
    var node = if last:
      currentNode.lastChildSlow
    else:
      currentNode.firstChildSlow
    while node != nil:
      let res = ?ctx.filter(this, node)
      if res == uint32(nfrAccept):
        this.currentNode = node
        return ok(node)
      if res == uint32(nfrSkip):
        let child = if last: node.lastChildSlow else: node.firstChildSlow
        if child != nil:
          node = child
          continue
      while node != nil:
        let sibling = if last: node.previousSibling else: node.nextSibling
        if sibling != nil:
          node = sibling
          break
        let parent = node.parentNode.asNode
        if parent == this.root or parent == currentNode:
          node = Node(nil)
        else:
          node = parent
    ok(Node(nil))

  proc traverseSibling(ctx: JSContext; this: NodeIteratorLike; next: bool):
      Opt[Node] {.jsmfunc("previousSibling", false),
      jsmfunc("nextSibling", true).} =
    var node = this.currentNode
    if node != this.root:
      while true:
        var sibling = if next: node.nextSibling else: node.previousSibling
        while sibling != nil:
          node = sibling
          let res = ?ctx.filter(this, node)
          if res == uint32(nfrAccept):
            this.currentNode = node
            return ok(node)
          sibling = if next: node.firstChildSlow else: node.lastChildSlow
          if res == uint32(nfrReject) or sibling == nil:
            sibling = if next: node.nextSibling else: node.previousSibling
        node = node.parentNode.asNode
        if node == this.root or node == nil or
            ?ctx.filter(this, node) == uint32(nfrAccept):
          return ok(Node(nil))
    ok(Node(nil))

  proc nextNode(ctx: JSContext; this: NodeIteratorLike): Opt[Node] {.jsfunc.} =
    var node = this.currentNode.nextDescendant(this.root)
    while node != nil:
      let res = ?ctx.filter(this, node)
      if res == uint32(nfrAccept):
        this.currentNode = node
        return ok(node)
      let skip = res == uint32(nfrReject)
      node = node.nextDescendant(this.root, skip)
    ok(Node(nil))

  proc previousNode(ctx: JSContext; this: NodeIteratorLike): Opt[Node]
      {.jsfunc.} =
    var node = this.currentNode
    while node != this.root:
      while (let sibling = node.previousSibling; sibling != nil):
        node = sibling
        var res = ?ctx.filter(this, node)
        while res != uint32(nfrReject):
          let last = node.lastChildSlow
          if last == nil:
            break
          res = ?ctx.filter(this, last)
          node = last
        if res == uint32(nfrAccept):
          this.currentNode = node
          return ok(node)
      if node == this.root or not node.hasParent():
        return ok(Node(nil))
      node = node.parentNode.asNode
      if ?ctx.filter(this, node) == uint32(nfrAccept):
        this.currentNode = node
        return ok(node)
    ok(Node(nil))

# DOMTokenList
proc update(this: DOMTokenList; ctx: JSContext; value: sink Str) =
  let element = this.element[]
  if element != nil:
    if value != "" or element.findAttr(this.name) != uint32.high:
      element.setAttr(ctx, this.name, value.asDOMString)
  else:
    # element deallocated, but we still have to keep the DOMTokenList updated
    this.toks = newDOMTokenArray(value)

proc validateDOMTokens(ctx: JSContext; toks: varargs[CAtom]): Opt[void] =
  for tok in toks:
    if tok == satUempty:
      JS_ThrowDOMException(ctx, "SyntaxError", "got an empty string")
      return err()
    if AsciiWhitespace in tok:
      JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "got a string containing whitespace")
      return err()
  ok()

proc remove(this: DOMTokenList; ctx: JSContext; toks: varargs[CAtom]) =
  var buf = initGrowbuf()
  for tok in this.toks:
    if tok in toks:
      continue
    if buf.len > 0:
      buf &= ' '
    buf &= tok
  this.update(ctx, buf.toStr())

proc add(this: DOMTokenList; ctx: JSContext; toks: varargs[CAtom]) =
  var buf = initGrowbuf()
  for tok in this.toks:
    if buf.len > 0:
      buf &= ' '
    buf &= tok
  for tok in toks:
    if tok notin this.toks:
      if buf.len > 0:
        buf &= ' '
      buf &= tok
  this.update(ctx, buf.toStr())

jsClassDef(DOMTokenList):
  jsextends ElementAccessorDef

  classDef.iterable = jitValue

  proc length(this: DOMTokenList): uint32 {.jsfget.} =
    return this.toks.len

  proc item(ctx: JSContext; this: DOMTokenList; u: uint32): JSValue
      {.jsfunc.} =
    if u < this.toks.len:
      return ctx.toJS(this.toks[u])
    return JS_NULL

  proc contains(this: DOMTokenList; s: CAtom): bool {.jsfunc.} =
    return s in this.toks

  proc toStr(this: DOMTokenList): Str {.jsfunc: "toString", jsfget: "value".} =
    var s = initGrowbuf()
    for i, tok in this.toks:
      if i != 0:
        s &= ' '
      s &= tok
    s.toStr()

  proc add(ctx: JSContext; this: DOMTokenList; argv: varargs[JSValueConst]):
      Opt[void] {.jsfunc.} =
    var toks: seq[CAtom]
    ?ctx.fromJS(argv, toks)
    ?ctx.validateDOMTokens(toks)
    this.add(ctx, toks)
    ok()

  proc remove(ctx: JSContext; this: DOMTokenList; argv: varargs[JSValueConst]):
      Opt[void] {.jsfunc.} =
    var toks: seq[CAtom]
    ?ctx.fromJS(argv, toks)
    ?ctx.validateDOMTokens(toks)
    this.remove(ctx, toks)
    ok()

  proc toggle(ctx: JSContext; this: DOMTokenList; token: CAtom;
      force = obNone): Opt[bool] {.jsfunc.} =
    ?ctx.validateDOMTokens(token)
    if this.contains(token):
      if force in {obNone, obFalse}:
        this.remove(ctx, token)
        return ok(false)
      return ok(true)
    if force in {obNone, obTrue}:
      this.add(ctx, token)
      return ok(true)
    ok(false)

  proc replace(ctx: JSContext; this: DOMTokenList; token, newToken: CAtom):
      Opt[bool] {.jsfunc.} =
    ?ctx.validateDOMTokens(token, newToken)
    if not this.contains(token):
      return ok(false)
    var buf = initGrowbuf()
    for tok in this.toks:
      if buf.len > 0:
        buf &= ' '
      if tok == token:
        buf &= newToken.toStr()
      else:
        buf &= tok.toStr()
    this.update(ctx, buf.toStr())
    return ok(true)

  proc supports(ctx: JSContext; this: DOMTokenList; token: DOMString): JSValue
      {.jsfunc.} =
    case this.name
    of satRel:
      const SupportedTokens = [satAlternate, satStylesheet]
      let lower = token.asStr.toLowerAscii()
      return ctx.toJS(lower.toStaticAtom() in SupportedTokens)
    else:
      return JS_ThrowTypeError(ctx,
        "no supported tokens defined for attribute")

  proc names(ctx: JSContext; this: DOMTokenList): JSPropertyEnumList
      {.jspropnames.} =
    newJSPropertyEnumListIndices(ctx, uint32(this.toks.len))

  proc getter(ctx: JSContext; this: DOMTokenList; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    case ctx.fromIdx(atom, u)
    of fiIdx: ctx.item(this, u).uninitIfNull()
    of fiStr: JS_UNINITIALIZED

# DOMStringMap
proc toDataStr(name: DOMString): CAtom =
  initStrM("data-", name.asStr.camelToKebabCase()).toAtom()

jsClassDef(DOMStringMap):
  jsextends ElementAccessorDef

  proc delete(ctx: JSContext; map: DOMStringMap; name: DOMString): bool {.
      jsfunc.} =
    let name = name.toDataStr()
    let u = map.target.asElement.findAttrQName(name)
    if u != uint32.high:
      map.target.asElement.delAttr(ctx, u)
    return u != uint32.high

  proc getter(ctx: JSContext; map: DOMStringMap; name: DOMString): JSValue
      {.jsgetownpropall.} =
    let name = name.toDataStr()
    let u = map.target.asElement.findAttrQName(name)
    if u != uint32.high:
      return ctx.toJS(map.target.attrs[u].value)
    return JS_UNINITIALIZED

  proc setter(ctx: JSContext; map: DOMStringMap; name, value: DOMString):
      Opt[void] {.jssetprop.} =
    var washy = false
    for c in name.toOpenArray():
      if not washy or c notin AsciiLowerAlpha:
        washy = c == '-'
        continue
      JS_ThrowDOMException(ctx, "InvalidCharacterError",
        "lower case after hyphen is not allowed in dataset")
      return err()
    let name = name.toDataStr()
    ?ctx.validateAttrName(name.toStr().toOpenArray())
    map.target.asElement.setAttr(ctx, name, value)
    ok()

  proc names(ctx: JSContext; map: DOMStringMap): JSPropertyEnumList
      {.jspropnames.} =
    var list = newJSPropertyEnumList(ctx, uint32(map.target.attrs.len))
    for attr in map.target.attrs:
      let k = attr.name.toStr()
      if k.startsWith("data-") and AsciiUpperAlpha notin k:
        list.incl(k.substr("data-".len).kebabToCamelCase())
    return list

# NodeList
jsClassPublicDef(NodeList):
  jsextends CollectionDef

  classDef.iterable = jitValue

  proc length(this: NodeList): uint32 {.jsfget.} =
    return this.asCollection.getLength()

  proc item(this: NodeList; u: uint32): Node {.jsfunc.} =
    if u < this.length:
      return this.snapshot[u]
    Node(nil)

  proc getter(ctx: JSContext; this: NodeList; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    case ctx.fromIdx(atom, u)
    of fiIdx: ctx.toJS(this.item(u)).uninitIfNull()
    of fiStr: JS_UNINITIALIZED

  proc names(ctx: JSContext; this: NodeList): JSPropertyEnumList
      {.jspropnames.} =
    newJSPropertyEnumListIndices(ctx, this.asCollection.getLength())

# HTMLCollection
template asHTMLCollection*[T: HTMLCollectionObj](x: JSRef[T]): HTMLCollection =
  HTMLCollection(x)

jsClassPublicDef(HTMLCollection):
  jsextends CollectionDef

  classDef.iterable = jitIndexed

  proc length(this: HTMLCollection): uint32 {.jsfget.} =
    return this.asCollection.getLength()

  proc item*(this: HTMLCollection; u: uint32): Element {.jsfunc.} =
    if u < this.length:
      return this.snapshot[int(u)] as Element
    Element(nil)

  proc namedItem*(this: HTMLCollection; atom: CAtom): Element {.jsfunc.} =
    if atom != satUempty:
      this.asCollection.refreshCollection()
      for it in this.snapshot:
        let it = it as Element
        if it.id == atom or
            it.namespaceURI == satNamespaceHTML and it.name == atom:
          return it
    Element(nil)

  proc getter*(ctx: JSContext; this: HTMLCollection; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    var s: CAtom
    case ctx.fromIdx(atom, u, s)
    of fiIdx: ctx.toJS(this.item(u)).uninitIfNull()
    of fiStr: ctx.toJS(this.namedItem(s)).uninitIfNull()
    of fiErr: JS_EXCEPTION

  proc names*(ctx: JSContext; this: HTMLCollection): JSPropertyEnumList
      {.jspropnames.} =
    var list = newJSPropertyEnumListIndices(ctx, this.asCollection.getLength())
    for node in this.snapshot:
      let element = node as Element
      if element.id != satUempty:
        list.incl(element.id.toStr())
      if element.namespaceURI == satNamespaceHTML and
          element.name != CAtomNull and element.name != satUempty:
        list.incl(element.name.toStr())
    return list

# HTMLAllCollection
jsClassDef(HTMLAllCollection):
  jsextends CollectionDef

  proc length(this: HTMLAllCollection): uint32 {.jsfget.} =
    this.asCollection.getLength()

  proc item(this: HTMLAllCollection; u: uint32): Element {.jsfunc.} =
    if u < this.length:
      return this.snapshot[u] as Element
    Element(nil)

  proc getter(ctx: JSContext; this: HTMLAllCollection; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    case ctx.fromIdx(atom, u)
    of fiIdx: ctx.toJS(this.item(u)).uninitIfNull()
    of fiStr: JS_UNINITIALIZED

  proc names(ctx: JSContext; this: HTMLAllCollection): JSPropertyEnumList
      {.jspropnames.} =
    newJSPropertyEnumListIndices(ctx, this.asCollection.getLength())

# Attr
proc newAttr(element: Element; dataIdx: uint32): Attr =
  element.realm.jsNew AttrObj(
    internalNext: element.asNode.document.asNode,
    dataIdx: dataIdx,
    internalOwnerElement: element,
  )

proc newAttr(document: Document; data: AttrData): Attr =
  let dummy = document.realm.jsNew AttrDummyElementObj(
    internalNext: document.asNode,
    attrs: newAttrDataList(data)
  )
  if dummy == nil:
    return Attr(nil)
  newAttr(dummy.asElement, 0)

proc data(attr: Attr): lent AttrData =
  if attr.internalOwnerElement == nil:
    # ran out of memory during attribute removal
    let hack {.global.} = AttrData()
    return hack
  attr.internalOwnerElement.attrs[attr.dataIdx]

proc localName(attr: Attr): CAtom =
  let name = attr.data.name
  if attr.data.namespace != CAtomNull:
    let i = name.find(':')
    if i >= 0:
      return name.substr(i + 1, name.len - 1)
  return name

jsClassDef(Attr):
  jsextends NodeDef

  proc name(attr: Attr): lent CAtom {.jsfget.} =
    return attr.data.name

  proc namespaceURI(attr: Attr): lent CAtom {.jsfget.} =
    return attr.data.namespace

  proc prefix(ctx: JSContext; attr: Attr): JSValue {.jsfget.} =
    if attr.namespaceURI != CAtomNull:
      let name = attr.name
      let i = name.find(':')
      if i >= 0:
        return ctx.toJS(name.toStr().toOpenArray(0, i - 1))
    return JS_NULL

  proc localName(ctx: JSContext; attr: Attr): JSValue {.jsfget.} =
    let name = attr.name
    if attr.namespaceURI != CAtomNull:
      let i = name.find(':')
      if i >= 0:
        return ctx.toJS(name.toStr().toOpenArray(i + 1, name.len - 1))
    return ctx.toJS(name)

  proc value(attr: Attr): lent Str {.jsfget.} =
    return attr.data.value

  proc setValue(ctx: JSContext; attr: Attr; ds: DOMString) {.
      jsfset: "value".} =
    if attr.internalOwnerElement != nil:
      attr.internalOwnerElement.setAttr(ctx, attr.data.name, ds)

  proc ownerElement(attr: Attr): Element {.jsfget.} =
    if attr.internalOwnerElement of AttrDummyElement:
      return Element(nil)
    return attr.internalOwnerElement

  proc specified(attr: Attr): bool {.jsfget.} =
    true

# NamedNodeMap
proc findAttr(map: NamedNodeMap; dataIdx: uint32): int =
  for i, attr in map.attrlist.mypairs:
    if attr.dataIdx == dataIdx:
      return i
  return -1

proc getAttr(map: NamedNodeMap; dataIdx: uint32): Attr =
  let i = map.findAttr(dataIdx)
  if i >= 0:
    return map.attrlist[i]
  let attr = map.element.newAttr(dataIdx)
  if attr != nil:
    map.attrlist.add(attr)
  return attr

jsClassDef(NamedNodeMap):
  jsextends ElementAccessorDef

  proc mark(rt: JSRuntime; map: NamedNodeMap; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for attr in map.attrlist:
      rt.markObj(attr, markFunc)

  proc getNamedItem(map: NamedNodeMap; qualifiedName: CAtom): Attr {.jsfunc.} =
    let u = map.element.findAttrQName(qualifiedName)
    if u != uint32.high:
      return map.getAttr(u)
    return Attr(nil)

  proc getNamedItemNS(map: NamedNodeMap; namespace: CAtomNullable;
      localName: CAtom): Attr {.jsfunc.} =
    let u = map.element.findAttrNS(CAtom(namespace), localName)
    if u != uint32.high:
      return map.getAttr(u)
    return Attr(nil)

  proc setNamedItem(ctx: JSContext; map: NamedNodeMap; attr: Attr): JSValue
      {.jsfunc, jsfunc: "setNamedItemNS".} =
    if not (attr.internalOwnerElement of AttrDummyElement):
      return JS_ThrowDOMException(ctx, "InUseAttributeError",
        "attribute already in use")
    let localName = attr.localName
    let u = map.element.findAttrNS(attr.namespaceURI, localName)
    let oldAttr = if u != uint32.high: map.getAttr(u) else: Attr(nil)
    if oldAttr != attr:
      ?map.element.setAttrNS(ctx, CAtomNullable(attr.namespaceURI), attr.name,
        attr.value.asDOMString)
    ctx.toJS(oldAttr)

  proc removeNamedItem(ctx: JSContext; map: NamedNodeMap;
      qualifiedName: CAtom): JSValue {.jsfunc.} =
    let attr = map.getNamedItem(qualifiedName)
    if attr == nil:
      return JS_ThrowDOMException(ctx, "NotFoundError",
        "attribute not found in element")
    map.element.delAttr(ctx, attr.dataIdx)
    return ctx.toJS(attr)

  proc removeNamedItemNS(ctx: JSContext; map: NamedNodeMap;
      namespace: CAtomNullable; localName: CAtom): JSValue {.jsfunc.} =
    let attr = map.getNamedItemNS(namespace, localName)
    if attr == nil:
      return JS_ThrowDOMException(ctx, "NotFoundError",
        "attribute not found in element")
    map.element.delAttr(ctx, attr.dataIdx)
    return ctx.toJS(attr)

  proc length(map: NamedNodeMap): uint32 {.jsfget.} =
    return map.element.attrs.len

  proc item(map: NamedNodeMap; u: uint32): Attr {.jsfunc.} =
    if u < map.element.attrs.len:
      return map.getAttr(u)
    return Attr(nil)

  proc getter(ctx: JSContext; this: NamedNodeMap; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    var s: CAtom
    case ctx.fromIdx(atom, u, s)
    of fiIdx: ctx.toJS(this.item(u)).uninitIfNull()
    of fiStr: ctx.toJS(this.getNamedItem(s)).uninitIfNull()
    of fiErr: JS_EXCEPTION

  proc names(ctx: JSContext; map: NamedNodeMap): JSPropertyEnumList
      {.jspropnames.} =
    let len = map.element.attrs.len
    var list = newJSPropertyEnumListIndices(ctx, len)
    let element = map.element
    let ishtml = element.namespaceURI == satNamespaceHTML and
      not element.asNode.document.isxml
    for attr in element.attrs:
      let name = attr.name
      if ishtml and AsciiUpperAlpha in name:
        continue
      list.incl(name.toStr())
    return list

# Element
proc hash(element: Element): Hash =
  hash(cast[pointer](element))

proc isFirstVisualNode*(element: Element): bool =
  let parent = element.asNode.parentNode
  if parent != nil and element.elIndex == 0:
    for child in parent.childList:
      if child == element:
        return true
      if (let text = child as Text; text != nil):
        if not text.data.toOpenArray().onlyWhitespace():
          break
  return false

proc isLastVisualNode*(element: Element): bool =
  let parent = element.asNode.parentNode
  if parent != nil:
    for child in parent.rchildList:
      if child == element:
        return true
      if child of Element:
        break
      if (let text = child as Text; text != nil):
        if not text.data.toOpenArray().onlyWhitespace():
          break
  return false

proc isVisuallyEmpty*(element: Element): bool =
  for child in element.asParentNode.childList:
    if child of Element:
      return false
    if (let text = child as Text; text != nil):
      if not text.data.toOpenArray().onlyWhitespace():
        return false
  true

proc tagTypeNoNS*(element: Element): TagType =
  return element.localName.toTagType()

proc tagType*(element: Element; namespace = satNamespaceHTML): TagType =
  if element.namespaceURI != namespace:
    return ttUnknown
  return element.tagTypeNoNS

proc normalizeAttrQName(element: Element; qualifiedName: CAtom):
    CAtom =
  if element.namespaceURI == satNamespaceHTML and
      not element.asNode.document.isxml:
    return qualifiedName.toLowerAscii()
  return qualifiedName

proc findAttr*(element: Element; localName: CAtom): uint32 =
  # Return the HTML attribute's index or uint32.high.
  var u = element.attrs.lowerBound(localName)
  while u < element.attrs.len:
    # skip attributes with same name but non-null namespace
    let attr {.cursor.} = element.attrs[u]
    if attr.name != localName:
      break
    if attr.namespace == CAtomNull:
      return u
    inc u
  return uint32.high

proc findAttr*(element: Element; name: StaticAtom): uint32 =
  element.findAttr(name.view())

proc getAttr*(element: Element; u: uint32): lent Str =
  element.attrs[u].value

proc findAttrNS(element: Element; namespace, localName: CAtom): uint32 =
  # Return the namespaced attribute's index or uint32.high.
  if namespace == CAtomNull:
    # HTML fast path (the local name is the same as the qualified name)
    return element.findAttr(localName)
  # Slow path, since we don't store namespace prefixes separately.
  # Still preferable to wasting memory on XML brain damage.
  for u, attr in element.attrs:
    if attr.namespace == namespace and attr.name.matchesLocalName(localName):
      return u
  return uint32.high

proc findAttrQName(element: Element; qualifiedName: CAtom): uint32 =
  # Return the first attribute's index whose the name `qualifiedName'
  # or uint32.high.
  # Use this if the spec instructs you to look up an attribute "by name".
  #
  # In general, this implies legacy nonsense that breaks down in
  # the presence of namespaces.  In particular, it must be avoided
  # when dealing with HTML attributes; for those, use `findAttr(name)'
  # instead.
  let name = element.normalizeAttrQName(qualifiedName)
  let u = element.attrs.lowerBound(name)
  if u < element.attrs.len and element.attrs[u].name == name:
    return u
  uint32.high

proc getAccessor(element: Element; magic: StaticAtom): ElementAccessor =
  var it = element.accessorsHead
  while it != nil:
    if it.name == magic:
      return it
    it = it.nextAccessor
  ElementAccessor(nil)

proc addAccessor(element: Element; accessor: ElementAccessor;
    name: StaticAtom) =
  accessor.name = name
  accessor.nextAccessor = move(element.accessorsHead)
  element.accessorsHead = accessor

proc getCachedAttributes(element: Element): NamedNodeMap =
  element.getAccessor(satAttributes) as NamedNodeMap

proc attrl*(element: Element; s: StaticAtom): Opt[int32] =
  return parseInt32(element.attr(s).toOpenArray())

proc attrulgz*(element: Element; s: StaticAtom): Opt[uint32] =
  let x = parseUInt32(element.attr(s).toOpenArray(), allowSign = true).get(0)
  if x > 0:
    return ok(x)
  err()

proc attrul*(element: Element; s: StaticAtom): Opt[uint32] =
  return parseUInt32(element.attr(s).toOpenArray(), allowSign = true)

proc attrd(element: Element; name: StaticAtom): Opt[float64] =
  let s = element.attr(name)
  var i = s.skipBlanks(0)
  let d = atod(s.toCStringConst(), i)
  if isNaN(d):
    return err()
  ok(d)

proc attrdgz(element: Element; name: StaticAtom): Opt[float64] =
  let d = element.attrd(name).get(0)
  if d <= 0:
    return err()
  ok(d)

proc attrb*(element: Element; name: StaticAtom): bool =
  element.findAttr(name.view()) != uint32.high

proc nextDisplayedElement(element: Element): Element =
  var node = element.asNode.nextDescendant(Node(nil))
  while node != nil:
    let element = node as Element
    if element != nil:
      element.ensureStyle()
      if element.computed{"display"} != DisplayNone:
        return element
    let skip = element != nil # skip non-displayed elements
    node = node.nextDescendant(Node(nil), skip)
  Element(nil)

# Does this precede other?
proc precedes(this, other: Element): bool =
  var other = other
  while other != nil:
    if other == this:
      return true
    let otherParent = other.asNode.parentElement
    var this = this
    while this != nil:
      let thisParent = this.asNode.parentElement
      if thisParent == otherParent:
        return this.elIndex < other.elIndex
      this = thisParent
    other = otherParent
  false

proc precedes(this, other: Node): bool =
  if other.hasParentAsNode(this):
    return true
  if this.hasParentAsNode(other):
    return false
  if this.hasSameParentAs(other):
    for it in this.subsequentSiblings:
      if it == other:
        return true
    return false
  this.parentElement.precedes(other.parentElement)

proc findAncestorIncl*(element: Element; tagType: TagType): Element =
  for element in element.branchElems:
    if element.tagType == tagType:
      return element
  Element(nil)

proc scriptingEnabled(element: Element): bool =
  return element.asNode.document.scriptingEnabled

proc parseFragment*(target: ParentNode; s: openArray[char]): DocumentFragment =
  # target is DocumentFragment or Element
  #TODO xml
  var element = target as Element
  if element == nil:
    element = (target as DocumentFragment).host
  let newChildren = parseHTMLFragment(element, s)
  let fragment = target.asNode.document.createDocumentFragment()
  if fragment != nil and newChildren != nil:
    let realm = target.realm
    for child in newChildren.asParentNode.safeChildList:
      fragment.asParentNode.append(realm, child)
  return fragment

type InsertAdjacentPosition = enum
  iapBeforeBegin = "beforebegin"
  iapAfterEnd = "afterend"
  iapAfterBegin = "afterbegin"
  iapBeforeEnd = "beforeend"

proc insertAdjacent(ctx: JSContext; this: Element; position: DOMString;
    node: Node): JSValue =
  let pos0 = parseEnumNoCase[InsertAdjacentPosition](position.toOpenArray())
  if pos0.isErr:
    return JS_ThrowDOMException(ctx, "SyntaxError", "invalid position")
  let parent = this.asNode.parentNode
  case pos0.get
  of iapBeforeBegin:
    if parent == nil:
      JS_NULL
    else:
      ctx.insertBefore(parent.asNode, node, jsNull(this.asNode))
  of iapAfterBegin:
    ctx.insertBefore(this.asNode, node, jsNull(this.asParentNode.firstChild))
  of iapBeforeEnd:
    ctx.insertBefore(this.asNode, node, jsNull(Node))
  of iapAfterEnd:
    ctx.insertBefore(parent.asNode, node, jsNull(this.asNode.nextSibling))

proc hover*(element: Element): bool =
  return efHover in element.flags

proc setHover*(element: Element; hover: bool) =
  if element.hover != hover:
    element.flags.toggle({efHover})
    element.invalidate(dtHover)

proc parseColor(element: Element; s: sink DOMString): Opt[ARGBColor] =
  var ctx = initCSSParser(s.asStr)
  let window = element.asNode.document.window
  let attrsp = if window != nil:
    window.settings.scriptAttrsp
  else:
    unsafeAddr dummyAttrs
  if color := ctx.parseColor(attrsp[]):
    case color.t
    of cctArgb, cctOklab: return ok(color.argb())
    of cctCurrent:
      if window != nil and window.settings.scripting == smApp and
          element.asNode.isConnected():
        element.ensureStyle()
        if element.computed{"color"}.t in {cctArgb, cctOklab}:
          return ok(element.computed{"color"}.argb())
      return ok(rgba(0, 0, 0, 255))
    of cctCell: discard
  return err()

proc parseColorImpl(target: EventTarget; s: sink DOMString): Opt[ARGBColor] {.
    exportc: "cha_$1".} =
  return (target as Element).parseColor(s)

proc getBlockRect(element: Element): DOMRect =
  let window = element.asNode.document.window
  if window != nil:
    if window.settings.scripting != smApp:
      return element.getBoundingClientRect()
    window.ensureLayout(element)
    let res = element.getClientRects(firstOnly = true, blockOnly = true)
    if res.len > 0:
      return res[0]
  return DOMRect(nil)

const ScriptEventMap = {
  satOnclick: satClick,
  satOninput: satInput,
  satOnchange: satChange,
  satOnload: satLoad,
  satOnerror: satError,
  satOnblur: satBlur,
  satOnfocus: satFocus,
  satOnsubmit: satSubmit,
  satOncontextmenu: satContextmenu,
  satOndblclick: satDblclick,
}

proc reflectScriptAttr(element: Element; name: StaticAtom; value: Str):
    bool =
  let document = element.asNode.document
  for (n, t) in ScriptEventMap:
    if n == name:
      if (let element = element as HTMLElement; element != nil):
        let target = element.getEventTarget(t)
        if target != nil:
          document.reflectEvent(target, n, t, value)
      return true
  false

proc reflectTokens*(element: Element; arr: var DOMTokenArray; name: StaticAtom;
    value: Str) =
  arr = newDOMTokenArray(value)
  let list = element.getAccessor(name) as DOMTokenList
  if list != nil:
    list.toks = arr

proc reflectLocalAttr(element: Element; ctx: JSContext; name: StaticAtom;
    value, oldValue: StrNil) =
  case element.tagType
  of ttLink:
    let link = element as HTMLLinkElement
    if name == satRel:
      link.asElement.reflectTokens(link.relList, satRel, value.asStr)
      # do not return
    let document = link.asNode.document
    let connected = link.asNode.isConnected()
    if name == satDisabled:
      let wasDisabled = link.isDisabled()
      link.enabled = (value == nil).toOptionalBool()
      let disabled = link.isDisabled()
      if wasDisabled != disabled:
        for sheet in link.asSheetElement.sheets:
          sheet.disabled = disabled
        if connected:
          document.ruleMap = nil
          let html = document.asParentNode.firstElementChild
          if html != nil:
            html.invalidate()
    elif name == satTitle:
      #TODO update disabled & default sheet title?
      for sheet in link.asSheetElement.sheets:
        sheet.title = value.asStr
    if connected and name in {satHref, satRel, satDisabled}:
      link.fetchStarted = false
      let window = document.window
      if window != nil:
        window.loadLink(link)
  of ttStyle:
    if name == satTitle:
      let element = element as HTMLStyleElement
      #TODO update disabled & default sheet title?
      for sheet in element.asSheetElement.sheets:
        sheet.title = value.asStr
  of ttA:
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
      let anchor = element as HTMLAnchorElement
      anchor.asElement.reflectTokens(anchor.relList, satRel, value.asStr)
  of ttBase:
    if name == satHref:
      element.asNode.document.internalBaseURL = URL(nil)
  of ttCanvas:
    if element.scriptingEnabled and name in {satWidth, satHeight}:
      let w = element.attrul(satWidth).get(300)
      let h = element.attrul(satHeight).get(150)
      if w <= uint64(int.high) and h <= uint64(int.high):
        let w = int(w)
        let h = int(h)
        let canvas = element as HTMLCanvasElement
        if canvas.bitmap == nil or canvas.bitmap.width != w or
            canvas.bitmap.height != h:
          let window = element.asNode.document.window
          if canvas.ctx2d != nil and canvas.ctx2d.ps != nil:
            let i = window.pendingCanvasCtls.find(canvas.ctx2d)
            window.pendingCanvasCtls.del(i)
            canvas.ctx2d.ps.sclose()
            canvas.ctx2d = CanvasRenderingContext2D(nil)
          canvas.bitmap = NetworkBitmap(
            contentType: str("image/x-cha-canvas"),
            imageId: window.getImageId(),
            cacheId: -1,
            width: w,
            height: h
          )
  of ttImg:
    let image = element as HTMLImageElement
    # https://html.spec.whatwg.org/multipage/images.html#relevant-mutations
    if name == satSrc:
      image.fetchStarted = false
      let window = image.asNode.document.window
      if window != nil:
        window.loadImage(image)
  of ttDetails:
    if name == satName and value.asStr != "":
      let u = element.findAttr(satOpen)
      if u != uint32.high and
          element.findOpenDetailsInGroup(value.asStr) != nil:
        element.delAttr(ctx, u)
    if name == satOpen and (oldValue == nil) != (value == nil):
      let rt = JS_GetRuntime(ctx)
      let env = DetailsTaskEnv(
        element: element,
        open: value != nil,
        oldState: oldValue != nil
      )
      if ctx.getOpaque() != nil:
        rt.filterTasks(filterDetailsTask, env)
        discard ctx.queueTask(jtsDOMManipulation, toggleDetailsTask, env)
      if value != nil and (let name = element.attr(satName); name != ""):
        let other = element.findOpenDetailsInGroup(name)
        if other != nil:
          other.delAttr(ctx, satOpen.view())
      if (let shadow = element.shadowRoot; shadow != nil):
        if (let first = shadow.asParentNode.firstChild; first != nil):
          if (let next = first.nextSibling as Element; next != nil):
            #TODO content-visibility
            let style = if value != nil:
              domStr("display: block")
            else:
              domStr("display: none")
            next.setAttr(ctx, satStyle, style)
  else:
    element.reflectAttributeForm(name, value)

# Called whenever an attribute changes on the element.
# If the value was removed, a nil `value' is passed; otherwise the new
# attribute's value.
proc reflectAttr(element: Element; ctx: JSContext; name: CAtom;
    value, oldValue: StrNil) =
  let name = name.toStaticAtom()
  case name
  of satId:
    let root = element.asNode.rootNode as RootNode
    if element.id != satUempty and root != nil:
      root.removeElementId(eimtId, element)
    element.id = value.asStr.toAtom()
    if element.id != satUempty and root != nil:
      root.addElementId(eimtId, element)
    element.asNode.document.invalidateCollections()
  of satName:
    let root = element.asNode.rootNode as RootNode
    let nameProp = element.tagType in NamePropElements
    if nameProp and root != nil:
      root.removeElementId(eimtName, element)
    let oldName = move(element.name)
    # Note: we cannot normalize CAtomNull to satUempty here because
    # document.getElementsByName("") returns elements with an empty name.
    element.name = value.toAtom()
    if nameProp and element.name != satUempty and element.name != CAtomNull and
        root != nil:
      root.addElementId(eimtName, element)
    if (let element = element as HTMLSlotElement; element != nil):
      if oldName != name and (oldName != satUempty or name != CAtomNull) and
          (oldName != CAtomNull or name != satUempty):
        element.asNode.rootNode.assignSlottableDescendants()
    element.asNode.document.invalidateCollections()
  of satClass:
    element.reflectTokens(element.classList, satClass, value.asStr)
    element.asNode.document.invalidateCollections(cnGetElementsByClassName)
  of satSlot:
    let slot = value.asStr.toAtom()
    if element.slot != slot:
      element.slot = slot
      if (let parent = element.asNode.parentElement; parent != nil):
        if (let shadow = parent.shadowRoot; shadow != nil):
          let slot = shadow.asRootNode.getSlot(element.asNode)
          if slot != nil:
            slot.assignSlottables(shadow)
          shadow.assignFirstSlot(element.asNode)
  #TODO internalNonce
  of satStyle:
    if value != nil:
      if element.cachedStyle == nil:
        let realm = element.realm
        element.cachedStyle = realm.newCSSStyleDeclaration(element,
          value.asStr)
      elif element.cachedStyle.updating: # no need to re-parse
        element.cachedStyle.updating = false
      else:
        element.cachedStyle.decls = value.asStr.parseDeclarations()
    else:
      element.cachedStyle.decls.setLen(0)
  of satUnknown: discard # early return
  elif element.scriptingEnabled and
      element.reflectScriptAttr(name, value.asStr):
    discard
  else:
    element.reflectLocalAttr(ctx, name, value, oldValue)
  let parent = element.asNode.parentElement
  if parent != nil:
    parent.invalidate();
  else:
    element.invalidate()

proc reflectAttr(element: Element; ctx: JSContext; attr: AttrData;
    oldValue: StrNil) =
  element.reflectAttr(ctx, attr.name, attr.value.toStrNil(), oldValue)

proc elIndex*(this: Element): uint32 =
  let parent {.cursor.} = this.asNode.parentNode as Element
  if parent == nil:
    return 0 # <html>
  if parent.asParentNode.firstChild == this:
    return 0
  if efChildElIndicesInvalid in parent.flags:
    var n = 0'u32
    for element in parent.asParentNode.elementList:
      element.internalElIndex = n
      inc n
    parent.flags.excl(efChildElIndicesInvalid)
  return this.internalElIndex

proc isPreviousSiblingOf*(this, other: Element): bool =
  this.asNode.hasSameParentAs(other.asNode) and this.elIndex <= other.elIndex

proc isDisabled*(this: Element): bool =
  case this.tagType
  of ttButton, ttInput, ttSelect, ttTextarea, ttFieldset:
    if this.attrb(satDisabled):
      return true
    var lastLegend: Element
    for it in this.asNode.ancestors:
      case it.tagType
      of ttLegend: lastLegend = it
      of ttFieldset:
        if it.attrb(satDisabled):
          return it.asParentNode.firstChild != lastLegend
      else: discard
    return false
  of ttOptgroup:
    return this.attrb(satDisabled)
  of ttOption:
    let parent = this.asNode.parentElement
    return (parent != nil and parent.tagType == ttOptgroup and
      parent.attrb(satDisabled)) or this.attrb(satDisabled)
  else: #TODO form-associated custom element
    return false

proc newElement*(document: Document; localName: CAtom;
    namespace = satNamespaceHTML): Element =
  let tagName = localName.toStr().toUpperAscii().toAtom()
  return document.newElement(localName, namespace.view(), tagName)

proc findRenderBlocking(document: Document; element: Element): int =
  var i = 0
  while i < document.renderBlockingElements.len:
    if document.renderBlockingElements[i].fastEq(element):
      return i
    inc i
  -1

proc isRenderBlocking(element: Element): bool =
  if element.attr(satBlocking).containsToken("render"):
    return true
  let script = element as HTMLScriptElement
  if script != nil:
    if script.scriptType == stClassic and script.parserDocument != nil and
        not element.attrb(satAsync) and not element.attrb(satDefer):
      return true
  return false

proc blockRendering(element: Element) =
  let document = element.asNode.document
  if document.contentType == satTextHtml and document.findFirst(ttBody) == nil:
    document.renderBlockingElements.add(element.toWeak())

proc invalidate*(element: Element) =
  element.asNode.document.invalid = true
  var node = element.asNode
  while node != nil:
    var skip = false
    let desc = node as Element
    if desc != nil:
      skip = desc.computed == nil or efRestyle in desc.flags
      desc.flags.incl(efRestyle)
    node = node.nextDescendantShadow(element.asNode, skip)

proc ensureStyle*(element: Element) =
  # note: it is not valid to call this on disconnected elements
  if element.computed == nil or efRestyle in element.flags:
    element.flags.excl(efRestyle)
    let window = element.asNode.document.window
    if window != nil:
      element.applyStyle(window)

proc hasClass*(element: Element; class: CAtom): bool =
  if efQuirks in element.flags:
    return element.classList.containsIgnoreCase(class)
  return element.classList.contains(class)

proc hasId*(element: Element; id: CAtom): bool =
  if efQuirks in element.flags:
    return element.id.equalsIgnoreCase(id)
  return element.id == id

# Returns true if has post-connection steps.
proc insertionSteps(element: Element; ctx: JSContext;
    postConnectionNodes: var seq[Element]) =
  case element.tagType
  of ttLink:
    let link = element as HTMLLinkElement
    let document = link.asNode.document
    if link.asNode.isConnected() and document.defaultSheetTitle == "" and
        link.enabled.get(true) and
        link.relList.containsIgnoreCase(satStylesheet) and
        not link.relList.containsIgnoreCase(satAlternate):
      document.updateSheetTitle(link.asElement)
    let window = document.window
    if window != nil:
      window.loadLink(link)
  of ttImg:
    let window = element.asNode.document.window
    if window != nil:
      let image = element as HTMLImageElement
      window.loadImage(image)
  of ttStyle:
    let style = element as HTMLStyleElement
    if style.asNode.isConnected():
      let document = style.asNode.document
      document.updateSheetTitle(style.asElement)
      style.updateSheet()
  of ttDetails:
    let u = element.findAttr(satOpen)
    if u != uint32.high:
      let name = element.attr(satName)
      if name != "" and element.findOpenDetailsInGroup(name) != nil:
        element.delAttr(ctx, u)
  of ttScript:
    postConnectionNodes.add(element)
  of ttBase:
    if element.asNode.isConnected():
      element.asNode.document.internalBaseURL = URL(nil)
      #TODO invalidate :visited
  elif element.namespaceURI == satNamespaceSVG:
    element.insertionStepsSVG()
  else:
    element.insertionStepsForm()

proc removingSteps(element: Element; oldRootNode: RootNode) =
  # We'll have to restyle on insert anyway, so don't keep style/layout data
  # alive for out-of-tree elements.
  element.box = nil
  element.computed = nil
  if (let element = element as SheetElement; element != nil):
    element.removeSheet(oldRootNode)
  elif element.tagType == ttBase:
    element.asNode.document.internalBaseURL = URL(nil)
  else:
    element.removingStepsForm()

proc movingSteps(element: Element; isSubtreeRoot: bool;
    oldRootNode: RootNode) =
  element.box = nil
  element.computed = nil
  if (let element = element as SheetElement; element != nil):
    element.removeSheet(oldRootNode)
    element.insertSheet()
  elif element.tagType == ttBase:
    element.asNode.document.internalBaseURL = URL(nil)
  else:
    element.movingStepsForm()

proc delAttr(element: Element; ctx: JSContext; u: uint32) =
  var name = element.attrs[u].name
  let hasNamespace = element.attrs[u].namespace != CAtomNull
  if hasNamespace:
    let i = name.find(':')
    if i >= 0:
      name = name.substr(i)
  let oldValue = move(element.attrs[u].value)
  element.asNode.queueMutationRecord(mrtAttributes, name,
    element.attrs[u].namespace, oldValue.toStrNil(), [], [],
    Node(nil), Node(nil))
  let map = element.getCachedAttributes()
  if map != nil:
    # delete from attrlist + adjust indices invalidated
    var j = -1
    for k, attr in map.attrlist.mypairs:
      if attr.dataIdx == u:
        j = k
      elif attr.dataIdx > u:
        dec attr.dataIdx
    if j >= 0:
      let attr = map.attrlist[j]
      var data = attr.data
      data.value = oldValue
      attr.internalOwnerElement = (element.realm.jsNew AttrDummyElementObj(
        internalNext: attr.asNode.document.asNode,
        attrs: newAttrDataList(data)
      )).asElement # works even if jsNew produces nil
      attr.dataIdx = 0
      map.attrlist.del(j) # ordering does not matter
  element.attrs.delete(u) # ordering matters
  if not hasNamespace:
    element.reflectAttr(ctx, name, str(nil), oldValue.toStrNil())

proc delAttr(element: Element; ctx: JSContext; name: CAtom) =
  let u = element.findAttr(name)
  if u != uint32.high:
    element.delAttr(ctx, u)

proc setAttrImpl(element: Element; ctx: JSContext; namespace, name: CAtom;
    value: sink DOMString) =
  # `name' is the qualified name.  `namespace' is either the namespace, or
  # satUempty if any namespace is accepted (validateOrExtract normalizes
  # satUempty to CAtomNull so this is fine).
  # The idea here is to handle "set an attribute by name" by passing a
  # satUempty namespace, and handle HTML by passing CAtomNull.
  # For details, see the AttrData definition in html/catom.nim.
  var oldValue = str(nil)
  var u = 0'u32
  var found = false
  var hasNamespace = false
  if namespace == CAtomNull:
    u = element.attrs.lowerBound(name)
    while u < element.attrs.len:
      let attr {.cursor.} = element.attrs[u]
      if attr.name != name:
        break
      if attr.namespace == CAtomNull:
        found = true
        break
      inc u
  elif namespace == satUempty:
    u = element.attrs.lowerBound(name)
    if u < element.attrs.len:
      let attr {.cursor.} = element.attrs[u]
      if attr.name == name:
        hasNamespace = attr.namespace != CAtomNull
        found = true
  else: # slow path for XML
    var localName = name
    let i = localName.find(':')
    if i >= 0:
      localName = localName.substr(i + 1)
    u = element.findAttrNS(namespace, localName)
    hasNamespace = true
    if u != uint32.high:
      found = true
    else:
      u = element.attrs.lowerBound(name)
      while u < element.attrs.len and element.attrs[u].name == name:
        inc u
  if found:
    oldValue = move(element.attrs[u].value).toStrNil()
    element.asNode.queueMutationRecord(mrtAttributes, name,
      CAtomNull, oldValue, [], [], Node(nil), Node(nil))
    element.attrs[u].value = value.asStr
  else:
    element.asNode.queueMutationRecord(mrtAttributes, name,
      CAtomNull, str(nil), [], [], Node(nil), Node(nil))
    element.attrs.insert(AttrData(
      namespace: namespace,
      name: name,
      value: value.asStr
    ), u)
    if namespace == satUempty:
      element.attrs[u].namespace = CAtomNull
    let map = element.getCachedAttributes()
    if map != nil:
      # adjust invalidated indices
      for k, attr in map.attrlist.mypairs:
        if attr.dataIdx >= u:
          inc attr.dataIdx
  if not hasNamespace:
    element.reflectAttr(ctx, element.attrs[u], oldValue)

proc setAttr(element: Element; ctx: JSContext; name: CAtom;
    value: sink DOMString) =
  element.setAttrImpl(ctx, CAtomNull, name, value)

proc setAttr*(element: Element; ctx: JSContext; name: StaticAtom;
    value: sink DOMString) =
  element.setAttr(ctx, name.view(), value)

proc setAttrNS(element: Element; ctx: JSContext; namespace: CAtomNullable;
    qualifiedName: CAtom; value: sink DOMString): Opt[void] =
  var namespace = CAtom(namespace)
  var localName = qualifiedName
  ?ctx.validateAndExtract(namespace, localName, nvAttribute)
  element.setAttrImpl(ctx, namespace, qualifiedName, value)
  ok()

proc sinkAttrs*(element: Element; attrs: sink AttrDataList) =
  let realm = element.realm
  element.attrs = move(attrs)
  for attr in element.attrs:
    element.reflectAttr(realm, attr, str(nil))

proc addAttrsIfMissing*(element: Element; attrs: AttrDataList) =
  let realm = element.realm
  for attr in attrs:
    # not optimal, but used very rarely so it's fine
    if element.findAttr(attr.name) == uint32.high:
      element.setAttr(realm, attr.name, attr.value.asDOMString)

proc hint*(element: Element): bool =
  efHint in element.flags

proc setHint*(element: Element; hint: bool) =
  if element.hint != hint:
    element.flags.toggle({efHint})
    element.invalidate()

proc getCharset(element: Element): Charset =
  let charset = getCharset(element.attr(satCharset))
  if charset != csUnknown:
    return charset
  return element.asNode.document.charset

proc isDefined*(element: Element): bool =
  element.custom in {cesUncustomized, cesCustom}

proc getProgressPosition*(element: Element): float64 =
  if not element.attrb(satValue):
    return -1
  let value = element.attrd(satValue).get(0)
  let max = element.attrdgz(satMax).get(1)
  return min(value, max) / max

proc getBitmap*(element: Element): NetworkBitmap =
  case element.tagType
  of ttImg:
    return (element as HTMLImageElement).bitmap
  of ttCanvas:
    let bmp = (element as HTMLCanvasElement).bitmap
    if bmp != nil and bmp.cacheId != -1:
      return bmp
    return nil
  elif element.tagType(satNamespaceSVG) == ttSvg:
    return element.getBitmapSVG()
  else:
    return nil

proc setShadowRoot(this: Element; shadow: ShadowRoot) =
  if this.internalFirst != nil:
    shadow.internalNext = move(this.internalFirst)
  this.internalFirst = shadow.asNode

proc getComputedStyle*(element: Element; pseudo: PseudoElement): CSSValues =
  var computed = element.computed
  while computed != nil:
    if computed.pseudo == pseudo:
      return computed
    computed = computed.next
  nil

proc getDOMTokenList*(element: Element; arr: DOMTokenArray; name: StaticAtom):
    DOMTokenList =
  var list = element.getAccessor(name) as DOMTokenList
  if list == nil:
    list = element.realm.jsNew DOMTokenListObj(
      element: element.toWeak(),
      toks: arr
    )
    if list == nil:
      return list
    element.addAccessor(list.asElementAccessor, name)
  list

proc shadowRoot(this: Element): ShadowRoot =
  this.internalFirst as ShadowRoot

proc attachShadowInternal(this: Element; init: ShadowRootInit;
    customElements: CustomElementRegistry): ShadowRoot =
  let shadow = this.asNode.document.realm.jsNew ShadowRootObj(
    host: this,
    mode: init.mode,
    delegatesFocus: init.delegatesFocus,
    #TODO available to internals
    slotAssignment: init.slotAssignment,
    clonable: init.clonable,
    serializable: init.serializable,
    customElements: customElements
  )
  if shadow != nil:
    this.setShadowRoot(shadow)
  shadow

proc toInnerText(this: Element; ctx: JSContext; s: openArray[char]):
    DocumentFragment =
  var text = initGrowbufOfCap(s.len)
  var cr = false
  for c in s:
    if c == '\n' or cr:
      text &= "<br>"
    if c notin {'\n', '\r'}:
      text &= c
    cr = c == '\r'
  if cr:
    text &= "<br>"
  let root = this.asNode.document.newHTMLElement(ttDiv)
  if root != nil:
    return parseFragment(root.asParentNode, text.toOpenArray())
  return DocumentFragment(nil)

jsClassPublicDef(Element):
  jsextends ParentNodeDef

  jsget Element, namespaceURI
  jsget Element, localName
  jsmget Element, id
  jsget Element, tagName
  #TODO slot should be unscopable
  jsmget Element, slot

  proc getClassList(this: Element): DOMTokenList {.jsnfget: "classList".} =
    this.getDOMTokenList(this.classList, satClass)

  proc firstElementChild*(this: Element): Element {.jsfget.} =
    return this.asParentNode.firstElementChild

  proc lastElementChild*(this: Element): Element {.jsfget.} =
    return this.asParentNode.lastElementChild

  proc childElementCount(this: Element): uint32 {.jsfget.} =
    return this.asParentNode.childElementCountImpl

  proc innerHTML(element: Element): Str {.jsfget.} =
    #TODO xml
    element.asNode.serializeFragment(writeShadow = true)

  proc outerHTML*(element: Element): Str {.jsfget.} =
    #TODO xml
    var buf = initGrowbuf()
    buf.serializeFragmentInner(element.asNode, ttUnknown, writeShadow = true)
    buf.toStr()

  proc prefix(element: Element): Str {.jsfget.} =
    let i = element.tagName.find(':')
    if i < 0:
      return str("")
    return element.tagName.toStr().substr(0, i - 1)

  proc hasAttributes(element: Element): bool {.jsfunc.} =
    return element.attrs.len > 0

  proc attributes(element: Element): NamedNodeMap {.jsnfget.} =
    var map = element.getCachedAttributes()
    if map == nil:
      map = element.realm.jsNew NamedNodeMapObj(element: element)
      if map != nil:
        element.addAccessor(map.asElementAccessor, satAttributes)
    map

  proc hasAttribute(element: Element; name: CAtom): bool {.jsfunc.} =
    element.findAttrQName(name) != uint32.high

  proc hasAttributeNS(element: Element; namespace: CAtomNullable;
      localName: CAtom): bool {.jsfunc.} =
    return element.findAttrNS(CAtom(namespace), localName) != uint32.high

  proc getAttributeNames(ctx: JSContext; element: Element): JSValue
      {.jsfunc.} =
    var s = newSeqOfCap[JSValue](element.attrs.len)
    for it in element.attrs:
      s.add(ctx.toJS(it.name))
    return ctx.newArrayFrom(s)

  proc getAttribute(ctx: JSContext; element: Element;
      qualifiedName: CAtom): JSValue {.jsfunc.} =
    let u = element.findAttrQName(qualifiedName)
    if u != uint32.high:
      return ctx.toJS(element.attrs[u].value)
    return JS_NULL

  proc getAttributeNS(ctx: JSContext; element: Element;
      namespace: CAtomNullable; localName: CAtom): JSValue {.jsfunc.} =
    let u = element.findAttrNS(CAtom(namespace), localName)
    if u != uint32.high:
      return ctx.toJS(element.attrs[u].value)
    return JS_NULL

  proc getAttributeNode(element: Element; qualifiedName: CAtom): Attr
      {.jsnfunc.} =
    let attributes = element.attributes
    if attributes == nil:
      return Attr(nil)
    attributes.getNamedItem(qualifiedName)

  proc getAttributeNodeNS(element: Element; namespace: CAtomNullable;
      localName: CAtom): Attr {.jsnfunc.} =
    let attributes = element.attributes
    if attributes == nil:
      return Attr(nil)
    attributes.getNamedItemNS(namespace, localName)

  proc getElementsByTagName(element: Element; tagName: CAtom):
      HTMLCollection {.jsnfunc.} =
    element.asParentNode.getElementsByTagNameImpl(tagName)

  proc getElementsByTagNameNS(element: Element; namespaceURI: CAtomNullable;
      localName: CAtom): HTMLCollection {.jsnfunc.} =
    element.asParentNode.getElementsByTagNameNSImpl(CAtom(namespaceURI),
      localName)

  proc getElementsByClassName(element: Element; classNames: CAtom):
      HTMLCollection {.jsnfunc.} =
    element.asParentNode.getElementsByClassNameImpl(classNames)

  proc children(element: Element): HTMLCollection {.jsnfget.} =
    element.asParentNode.getHTMLCollection(cnChildren)

  proc previousElementSibling*(element: Element): Element {.jsfget.} =
    return element.asNode.previousElementSiblingImpl

  proc nextElementSibling*(element: Element): Element {.jsfget.} =
    return element.asNode.nextElementSiblingImpl

  proc childNodeFunc(ctx: JSContext; this: Element;
      m: ChildNodeInsertMagic; nodes: varargs[JSValueConst]): JSValue
      {.jsmfunc("before", cnimBefore), jsmfunc("after", cnimAfter),
      jsmfunc("replaceWith", cnimReplaceWith),
      jsmfunc("remove", cnimRemove).} =
    this.asNode.childNodeFunc(ctx, m, nodes)

  proc scrollTo(element: Element) {.jsfunc.} =
    discard #TODO maybe in app mode?

  proc scrollIntoView(element: Element) {.jsfunc.} =
    discard #TODO ditto

  proc setInnerHTML(ctx: JSContext; element: Element; s: DOMStringEmpty)
      {.jsfset: "innerHTML".} =
    let fragment = parseFragment(element.asParentNode,
      DOMString(s).toOpenArray()).asNode
    if fragment != nil:
      let templ = element as HTMLTemplateElement
      let nodeCtx = if templ != nil:
        templ.content.asParentNode
      else:
        element.asParentNode
      nodeCtx.replaceAll(ctx, fragment)

  proc outerHTML(ctx: JSContext; element: Element; s: DOMStringEmpty): JSValue
      {.jsfset.} =
    let parent0 = element.asNode.parentNode
    if parent0 == nil:
      return JS_UNDEFINED
    if parent0 of Document:
      return JS_ThrowDOMException(ctx, "NoModificationAllowedError",
        "outerHTML is disallowed for document elements")
    let parent = if parent0 of DocumentFragment:
      element.asNode.document.newHTMLElement(ttBody).asElement
    else:
      # neither a document, nor a document fragment => parent must be an
      # element node
      parent0 as Element
    let fragment = parseFragment(parent.asParentNode,
      DOMString(s).toOpenArray())
    if fragment == nil:
      return JS_EXCEPTION
    parent.asParentNode.replaceChildWithThrow(ctx, element.asNode,
      fragment.asNode)

  proc insertAdjacentHTML(ctx: JSContext; this: Element;
      position, text: DOMString): JSValue {.jsfunc.} =
    let pos0 = parseEnumNoCase[InsertAdjacentPosition](position.toOpenArray())
    if pos0.isErr:
      return JS_ThrowDOMException(ctx, "SyntaxError", "invalid position")
    let position = pos0.get
    let parent = this.asNode.parentNode
    var nodeCtx = this
    if position in {iapBeforeBegin, iapAfterEnd}:
      if parent of Document or parent == nil:
        return JS_ThrowDOMExceptionNoParent(ctx)
      nodeCtx = parent as Element
    if nodeCtx == nil or
        not this.asNode.document.isxml and nodeCtx.tagType == ttHtml:
      nodeCtx = this.asNode.document.newHTMLElement(ttBody).asElement
      if nodeCtx == nil:
        return JS_EXCEPTION
    let fragment = parseFragment(nodeCtx.asParentNode,
      text.toOpenArray()).asNode
    if fragment == nil:
      return JS_EXCEPTION # OOM
    case position
    of iapBeforeBegin: parent.insert(ctx, fragment, this.asNode)
    of iapAfterBegin:
      this.asParentNode.insert(ctx, fragment, this.asParentNode.firstChild)
    of iapBeforeEnd: this.asParentNode.append(ctx, fragment)
    of iapAfterEnd: parent.insert(ctx, fragment, this.asNode.nextSibling)
    return JS_UNDEFINED

  proc insertAdjacentElement(ctx: JSContext; this: Element;
      position: DOMString; element: Element): JSValue {.jsfunc.} =
    ctx.insertAdjacent(this, position, element.asNode)

  proc insertAdjacentText(ctx: JSContext; this: Element;
      position, s: DOMString): JSValue {.jsfunc.} =
    let text = this.asNode.document.createTextNode(s).asNode
    if text == nil:
      return JS_EXCEPTION
    discard ?trace(ctx.insertAdjacent(this, position, text))
    return JS_UNDEFINED

  proc getBoundingClientRect(element: Element): DOMRect {.jsfunc.} =
    let realm = element.realm
    let window = realm.getWindow()
    if window == nil:
      return realm.jsNew DOMRectObj()
    if window.settings.scripting == smApp:
      window.ensureLayout(element)
      let objs = getClientRects(element, firstOnly = true, blockOnly = false)
      if objs.len > 0:
        return objs[0]
      return realm.jsNew DOMRectObj()
    var width = float64(dummyAttrs.ppc)
    var height = float64(dummyAttrs.ppl)
    let img = element as HTMLImageElement
    if img != nil:
      (width, height) = img.getImageRect()
    realm.jsNew DOMRectObj(width: width, height: height)

  proc getClientRects(element: Element): DOMRectList {.jsnfunc.} =
    let res = element.realm.jsNew DOMRectListObj()
    if res != nil:
      let window = element.asNode.document.window
      if window != nil:
        if window.settings.scripting == smApp:
          window.ensureLayout(element)
          res.list = getClientRects(element, firstOnly = false,
            blockOnly = false)
        else:
          res.list.add(element.getBoundingClientRect())
    res

  #TODO clientLeft, clientTop, offsetLeft, offsetTop

  proc clientWidth(element: Element): int32 {.jsfget.} =
    let rect = element.getBlockRect()
    if rect != nil and rect.width <= float64(int32.high):
      return int32(rect.width)
    0

  proc clientHeight(element: Element): int32 {.jsfget.} =
    let rect = element.getBlockRect()
    if rect != nil and rect.height <= float64(int32.high):
      return int32(rect.height)
    0

  #TODO these should add the border too
  proc offsetWidth(element: Element): int32 {.jsfget.} =
    let rect = element.getBlockRect()
    if rect != nil and rect.width <= float64(int32.high):
      return int32(rect.width)
    0

  proc offsetHeight(element: Element): int32 {.jsfget.} =
    let rect = element.getBlockRect()
    if rect != nil and rect.height <= float64(int32.high):
      return int32(rect.height)
    0

  proc querySelector(ctx: JSContext; this: Element; all: bool; q: DOMString):
      JSValue {.jsmfunc("querySelector", false),
      jsmfunc("querySelectorAll", true).} =
    this.asParentNode.querySelector(ctx, all, q)

  proc parentNodeInsert(ctx: JSContext; this: Element; m: ParentNodeInsertMagic;
      nodes: varargs[JSValueConst]): JSValue {.jsmfunc("prepend", pnimPrepend),
      jsmfunc("append", pnimAppend),
      jsmfunc("replaceChildren", pnimReplaceChildren).} =
    this.asParentNode.parentNodeInsert(ctx, m, nodes)

  proc moveBefore(ctx: JSContext; this: Element; node: Node; child: NodeNil):
      JSValue {.jsfunc.} =
    this.asParentNode.moveBeforeImpl(ctx, node, child)

  proc setAttribute(ctx: JSContext; element: Element;
      qualifiedName, value: DOMString): Opt[void] {.jsfunc.} =
    ?ctx.validateAttrName(qualifiedName.toOpenArray())
    let qualifiedName = if element.namespaceURI == satNamespaceHTML and
        not element.asNode.document.isxml:
      qualifiedName.toAtomLower()
    else:
      qualifiedName.toAtom()
    element.setAttrImpl(ctx, satUempty.view(), qualifiedName, value)
    ok()

  proc setAttributeNS(ctx: JSContext; element: Element;
      namespace: CAtomNullable; qualifiedName: CAtom; value: sink DOMString):
      Opt[void] {.jsfunc.} =
    element.setAttrNS(ctx, namespace, qualifiedName, value)

  proc removeAttribute(ctx: JSContext; element: Element;
      qualifiedName: CAtom) {.jsfunc.} =
    let u = element.findAttrQName(qualifiedName)
    if u != uint32.high:
      element.delAttr(ctx, u)

  proc removeAttributeNS(ctx: JSContext; element: Element;
      namespace: CAtomNullable; localName: CAtom) {.jsfunc.} =
    let u = element.findAttrNS(CAtom(namespace), localName)
    if u != uint32.high:
      element.delAttr(ctx, u)

  proc toggleAttribute(ctx: JSContext; element: Element; qualifiedName: CAtom;
      force = obNone): Opt[bool] {.jsfunc.} =
    ?ctx.validateAttrName(qualifiedName.toStr().toOpenArray())
    let u = element.findAttrQName(qualifiedName)
    if u == uint32.high:
      if force in {obNone, obTrue}:
        element.setAttrImpl(ctx, satUempty.view(), qualifiedName, domStr(""))
        return ok(true)
      return ok(false)
    if force in {obNone, obFalse}:
      element.delAttr(ctx, u)
      return ok(false)
    return ok(true)

  proc setAttributeNode(ctx: JSContext; element: Element; attr: Attr): JSValue
      {.jsfunc, jsfunc: "setAttributeNodeNS".} =
    let attributes = element.attributes
    if attributes == nil:
      return JS_EXCEPTION # OOM
    ctx.setNamedItem(attributes, attr)

  proc removeAttributeNode(ctx: JSContext; element: Element; attr: Attr):
      JSValue {.jsfunc.} =
    let u = element.findAttrNS(attr.namespaceURI, attr.localName)
    if u == uint32.high:
      return JS_ThrowDOMException(ctx, "NotFoundError",
        "attribute not found in element")
    element.delAttr(ctx, u)
    return ctx.toJS(attr)

  proc focus*(element: Element) {.jsfunc.} =
    let document = element.asNode.document
    let window = document.window
    if window != nil and window.settings.autofocus:
      document.setFocus(element)

  proc blur(element: Element) {.jsfunc.} =
    let document = element.asNode.document
    let window = document.window
    if window != nil and window.settings.autofocus:
      if document.focus == element:
        document.setFocus(Element(nil))

  proc requestFullscreen(ctx: JSContext; element: Element): JSValue
      {.jsfunc.} =
    JS_ThrowTypeError(ctx, "fullscreen is not supported")
    let res = ?ctx.newRejectedPromise()
    return res.toJSValue()

  proc getOpenShadowRoot(this: Element): ShadowRoot {.jsfget: "shadowRoot".} =
    let shadow = this.shadowRoot
    if shadow == nil or shadow.mode == srmClosed:
      return ShadowRoot(nil)
    shadow

  proc attachShadow(ctx: JSContext; this: Element; init: ShadowRootInit):
      Opt[ShadowRoot] {.jsnfunc.} =
    let document = this.asNode.document
    let customElements = if init.customElementRegistry != nil:
      init.customElementRegistry
    else:
      document.customElements
    if customElements != nil:
      ?ctx.checkRegistryScope(document, customElements)
    if this.namespaceURI != satNamespaceHTML:
      JS_ThrowDOMException(ctx, "NotSupportedError",
        "only HTML elements can have shadow trees")
      return err()
    const AllowedTags = {
      ttArticle, ttAside, ttBlockquote, ttBody, ttDiv, ttFooter,
      ttH1, ttH2, ttH3, ttH4, ttH5, ttH6, ttHeader, ttMain,
      ttNav, ttP, ttSection, ttSpan
    }
    let validCustom = this.localName.isValidCustomElementName()
    if not validCustom and this.tagType notin AllowedTags:
      JS_ThrowDOMException(ctx, "NotSupportedError", "invalid tag name")
      return err()
    if validCustom: #TODO or is value is non-null
      #TODO check for disable shadow
      discard
    let old = this.shadowRoot
    if old != nil:
      if not old.declarative or old.mode != init.mode:
        JS_ThrowDOMException(ctx, "NotSupportedError",
          "cannot replace old shadow root")
        return err()
      for child in old.asParentNode.safeChildList:
        child.remove()
      old.declarative = false
      return ok(old)
    let shadow = this.attachShadowInternal(init, customElements)
    ok(shadow)

  proc closest(ctx: JSContext; this: Element; q: DOMString): JSValue
      {.jsfunc.} =
    let selectors = ctx.parseSelectors(q)
    if selectors.len == 0:
      return JS_EXCEPTION
    for element in this.branchElems:
      if element.matchesList(this, selectors):
        return ctx.toJS(element)
    return JS_NULL

  proc matches(ctx: JSContext; this: Element; q: DOMString): JSValue
      {.jsfunc.} =
    let selectors = ctx.parseSelectors(q)
    if selectors.len == 0:
      return JS_EXCEPTION
    return ctx.toJS(this.matchesList(this, selectors))

  proc style(element: Element): CSSStyleDeclaration {.jsnfget.} =
    if element.cachedStyle == nil:
      element.cachedStyle = element.realm.newCSSStyleDeclaration(element,
        str(""))
    return element.cachedStyle

  proc setStyle(ctx: JSContext; element: Element; s: sink CSSOMString) {.
      jsfset: "style".} =
    element.setAttr(ctx, satStyle, s.asDOMString)

  proc attr*(element: Element; name: StaticAtom): Str {.
      jsmfget("className", satClass).} =
    let u = element.findAttr(name)
    if u != uint32.high:
      return element.getAttr(u)
    #TODO we probably need a separate proc that returns str(nil) too
    str("")

  proc setAttrMagic(ctx: JSContext; element: Element; magic: StaticAtom;
      name: sink DOMString) {.jsmfset("className", satClass),
      jsmfset("slot", satSlot), jsmfset("id", satId).} =
    element.setAttr(ctx, magic, name)

  proc innerText(ctx: JSContext; this: Element): JSValue {.jsfget,
      jsfget: "outerText".} =
    ctx.toJS(this.asNode.textContent)

  proc setInnerText(ctx: JSContext; this: Element; ds: DOMStringEmpty)
      {.jsfset: "innerText".} =
    let fragment = this.toInnerText(ctx, DOMString(ds).toOpenArray())
    if fragment != nil:
      this.asParentNode.replaceAll(ctx, fragment.asNode)

  proc setOuterText(ctx: JSContext; this: Element; ds: DOMStringEmpty):
      JSValue {.jsfset: "outerText".} =
    let parent = this.asNode.parentNode
    if parent == nil:
      return JS_ThrowDOMExceptionNoParent(ctx)
    let fragment = this.toInnerText(ctx, DOMString(ds).toOpenArray())
    if fragment == nil:
      return JS_EXCEPTION # OOM
    if fragment.asParentNode.firstChild == nil:
      let text = this.asNode.document.createTextNode(domStr(""))
      if text != nil:
        fragment.asParentNode.append(ctx, text.asNode)
    let prev = this.asNode.previousSibling
    let next = this.asNode.nextSibling
    let res = parent.replaceChildWith(ctx, this.asNode, fragment.asNode)
    if res.isErr:
      return ctx.insertThrow(res.error)
    if (let next = next as Text; next != nil):
      if (let prev = next.asNode.previousSibling as Text; prev != nil):
        #TODO replace (live ranges etc.)
        prev.data.asStr &= next.data.asStr
    if (let prev = prev as Text; prev != nil):
      if (let next = prev.asNode.nextSibling as Text; next != nil):
        #TODO replace (live ranges etc.)
        prev.data.asStr &= next.data.asStr
    return JS_UNDEFINED

  proc assignedSlot(this: Element): HTMLSlotElement {.jsfget.} =
    this.asNode.assignedSlot

# AttrDummyElement
jsClassDef(AttrDummyElement): # fake class
  jsextends ElementDef

# ShadowRoot
proc globalCustomElements(this: ShadowRoot): CustomElementRegistry =
  if not this.customElements.scoped:
    return this.customElements
  let document = this.asNode.document
  if not document.customElements.scoped:
    return document.customElements
  return CustomElementRegistry(nil)

proc findSlot(shadow: ShadowRoot; node: Node; open = false): HTMLSlotElement =
  if not open or shadow.mode == srmOpen:
    let nodeAsElement = node as Element
    var name = if nodeAsElement != nil:
      nodeAsElement.slot
    else:
      satUempty.view()
    var idx = 0'u # index of slot to take (0 -> first with matching name)
    let host = shadow.host
    if host.tagType == ttDetails:
      if nodeAsElement != nil and nodeAsElement.tagType == ttSummary and
          host.asParentNode.findFirstChildOf(ttSummary) == nodeAsElement:
        idx = 1 # summary
      else:
        idx = 2 # remaining descendants
    let idx0 = idx
    #TODO could optimize by e.g. caching singly linked list of slots in
    # ShadowRoot
    for desc in shadow.asParentNode.descendants:
      let slot = desc as HTMLSlotElement
      if slot != nil:
        let found = case shadow.slotAssignment
        of samManual: node in slot.nodes
        of samNamed:
          dec idx
          idx0 == 0 and slot.name == CAtomNull and name == satUempty or
            slot.name == name or idx == 0
        if found:
          return slot
  HTMLSlotElement(nil)

proc assignSlottables(slot: HTMLSlotElement; shadow: ShadowRoot) =
  # Note: shadow may be nil.
  let old = move(slot.nodes)
  if shadow != nil:
    for node in old:
      shadow.asRootNode.unsetSlot(node)
    if shadow.slotAssignment == samManual:
      for node in slot.manual:
        let node {.cursor.} = node[]
        if node != nil and node.hasParent(shadow.host.asParentNode):
          slot.nodes.add(node)
          shadow.asRootNode.setSlot(node, slot)
    else:
      for node in shadow.host.asParentNode.childList:
        if node of Text or node of Element:
          let foundSlot = shadow.findSlot(node)
          if foundSlot == slot:
            slot.nodes.add(node)
            shadow.asRootNode.setSlot(node, slot)
  #TODO signal slot change if old != slot.nodes

proc assignFirstSlot(shadow: ShadowRoot; node: Node) =
  # shadow is node.parentElement?.shadowRoot
  let slot = shadow.findSlot(node)
  if slot != nil:
    slot.assignSlottables(shadow)

jsClassPublicDef(ShadowRoot):
  jsextends DocumentFragmentDef

  jsget ShadowRoot, mode
  jsget ShadowRoot, delegatesFocus
  jsget ShadowRoot, slotAssignment
  jsget ShadowRoot, clonable
  jsget ShadowRoot, serializable

  proc host(this: ShadowRoot): Element {.jsfget.} =
    this.asDocumentFragment.host

  proc innerHTML(this: ShadowRoot): Str {.jsfget.} =
    this.asNode.serializeFragment(writeShadow = true)

  proc setInnerHTML(ctx: JSContext; this: ShadowRoot; s: DOMStringEmpty)
      {.jsfset: "innerHTML".} =
    let fragment = parseFragment(this.asParentNode,
      DOMString(s).toOpenArray()).asNode
    if fragment != nil:
      this.asParentNode.replaceAll(ctx, fragment)

# CSSStyleDeclaration
#
# To avoid having to invalidate the entire tree on pseudo-class changes,
# each element holds a list of elements their CSS values depend on.
# (This list may include the element itself.) In addition, elements
# store each value valid for dependency d. These are then used for
# checking the validity of StyledNodes.
#
# In other words - say we have to apply the author stylesheets of the
# following document:
#
# <style>
# div:hover { color: red; }
# :not(input:checked) + p { display: none; }
# </style>
# <div>This div turns red on hover.</div>
# <input type=checkbox>
# <p>This paragraph is only shown when the checkbox above is checked.
#
# That produces the following dependency graph (simplified):
# div -> div (hover)
# p -> input (checked)
#
# Then, to check if a node has been invalidated, we just iterate over
# all recorded dependencies of each StyledNode, and check if their
# registered value of the pseudo-class still matches that of its
# associated element.
#
# So in our example, for div we check if div's :hover pseudo-class has
# changed, for p we check whether input's :checked pseudo-class has
# changed.

proc tabIsEmpty(item: DependencyItem): bool =
  item.key == nil

proc tabKeyEq(item: DependencyItem; element: Element): bool =
  item.key == (ptr ElementObj)(element)

proc tabHashFast(item: DependencyItem): Hash =
  item.hcache

proc tabKeyEq(a, b: DependencyItem): bool =
  a == b

iterator getAll(map: DependencyMap; element: Element): lent Element =
  for it in map.tab.tabGetAll(element):
    yield Element(it.value)

iterator popAll(map: var DependencyMap; element: Element): Element =
  for it in map.tab.tabPopAll(element, hash(element)):
    yield cast[Element](it.value)

proc del(map: var DependencyMap; key, value: Element) =
  let item = DependencyItem(
    key: (ptr ElementObj)(key),
    value: (ptr ElementObj)(value),
    hcache: hash(cast[pointer](key))
  )
  tabDelImpl(map.tab, map.load, item, item.hcache)

proc add0(map: var DependencyMap; item: DependencyItem) =
  let mask = map.tab.len - 1
  var item = item
  let hcache = item.hcache
  var home = hcache and mask
  for i, it in map.tab.mtabPairs(hcache):
    if it.key == nil:
      it = item
      break
    if tabSwap(home, it.hcache, i, mask): # displace
      swap(it, item)

proc add(map: var DependencyMap; key, value: Element) =
  let item = DependencyItem(
    key: (ptr ElementObj)(key),
    value: (ptr ElementObj)(value),
    hcache: hash(cast[pointer](key))
  )
  for it in map.tab.prepareTableAdd(map.load, init = 4):
    if it.key != nil:
      map.add0(it)
  map.add0(item)
  inc map.load

proc invalidate*(element: Element; dep: DependencyType) =
  let root = element.asNode.rootNode as RootNode
  if root != nil: # rootless elements need not be invalidated
    if dep in element.selfDepends:
      element.invalidate()
    for it in root.styleDependencies[dep].dependedBy.getAll(element):
      it.invalidate()

proc applyStyleDependencies*(root: RootNode; element: Element;
    depends: DependencyInfo) =
  element.selfDepends = {}
  for t, map in root.styleDependencies.mpairs:
    for it in map.dependsOn.popAll(element):
      map.dependedBy.del(element, it)
    for el in depends[t]:
      if el == element:
        element.selfDepends.incl(t)
        continue
      map.dependedBy.add(el, element)
      map.dependsOn.add(element, el)

proc add*(depends: var DependencyInfo; element: Element; t: DependencyType) =
  depends[t].add(element)

proc merge*(a: var DependencyInfo; b: DependencyInfo) =
  for t, it in b:
    for x in it:
      if x notin a[t]:
        a[t].add(x)

proc newCSSStyleDeclaration(ctx: JSContext; element: Element; value: Str;
    computed = false; readonly = false): CSSStyleDeclaration =
  # Note: element may be nil
  ctx.jsNew CSSStyleDeclarationObj(
    decls: value.parseDeclarations(),
    element: element.toWeakNil(),
    computed: computed,
    readonly: readonly
  )

proc checkReadOnly(ctx: JSContext; this: CSSStyleDeclaration): Opt[void] =
  if this.readonly:
    JS_ThrowDOMException(ctx, "NoModificationAllowedError",
      "cannot modify read-only declaration")
    return err()
  ok()

proc find(this: CSSStyleDeclaration; p: CSSPropertyType): int =
  for i, decl in this.decls.mypairs:
    if decl.t == cdtProperty and decl.p.sh == cstNone and decl.p.p == p:
      return i
  return -1

proc find(this: CSSStyleDeclaration; s: openArray[char]): int =
  if s.startsWith("--"):
    let v = s.toOpenArray(2, s.high).toAtom()
    for i, decl in this.decls.mypairs:
      if decl.t == cdtVariable and decl.v == v:
        return i
    return -1
  if p := propertyType(s):
    return this.find(p)
  return -1

proc parseDeclValue(decl: var CSSDeclaration; value: CSSOMString): Opt[void] =
  var toks = parseComponentValues(value)
  case decl.t
  of cdtProperty:
    var ctx = initCSSParser(toks)
    var dummy: seq[CSSComputedEntry] = @[]
    ?ctx.parseComputedValues0(decl.p, dummyAttrs, dummy)
  of cdtNestedRule:
    return err()
  of cdtVariable:
    if parseDeclWithVar1(toks).len == 0:
      return err()
  decl.value = move(toks)
  ok()

proc updateStyleAttr(this: CSSStyleDeclaration; ctx: JSContext) =
  this.updating = true
  let element = this.element[]
  if element != nil:
    element.setAttr(ctx, satStyle, this.cssText.asDOMString)

jsClassDef(CSSStyleDeclaration):
  proc cssText(this: CSSStyleDeclaration): Str {.jsfget.} =
    if this.computed:
      return str("")
    this.decls.toStr()

  proc setCSSText(ctx: JSContext; this: CSSStyleDeclaration; s: CSSOMString):
      Opt[void] {.jsfset: "cssText".} =
    ?ctx.checkReadOnly(this)
    this.decls = s.parseDeclarations()
    let element = this.element[]
    if element != nil:
      this.updating = true
      element.setAttr(ctx, satStyle, s.asDOMString)
    ok()

  proc length(this: CSSStyleDeclaration): uint32 =
    return uint32(this.decls.len)

  proc item(ctx: JSContext; this: CSSStyleDeclaration; u: uint32): JSValue
      {.jsfunc.} =
    if u < this.length:
      return ctx.toJS(this.decls[int(u)].name)
    return ctx.toJS("")

  proc getPropertyValue(this: CSSStyleDeclaration; s: CSSOMString): Str
      {.jsfunc.} =
    var buf = initGrowbuf()
    if (let sh = shorthandType(s.toOpenArray()); sh != cstNone):
      var flags: array[CSSImportantFlag, bool]
      for p in ShorthandMap[sh]:
        let i = this.find(p)
        if i < 0:
          return str("")
        flags[this.decls[i].f] = true
        if flags[cifNormal] and flags[cifImportant]:
          return str("")
        for it in this.decls[i].value:
          buf &= it
        buf &= ' '
      if buf.len > 0:
        buf.setLen(buf.high)
    elif (let i = this.find(s.toOpenArray()); i >= 0):
      for it in this.decls[i].value:
        buf &= it
    buf.toStr()

  proc getter(ctx: JSContext; this: CSSStyleDeclaration; atom: JSAtom): JSValue
      {.jsgetownprop.} =
    var u: uint32
    var ds: CSSOMString
    case ctx.fromIdx(atom, u, ds)
    of fiIdx:
      if u < this.length:
        return ctx.toJS(this.decls[int(u)].name)
      return JS_UNINITIALIZED
    of fiStr:
      if ds == "cssFloat":
        return ctx.toJS(this.getPropertyValue(str("float")))
      if ds.toOpenArray().isSupportedProperty():
        return ctx.toJS(this.getPropertyValue(ds))
      let s = ds.camelToKebabCase()
      if s.toOpenArray().isSupportedProperty():
        return ctx.toJS(this.getPropertyValue(s))
      return JS_UNINITIALIZED
    of fiErr: return JS_EXCEPTION

  proc removeProperty(ctx: JSContext; this: CSSStyleDeclaration;
      name: CSSOMString): JSValue {.jsfunc.} =
    ?ctx.checkReadOnly(this)
    let name = name.toLowerAscii()
    let value = this.getPropertyValue(name)
    let sh = shorthandType(name.toOpenArray())
    if sh != cstNone:
      for t in ShorthandMap[sh]:
        let i = this.find(t)
        if i >= 0:
          this.decls.delete(i)
    else:
      let i = this.find(name.toOpenArray())
      if i >= 0:
        this.decls.delete(i)
    this.updateStyleAttr(ctx)
    return ctx.toJS(value)

  proc setProperty(ctx: JSContext; this: CSSStyleDeclaration;
      name, value: CSSOMString): JSValue {.jsfunc.} =
    ?ctx.checkReadOnly(this)
    if not name.toOpenArray().isSupportedProperty():
      return JS_UNDEFINED
    if value.len == 0:
      return ctx.removeProperty(this, name)
    let name = name.toLowerAscii()
    if (let i = this.find(name.toOpenArray()); i >= 0):
      if this.decls[i].parseDeclValue(value).isErr:
        return JS_UNDEFINED # ignore
    else:
      let x = initCSSDeclaration(name)
      if x.isErr:
        return JS_UNDEFINED # ignore
      var decl = x.get
      if decl.parseDeclValue(value).isErr:
        return JS_UNDEFINED # ignore
      this.decls.add(move(decl))
    this.updateStyleAttr(ctx)
    return JS_UNDEFINED

  proc setter(ctx: JSContext; this: CSSStyleDeclaration; atom: JSAtom;
      value: CSSOMString): JSValue {.jssetprop.} =
    ?ctx.checkReadOnly(this)
    var u: uint32
    var name: CSSOMString
    case ctx.fromIdx(atom, u, name)
    of fiIdx: return JS_UNINITIALIZED
    of fiStr:
      if name == "cssFloat":
        name = str("float")
      name = camelToKebabCase(name)
      return ctx.setProperty(this, name, value)
    of fiErr:
      return JS_EXCEPTION

# HTMLElement
proc newHTMLElement*(document: Document; tagType: TagType): HTMLElement =
  let element = document.newElement(tagType.toStaticAtom().view(),
    satNamespaceHTML)
  return element as HTMLElement

proc crossOrigin(element: HTMLElement): CORSAttribute =
  if not element.asElement.attrb(satCrossorigin):
    return caNoCors
  let s = element.asElement.attr(satCrossorigin)
  if s.equalsIgnoreCase("use-credentials"):
    return caUseCredentials
  caAnonymous

proc referrerPolicy(element: HTMLElement): Opt[ReferrerPolicy] =
  parseEnumNoCase[ReferrerPolicy](element.asElement.attr(satReferrerpolicy))

proc getSrc*(this: HTMLElement): tuple[src, contentType: Str] =
  let src = this.asElement.attr(satSrc)
  if src != "":
    return (src, str(""))
  for el in this.asParentNode.elementDescendants(ttSource):
    let src = el.asElement.attr(satSrc)
    if src != "":
      return (src, el.asElement.attr(satType))
  return (str(""), str(""))

proc tagType*(element: HTMLElement): TagType =
  return element.asElement.tagTypeNoNS

type
  ReflectType = enum
    rtStr, rtStrNull, rtUrl, rtBool, rtLong, rtUlongGz, rtUlong, rtDoubleGz,
    rtDoubleGzClamp, rtReferrerPolicy, rtCrossOrigin, rtMethod, rtForm, rtDir

  ReflectEntry = object
    attrname: StaticAtom
    t: ReflectType
    u: uint32 # 32 bits of opaque associated data (mostly default values)

template makes(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtStr)

template makesnull(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtStrNull)

template makeurl(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtUrl)

template makeb(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtBool)

template makel(name: StaticAtom; default = 0'u32): ReflectEntry =
  ReflectEntry(attrname: name, t: rtLong, u: default)

template makeul(name: StaticAtom; default = 0'u32): ReflectEntry =
  ReflectEntry(attrname: name, t: rtUlong, u: default)

template makeulgz(name: StaticAtom; default = 0'u32): ReflectEntry =
  ReflectEntry(attrname: name, t: rtUlongGz, u: default)

template makerp(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtReferrerPolicy)

template makeco(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtCrossOrigin)

template makem(name: StaticAtom): ReflectEntry =
  ReflectEntry(attrname: name, t: rtMethod)

template makedgzc(name: StaticAtom; default: uint32): ReflectEntry =
  ReflectEntry(attrname: name, t: rtDoubleGzClamp, u: default)

template makedgz(name: StaticAtom; default: uint32): ReflectEntry =
  ReflectEntry(attrname: name, t: rtDoubleGz, u: default)

template makeform(): ReflectEntry =
  ReflectEntry(attrname: satForm, t: rtForm)

template makedir(): ReflectEntry =
  ReflectEntry(attrname: satDir, t: rtDir)

# Note: this table only works for tag types with a registered interface.
type ReflectedAttr* = enum
  raAlt = "alt"
  raCite = "cite"
  raColor = "color"
  raCols = "cols"
  raContent = "content"
  raCrossorigin = "crossorigin"
  raData = "data"
  raDatetime = "datetime"
  raDisabled = "disabled"
  raEncoding = "encoding"
  raEnctype = "enctype"
  raFace = "face"
  raFor = "for"
  raForm = "form"
  raFormmethod = "formmethod"
  raHeight = "height"
  raHref = "href"
  raHttpequiv = "http-equiv"
  raIsmap = "ismap"
  raMax = "max"
  raMaxStr = "max"
  raMedia = "media"
  raMethod = "method"
  raMinStr = "min"
  raName = "name"
  raNovalidate = "novalidate"
  raOpen = "open"
  raReferrerpolicy = "referrerpolicy"
  raRel = "rel"
  raRequired = "required"
  raReversed = "reversed"
  raRows = "rows"
  raSelected = "selected"
  raSizeInput = "size"
  raSizeSelect = "size"
  raSizeStr = "size"
  raSizes = "sizes"
  raSrc = "src"
  raSrcset = "srcset"
  raTarget = "target"
  raType = "type"
  raUsemap = "usemap"
  raValueLong = "value"
  raValueProgress = "value"
  raValueStr = "value"
  raValuetype = "valuetype"
  raWidth = "width"
  # super-global attributes
  raAutofocus = "autofocus"
  raDir = "dir"
  raHidden = "hidden"
  raLang = "lang"
  raTitle = "title"

const ReflectMap = [
  # non-global attributes
  raAlt: makes(satAlt),
  raCite: makeurl(satCite),
  raColor: makesnull(satColor),
  raCols: makeul(satCols, 20u32),
  raContent: makes(satContent),
  raCrossorigin: makeco(satCrossorigin),
  raData: makeurl(satData),
  raDatetime: makes(satDatetime),
  raDisabled: makeb(satDisabled),
  raEncoding: makes(satEncoding),
  raEnctype: makes(satEnctype),
  raFace: makes(satFace),
  raFor: makes(satFor),
  raForm: makeform(),
  raFormmethod: makem(satFormmethod),
  raHeight: makeul(satHeight, 150u32),
  raHref: makeurl(satHref),
  raHttpequiv: makes(satHttpEquiv),
  raIsmap: makeb(satIsmap),
  raMax: makedgz(satMax, 1),
  raMaxStr: makes(satMax),
  raMedia: makes(satMedia),
  raMethod: makem(satMethod),
  raMinStr: makes(satMin),
  raName: makes(satName),
  raNovalidate: makeb(satNovalidate),
  raOpen: makes(satOpen),
  raReferrerpolicy: makerp(satReferrerpolicy),
  raRel: makes(satRel),
  raRequired: makeb(satRequired),
  raReversed: makeb(satReversed),
  raRows: makeul(satRows, 1u32),
  raSelected: makeb(satSelected),
  raSizeInput: makeulgz(satSize, 20u32),
  raSizeSelect: makeulgz(satSize, 0u32),
  raSizeStr: makes(satSize),
  raSizes: makes(satSizes),
  raSrc: makeurl(satSrc),
  raSrcset: makes(satSrcset),
  raTarget: makes(satTarget),
  raType: makes(satType),
  raUsemap: makes(satUsemap),
  raValueLong: makel(satValue),
  raValueProgress: makedgzc(satValue, 0),
  raValueStr: makes(satValue),
  raValuetype: makedgz(satValue, 0),
  raWidth: makeul(satWidth, 300u32),

  # super-global attributes
  raAutofocus: makeb(satAutofocus),
  raDir: makedir(),
  raHidden: makeb(satHidden),
  raLang: makes(satLang),
  raTitle: makes(satTitle),
]

const SuperGlobalAttrs = [raAutofocus, raTitle, raLang, raDir, raHidden]

static:
  # In the reflection magic we allocate 9 bits to attribute names and 7 bits
  # to class names.
  chaAssert ReflectMap.len < 512

proc jsReflectGet0(ctx: JSContext; htmlElement: HTMLElement; magic: cint):
    JSValue =
  let entry = ReflectMap[ReflectedAttr(uint16(magic) and 0x1FF)]
  let name = entry.attrname
  case entry.t
  of rtStr, rtStrNull: return ctx.toJS(htmlElement.asElement.attr(name))
  of rtUrl:
    let s = htmlElement.asElement.attr(name)
    let url = htmlElement.asNode.document.parseURL0(s)
    if url != nil:
      return ctx.toJS(url.toStr())
    return ctx.toJS(s)
  of rtReferrerPolicy:
    if s := htmlElement.referrerPolicy:
      return ctx.toJS($s)
    return ctx.toJS("")
  of rtCrossOrigin:
    case (let co = htmlElement.crossOrigin; co)
    of caNoCors: return JS_NULL
    else: return ctx.toJS($co)
  of rtMethod:
    return ctx.toJS(htmlElement.getFormMethodAttr(name))
  of rtDir:
    let value = htmlElement.asElement.attr(name)
    if value in [str("ltr"), str("rtl"), str("auto")]:
      return ctx.toJS(value)
    return ctx.toJS("")
  of rtForm: return ctx.toJS(htmlElement.getElementForm())
  of rtBool: return ctx.toJS(htmlElement.asElement.attrb(name))
  of rtLong:
    let i = cast[int32](entry.u)
    return ctx.toJS(htmlElement.asElement.attrl(name).get(i))
  of rtUlong: return ctx.toJS(htmlElement.asElement.attrul(name).get(entry.u))
  of rtUlongGz:
    return ctx.toJS(htmlElement.asElement.attrulgz(name).get(entry.u))
  of rtDoubleGz, rtDoubleGzClamp:
    # we do not have fractional default values, so we actually store them
    # as uint32 and convert here.
    let f = float32(entry.u)
    return ctx.toJS(htmlElement.asElement.attrdgz(name).get(f))

proc jsReflectSet0(ctx: JSContext; htmlElement: HTMLElement; val: JSValueConst;
    magic: cint): JSValue {.cdecl.} =
  let entry = ReflectMap[ReflectedAttr(uint16(magic) and 0x1FF)]
  let name = entry.attrname
  case entry.t
  of rtStr, rtUrl, rtReferrerPolicy, rtMethod, rtDir:
    var x: DOMString
    ?ctx.fromJS(val, x)
    htmlElement.asElement.setAttr(ctx, name, x)
  of rtStrNull:
    var x: DOMStringEmpty
    ?ctx.fromJS(val, x)
    htmlElement.asElement.setAttr(ctx, name, DOMString(x))
  of rtCrossOrigin:
    if JS_IsNull(val):
      htmlElement.asElement.delAttr(ctx, name.view())
    else:
      var x: DOMString
      ?ctx.fromJS(val, x)
      htmlElement.asElement.setAttr(ctx, name, x)
  of rtBool:
    var x: bool
    ?ctx.fromJS(val, x)
    if x:
      htmlElement.asElement.setAttr(ctx, name, domStr(""))
    else:
      htmlElement.asElement.delAttr(ctx, name.view())
  of rtLong:
    var x: int32
    ?ctx.fromJS(val, x)
    htmlElement.asElement.setAttr(ctx, name, x.toStr().asDOMString)
  of rtUlong:
    var x: uint32
    ?ctx.fromJS(val, x)
    htmlElement.asElement.setAttr(ctx, name, x.toStr().asDOMString)
  of rtUlongGz:
    var x: uint32
    ?ctx.fromJS(val, x)
    if x > 0:
      htmlElement.asElement.setAttr(ctx, name, x.toStr().asDOMString)
  of rtDoubleGz, rtDoubleGzClamp:
    var x: float64
    ?ctx.fromJS(val, x)
    if classify(x) in {fcInf, fcNegInf, fcNan}:
      return JS_ThrowTypeError(ctx, "double expected")
    if x > 0:
      htmlElement.asElement.setAttr(ctx, name, dtoa(x).asDOMString)
    elif entry.t == rtDoubleGzClamp:
      htmlElement.asElement.setAttr(ctx, name, domStr("0"))
  of rtForm: discard
  return JS_UNDEFINED

proc jsReflectGet(ctx: JSContext; this: JSValueConst; magic: cint): JSValue
    {.cdecl.} =
  let element = ctx.getReflectElement(this, magic)
  if element == nil:
    return JS_EXCEPTION
  ctx.jsReflectGet0(cast[HTMLElement](element), magic)

proc jsReflectSet(ctx: JSContext; this, val: JSValueConst; magic: cint):
    JSValue {.cdecl.} =
  let element = ctx.getReflectElement(this, magic)
  if element == nil:
    return JS_EXCEPTION
  ctx.jsReflectSet0(cast[HTMLElement](element), val, magic)

proc jsReflectEventGet(ctx: JSContext; this: JSValueConst; magic: cint):
    JSValue {.cdecl.} =
  var element: ptr HTMLElementObj
  ?ctx.fromJS(this, element)
  let name = StaticAtom(magic)
  let this = HTMLElement(element).getEventTarget(name)
  if this == nil:
    return JS_UNDEFINED
  return ctx.eventReflectGetImpl(this, name)

proc jsReflectEventSet(ctx: JSContext; this, val: JSValueConst; magic: cint):
    JSValue {.cdecl.} =
  var element: ptr HTMLElementObj
  ?ctx.fromJS(this, element)
  let name = StaticAtom(magic)
  let target = HTMLElement(element).getEventTarget(name)
  if target == nil:
    return JS_UNDEFINED
  return ctx.eventReflectSetImpl(target, val, name)

jsClassPublicDef(HTMLElement):
  jsextends ElementDef

  proc dataset(element: HTMLElement): DOMStringMap {.jsnfget.} =
    var dataset = element.asElement.getAccessor(satDataset) as DOMStringMap
    if dataset == nil:
      dataset = element.realm.jsNew DOMStringMapObj(target: element)
      if dataset != nil:
        element.asElement.addAccessor(dataset.asElementAccessor, satDataset)
    move(dataset)

  proc click(ctx: JSContext; element: HTMLElement) {.jsfunc.} =
    let event = ctx.newEvent(satClick, element.asEventTarget, bubbles = true,
      cancelable = true)
    if event != nil:
      let canceled = ctx.dispatch(element.asEventTarget, event)
      if not canceled:
        let window = ctx.getWindow()
        if window != nil:
          window.click(element)

template htmlClassDef(name: untyped) =
  jsClassDef(name):
    jsextends HTMLElementDef

# HTMLHyperlinkElementUtils (for <a> and <area>)
proc reinitURL*(element: Element): Opt[URL] =
  let u = element.findAttr(satHref)
  if u != uint32.high:
    let url = element.asNode.document.parseURL0(element.attrs[u].value)
    if url != nil and url.schemeType != stBlob:
      return ok(url)
  return err()

proc hyperlinkGet(ctx: JSContext; this: JSValueConst; magic: cint): JSValue
    {.cdecl.} =
  var element: Element
  ?ctx.fromJS(this, element)
  let magic = JSStrRef(magic)
  if url := element.reinitURL():
    let href = ?trace(ctx.toJS(url))
    return ctx.getProperty(href.vc, magic).toJSValue()
  if magic == jstHref:
    return ctx.toJS(element.attr(satHref))
  if magic == jstProtocol:
    return ctx.toJS(":")
  return ctx.toJS("")

proc hyperlinkSet(ctx: JSContext; this, val: JSValueConst; magic: cint): JSValue
    {.cdecl.} =
  var element: Element
  ?ctx.fromJS(this, element)
  let magic = JSStrRef(magic)
  if magic == jstHref:
    var s: DOMString
    ?ctx.fromJS(val, s)
    element.setAttr(ctx, satHref, s)
    return JS_UNDEFINED
  if url := element.reinitURL():
    let href = ?trace(ctx.toJS(url))
    let res = JS_SetProperty(ctx, href.vc, ctx.getAtom(magic),
      JS_DupValue(ctx, val))
    if res < 0:
      return JS_EXCEPTION
    var ds: DOMString
    ?ctx.fromJS(href.vc, ds)
    element.setAttr(ctx, satHref, ds)
  return JS_UNDEFINED

jsClassPublicDef(HTMLHyperlinkElement): # fake class
  jsextends HTMLElementDef

# <a>
jsClassPublicDef(HTMLAnchorElement):
  jsextends HTMLHyperlinkElementDef

  proc toString(this: HTMLAnchorElement): Str {.jsfunc.} =
    if href := this.asElement.reinitURL():
      return href.toStr()
    return str("")

  proc getRelList(this: HTMLAnchorElement): DOMTokenList {.
      jsnfget: "relList".} =
    this.asElement.getDOMTokenList(this.relList, satRel)

  proc setRelList(ctx: JSContext; this: HTMLAnchorElement;
      ds: sink DOMString) {.jsfset: "relList".} =
    this.asElement.setAttr(ctx, satRel, ds)

# <audio>
proc newAudio(ctx: JSContext; this_target: JSValueConst; argc: cint;
    argv: JSValueConstArray): JSValue {.cdecl.} =
  let document = ctx.getDocument()
  let this = document.newHTMLElement(ttAudio)
  if argc >= 1 and not JS_IsUndefined(argv[0]):
    var ds: DOMString
    ?ctx.fromJS(argv[0], ds)
    this.asElement.setAttr(ctx, satSrc, ds)
  ctx.toJS(this)

# <base>
jsClassDef(HTMLBaseElement):
  jsextends HTMLElementDef

  proc href(ctx: JSContext; base: HTMLBaseElement): Str {.jsfget.} =
    let document = base.asNode.document
    let url = parseURL0(base.asElement.attr(satHref), ctx,
      document.fallbackBaseURL)
    if url != nil:
      return url.toStr()
    return str("")

# <canvas>
type ToBlobEnv {.final.} = ref object of BlobOpaque
  callback: JSCallback
  isPNG: bool
  this: HTMLCanvasElement
  url: URL

proc onFinishToBlob(response: Response; opaque: RootRef; success: bool) =
  let env = ToBlobEnv(opaque)
  let callback = move(env.callback)
  let this = env.this
  let ctx = this.realm
  if not success:
    return
  let blob = response.onFinishBlob(env)
  let jsBlob = trace(ctx.toJSNew(blob))
  if JS_IsException(jsBlob.vc):
    return
  let window = this.asNode.document.window
  let res = trace(ctx.invokeCallback(callback, JS_UNDEFINED.vc, jsBlob.vc))
  if JS_IsException(res.vc):
    window.console.error(str("Exception in canvas toBlob:"),
      ctx.getExceptionMsg())

proc toBlob1(opaque: RootRef; response: Response) =
  let env = ToBlobEnv(opaque)
  let this = env.this
  let ctx = this.realm
  if response == nil:
    let callback = move(env.callback)
    if not env.isPNG:
      # Redo as PNG.  (Yes, this is spec-mandated.)
      ctx.toBlob(this, callback, str("image/png"))
    else: # the png encoder doesn't work...
      let window = ctx.getGlobal()
      window.console.error("missing/broken PNG encoder")
  else:
    response.onFinish = onFinishToBlob
    let window = ctx.getGlobal()
    window.loader.blob(response, env)

proc toBlob0(opaque: RootRef; response: Response) =
  let env = ToBlobEnv(opaque)
  if response == nil:
    return
  let this = env.this
  let ctx = this.realm
  let headers = ctx.newHeaders(hgRequest, @{
    byteStr("Cha-Image-Dimensions"):
      initDimsHeader(this.bitmap.width, this.bitmap.height)
  })
  if headers != nil:
    let request = ctx.newRequest(
      env.url,
      httpMethod = hmPost,
      headers = headers,
      body = RequestBody(t: rbtOutput, outputId: response.outputId)
    )
    if request != nil:
      let window = ctx.getWindow()
      window.corsFetch(request, toBlob1, env)
      window.loader.close(response)

jsClassDef(HTMLCanvasElement):
  jsextends HTMLElementDef

  proc getContext*(jctx: JSContext; this: HTMLCanvasElement;
      contextId: DOMString; options = JS_UNDEFINED.vc):
      CanvasRenderingContext2D {.jsfunc.} =
    if contextId.asStr == "2d":
      if this.ctx2d == nil:
        let window = jctx.getWindow()
        let loader = window.loader
        let ctx2d = create2DContext(loader, this.asEventTarget, this.bitmap,
          options)
        if ctx2d != nil:
          this.ctx2d = ctx2d
          window.pendingCanvasCtls.add(ctx2d)
      return this.ctx2d
    return CanvasRenderingContext2D(nil)

  proc toBlob(ctx: JSContext; this: HTMLCanvasElement; callback: JSCallback;
      contentType = str("image/png"); qualityVal = JS_UNDEFINED.vc)
      {.jsfunc.} =
    let contentType = contentType.toLowerAscii()
    if not contentType.startsWith("image/") or this.bitmap.cacheId == 0:
      return
    let url = parseURL0(initStrM("img-codec+", contentType.after('/'),
      ":encode"), ctx)
    if url == nil:
      return
    let headers = ctx.newHeaders(hgRequest, @{
      byteStr("Cha-Image-Dimensions"):
        initDimsHeader(this.bitmap.width, this.bitmap.height)
    })
    if headers == nil:
      return
    if JS_IsNumber(qualityVal):
      # standard-compliant special case; it also means that we don't have to
      # propagate exceptions here (as nothing can throw one)
      var quality: float64
      if ctx.fromJS(qualityVal, quality).isOk and
          0 <= quality and quality <= 1:
        quality *= 99
        quality += 1
        headers.add(byteStr("Cha-Image-Quality"), dtoa(quality).asByteString)
    let request = ctx.newRequest(
      str("img-codec+x-cha-canvas:decode"),
      httpMethod = hmPost,
      body = RequestBody(t: rbtCache, cacheId: this.bitmap.cacheId),
      internal = true
    )
    if request == nil:
      return
    let env = ToBlobEnv(
      callback: callback,
      isPNG: contentType == "image/png",
      this: this,
      url: url
    )
    let window = ctx.getWindow()
    window.corsFetch(request, toBlob0, env)

# <details>
proc initDetails(this: HTMLElement; document: Document): Opt[void] =
  let shadow = this.asElement.attachShadowInternal(
    ShadowRootInit(mode: srmClosed, slotAssignment: samNamed),
    document.customElements
  )
  let defaultSummary = document.newHTMLElement(ttSummary)
  let text = document.createTextNode(domStr("Details"))
  let slot1 = document.newHTMLElement(ttSlot)
  let slot2 = document.newHTMLElement(ttSlot)
  let style = document.newHTMLElement(ttStyle)
  let styleText = document.createTextNode(domStr("""
:host summary {
  display: list-item;
  counter-increment: list-item 0;
  list-style: disclosure-closed inside;
}
:host([open]) summary {
  list-style-type: disclosure-open;
}
"""))
  if shadow == nil or defaultSummary == nil or text == nil or slot1 == nil or
      slot2 == nil or style == nil or styleText == nil:
    return err()
  let realm = document.realm
  defaultSummary.asParentNode.append(realm, text.asNode)
  slot1.asParentNode.append(realm, defaultSummary.asNode)
  shadow.asParentNode.append(realm, slot1.asNode)
  shadow.asParentNode.append(realm, slot2.asNode)
  style.asParentNode.append(realm, styleText.asNode)
  shadow.asParentNode.append(realm, style.asNode)
  #TODO content-visibility
  slot2.asElement.setAttr(realm, satStyle, domStr("display: none"))
  ok()

proc clickSummary*(this: HTMLElement; ctx: JSContext) =
  var parent = this.asNode.parentElement
  if parent.tagType == ttSlot:
    let root = parent.asNode.parentNode as ShadowRoot
    if root != nil:
      parent = root.host
  if parent.tagType == ttDetails:
    let u = parent.findAttr(satOpen.view())
    if u == uint32.high:
      parent.setAttr(ctx, satOpen, domStr(""))
    else:
      parent.delAttr(ctx, u)

proc filterDetailsTask(source: JSTaskSource; env: JSTaskEnv; opaque: RootRef):
    bool =
  let aux = DetailsTaskEnv(opaque)
  if env of DetailsTaskEnv:
    let env = DetailsTaskEnv(env)
    if env.element == aux.element:
      aux.oldState = env.oldState
      return true
  false

proc findOpenDetailsInGroup(element: Element; value: Str): Element =
  let root = element.asNode.rootNode as ParentNode
  for other in root.elementDescendants(ttDetails):
    if other.asElement != element and
        other.asElement.attr(satName) == value and
        other.asElement.attrb(satOpen):
      return other.asElement
  Element(nil)

proc toggleDetailsTask(ctx: JSContext; env: JSTaskEnv): Opt[void] =
  let env = DetailsTaskEnv(env)
  let element = move(env.element)
  let event = element.realm.newToggleEvent(satToggle.view(), ToggleEventInit(
    oldState: if env.oldState: satOpen.view() else: satClosed.view(),
    newState: if env.open: satOpen.view() else: satClosed.view()
  ))
  if event != nil:
    discard ctx.dispatch(element.asEventTarget, event.asEvent)
  ok()

# <img>
proc newImage(ctx: JSContext; _: JSValueConst; argc: cint;
    argv: JSValueConstArray): JSValue {.cdecl.} =
  let document = ctx.getDocument()
  let this = document.newHTMLElement(ttImg)
  if argc >= 1 and not JS_IsUndefined(argv[0]):
    var x: uint32
    ?ctx.fromJS(argv[0], x)
    this.asElement.setAttr(ctx, satWidth, x.toStr().asDOMString)
  if argc >= 2 and not JS_IsUndefined(argv[1]):
    var x: uint32
    ?ctx.fromJS(argv[1], x)
    this.asElement.setAttr(ctx, satHeight, x.toStr().asDOMString)
  ctx.toJS(this)

proc getImageRect(this: HTMLImageElement): tuple[w, h: float64] =
  let window = this.asNode.document.window
  if window != nil and window.settings.scripting == smApp:
    window.ensureLayout(this.asElement)
    let objs = getClientRects(this.asElement, firstOnly = true,
      blockOnly = false)
    if objs.len > 0:
      return (objs[0].width, objs[0].height)
  let bitmap = this.bitmap
  if bitmap == nil:
    return (0'f64, 0'f64)
  let this = this.asElement
  let width = float64(this.attrul(satWidth).get(uint32(bitmap.width)))
  let height = float64(this.attrul(satHeight).get(uint32(bitmap.height)))
  return (width, height)

jsClassPublicDef(HTMLImageElement):
  jsextends HTMLElementDef

  proc width(this: HTMLImageElement): uint32 {.jsfget.} =
    return uint32(this.getImageRect().w)

  proc setWidth(ctx: JSContext; this: HTMLImageElement; u: uint32) {.
      jsfset: "width".} =
    this.asElement.setAttr(ctx, satWidth, u.toStr().asDOMString)

  proc height(this: HTMLImageElement): uint32 {.jsfget.} =
    return uint32(this.getImageRect().h)

  proc setHeight(ctx: JSContext; this: HTMLImageElement; u: uint32) {.
      jsfset: "height".} =
    this.asElement.setAttr(ctx, satHeight, u.toStr().asDOMString)

# SheetElement
proc findPrevSheet(this: SheetElement): CSSStylesheet =
  var node = this.asNode.previousDescendant()
  while node != nil:
    if node of SheetElement:
      let element = SheetElement(node)
      if element.sheetTail != nil:
        return element.sheetTail
    node = node.previousDescendant()
  nil

proc findNextSheet(this: SheetElement): CSSStylesheet =
  var node = this.asNode.nextDescendant(Node(nil))
  while node != nil:
    let element = node as SheetElement
    if element != nil and element.sheetHead != nil:
      return element.sheetHead
    node = node.nextDescendant(Node(nil))
  nil

proc isDisabled(this: SheetElement): bool =
  let document = this.asNode.document
  let window = document.window
  if window == nil or not window.settings.styling:
    return true
  if (let link = this as HTMLLinkElement; link != nil):
    return link.isDisabled()
  else:
    let style = this as HTMLStyleElement
    let title = style.asElement.attr(satTitle)
    return title != "" and title != document.sheetTitle

proc insertSheet(this: SheetElement) =
  let root = this.asNode.rootNode as RootNode
  if this.sheetHead != nil and root != nil:
    chaAssert this.sheetHead.prev == nil and this.sheetTail.next == nil
    let prev = this.findPrevSheet()
    let next = this.findNextSheet()
    if prev != nil:
      prev.next = this.sheetHead
      this.sheetHead.prev = prev
    else:
      root.authorSheetsHead = this.sheetHead
    this.sheetTail.next = next
    if next != nil:
      next.prev = this.sheetTail
    if root.ruleMap != nil and not this.isDisabled():
      if next == nil:
        for sheet in this.sheets:
          root.ruleMap.add(sheet)
      else:
        root.ruleMap = nil
    if root.asNode.isConnected():
      let html = root.asNode.document.asParentNode.firstElementChild
      if html != nil:
        html.invalidate()

proc removeSheet(this: SheetElement; oldRootNode: RootNode) =
  if this.sheetHead != nil and oldRootNode != nil:
    let prev = this.sheetHead.prev
    let next = this.sheetTail.next
    if prev == nil:
      oldRootNode.authorSheetsHead = next
    else:
      prev.next = next
    if next != nil:
      next.prev = prev
    if not this.isDisabled():
      oldRootNode.ruleMap = nil
    this.sheetHead.prev = nil
    this.sheetTail.next = nil
    let html = oldRootNode.asNode.document.asParentNode.firstElementChild
    if html != nil:
      html.invalidate()

proc updateSheet(this: SheetElement; head, tail: CSSStylesheet) =
  this.removeSheet(this.asNode.rootNode as RootNode)
  this.sheetHead = head
  this.sheetTail = tail
  this.insertSheet()

proc updateDisabled(this: SheetElement) =
  let disabled = this.isDisabled()
  if this.sheetHead != nil:
    var invalid = false
    for sheet in this.sheets:
      if sheet.disabled != disabled:
        sheet.disabled = disabled
        invalid = true
    if invalid:
      let document = this.asNode.document
      document.ruleMap = nil
      let root = document.asParentNode.firstElementChild
      if root != nil:
        root.invalidate()

jsClassDef(SheetElement): # fake class
  jsextends HTMLElementDef

# <link>
proc isDisabled(link: HTMLLinkElement): bool =
  let window = link.asNode.document.window
  if window == nil or not window.settings.styling:
    return true
  let title = link.asElement.attr(satTitle)
  if title == "":
    return link.relList.containsIgnoreCase(satAlternate) or
      not link.enabled.get(true)
  case link.enabled
  of obNone: return link.asNode.document.sheetTitle != title
  of obTrue: return false
  of obFalse: return true

jsClassDef(HTMLLinkElement):
  jsextends SheetElementDef

  proc getRelList(this: HTMLLinkElement): DOMTokenList {.jsfget: "relList".} =
    this.asElement.getDOMTokenList(this.relList, satRel)

  proc setRelList(ctx: JSContext; this: HTMLLinkElement; s: sink DOMString) {.
      jsfset: "relList".} =
    this.asElement.setAttr(ctx, satRel, s)

# <progress>
jsClassRaw(HTMLProgressElementDef, "HTMLProgressElement"):
  jsextends HTMLElementDef

  proc position(this: Element): float64 {.jsfget.} =
    return this.getProgressPosition()

# <style>
proc updateSheetFinish(window: Window; this: SheetElement; res: LoadSheetResult;
    env: ParseSheetEnv; i: int) =
  this.updateSheet(res.head, res.tail)
  if this.asNode.isConnected():
    let disabled = this.isDisabled()
    for sheet in this.sheets:
      sheet.disabled = disabled

proc updateSheet*(this: HTMLStyleElement) =
  let document = this.asNode.document
  let window = document.window
  if window != nil and window.settings.styling:
    window.parseStylesheet(this.asSheetElement, this.asNode.textContent.asStr,
      document.baseURL, DefaultCharset, CAtomNull, updateSheetFinish, nil, 0)
  elif this.sheetHead != nil:
    this.asSheetElement.updateDisabled()

jsClassPublicDef(HTMLStyleElement):
  jsextends SheetElementDef

# <script>
proc markAsReady(element: HTMLScriptElement; res: ScriptResult) =
  element.scriptResult = res
  if element.onReady != nil:
    element[].onReady(element)
    element.onReady = nil
  element.delayingTheLoadEvent = false

proc scriptOnReadyRunInParser(element: HTMLScriptElement) =
  element.readyForParserExec = true

proc scriptOnReadyNoParser(element: HTMLScriptElement) =
  let prepdoc = element.preparationTimeDocument
  if prepdoc.scriptsToExecInOrder == element:
    while prepdoc.scriptsToExecInOrder != nil:
      let script = prepdoc.scriptsToExecInOrder
      if script.scriptResult == nil:
        break
      script.execute()
      let next = prepdoc.scriptsToExecInOrder.next
      prepdoc.scriptsToExecInOrder = next
      if next == nil:
        prepdoc.scriptsToExecInOrderTail = HTMLScriptElement(nil)

proc scriptOnReadyAsync(element: HTMLScriptElement) =
  let prepdoc = element.preparationTimeDocument
  element.execute()
  var it = prepdoc.scriptsToExecSoon
  if it == element:
    prepdoc.scriptsToExecSoon = element.next
  else:
    while it != nil:
      if it.next == element:
        it.next = element.next
        break
      it = it.next

proc fetchClassicScript(element: HTMLScriptElement; url: URL;
    cors: CORSAttribute; onComplete: OnCompleteProc): Response =
  if not element.asElement.scriptingEnabled:
    element.markAsReady(ScriptResult(t: srtNull))
    return Response(nil)
  let ctx = element.realm
  let window = ctx.getWindow()
  let request = ctx.createPotentialCORSRequest(url, rdScript, cors)
  request.client = window.asRootRef
  return window.loader.doRequest(request)

proc fetchExternalModuleGraph(element: HTMLScriptElement; ctx: JSContext;
    url: URL; options: ScriptOptions; onComplete: OnCompleteProc) =
  if not element.asElement.scriptingEnabled:
    element.onComplete(ScriptResult(t: srtNull))
    return
  element.fetchSingleModule(
    ctx,
    url,
    rdScript,
    options,
    parseURL0("about:client", ctx),
    isTopLevel = true,
    onComplete = proc(element: HTMLScriptElement; res: ScriptResult) =
      if res.t == srtNull:
        element.onComplete(res)
      else:
        element.fetchDescendantsAndLink(res.script, rdScript, onComplete)
  )

proc fetchInlineModuleGraph(element: HTMLScriptElement; sourceText: Str;
    url: URL; options: ScriptOptions; onComplete: OnCompleteProc) =
  let window = element.asNode.document.window
  let ctx = window.realm #TODO element realm?
  let res = ctx.newJSModuleScript(sourceText, url, options, window.settings)
  if JS_IsException(res.script.record):
    window.logException(res.script.baseURL)
    element.onComplete(ScriptResult(t: srtNull))
  else:
    element.fetchDescendantsAndLink(res.script, rdScript, onComplete)

proc fetchDescendantsAndLink(element: HTMLScriptElement; script: Script;
    destination: RequestDestination; onComplete: OnCompleteProc) =
  let window = element.asNode.document.window
  let ctx = window.realm #TODO element realm?
  let record = script.record
  if JS_ResolveModule(ctx, record.vc) < 0 or
      ctx.setImportMeta(record.vc, true) == fjErr:
    window.logException(script.baseURL)
  else:
    let rt = JS_GetRuntime(ctx)
    let inScript = rt.getOpaque().inScript
    block:
      let res = ctx.evalFunction(record.toJSValue()) # consumes record
      if JS_IsException(res):
        window.logException(script.baseURL)
      # note: res is discarded in the spec too
    rt.cleanUpScript(inScript)

type
  FetchModuleEnv {.final.} = ref object of BlobOpaque
    window: Window
    element: HTMLScriptElement
    settings: EnvironmentSettings
    url: URL
    moduleType: ModuleType
    referrerPolicy: Opt[ReferrerPolicy]
    onComplete: OnCompleteProc
    options: ScriptOptions

proc onFinishFetchModule(response: Response; opaque: RootRef; success: bool) =
  let env = FetchModuleEnv(opaque)
  let url = env.url
  let window = env.window
  let settings = env.settings
  let element = env.element
  let moduleType = env.moduleType
  let onComplete = env.onComplete
  let contentType = response.getContentType()
  let ctx = window.realm #TODO element realm?
  if not success:
    let res = ScriptResult(t: srtNull)
    settings.moduleMap.put(url, moduleType, res)
    element.onComplete(res)
  elif contentType.isJavaScriptType():
    let source = env.takeBuf().toStr().toValidUTF8()
    let res = ctx.newJSModuleScript(source, url, env.options, settings)
    #TODO can't we just return null from newJSModuleScript?
    if JS_IsException(res.script.record.vc):
      window.logException(res.script.baseURL)
      element.onComplete(ScriptResult(t: srtNull))
    else:
      if env.referrerPolicy.isOk:
        res.script.options.referrerPolicy = env.referrerPolicy
      # set & onComplete both take ownership
      settings.moduleMap.put(url, moduleType, res)
      element.onComplete(res)
  else:
    #TODO non-JS modules
    discard

proc fetchSingleModuleResponse(opaque: RootRef; response: Response) =
  let env = FetchModuleEnv(opaque)
  if response == nil:
    let res = ScriptResult(t: srtNull)
    env.settings.moduleMap.put(env.url, env.moduleType, res)
    env.onComplete(env.element, res)
  else:
    env.referrerPolicy = response.getReferrerPolicy()
    response.onFinish = onFinishFetchModule
    env.window.loader.blob(response, env)

proc fetchSingleModule(element: HTMLScriptElement; ctx: JSContext; url: URL;
    destination: RequestDestination; options: ScriptOptions;
    referrer: URL; isTopLevel: bool; onComplete: OnCompleteProc) =
  let moduleType = mtJavascript
  #TODO moduleRequest
  let window = ctx.getWindow()
  let settings = window.settings
  let res = settings.moduleMap.get(url, moduleType)
  if res != nil:
    if res.t == srtFetching:
      #TODO await value
      chaAssert false
    element.onComplete(res)
    return
  let destination = moduleType.moduleTypeToRequestDest(destination)
  let mode = if destination in {rdWorker, rdSharedworker, rdServiceworker}:
    rmSameOrigin
  else:
    rmCors
  #TODO client
  #TODO initiator type
  let request = ctx.newRequest(
    url,
    referrer = referrer,
    destination = destination,
    mode = mode
  )
  #TODO set up module script request
  #TODO performFetch
  let opaque = FetchModuleEnv(
    window: window,
    element: element,
    url: url,
    settings: settings,
    moduleType: moduleType,
    onComplete: onComplete,
    options: options,
  )
  window.fetch(request, fetchSingleModuleResponse, opaque)

proc execute*(element: HTMLScriptElement) =
  let document = element.asNode.document
  let realm = element.realm
  let window = realm.getWindow()
  if document != element.preparationTimeDocument or window == nil:
    return
  let i = document.findRenderBlocking(element.asElement)
  if i >= 0:
    document.renderBlockingElements.del(i)
  #TODO this should work eventually (when module & importmap are implemented)
  #chaAssert element.scriptResult != nil
  if element.scriptResult == nil:
    return
  if element.scriptResult.t == srtNull:
    window.fireEvent(satError, element.asEventTarget, bubbles = false,
      cancelable = false)
    return
  let needsInc = element.external or element.scriptType == stModule
  if needsInc:
    inc document.ignoreDestructiveWrites
  case element.scriptType
  of stClassic:
    let oldCurrentScript = document.currentScript
    document.currentScript = if not (element.asNode.rootNode of ShadowRoot):
      element
    else:
      HTMLScriptElement(nil)
    let script = element.scriptResult.script
    if JS_IsException(script.record.vc):
      window.logException(script.baseURL)
    else:
      if window.settings.scripting != smFalse:
        element.prepare()
        let rt = JS_GetRuntime(realm)
        let inScript = rt.getOpaque().inScript
        let record = script.record.toJSValue()
        let ret = realm.evalFunction(record) # consumes record
        if JS_IsException(ret):
          window.logException(script.baseURL)
        rt.cleanUpScript(inScript)
    document.currentScript = oldCurrentScript
  else: discard #TODO
  if needsInc:
    dec document.ignoreDestructiveWrites
  if element.external:
    window.fireEvent(satLoad, element.asEventTarget, bubbles = false,
      cancelable = false)

# https://html.spec.whatwg.org/multipage/scripting.html#prepare-the-script-element
proc prepare*(element: HTMLScriptElement) =
  if element.alreadyStarted:
    return
  let parserDocument = element.parserDocument
  element.parserDocument = Document(nil)
  if parserDocument != nil and not element.asElement.attrb(satAsync):
    element.forceAsync = true
  let realm = element.realm
  let window = realm.getWindow()
  let sourceText = element.asParentNode.childTextContent
  if not element.asElement.attrb(satSrc) and sourceText == "" or
      not element.asNode.isConnected or window == nil:
    return
  let typeString = if (let t = element.asElement.attr(satType); t != ""):
    t.strip(chars = AsciiWhitespace)
  elif (let l = element.asElement.attr(satLanguage); l != ""):
    initStrM("text/", l)
  else:
    str("text/javascript")
  if typeString.isJavaScriptType():
    element.scriptType = stClassic
  elif typeString.equalsIgnoreCase("module"):
    element.scriptType = stModule
  elif typeString.equalsIgnoreCase("importmap"):
    element.scriptType = stImportMap
  else:
    return
  if parserDocument != nil:
    element.parserDocument = parserDocument
    element.forceAsync = false
  element.alreadyStarted = true
  let document = element.asNode.document
  element.preparationTimeDocument = document
  if parserDocument != nil and parserDocument != document or
      not element.asElement.scriptingEnabled or
      element.asElement.attrb(satNomodule) and element.scriptType == stClassic:
    return
  #TODO content security policy
  if element.scriptType == stClassic and element.asElement.attrb(satEvent) and
      element.asElement.attrb(satFor):
    let f = element.asElement.attr(satFor).strip(chars = AsciiWhitespace)
    let event = element.asElement.attr(satEvent).strip(chars = AsciiWhitespace)
    if not f.equalsIgnoreCase("window") or
        not event.equalsIgnoreCase("onload") and
        not event.equalsIgnoreCase("onload()"):
      return
  let encoding = element.asElement.getCharset()
  let classicCORS = element.asHTMLElement.crossOrigin
  let parserMetadata = if element.parserDocument != nil:
    pmParserInserted
  else:
    pmNotParserInserted
  var options = ScriptOptions(
    nonce: element.internalNonce,
    integrity: element.asElement.attr(satIntegrity),
    parserMetadata: parserMetadata,
    referrerPolicy: element.asHTMLElement.referrerPolicy
  )
  let settings = window.settings #TODO pass it as param instead
  var response: Response
  if element.asElement.attrb(satSrc):
    let src = element.asElement.attr(satSrc)
    let url = document.parseURL0(src)
    element.external = src != "" and element.scriptType != stImportMap
    if element.scriptType == stImportMap or url == nil:
      window.fireEvent(satError, element.asEventTarget, bubbles = false,
        cancelable = false)
      return
    if element.asElement.isRenderBlocking():
      element.asElement.blockRendering()
    element.delayingTheLoadEvent = true
    if document.findRenderBlocking(element.asElement) >= 0:
      options.renderBlocking = true
    if element.scriptType == stClassic:
      response = element.fetchClassicScript(url, classicCORS, markAsReady)
    else: # stModule
      element.fetchExternalModuleGraph(document.realm, url, options,
        markAsReady)
  else:
    let baseURL = document.baseURL
    case element.scriptType
    of stClassic:
      let script = realm.newClassicScript(sourceText, baseURL, options,
        settings)
      element.markAsReady(script)
    of stModule:
      element.delayingTheLoadEvent = true
      if element.asElement.isRenderBlocking():
        element.asElement.blockRendering()
        options.renderBlocking = true
      element.fetchInlineModuleGraph(sourceText, baseURL, options, markAsReady)
    of stImportMap:
      #TODO
      element.markAsReady(ScriptResult(t: srtNull))
  if element.scriptType == stClassic and element.asElement.attrb(satSrc) or
      element.scriptType == stModule:
    let prepdoc = element.preparationTimeDocument
    if element.asElement.attrb(satAsync) or element.forceAsync:
      element.next = prepdoc.scriptsToExecSoon
      prepdoc.scriptsToExecSoon = element
      element.onReady = scriptOnReadyAsync
    elif element.parserDocument == nil:
      let tail = prepdoc.scriptsToExecInOrderTail
      if tail != nil:
        tail.next = element
      else:
        prepdoc.scriptsToExecInOrder = element
      prepdoc.scriptsToExecInOrderTail = element
      element.onReady = scriptOnReadyNoParser
    elif element.scriptType == stModule or element.asElement.attrb(satDefer):
      let tail = element.parserDocument.scriptsToExecOnLoadTail
      if tail != nil:
        tail.next = element
      else:
        element.parserDocument.scriptsToExecOnLoad = element
      element.parserDocument.scriptsToExecOnLoadTail = element
      element.onReady = scriptOnReadyRunInParser
    else:
      element.parserDocument.parserBlockingScript = element
      element.asElement.blockRendering()
      element.onReady = scriptOnReadyRunInParser
    if response != nil:
      if response.stream == nil:
        element.markAsReady(ScriptResult(t: srtNull))
      else:
        window.loader.resume(response)
        let source = response.stream.readAll().toOpenArray()
          .decodeAll(encoding)
        response.stream.sclose()
        let script = realm.newClassicScript(source, response.url, options,
          settings, mutedErrors = false)
        element.markAsReady(script)
  else:
    #TODO if stClassic, parserDocument != nil, parserDocument has a style sheet
    # that is blocking scripts, either the parser is an XML parser or a HTML
    # parser with a script level <= 1
    element.execute()

jsClassPublicDef(HTMLScriptElement):
  jsextends HTMLElementDef

  proc mark(rt: JSRuntime; element: HTMLScriptElement; markFunc: JS_MarkFunc)
      {.jsmark.} =
    if element.scriptResult != nil:
      rt.mark(element.scriptResult, markFunc)

  proc text(this: HTMLScriptElement): Str {.jsfget.} =
    this.asParentNode.childTextContent

  proc setText(ctx: JSContext; this: HTMLScriptElement; ds: sink DOMString)
      {.jsfset: "text".} =
    this.asParentNode.replaceAll(ctx, ds)

# <slot>
type AssignedNodesOptions = object of JSDict
  flatten {.jsdefault.}: bool

jsClassDef(HTMLSlotElement):
  jsextends HTMLElementDef

  proc mark(rt: JSRuntime; this: HTMLSlotElement; markFunc: JS_MarkFunc)
      {.jsmark.} =
    for it in this.nodes:
      rt.markObj(it, markFunc)

  proc assignedNodes(this: HTMLSlotElement; elementOnly: bool;
      options = AssignedNodesOptions()): seq[Node] {.
      jsmfunc("assignedNodes", false), jsmfunc("assignedElements", true).} =
    var nodes: seq[Node] = @[]
    for node in this.nodes:
      if elementOnly or node of Element:
        if options.flatten and
            (let slot = node as HTMLSlotElement; slot != nil):
          #TODO remove recursion
          nodes.add(slot.assignedNodes(elementOnly, options))
        else:
          nodes.add(node)
    nodes

  proc assign(ctx: JSContext; this: HTMLSlotElement;
      jsNodes: varargs[JSValueConst]): Opt[void] {.jsfunc.} =
    var nodes = newSeqOfCap[JSWeakRef[NodeObj]](jsNodes.len)
    for i in 0 ..< jsNodes.len:
      let node = if (var element: Element;
          ctx.fromJS(jsNodes[i], element).isOk):
        element.asNode
      else:
        var text: Text
        ?ctx.fromJS(jsNodes[i], text)
        text.asNode
      let weak = node.toWeak()
      if weak notin nodes:
        nodes.add(weak)
    let old = move(this.manual)
    for node in old:
      let node {.cursor.} = node[]
      if node == nil:
        continue
      let slot = node.document.asRootNode.getSlot(node)
      if slot != nil:
        node.document.asRootNode.unsetSlot(node)
    for weakNode in nodes:
      let node {.cursor.} = weakNode[]
      let oldSlot = node.document.asRootNode.getSlot(node)
      if oldSlot != nil:
        var i = 0
        while i < oldSlot.manual.len:
          if oldSlot.manual[i].fastEq(node):
            break
          inc i
        if i < oldSlot.manual.len:
          oldSlot.manual.delete(i)
      # setSlot implicitly overrides the old slot assignment
      node.document.asRootNode.setSlot(node, this)
    this.manual = nodes
    this.asNode.rootNode.assignSlottableDescendants()
    ok()

# <table>
proc deleteRow(ctx: JSContext; rows: HTMLCollection; index: int32): Opt[void] =
  let nrows = rows.length
  if index < -1 or index >= int64(nrows):
    JS_ThrowDOMException(ctx, "IndexSizeError", "index out of bounds")
    return err()
  if index == -1:
    let it = rows.item(uint32(nrows - 1))
    it.asNode.remove()
  elif nrows > 0:
    let it = rows.item(uint32(index))
    it.asNode.remove()
  ok()

jsClassDef(HTMLTableElement):
  jsextends HTMLElementDef

  proc getTableChild(this: HTMLTableElement; tagType: TagType): Element {.
      jsmfget("caption", ttCaption), jsmfget("tHead", ttThead),
      jsmfget("tFoot", ttTfoot).} =
    this.asParentNode.findFirstChildOf(tagType)

  proc setTableChild(ctx: JSContext; this: HTMLTableElement; tagType: TagType;
      sect: HTMLElementNil): JSValue {.jsmfset("caption", ttCaption),
      jsmfset("tHead", ttThead), jsmfset("tFoot", ttTfoot).} =
    if sect != nil and HTMLElement(sect).tagType != tagType:
      if tagType != ttCaption and HTMLElement(sect) of HTMLTableSectionElement:
        return ctx.insertThrow("wrong element type")
      return JS_ThrowTypeError(ctx, "%s tag expected", cstring($tagType))
    let old = this.asParentNode.findFirstChildOf(tagType)
    if old != nil:
      old.asNode.remove()
    if sect == nil:
      return JS_UNDEFINED
    this.asParentNode.insertBeforeUndefined(ctx, HTMLElement(sect).asNode,
      jsNull(this.asParentNode.firstChild))

  proc getHTMLCollection(ctx: JSContext; this: HTMLTableElement;
      name: CollectionName): JSValue {.jsmfget("tBodies", cnTBodies),
      jsmfget("rows", cnTableRows).} =
    ctx.toJSNew(this.asParentNode.getHTMLCollection(name))

  proc createTableChild(ctx: JSContext; this: HTMLTableElement;
      tagType: TagType): Element {.jsmfunc("createCaption", ttCaption),
      jsmfunc("createTHead", ttThead), jsmfunc("createTBody", ttTbody),
      jsmfunc("createTFoot", ttTfoot).} =
    let before = case tagType
    of ttCaption: this.asParentNode.firstChild
    of ttThead:
      this.asParentNode.findFirstChildNotOf({ttCaption, ttColgroup}).asNode
    of ttTbody: this.asParentNode.findLastChildOf(ttTbody).asNode
    else: Node(nil) # tfoot
    var element = this.asParentNode.findFirstChildOf(tagType)
    if element == nil:
      element = this.asNode.document.newHTMLElement(tagType).asElement
      if element != nil:
        this.asParentNode.insert(ctx, element.asNode, before)
    return element

  proc deleteTableChild(ctx: JSContext; this: HTMLTableElement; tag: TagType)
      {.jsmfunc("deleteCaption", ttCaption), jsmfunc("deleteTHead", ttThead),
        jsmfunc("deleteTFoot", ttTfoot).} =
    let element = this.asParentNode.findFirstChildOf(tag)
    if element != nil:
      element.asNode.remove()

  proc insertRow(ctx: JSContext; this: HTMLTableElement; index: int32 = -1):
      Opt[HTMLElement] {.jsfunc.} =
    let rows = this.asParentNode.getHTMLCollection(cnTableRows)
    if rows == nil:
      return err() # OOM
    let nrows = rows.asCollection.getLength()
    if index < -1 or index > int64(nrows):
      JS_ThrowDOMException(ctx, "IndexSizeError", "index out of bounds")
      return err()
    let tr = this.asNode.document.newHTMLElement(ttTr)
    if nrows == 0:
      let tbody = ctx.createTableChild(this, ttTbody)
      if tbody != nil:
        tbody.asParentNode.append(ctx, tr.asNode)
    elif index == -1 or uint32(index) == nrows:
      let it = rows.item(nrows - 1)
      it.asNode.parentNode.append(ctx, tr.asNode)
    else:
      let it = rows.item(uint32(index))
      it.asNode.parentNode.insert(ctx, tr.asNode, it.asNode)
    ok(tr)

  proc deleteRow(ctx: JSContext; this: HTMLTableElement; index: int32 = -1):
      Opt[void] {.jsfunc.} =
    let rows = this.asParentNode.getHTMLCollection(cnTableRows)
    if rows == nil:
      return err() # OOM
    return ctx.deleteRow(rows, index)

# <tbody>
jsClassDef(HTMLTableSectionElement):
  jsextends HTMLElementDef

  proc rows(this: HTMLTableSectionElement): HTMLCollection {.jsnfget.} =
    this.asParentNode.getHTMLCollection(cnSectionRows)

  proc insertRow(ctx: JSContext; this: HTMLTableSectionElement;
      index: int32 = -1): Opt[HTMLElement] {.jsfunc.} =
    let rows = this.rows()
    if rows == nil:
      return err() # OOM
    let nrows = rows.asCollection.getLength()
    if index < -1 or index > int64(nrows):
      JS_ThrowDOMException(ctx, "IndexSizeError", "index out of bounds")
      return err()
    let tr = this.asNode.document.newHTMLElement(ttTr)
    let before = if index == -1 or index == int64(nrows):
      Node(nil)
    else:
      rows.item(uint32(index)).asNode
    this.asParentNode.insert(ctx, tr.asNode, before)
    ok(tr)

  proc deleteRow(ctx: JSContext; this: HTMLTableSectionElement;
      index: int32 = -1): Opt[void] {.jsfunc.} =
    let rows = this.rows()
    if rows == nil:
      return err() # OOM
    return ctx.deleteRow(rows, index)

# <tr>
jsClassDef(HTMLTableRowElement):
  jsextends HTMLElementDef

  proc cells(this: HTMLTableRowElement): HTMLCollection {.jsnfget.} =
    this.asParentNode.getHTMLCollection(cnCells)

  proc rowIndex(this: HTMLTableRowElement): int {.jsfget.} =
    let table = this.asNode.findAncestor(ttTable) as HTMLTableElement
    if table == nil:
      return -1
    let rows = table.asParentNode.getHTMLCollection(cnTableRows)
    if rows == nil:
      return -1
    rows.asCollection.findNode(this.asNode)

  proc sectionRowIndex(this: HTMLTableRowElement): int {.jsfget.} =
    let parent = this.asNode.parentElement
    if parent.tagType == ttTable:
      return this.rowIndex()
    if (let parent = parent as HTMLTableSectionElement; parent != nil):
      let rows = parent.rows()
      if rows != nil:
        return rows.asCollection.findNode(this.asNode)
    return -1

# <template>
jsClassPublicDef(HTMLTemplateElement):
  jsextends HTMLElementDef

  jsget HTMLTemplateElement, content

# <title>
jsClassRaw(HTMLTitleElementDef, "HTMLTitleElement"):
  jsextends HTMLElementDef

  proc titleText(this: HTMLElement): Str {.jsfget: "text".} =
    this.asParentNode.childTextContent

  proc setTitleText(ctx: JSContext; this: HTMLElement; ds: sink DOMString) {.
      jsfset: "text".} =
    this.asParentNode.replaceAll(ctx, ds)

# media
jsClassRaw(HTMLMediaElementDef, "HTMLMediaElement"):
  jsextends HTMLElementDef

jsClassDef(HTMLVideoElement):
  jsextends HTMLMediaElementDef

jsClassDef(HTMLAudioElement):
  jsextends HTMLMediaElementDef

# misc
htmlClassDef(HTMLIFrameElement)
htmlClassDef(HTMLFrameElement)
htmlClassDef(HTMLHeadElement)
htmlClassDef(HTMLObjectElement)

template htmlClassRaw(name: untyped) =
  jsClassRaw(`name Def`, astToStr(name)):
    jsextends HTMLElementDef

htmlClassRaw(HTMLSpanElement)
htmlClassRaw(HTMLHeadingElement)
htmlClassRaw(HTMLBRElement)
htmlClassRaw(HTMLHtmlElement)
htmlClassRaw(HTMLModElement)
htmlClassRaw(HTMLParagraphElement)
htmlClassRaw(HTMLParamElement)
htmlClassRaw(HTMLDivElement)
htmlClassRaw(HTMLDListElement)
htmlClassRaw(HTMLFontElement)
htmlClassRaw(HTMLBodyElement)
htmlClassRaw(HTMLHRElement)
htmlClassRaw(HTMLUnknownElement)
htmlClassRaw(HTMLPreElement)
htmlClassRaw(HTMLTableColElement)
htmlClassRaw(HTMLTableCellElement)
htmlClassRaw(HTMLDataListElement)
htmlClassRaw(HTMLMeterElement)
htmlClassRaw(HTMLFieldSetElement)
htmlClassRaw(HTMLLegendElement)
htmlClassRaw(HTMLSelectedContentElement)
htmlClassRaw(HTMLOptGroupElement)
htmlClassRaw(HTMLMenuElement)
htmlClassRaw(HTMLUListElement)
htmlClassRaw(HTMLOListElement)
htmlClassRaw(HTMLLIElement)
htmlClassRaw(HTMLTableCaptionElement)
htmlClassRaw(HTMLMetaElement)
htmlClassRaw(HTMLTimeElement)
htmlClassRaw(HTMLQuoteElement)
htmlClassRaw(HTMLDialogElement)
htmlClassRaw(HTMLDataElement)
htmlClassRaw(HTMLTrackElement)
htmlClassRaw(HTMLPictureElement)
htmlClassRaw(HTMLSourceElement)
htmlClassRaw(HTMLMapElement)
htmlClassRaw(HTMLDetailsElement)
htmlClassRaw(HTMLEmbedElement)

# this is here so that we have access to all class ids
proc newHTMLElementInternal(tagType: TagType; document: Document):
    HTMLElement =
  let ctx = document.realm
  case tagType
  of ttTemplate:
    let content = document.createDocumentFragment()
    if content == nil:
      return HTMLElement(nil)
    let templ = ctx.jsNew HTMLTemplateElementObj(content: content)
    if templ != nil:
      templ.content.host = templ.asElement
    return templ.asHTMLElement
  of ttCanvas:
    let imageId = if document.window != nil:
      document.window.getImageId()
    else:
      -1
    let bitmap = if document.scriptingEnabled:
      NetworkBitmap(
        contentType: str("image/x-cha-canvas"),
        imageId: imageId,
        cacheId: -1,
        width: 300,
        height: 150
      )
    else:
      nil
    return (ctx.jsNew HTMLCanvasElementObj(bitmap: bitmap)).asHTMLElement
  of ttA: return (ctx.jsNew HTMLAnchorElementObj()).asHTMLElement
  of ttLink: return (ctx.jsNew HTMLLinkElementObj()).asHTMLElement
  of ttStyle: return (ctx.jsNew HTMLStyleElementObj()).asHTMLElement
  of ttScript:
    return (ctx.jsNew HTMLScriptElementObj(forceAsync: true)).asHTMLElement
  of ttBase: return (ctx.jsNew HTMLBaseElementObj()).asHTMLElement
  of ttImg: return (ctx.jsNew HTMLImageElementObj()).asHTMLElement
  of ttVideo: return (ctx.jsNew HTMLVideoElementObj()).asHTMLElement
  of ttAudio: return (ctx.jsNew HTMLAudioElementObj()).asHTMLElement
  of ttTable: return (ctx.jsNew HTMLTableElementObj()).asHTMLElement
  of ttTr: return (ctx.jsNew HTMLTableRowElementObj()).asHTMLElement
  of ttTbody, ttThead, ttTfoot:
    return (ctx.jsNew HTMLTableSectionElementObj()).asHTMLElement
  of ttIframe: return (ctx.jsNew HTMLIFrameElementObj()).asHTMLElement
  of ttFrame: return (ctx.jsNew HTMLFrameElementObj()).asHTMLElement
  of ttObject: return (ctx.jsNew HTMLObjectElementObj()).asHTMLElement
  of ttSlot: return (ctx.jsNew HTMLSlotElementObj()).asHTMLElement
  of ttHead: return (ctx.jsNew HTMLHeadElementObj()).asHTMLElement
  of ttForm, ttInput, ttSelect, ttOption, ttButton, ttTextarea, ttOutput,
      ttLabel, ttArea:
    return ctx.newHTMLElementForm(tagType)
  else: discard
  # These interfaces only have reflectors, which we can implement without a
  # Nim type.
  let classid = case tagType
  of ttOptgroup: HTMLOptGroupElementDef.id
  of ttH1, ttH2, ttH3, ttH4, ttH5, ttH6: HTMLHeadingElementDef.id
  of ttBr: HTMLBRElementDef.id
  of ttSpan: HTMLSpanElementDef.id
  of ttOl: HTMLOListElementDef.id
  of ttUl: HTMLUListElementDef.id
  of ttMenu: HTMLMenuElementDef.id
  of ttLi: HTMLLIElementDef.id
  of ttCaption: HTMLTableCaptionElementDef.id
  of ttMeta: HTMLMetaElementDef.id
  of ttQ, ttBlockquote: HTMLQuoteElementDef.id
  of ttTime: HTMLTimeElementDef.id
  of ttData: HTMLDataElementDef.id
  of ttIns, ttDel: HTMLModElementDef.id
  of ttHtml: HTMLHtmlElementDef.id
  of ttP: HTMLParagraphElementDef.id
  of ttParam: HTMLParamElementDef.id
  of ttProgress: HTMLProgressElementDef.id
  of ttDiv: HTMLDivElementDef.id
  of ttDl: HTMLDListElementDef.id
  of ttFont: HTMLFontElementDef.id
  of ttBody: HTMLBodyElementDef.id
  of ttHr: HTMLHRElementDef.id
  of ttTrack: HTMLTrackElementDef.id
  of ttPre: HTMLPreElementDef.id
  of ttCol, ttColgroup: HTMLTableColElementDef.id
  of ttTd, ttTh: HTMLTableCellElementDef.id
  of ttDatalist: HTMLDataListElementDef.id
  of ttMeter: HTMLMeterElementDef.id
  of ttFieldset: HTMLFieldSetElementDef.id
  of ttLegend: HTMLLegendElementDef.id
  of ttSelectedcontent: HTMLSelectedContentElementDef.id
  of ttDialog: HTMLDialogElementDef.id
  of ttPicture: HTMLPictureElementDef.id
  of ttSource: HTMLSourceElementDef.id
  of ttTitle: HTMLTitleElementDef.id
  of ttMap: HTMLMapElementDef.id
  of ttDetails: HTMLDetailsElementDef.id
  of ttEmbed: HTMLEmbedElementDef.id
  of ttArticle, ttSection, ttNav, ttAside, ttHgroup, ttHeader, ttFooter,
      ttAddress, ttDt, ttDd, ttFigure, ttFigcaption, ttMain, ttSearch, ttEm,
      ttStrong, ttSmall, ttS, ttCite, ttDfn, ttAbbr, ttRuby, ttRt, ttRp,
      ttCode, ttVar, ttSamp, ttKbd, ttSub, ttSup, ttI, ttB, ttU, ttMark,
      ttBdi, ttBdo, ttWbr, ttSummary, ttNoscript:
    HTMLElementDef.id
  else:
    HTMLUnknownElementDef.id
  ctx.jsNewOf(HTMLElementObj(), classid)

#TODO custom elements
proc newElement(document: Document;
    localName, namespaceURI, tagName: sink CAtom): Element =
  let realm = document.realm
  let tagType = localName.toTagType()
  let element = if namespaceURI == satNamespaceHTML:
    newHTMLElementInternal(tagType, document).asElement
  elif namespaceURI == satNamespaceSVG:
    realm.newSVGElementInternal(tagType)
  else:
    realm.jsNew ElementObj()
  element.id = satUempty.view()
  element.slot = satUempty.view()
  element.custom = if localName.isValidCustomElementName():
    cesUndefined
  else:
    cesUncustomized
  let isDetails = namespaceURI == satNamespaceHTML and localName == satDetails
  element.localName = localName
  element.namespaceURI = namespaceURI
  element.tagName = tagName
  element.internalNext = document.asNode
  if document.quirksMode == qmQuirks:
    element.flags.incl(efQuirks)
  if isDetails and HTMLElement(element).initDetails(document).isErr:
    return Element(nil)
  element

proc addHTMLElementReflection(ctx: JSContext): Opt[void] =
  if ctx.getOpaque() == nil:
    return ok()
  let proto = ctx.getClassProto(HTMLElementDef.id)
  for i in SuperGlobalAttrs:
    ?ctx.definePropertyGetSetCE(proto, cstring($ReflectMap[i].attrname),
      jsReflectGet, jsReflectSet, cint(i))
  for (name, eventType) in ScriptEventMap:
    ?ctx.definePropertyGetSetCE(proto, cstring($name), jsReflectEventGet,
      jsReflectEventSet, cint(eventType))
  ok()

proc reflectAttributes*(ctx: JSContext; class: JSClassID;
    attrs: varargs[ReflectedAttr]): Opt[void] =
  let proto = ctx.getClassProto(class)
  let diff = (uint16(class) - uint16(HTMLElementDef.id)) shl 9
  for i in attrs:
    let name = ReflectMap[i].attrname
    let nameCStr = case name
    of satFor: cstring"htmlFor"
    of satValuetype: cstring"valueType"
    of satNovalidate: cstring"noValidate"
    of satSelected: cstring"defaultSelected"
    of satHttpEquiv: cstring"httpEquiv"
    of satDatetime: cstring"dateTime"
    of satCrossorigin: cstring"crossOrigin"
    of satReferrerpolicy: cstring"referrerPolicy"
    of satFormmethod: cstring"formMethod"
    of satIsmap: cstring"isMap"
    of satUsemap: cstring"useMap"
    else: cstring(name.toStr().toCStringConst())
    ?ctx.definePropertyGetSetCE(proto, nameCStr, jsReflectGet, jsReflectSet,
      cint(diff or uint16(i)))
  ok()

proc addConstructorAlias*(ctx: JSContext; fun: JSCFunction; class: JSClassID;
    name: cstring): JSCode =
  let val = ?ctx.newCFunction2(fun, name, 0, JS_CFUNC_constructor, 0)
  let proto = JS_GetClassProto(ctx, class)
  ?ctx.defineProperty(JSObject(val), jstPrototype, proto)
  ctx.definePropertyCW(ctx.getOpaque().global, name, val.toJSValue())

proc addHyperlinkUtils*(ctx: JSContext; class: JSClassID): Opt[void] =
  const atoms = [
    jstHref, jstOrigin, jstProtocol, jstUsername, jstPassword, jstHost,
    jstHostname, jstPort, jstPathname, jstSearch, jstHash
  ]
  let proto = ctx.getClassProto(class)
  for atom in atoms:
    ?ctx.definePropertyGetSetCE(proto, cstring(atom.toStr().toCStringConst()),
      hyperlinkGet, hyperlinkSet, cint(atom))
  ok()

proc registerElements(ctx: JSContext): Opt[void] =
  ?ctx.registerClass(ElementDef)
  ?ctx.registerFakeClass(AttrDummyElementDef)
  ?ctx.registerClass(HTMLElementDef)
  event.htmlElementClassID = HTMLElementDef.id
  ?ctx.addHTMLElementReflection()
  ?ctx.registerFakeClass(SheetElementDef)
  ?ctx.registerFakeClass(HTMLHyperlinkElementDef)
  ?ctx.registerClass(HTMLMediaElementDef)
  ?ctx.registerClass(HTMLAnchorElementDef)
  ?ctx.registerClass(HTMLSpanElementDef)
  ?ctx.registerClass(HTMLOptGroupElementDef)
  ?ctx.registerClass(HTMLHeadingElementDef)
  ?ctx.registerClass(HTMLBRElementDef)
  ?ctx.registerClass(HTMLMenuElementDef)
  ?ctx.registerClass(HTMLUListElementDef)
  ?ctx.registerClass(HTMLOListElementDef)
  ?ctx.registerClass(HTMLLIElementDef)
  ?ctx.registerClass(HTMLStyleElementDef)
  ?ctx.registerClass(HTMLLinkElementDef)
  ?ctx.registerClass(HTMLTemplateElementDef)
  ?ctx.registerClass(HTMLUnknownElementDef)
  ?ctx.registerClass(HTMLScriptElementDef)
  ?ctx.registerClass(HTMLBaseElementDef)
  ?ctx.registerClass(HTMLCanvasElementDef)
  ?ctx.registerClass(HTMLImageElementDef)
  ?ctx.registerClass(HTMLVideoElementDef)
  ?ctx.registerClass(HTMLAudioElementDef)
  ?ctx.registerClass(HTMLIFrameElementDef)
  ?ctx.registerClass(HTMLTableElementDef)
  ?ctx.registerClass(HTMLTableCaptionElementDef)
  ?ctx.registerClass(HTMLTableRowElementDef)
  ?ctx.registerClass(HTMLTableSectionElementDef)
  ?ctx.registerClass(HTMLMetaElementDef)
  ?ctx.registerClass(HTMLDetailsElementDef)
  ?ctx.registerClass(HTMLFrameElementDef)
  ?ctx.registerClass(HTMLTimeElementDef)
  ?ctx.registerClass(HTMLQuoteElementDef)
  ?ctx.registerClass(HTMLDataElementDef)
  ?ctx.registerClass(HTMLHeadElementDef)
  ?ctx.registerClass(HTMLTitleElementDef)
  ?ctx.registerClass(HTMLObjectElementDef)
  ?ctx.registerClass(HTMLSourceElementDef)
  ?ctx.registerClass(HTMLModElementDef)
  ?ctx.registerClass(HTMLProgressElementDef)
  ?ctx.registerClass(HTMLSlotElementDef)
  ?ctx.registerClass(HTMLHtmlElementDef)
  ?ctx.registerClass(HTMLParagraphElementDef)
  ?ctx.registerClass(HTMLParamElementDef)
  ?ctx.registerClass(HTMLDivElementDef)
  ?ctx.registerClass(HTMLDListElementDef)
  ?ctx.registerClass(HTMLFontElementDef)
  ?ctx.registerClass(HTMLBodyElementDef)
  ?ctx.registerClass(HTMLHRElementDef)
  ?ctx.registerClass(HTMLPreElementDef)
  ?ctx.registerClass(HTMLPictureElementDef)
  ?ctx.registerClass(HTMLEmbedElementDef)
  ?ctx.registerClass(HTMLTrackElementDef)
  ?ctx.registerClass(HTMLMapElementDef)
  ?ctx.registerClass(HTMLTableColElementDef)
  ?ctx.registerClass(HTMLTableCellElementDef)
  ?ctx.registerClass(HTMLDataListElementDef)
  ?ctx.registerClass(HTMLMeterElementDef)
  ?ctx.registerClass(HTMLFieldSetElementDef)
  ?ctx.registerClass(HTMLLegendElementDef)
  ?ctx.registerClass(HTMLSelectedContentElementDef)
  ?ctx.registerClass(HTMLDialogElementDef)
  # 69/127 (warning: the 128th interface won't fit in the top 7 bits of
  # the getter/setter magic)
  if ctx.getOpaque() != nil:
    ?ctx.addConstructorAlias(newAudio, HTMLAudioElementDef.id, "Audio")
    ?ctx.addConstructorAlias(newImage, HTMLImageElementDef.id, "Image")
    ?ctx.addHyperlinkUtils(HTMLAnchorElementDef.id)
    ?ctx.addHyperlinkUtils(HTMLBaseElementDef.id)
    ?ctx.reflectAttributes(HTMLAnchorElementDef.id, raTarget, raName, raRel,
      raType)
    ?ctx.reflectAttributes(HTMLOptGroupElementDef.id, raDisabled)
    ?ctx.reflectAttributes(HTMLOListElementDef.id, raReversed, raType)
    ?ctx.reflectAttributes(HTMLLIElementDef.id, raValueLong)
    ?ctx.reflectAttributes(HTMLLinkElementDef.id, raTarget, raRel, raType,
      raDisabled, raHref)
    ?ctx.reflectAttributes(HTMLScriptElementDef.id, raType, raCrossorigin,
      raReferrerpolicy, raSrc)
    ?ctx.reflectAttributes(HTMLBaseElementDef.id, raTarget)
    ?ctx.reflectAttributes(HTMLCanvasElementDef.id, raWidth, raHeight)
    ?ctx.reflectAttributes(HTMLImageElementDef.id, raName, raAlt, raSrcset,
      raSizes, raCrossorigin, raReferrerpolicy, raUsemap, raIsmap, raSrc)
    ?ctx.reflectAttributes(HTMLIFrameElementDef.id, raName, raSrc)
    ?ctx.reflectAttributes(HTMLMetaElementDef.id, raName, raHttpequiv,
      raContent, raMedia)
    ?ctx.reflectAttributes(HTMLDetailsElementDef.id, raName, raOpen)
    ?ctx.reflectAttributes(HTMLFrameElementDef.id, raName, raSrc)
    ?ctx.reflectAttributes(HTMLTimeElementDef.id, raDatetime)
    ?ctx.reflectAttributes(HTMLQuoteElementDef.id, raCite)
    ?ctx.reflectAttributes(HTMLDataElementDef.id, raValueStr)
    ?ctx.reflectAttributes(HTMLObjectElementDef.id, raName, raType, raData)
    ?ctx.reflectAttributes(HTMLSourceElementDef.id, raMedia, raType, raWidth,
      raHeight, raSrc, raSrcset, raSizes)
    ?ctx.reflectAttributes(HTMLModElementDef.id, raDatetime, raCite)
    ?ctx.reflectAttributes(HTMLProgressElementDef.id, raValueProgress, raMax)
    ?ctx.reflectAttributes(HTMLSlotElementDef.id, raName)
    ?ctx.reflectAttributes(HTMLParamElementDef.id, raName, raValueStr, raType,
      raValuetype)
    ?ctx.reflectAttributes(HTMLFontElementDef.id, raColor, raFace, raSizeStr)
    ?ctx.reflectAttributes(HTMLFieldSetElementDef.id, raName, raDisabled)
    ?ctx.reflectAttributes(HTMLDialogElementDef.id, raOpen)
  ok()

let NodeFilterPropertyList {.global.} = [
  JS_PROP_INT32_DEF("FILTER_ACCEPT", 1, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("FILTER_REJECT", 2, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("FILTER_SKIP", 3, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_ELEMENT", 1, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_ATTRIBUTE", 2, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_TEXT", 4, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_CDATA_SECTION", 8, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_ENTITY_REFERENCE", 0x10, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_ENTITY", 0x20, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_PROCESSING_INSTRUCTION", 0x40, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_COMMENT", 0x80, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_DOCUMENT", 0x100, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_DOCUMENT_TYPE", 0x200, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_DOCUMENT_FRAGMENT", 0x400, JS_PROP_ENUMERABLE),
  JS_PROP_INT32_DEF("SHOW_NOTATION", 0x800, JS_PROP_ENUMERABLE),
  JS_PROP_INT64_DEF("SHOW_ALL", 0xFFFFFFFF, JS_PROP_ENUMERABLE),
]

proc addDOMModule*(ctx: JSContext): JSCode =
  ?ctx.registerClass(NodeDef)
  event.nodeClassID = NodeDef.id
  ?ctx.registerFakeClass(ParentNodeDef)
  ?ctx.registerFakeClass(RootNodeDef)
  ?ctx.registerFakeClass(ElementAccessorDef)
  ?ctx.registerFakeClass(CollectionLikeDef)
  ?ctx.registerFakeClass(CollectionDef)
  ?ctx.registerClass(NodeListDef)
  ?ctx.registerClass(HTMLCollectionDef)
  ?ctx.registerClass(HTMLAllCollectionDef)
  ?ctx.registerFakeClass(NodeIteratorLikeDef)
  ?ctx.registerClass(NodeIteratorDef)
  ?ctx.registerClass(TreeWalkerDef)
  ?ctx.registerClass(DocumentDef)
  ?ctx.registerClass(XMLDocumentDef)
  ?ctx.registerClass(DOMImplementationDef)
  ?ctx.registerClass(DOMTokenListDef)
  ?ctx.registerClass(DOMStringMapDef)
  ?ctx.registerClass(CharacterDataDef)
  ?ctx.registerClass(CommentDef)
  ?ctx.registerClass(DocumentFragmentDef)
  ?ctx.registerClass(ProcessingInstructionDef)
  ?ctx.registerClass(TextDef)
  ?ctx.registerClass(CDATASectionDef)
  ?ctx.registerClass(DocumentTypeDef)
  ?ctx.registerClass(AttrDef)
  ?ctx.registerClass(NamedNodeMapDef)
  ?ctx.registerClass(CSSStyleDeclarationDef)
  ?ctx.registerClass(CustomElementRegistryDef)
  ?ctx.registerClass(ShadowRootDef)
  ?ctx.registerElements()
  let ctxOpaque = ctx.getOpaque()
  if ctxOpaque == nil:
    return ok()
  ?ctx.defineConsts(NodeDef.id, NodeType)
  ?ctx.defineConsts(NodeDef.id, DocumentPosition, shift = true)
  ?ctx.definePropertyCW(ctxOpaque.global, "HTMLDocument",
    ctxOpaque.ctors[int(DocumentDef.id)].toJSValue())
  let nodeFilter = ?ctx.newObject()
  ?ctx.setPropertyFunctionList(nodeFilter, NodeFilterPropertyList)
  ctx.definePropertyCW(ctxOpaque.global, "NodeFilter", nodeFilter.toJSValue())

{.pop.} # raises: []
