import Vnpm.Api.ArbLoader

namespace Vnpm.Api.ArbLoader

theorem stale_iff (a b : Source) (digest : String) :
    mode a b digest = .error stale ↔ a ≠ b ∨ a.digest ≠ digest := by
  unfold mode
  split
  · simp_all
  · rename_i h
    rw [iff_false_intro h]
    split <;> simp [stale]
    split <;> simp [invalid]

theorem verified (a b : Source) (digest : String) (action : Mode)
    (ok : mode a b digest = .ok action) : a = b ∧ a.digest = digest := by
  by_cases h : a ≠ b ∨ a.digest ≠ digest
  · rw [(stale_iff _ _ _).mpr h] at ok
    contradiction
  · simpa using h

theorem esm (a b : Source) (digest query : String) :
    mode a b digest = .ok (.esm query) ↔
      a = b ∧ a.digest = digest ∧ a.format = "mjs" ∧ query = "?h=" ++ digest := by
  constructor
  · intro h
    obtain ⟨rfl,rfl⟩ := verified _ _ _ _ h
    unfold mode at h
    split at h <;> simp_all
    split at h <;> simp_all
    split at h <;> simp_all
  · rintro ⟨rfl,rfl,h,rfl⟩
    simp [mode,h]

theorem common (a b : Source) (digest : String) :
    mode a b digest = .ok .common ↔ a = b ∧ a.digest = digest ∧ a.format = "cjs" := by
  constructor
  · intro h
    obtain ⟨rfl,rfl⟩ := verified _ _ _ _ h
    unfold mode at h
    split at h <;> simp_all
    split at h <;> simp_all
  · rintro ⟨rfl,rfl,h⟩
    simp [mode,h]

theorem direct_iff (direct : Option Bool) (fallback : Bool) :
    pick direct fallback = .ok true ↔ direct = some true := by
  cases direct with
  | none => cases fallback <;> simp [pick]
  | some v => cases v <;> simp [pick]

theorem default_iff (direct : Option Bool) (fallback : Bool) :
    pick direct fallback = .ok false ↔ direct = none ∧ fallback = true := by
  cases direct with
  | none => cases fallback <;> simp [pick]
  | some v => cases v <;> simp [pick]

theorem reject_bad (fallback : Bool) : pick (some false) fallback = .error shape := rfl

theorem source_unique (j : Json) (a : Source) :
    decodeSource j = .ok a ↔ j = .arr [.str a.root,.str a.path,.str a.format,.str a.digest] := by
  constructor
  · intro h
    unfold decodeSource at h
    split at h <;> simp at h
    subst a
    rfl
  · rintro rfl
    rfl

end Vnpm.Api.ArbLoader
