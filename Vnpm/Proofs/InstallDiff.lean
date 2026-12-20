import Vnpm.Install.Diff

namespace Vnpm.Install

theorem unchanged_iff (a b : Identity) (bundle removed bins : Bool) :
    action (some a) (some b) false bundle removed bins = none ↔
      a.version = b.version ∧ a.patch = b.patch ∧ removed = false ∧ bins = true ∧ a.same b = true := by
  simp [action]
  <;> grind

theorem changed_version (a b : Identity) (bundle removed bins : Bool) (v : a.version ≠ b.version) :
    action (some a) (some b) false bundle removed bins = some .change := by
  simp [action, v]

theorem same_without_integrity (a b : Identity) (old : a.integrity = "") (new : b.integrity = "") :
    a.same b = true ↔ a.resolved = b.resolved := by
  simp [Identity.same, old, new]

theorem same_with_integrity (a b : Identity) (recorded : a.integrity ≠ "" ∨ b.integrity ≠ "")
    (same : a.same b = true) :
    Integrity.equivalent (Integrity.parse a.integrity) (Integrity.parse b.integrity) = true := by
  unfold Identity.same at same
  split at same
  · rename_i noDigest
    simp at noDigest
    grind
  · exact same

namespace Diff

theorem removed_iff (i : Input) (path : String) (prior desired : Option Graph.Node)
    (old : Graph.Node) :
    decideEdit i path prior desired = some (.remove old) ↔ prior = some old ∧ desired = none := by
  cases prior <;> cases desired <;> simp [decideEdit, action]
  all_goals split <;> simp_all

theorem no_inert (t : Graph.Tree) (o : Options) (n : Graph.Node)
    (excluded : o.inert.contains n.location = true ∨ Resolver.shouldOmit t n o.omitted = true) :
    active t o n = false := by
  rcases excluded with h|h <;> simp [active,h]

theorem covered (actual ideal : List String) (key : String) :
    key ∈ keys actual ideal ↔ key ∈ actual ∨ key ∈ ideal := by
  simp [keys]
  <;> grind

end Diff

end Vnpm.Install
