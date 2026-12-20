import Vnpm.SemVer.Increment

namespace Vnpm.SemVer

attribute [local instance] lexOrd

private theorem pair_compare {α β : Type} [Ord α] [Ord β] (a b : α) (x y : β) :
    compare (a, x) (b, y) = (compare a b).then (compare x y) := rfl

theorem main_lt {a b : Version} (h : compare a.mainRank b.mainRank = .lt) :
    cmp a b = .lt := by
  unfold cmp
  split
  · rw [Version.rank, Version.rank, pair_compare, h]
    rfl
  · rw [h]

private theorem succ_lt (x : Nat) : compare x (x + 1) = .lt :=
  Nat.compare_eq_lt.mpr (Nat.lt_succ_self _)

theorem major_lt (v : Version) : cmp v v.majorRelease = .lt := by
  apply main_lt
  unfold Version.majorRelease
  by_cases h : v.minor != 0 || v.patch != 0 || v.pre.isEmpty
  · simp [h, Version.mainRank, pair_compare, succ_lt]
  · simp at h
    have hp : v.pre.isEmpty = false := by simpa using h.2
    simp [Version.mainRank, pair_compare, h.1.1, h.1.2, hp]
    rfl

theorem minor_lt (v : Version) : cmp v v.minorRelease = .lt := by
  apply main_lt
  unfold Version.minorRelease
  by_cases h : v.patch != 0 || v.pre.isEmpty
  · simp [h, Version.mainRank, pair_compare, succ_lt]
  · simp at h
    have hp : v.pre.isEmpty = false := by simpa using h.2
    simp [Version.mainRank, pair_compare, h.1, hp]
    rfl

theorem patch_lt (v : Version) : cmp v v.patchRelease = .lt := by
  apply main_lt
  by_cases h : v.pre.isEmpty <;> simp [Version.mainRank, Version.patchRelease, pair_compare, h, succ_lt]
  rfl

theorem increment_release_lt {v w : Version} {action id : String} {loose : Bool} {base : PreBase}
    (release : action = "major" ∨ action = "minor" ∨ action = "patch")
    (result : increment v action loose id base = some w) : cmp v w = .lt := by
  rcases release with rfl | rfl | rfl
  · change some v.majorRelease = some w at result
    cases result
    exact major_lt _
  · change some v.minorRelease = some w at result
    cases result
    exact minor_lt _
  · change some v.patchRelease = some w at result
    cases result
    exact patch_lt _

theorem bumpCounter_length {before after : List String} (h : bumpCounter before = some after) :
    after.length = before.length := by
  induction before generalizing after with
  | nil => simp [bumpCounter] at h
  | cons x xs ih =>
    unfold bumpCounter at h
    split at h
    · rename_i tail eq
      cases h
      simp [ih eq]
    · obtain ⟨y, _, eq⟩ := Option.map_eq_some_iff.mp h
      subst after
      rfl

end Vnpm.SemVer
