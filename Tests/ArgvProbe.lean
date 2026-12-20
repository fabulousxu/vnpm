import Lean.Data.Json
import Vnpm.CLI.Argv

open Lean Vnpm.CLI Vnpm.Config

private def inspectArgs (words : List String) : Json :=
  match Argv.parse words with
  | .error e => Json.mkObj [("error", toJson e)]
  | .ok parsed => Json.mkObj [
      ("remain", toJson parsed.positional),
      ("command", toJson parsed.command),
      ("version", toJson parsed.isVersion),
      ("warnings", toJson parsed.warnings)
    ]

def main : IO Unit := do
  let payload ← (← IO.getStdin).readToEnd
  let inputs ← IO.ofExcept (Json.parse payload >>= fromJson? (α := List (List String)))
  let schema := kinds.map fun (name, k) =>
    (name, toJson [k.boolean, k.nullable, k.multiple, k == .text])
  IO.println <| (Json.mkObj [
    ("schema", Json.mkObj schema),
    ("short", Json.mkObj (shorthands.map fun (s, flags) => (s, toJson flags))),
    ("results", toJson (inputs.map inspectArgs))
  ]).compress
