import Vnpm.Graph.Tree
import Vnpm.Diff.Format

namespace Vnpm.Diff

open Package

def options (cfg : Config.Layers) : Options := {
  context := (cfg.string "diff-unified").toInt?.getD 3
  ignoreSpace := cfg.flag "diff-ignore-all-space", color := cfg.string "color" == "always"
  nameOnly := cfg.flag "diff-name-only", noPrefix := cfg.flag "diff-no-prefix"
  srcPrefix := cfg.string "diff-src-prefix", dstPrefix := cfg.string "diff-dst-prefix"
  tagPrefix := cfg.string "tag-version-prefix" }

structure Project where
  ctx : Spec.Context
  dir : String
  tag : String
  pkg : Option Json
  tree : Option Graph.Tree := none

def Project.name (p : Project) : String := (p.pkg.getD .null).text "name"
def Project.here (p : Project) : String := "file:" ++ p.dir

def installed (p : Project) (name : String) : Option Graph.Node := do
  let tree ← p.tree
  let node ← tree.all.find? (·.name == name)
  guard (!node.version.isEmpty)
  return node

def dependentRange (p : Project) (n : Graph.Node) : String := Id.run do
  let some tree := p.tree | return "*"
  if let some e := (tree.edgesOut "").find? (·.name == n.name) then
    if !e.spec.isEmpty then return e.spec
  return ((tree.edgesIn n.location).head?.map (·.spec)).getD "*"

inductive Plan
  | direct (src dst : String)
  | wanted (src : String) (req : Spec.Request) (range : String)
  deriving Repr, BEq

def needProject : Spec.Error :=
  ⟨"EUSAGE", "Needs multiple arguments to compare or run from a project dir."⟩

def tooMany : Spec.Error := ⟨"EUSAGE", "Can't use more than two --diff arguments."⟩

def one (p : Project) (arg : String) : Except Spec.Error Plan := do
  if (SemVer.Range.parse arg).isSome then
    if p.name.isEmpty then throw needProject
    return .direct (p.name ++ "@" ++ arg) p.here
  let spec ← Spec.parse p.ctx arg
  if spec.registry then
    let name := spec.request.name.getD "undefined"
    let some current := installed p name |
      if p.pkg.isNone then throw needProject
      return .direct (name ++ "@" ++ spec.fetch?.getD "null") p.here
    let src := name ++ "@file:" ++ current.realpath
    if spec.request.rawSpec != "*" then return .direct src (name ++ "@" ++ spec.request.rawSpec)
    return .wanted src spec.request (dependentRange p current)
  if let .path path := spec.source then
    if !path.archive then return .direct ("file:" ++ path.fetch) p.here
  throw ⟨"EUSAGE", "Spec type " ++ spec.type ++ " not supported."⟩

def qualify (p : Project) (a b : String) : Except Spec.Error (String × String) := do
  let left := (SemVer.Range.parse a).isSome
  let right := (SemVer.Range.parse b).isSome
  if left && right then
    if p.name.isEmpty then
      throw ⟨"EUSAGE", "Needs to be run from a project dir in order to diff two versions."⟩
    return (p.name ++ "@" ++ a, p.name ++ "@" ++ b)
  if left then return (((← Spec.parse p.ctx b).request.name.getD "undefined") ++ "@" ++ a, b)
  if right then return (a, ((← Spec.parse p.ctx a).request.name.getD "undefined") ++ "@" ++ b)
  return (a, b)

def locate (p : Project) (arg : String) : Except Spec.Error String := do
  let spec ← Spec.parse p.ctx arg
  if spec.request.rawSpec != "*" then return arg
  let name := spec.request.name.getD "undefined"
  let current := (installed p name).map (fun n => "file:" ++ n.realpath)
  return name ++ "@" ++ current.getD (spec.fetch?.getD "null")

def plan (p : Project) : List String → Except Spec.Error Plan
  | [] => if p.name.isEmpty then .error needProject else .ok (.direct (p.name ++ "@" ++ p.tag) p.here)
  | [a] => one p a
  | [a, b] => do
    let (left, right) ← qualify p a b
    return .direct (← locate p left) (← locate p right)
  | _ => .error tooMany

def installedPath (top dir : String) : Bool :=
  let parts := (Config.Path.relative top dir).splitOn "/"
  match parts.reverse with
  | _ :: "node_modules" :: _ => true
  | _ :: scope :: "node_modules" :: _ => scope.startsWith "@" && scope.length > 1
  | _ => false

end Vnpm.Diff
