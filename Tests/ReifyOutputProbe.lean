import Tests.AuditReport
import Tests.GraphProbe
import Vnpm.CLI.InstallScriptsLog
import Vnpm.Install.QuickAudit

namespace Tests.ReifyOutputProbe

open Vnpm Vnpm.Graph Vnpm.Install Vnpm.CLI Tests.GraphProbe

private def config (d : Json) :=
  ({} : Config.Layers).set .cli {bindings := [
    ("json", .flag (flag d "json")), ("global", .flag (flag d "global")),
    ("long", .flag (flag d "long")), ("audit-level", .text (d.text "auditLevel")),
    ("loglevel", .text (if flag d "silent" then "silent" else "warn"))]}

private def node (d : Json) : Node :=
  { location := d.text "location", path := d.text "path", realpath := d.text "path"
    name := d.text "name", pkg := (d.get? "package").getD d, inStore := flag d "isInStore"
    link := if flag d "isLink" then some (d.text "target") else none }

private def pending (d : Json) : Lifecycle.Review.Entry :=
  let n := node (d.get "node")
  let subject : Lifecycle.ScriptIdentity.Subject :=
    { toInbound := ⟨false, [], ""⟩, rootReal := "/fixture", ctx := ⟨"/fixture", "/home"⟩
      path := n.path, realpath := n.realpath }
  ⟨n, subject, (d.get "scripts").fields⟩

/-- The fixture contains direct edges to leaf packages. Build a graph just for
    funding. The independent inventory predicate in the mock is not a tree. -/
private def base (deps : List Json) (fund : Bool) : Except Graph.Error Output.Summary := do
  let opts : Graph.Options := {root := "/fixture", home := "/home"}
  let dependencies := Json.object (deps.map fun d => (d.text "name", .str "*"))
  let root := Node.create opts.root "" (.obj [("dependencies", dependencies)])
  let children := deps.map fun d =>
    Node.create opts.root ("node_modules/" ++ d.text "name") (d.get "package")
  let tree ← Tree.build opts (root :: children)
  Output.summarize {} tree fund

private def change (d : Json) : Option (Diff.Change × Bool) := do
  let edit ← match d.text "action" with
    | "ADD" => some (Diff.Edit.add (node (d.get "ideal")))
    | "REMOVE" => some (.remove (node (d.get "actual")))
    | "CHANGE" => some (.change (node (d.get "actual")) (node (d.get "ideal")))
    | _ => none -- Unknown JS actions have no Diff.Edit constructor.
  return (⟨edit, ""⟩, flag d "installed")

private def visit (c : Diff.Change) : Lean.Json :=
  let loc := c.edit.node.location
  .arr #[.str c.edit.action.label, if loc.isEmpty then .null else .str loc]

/-- Replay unmodified reify-output calls. The fixture's partial audit documents
    are projections, not instances of the production Report wire format. -/
def probe (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let opts := d.get "config"
  let cfg := config opts
  let fix := opts.text "command" == "audit"
  let .ok initial := base (d.get "dependencies").items (flag opts "fund") | return .null
  let rows := if flag opts "silent" then [] else (d.get "children").items.reverse.filterMap change
  let plan : Diff.Plan := {visits := rows.map Prod.fst}
  let counts := rows.foldl (fun s (c, found) => Output.count s c.edit found) initial
  let raw := (d.get? "auditReport").filter fun r => r != .null && (r.get? "error").isNone
  let findings := ((d.get "auditReport").get "vulnerabilities").fields.map Prod.snd
  let some parsed := findings.mapM Tests.AuditReport.finding | return .null
  let report := raw.map (fun _ => ({findings := Audit.Report.ordered parsed} : Audit.Report))
  let size := (d.get "inventory").render.toNat?.getD 0
  let summary := QuickAudit.countSize counts size report
  let entries := ((d.get "extras").get "unreviewedScripts").items.map pending
  let scripts := entries.map InstallScriptsLog.entry
  let ms := ((d.get "elapsed").items.head?.map Json.render).bind String.toNat? |>.getD 0
  let .ok result := QuickAudit.output cfg fix report scripts plan summary ms (flag opts "dry")
    | return .null
  let stdout := if raw.isSome && cfg.flag "json" && !flag opts "silent" then
      (QuickAudit.jsonWith id (·.get "metadata") summary fix raw scripts).render "  " ++ "\n"
    else result.stdout
  return .arr #[.str stdout, .str (InstallScriptsLog.message cfg entries),
    Lean.toJson result.exitCode.toNat, .arr (plan.visits.map visit).toArray]

end Tests.ReifyOutputProbe
