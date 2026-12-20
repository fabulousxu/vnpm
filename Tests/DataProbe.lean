import Vnpm.Data.Json
import Vnpm.CLI.Suggest

private def inspectJson (s : String) : Lean.Json :=
  match Vnpm.Json.parse s with
  | .error _ => .null
  | .ok j => Lean.toJson [j.render, j.render "  "]

def main (args : List String) : IO Unit := do
  let stdin ← IO.getStdin
  let .ok doc := Lean.Json.parse (← stdin.readToEnd) | throw <| IO.userError "invalid input"
  let .ok inputs := Lean.fromJson? (α := Array String) doc | throw <| IO.userError "expected strings"
  let inspect ← match args with
    | ["json"] => pure inspectJson
    | ["suggest"] => pure fun raw => Lean.Json.str (Vnpm.CLI.Suggest.hints raw .null)
    | ["distance"] => pure (fun s =>
      let parts := s.splitOn "\n"
      Lean.toJson (Vnpm.CLI.Suggest.distance (Vnpm.Utf16.units (parts.headD ""))
        (Vnpm.Utf16.units (parts.tail.headD ""))))
    | _ => throw <| IO.userError "expected probe mode"
  IO.println (Lean.Json.arr (inputs.map inspect)).compress
