import Vnpm.Api.ArbReifyUnpack
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifyUnpack
open Install ArbDecision

theorem wire_write (read : String → Bool) :
    follow read (rules.get "write") = .bool (read "change" || read "add") := by
  change follow read (write.encode id Json.bool) = _
  simp [write,ArbNodeFlags.wire_any]

theorem wire_needed (read : String → Bool) :
    follow read (rules.get "needed") =
      .bool (read "present" && read "child" && read "fresh" && (read "missing" || read "ordinary")) := by
  change follow read (needed.encode id Json.bool) = _
  rw [ArbEdge.follow_correct needed id Json.bool read (by intro; rfl)]
  change Json.bool (needed.run read) = _
  simp [needed,Tree.run,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Bool.and_assoc]

theorem change_short (read : String → Bool) (yes : read "change" = true) :
    write.trace read = ["change"] ∧ follow read (rules.get "write") = .bool true := by
  simp [wire_write,write,anyOf,alternatives,requireAll,Tree.trace,yes]

theorem no_target (read : String → Bool) (absent : read "present" = false) :
    needed.trace read = ["present"] ∧ follow read (rules.get "needed") = .bool false := by
  simp [wire_needed,needed,requireAll,Tree.trace,absent]

theorem already_opened (read : String → Bool) (opened : read "fresh" = false) :
    follow read (rules.get "needed") = .bool false ∧ "ordinary" ∉ needed.trace read := by
  cases p : read "present" <;> cases c : read "child" <;>
    simp [wire_needed,needed,requireAll,Tree.trace,opened,p,c]

theorem missing_short (read : String → Bool) (present : read "present" = true)
    (child : read "child" = true) (fresh : read "fresh" = true) (missing : read "missing" = true) :
    needed.trace read = ["present","child","fresh","missing"] ∧
    follow read (rules.get "needed") = .bool true := by
  simp [wire_needed,needed,requireAll,Tree.trace,anyOf,alternatives,present,child,fresh,missing]

theorem must_inspect (read : String → Bool) :
    "ordinary" ∈ needed.trace read ↔
      read "present" = true ∧ read "child" = true ∧ read "fresh" = true ∧ read "missing" = false := by
  cases p : read "present" <;> cases c : read "child" <;>
    cases f : read "fresh" <;> cases m : read "missing" <;>
      simp [needed,requireAll,Tree.trace,anyOf,alternatives,p,c,f,m]

def actionFacts (label : String) (key : String) :=
  if key == "change" then label == Action.change.label else label == Action.add.label

theorem labels : rules.get "actions" = .arr [.str Action.change.label,.str Action.add.label] := rfl

theorem cli_desired (edit : Diff.Edit) :
    follow (actionFacts edit.action.label) (rules.get "write") = .bool edit.desired?.isSome := by
  rw [wire_write]
  cases edit <;> simp [actionFacts,Diff.Edit.action,Action.label,Diff.Edit.desired?]

/-- In the CLI view, after opening the enclosing bundles the inventory
    records the actual payload. An absent member is an independent slot. -/
def inventoryFacts (inventory : BundlePayload.Inventory) (change : Diff.Change) : String → Bool
  | "missing" => false
  | "ordinary" => !inventory.supplied.contains change.edit.node.location
  | _ => true

def fromInventory (inventory : BundlePayload.Inventory) (change : Diff.Change) :=
  match follow (inventoryFacts inventory change) (rules.get "needed") with
  | .bool yes => yes
  | _ => false

theorem cli_supplied (inventory : BundlePayload.Inventory) (change : Diff.Change) :
    fromInventory inventory change = BundlePayload.independent inventory change := by
  unfold fromInventory
  rw [wire_needed]
  cases h : inventory.supplied.contains change.edit.node.location <;>
    simp [inventoryFacts,BundlePayload.independent,h]

theorem cli_visits (inventory : BundlePayload.Inventory) (p : Diff.Plan) :
    p.visits.filter (fromInventory inventory) = (BundlePayload.actions inventory p).visits := by
  have eq : fromInventory inventory = BundlePayload.independent inventory :=
    funext (cli_supplied inventory)
  rw [eq]
  rfl

end Vnpm.Api.ArbReifyUnpack
