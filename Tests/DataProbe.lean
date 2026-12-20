import Vnpm.Data.Json
import Vnpm.CLI.Suggest
import Vnpm.Runtime.Workspaces

private def workspaceSelection (input : String) : IO Lean.Json := do
  let .ok spec := Vnpm.Json.parse input | throw (IO.userError "invalid request")
  let root := spec.text "root"
  let filters := (spec.get "filters").items.filterMap Vnpm.Json.string?
  let request : Vnpm.Workspaces.Selection :=
    ⟨root, spec.text "cwd", filters, spec.get "include" == .bool true⟩
  let .ok pkg ← Vnpm.Runtime.readPackage root | throw (IO.userError "invalid root fixture")
  match ← Vnpm.Runtime.selectMembers request pkg with
  | .ok items => return Lean.toJson (items.map fun m => [m.name, m.path])
  | .error (.noneFound msg) => return Lean.toJson ["", msg]
  | .error (.config msg) => return Lean.toJson ["EWORKSPACESCONFIG", msg]
  | .error (.duplicate msg) => return Lean.toJson ["EDUPLICATEWORKSPACE", msg]
  | .error err => throw (IO.userError (reprStr err))

private def inspectJson (s : String) : Lean.Json :=
  match Vnpm.Json.parse s with
  | .error _ => .null
  | .ok j => Lean.toJson [j.render, j.render "  "]

def main (args : List String) : IO Unit := do
  let stdin ← IO.getStdin
  let .ok doc := Lean.Json.parse (← stdin.readToEnd) | throw <| IO.userError "invalid input"
  let .ok inputs := Lean.fromJson? (α := Array String) doc | throw <| IO.userError "expected strings"
  if args == ["workspaces"] then
    IO.println (Lean.Json.arr (← inputs.mapM workspaceSelection)).compress
    return
  let inspect ← match args with
    | ["json"] => pure inspectJson
    | ["suggest"] => pure fun raw => Lean.Json.str (Vnpm.CLI.Suggest.hints raw .null)
    | ["distance"] => pure (fun s =>
      let parts := s.splitOn "\n"
      Lean.toJson (Vnpm.CLI.Suggest.distance (Vnpm.Utf16.units (parts.headD ""))
        (Vnpm.Utf16.units (parts.tail.headD ""))))
    | _ => throw <| IO.userError "expected probe mode"
  IO.println (Lean.Json.arr (inputs.map inspect)).compress
