import Vnpm.Commands.List

namespace Vnpm.Graph.Listing

theorem expand_requires_original (item : Item) (opts : Options) (n : Node) (depth : Nat)
    (h : item.expand? opts = some (n, depth)) :
    item.node = some n ∧ item.deduped = false ∧ opts.expands depth = true ∧
    depth = (if n.workspace then 0 else item.depth) := by
  cases he : item.node with
  | none => simp [Item.expand?, he] at h
  | some node =>
    cases hd : item.deduped
    · cases hv : opts.expands (if node.workspace then 0 else item.depth) <;>
        simp [Item.expand?, he, hd, hv] at h
      obtain ⟨rfl, rfl⟩ := h
      simp [hv]
    · simp [Item.expand?, he, hd] at h

theorem no_duplicate_expansion (item : Item) (opts : Options) (h : item.deduped = true) :
    item.expand? opts = none := by
  cases he : item.node <;> simp [Item.expand?, he, h]

theorem optional_absence (t : Tree) (e : Edge) (h : e.kind.isOptional = true) :
    (missing t e).problems = [] := by
  simp [missing, Item.problems, h]

theorem required_absence (t : Tree) (e : Edge) (h : e.kind.isOptional = false) :
    (missing t e).problems ≠ [] := by
  simp [missing, Item.problems, h]

theorem explicit_depth (opts : Options) (bound : Int) (depth : Nat) (h : opts.depth = some bound) :
    opts.expands depth = true ↔ (depth : Int) ≤ bound := by
  simp [Options.expands, h]

theorem skip_over_depth (item : Item) (opts : Options) (n : Node) (bound : Int)
    (h : opts.depth = some bound) (hn : item.node = some n) (hw : n.workspace = false)
    (hd : bound < (item.depth : Int)) : item.expand? opts = none := by
  cases he : item.expand? opts with
  | none => rfl
  | some result =>
    obtain ⟨child, depth⟩ := result
    obtain ⟨found, _, ok, eq⟩ := expand_requires_original item opts child depth he
    rw [hn] at found
    cases found
    simp [hw] at eq
    have := (explicit_depth opts bound depth h).mp ok
    omega

end Vnpm.Graph.Listing
