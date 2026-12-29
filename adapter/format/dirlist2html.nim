{.push raises: [].}

import std/algorithm

import io/chafile
import utils/chaos
import utils/cowstr
import utils/opt
import utils/twtstr

type DirlistItemType = enum
  ditFile, ditLink, ditDir

type DirlistItem = ref object
  name: Str # real name
  dname: Str # display name
  modified: Str # date last modified
  case t: DirlistItemType
  of ditLink:
    linkto: Str
  of ditFile:
    nsize: int64
  of ditDir:
    discard

proc printDirlist(f: ChaFile; items: openArray[DirlistItem]): Opt[void] =
  ?f.writeLine("<a href=\"../\">[Upper Directory]</a><table>")
  for item in items:
    var path = initGrowbufSink(percentEncode(item.name, PathPercentEncodeSet))
    if item.t == ditLink and item.linkto.len > 0 and item.linkto[^1] == '/':
      # If the target is a directory, treat it as a directory. (For FTP.)
      path &= '/'
    # this depends on a CSS hack in ua.css where for dirlist, hr gets a
    # proprietary border style and anchors are moved upwards by -1em.
    var line = initGrowbufM("<tr>",
      "<td><hr><a href=\"", path, "\">", htmlEscape(item.dname), "</a>",
      "<td>", htmlEscape(item.modified))
    if item.t == ditFile:
      line.addM(' ', convertSize(uint64(max(item.nsize, 0))))
    elif item.t == ditLink:
      line.addM(" -> ", htmlEscape(item.linkto))
    line &= "</tr>"
    ?f.write(line)
  ok()

proc usage() =
  discard chaStderr.writeLine("Usage: dirlist2html [-t title]")
  quit(1)

proc addItem(items: var seq[DirlistItem]; item: DirlistItem) =
  if item.t == ditDir:
    item.name &= "/"
  item.dname = item.name
  if item.t == ditLink:
    item.dname &= "@"
  items.add(item)

proc skipTillSpace(line: Str; i: int): int =
  var i = i
  while i < line.len and line[i] != ' ':
    inc i
  return i

proc parseInput(f: ChaFile; items: var seq[DirlistItem]): Opt[void] =
  var line: Str
  while ?f.readLine(line):
    if line.len == 0: continue
    var i = 10 # permission
    # link count
    i = line.skipBlanks(i)
    i = line.skipTillSpace(i)
    # owner
    i = line.skipBlanks(i)
    i = line.skipTillSpace(i)
    # group
    i = line.skipBlanks(i)
    i = line.skipTillSpace(i)
    # size
    i = line.skipBlanks(i)
    let sizesStart = i
    while i < line.len and line[i] in AsciiDigit:
      inc i
    let nsize = parseInt64(line.toOpenArray(sizesStart, i - 1)).get(-1)
    # date
    i = line.skipBlanks(i)
    let datestarti = i
    i = line.skipTillSpace(i) # m
    i = line.skipBlanks(i)
    i = line.skipTillSpace(i) # d
    i = line.skipBlanks(i)
    i = line.skipTillSpace(i) # y
    let dates = line.substr(datestarti, i)
    inc i
    var j = line.len
    if line[^1] == '\r':
      dec j
    let name = line.substr(i, j - 1)
    if name == "." or name == ".." or name == "":
      continue
    case line[0]
    of 'l': # link
      let linki = name.toOpenArray().findOrLen(" -> ")
      let linkfrom = name.substr(0, linki - 1)
      let linkto = name.substr(linki + 4) # you?
      items.addItem(DirlistItem(
        t: ditLink,
        name: linkfrom,
        modified: dates,
        linkto: linkto
      ))
    of 'd': # directory
      items.addItem(DirlistItem(
        t: ditDir,
        name: name,
        modified: dates
      ))
    else: # file
      items.addItem(DirlistItem(
        t: ditFile,
        name: name,
        modified: dates,
        nsize: nsize
      ))
  ok()

proc parseArgs(): Str =
  # returns title
  let L = getArgvCount()
  var i = 1
  var title: Str
  while i < L:
    let s = getArgv(i)
    if s[0] != '-':
      usage()
    for j, c in s:
      if j == 0:
        continue
      if c == 't':
        inc i
        if i >= L:
          usage()
        title = getArgv(i)
      else:
        usage()
    inc i
  title

proc parse(): Opt[void] =
  let title = parseArgs()
  ?chaStdout.write(initStrM("""
<!DOCTYPE html>
<head>
<title>""", title.htmlEscape(), """</title>
</head>
<body>
<h1>""", title.htmlEscape(), """</h1>
<pre>
"""))
  var items: seq[DirlistItem] = @[]
  ?chaStdin.parseInput(items)
  items.sort(proc(a, b: DirlistItem): int =
    if a.t == ditDir and b.t != ditDir:
      return -1
    if a.t != ditDir and b.t == ditDir:
      return 1
    return cmp(a.dname, b.dname)
  )
  ?chaStdout.printDirlist(items)
  chaStdout.write("</pre></body>")

proc main*() =
  discard parse()

{.pop.} # raises: []
