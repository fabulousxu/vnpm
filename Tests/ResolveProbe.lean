import Lean.Data.Json
import Vnpm.CLI.Command
import Vnpm.CLI.Usage
import Vnpm.CLI.Handler
import Vnpm.Config.Schema

open Lean Vnpm.CLI

private def label {α} [Repr α] (a : α) : String :=
  ((reprStr a).splitOn ".").getLast?.getD ""

private def routeRow (d : CommandDoc) : Json :=
  Json.mkObj [
    ("path",toJson d.path),
    ("handler",toJson ((handler? d.path).map label)),
    ("children",toJson d.children),
    ("options",toJson ((Usage.flags d).map OptionDoc.ref)),
    ("workspaces",toJson d.workspaces),
    ("ignoreImplicit",toJson d.ignoreImplicitWorkspace),
    ("validates",toJson (!d.skipConfigValidation))]

/-- A test-only interface to the same resolver used by the executable. -/
def main (args : List String) : IO Unit := do
  let report := Json.mkObj [
    ("commands", toJson (catalog.map Command.name)),
    ("aliases", Json.mkObj (catalog.flatMap fun c =>
      c.aliases.map fun key => (key, toJson c.name))),
    ("results", toJson (args.map resolve?)),
    ("routes", toJson (commandDocs.map routeRow)),
    ("options", Json.mkObj (Vnpm.Config.kinds.map fun (k,v) => (k,toJson (label v))))
  ]
  IO.println report.compress
