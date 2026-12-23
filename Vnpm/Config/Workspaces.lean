import Vnpm.Config.Paths
import Vnpm.Data.PathGlob
import Vnpm.Data.Json

namespace Vnpm.Workspaces

open Config

structure Patterns where
  positive : List String := []
  negative : List String := []
  deriving Repr, BEq, Inhabited

def classify (raw : String) : Bool × String :=
  let bangs := (raw.takeWhile (· == '!')).toString.length
  let source := (raw.drop bangs).toString
  let source := if source.startsWith "./" then (source.drop 1).toString else source
  let pattern := (source.dropWhile (· == '/')).toString
  (bangs % 2 == 1, pattern)

private def add (patterns : Patterns) (raw : String) : Patterns :=
  let (negated, pattern) := classify raw
  if negated then
    { patterns with negative := patterns.negative ++ [pattern] }
  else
    ⟨patterns.positive ++ [pattern], patterns.negative.filter (!Glob.path · pattern)⟩

def compile (raw : List String) : Patterns :=
  let p := raw.foldl add {}
  { p with positive := p.positive.filter fun s => !p.negative.any (Glob.path · s) }

def patterns (pkg : Json) : Except String Patterns := do
  let some value := pkg.get? "workspaces" | return {}
  let declaration := match value.get "packages" with
    | .arr entries => Json.arr entries
    | _ => value
  let .arr entries := declaration | throw "workspaces config expects an Array"
  let inputs ← entries.mapM fun entry => do
    let .str text := entry | throw "pattern.match is not a function"
    return text
  return compile inputs

def Patterns.includes (p : Patterns) (target : String) : Bool :=
  let components := Glob.pathParts target
  !components.contains "node_modules" && !components.contains ".." &&
    p.positive.any (Glob.path · target) && !p.negative.any (Glob.path · target)

def Patterns.order (p : Patterns) (paths : List String) : List String :=
  let sorted := (paths.filter p.includes).mergeSort (fun x y => x.toLower <= y.toLower)
  (p.positive.flatMap (fun pattern => sorted.filter (Glob.path pattern ·))).eraseDups

structure Member where
  name : String
  path : String
  deriving Repr, DecidableEq

def folderName (path : String) : String :=
  let words := (Path.components path).reverse
  let base := words.headD ""
  let parent := words.tail.headD ""
  if parent.startsWith "@" then parent ++ "/" ++ base else base

def member (path : String) (pkg : Json) : Member :=
  let name := pkg.text "name"
  ⟨if name.isEmpty then folderName path else name, path⟩

def conflictGroups (groups : List (String × List String)) : String := Id.run do
  let mut messages := ["must not have multiple workspaces with the same name"]
  for (name, paths) in groups do
    if paths.length > 1 then
      messages := messages ++ [s!"package '{name}' has conflicts in the following paths:"] ++
        paths.map ("    " ++ ·)
  return String.intercalate "\n" messages

def conflicts (members : List Member) : String :=
  conflictGroups ((members.map Member.name).eraseDups.map fun name =>
    (name, (members.filter (·.name == name)).map Member.path))

def validate (members : List Member) : Except String (List Member) :=
  if (members.map Member.name).Nodup then .ok members else .error (conflicts members)

def enabled (cfg : Layers) : Bool :=
  !cfg.isGlobal && cfg.read .cli "workspaces" != some (.flag false) &&
    (cfg.read .cli "prefix").isNone

def promote (localDir root : String) (members : List Member) : Option String :=
  if members.any (·.path == localDir) then some root else none

def implicitLayer (defaults : Layer) (localDir : String) : Layer :=
  { defaults with bindings := ("workspace", .text localDir) :: defaults.bindings }

end Vnpm.Workspaces
