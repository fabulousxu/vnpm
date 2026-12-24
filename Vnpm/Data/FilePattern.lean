import Vnpm.Data.Glob
import Vnpm.Data.Brace

namespace Vnpm.FilePattern

/-- Expand braces before splitting paths. Escaped separators stay in
    their components for the segment parser. Keep the no-brace fast path. -/
def alternatives (s : String) : List String :=
  if s.contains '{' then Brace.expand s else [s]

structure Component where
  star : Bool
  hidden : Bool
  tokens : List Glob.Token
  deriving BEq

def component (s : String) : Component :=
  ⟨s == "**", s.startsWith ".", Glob.tokenize s.toList⟩

structure Pattern where
  parts : List Component
  anchored : Bool
  trailing : Bool
  matchBase : Bool
  dot : Bool
  nocase : Bool

def parts (s : String) : List String := (s.splitOn "/").filter (!·.isEmpty)

def compile (s : String) (dot := false) (nocase := false) (matchBase := false) : List Pattern :=
  (alternatives s).map fun value =>
    let value := if nocase then value.toLower else value
    { parts := (parts value).map component
      anchored := value.startsWith "/", trailing := value.endsWith "/"
      matchBase := matchBase && !value.contains '/'
      dot, nocase }

private def advance (name : String) (dot : Bool) : List Component → List (List Component)
  | [] => []
  | part :: rest =>
    if part.star then
      let more := if dot || !name.startsWith "." then [part :: rest, rest] else []
      more ++ advance name dot rest
    else if (dot || part.hidden || !name.startsWith ".") && Glob.accepts part.tokens name.toList then [rest]
    else []

def Pattern.test (p : Pattern) (path : String) (partialMatch := false) : Bool := Id.run do
  if p.anchored && !path.startsWith "/" then return false
  let path := if p.nocase then path.toLower else path
  let names := if p.matchBase then (FilePattern.parts path).getLast?.toList else FilePattern.parts path
  let mut states := [p.parts]
  for name in names do
    states := (states.flatMap (advance name p.dot)).eraseDups
    if states.isEmpty then return false
  if partialMatch then return !states.isEmpty
  let slash := path.endsWith "/"
  if p.trailing && !slash then return false
  return states.any fun remaining => remaining.isEmpty || (slash && remaining.all (·.star))

def test (patterns : List Pattern) (path : String) (partialMatch := false) : Bool :=
  patterns.any (·.test path partialMatch)

end Vnpm.FilePattern
