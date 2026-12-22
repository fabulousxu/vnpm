import Vnpm.Data.PathGlob

namespace Vnpm.Registry.Exclusion

/-- A final globstar needs a component of its own. For example p/** may
    match p/q or p/, but cannot exempt the unscoped registry name p. -/
def step (name : String) : Glob.Pattern → List Glob.Pattern
  | [] => if name.isEmpty then [[]] else []
  | "**" :: more =>
    (if name.startsWith "." then [] else ["**" :: more, more]) ++ step name more
  | pattern :: more =>
    if (!name.isEmpty || pattern.isEmpty) && Glob.segment pattern name then [more] else []

def move (states : List Glob.Pattern) (name : String) : List Glob.Pattern :=
  (states.flatMap (step name)).eraseDups

def accepts (pattern parts : List String) : Bool :=
  (parts.foldl move [pattern]).contains []

/-- Keep absolute and trailing separators. Do not resolve '..' in a
    package-name policy. -/
def parts (s : String) : List String :=
  if s.isEmpty then [""]
  else (if s.startsWith "/" then [""] else []) ++ (s.splitOn "/").filter (!·.isEmpty) ++
    (if s.endsWith "/" then [""] else [])

def matchesGlob (pattern name : String) : Bool :=
  let pat := (pattern.replace "@(" "\\@(").replace "?(" "?\\("
  accepts (parts pat) (parts name)

end Vnpm.Registry.Exclusion
