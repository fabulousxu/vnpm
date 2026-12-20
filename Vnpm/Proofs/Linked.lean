import Vnpm.Proofs.Isolated
import Vnpm.Install.Isolated.Sweep
import Vnpm.Install.Isolated.Hidden

namespace Vnpm.Install.Isolated

open Graph Config

theorem task_destination {l : Layout} (t : Task l) :
    ∃ owner name, slot l t.item = some (owner,name) ∧ slotName name = true ∧
      t.item.path = Location.dependency owner name := by
  have ok := t.allowed
  cases h : slot l t.item with
  | none => simp [permittedWrite,h] at ok
  | some pair =>
    obtain ⟨owner,name⟩ := pair
    simp [permittedWrite,h] at ok
    exact ⟨owner,name,rfl,ok.2⟩

theorem task_component {l : Layout} (t : Task l) (part : String)
    (mem : part ∈ t.item.path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  have ok := t.allowed
  simp only [permittedWrite,Bool.and_eq_true] at ok
  exact BinLinks.safe_component t.item.path part ok.1.1 mem

theorem no_self_link {l : Layout} (t : Task l) : t.item.kind ≠ .undeclared := by
  have ok := t.allowed
  simp [permittedWrite,Item.physical] at ok
  intro eq
  simp [eq] at ok
  exact Bool.false_ne_true ok.1.2

theorem keep_installed (root path : String) (valid : Locations) (name : String) (entry : Existing)
    (live : valid.contains name = true) : orphan root path valid name entry = false := by
  simp [orphan,live]

theorem keep_outside (root path : String) (valid : Locations) (name target : String)
    (outside : (Path.absolute (Path.parent path) target).startsWith (root ++ "/") = false) :
    orphan root path valid name (.link target) = false := by
  simp [orphan,outside]

theorem keep_non_package (root path : String) (valid : Locations) (name : String) :
    orphan root path valid name (.directory false) = false := by
  simp [orphan]

theorem keep_live_bin (kept : Kept) (name : String)
    (provided : kept.bins.contains (binBase name) = true) : staleBin kept name true = false := by
  simp [staleBin,provided]

theorem hidden_link (l : Layout) (n : Node) (e : Item) (omitResolved : Bool) (target : String)
    (link : e.target = some target) :
    entry l n e omitResolved = .obj [("resolved",.str target),("link",.bool true)] := by
  simp [entry,link]

end Vnpm.Install.Isolated
