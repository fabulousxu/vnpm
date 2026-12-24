import Vnpm.Data.FilePattern

namespace Vnpm.Archive.PackageGlob

/-- For package.json files[], glob resolves non-recursive segments
    lexically before walking. Keep **/.. until directory names are known. -/
def reduce (stack : List String) (part : String) : List String :=
  match part, stack with
  | "", _ | ".", _ | "**", "**" :: _ => stack
  | "..", prior :: rest =>
    if prior == "**" || prior == ".." then ".." :: stack else rest
  | _, _ => part :: stack

def normalize (parts : List String) : List String :=
  (parts.foldl reduce []).reverse

def relative (base path : String) : Option String :=
  if base.isEmpty then some path
  else if path == base then some ""
  else if path.startsWith (base ++ "/") then some (path.drop (base.length + 1)).toString
  else none

def parent (path : String) : String := String.intercalate "/" (path.splitOn "/").dropLast

def exact : Glob.Token → Bool
  | .literal _ | .charset false [_] => true
  | _ => false

/-- The walker resolves a literal before visiting its trailing globstar.
    A file reached by a wildcard is never descended into. -/
def includeSelf (parts : List String) : Bool :=
  match parts.reverse with
  | "**" :: name :: rest =>
    rest.head? != some "**" && (ExtGlob.parse name).isNone && (Glob.tokenize name.toList).all exact
  | _ => false

structure Query where
  bases : List String
  pattern : FilePattern.Pattern
  self : Bool
  dirsOnly : Bool

def query (bases parts : List String) (dirsOnly : Bool) : Query :=
  let pattern : FilePattern.Pattern := {
    parts := parts.map FilePattern.component
    anchored := false, trailing := false, matchBase := false, dot := true, nocase := false }
  ⟨bases, pattern, includeSelf parts, dirsOnly⟩

def Query.test (q : Query) (name : String) (dir : Bool) : Bool :=
  (dir || !q.dirsOnly) && q.bases.any fun base =>
    (relative base name).any fun localName =>
      q.pattern.test localName ||
        ((dir || q.self) && q.pattern.parts.getLast?.any (·.star) &&
          q.pattern.test (localName ++ "/"))

/-- Resolve an outstanding parent step using only ordinary directories
    already in the package inventory. The root itself has no parent here. -/
def ascend (dirs : Array String) (q : Query) : List String :=
  ((dirs.toList.filter fun dir => !dir.isEmpty && q.test dir true).map parent).eraseDups

def resolve (dirs : Array String) : List (List String) → List String → List String
  | [], bases => bases
  | _ :: _, [] => []
  | part :: more, bases =>
    resolve dirs more (ascend dirs (query bases part true))

def build (dirs : Array String) (raw : String) : Query :=
  let parts := normalize (raw.splitOn "/")
  let stages := parts.splitOn ".."
  let bases := resolve dirs stages.dropLast [""]
  query bases (stages.getLast?.getD []) (raw.endsWith "/." || raw.endsWith "/")

def compile (dirs : Array String) (pattern : String) : List Query :=
  (FilePattern.alternatives pattern).map (build dirs)

def test (queries : List Query) (name : String) (dir : Bool) : Bool :=
  queries.any (·.test name dir)

end Vnpm.Archive.PackageGlob
