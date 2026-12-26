import Lean.Data.Json
import Vnpm.CLI.Command
import Vnpm.CLI.Usage
import Vnpm.CLI.Handler
import Vnpm.Config.Schema
import Vnpm.Commands.Completion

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

-- test/lib/load-all-commands.js counts nonempty groups. Lean has no JS
-- constructor. Witness a provider by actual suggestions for "npm CMD ".
private def offersCompletion (d : CommandDoc) : Bool :=
  let words := ["npm",d.name]
  let cursor : Vnpm.Completion.Cursor := ⟨some (.number 2),"","",words,words,false,none⟩
  match Vnpm.Completion.plan cursor with
  | .ready (_ :: _) => true
  | _ => false

private def commandGroups : Json :=
  let roots := commandDocs.filter (·.parent.isEmpty)
  let names := fun keep => toJson ((roots.filter keep).map CommandDoc.name)
  Json.mkObj [
    ("completion",names offersCompletion),
    ("ignoreImplicitWorkspace",names (!·.ignoreImplicitWorkspace)),
    ("workspaces",names (·.workspaces)),
    ("noParams",names fun d => d.ownDefinitions || d.options.isNone)]

/-- A test-only interface to the same resolver used by the executable. -/
def main (args : List String) : IO Unit := do
  let report := Json.mkObj [
    ("commands", toJson (catalog.map Command.name)),
    ("groups", commandGroups),
    ("aliases", Json.mkObj (catalog.flatMap fun c =>
      c.aliases.map fun key => (key, toJson c.name))),
    ("results", toJson (args.map resolve?)),
    ("routes", toJson (commandDocs.map routeRow)),
    ("options", Json.mkObj (Vnpm.Config.kinds.map fun (k,v) => (k,toJson (label v))))
  ]
  IO.println report.compress
