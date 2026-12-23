import Vnpm.Proofs.ApiArbReifyExtract

namespace Vnpm.Api.ArbReifyProject
open ArbReifyExtract ArbReifyPath

def target (slot dest root cache : String) : Json :=
  .arr [.str "project",.str slot,.str dest,.str root,.str cache]

theorem project_iff (slot dest root cache : String) :
    ArbReifyExtract.plan (target slot dest root cache) = .ok .null ↔
      Pack.absolute root = true ∧ root ≠ "/" ∧ cache = root ∧
      ArbReifyLink.slot slot = true ∧ dest = root ++ "/" ++ slot ∧
      ∀ part ∈ cacheParts, inside dest (cache ++ "/" ++ part) = false ∧
        inside (cache ++ "/" ++ part) dest = false := by
  simp only [target,ArbReifyExtract.plan]
  split <;> rename_i guard
  · simpa [project,disjoint,and_assoc] using guard
  · simpa [project,disjoint,and_assoc] using guard

theorem cache_separate (slot dest root cache part : String)
    (ok : ArbReifyExtract.plan (target slot dest root cache) = .ok .null)
    (reserved : part ∈ cacheParts) :
    disjoint dest (cache ++ "/" ++ part) = true := by
  have h := (project_iff ..).mp ok
  obtain ⟨first,second⟩ := h.2.2.2.2.2 part reserved
  simp [disjoint,first,second]

theorem valid_parent (slot dest root cache part : String)
    (ok : ArbReifyExtract.plan (target slot dest root cache) = .ok .null)
    (mem : part ∈ slot.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  have valid := ((project_iff ..).mp ok).2.2.2.1
  exact components _ _ (Bool.and_eq_true _ _ |>.mp valid).1 mem

theorem reject_mismatch (slot dest root cache : String) (other : cache ≠ root) :
    ArbReifyExtract.plan (target slot dest root cache) = .error outside := by
  simp [target,ArbReifyExtract.plan,project,other]

theorem reject_inside (slot root part rest : String) (reserved : part ∈ cacheParts) :
    ArbReifyExtract.plan (target slot (root ++ "/" ++ part ++ "/" ++ rest) root root) =
      .error outside := by
  simp only [target,ArbReifyExtract.plan]
  split
  · rename_i allowed
    have h := (project_iff slot (root ++ "/" ++ part ++ "/" ++ rest) root root).mp (by
      simp only [target,ArbReifyExtract.plan,allowed,ite_true])
    have conflict := (h.2.2.2.2.2 part reserved).1
    simp [inside] at conflict
  · rfl

end Vnpm.Api.ArbReifyProject
