import Vnpm.Arborist.Command
import Vnpm.Install.Save

namespace Vnpm.Arborist.Save

open Lockfile

inductive Target where
  | project | hidden
  deriving Repr, DecidableEq

def Target.file : Target → String
  | .project => "package-lock.json"
  | .hidden => Install.Save.hiddenFile

/-- The second save reuses metadata from the first one. If the actual
    tree came from the hidden cache it already has a hidden destination. -/
def targets (cmd : Command) (save saveHidden cached : Bool) : List Target :=
  match cmd with
  | .actual =>
    (if save then [if cached then .hidden else .project] else []) ++
    (if saveHidden then [.hidden] else [])
  | .virtual => if save then [.project] else []
  | _ => []

def plan (o : Options) (cmd : Command) (cached : Bool) : List Target :=
  targets cmd (o.flag "save") (o.flag "saveHidden") cached

def rebuild (tree : Graph.Tree) (s : State) (target : Target) : Except Graph.Error State :=
  let opts := match target with
    | .project => {s with options.hidden := false}
    | .hidden => Install.Save.hidden s
  Rebuild.rebuild opts {tree}

end Vnpm.Arborist.Save
