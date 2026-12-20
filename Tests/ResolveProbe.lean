import Lean.Data.Json
import Vnpm.CLI.Command

open Lean Vnpm.CLI

/-- A test-only interface to the same resolver used by the executable. -/
def main (args : List String) : IO Unit := do
  let report := Json.mkObj [
    ("commands", toJson (catalog.map Command.name)),
    ("aliases", Json.mkObj (catalog.flatMap fun c =>
      c.aliases.map fun key => (key, toJson c.name))),
    ("results", toJson (args.map resolve?))
  ]
  IO.println report.compress
