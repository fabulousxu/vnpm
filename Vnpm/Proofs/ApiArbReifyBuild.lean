import Vnpm.Api.ArbReifyBuild
import Vnpm.Proofs.ApiArbReifyUnpack

namespace Vnpm.Api.ArbReifyBuild
open Install ArbDecision

theorem labels : rules.get "actions" = .arr [.str Action.add.label,.str Action.change.label] := rfl

theorem wire_write (read : String → Bool) :
    follow read (rules.get "write") = .bool (read "add" || read "change") := by
  change follow read (write.encode id Json.bool) = _
  simp [write,ArbNodeFlags.wire_any]

theorem add_short (read : String → Bool) (yes : read "add" = true) :
    write.trace read = ["add"] ∧ follow read (rules.get "write") = .bool true := by
  simp [wire_write,write,anyOf,alternatives,requireAll,Tree.trace,yes]

theorem same_actions (read : String → Bool) :
    follow read (rules.get "write") = follow read (ArbReifyUnpack.rules.get "write") := by
  rw [wire_write,ArbReifyUnpack.wire_write,Bool.or_comm]

theorem cli_desired (edit : Diff.Edit) :
    follow (ArbReifyUnpack.actionFacts edit.action.label) (rules.get "write") =
      .bool edit.desired?.isSome := by
  rw [same_actions,ArbReifyUnpack.cli_desired]

theorem wire_managed (read : String → Bool) :
    follow read (rules.get "managed") =
      .bool (read "link" && ((read "direct" && read "active") || read "top")) := by
  change follow read (managed.encode id Json.bool) = _
  rw [ArbEdge.follow_correct managed id Json.bool read (by intro; rfl)]
  change Json.bool (managed.run read) = _
  simp [managed,Tree.run,ArbNodeFlags.alternatives_run,ArbNodeFlags.anyOf_run]
  grind

theorem managed_trace (read : String → Bool) :
    managed.trace read = ["direct"] ++ (if read "direct" then ["active"] else []) ++
      (if read "direct" && read "active" then [] else ["top"]) ++ ["link"] := by
  cases d : read "direct" <;> cases a : read "active" <;> cases t : read "top" <;>
    simp [managed,Tree.trace,anyOf,alternatives,requireAll,d,a,t]

theorem direct_short (read : String → Bool)
    (p : read "direct" = true) (active : read "active" = true) :
    managed.trace read = ["direct","active","link"] ∧
      follow read (rules.get "managed") = .bool (read "link") := by
  simp [managed_trace,wire_managed,p,active]

theorem inert_top (read : String → Bool) (inactive : read "active" = false) :
    follow read (rules.get "managed") = .bool (read "link" && read "top") := by
  simp [wire_managed,inactive]

def facts (t : Graph.Tree) (inert : Graph.Locations) (n : Graph.Node) : String → Bool
  | "direct" => n.parent == some ""
  | "active" => !inert.contains n.location
  | "top" => Rebuild.projectTop t n.target (t.nodes.size + 1)
  | _ => n.isLink

theorem cli_managed (t : Graph.Tree) (inert : Graph.Locations) (n : Graph.Node) :
    follow (facts t inert n) (rules.get "managed") = .bool (Rebuild.managed t inert n) := by
  rw [wire_managed]
  rfl

theorem cli_retained (t : Graph.Tree) (inert : Graph.Locations) (p : Diff.Plan) :
    ((p.unchanged.toList.filterMap t.node?).filter fun n =>
      !p.ignored.contains n.location &&
        (match follow (facts t inert n) (rules.get "managed") with
         | .bool yes => yes
         | _ => false)) = Rebuild.retained t inert p := by
  unfold Rebuild.retained
  congr 1
  funext n
  rw [cli_managed]

end Vnpm.Api.ArbReifyBuild
