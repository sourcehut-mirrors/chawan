{.push raises: [].}

import io/chafile
import utils/cowstr
import utils/opt
import utils/twtstr

proc parse(): Opt[void] =
  # We use `display: block' for anchors because they are supposed to be
  # presented on separate lines per standard.
  # We use `white-space: pre-line' on the entire body so that we do not have
  # to emit a <br> character for each paragraph. ("Why not p?" Because gemini
  # does not allow collapsing newlines, so we would have to use <br> or empty
  # <p> tags for them. Neither make a lot more sense semantically than the
  # simplest and most efficient solution, which is just using newlines.)
  ?chaStdout.write("<!DOCTYPE html>")
  var inpre = false
  var inul = false
  var line: Str
  while ?chaStdin.readLine(line):
    if inpre and not line.startsWith("```"):
      ?chaStdout.writeLine(line.htmlEscape())
      continue
    if inul and not line.startsWith("* "):
      ?chaStdout.write("</ul>")
      inul = false
    if line.len == 0:
      ?chaStdout.write("\n")
      continue
    if line.startsWith("=>"): # link
      let i = line.skipBlanks(2)
      let url = line.until(AsciiWhitespace, i)
      let text = if i + url.len < line.len:
        let j = line.skipBlanks(i + url.len)
        line.substr(j).htmlEscape()
      else:
        url.htmlEscape()
      ?chaStdout.write(initStrM("<a href='", url.htmlEscape(), "'>", text,
        "</a>"))
    elif line.startsWith("```"): # preformatting toggle
      inpre = not inpre
      let title = line.substr(3).htmlEscape()
      if inpre:
        ?chaStdout.write(initStrM("<pre title='", title, "'>"))
      else:
        ?chaStdout.write("</pre>")
    elif line.startsWith("#"): # heading line
      var i = 1
      while i < line.len and i < 3 and line[i] == '#':
        inc i
      let h = initStrM("h", i)
      i = line.skipBlanks(i) # ignore whitespace after #
      ?chaStdout.write(initStrM("<", h, ">", line.substr(i).htmlEscape(), "</",
        h, ">"))
    elif line.startsWith("* "): # unordered list item
      if not inul:
        inul = true
        ?chaStdout.write("<ul>")
      ?chaStdout.write(initStrM("<li>", line.substr(2).htmlEscape(), "</li>"))
    elif line.startsWith(">"): # quote
      ?chaStdout.write("<blockquote>")
      ?chaStdout.write(line.substr(1).htmlEscape())
      ?chaStdout.write("</blockquote>")
    else:
      ?chaStdout.writeLine(line.htmlEscape())
  ok()

proc main*() =
  discard parse()

{.pop.} # raises: []
