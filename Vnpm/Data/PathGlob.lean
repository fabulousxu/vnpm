import Vnpm.Data.Glob

namespace Vnpm.Glob

abbrev Pattern := List String

def pathParts (pattern : String) : Pattern :=
  ((pattern.replace "\\" "/").splitOn "/").filter (fun s => !s.isEmpty && s != ".")

/-- Each state is the still unmatched suffix of a pattern. A globstar can match
    zero components, or stay active after consuming a non-hidden directory. -/
def advancePath (name : String) : Pattern → List Pattern
  | [] => []
  | "**" :: rest =>
    let more := if name.startsWith "." then [] else ["**" :: rest]
    more ++ advancePath name rest
  | part :: rest => if segment part name then [rest] else []

def stepPath (states : List Pattern) (name : String) : List Pattern :=
  (states.flatMap (advancePath name)).eraseDups

def acceptsPath (states : List Pattern) : Bool :=
  states.any (·.all (· == "**"))

def path (pattern target : String) : Bool :=
  acceptsPath ((pathParts target).foldl stepPath [pathParts pattern])

end Vnpm.Glob
