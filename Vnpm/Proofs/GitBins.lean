import Vnpm.Archive.GitBins

namespace Vnpm.Archive.GitBins

open Package

theorem explicit (pkg : Json) (declared : Update.truthy (pkg.get "bin") = true)
    (paths : Array String) : discover pkg paths = .ok none := by
  have h : base pkg = none := by simp [base, declared, guard]
  unfold discover
  rw [h]
  rfl

theorem relative_visible {root path : String} {parts : List String}
    (ok : relative root path = some parts) :
    root ≠ "" ∧ path.startsWith (root ++ "/") = true ∧ safePath parts = true ∧
      ∀ part ∈ parts, part.startsWith "." = false := by
  simp [relative, Option.bind_eq_some_iff, guard] at ok ⊢
  grind

theorem relative_hidden (root path : String)
    (hidden : ∃ part ∈ (path.drop (root.length + 1)).toString.splitOn "/", part.startsWith "." = true) :
    relative root path = none := by
  simp [relative, guard] at hidden ⊢
  grind

theorem children_unique (dirs : Index) (dir : String) : (children dirs dir).Nodup := by
  unfold children
  apply (List.reverse_perm _).nodup_iff.mpr
  apply (List.mergeSort_perm _ _).nodup_iff.mpr
  simpa [List.Nodup] using (Std.HashSet.distinct_toList (m := dirs[dir]?.getD {}))

end Vnpm.Archive.GitBins
