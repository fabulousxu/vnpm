import Vnpm.Api.ArbReifyPath
import Vnpm.Package.Name

namespace Vnpm.Api.ArbReifyContents
open ArbDecision

def alias := anyOf [["legacy","absent"]]
def normalize : Tree String String :=
  .ask "all" (.leaf "declarations")
    (requireAll ["object","notArray"] (.leaf "keys") (.leaf "keep"))
def rules : Json := .obj [
  ("alias",alias.encode id Json.bool), ("normalize",normalize.encode id Json.str),
  ("deps",.arr [.str "dependencies",.str "optionalDependencies"])]

def visible (entry : String × Bool) := !entry.2 || entry.1 != "node_modules"
def bin (name : String) := Archive.safePart name && name.toLower != ".git"

/-- Scopes are ordered from the requesting package to the project.
    A copy at a lower level shadows the hoisted installation. -/
def nearest (name : String) : List (List String) → Option Nat
  | [] => none
  | names :: parents =>
    if names.contains name then some 0 else (nearest name parents).map Nat.succ

def locate (scopes : List (List String)) (name : String) : Except Error Json :=
  match nearest name scopes with
  | none => .ok .null
  | some index =>
    if Package.Name.validOld name then .ok (.num index)
    else .error ArbReifyPath.outside

def entry : Json → Option (String × Bool)
  | .arr [.str name,.bool dir] => some (name,dir)
  | _ => none

def strings : Json → Option (List String)
  | .arr names => names.mapM Json.string?
  | _ => none

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "entries",.arr raw] => do
    let some rows := raw.mapM entry | throw invalid
    return .arr ((rows.filter visible).map (fun p => .str p.1))
  | .arr [.str "bins",.arr raw] => do
    let some names := raw.mapM Json.string? | throw invalid
    if !names.all bin then throw ArbReifyPath.outside
    return .arr (names.flatMap fun name =>
      [.str name,.str (name ++ ".cmd"),.str (name ++ ".ps1")])
  | .arr [.str "locate",.arr raw,.arr levels] => do
    let some names := raw.mapM Json.string? | throw invalid
    let some scopes := levels.mapM strings | throw invalid
    return .arr (← names.mapM (locate scopes))
  | _ => .error invalid

end Vnpm.Api.ArbReifyContents
