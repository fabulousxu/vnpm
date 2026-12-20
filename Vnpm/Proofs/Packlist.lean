import Vnpm.Archive.Packlist

namespace Vnpm.Archive.Packlist

theorem sort_perm (names : List String) : (sort names).Perm names := by
  unfold sort
  dsimp only
  apply List.Perm.trans (List.Perm.map _ (List.mergeSort_perm _ _))
  simp [Function.comp_def]

theorem selected (inv : Inventory) (pkg : Json) (opts : Options) (result : Selection)
    (ok : choose inv pkg opts = .ok result) (name : String) (mem : name ∈ result.files) :
    name ∈ inv.files ∧ safeName name = true ∧ name ∉ excluded pkg opts := by
  cases hp : plan inv pkg opts with
  | error e => simp [choose, hp, bind, Except.bind] at ok
  | ok p =>
    simp [choose, hp, bind, Except.bind, pure, Except.pure] at ok
    subst result
    have h := (sort_perm _).mem_iff.mp mem
    simp [select, and_assoc] at h
    exact ⟨h.1, h.2.1, h.2.2.1⟩

theorem patch_excluded (inv : Inventory) (pkg : Json) (opts : Options) (result : Selection)
    (root : opts.bundled = false) (ok : choose inv pkg opts = .ok result)
    (patch : String) (declared : patch ∈ patches pkg) : patch ∉ result.files := by
  intro mem
  exact (selected inv pkg opts result ok patch mem).2.2 (by simpa [excluded, root] using declared)

theorem safe_name (name : String) (safe : safeName name = true) :
    safePath (name.splitOn "/") = true ∧
      ∀ part ∈ name.splitOn "/", part.toLower ≠ ".git" ∧ part.toLower ≠ ".npmrc" := by
  simp [safeName] at safe
  exact ⟨safe.1.1.1, safe.2⟩

end Vnpm.Archive.Packlist
