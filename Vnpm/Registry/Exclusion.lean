import Vnpm.Data.PathGlob
import Vnpm.Registry.NameBrace
import Vnpm.Registry.NameSegment

namespace Vnpm.Registry.Exclusion

/-- A final globstar needs a component of its own. For example p/** may
    match p/q or p/, but cannot exempt the unscoped registry name p. -/
def step (name : String) : Glob.Pattern → List Glob.Pattern
  | [] => if name.isEmpty then [[]] else []
  | "**" :: more =>
    (if name.startsWith "." then [] else ["**" :: more, more]) ++ step name more
  | pattern :: more =>
    if (!name.isEmpty || pattern.isEmpty) && NameSegment.accepts pattern name then [more] else []

def move (states : List Glob.Pattern) (name : String) : List Glob.Pattern :=
  (states.flatMap (step name)).eraseDups

def accepts (pattern parts : List String) : Bool :=
  (parts.foldl move [pattern]).contains []

/-- Preserve absolute and trailing separators on the name itself. -/
def parts (s : String) : List String :=
  if s.isEmpty then [""]
  else (if s.startsWith "/" then [""] else []) ++ (s.splitOn "/").filter (!·.isEmpty) ++
    (if s.endsWith "/" then [""] else [])

/-- minimatch's default level-one optimization applies only to the pattern.
    Keep leading '.' and '..', and never cross a globstar. -/
def push (stack : List String) (s : String) : List String :=
  match stack with
  | [] => [s]
  | head :: tail =>
    if s == "**" && head == "**" then stack
    else if s == ".." && !["",".","..","**"].contains head then tail
    else s :: stack

def compile (pattern : String) : List String :=
  match (parts pattern).foldl push [] with
  | [] => [""]
  | xs => xs.reverse

def maxPattern : Nat := 64 * 1024

def matchesGlob (pattern name : String) : Bool :=
  Utf16.length pattern ≤ maxPattern &&
    (NameBrace.expand pattern).any fun pat => accepts (compile pat) (parts name)

end Vnpm.Registry.Exclusion
