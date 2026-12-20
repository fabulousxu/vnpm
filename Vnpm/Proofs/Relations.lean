import Vnpm.SemVer.Relations
import Vnpm.Proofs.SemVer

namespace Vnpm.SemVer.Range

theorem outside_excludes (r : Range) (v : Version) (greater : Bool)
    (h : r.outside v greater) : r.test v = false := by
  simp [outside] at h
  exact h.1

theorem consistent_iff (pre : Bool) (cs : List Comparator) :
    consistent pre cs ↔ cs.Pairwise (fun a b => compatible b a pre) := by
  induction cs with
  | nil => simp [consistent]
  | cons c cs ih => simp [consistent, ih]

theorem intersects_iff (a b : Range) :
    a.intersects b ↔ ∃ xs ∈ a.alternatives, ∃ ys ∈ b.alternatives,
      (xs.Pairwise fun x y => compatible y x a.includePre) ∧
      (ys.Pairwise fun x y => compatible y x a.includePre) ∧
      (ys ≠ [] ∨ ∀ x ∈ xs, versusAny a.includePre x) ∧
      ∀ x ∈ xs, ∀ y ∈ ys, compatible x y a.includePre := by
  simp [intersects, overlap, consistent_iff, List.any_eq_true, and_assoc]

theorem stronger_asymmetric (a b : Comparator) (lower : Bool)
    (h : stronger a b lower) : stronger b a lower = false := by
  simp only [stronger, cmp_swap b.target a.target] at *
  cases lower <;> cases hcmp : cmp a.target b.target <;> simp_all

end Vnpm.SemVer.Range
