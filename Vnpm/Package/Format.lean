import Vnpm.Package.Document
import Vnpm.Data.Space

namespace Vnpm.Package

structure Layout where
  indent : String := "  "
  newline : String := "\n"
  deriving Repr, BEq

/-- Consume complete LF and CRLF sequences. A standalone CR belongs
    to the whitespace in the second capture, never to the line ending. -/
def lineRun (seen : Nat) : List Char → Nat
  | '\n' :: rest => lineRun (seen + 1) rest
  | '\r' :: '\n' :: rest => lineRun (seen + 2) rest
  | _ => seen

def breaks (s : String) : String :=
  let lead := s.takeWhile (fun c => c == '\r' || c == '\n')
  (lead.take (lineRun 0 lead.toString.toList)).toString

/-- Preserve the raw symbols returned by json-parse-even-better-errors.
    JSON.stringify truncates the indent later, when writing the document. -/
def rawLayout (raw : String) : Layout := Id.run do
  let text := (raw.dropPrefix "\uFEFF").toString
  let first := (text.take 2).toString
  if ["{}", "[]"].contains first then
    let rest := (text.drop 2).toString
    if breaks rest == rest then return ⟨"  ", if rest.isEmpty then "\n" else rest⟩
  let start := text.dropWhile JS.whitespace
  if !start.startsWith '{' && !start.startsWith '[' then return ⟨"", ""⟩
  let rest := (start.drop 1).toString
  let eol := breaks rest
  if eol.isEmpty then return ⟨"", ""⟩
  let indent := (rest.drop eol.length).takeWhile JS.whitespace
  return ⟨indent.toString, eol⟩

def layout (raw : String) : Layout :=
  let recorded := rawLayout raw
  {recorded with indent := (recorded.indent.take 10).copy}

def lineEndings (newline encoded : String) : String :=
  (encoded ++ "\n").replace "\n" newline

def Layout.render (style : Layout) (data : Json) : String :=
  lineEndings style.newline (data.render style.indent)

def comparable (text : String) : String := (text.dropPrefix "\uFEFF").toString.trimAscii.toString

def Document.write? (doc : Document) (updated : Json) : Option String :=
  let next := (layout doc.raw).render updated
  if comparable doc.raw == comparable next then none else some next

end Vnpm.Package
