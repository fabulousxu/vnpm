import Vnpm.Api.ArbReifyTrash
import Vnpm.Proofs.ApiArbReifyExtract

namespace Vnpm.Api.ArbReifyTrash
open ArbDecision ArbReifyPath ArbReifyExtract

theorem wire_warn (read : String → Bool) :
    follow read (rules.get "warn") = .bool (read "failed") := by
  change follow read (warn.encode id Json.bool) = _
  simp [warn,ArbNodeFlags.wire_any]

theorem recursive_iff (original path : String) :
    remove original path = .ok true ↔
      allowed original path = true ∧ ArbReifyLink.slot original = true := by
  unfold remove target
  split <;> simp_all
  split <;> simp_all

theorem unlink_iff (original path : String) :
    remove original path = .ok false ↔
      allowed original path = true ∧ ArbReifyLink.slot original = false ∧
      entry original = true ∧ binFile (container original) original = true := by
  unfold remove target
  split <;> simp_all
  split <;> simp_all

theorem single_bin (original path : String) (ok : remove original path = .ok false) :
    ∃ name, original = container original ++ "/.bin/" ++ name ∧
      Archive.safePart name = true ∧ name.toLower ≠ ".git" :=
  bin_one_name _ _ ((unlink_iff ..).mp ok).2.2.2

theorem same_slot (path : String) :
    remove path path = .ok true ↔ ArbReifyLink.slot path = true := by
  simp [recursive_iff,allowed]

theorem authorized (original path : String) (recursive : Bool)
    (ok : remove original path = .ok recursive) :
    allowed original path = true ∧ entry original = true := by
  cases recursive
  · have h := (unlink_iff ..).mp ok
    exact ⟨h.1,h.2.2.1⟩
  · have h := (recursive_iff ..).mp ok
    exact ⟨h.1,(Bool.and_eq_true _ _ |>.mp h.2).1⟩

theorem sibling (original path : String) (recursive : Bool)
    (ok : remove original path = .ok recursive) (moved : path ≠ original) :
    pair original path = true ∧
    (original.splitOn "/").dropLast = (path.splitOn "/").dropLast ∧
    ((path.splitOn "/").getLast?.getD "").startsWith "." = true := by
  have h := (authorized _ _ _ ok).1
  simpa [allowed,moved,and_assoc] using h

theorem component (original path part : String) (recursive : Bool)
    (ok : remove original path = .ok recursive) (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  apply components path part _ mem
  by_cases eq : path = original
  · exact eq.symm ▸ (authorized _ _ _ ok).2
  · have h := (sibling _ _ _ ok eq).1
    simp only [pair,Bool.and_eq_true] at h
    exact h.1.1.2

theorem same_parent (original path : String) (recursive : Bool)
    (ok : remove original path = .ok recursive) :
    (original.splitOn "/").dropLast = (path.splitOn "/").dropLast := by
  by_cases eq : path = original
  · rw [eq]
  · exact (sibling _ _ _ ok eq).2.1

theorem obstacle_iff (original path : String) (decision : Json) :
    plan (.arr [.str "obstacle",.str original,.str path]) = .ok decision ↔
      path ≠ original ∧ allowed original path = true ∧ decision = .bool false := by
  simp only [plan,obstacle]
  split <;> simp_all
  all_goals grind

theorem obstacle_not_recursive (original path : String) :
    plan (.arr [.str "obstacle",.str original,.str path]) ≠ .ok (.bool true) := by
  simp [obstacle_iff]

theorem obstacle_sibling (original path : String) (decision : Json)
    (ok : plan (.arr [.str "obstacle",.str original,.str path]) = .ok decision) :
    pair original path = true ∧
    (original.splitOn "/").dropLast = (path.splitOn "/").dropLast ∧
    ((path.splitOn "/").getLast?.getD "").startsWith "." = true := by
  obtain ⟨different,h,_⟩ := (obstacle_iff ..).mp ok
  simpa [allowed,different,and_assoc] using h

end Vnpm.Api.ArbReifyTrash
