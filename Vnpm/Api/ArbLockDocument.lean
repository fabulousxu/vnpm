import Vnpm.Api.Document
import Vnpm.Lockfile.ConflictPlan

namespace Vnpm.Api.ArbLockDocument
open Lockfile.Conflict

/-- Parse each part with the JS engine to retain the caller's syntax
    exception. Only a conflict needs an object merge in Lean. -/
def sections (text : String) : Json :=
  if hasConflict text then
    let parts := split text
    .arr [.str parts.base,.str parts.ours,.str parts.theirs]
  else .null

def encode (e : Edit) : Json :=
  let op := match e.op with
    | .add => "add" | .replace => "replace" | .remove => "remove"
  .arr [.str op,.arr (e.path.map Json.str)]

def edits (base ours : Json) : Json :=
  match program base ours 1025 with
  | .ok ops => .arr (ops.map encode)
  | .error message => .str message

def plan : Json → Result
  | .str text => .ok (sections text)
  | .arr [.str "merge",base,ours] => .ok (edits base ours)
  | data@(.arr [.str _,.bool _]) => Document.read data
  | _ => .error invalid

end Vnpm.Api.ArbLockDocument
