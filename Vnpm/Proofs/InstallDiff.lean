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

/-- Replacing a present package is a distinct action even if its public
    version stays unchanged. Root edits are never reported here. -/
theorem change_iff (i : Input) (path : String) (a b : Graph.Node) :
    decideEdit i path (some a) (some b) = some (.change a b) ↔
      path ≠ "" ∧ (a.version ≠ b.version ∨
        (oldIdentity i.actual.tree a).patch ≠ (newIdentity i.options b).patch ∨
        i.options.patches.removed.contains path = true ∨
        i.options.missingBins.contains path = true ∨
        (oldIdentity i.actual.tree a).same (newIdentity i.options b) = false ∨
        renamedArchive a b = true) := by
  have old : (oldIdentity i.actual.tree a).version = a.version := rfl
  have new : (newIdentity i.options b).version = b.version := rfl
  simp [decideEdit,action,old,new]
  <;> grind

theorem missing_source_alias (i : Input) (loc : String) (a b : Graph.Node) (child : loc ≠ "")
    (ordinary : a.isLink = false ∧ b.isLink = false)
    (urls : a.resolved = "" ∧ b.resolved = "")
    (digests : a.integrity = "" ∧ b.integrity = "")
    (known : a.packageName ≠ "" ∧ b.packageName ≠ "") (changed : a.packageName ≠ b.packageName) :
    decideEdit i loc (some a) (some b) = some (.change a b) := by
  apply (change_iff _ _ _ _).mpr
  refine ⟨child,.inr (.inr (.inr (.inr (.inr ?_))))⟩
  simp [renamedArchive,ordinary.1,ordinary.2,urls.1,urls.2,digests.1,digests.2,
    known.1,known.2,changed]

theorem missing_bin (i : Input) (path : String) (a b : Graph.Node) (child : path ≠ "")
    (missing : i.options.missingBins.contains path) :
    decideEdit i path (some a) (some b) = some (.change a b) :=
  (change_iff _ _ _ _).mpr ⟨child, .inr (.inr (.inr (.inl missing)))⟩

theorem different_archive (i : Input) (path : String) (a b : Graph.Node) (child : path ≠ "")
    (recorded : a.integrity ≠ "" ∨ b.integrity ≠ "")
    (distinct : Integrity.equivalent (Integrity.parse a.integrity) (Integrity.parse b.integrity) = false) :
    decideEdit i path (some a) (some b) = some (.change a b) := by
  apply (change_iff _ _ _ _).mpr
  refine ⟨child,.inr (.inr (.inr (.inr (.inl ?_))))⟩
  cases h : (oldIdentity i.actual.tree a).same (newIdentity i.options b) with
  | false => rfl
  | true =>
    have same : Integrity.equivalent (Integrity.parse a.integrity) (Integrity.parse b.integrity) = true :=
      same_with_integrity _ _ recorded h
    simp [distinct] at same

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
