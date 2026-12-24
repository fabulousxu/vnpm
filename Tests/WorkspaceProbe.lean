import Lean.Data.Json
import Vnpm.Graph.Virtual
import Vnpm.Runtime.Workspaces

namespace Tests.WorkspaceProbe
open Vnpm

def patterns (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str rule, .arr keys]) := Json.parse input | return .null
  return Lean.toJson (keys.map fun key => Workspaces.Pattern.test rule (key.string?.getD ""))

def virtual (input : String) : Lean.Json := Id.run do
  let .ok packages := Json.parse input | return .null
  match Graph.Virtual.lockMembers "/sandbox" packages with
  | .ok entries => return Lean.toJson (entries.map fun (key,path) => [key,path])
  | .error err => return Lean.toJson [err.message]

def disk (input : String) : IO Lean.Json := do
  let .ok (.arr [.str root, workspaces]) := Json.parse input |
    throw (IO.userError "invalid workspace fixture")
  match ← Runtime.workspaceMap root (.obj [("workspaces",workspaces)]) with
  | .ok members => return Lean.toJson (members.map fun m => [m.name,m.path])
  | .error (.config message) | .error (.duplicate message) => return Lean.toJson [message]
  | .error other => throw (IO.userError (reprStr other))

end Tests.WorkspaceProbe
