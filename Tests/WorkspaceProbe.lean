import Lean.Data.Json
import Vnpm.Graph.Virtual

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

end Tests.WorkspaceProbe
