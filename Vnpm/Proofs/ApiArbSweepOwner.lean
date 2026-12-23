import Vnpm.Proofs.ApiArbReifySweep

namespace Vnpm.Api.ArbSweepOwner
open ArbReifySweep
open Install.Isolated (modules)

def ask (location : String) : Json := .arr [.str "owner",.str location]

theorem external_iff (location : String) :
    plan (ask location) = .ok .null ↔ location = ".." ∨ location.startsWith "../" = true := by
  simp only [ask,plan,owner]
  split <;> rename_i guard
  · simpa using guard
  · split <;> simpa using guard

theorem dir_iff (location dir : String) :
    plan (ask location) = .ok (.str dir) ↔
      location ≠ ".." ∧ location.startsWith "../" = false ∧
      ArbReifyLink.modules (modules location) = true ∧ modules location = dir := by
  simp only [ask,plan,owner]
  split
  · simp_all <;> grind
  · split <;> simp_all

theorem path_component (location dir part : String)
    (ok : plan (ask location) = .ok (.str dir)) (mem : part ∈ dir.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  obtain ⟨_,_,valid,rfl⟩ := (dir_iff ..).mp ok
  exact Install.BinLinks.safe_component _ _ (Bool.and_eq_true _ _ |>.mp valid).1 mem

theorem ends_modules (location dir : String)
    (ok : plan (ask location) = .ok (.str dir)) :
    (dir.splitOn "/").getLast? = some "node_modules" := by
  obtain ⟨_,_,valid,rfl⟩ := (dir_iff ..).mp ok
  simp [ArbReifyLink.modules] at valid
  exact valid.2

theorem rejected_iff (location : String) :
    plan (ask location) = .error ArbReifyPath.outside ↔
      location ≠ ".." ∧ location.startsWith "../" = false ∧
      ArbReifyLink.modules (modules location) = false := by
  simp only [ask,plan,owner]
  split
  · simp_all <;> grind
  · split <;> simp_all

end Vnpm.Api.ArbSweepOwner
