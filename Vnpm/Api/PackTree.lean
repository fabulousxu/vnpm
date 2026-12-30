import Vnpm.Api.Pack
import Vnpm.Api.ArbDecision
import Vnpm.Archive.Bundles

namespace Vnpm.Api.PackTree

open Vnpm.Archive Graph

/-- npm-packlist asks for an edge twice, the second time only after
    rejecting missing, peer and dev edges. The host owns Map.get and JS
    object identity, and interprets this decision on the live objects. -/
inductive Field where
  | edge | peer | dev | child
  deriving Repr, DecidableEq

def Field.key : Field → String
  | .edge => "edge"
  | .peer => "peer"
  | .dev => "dev"
  | .child => "child"

def rule : ArbDecision.Tree Field Bool :=
  .ask .edge (.ask .peer (.leaf false) (.ask .dev (.leaf false)
    (.ask .child (.leaf true) (.leaf false)))) (.leaf false)

/-- True denotes object keys, false denotes iterable elements. -/
def groups (project : Bool) : List (String × Bool) :=
  if project then [("bundleDependencies",false)]
  else [("dependencies",true),("optionalDependencies",true)]

def instructions (project : Bool) : Json :=
  .arr ((groups project).map fun (field,keys) => .arr [.str field,.bool keys])

def fields := ["bin", "browser", "files", "main", "patchedDependencies"]

def plan : Json → Result
  | .null => .ok (.obj [
      ("fields",.arr (fields.map Json.str)), ("project",instructions true),
      ("dependency",instructions false), ("rule",rule.encode Field.key Json.bool)])
  | _ => .error invalid

/-- Preserve the caller's in-memory selection. The bytes and modes used
    for the actual archive are still checked independently on disk. -/
def description : Json → Except Error (Json × Bool)
  | .arr [.obj pkg,.bool workspaces,.bool project] =>
    let manifest := Json.obj pkg
    .ok (if project then manifest else manifest.erase "patchedDependencies",workspaces)
  | _ => .error invalid

def unsafeFolder : Error :=
  {code := "EINVALIDPACKLIST", message := "Invalid bundled dependency location"}

def slot (name path : String) : Bool :=
  let tail := Location.dependency "" name
  Package.Name.validOld name && (path == tail || path.endsWith ("/" ++ tail)) &&
    Bundles.allowed path

def target (root name path dest : String) (linked : Bool) (pkg : Json) : Except Error Node := do
  let loc := Config.Path.relative root path
  let physical := Config.Path.relative root dest
  if !Pack.absolute path || !Pack.absolute dest || !slot name loc ||
      !Bundles.allowed physical || (!linked && path != dest) then throw unsafeFolder
  return Node.create root loc pkg (if linked then some physical else none)

def member (root : String) : Json → Except Error (Node × Bool)
  | .arr [.str name,.str path,.str dest,.bool linked,metadata] => do
    let (pkg,ws) ← description metadata
    return (← target root name path dest linked pkg,ws)
  | _ => .error invalid

def supplied (root : String) : Json → Except Error (Json × Bundles.Supplied)
  | .arr [metadata,.arr entries] => do
    let (pkg,ws) ← description metadata
    return (pkg,⟨ws,← entries.mapM (member root)⟩)
  | _ => .error invalid

end Vnpm.Api.PackTree
