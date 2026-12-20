import Vnpm.Data.Json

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
    | _ => throw <| IO.userError "expected probe mode"
  IO.println (Lean.Json.arr (inputs.map inspect)).compress
