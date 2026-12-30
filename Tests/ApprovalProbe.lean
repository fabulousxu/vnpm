import Tests.AllowScripts
import Vnpm.Lifecycle.Approval

namespace Tests.ApprovalProbe

open Vnpm Vnpm.Lifecycle Vnpm.Lifecycle.ScriptIdentity Tests.GraphProbe

private def source (base : String) (j : Json) : Subject :=
  { toInbound := Tests.AllowScripts.incoming j
    ctx := ⟨base, "/home"⟩, rootReal := base
    path := j.text "path", realpath := j.text "realpath"
    links := (j.get "links").items.map Tests.AllowScripts.incoming }

private def editJson (out : Approval.UpdateResult) : Lean.Json :=
  let changes := out.summaries.flatMap fun row =>
    row.changes.map fun c => [c.key, c.kind]
  .arr #[.str (Json.obj out.entries).render, Lean.toJson changes, Lean.toJson out.warnings]

private def packageJson (e : Approval.Edit) : Lean.Json :=
  .arr #[.str (Json.obj (Json.object e.entries).fields).render,
    Lean.toJson (e.changes.map fun c => [c.key,c.kind]), Lean.toJson e.warning.toList]

private def groupJson (groups : List Approval.Group) (messages : List String)
    (out : Approval.UpdateResult) : Lean.Json :=
  let summaries := out.summaries.map fun row =>
    Lean.Json.arr #[.str row.name, Lean.toJson (row.changes.map fun c => [c.key, c.kind])]
  .arr #[Lean.toJson (groups.map fun g => (g.name, g.members.length)),
    Lean.toJson messages, Lean.toJson summaries, Lean.toJson out.warnings, .str (Json.obj out.entries).render]

/-- Pure writer checks. Grouping uses the same identity boundary as InstallScripts.write.
    The writer returns its own warnings separately from the CLI's grouping notices. -/
def probe (input : String) : Lean.Json := Id.run do
  let .ok d := Json.parse input | return .null
  let base := d.text "base"
  let nodes := (d.get "nodes").items
  let subjects := nodes.map (source base)
  let keys := (d.get "keys").items.filterMap Json.string?
  match d.text "action" with
  | "keys" =>
    return Lean.toJson (subjects.map fun s => [Approval.nameKey s, Approval.versionedKey s])
  | "single" =>
    let some s := subjects.head? | return .null
    return Lean.toJson (keys.map fun k => Approval.single s k (.bool true))
  | "roundtrip" =>
    let some s := subjects.head? | return .null
    let some k := Approval.versionedKey s | return .null
    return .arr #[.str k, Lean.toJson (Lifecycle.AllowScripts.verdict s [(k, .bool true)])]
  | "targets" =>
    let some s := subjects.head? | return .null
    return Lean.toJson (keys.map (Approval.targets s))
  | "approve" | "deny" =>
    if flag d "writer" then
      let applyEdit := fun entries =>
        Approval.editPackage subjects entries (d.text "action" == "approve") (d.get "pin" != .bool false)
      let first := applyEdit (d.get "existing").fields
      if flag d "repeat" then
        return .arr #[packageJson first, packageJson (applyEdit first.entries)]
      return packageJson first
    -- The upstream writer fixtures include nodes without a disk location.
    -- Preserve the display name for the grouping diagnostic in that case.
    let pairs := nodes.zipWith (fun j s =>
      let n := Graph.Node.create base (j.text "location") j
      ({n with name := j.text "name"}, s)) subjects
    let (groups, messages) := Approval.group pairs
    let pin := d.get "pin" != .bool false
    let applyEdit := fun entries => Approval.update groups entries (d.text "action" == "approve") pin
    let first := applyEdit (d.get "existing").fields
    if flag d "grouped" then return groupJson groups messages first
    if flag d "repeat" then
      return .arr #[editJson first, editJson (applyEdit first.entries)]
    return editJson first
  | _ => return .null

end Tests.ApprovalProbe
