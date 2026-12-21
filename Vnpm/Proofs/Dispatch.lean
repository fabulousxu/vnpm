import Vnpm.CLI.Handler
import Vnpm.Proofs.Command
import Vnpm.Proofs.Usage

namespace Vnpm.CLI

/-- Proofs about the pinned data use kernel reduction, including the
    actual path to handler lookup used in the command dispatcher. -/
theorem catalog_docs :
    (commandDocs.filter (·.parent.isEmpty)).map CommandDoc.name = catalog.map Command.name := by
  decide

theorem resolved_doc {raw name : String} (resolved : resolve? raw = some name) :
    (lookupDoc? "" name).isSome = true := by
  have mem := resolve_mem resolved
  rw [← catalog_docs] at mem
  obtain ⟨doc,member,eq⟩ := List.mem_map.mp mem
  obtain ⟨member,parent⟩ := List.mem_filter.mp member
  unfold lookupDoc?
  cases h : commandDocs.find? (fun doc => doc.parent == "" && doc.name == name) with
  | some => rfl
  | none => exact False.elim (List.find?_eq_none.mp h doc member (by simp_all))

def routedDoc (doc : CommandDoc) : Bool :=
  !doc.path.isEmpty && (doc.parent.isEmpty || doc.children.isEmpty) &&
    ((handler? doc.path).isSome == doc.children.isEmpty)

theorem checked_docs : commandDocs.all routedDoc = true := by
  decide

theorem route_has_handler {name raw parent : String} {doc target : CommandDoc}
    {usage : Bool} {args rest : List String} (top : lookupDoc? "" name = some doc)
    (routed : route usage doc raw args parent = .run target rest) :
    (handler? target.path).isSome = true := by
  have root := List.all_eq_true.mp checked_docs doc (lookupDoc_sound top).1
  simp [routedDoc] at root
  unfold route at routed
  split at routed
  · split at routed
    · contradiction
    cases routed
    exact root.2.trans (by assumption)
  · dsimp only at routed
    split at routed
    · split at routed <;> contradiction
    split at routed
    · contradiction
    next child found =>
      split at routed
      · contradiction
      cases routed
      obtain ⟨mem,par,_⟩ := lookupDoc_sound found
      have valid := List.all_eq_true.mp checked_docs _ mem
      simp [routedDoc,par,root.1.1] at valid
      exact valid.2.trans (by simp [valid.1.2])

/-- Every declared help option, including command-local definitions, is
    present in the description table read by Usage.flags. -/
def completeOptions (d : CommandDoc) : Bool :=
  (Usage.flags d).map OptionDoc.ref == d.options.getD []

theorem checked_options : commandDocs.all completeOptions = true := by
  decide

theorem command_options (d : CommandDoc) (known : d ∈ commandDocs) :
    (Usage.flags d).map OptionDoc.ref = d.options.getD [] :=
  eq_of_beq (List.all_eq_true.mp checked_options d known)

end Vnpm.CLI
