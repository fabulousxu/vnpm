import Vnpm.Package.Document

namespace Vnpm.Package

structure Layout where
  indent : String := "  "
  newline : String := "\n"
  deriving Repr, BEq

/-- json-parse-even-better-errors records the initial newline and indent on
    the parsed object. A compact input has neither, except for exactly {} or []. -/
def layout (raw : String) : Layout := Id.run do
  let text := (raw.dropPrefix "\uFEFF").toString
  let first := (text.take 2).toString
  let blank := ["{}", "[]"].contains first
  let rest := if blank then (text.drop 2).toString else (text.trimAsciiStart.drop 1).toString
  let eol := (rest.takeWhile (fun c => c == '\r' || c == '\n')).toString
  if blank && rest == eol then return ⟨"  ", if eol.isEmpty then "\n" else eol⟩
  if (eol.replace "\r\n" "\n").contains '\r' || eol.isEmpty then return ⟨"", ""⟩
  let indent := (rest.drop eol.length).takeWhile (fun c => c == '\t' || c == ' ')
  return ⟨(indent.take 10).toString, eol⟩

def Layout.render (style : Layout) (data : Json) : String :=
  (data.render style.indent ++ "\n").replace "\n" style.newline

def comparable (text : String) : String := (text.dropPrefix "\uFEFF").toString.trimAscii.toString

def Document.write? (doc : Document) (updated : Json) : Option String :=
  let next := (layout doc.raw).render updated
  if comparable doc.raw == comparable next then none else some next

end Vnpm.Package
